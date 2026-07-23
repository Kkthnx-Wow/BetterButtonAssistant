local _, NS = ...

-- ---------------------------------------------------------------------------
-- Gap closer companion
-- ---------------------------------------------------------------------------
-- One icon that surfaces the highest-priority movement spell while the target sits
-- beyond melee. Reuses the shared companion icon/skin/glow. Melee detection rides on
-- the Range module (LibRangeCheck band); the curated per-spec list is the same kind of
-- spell list as the defensives. Secret-safe: readiness comes from the NeverSecret
-- action-slot isActive, and out-of-range is only ever a POSITIVE false (nil/secret pass).

-- Midnight (12.0) secret-value detector; nil on pre-Midnight clients (no-op guard).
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
local C_Spell_IsSpellInRange = NS.C_Spell_IsSpellInRange
local C_Spell_GetSpellTexture = NS.C_Spell_GetSpellTexture

local DEFENSIVE_DIM = 0.55

-- Module state.
local gapCloserFrames
local gapCloserHideAfter = 0 -- hide-debounce deadline; smooths melee-boundary jitter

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

-- Layout pass: ensure + size when enabled, hide everything when not.
function NS.GapCloserLayoutPass()
	if NS.db.gapCloserEnabled then
		EnsureGapCloserFrames()
		NS.LayoutGapClosers()
	elseif gapCloserFrames then
		for i = 1, #gapCloserFrames do
			gapCloserFrames[i]:Hide()
		end
	end
end

NS.Companions.RegisterGroup({
	frames = function() return gapCloserFrames end,
	enabled = function() return NS.db.gapCloserEnabled end,
	size = function() return NS.db.gapCloserSize or 36 end,
	gap = function() return NS.db.gapCloserSpacing or 4 end,
	position = function() return NS.db.gapCloserPosition or "above" end,
})
