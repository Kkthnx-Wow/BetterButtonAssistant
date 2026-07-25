local _, NS = ...

-- ---------------------------------------------------------------------
-- Main suggestion button
--
-- The single button that shows what to press next. Full feature set: the
-- assisted highlight, proc glow, keybind text, cooldown swipe with numbers,
-- optional cast/empower progress, range and pooling tint, and the key-press
-- flash. Everything else in the addon hangs off this button as a companion.
-- ---------------------------------------------------------------------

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

-- Shared services (load earlier in the .toc).
local frame = NS.frame
local SpellIDChanged = NS.SpellIDChanged
local SafeSetCooldown = NS.SafeSetCooldown
local ResolveActionSlot = NS.ResolveActionSlot
local GetSpellCooldownForDisplay = NS.GetSpellCooldownForDisplay
local ApplyCooldownFontSize = NS.ApplyCooldownFontSize
local RefreshMainCooldownFont = NS.RefreshMainCooldownFont
local LayoutIconFrameSkin = NS.LayoutIconFrameSkin
local ApplyGlowStyle = NS.ApplyGlowStyle
local SetGlowShown = NS.SetGlowShown
local CreateSuggestionButton = NS.CreateSuggestionButton
local ApplyActionState = NS.ApplyActionState

-- ---------------------------------------------------------------------
-- Layout
-- ---------------------------------------------------------------------

function NS.UpdateLayout()
	local size = NS.db.buttonSize or 40
	local b = frame.button
	if not b then
		b = CreateSuggestionButton(frame)
		frame.button = b
	end

	b:SetSize(size, size)
	b:ClearAllPoints()
	b:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)

	LayoutIconFrameSkin(b, size, NS.db.showBorder)
	if b._glowActive then
		ApplyGlowStyle(b)
	end

	local fontPath, _, fontFlags = b.hotkey:GetFont()
	b.hotkey:SetFont(fontPath, NS.db.keybindFontSize or 12, fontFlags)

	frame:SetSize(size, size)

	if NS.db.strata then
		frame:SetFrameStrata(NS.db.strata)
	end

	frame:SetScale(NS.db.scale or 1.0)

	NS.ApplyGlowColor(b)
	NS.ApplyCooldownStyle(b)
	NS.UpdateMouseState()

	-- Size and position the companion widgets alongside the button.
	if NS.LayoutCompanions then
		NS.LayoutCompanions()
	end

	b:Show()
end

-- The cooldown swipe draw style only changes when the user toggles the option,
-- so it lives at layout time rather than on the hot tick.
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
-- Cooldown / cast progress
-- ---------------------------------------------------------------------

-- Midnight (build 66562+) secret-safe swipe. Returns a DurationObject the Cooldown
-- widget can render without us ever reading the secret start/duration, or nil when
-- the spell isn't on cooldown or can't be resolved. Prefer the action-bar slot
-- (GetActionCooldown(slot).isActive is NeverSecret so we can gate the swipe on/off),
-- otherwise the spell DurationObject, which self-describes its active state.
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

-- Evoker empower staging. An empowered spell is a channel reporting numStages > 0,
-- the player advances through stages over time. We walk the per-stage durations
-- (all GetTime-based, never secret) to find the current stage, and call it "ready
-- to release" once it reaches the configured minimum. Returns false for any other
-- class or spell so callers fall through to normal cooldown handling.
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

-- Optionally mirrors the player's in-progress hardcast or channel as the swipe. The
-- timing comes from the player's own cast (UnitCastingInfo/UnitChannelInfo), which is
-- never secret. Empowered channels are special-cased: once the release stage is
-- reached the swipe clears, reading as "let go now" rather than a filling bar.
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
	-- DurationObject instead. This shows the cooldown in combat, where the legacy path
	-- could only hide it once the values went secret.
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
-- Render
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
		-- Unlocked placement aid only: drag the frame without a live pick.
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

	-- Keep the cached hotkey text around whenever it's needed for display (showKeybind)
	-- or for the key-press flash matcher, otherwise the flash has nothing to compare a
	-- press against when the visible keybind is turned off.
	if NS.db.showKeybind or NS.db.flashOnKeyPress then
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

	-- The pick always shows the blue assisted highlight, a real proc overrides it
	-- with the gold proc glow. Suppressed once the frame is faded (out-of-combat
	-- alpha) so a near-transparent button doesn't flash.
	local visibleEnough = (NS.frame:GetAlpha() or 1) > 0.5
	NS.UpdateMainGlow(b, spellID, visibleEnough)

	b:Show()
end

-- Renders the button from the current pick. Called every tick from NS.UpdateNow.
function NS.RenderMain(spellID)
	local b = frame.button
	if not b then
		return
	end
	-- Unlocked with no suggestion: show a placeholder so the frame can be placed.
	if not spellID and not NS.db.locked then
		spellID = "placeholder"
	end
	UpdateButton(b, spellID)
end

-- Lightweight cooldown-only refresh (SPELL_UPDATE_COOLDOWN / ACTIONBAR_UPDATE_COOLDOWN).
-- Skips spell collection, layout, and glow logic, only updates the swipe.
function NS.UpdateCooldownsOnly()
	local f = NS.frame
	if not f or not f:IsVisible() then
		return
	end
	local b = f.button
	if b and b.spellID and b.spellID ~= "placeholder" then
		UpdateCooldownForSpell(b, b.spellID)
	end
	NS.InterruptCooldownTick()
	NS.DefensiveCooldownTick()
end
