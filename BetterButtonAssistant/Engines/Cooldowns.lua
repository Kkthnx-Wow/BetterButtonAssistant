local _, NS = ...

-- ---------------------------------------------------------------------
-- Cooldown rendering
--
-- Secret-safe cooldown state (NeverSecret isActive + DurationObjects), the
-- action-slot memo, shared readiness rendering for companion icons, and the
-- countdown-text font stack.
-- ---------------------------------------------------------------------

-- Midnight (12.0) secret-value detector.
local issecretvalue = NS.issecretvalue

local C_ActionBar_FindSpellActionButtons = NS.C_ActionBar_FindSpellActionButtons
local C_ActionBar_GetActionCooldown = NS.C_ActionBar_GetActionCooldown
local C_ActionBar_GetActionCooldownDuration = NS.C_ActionBar_GetActionCooldownDuration
local C_Spell_GetSpellCooldown = NS.C_Spell_GetSpellCooldown
local C_Spell_GetSpellCooldownDuration = NS.C_Spell_GetSpellCooldownDuration
local FindBaseSpellByID = NS.FindBaseSpellByID

local math_floor = NS.math_floor
local math_max = math.max
local select = select

-- Clears and hides a cooldown and keeps the show-transition flag in step, so the
-- next show resizes the countdown digits again. Every hide path goes through here.
function NS.ClearCooldown(cooldown)
	cooldown:Clear()
	cooldown:Hide()
	cooldown._bbaSwipeOn = false
end

-- Plain-number SetCooldown for values the addon computed itself (the player's own
-- cast timing). Anything secret is refused up front, because SetCooldown rejects
-- secret arguments from tainted code with a Lua error.
function NS.SafeSetCooldown(cooldown, startTime, duration)
	if issecretvalue and (issecretvalue(startTime) or issecretvalue(duration)) then
		NS.ClearCooldown(cooldown)
		return false
	end
	if not startTime or not duration then
		NS.ClearCooldown(cooldown)
		return false
	end
	cooldown:SetCooldown(startTime, duration)
	NS.ShowCooldownWithFont(cooldown)
	return true
end

-- Resolves (and memoizes) an action-bar slot holding the given spell. The slot is
-- cached in NS.ActionSlotCache (false = "not on a bar") so the per-tick cooldown
-- path never re-scans bars or allocates the FindSpellActionButtons result table.
-- The cache is wiped on the same bar/binding/form/spec events as the keybind cache.
function NS.ResolveActionSlot(spellID)
	-- A secret ID can't be a table key, so it is never memoized.
	if not spellID or (issecretvalue and issecretvalue(spellID)) then
		return nil
	end
	local cache = NS.ActionSlotCache
	local cached = cache[spellID]
	if cached ~= nil then
		return cached or nil
	end

	local slot = false
	if C_ActionBar_FindSpellActionButtons then
		local baseID = FindBaseSpellByID and FindBaseSpellByID(spellID) or spellID
		local slots = C_ActionBar_FindSpellActionButtons(baseID)
		if (not slots or #slots == 0) and baseID ~= spellID then
			slots = C_ActionBar_FindSpellActionButtons(spellID)
		end
		if slots and slots[1] then
			slot = slots[1]
		end
	end

	cache[spellID] = slot
	return slot or nil
end

-- Cooldown state for a spell without reading any secret number:
--   true, durObj = on cooldown (durObj feeds SetCooldownFromDurationObject)
--   false        = not on cooldown
--   nil          = unknown (spell not found)
-- Gate is SpellCooldownInfo.isActive, NeverSecret in 12.0.7 for both the action-slot
-- and the spell form. The action slot is preferred because it reflects exactly what
-- the bar button shows (charges, overrides). Both include the GCD, like the bar,
-- unless ignoreGCD is set. Companions pass it so a ready spell does not read as
-- on cooldown (dim, glow off) for every GCD. isOnGCD is NeverSecret but nilable,
-- and only exactly true counts.
function NS.GetCooldownState(spellID, ignoreGCD)
	if not spellID then
		return nil
	end
	local slot = NS.ResolveActionSlot(spellID)
	if slot and C_ActionBar_GetActionCooldown then
		local info = C_ActionBar_GetActionCooldown(slot)
		if info then
			if info.isActive and not (ignoreGCD and info.isOnGCD == true) then
				return true, C_ActionBar_GetActionCooldownDuration and C_ActionBar_GetActionCooldownDuration(slot, ignoreGCD and true or false)
			end
			return false
		end
	end
	if C_Spell_GetSpellCooldown then
		local info = C_Spell_GetSpellCooldown(spellID)
		if info then
			if info.isActive and not (ignoreGCD and info.isOnGCD == true) then
				return true, C_Spell_GetSpellCooldownDuration and C_Spell_GetSpellCooldownDuration(spellID, ignoreGCD and true or false)
			end
			return false
		end
	end
	return nil
end

-- ---------------------------------------------------------------------
-- Countdown text (fonts + scaling)
-- ---------------------------------------------------------------------

-- Countdown digits scale with the icon: fontSize = iconSize * factor * user
-- scale. The user scale is the Cooldown Text Scale slider, so people can size
-- the numbers to taste without the addon guessing per icon.
local COOLDOWN_TEXT_FACTOR = 0.28

local function CooldownFontSizeForIcon(iconSize)
	iconSize = iconSize or 40
	local scale = (NS.db and NS.db.cooldownTextScale) or 1.0
	return math_max(6, math_floor(iconSize * COOLDOWN_TEXT_FACTOR * scale + 0.5))
end

-- The countdown digits are a FontString region of the Cooldown frame. Prefer
-- GetCountdownFontString, fall back to scanning regions. Cached on the frame.
local function ResolveCooldownText(cooldown)
	if cooldown._bbaCooldownText then
		return cooldown._bbaCooldownText
	end
	local fs = cooldown.Text
	if not fs and cooldown.GetCountdownFontString then
		fs = cooldown:GetCountdownFontString()
	end
	if not fs then
		for i = 1, cooldown:GetNumRegions() do
			local r = select(i, cooldown:GetRegions())
			if r and r:GetObjectType() == "FontString" then
				fs = r
				break
			end
		end
	end
	if fs then
		cooldown._bbaCooldownText = fs
		cooldown.Text = fs
	end
	return fs
end

function NS.BindCooldownText(cooldown)
	if cooldown then
		ResolveCooldownText(cooldown)
	end
end

-- Resizes the countdown FontString, keeping its own font face and flags.
-- Returns false when the FontString doesn't exist yet.
local function ApplyCooldownFontNow(cooldown, fontSize)
	local fs = ResolveCooldownText(cooldown)
	if not fs then
		cooldown._bbaCooldownTextKey = nil
		return false
	end
	cooldown._bbaCooldownTextKey = fontSize
	local path, _, flags = fs:GetFont()
	if not path then
		path, _, flags = NumberFontNormal:GetFont()
	end
	fs:SetFont(path or "Fonts\\FRIZQT__.TTF", fontSize, flags or "OUTLINE")
	if fs.SetTextScale then
		fs:SetTextScale(1)
	end
	return true
end

-- Sizes the countdown digits for an icon. force skips the "already this size" check.
function NS.ApplyCooldownTextAppearance(cooldown, iconSize, force)
	if not cooldown then
		return
	end
	local fontSize = CooldownFontSizeForIcon(iconSize)
	if not force and cooldown._bbaCooldownTextKey == fontSize then
		return
	end
	if not ApplyCooldownFontNow(cooldown, fontSize) then
		-- The countdown FontString can appear a frame after the template builds.
		NS.C_Timer_After(0, function()
			ApplyCooldownFontNow(cooldown, fontSize)
		end)
	end
end

-- Runs when a cooldown goes from hidden to shown. Deferred one frame so it runs
-- after the template's own show handling, forced because the template may have
-- reset the font. This used to be an OnShow hook, but since 12.1.x a Cooldown with
-- any addon script handler refuses secret DurationObjects, so the cooldown frames
-- carry no scripts and the render path calls this on the show transition instead.
local function RefreshCooldownFontForFrame(frame, isMain)
	if not frame or not frame.cooldown then
		return
	end
	if not isMain and not (NS.db and NS.db.companionCooldownNumbers) then
		return
	end
	local cooldown = frame.cooldown
	local size = frame:GetWidth() or (NS.db and NS.db.buttonSize) or 40
	NS.C_Timer_After(0, function()
		if cooldown._bbaSwipeOn then
			ApplyCooldownFontNow(cooldown, CooldownFontSizeForIcon(size))
		end
	end)
end

-- Records which icon owns a cooldown so the show transition can resize its digits.
-- Plain fields on the cooldown, never a script handler (see above).
function NS.RegisterCooldownFontHost(cooldown, host, isMain)
	if cooldown then
		cooldown._bbaFontHost = host
		cooldown._bbaFontIsMain = isMain and true or false
	end
end

-- IsShown() on a Cooldown holding a secret duration returns a secret boolean, so
-- the show transition is tracked in a plain field the render paths keep current.
local function ShowCooldown(cd)
	cd:Show()
	local wasOn = cd._bbaSwipeOn
	cd._bbaSwipeOn = true
	if not wasOn and cd._bbaFontHost then
		RefreshCooldownFontForFrame(cd._bbaFontHost, cd._bbaFontIsMain)
	end
end
-- SafeSetCooldown above is defined before this local exists.
NS.ShowCooldownWithFont = ShowCooldown

-- Blizzard's CooldownFrameTemplate ships a fixed small countdown font, scale it with
-- the icon so large buttons don't show tiny "12.3" text lost in the swipe.
function NS.ApplyCooldownFontSize(cooldown, size)
	NS.ApplyCooldownTextAppearance(cooldown, size)
end

-- ---------------------------------------------------------------------
-- Swipe rendering
-- ---------------------------------------------------------------------

-- Draws the swipe for a spell from its DurationObject, or clears it. Returns the
-- tri-state from NS.GetCooldownState. The font refresh only runs on the hidden to
-- shown transition, so the per-tick path never schedules timers.
function NS.RenderSpellCooldown(cd, spellID, ignoreGCD)
	local active, durObj = NS.GetCooldownState(spellID, ignoreGCD)
	if active and durObj then
		cd:SetCooldownFromDurationObject(durObj)
		ShowCooldown(cd)
	else
		NS.ClearCooldown(cd)
	end
	return active
end

-- Companion readiness (interrupt, soothe, defensives, gap closer). Renders the
-- swipe onto `cd` and returns:
--   true  = ready (off cooldown)
--   false = on cooldown
--   nil   = unknown (no spell, or the spell was not found)
-- Callers that light a glow must require `== true` so unknown never reads as ready.
function NS.RenderCooldownReadiness(cd, spellID)
	if not cd then
		return nil
	end
	if not spellID then
		NS.ClearCooldown(cd)
		return nil
	end
	local active = NS.RenderSpellCooldown(cd, spellID, true)
	if active == nil then
		return nil
	end
	return not active
end
