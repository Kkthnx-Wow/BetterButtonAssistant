local _, NS = ...

-- ---------------------------------------------------------------------
-- Trinket tracker
--
-- Shows the equipped trinkets (slots 13/14) alongside the suggestion as
-- icon-framed buttons with a secret-safe cooldown swipe and a brief glow
-- when one comes off cooldown.
-- ---------------------------------------------------------------------

-- Shared services (load earlier in the .toc).
local frame = NS.frame
local addonFrame = NS.addonFrame
local BuildCompanionIcon = NS.BuildCompanionIcon
local SetupCompanionTooltip = NS.SetupCompanionTooltip
local SetGlowShown = NS.SetGlowShown
local RenderCooldownReadiness = NS.RenderCooldownReadiness
local ResolveActionSlot = NS.ResolveActionSlot
local LayoutCompanionCooldown = NS.LayoutCompanionCooldown
local ApplyGlowStyle = NS.ApplyGlowStyle
local ApplyCompanionCooldownNumbers = NS.ApplyCompanionCooldownNumbers
local C_ActionBar_GetActionCooldown = NS.C_ActionBar_GetActionCooldown
local GetItemSpell = NS.GetItemSpell
local GetInventoryItemID = NS.GetInventoryItemID
local GetInventoryItemTexture = NS.GetInventoryItemTexture

-- Module state.
local trinketFrames
local TRINKET_SLOTS = { 13, 14 }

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

-- Cooldown-event refresh (SPELL_UPDATE_COOLDOWN): swipes only, no re-scan.
function NS.TrinketCooldownTick()
	if NS.db.trinketEnabled and trinketFrames then
		for i = 1, #trinketFrames do
			local tf = trinketFrames[i]
			if tf:IsShown() and tf._useSpellID then
				UpdateTrinketCooldown(tf, tf._useSpellID)
			end
		end
	end
end

-- Layout pass: ensure + size when enabled, hide everything when not.
function NS.TrinketLayoutPass()
	if NS.db.trinketEnabled then
		EnsureTrinketFrames()
		NS.LayoutTrinkets()
	elseif trinketFrames then
		for i = 1, #trinketFrames do
			trinketFrames[i]:Hide()
		end
	end
end

NS.Companions.RegisterGroup({
	frames = function() return trinketFrames end,
	enabled = function() return NS.db.trinketEnabled end,
	size = function() return NS.db.trinketSize or 36 end,
	gap = function() return NS.db.trinketSpacing or 6 end,
	position = function() return NS.db.trinketPosition or "above" end,
})

NS.Events.Register({
	-- Trinket tracker: equipment swaps change which trinkets/icons to show
	-- (registered only while enabled).
	UNIT_INVENTORY_CHANGED = function()
		NS.UpdateTrinkets()
	end,
})
