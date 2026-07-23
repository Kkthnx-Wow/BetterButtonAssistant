-- BetterAssistant
-- Shows Blizzard Assisted Combat recommendations + keybinds (no Ace3)

local ADDON_NAME, NS = ...

-- Midnight (12.0) secret-value detector. nil on pre-Midnight clients, where no
-- value is ever secret, so every `issecretvalue and ...` guard is a no-op there.
local issecretvalue = NS.issecretvalue

-- Midnight build 66562+ secret-safe cooldown APIs (cached for the per-tick path).
-- These are nil on older clients; the cooldown code falls back to SetCooldown there.
local IS_DURATION_COOLDOWNS = NS.IS_DURATION_COOLDOWNS
local C_ActionBar_GetActionCooldown = NS.C_ActionBar_GetActionCooldown
local C_ActionBar_GetActionCooldownDuration = NS.C_ActionBar_GetActionCooldownDuration
local C_Spell_GetSpellCooldownDuration = NS.C_Spell_GetSpellCooldownDuration

-- Player cast/channel progress + empower staging (for the optional cast-progress
-- swipe). These read only the player's own cast timing, which is never secret.
local UnitCastingInfo = NS.UnitCastingInfo
local UnitChannelInfo = NS.UnitChannelInfo
local GetUnitEmpowerStageDuration = NS.GetUnitEmpowerStageDuration
local GetTime = NS.GetTime

-- Visibility / mounted / pooling hot-path globals (cached per the optimization
-- guide so the per-tick update never does a global hash lookup for them).

-- Interrupt indicator + nameplate counter helpers (player-owned / public data).
local C_Spell_GetSpellTexture = NS.C_Spell_GetSpellTexture
local C_Spell_IsSpellInRange = NS.C_Spell_IsSpellInRange

-- Trinket tracker companion (equipped on-use trinket icons + secret-safe cooldown).
local GetItemSpell = NS.GetItemSpell
local GetInventoryItemID = NS.GetInventoryItemID
local GetInventoryItemTexture = NS.GetInventoryItemTexture


-- Companion widgets, created lazily the first time their feature is enabled.
local trinketFrames
local TRINKET_SLOTS = { 13, 14 }
local queueFrames
local defensiveFrames
local gapCloserFrames
local gapCloserHideAfter = 0 -- hide-debounce deadline; smooths melee-boundary jitter
local DEFENSIVE_DIM = 0.55
local math_floor = NS.math_floor

local string_format = string.format

-- Secret spell IDs cannot be compared with ==; lives in Core/Compat.lua.
local SpellIDChanged = NS.SpellIDChanged


-- ---------------------------------------------------------------------
-- Anchor frame lives in UI/Anchor.lua (drag, tooltip, visibility).
-- ---------------------------------------------------------------------
-- The event frame lives in Core/Events.lua; alias it for the many call sites here.
local addonFrame = NS.addonFrame
local frame = NS.frame
local Ticker = NS.Ticker

-- ---------------------------------------------------------------------
-- Shared services (Engines/Cooldowns.lua + UI/Widgets.lua)
--
-- The widget/cooldown factories were extracted in the modular rework; these
-- aliases keep the (large) remaining feature code below unchanged until each
-- feature moves into its own module in Phase C.
-- ---------------------------------------------------------------------
local SafeSetCooldown = NS.SafeSetCooldown
local ResolveActionSlot = NS.ResolveActionSlot
local GetSpellCooldownForDisplay = NS.GetSpellCooldownForDisplay
local RenderCooldownReadiness = NS.RenderCooldownReadiness
local ApplyCooldownFontSize = NS.ApplyCooldownFontSize
local RefreshMainCooldownFont = NS.RefreshMainCooldownFont
local LayoutIconFrameSkin = NS.LayoutIconFrameSkin
local LayoutCompanionCooldown = NS.LayoutCompanionCooldown
local ApplyGlowStyle = NS.ApplyGlowStyle
local SetGlowShown = NS.SetGlowShown
local SetGlowShownStable = NS.SetGlowShownStable
local IsSpellGlowing = NS.IsSpellGlowing
local ApplyCompanionCooldownNumbers = NS.ApplyCompanionCooldownNumbers
local CompanionSpellTooltipTitle = NS.CompanionSpellTooltipTitle
local SetupCompanionTooltip = NS.SetupCompanionTooltip
local BuildCompanionIcon = NS.BuildCompanionIcon
local CreateSuggestionButton = NS.CreateSuggestionButton
-- Range/usability/pooling tint lives in UI/Widgets.lua.
local ApplyActionState = NS.ApplyActionState

function NS.UpdateLayout()
	local size = NS.db.buttonSize or 40
	local b = frame.button
	if not b then
		b = CreateSuggestionButton(frame)
		frame.button = b
	end

	-- Update Size
	b:SetSize(size, size)
	b:ClearAllPoints()
	b:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)

	-- Blizzard's modern IconFrame is 46x45 around a 45px button (see
	-- LayoutIconFrameSkin); applying that ratio keeps the metal lip hugging the icon
	-- at every button size instead of flaring out.
	LayoutIconFrameSkin(b, size, NS.db.showBorder)
	if b._glowActive then
		ApplyGlowStyle(b)
	end

	-- Update Font Size
	local fontPath, _, fontFlags = b.hotkey:GetFont()
	b.hotkey:SetFont(fontPath, NS.db.keybindFontSize or 12, fontFlags)

	-- Update Frame properties
	frame:SetSize(size, size)

	-- Frame strata (draw order vs. the rest of the UI).
	if NS.db.strata then
		frame:SetFrameStrata(NS.db.strata)
	end

	-- Scale. trueScale snaps the button to whole physical pixels (768 / physical
	-- screen height / UIParent scale) so the icon art never lands on a half-pixel
	-- and blurs; the user scale then multiplies on top of that pixel-perfect base.
	local userScale = NS.db.scale or 1.0
	if NS.db.trueScale and NS.GetPhysicalScreenSize then
		local _, physH = NS.GetPhysicalScreenSize()
		local uiScale = NS.UIParent:GetScale()
		if physH and physH > 0 and uiScale and uiScale > 0 then
			frame:SetScale(userScale * (768 / physH / uiScale))
		else
			frame:SetScale(userScale)
		end
	else
		frame:SetScale(userScale)
	end

	NS.ApplyGlowColor(b)
	NS.ApplyCooldownStyle(b)
	NS.UpdateMouseState()

	-- Size/position the interrupt icon + nameplate counter alongside the button.
	if NS.LayoutCompanions then
		NS.LayoutCompanions()
	end

	b:Show()
end

-- Applies the cooldown swipe draw style from settings. This only changes when the
-- user toggles the option, so it lives at layout time rather than on the hot tick.
function NS.ApplyCooldownStyle(b)
	if not b.cooldown then
		return
	end
	local showCD = NS.db.showCooldown
	b.cooldown:SetDrawBling(showCD)
	b.cooldown:SetDrawEdge(showCD)
	b.cooldown:SetSwipeColor(0, 0, 0, showCD and 0.8 or 0)
	b.cooldown:SetHideCountdownNumbers(false)
	local size = b:GetWidth() or (NS.db and NS.db.buttonSize) or 40
	ApplyCooldownFontSize(b.cooldown, size, true)
end

-- Midnight (build 66562+) secret-safe swipe. Returns a DurationObject the Cooldown
-- widget can render without us ever reading the secret start/duration, or nil when
-- the spell isn't on cooldown / can't be resolved.
--   * Prefer the action-bar slot: GetActionCooldown(slot).isActive is NeverSecret,
--     so we can gate the swipe on/off, and GetActionCooldownDuration is slot-based
--     and fully secret-safe.
--   * Off-bar fallback (assisted-combat-only spells): the spell DurationObject,
--     which self-describes its active state (a ready spell renders no swipe).
local function GetCooldownDurationObject(spellID)
	local slot = ResolveActionSlot(spellID)
	if slot and C_ActionBar_GetActionCooldownDuration then
		local info = C_ActionBar_GetActionCooldown and C_ActionBar_GetActionCooldown(slot)
		if info and info.isActive then
			return C_ActionBar_GetActionCooldownDuration(slot)
		end
		return nil
	end

	if C_Spell_GetSpellCooldownDuration then
		local ok, durObj = NS.pcall(C_Spell_GetSpellCooldownDuration, spellID)
		if ok then
			return durObj
		end
	end

	return nil
end

-- Evoker empower staging. An empowered spell is a channel reporting numStages > 0;
-- the player advances through stages over time. We walk the per-stage durations
-- (all GetTime-based, never secret) to find the current stage, and call it "ready
-- to release" once it reaches the configured minimum. Returns false for any other
-- class/spell so callers can fall through to normal cooldown handling.
local function IsEmpowerReady()
	if not UnitChannelInfo or not GetUnitEmpowerStageDuration then
		return false
	end

	local _, _, _, startMS, _, _, _, _, _, numStages = UnitChannelInfo("player")
	if not numStages or numStages <= 0 or not startMS then
		return false
	end

	local elapsed = GetTime() - startMS / 1000
	local cumulative, currentStage = 0, 0
	for i = 0, numStages - 1 do
		cumulative = cumulative + GetUnitEmpowerStageDuration("player", i) / 1000
		if elapsed >= cumulative then
			currentStage = i + 1
		end
	end

	local minStage = NS.db.empowerMinStage or 1
	return minStage > 0 and currentStage >= minStage
end

-- Optionally mirrors the player's in-progress hardcast/channel as the swipe. The
-- timing comes from the player's own cast (UnitCastingInfo/UnitChannelInfo), which
-- is never secret. Empowered channels are special-cased: once the release stage is
-- reached the swipe is cleared, reading as "let go now" rather than a filling bar.
-- Returns true when it took over the swipe so the caller skips the cooldown path.
local function TryShowCastProgress(b)
	if not UnitCastingInfo or not UnitChannelInfo then
		return false
	end

	local now = GetTime()

	-- Channels (includes empowered spells, which report numStages > 0).
	local name, _, _, startMS, endMS, _, _, _, _, numStages = UnitChannelInfo("player")
	if name and startMS and endMS and endMS / 1000 > now then
		if numStages and numStages > 0 and IsEmpowerReady() then
			b.cooldown:Clear()
			b.cooldown:Hide()
			return true
		end
		if SafeSetCooldown(b.cooldown, startMS / 1000, (endMS - startMS) / 1000) then
			RefreshMainCooldownFont(b)
			return true
		end
	end

	-- Hardcasts.
	name, _, _, startMS, endMS = UnitCastingInfo("player")
	if name and startMS and endMS and endMS / 1000 > now then
		if SafeSetCooldown(b.cooldown, startMS / 1000, (endMS - startMS) / 1000) then
			RefreshMainCooldownFont(b)
			return true
		end
	end

	return false
end

local function UpdateCooldownForSpell(b, spellID)
	if not NS.db.showCooldown then
		b.cooldown:Clear()
		b.cooldown:Hide()
		return
	end

	-- A live cast/channel takes precedence over the resting cooldown swipe so the
	-- button reflects what the player is doing right now (opt-in via showCastProgress).
	if NS.db.showCastProgress and TryShowCastProgress(b) then
		return
	end

	-- Midnight: SetCooldown rejects secret start/duration, so drive the swipe from a
	-- DurationObject instead. This finally shows the cooldown in combat (the legacy
	-- path could only hide it once the values went secret).
	if IS_DURATION_COOLDOWNS then
		local durObj = GetCooldownDurationObject(spellID)
		if durObj then
			b.cooldown:SetCooldownFromDurationObject(durObj)
			b.cooldown:Show()
			RefreshMainCooldownFont(b)
		else
			b.cooldown:Clear()
			b.cooldown:Hide()
		end
		return
	end

	-- Pre-66562 / pre-Midnight: classic start/duration passthrough.
	local startTime, duration, _, modRate = GetSpellCooldownForDisplay(spellID)
	if duration then
		SafeSetCooldown(b.cooldown, startTime, duration, modRate)
		RefreshMainCooldownFont(b)
	else
		b.cooldown:Hide()
	end
end

-- =====================================================================
-- Trinket tracker
-- Shows your equipped trinkets (slots 13/14) to the LEFT of the suggestion as
-- icon-framed buttons with a cooldown swipe, plus a brief proc-style glow when one
-- comes off cooldown. On-use-only filtering hides passive trinkets. The cooldown is
-- read secret-safely: the NeverSecret action-slot isActive when the trinket's on-use
-- is on a tracked bar, otherwise the spell's DurationObject for the swipe (with the
-- ready-glow suppressed rather than risking a read of a secret cooldown number).
-- =====================================================================
local function EnsureTrinketFrames()
	if trinketFrames then
		return trinketFrames
	end
	trinketFrames = {}
	local size = (NS.db and NS.db.trinketSize) or 36
	for i = 1, #TRINKET_SLOTS do
		-- Same shared companion-icon builder as the interrupt, so trinkets are skinned
		-- and glow identically; only the equipment slot differs.
		local f = BuildCompanionIcon(frame, size)
		f.slotID = TRINKET_SLOTS[i]
		f.isTrinket = true

		-- Hover tooltip: item name + on-use spell (if any). Captured by closure.
		local slotID = TRINKET_SLOTS[i]
		SetupCompanionTooltip(f,
			function()
				local itemID = GetInventoryItemID and GetInventoryItemID("player", slotID)
				if not itemID then return "Trinket (empty)" end
				local name
				if C_Item and C_Item.GetItemNameByID then
					name = C_Item.GetItemNameByID(itemID)
				elseif GetItemInfo then
					name = GetItemInfo(itemID)
				end
				return name or ("Trinket (item " .. itemID .. ")")
			end,
			function()
				local itemID = GetInventoryItemID and GetInventoryItemID("player", slotID)
				if not itemID then return "" end
				local useSpellID
				if NS.GetItemSpell then
					local _, sid = NS.GetItemSpell(itemID)
					useSpellID = sid
				end
				if not useSpellID then return "Passive" end
				-- Report cooldown readiness if we can
				local slot = ResolveActionSlot(useSpellID)
				if slot and C_ActionBar_GetActionCooldown then
					local info = C_ActionBar_GetActionCooldown(slot)
					if info then
						return info.isActive and "On cooldown" or "Ready"
					end
				end
				return "On-use trinket"
			end
		)

		trinketFrames[i] = f
	end
	return trinketFrames
end

-- Drives the trinket's cooldown swipe and reports readiness: true (ready), false (on
-- cooldown), or nil (can't tell without reading a possibly-secret value -> no glow).
-- Shares RenderCooldownReadiness with the interrupt; the tri-state maps straight onto
-- the trinket's ready-glow transition (nil = skip the glow rather than guess).
local function UpdateTrinketCooldown(f, useSpellID)
	return RenderCooldownReadiness(f.cooldown, useSpellID)
end

local function HideTrinket(f)
	f._wasReady = nil
	if f._glowTimer then
		f._glowTimer:Cancel()
		f._glowTimer = nil
	end
	SetGlowShown(f, false)
	f:Hide()
end

function NS.GetTrinketBlacklist()
	if not NS.TrinketBlacklistCache or not NS.TrinketBlacklistCache._parsed then
		local raw = NS.db and NS.db.trinketBlacklist or ""
		local ids, _ = NS.ParseSpellIDList(raw)
		if not NS.TrinketBlacklistCache then
			NS.TrinketBlacklistCache = {}
		end
		NS.wipe(NS.TrinketBlacklistCache)
		for i = 1, #ids do
			NS.TrinketBlacklistCache[ids[i]] = true
		end
		NS.TrinketBlacklistCache._parsed = true
	end
	return NS.TrinketBlacklistCache
end

local function UpdateTrinketFrame(f)
	local slotID = f.slotID
	local itemID = GetInventoryItemID and GetInventoryItemID("player", slotID)
	if not itemID then
		f._tex = nil
		HideTrinket(f)
		return
	end

	if NS.GetTrinketBlacklist()[itemID] then
		HideTrinket(f)
		return
	end

	-- On-use detection: GetItemSpell returns (name, spellID) for items with a usable
	-- spell. nil spellID => passive trinket.
	local useSpellID
	if GetItemSpell then
		local _, sid = GetItemSpell(itemID)
		useSpellID = sid
	end

	if NS.db.trinketOnUseOnly and not useSpellID then
		HideTrinket(f)
		return
	end

	if NS.db.trinketCombatOnly and not NS.UnitAffectingCombat("player") then
		HideTrinket(f)
		return
	end

	local tex = GetInventoryItemTexture and GetInventoryItemTexture("player", slotID)
	if not tex then
		f._tex = nil
		HideTrinket(f)
		return
	end
	-- Only re-set the texture when the equipped trinket actually changes.
	if f._tex ~= tex then
		f.icon:SetTexture(tex)
		f._tex = tex
	end

	local isReady = UpdateTrinketCooldown(f, useSpellID)
	f._useSpellID = useSpellID
	if isReady == nil then
		-- Readiness unknown (secret cooldown): don't track a transition.
		f._wasReady = nil
	else
		-- Pulse the ready glow on the on-cooldown -> ready transition (auto-clears).
		if f._wasReady == false and isReady == true then
			SetGlowShown(f, true)
			if f._glowTimer then
				f._glowTimer:Cancel()
			end
			f._glowTimer = NS.C_Timer_After(3, function()
				SetGlowShown(f, false)
				f._glowTimer = nil
			end)
		end
		f._wasReady = isReady
	end

	f:Show()
end

-- Side allocation / stacking lives in UI/Companions.lua.
local AllocateSide = NS.Companions.AllocateSide

local ReanchorQueue

-- Sizing pass (settings/layout only, not per tick) so the trinket-size slider and
-- border toggle take effect; then reanchor.
function NS.LayoutTrinkets()
	if not trinketFrames then
		return
	end
	local size = NS.db.trinketSize or 36
	for i = 1, #trinketFrames do
		local f = trinketFrames[i]
		f:SetSize(size, size)
		LayoutCompanionCooldown(f, size)
		ApplyGlowStyle(f)
		ApplyCompanionCooldownNumbers(f)
		if NS.db.strata then
			f:SetFrameStrata(NS.db.strata)
		end
	end
	NS.InvalidateCompanionLayout()
end

function NS.UpdateTrinkets()
	if not NS.db or not NS.db.trinketEnabled or not NS.frame or not NS.frame:IsVisible() then
		if trinketFrames then
			for i = 1, #trinketFrames do
				HideTrinket(trinketFrames[i])
			end
		end
		return
	end

	local frames = EnsureTrinketFrames()
	for i = 1, #frames do
		UpdateTrinketFrame(frames[i])
	end
end

function NS.UpdateTrinketRegistration()
	local on = NS.db and NS.db.trinketEnabled
	if on then
		-- Equip changes swap which trinkets/icons to show; refresh immediately rather
		-- than waiting for the next tick. The cooldown swipe itself is driven by the
		-- per-tick UpdateNow, so we don't need BAG_UPDATE_COOLDOWN here.
		addonFrame:RegisterUnitEvent("UNIT_INVENTORY_CHANGED", "player")
	else
		if addonFrame.UnregisterUnitEvent then
			addonFrame:UnregisterUnitEvent("UNIT_INVENTORY_CHANGED", "player")
		else
			addonFrame:UnregisterEvent("UNIT_INVENTORY_CHANGED")
		end
	end
	NS.UpdateTrinkets()
end

-- =====================================================================
-- Rotation queue — upcoming Assisted Combat spells from GetRotationSpells
-- (Blizzard AssistedCombatManager rotation list), shown in order below the
-- main suggestion after the current next-cast pick.
-- =====================================================================
local function UpdateQueueIcon(f, spellID)
	if not spellID then
		f.spellID = nil
		f.cooldown:Clear()
		f.cooldown:Hide()
		SetGlowShown(f, false)
		f:Hide()
		return
	end

	local changed = SpellIDChanged(f.spellID, spellID)
	f.spellID = spellID
	if changed and C_Spell_GetSpellTexture then
		f.icon:SetTexture(C_Spell_GetSpellTexture(spellID))
	end

	local readiness = RenderCooldownReadiness(f.cooldown, spellID)
	local onCd = readiness == false
	if NS.db.rangeColoring then
		ApplyActionState(f, spellID)
	else
		f.icon:SetVertexColor(1, 1, 1)
		f.icon:SetDesaturated(false)
	end
	SetGlowShown(f, false)
	-- Dim only when CD is confirmed active; unknown (nil) stays full alpha.
	f:SetAlpha(onCd and 0.65 or 1)
	if NS.db.companionCooldownNumbers then
		ApplyCooldownFontSize(f.cooldown, f:GetWidth() or (NS.db.queueSize or 28), false)
	end
	f:Show()
end

local function EnsureQueueFrames()
	if queueFrames then
		return queueFrames
	end
	queueFrames = {}
	local maxSlots = NS.MAX_QUEUE_SLOTS or 5
	local size = (NS.db and NS.db.queueSize) or 28
	for i = 1, maxSlots do
		local f = BuildCompanionIcon(frame, size)
		f.queueIndex = i
		SetupCompanionTooltip(f,
			function()
				local sid = f.spellID
				return CompanionSpellTooltipTitle(sid, sid and "Rotation spell" or "Rotation queue")
			end,
			function()
				local sid = f.spellID
				if not sid then
					return ""
				end
				local readiness = RenderCooldownReadiness(f.cooldown, sid)
				if readiness == true then
					return "Ready"
				elseif readiness == false then
					return "On cooldown"
				end
				local idx = f.queueIndex or 0
				if idx == 1 then
					return "Next in rotation"
				end
				return "Upcoming in rotation"
			end
		)
		queueFrames[i] = f
	end
	return queueFrames
end

-- Position the rotation queue relative to the main button.
-- `queuePosition` ("below" | "above" | "left" | "right") controls WHICH SIDE.
-- `queueLayoutDirection` ("horizontal" | "vertical") controls HOW icons are arranged
-- within the group — the two settings are independent so you can have a vertical
-- column to the right, a horizontal row above, etc.
function ReanchorQueue()
	if not queueFrames or not frame or not frame.button then
		return
	end
	local size    = NS.db.queueSize     or 28
	local spacing = NS.db.queueSpacing  or 4
	local btnSize = NS.db.buttonSize    or 40
	local pos     = NS.db.queuePosition or "below"
	if pos ~= "below" and pos ~= "above" and pos ~= "right" and pos ~= "left" then
		pos = "below"
	end
	local dir     = NS.db.queueLayoutDirection or "horizontal"
	local align   = NS.db.queueAlignment      or "left"

	local visible = {}
	for i = 1, #queueFrames do
		if queueFrames[i]:IsShown() then
			visible[#visible + 1] = queueFrames[i]
		end
	end
	local count = #visible

	if count > 0 then
		-- Centered offset helpers.
		local totalW = count * size + (count - 1) * spacing
		local centerOffH = (align == "center") and math_floor((btnSize - totalW) / 2 + 0.5) or 0
		local centerOffV = (align == "center") and math_floor((btnSize - size)   / 2 + 0.5) or 0
		local totalH     = count * size + (count - 1) * spacing
		local centerLeftY = totalH / 2 - btnSize / 2

		-- Chain outward on this side once per group (not per icon).
		local queueOff
		if pos == "below" then
			queueOff = AllocateSide("below", dir == "vertical" and totalH or size)
		elseif pos == "above" then
			queueOff = AllocateSide("above", dir == "vertical" and totalH or size)
		elseif pos == "right" then
			queueOff = AllocateSide("right", dir == "vertical" and size or totalW)
		elseif pos == "left" then
			queueOff = AllocateSide("left", dir == "vertical" and size or totalW)
		end
		if not queueOff then
			return
		end

		for i = 1, count do
			local f = visible[i]
			f:ClearAllPoints()

			if pos == "below" then
				if dir == "vertical" then
					f:SetPoint("TOPLEFT", frame.button, "BOTTOMLEFT", centerOffV, -queueOff - (i - 1) * (size + spacing))
				else
					f:SetPoint("TOPLEFT", frame.button, "BOTTOMLEFT", centerOffH + (i - 1) * (size + spacing), -queueOff)
				end

			elseif pos == "above" then
				if dir == "vertical" then
					f:SetPoint("BOTTOMLEFT", frame.button, "TOPLEFT", centerOffV, queueOff + (i - 1) * (size + spacing))
				else
					f:SetPoint("BOTTOMLEFT", frame.button, "TOPLEFT", centerOffH + (i - 1) * (size + spacing), queueOff)
				end

			elseif pos == "right" then
				if dir == "vertical" then
					local y = centerLeftY - (i - 1) * (size + spacing)
					f:SetPoint("TOPLEFT", frame, "TOPRIGHT", queueOff, y)
				else
					local centerY = -(btnSize / 2 - size / 2)
					f:SetPoint("TOPLEFT", frame, "TOPRIGHT", queueOff + (i - 1) * (size + spacing), centerY)
				end

			elseif pos == "left" then
				if dir == "vertical" then
					local y = centerLeftY - (i - 1) * (size + spacing)
					f:SetPoint("TOPRIGHT", frame, "TOPLEFT", -queueOff, y)
				else
					local centerY = -(btnSize / 2 - size / 2)
					local x = -queueOff - size - (i - 1) * (size + spacing)
					f:SetPoint("TOPLEFT", frame, "TOPLEFT", x, centerY)
				end
			end
		end
	end
end

-- Companion layout registration (UI/Companions.lua). Order matters: the
-- interrupt slot anchors first, stacked groups merge per side in this order
-- (trinkets → defensives → gap closer), then the queue and range readout
-- chain outward last. Each registration moves out with its feature module.
NS.Companions.RegisterGroup({
	frames = function() return trinketFrames end,
	enabled = function() return NS.db.trinketEnabled end,
	size = function() return NS.db.trinketSize or 36 end,
	gap = function() return NS.db.trinketSpacing or 6 end,
	position = function() return NS.db.trinketPosition or "above" end,
})
NS.Companions.RegisterGroup({
	frames = function() return defensiveFrames end,
	enabled = function() return NS.db.defensivesEnabled end,
	size = function() return NS.db.defensiveSize or 32 end,
	gap = function() return NS.db.defensiveSpacing or 4 end,
	position = function() return NS.db.defensivePosition or "left" end,
})
NS.Companions.RegisterGroup({
	frames = function() return gapCloserFrames end,
	enabled = function() return NS.db.gapCloserEnabled end,
	size = function() return NS.db.gapCloserSize or 36 end,
	gap = function() return NS.db.gapCloserSpacing or 4 end,
	position = function() return NS.db.gapCloserPosition or "above" end,
})
NS.Companions.RegisterPost(ReanchorQueue)
NS.Companions.RegisterSig(function()
	if not NS.db then
		return ""
	end
	local qv = 0
	if queueFrames and NS.db.queueEnabled then
		for i = 1, #queueFrames do
			if queueFrames[i]:IsShown() then
				qv = qv + 1
			end
		end
	end
	return string_format(
		"%d:%s:%s:%s:%d:%d",
		qv,
		NS.db.queuePosition or "below",
		NS.db.queueLayoutDirection or "horizontal",
		NS.db.queueAlignment or "left",
		NS.db.queueSize or 34,
		NS.db.queueSpacing or 4
	)
end)

function NS.LayoutQueue()
	if not queueFrames then
		return
	end
	local size = NS.db.queueSize or 28
	for i = 1, #queueFrames do
		local f = queueFrames[i]
		f:SetSize(size, size)
		LayoutCompanionCooldown(f, size)
		ApplyGlowStyle(f)
		ApplyCompanionCooldownNumbers(f)
		if NS.db.strata then
			f:SetFrameStrata(NS.db.strata)
		end
	end
	NS.InvalidateCompanionLayout()
end

function NS.UpdateQueue(primarySpellID)
	if not NS.db or not NS.db.queueEnabled or not frame or not frame:IsVisible() then
		if queueFrames then
			for i = 1, #queueFrames do
				queueFrames[i]:Hide()
			end
		end
		return
	end
	if NS.db.queueCombatOnly and not NS.UnitAffectingCombat("player") then
		if queueFrames then
			for i = 1, #queueFrames do
				queueFrames[i]:Hide()
			end
		end
		return
	end

	local maxCount = NS.db.queueCount or 3
	if maxCount < 1 then
		maxCount = 1
	end
	local maxSlots = NS.MAX_QUEUE_SLOTS or 5
	if maxCount > maxSlots then
		maxCount = maxSlots
	end

	local spells = NS.CollectRotationQueue and NS.CollectRotationQueue(maxCount, primarySpellID)
	local frames = EnsureQueueFrames()
	for i = 1, #frames do
		local sid = spells and spells[i]
		if sid then
			UpdateQueueIcon(frames[i], sid)
		else
			frames[i]:Hide()
		end
	end
end

-- =====================================================================
-- Personal defensives — per-spec spell list (Advanced) with optional health
-- threshold; glow when ready, usable, and the health gate passes.
-- =====================================================================
local function UpdateDefensiveIcon(f, spellID)
	if not spellID then
		f.spellID = nil
		f.cooldown:Clear()
		f.cooldown:Hide()
		SetGlowShown(f, false)
		f:Hide()
		return
	end

	local changed = SpellIDChanged(f.spellID, spellID)
	f.spellID = spellID
	if changed and C_Spell_GetSpellTexture then
		f.icon:SetTexture(C_Spell_GetSpellTexture(spellID))
	end

	local readiness = RenderCooldownReadiness(f.cooldown, spellID)
	local onCd = readiness == false
	if NS.db.rangeColoring then
		ApplyActionState(f, spellID)
	else
		f.icon:SetVertexColor(1, 1, 1)
		f.icon:SetDesaturated(false)
	end

	local wantGlow = NS.db.defensiveGlow
		and readiness == true
		and NS.ShouldSuggestDefensive
		and NS.ShouldSuggestDefensive(spellID)
	SetGlowShown(f, wantGlow)
	f:SetAlpha(onCd and DEFENSIVE_DIM or 1)
	f:Show()
end

local function EnsureDefensiveFrames()
	if defensiveFrames then
		return defensiveFrames
	end
	defensiveFrames = {}
	local maxSlots = NS.MAX_DEFENSIVE_SLOTS or 4
	local size = (NS.db and NS.db.defensiveSize) or 32
	for i = 1, maxSlots do
		local f = BuildCompanionIcon(frame, size)
		f.isDefensive = true

		-- Hover tooltip: spell name + cooldown readiness.
		SetupCompanionTooltip(f,
			function()
				return CompanionSpellTooltipTitle(f.spellID, "Defensive")
			end,
			function()
				local sid = f.spellID
				if not sid then return "" end
				local slot = ResolveActionSlot(sid)
				if slot and C_ActionBar_GetActionCooldown then
					local info = C_ActionBar_GetActionCooldown(slot)
					if info then
						return info.isActive and "On cooldown" or "Ready"
					end
				end
				return "Defensive cooldown"
			end
		)

		defensiveFrames[i] = f
	end
	return defensiveFrames
end

function NS.LayoutDefensives()
	if not defensiveFrames then
		return
	end
	local size = NS.db.defensiveSize or 32
	for i = 1, #defensiveFrames do
		local f = defensiveFrames[i]
		f:SetSize(size, size)
		LayoutCompanionCooldown(f, size)
		ApplyGlowStyle(f)
		ApplyCompanionCooldownNumbers(f)
		if NS.db.strata then
			f:SetFrameStrata(NS.db.strata)
		end
	end
	NS.InvalidateCompanionLayout()
end

function NS.UpdateDefensives()
	if not NS.db or not NS.db.defensivesEnabled or not frame or not frame:IsVisible() then
		if defensiveFrames then
			for i = 1, #defensiveFrames do
				defensiveFrames[i]:Hide()
			end
		end
		return
	end
	if NS.db.defensiveCombatOnly and not NS.UnitAffectingCombat("player") then
		if defensiveFrames then
			for i = 1, #defensiveFrames do
				defensiveFrames[i]:Hide()
			end
		end
		return
	end

	local list = NS.GetSpecDefensiveList and NS.GetSpecDefensiveList()
	if not list or #list == 0 then
		if defensiveFrames then
			for i = 1, #defensiveFrames do
				defensiveFrames[i]:Hide()
			end
		end
		return
	end

	local frames = EnsureDefensiveFrames()
	local maxSlots = NS.MAX_DEFENSIVE_SLOTS or 4
	local maxShow = #list
	if maxShow > maxSlots then
		maxShow = maxSlots
	end
	if maxShow > #frames then
		maxShow = #frames
	end

	for i = 1, #frames do
		if i <= maxShow then
			UpdateDefensiveIcon(frames[i], list[i])
		else
			frames[i]:Hide()
		end
	end
end

function NS.UpdateDefensiveRegistration()
	-- Register UNIT_HEALTH for the player when a health threshold is configured so
	-- the defensive glow reacts immediately when health drops (rather than waiting
	-- for the next 8Hz tick). Unregister it when threshold is 0 (always-glow) since
	-- health changes don't affect the glow decision and the event fires constantly.
	local cfg = NS.GetSpecConfig and NS.GetSpecConfig()
	local threshold = cfg and cfg.defensiveHealthThreshold or 0
	if NS.db and NS.db.defensivesEnabled and threshold > 0 then
		addonFrame:RegisterUnitEvent("UNIT_HEALTH", "player")
	else
		if addonFrame.UnregisterUnitEvent then
			addonFrame:UnregisterUnitEvent("UNIT_HEALTH", "player")
		else
			addonFrame:UnregisterEvent("UNIT_HEALTH")
		end
	end
	NS.UpdateDefensives()
end

-- ---------------------------------------------------------------------------
-- Gap closer companion
-- ---------------------------------------------------------------------------
-- One icon that surfaces the highest-priority movement spell while the target sits
-- beyond melee. Reuses the shared companion icon/skin/glow. Melee detection rides on
-- the Range module (LibRangeCheck band); the curated per-spec list is the same kind of
-- spell list as the defensives. Secret-safe: readiness comes from the NeverSecret
-- action-slot isActive, and out-of-range is only ever a POSITIVE false (nil/secret pass).

-- Cheap readiness probe (no swipe render): true = ready, false = on cooldown,
-- nil = unknown (off-bar / no data). Mirrors the interrupt/trinket resolution order.
local function GapCloserReadiness(spellID)
	local slot = ResolveActionSlot(spellID)
	if slot and C_ActionBar_GetActionCooldown then
		local info = C_ActionBar_GetActionCooldown(slot)
		if info and info.isActive ~= nil and not (issecretvalue and issecretvalue(info.isActive)) then
			return not info.isActive
		end
	end
	return nil
end

-- True unless the spell is CONFIRMED out of its own range to the target (nil/secret
-- pass — a self-cast mover like Sprint has no target range and must not be filtered).
local function GapCloserInRange(spellID)
	if not C_Spell_IsSpellInRange then
		return true
	end
	local r = C_Spell_IsSpellInRange(spellID, "target")
	if issecretvalue and issecretvalue(r) then
		return true
	end
	return r ~= false
end

-- Don't double up: if Blizzard is already suggesting this mover on the main button,
-- the gap-closer icon would just echo it. Compare the candidate (and its talent/proc
-- display form) against the main suggestion, secret-safe via SpellIDChanged (false =
-- same). A secret current-suggestion never false-skips a plain candidate — SpellIDChanged
-- reports "changed" across a secret/plain boundary, so we keep it.
local function GapCloserIsCurrentSuggestion(sid)
	local cur = frame and frame.button and frame.button.spellID
	if cur == nil then
		return false
	end
	if not SpellIDChanged(sid, cur) then
		return true
	end
	local disp = NS.GetDisplaySpellID and NS.GetDisplaySpellID(sid)
	if disp and disp ~= sid and not SpellIDChanged(disp, cur) then
		return true
	end
	return false
end

-- Pick the mover to show: first ready + in-range + known entry wins; if none are ready
-- we still surface the first known + in-range one (dimmed later) so the player sees the
-- gap closer is coming. Skips whatever the main button already shows. Returns a spellID
-- from the list, or nil.
local function SelectGapCloserSpell()
	local list = NS.GetSpecGapCloserList and NS.GetSpecGapCloserList()
	if not list or #list == 0 then
		return nil
	end
	local fallback
	for i = 1, #list do
		local sid = list[i]
		if sid and sid > 0 and (not NS.IsSpellKnown or NS.IsSpellKnown(sid))
			and not GapCloserIsCurrentSuggestion(sid) and GapCloserInRange(sid) then
			if GapCloserReadiness(sid) ~= false then
				return sid -- ready or unknown-readiness: good enough to suggest now
			end
			fallback = fallback or sid -- on cooldown; remember in case nothing's ready
		end
	end
	return fallback
end

local function UpdateGapCloserIcon(f, spellID)
	if not spellID then
		f.spellID = nil
		f.cooldown:Clear()
		f.cooldown:Hide()
		SetGlowShown(f, false)
		f:Hide()
		return
	end

	local changed = SpellIDChanged(f.spellID, spellID)
	f.spellID = spellID
	if changed and C_Spell_GetSpellTexture then
		f.icon:SetTexture(C_Spell_GetSpellTexture(spellID))
	end

	local readiness = RenderCooldownReadiness(f.cooldown, spellID)
	local onCd = readiness == false
	if NS.db.rangeColoring then
		ApplyActionState(f, spellID)
	else
		f.icon:SetVertexColor(1, 1, 1)
		f.icon:SetDesaturated(false)
	end

	SetGlowShown(f, NS.db.gapCloserGlow and readiness == true)
	f:SetAlpha(onCd and DEFENSIVE_DIM or 1)
	f:Show()
end

local function EnsureGapCloserFrames()
	if gapCloserFrames then
		return gapCloserFrames
	end
	gapCloserFrames = {}
	local size = (NS.db and NS.db.gapCloserSize) or 36
	for i = 1, (NS.MAX_GAPCLOSER_SLOTS or 1) do
		local f = BuildCompanionIcon(frame, size)
		f.isGapCloser = true

		SetupCompanionTooltip(f,
			function()
				return CompanionSpellTooltipTitle(f.spellID, "Gap closer")
			end,
			function()
				local sid = f.spellID
				if not sid then return "" end
				local ready = GapCloserReadiness(sid)
				if ready == true then return "Ready" end
				if ready == false then return "On cooldown" end
				return "Close the distance"
			end
		)

		gapCloserFrames[i] = f
	end
	return gapCloserFrames
end

function NS.LayoutGapClosers()
	if not gapCloserFrames then
		return
	end
	local size = NS.db.gapCloserSize or 36
	for i = 1, #gapCloserFrames do
		local f = gapCloserFrames[i]
		f:SetSize(size, size)
		LayoutCompanionCooldown(f, size)
		ApplyGlowStyle(f)
		ApplyCompanionCooldownNumbers(f)
		if NS.db.strata then
			f:SetFrameStrata(NS.db.strata)
		end
	end
	NS.InvalidateCompanionLayout()
end

function NS.UpdateGapClosers()
	local function hideAll()
		if gapCloserFrames then
			for i = 1, #gapCloserFrames do
				gapCloserFrames[i]:Hide()
			end
		end
	end

	if not NS.db or not NS.db.gapCloserEnabled or not frame or not frame:IsVisible() then
		return hideAll()
	end
	if NS.db.gapCloserCombatOnly and not NS.UnitAffectingCombat("player") then
		return hideAll()
	end
	-- No hostile target => nothing to close on. Range module also guards this, but the
	-- explicit check keeps us from holding a stale icon after the target dies/clears.
	if not NS.UnitExists("target") or not NS.UnitCanAttack("player", "target") then
		gapCloserHideAfter = 0
		return hideAll()
	end

	local beyond = NS.IsTargetBeyondMelee and NS.IsTargetBeyondMelee()
	local now = NS.GetTime and NS.GetTime() or 0
	if beyond then
		-- Hold the icon a beat after returning to melee so crossing the boundary
		-- doesn't strobe it (LibRangeCheck reports a band, and we poll it per tick).
		gapCloserHideAfter = now + 0.4
	elseif gapCloserHideAfter == 0 or now > gapCloserHideAfter then
		return hideAll()
	end

	local spellID = SelectGapCloserSpell()
	if not spellID then
		return hideAll()
	end

	local frames = EnsureGapCloserFrames()
	UpdateGapCloserIcon(frames[1], spellID)
	for i = 2, #frames do
		frames[i]:Hide()
	end
end

-- Nothing to register — the gap closer rides the shared tick (no per-event trigger like
-- the defensive UNIT_HEALTH). This exists so the toggle/load path can call the same
-- Update*Registration shape as every other companion instead of special-casing it.
function NS.UpdateGapCloserRegistration()
	NS.UpdateGapClosers()
end

-- Sizes/positions the companion widgets. Called from UpdateLayout via NS late-bind,
-- so it can live here (after EnsureInterruptFrame) without forward-declaration churn.
function NS.LayoutCompanions()

	-- Interrupt slot + soothe chrome live in Modules/Interrupt.lua.
	NS.LayoutInterrupt()

	-- Counter / range readout live in Modules/; they size their own fonts.
	NS.LayoutNameplateCounter()
	NS.LayoutRangeReadout()

	if NS.db.trinketEnabled then
		EnsureTrinketFrames()
		NS.LayoutTrinkets()
	elseif trinketFrames then
		for i = 1, #trinketFrames do
			trinketFrames[i]:Hide()
		end
	end

	if NS.db.queueEnabled then
		EnsureQueueFrames()
		NS.LayoutQueue()
	elseif queueFrames then
		for i = 1, #queueFrames do
			queueFrames[i]:Hide()
		end
	end

	if NS.db.defensivesEnabled then
		EnsureDefensiveFrames()
		NS.LayoutDefensives()
	elseif defensiveFrames then
		for i = 1, #defensiveFrames do
			defensiveFrames[i]:Hide()
		end
	end

	if NS.db.gapCloserEnabled then
		EnsureGapCloserFrames()
		NS.LayoutGapClosers()
	elseif gapCloserFrames then
		for i = 1, #gapCloserFrames do
			gapCloserFrames[i]:Hide()
		end
	end

	NS.RelayoutCompanionAnchors()
end

-- Visibility rules live in UI/Anchor.lua (NS.UpdateVisibility).

local function UpdateButton(b, spellID)
	if not spellID then
		b.spellID = nil
		b.icon:SetTexture(nil)
		b.hotkey:SetText("")
		b.cooldown:Clear()
		b.cooldown:Hide()
		SetGlowShown(b, false)
		b:Hide()
		return
	end

	if spellID == "placeholder" then
		-- Unlocked placement aid only: drag the frame without a live assisted-combat pick.
		b.spellID = "placeholder"
		b.icon:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
		b.hotkey:SetText("Drag")
		b.hotkey:Show()
		b.cooldown:Clear()
		b.cooldown:Hide()
		SetGlowShown(b, false)
		b:Show()
		return
	end

	-- Hot path: only re-fetch the icon texture when the suggestion actually changes.
	-- Keybind text stays out of this guard but is memoized, so it's cheap per tick.
	local spellChanged = SpellIDChanged(b.spellID, spellID)
	b.spellID = spellID

	if spellChanged then
		if NS.C_Spell_GetSpellTexture then
			b.icon:SetTexture(NS.C_Spell_GetSpellTexture(spellID))
		else
			b.icon:SetTexture(nil)
		end
	end

	-- Keep the cached hotkey text around whenever it's needed for DISPLAY (showKeybind)
	-- OR for the key-press flash matcher — otherwise the flash has nothing to compare a
	-- press against when the visible keybind is turned off.
	if NS.db.showKeybind or NS.db.flashOnKeyPress then
		-- Refetch when the spell changes or cache was cleared (e.g. showKeybind toggled off).
		if spellChanged or b._hotkeyText == nil then
			b._hotkeyText = NS.GetKeyBindForSpellID(spellID) or ""
		end
		local text = (NS.db.showKeybind and b._hotkeyText) or ""
		b.hotkey:SetText(text)
		b.hotkey:SetShown(text ~= "")
	else
		b._hotkeyText = nil
		b.hotkey:SetText("")
		b.hotkey:Hide()
	end

	UpdateCooldownForSpell(b, spellID)
	ApplyActionState(b, spellID)

	-- Only glow a clearly-visible button: suppress it once the frame is faded (e.g.
	-- the out-of-combat alpha), matching how Blizzard hides proc art on dimmed bars
	-- so a near-transparent button doesn't flash a full-strength shimmer.
	local visibleEnough = (NS.frame:GetAlpha() or 1) > 0.5
	if NS.db.glowEnabled and visibleEnough then
		-- Debounced so a one-tick handoff to an off-proc spell doesn't blink the glow
		-- off-and-back (which would replay LibCustomGlow's bright intro). See
		-- SetGlowShownStable.
		SetGlowShownStable(b, IsSpellGlowing(spellID), GetTime())
	else
		-- Setting turned off or button faded out: an intentional, immediate change —
		-- no proc-handoff smoothing, and clear any in-flight settle hold.
		b._glowOffPendingAt = nil
		SetGlowShown(b, false)
	end

	b:Show()
end

-- Lightweight cooldown-only refresh (SPELL_UPDATE_COOLDOWN / ACTIONBAR_UPDATE_COOLDOWN).
-- Skips spell collection, layout, range readout, and glow logic — only updates swipes.
function NS.UpdateCooldownsOnly()
	local f = NS.frame
	if not f or not f:IsVisible() then
		return
	end
	local b = f.button
	if b and b.spellID then
		local sid = b.spellID
		if issecretvalue and issecretvalue(sid) then
			UpdateCooldownForSpell(b, sid)
		elseif sid ~= "placeholder" then
			UpdateCooldownForSpell(b, sid)
		end
	end
	if NS.db.queueEnabled and queueFrames then
		for i = 1, #queueFrames do
			local qf = queueFrames[i]
			if qf:IsShown() and qf.spellID then
				local readiness = RenderCooldownReadiness(qf.cooldown, qf.spellID)
				qf:SetAlpha(readiness == false and 0.65 or 1)
			end
		end
	end
	NS.InterruptCooldownTick()
	if NS.db.trinketEnabled and trinketFrames then
		for i = 1, #trinketFrames do
			local tf = trinketFrames[i]
			if tf:IsShown() and tf._useSpellID then
				UpdateTrinketCooldown(tf, tf._useSpellID)
			end
		end
	end
	if NS.db.defensivesEnabled and defensiveFrames then
		for i = 1, #defensiveFrames do
			local df = defensiveFrames[i]
			if df:IsShown() and df.spellID then
				UpdateDefensiveIcon(df, df.spellID)
			end
		end
	end
end

function NS.NeedsCooldownEvents()
	if not NS.db or not NS.db.enabled then
		return false
	end
	return true
end

function NS.UpdateCooldownEventRegistration()
	local on = NS.NeedsCooldownEvents()
	if on then
		addonFrame:RegisterEvent("SPELL_UPDATE_COOLDOWN")
		addonFrame:RegisterEvent("ACTIONBAR_UPDATE_COOLDOWN")
	else
		addonFrame:UnregisterEvent("SPELL_UPDATE_COOLDOWN")
		addonFrame:UnregisterEvent("ACTIONBAR_UPDATE_COOLDOWN")
	end
end

function NS.UpdateNow()
	-- If the frame is hidden (e.g. by UpdateVisibility due to OOC/Vehicle/Disabled),
	-- we don't need to process anything.
	local f = NS.frame
	if not f or not f:IsVisible() then
		return
	end

	local spellID = NS.CollectNextSpell()
	-- Unlocked + no suggestion: show placeholder so the user can position the frame.
	if not spellID and not NS.db.locked then
		spellID = "placeholder"
	end
	UpdateButton(f.button, spellID)

	if NS.db.queueEnabled then
		NS.UpdateQueue(spellID)
	end

	if NS.db.interruptEnabled or NS.db.sootheEnabled then
		NS.UpdateInterrupt()
	end
	if NS.db.trinketEnabled then
		NS.UpdateTrinkets()
	end
	if NS.db.defensivesEnabled then
		NS.UpdateDefensives()
	end
	if NS.db.gapCloserEnabled then
		NS.UpdateGapClosers()
	end
	NS.RelayoutCompanionAnchorsIfNeeded()

	if NS.db.nameplateCounterEnabled then
		NS.UpdateNameplateCounter()
	end
	if NS.db.rangeReadoutEnabled then
		NS.UpdateRangeReadout()
	end
end

local function OnAssistedCombatUpdate()
	Ticker.RequestUpdate()
end

local function RegisterAssistedCombatEvents()
	if not EventRegistry or not EventRegistry.RegisterCallback then
		return
	end

	-- Blizzard's internal rotation manager events (Patch 11.1.7+)
	EventRegistry:RegisterCallback("AssistedCombatManager.OnAssistedHighlightSpellChange", OnAssistedCombatUpdate, NS)
	EventRegistry:RegisterCallback("AssistedCombatManager.RotationSpellsUpdated", OnAssistedCombatUpdate, NS)
	EventRegistry:RegisterCallback("AssistedCombatManager.OnSetActionSpell", OnAssistedCombatUpdate, NS)
end

-- ---------------------------------------------------------------------
-- Events  (MODULE: Events — Modules/Events.lua)
-- ---------------------------------------------------------------------
addonFrame:RegisterEvent("ADDON_LOADED")

-- Binding / bar / spec / form changes => rebuild the (memoized) keybind cache.
-- UPDATE_STEALTH is required because stealth & druid prowl remap which action bar
-- the keybind comes from, and that mapping is otherwise only re-evaluated lazily.
addonFrame:RegisterEvent("UPDATE_BINDINGS")
addonFrame:RegisterEvent("ACTIONBAR_SLOT_CHANGED")
addonFrame:RegisterEvent("SPELLS_CHANGED")
addonFrame:RegisterEvent("ACTIONBAR_PAGE_CHANGED")
addonFrame:RegisterEvent("UPDATE_BONUS_ACTIONBAR")
addonFrame:RegisterEvent("UPDATE_VEHICLE_ACTIONBAR")
addonFrame:RegisterEvent("UPDATE_OVERRIDE_ACTIONBAR")
addonFrame:RegisterEvent("UPDATE_SHAPESHIFT_FORM")
addonFrame:RegisterEvent("UPDATE_STEALTH")
addonFrame:RegisterEvent("PLAYER_TALENT_UPDATE")
addonFrame:RegisterEvent("TRAIT_CONFIG_UPDATED")
addonFrame:RegisterEvent("ACTIVE_PLAYER_SPECIALIZATION_CHANGED")
-- PLAYER_SPECIALIZATION_CHANGED is a unit event; only the player's matters.
addonFrame:RegisterUnitEvent("PLAYER_SPECIALIZATION_CHANGED", "player")

-- Visibility drivers. Vehicle events are unit events, so filter to the player to
-- avoid waking up for every party/raid member's vehicle transitions.
addonFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
addonFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
addonFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
addonFrame:RegisterEvent("PLAYER_STARTED_MOVING")
addonFrame:RegisterEvent("PLAYER_STOPPED_MOVING")
addonFrame:RegisterUnitEvent("UNIT_ENTERED_VEHICLE", "player")
addonFrame:RegisterUnitEvent("UNIT_EXITED_VEHICLE", "player")
-- showWhen (HasTarget / TargetInCombat) + hideWhenMounted drivers. A hidden frame
-- can't re-show itself from the ticker, so these must re-run UpdateVisibility.
addonFrame:RegisterEvent("PLAYER_TARGET_CHANGED")
addonFrame:RegisterEvent("PLAYER_MOUNT_DISPLAY_CHANGED")
addonFrame:RegisterUnitEvent("UNIT_FLAGS", "target")

-- Proc/activation glow tracking, so we can mirror it on the suggestion button.
addonFrame:RegisterEvent("SPELL_ACTIVATION_OVERLAY_GLOW_SHOW")
addonFrame:RegisterEvent("SPELL_ACTIVATION_OVERLAY_GLOW_HIDE")

-- The assisted-combat action spell firing means the recommended spell almost
-- certainly just advanced; refresh immediately for a snappier suggestion instead of
-- waiting for the next tick. This is the synchronous ASSISTED_COMBAT_ACTION_SPELL_CAST
-- event (12.0+); pcall-guarded so registering it is a no-op on clients without it.
NS.pcall(addonFrame.RegisterEvent, addonFrame, "ASSISTED_COMBAT_ACTION_SPELL_CAST")

local allTimer
local function DelayedUpdateKeybindings()
	if allTimer then
		allTimer:Cancel()
	end
	allTimer = NS.C_Timer_After(0.2, function()
		NS.ReadKeybindings()
		-- Spec/talent/spellbook may have changed the active interrupt / soothe; re-detect.
		if NS.db and NS.db.interruptEnabled and NS.DetectInterruptSpell then
			NS.DetectInterruptSpell()
		end
		if NS.db and NS.db.sootheEnabled and NS.DetectSootheSpell then
			NS.DetectSootheSpell()
		end
		-- Spec changes can alter the per-spec defensive threshold, which controls
		-- whether UNIT_HEALTH is registered. Re-evaluate on every spec/keybind rebuild.
		if NS.UpdateDefensiveRegistration then
			NS.UpdateDefensiveRegistration()
		end
		NS.UpdateNow()
		allTimer = nil
	end)
end

local function OnAddonLoaded(name)
	if name ~= ADDON_NAME or NS.loaded then
		return
	end
	NS.loaded = true
	-- One-shot: no longer needed once our SavedVariables are initialized.
	addonFrame:UnregisterEvent("ADDON_LOADED")

	BetterButtonAssistantDB = BetterButtonAssistantDB or {}
	NS.db = BetterButtonAssistantDB

	-- Migrate the legacy onlyInCombat checkbox into the richer showWhen dropdown
	-- (only for existing saves that predate showWhen). Runs before defaults fill in.
	-- onlyInCombat is no longer a default, so drop the stale key once migrated.
	if NS.db.onlyInCombat ~= nil then
		if NS.db.showWhen == nil and NS.db.onlyInCombat == true then
			NS.db.showWhen = "InCombat"
		end
		NS.db.onlyInCombat = nil
	end

	NS.MigrateDatabase(NS.db)

	NS.CopyDefaults(NS.db, NS.defaults)

	NS.RegisterSettings() -- Initialize Modern Settings Panel

	RegisterAssistedCombatEvents() -- Hook into Blizzard's internal events

	-- Restore saved frame position if available (or use LibEditMode if loaded).
	local LEM = LibStub and LibStub("LibEditMode", true)
	-- Stash it so the plain-drag OnDragStop can sync into the active LEM layout.
	NS.LibEditMode = LEM
	if LEM then
		local function onPositionChanged(frameObj, layoutName, point, x, y)
			if not NS.db.layouts then
				NS.db.layouts = {}
			end
			if not NS.db.layouts[layoutName] then
				NS.db.layouts[layoutName] = {}
			end
			NS.db.layouts[layoutName].point = point
			NS.db.layouts[layoutName].x = x
			NS.db.layouts[layoutName].y = y
		end

		local defaultPosition = {
			point = NS.db.framePoint or "CENTER",
			x = NS.db.frameX or 0,
			y = NS.db.frameY or -120,
		}

		LEM:RegisterCallback("layout", function(layoutName)
			if not NS.db.layouts then
				NS.db.layouts = {}
			end
			if not NS.db.layouts[layoutName] then
				NS.db.layouts[layoutName] = {
					point = NS.db.framePoint or "CENTER",
					x = NS.db.frameX or 0,
					y = NS.db.frameY or -120,
				}
			end
			frame:ClearAllPoints()
			frame:SetPoint(
				NS.db.layouts[layoutName].point or "CENTER",
				NS.UIParent,
				NS.db.layouts[layoutName].point or "CENTER",
				NS.db.layouts[layoutName].x or 0,
				NS.db.layouts[layoutName].y or -120
			)
		end)

		LEM:AddFrame(frame, onPositionChanged, defaultPosition)
	else
		if NS.db.framePoint then
			-- Restore with the point as both anchor and relative point against UIParent,
			-- matching how OnDragStop now saves it (point + x + y only). This round-trips
			-- cleanly; the old frameRelPoint form could apply the saved offsets against a
			-- mismatched relative point and shift the frame on reload.
			frame:ClearAllPoints()
			frame:SetPoint(NS.db.framePoint, NS.UIParent, NS.db.framePoint, NS.db.frameX, NS.db.frameY)
		end
	end

	NS.UpdateLayout()
	NS.UpdateVisibility() -- Call UpdateVisibility after layout

	-- Companion features: register their (conditional) events and lay them out.
	NS.UpdateInterruptRegistration()
	NS.UpdateNameplateRegistration()
	NS.UpdateTrinketRegistration()
	NS.UpdateDefensiveRegistration()
	NS.UpdateGapCloserRegistration()
	NS.UpdateKeyPressFlash()

	if NS.UpdateCooldownEventRegistration then
		NS.UpdateCooldownEventRegistration()
	end

	DelayedUpdateKeybindings() -- Ensure hotkeys are scanned after bars are ready
end

-- Marks/unmarks a spell (and its current display/override variant) as glowing.
-- Shared by the SHOW/HIDE handlers so the variant-tracking logic lives in one place.
local function MarkSpellGlow(spellID, on)
	if not spellID then
		return
	end
	local v = on or nil
	NS.GlowingSpells[spellID] = v
	if issecretvalue and issecretvalue(spellID) then
		return
	end
	local displayID = NS.GetDisplaySpellID and NS.GetDisplaySpellID(spellID)
	if displayID and not (issecretvalue and issecretvalue(displayID)) and displayID ~= spellID then
		NS.GlowingSpells[displayID] = v
	end
end

local function OnGlowShow(spellID)
	MarkSpellGlow(spellID, true)
	if NS.db and NS.db.glowEnabled then
		Ticker.RequestUpdate()
	end
end

local function OnGlowHide(spellID)
	MarkSpellGlow(spellID, false)
	if NS.db and NS.db.glowEnabled then
		Ticker.RequestUpdate()
	end
end

-- Event dispatch table (preferred over a long if-elseif chain). Several events map
-- to the same handler: keybind-cache rebuilds and visibility refreshes.
local eventHandlers = {
	ADDON_LOADED = OnAddonLoaded,

	-- Binding / bar / spec / form / stealth changes => rebuild keybind cache.
	UPDATE_BINDINGS = DelayedUpdateKeybindings,
	ACTIONBAR_SLOT_CHANGED = DelayedUpdateKeybindings,
	SPELLS_CHANGED = DelayedUpdateKeybindings,
	ACTIONBAR_PAGE_CHANGED = DelayedUpdateKeybindings,
	UPDATE_BONUS_ACTIONBAR = DelayedUpdateKeybindings,
	UPDATE_VEHICLE_ACTIONBAR = DelayedUpdateKeybindings,
	UPDATE_OVERRIDE_ACTIONBAR = DelayedUpdateKeybindings,
	-- Shapeshift changes both keybinds and (travel-form) visibility.
	UPDATE_SHAPESHIFT_FORM = function()
		DelayedUpdateKeybindings()
		NS.UpdateVisibility()
	end,
	UPDATE_STEALTH = DelayedUpdateKeybindings,
	PLAYER_TALENT_UPDATE = DelayedUpdateKeybindings,
	PLAYER_SPECIALIZATION_CHANGED = DelayedUpdateKeybindings,
	TRAIT_CONFIG_UPDATED = DelayedUpdateKeybindings,
	ACTIVE_PLAYER_SPECIALIZATION_CHANGED = DelayedUpdateKeybindings,

	-- Cooldown swipes: coalesced refresh so the ticker does not need to poll CDs.
	SPELL_UPDATE_COOLDOWN = Ticker.ScheduleCooldownRefresh,
	ACTIONBAR_UPDATE_COOLDOWN = Ticker.ScheduleCooldownRefresh,

	-- Visibility drivers (combat / vehicle / world entry / target / mount).
	PLAYER_REGEN_ENABLED = NS.UpdateVisibility,
	PLAYER_REGEN_DISABLED = NS.UpdateVisibility,
	UNIT_ENTERED_VEHICLE = NS.UpdateVisibility,
	UNIT_EXITED_VEHICLE = NS.UpdateVisibility,
	PLAYER_ENTERING_WORLD = function()
		NS.UpdateVisibility()
		if IsPlayerMoving then
			NS.playerIsMoving = IsPlayerMoving()
		end
	end,
	PLAYER_MOUNT_DISPLAY_CHANGED = NS.UpdateVisibility,
	UNIT_FLAGS = NS.UpdateVisibility,
	PLAYER_STARTED_MOVING = function()
		NS.playerIsMoving = true
		NS.UpdateNow()
	end,
	PLAYER_STOPPED_MOVING = function()
		NS.playerIsMoving = false
		NS.UpdateNow()
	end,
	-- Target change drives visibility; the interrupt module registers its own
	-- PLAYER_TARGET_CHANGED / PLAYER_FOCUS_CHANGED / cast-event handlers.
	PLAYER_TARGET_CHANGED = NS.UpdateVisibility,

	-- Trinket tracker: equipment swaps change which trinkets/icons to show
	-- (registered only while enabled).
	UNIT_INVENTORY_CHANGED = function()
		NS.UpdateTrinkets()
	end,

	-- Defensive health gate: registered only when threshold > 0 so the glow reacts
	-- immediately when player health changes rather than waiting for the next tick.
	UNIT_HEALTH = function()
		if NS.db and NS.db.defensivesEnabled then
			NS.UpdateDefensives()
		end
	end,

	-- Proc/activation glow tracking.
	SPELL_ACTIVATION_OVERLAY_GLOW_SHOW = OnGlowShow,
	SPELL_ACTIVATION_OVERLAY_GLOW_HIDE = OnGlowHide,

	-- Assisted-combat action cast -> the next recommended spell likely changed, so
	-- coalesce an immediate refresh (handler is a no-op if the event never fires).
	ASSISTED_COMBAT_ACTION_SPELL_CAST = OnAssistedCombatUpdate,
}

-- Dispatch lives in Core/Events.lua; this file only contributes its handlers.
NS.Events.Register(eventHandlers)
