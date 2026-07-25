local _, NS = ...

-- ---------------------------------------------------------------------
-- Personal defensives
--
-- Per-spec spell list (Advanced) with optional health threshold, each icon
-- glows when ready, usable, and the health gate passes.
-- ---------------------------------------------------------------------

-- Midnight (12.0) secret-value detector, nil on pre-Midnight clients (no-op guard).
local issecretvalue = NS.issecretvalue

-- Shared services (load earlier in the .toc).
local frame = NS.frame
local addonFrame = NS.addonFrame
local BuildCompanionIcon = NS.BuildCompanionIcon
local SetupCompanionTooltip = NS.SetupCompanionTooltip
local CompanionSpellTooltipTitle = NS.CompanionSpellTooltipTitle
local SetGlowShown = NS.SetGlowShown
local RenderCooldownReadiness = NS.RenderCooldownReadiness
local ResolveActionSlot = NS.ResolveActionSlot
local LayoutCompanionCooldown = NS.LayoutCompanionCooldown
local ApplyGlowStyle = NS.ApplyGlowStyle
local ApplyCompanionCooldownNumbers = NS.ApplyCompanionCooldownNumbers
local ApplyActionState = NS.ApplyActionState
local SpellIDChanged = NS.SpellIDChanged
local C_ActionBar_GetActionCooldown = NS.C_ActionBar_GetActionCooldown
local C_Spell_GetSpellTexture = NS.C_Spell_GetSpellTexture

local DEFENSIVE_DIM = 0.55

-- Module state.
local defensiveFrames

-- =====================================================================
-- Personal defensives, per-spec spell list (Advanced) with optional health
-- threshold, glow when ready, usable, and the health gate passes.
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
	local userMax = NS.db.defensiveMax or maxSlots
	local maxShow = #list
	if maxShow > userMax then
		maxShow = userMax
	end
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

-- Cooldown-event refresh (SPELL_UPDATE_COOLDOWN): swipes only, no re-scan.
function NS.DefensiveCooldownTick()
	if NS.db.defensivesEnabled and defensiveFrames then
		for i = 1, #defensiveFrames do
			local df = defensiveFrames[i]
			if df:IsShown() and df.spellID then
				UpdateDefensiveIcon(df, df.spellID)
			end
		end
	end
end

-- Layout pass: ensure + size when enabled, hide everything when not.
function NS.DefensiveLayoutPass()
	if NS.db.defensivesEnabled then
		EnsureDefensiveFrames()
		NS.LayoutDefensives()
	elseif defensiveFrames then
		for i = 1, #defensiveFrames do
			defensiveFrames[i]:Hide()
		end
	end
end

NS.Companions.RegisterGroup({
	frames = function() return defensiveFrames end,
	enabled = function() return NS.db.defensivesEnabled end,
	size = function() return NS.db.defensiveSize or 32 end,
	gap = function() return NS.db.defensiveSpacing or 4 end,
	position = function() return NS.db.defensivePosition or "left" end,
})

NS.Events.Register({
	-- Defensive health gate: registered only when threshold > 0 so the glow reacts
	-- immediately when player health changes rather than waiting for the next tick.
	UNIT_HEALTH = function()
		if NS.db and NS.db.defensivesEnabled then
			NS.UpdateDefensives()
		end
	end,
})
