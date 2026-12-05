local _, NS = ...

-- ---------------------------------------------------------------------
-- Personal defensives
--
-- Per-spec spell list (Advanced) with optional health threshold, each icon
-- glows when ready, usable, and the health gate passes.
-- ---------------------------------------------------------------------

-- Shared services (load earlier in the .toc).
local frame = NS.frame
local BuildCompanionIcon = NS.BuildCompanionIcon
local SetupCompanionTooltip = NS.SetupCompanionTooltip
local CompanionSpellTooltipTitle = NS.CompanionSpellTooltipTitle
local SetGlowShown = NS.SetGlowShown
local RenderCooldownReadiness = NS.RenderCooldownReadiness
local LayoutCompanionCooldown = NS.LayoutCompanionCooldown
local ApplyGlowStyle = NS.ApplyGlowStyle
local ApplyCompanionCooldownNumbers = NS.ApplyCompanionCooldownNumbers
local ApplyActionState = NS.ApplyActionState
local SpellIDChanged = NS.SpellIDChanged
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
		NS.ClearCooldown(f.cooldown)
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
	-- Health gate: secret curve result routed to the glow's alpha, never read here.
	local glow = f._glowFrame
	if glow then
		if wantGlow then
			local cfg = NS.GetSpecConfig and NS.GetSpecConfig()
			-- alpha is secret, a truthiness test on it errors. Branch on the plain flag.
			local alpha, gated = NS.GetDefensiveHealthAlpha(cfg and cfg.defensiveHealthThreshold)
			if gated then
				glow:SetAlpha(alpha)
			else
				glow:SetAlpha(1)
			end
		else
			glow:SetAlpha(1)
		end
	end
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
				local active = NS.GetCooldownState(f.spellID, true)
				if active == nil then
					return f.spellID and "Defensive cooldown" or ""
				end
				return active and "On cooldown" or "Ready"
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

local function HideDefensives()
	if defensiveFrames then
		for i = 1, #defensiveFrames do
			defensiveFrames[i]:Hide()
		end
	end
end

function NS.UpdateDefensives()
	if not NS.db or not NS.db.defensivesEnabled or not frame or not frame:IsVisible() then
		return HideDefensives()
	end
	if NS.db.defensiveCombatOnly and not NS.UnitAffectingCombat("player") then
		return HideDefensives()
	end

	local list = NS.GetSpecDefensiveList and NS.GetSpecDefensiveList()
	if not list or #list == 0 then
		return HideDefensives()
	end

	local frames = EnsureDefensiveFrames()
	local maxShow = math.min(#list, NS.db.defensiveMax or #frames, #frames)

	for i = 1, #frames do
		if i <= maxShow then
			UpdateDefensiveIcon(frames[i], list[i])
		else
			frames[i]:Hide()
		end
	end
end

-- The health gate is read on the shared tick (8/s in combat), so no UNIT_HEALTH
-- subscription: that event fires many times per frame in a busy fight, and each
-- one re-ran the whole defensive pass for a change the next tick already shows.
function NS.UpdateDefensiveRegistration()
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
	else
		HideDefensives()
	end
end

NS.Companions.RegisterGroup({
	frames = function() return defensiveFrames end,
	enabled = function() return NS.db.defensivesEnabled end,
	size = function() return NS.db.defensiveSize or 32 end,
	gap = function() return NS.db.defensiveSpacing or 4 end,
	position = function() return NS.db.defensivePosition or "left" end,
})
