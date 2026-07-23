local _, NS = ...

-- ---------------------------------------------------------------------
-- Queue bar — the primary display
--
-- Icon 1 IS the classic main suggestion button (full feature set: Masque,
-- proc glow with hysteresis, keybind text, cooldown swipe + numbers, cast/
-- empower progress, range/pooling tint, key-press flash). Icons 2+ are the
-- rotation lookahead from Engines/Queue.lua, grown out of the main button
-- in a straight line per queueGrowth (RIGHT/LEFT/UP/DOWN). queueLength is
-- the TOTAL icon count including the main button — 1 = the classic
-- single-button look.
--
-- Trail icon decorations are individually toggleable and always routed
-- through the secret-safe render paths (RenderCooldownReadiness swipes,
-- no cooldown arithmetic).
-- ---------------------------------------------------------------------

-- Midnight (12.0) secret-value detector; nil on pre-Midnight clients (no-op guard).
local issecretvalue = NS.issecretvalue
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
local C_Spell_GetSpellTexture = NS.C_Spell_GetSpellTexture
local math_floor = NS.math_floor

-- Shared services (load earlier in the .toc).
local frame = NS.frame
local SpellIDChanged = NS.SpellIDChanged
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
local ApplyActionState = NS.ApplyActionState
local AllocateSide = NS.Companions.AllocateSide

-- Trail icons (2+), created lazily.
local queueFrames

-- Hard ceiling on trail icons (queueLength - 1). Matches the settings slider max.
local MAX_QUEUE_TRAIL = 7

-- queueGrowth -> which Companions side the trail consumes.
local GROWTH_SIDE = { RIGHT = "right", LEFT = "left", UP = "above", DOWN = "below" }

local function TrailCount()
	local len = (NS.db and NS.db.queueLength) or 1
	local trail = len - 1
	if trail < 0 then
		trail = 0
	elseif trail > MAX_QUEUE_TRAIL then
		trail = MAX_QUEUE_TRAIL
	end
	return trail
end

-- ---------------------------------------------------------------------
-- Main button layout
-- ---------------------------------------------------------------------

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

	-- Size/position the companion widgets alongside the button.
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

-- ---------------------------------------------------------------------
-- Main button cooldown / cast progress
-- ---------------------------------------------------------------------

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

-- ---------------------------------------------------------------------
-- Main button render (icon 1)
-- ---------------------------------------------------------------------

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
		if C_Spell_GetSpellTexture then
			b.icon:SetTexture(C_Spell_GetSpellTexture(spellID))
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

-- ---------------------------------------------------------------------
-- Trail icons (2+)
-- ---------------------------------------------------------------------

local function EnsureQueueFrames()
	if queueFrames then
		return queueFrames
	end
	queueFrames = {}
	local size = (NS.db and NS.db.queueIconSize) or 34
	for i = 1, MAX_QUEUE_TRAIL do
		local f = BuildCompanionIcon(frame, size)
		f.queueIndex = i

		-- Keybind text on the frame overlay (same placement recipe as the main
		-- button), opt-out via queueShowKeybinds2Plus.
		local hk = f.frameOverlay:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
		hk:SetPoint("TOPRIGHT", f.icon, "TOPRIGHT", -3, -3)
		hk:SetJustifyH("RIGHT")
		hk:SetDrawLayer("OVERLAY", 7)
		f.hotkey = hk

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
				return "Upcoming in rotation"
			end
		)
		queueFrames[i] = f
	end
	return queueFrames
end

local function UpdateQueueIcon(f, spellID)
	if not spellID then
		f.spellID = nil
		f._hotkeyText = nil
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

	-- Keybind text (memoized like the main button's).
	if NS.db.queueShowKeybinds2Plus and f.hotkey then
		if changed or f._hotkeyText == nil then
			f._hotkeyText = NS.GetKeyBindForSpellID(spellID) or ""
		end
		f.hotkey:SetText(f._hotkeyText)
		f.hotkey:SetShown(f._hotkeyText ~= "")
	elseif f.hotkey then
		f._hotkeyText = nil
		f.hotkey:Hide()
	end

	-- Cooldown swipe (secret-safe tri-state) + confirmed-on-CD dim.
	local onCd = false
	if NS.db.queueShowCooldowns2Plus then
		local readiness = RenderCooldownReadiness(f.cooldown, spellID)
		onCd = readiness == false
	else
		f.cooldown:Clear()
		f.cooldown:Hide()
	end

	-- Tint: full range/pooling coloring when rangeColoring is on, otherwise a
	-- simple desaturate for confirmed-unusable spells (opt-out).
	if NS.db.rangeColoring then
		ApplyActionState(f, spellID)
	elseif NS.db.queueDimUnusable2Plus then
		local state = NS.GetActionState(spellID, "target")
		f.icon:SetVertexColor(1, 1, 1)
		f.icon:SetDesaturated(state == "unusable" or state == "oom")
	else
		f.icon:SetVertexColor(1, 1, 1)
		f.icon:SetDesaturated(false)
	end

	-- Proc glow on upcoming procs (pixel-cheap: the same LCG stack, no hysteresis
	-- needed — the glow set is event-driven and stable).
	SetGlowShown(f, (NS.db.queueProcGlow2Plus and IsSpellGlowing(spellID)) or false)

	-- Dim only when CD is confirmed active; unknown (nil) stays full alpha.
	f:SetAlpha(onCd and 0.65 or 1)
	if NS.db.companionCooldownNumbers then
		ApplyCooldownFontSize(f.cooldown, f:GetWidth() or (NS.db.queueIconSize or 34), false)
	end
	f:Show()
end

-- Position the trail as a straight line growing out of the main button per
-- queueGrowth, chained through the Companions side allocator so it never
-- overlaps the other companion groups.
local function ReanchorQueue()
	if not queueFrames or not frame or not frame.button then
		return
	end
	local size = NS.db.queueIconSize or 34
	local spacing = NS.db.queueSpacing or 4
	local btnSize = NS.db.buttonSize or 40
	local growth = NS.db.queueGrowth or "RIGHT"
	local side = GROWTH_SIDE[growth] or "right"

	local visible = {}
	for i = 1, #queueFrames do
		if queueFrames[i]:IsShown() then
			visible[#visible + 1] = queueFrames[i]
		end
	end
	local count = #visible
	if count == 0 then
		return
	end

	local extent = count * size + (count - 1) * spacing
	local off = AllocateSide(side, extent)
	-- Center the trail on the button's cross axis.
	local centerY = -(btnSize / 2 - size / 2) -- vertical centering for horizontal growth
	local centerX = math_floor((btnSize - size) / 2 + 0.5) -- horizontal centering for vertical growth

	for i = 1, count do
		local f = visible[i]
		local step = (i - 1) * (size + spacing)
		f:ClearAllPoints()
		if side == "right" then
			f:SetPoint("TOPLEFT", frame, "TOPRIGHT", off + step, centerY)
		elseif side == "left" then
			f:SetPoint("TOPRIGHT", frame, "TOPLEFT", -(off + step), centerY)
		elseif side == "above" then
			f:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", centerX, off + step)
		else -- below
			f:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", centerX, -(off + step))
		end
	end
end

function NS.LayoutQueue()
	if not queueFrames then
		return
	end
	local size = NS.db.queueIconSize or 34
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

-- Layout pass: ensure + size when a trail is wanted, hide everything when not.
function NS.QueueLayoutPass()
	if TrailCount() > 0 then
		EnsureQueueFrames()
		NS.LayoutQueue()
	elseif queueFrames then
		for i = 1, #queueFrames do
			queueFrames[i]:Hide()
		end
	end
end

-- ---------------------------------------------------------------------
-- Per-tick render
-- ---------------------------------------------------------------------

-- Renders the whole bar from the composed queue (spells[1] = primary).
-- Called every tick from NS.UpdateNow.
function NS.RenderQueue(spells)
	local b = frame.button
	if not b then
		return
	end

	local primary = spells and spells[1]
	-- Unlocked + no suggestion: show placeholder so the user can position the frame.
	if not primary and not NS.db.locked then
		primary = "placeholder"
	end
	UpdateButton(b, primary)

	-- Trail.
	local wantTrail = TrailCount()
	if wantTrail == 0 or (NS.db.queueCombatOnly and not NS.UnitAffectingCombat("player")) then
		if queueFrames then
			for i = 1, #queueFrames do
				queueFrames[i]:Hide()
			end
		end
		return
	end

	local frames = EnsureQueueFrames()
	for i = 1, #frames do
		local sid = (i <= wantTrail) and spells and spells[i + 1] or nil
		if sid then
			UpdateQueueIcon(frames[i], sid)
		else
			frames[i]:Hide()
		end
	end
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
	if queueFrames and NS.db.queueShowCooldowns2Plus then
		for i = 1, #queueFrames do
			local qf = queueFrames[i]
			if qf:IsShown() and qf.spellID then
				local readiness = RenderCooldownReadiness(qf.cooldown, qf.spellID)
				qf:SetAlpha(readiness == false and 0.65 or 1)
			end
		end
	end
	NS.InterruptCooldownTick()
	NS.TrinketCooldownTick()
	NS.DefensiveCooldownTick()
end

-- ---------------------------------------------------------------------
-- Companions registry hooks
-- ---------------------------------------------------------------------

NS.Companions.RegisterPost(ReanchorQueue)
NS.Companions.RegisterSig(function()
	if not NS.db then
		return ""
	end
	local qv = 0
	if queueFrames then
		for i = 1, #queueFrames do
			if queueFrames[i]:IsShown() then
				qv = qv + 1
			end
		end
	end
	return qv .. ":" .. (NS.db.queueGrowth or "RIGHT") .. ":" .. (NS.db.queueIconSize or 34) .. ":" .. (NS.db.queueSpacing or 4)
end)
