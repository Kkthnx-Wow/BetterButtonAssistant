local _, NS = ...

-- ---------------------------------------------------------------------
-- Cooldown rendering
--
-- Secret-safe cooldown swipes (SafeSetCooldown detect-and-skip, duration
-- objects on Midnight), the action-slot memo, shared readiness rendering
-- for companion icons, and the countdown-text font stack.
-- ---------------------------------------------------------------------

-- Midnight (12.0) secret-value detector, nil on pre-Midnight clients (no-op guard).
local issecretvalue = NS.issecretvalue

-- Midnight build 66562+ secret-safe cooldown APIs (cached for the per-tick path).
-- These are nil on older clients, the cooldown code falls back to SetCooldown there.
local C_ActionBar_GetActionCooldown = NS.C_ActionBar_GetActionCooldown
local C_ActionBar_GetActionCooldownDuration = NS.C_ActionBar_GetActionCooldownDuration
local C_Spell_GetSpellCooldownDuration = NS.C_Spell_GetSpellCooldownDuration

local math_floor = NS.math_floor

function NS.SafeSetCooldown(cooldown, startTime, duration, modRate)
	if not startTime or not duration then
		cooldown:Hide()
		return false
	end

	-- Midnight marks combat cooldown times secret. Cooldown:SetCooldown rejects
	-- secret args from tainted code, so detect-and-skip up front: this is the
	-- primary guard the secret-values guide recommends over a per-tick pcall.
	-- (Out of combat the values aren't secret, so the swipe still draws normally.)
	if issecretvalue and (issecretvalue(startTime) or issecretvalue(duration) or (modRate and issecretvalue(modRate))) then
		cooldown:Hide()
		return false
	end

	if modRate then
		cooldown:SetCooldown(startTime, duration, modRate)
	else
		cooldown:SetCooldown(startTime, duration)
	end
	cooldown:Show()
	return true
end

-- Resolves (and memoizes) an action-bar slot holding the given spell. The slot is
-- cached in NS.ActionSlotCache (false = "not on a bar") so the per-tick cooldown
-- path never re-scans bars or allocates the FindSpellActionButtons result table.
-- The cache is wiped on the same bar/binding/form/spec events as the keybind cache.
function NS.ResolveActionSlot(spellID)
	local cache = NS.ActionSlotCache
	local cached = cache[spellID]
	if cached ~= nil then
		return cached or nil
	end

	local slot = false
	if NS.C_ActionBar_FindSpellActionButtons then
		local baseID = NS.FindBaseSpellByID(spellID) or spellID
		local slots = NS.C_ActionBar_FindSpellActionButtons(baseID)
		if (not slots or #slots == 0) then
			local canCompare = not (issecretvalue and (issecretvalue(baseID) or issecretvalue(spellID)))
			if canCompare and baseID ~= spellID then
				slots = NS.C_ActionBar_FindSpellActionButtons(spellID)
			end
		end
		if slots and slots[1] then
			slot = slots[1]
		end
	end

	cache[spellID] = slot
	return slot or nil
end

function NS.GetActionCooldownForSpell(spellID)
	if not NS.GetActionCooldown then
		return
	end

	local slot = NS.ResolveActionSlot(spellID)
	if not slot then
		return
	end

	return NS.GetActionCooldown(slot)
end

function NS.GetSpellCooldownForDisplay(spellID)
	local startTime, duration, enable, modRate = NS.GetActionCooldownForSpell(spellID)
	if duration then
		return startTime, duration, enable, modRate
	end

	-- Midnight can return secret C_Spell cooldown values from assisted-combat
	-- spell IDs, passing those to Cooldown:SetCooldown taints and errors.
	if NS.IS_MIDNIGHT or not NS.C_Spell_GetSpellCooldown then
		return
	end

	local cd = NS.C_Spell_GetSpellCooldown(spellID)
	if cd and cd.duration and cd.duration > 0 then
		return cd.startTime, cd.duration, cd.isEnabled, cd.modRate
	end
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
	return math.max(6, math_floor(iconSize * COOLDOWN_TEXT_FACTOR * scale + 0.5))
end

-- Midnight cooldown digits may live on GetRegions(), not GetCountdownFontString().
-- Cache Cooldown.Text = Cooldown:GetRegions() at frame build time.
local function ResolveCooldownText(cooldown)
	if not cooldown then
		return nil
	end
	if cooldown._bbaCooldownText then
		return cooldown._bbaCooldownText
	end
	if cooldown.Text then
		cooldown._bbaCooldownText = cooldown.Text
		return cooldown.Text
	end
	if cooldown.GetCountdownFontString then
		local fs = cooldown:GetCountdownFontString()
		if fs then
			cooldown._bbaCooldownText = fs
			cooldown.Text = fs
			return fs
		end
	end
	if cooldown.GetRegions then
		local num = cooldown.GetNumRegions and cooldown:GetNumRegions() or 0
		if num > 0 then
			for i = 1, num do
				local r = select(i, cooldown:GetRegions())
				if r and r.GetObjectType and r:GetObjectType() == "FontString" then
					cooldown._bbaCooldownText = r
					cooldown.Text = r
					return r
				end
			end
		end
		local fs = cooldown:GetRegions()
		if fs and fs.GetObjectType and fs:GetObjectType() == "FontString" then
			cooldown._bbaCooldownText = fs
			cooldown.Text = fs
			return fs
		end
	end
	return nil
end

function NS.BindCooldownText(cooldown)
	ResolveCooldownText(cooldown)
end

function NS.ApplyCooldownTextAppearance(cooldown, iconSize, opts)
	if not cooldown then
		return
	end
	opts = opts or {}
	iconSize = iconSize or 40
	local fontSize = CooldownFontSizeForIcon(iconSize)
	if not opts.force and cooldown._bbaCooldownTextKey == fontSize then
		return
	end

	local function applyNow()
		local fs = ResolveCooldownText(cooldown)
		if not fs then
			cooldown._bbaCooldownTextKey = nil
			return
		end

		cooldown._bbaCooldownTextKey = fontSize
		-- Keep the FontString's own font and flags, only resize it.
		local path, _, flags = fs:GetFont()
		if not path then
			path, _, flags = NumberFontNormal:GetFont()
		end
		fs:SetFont(path or "Fonts\\FRIZQT__.TTF", fontSize, flags or "OUTLINE")
		if fs.SetTextScale then
			fs:SetTextScale(1)
		end
	end

	if opts.defer then
		NS.C_Timer_After(0, applyNow)
	else
		applyNow()
		if not cooldown._bbaCooldownText then
			NS.C_Timer_After(0, applyNow)
		end
	end
end

local function RefreshCooldownFontForFrame(frame, isMain)
	if not frame or not frame.cooldown or not frame.cooldown:IsShown() then
		return
	end
	if not isMain and not (NS.db and NS.db.companionCooldownNumbers) then
		return
	end
	NS.ApplyCooldownTextAppearance(frame.cooldown, frame:GetWidth() or (NS.db and NS.db.buttonSize) or 40, {
		isMain = isMain,
		force = true,
		defer = true,
	})
end

function NS.RefreshMainCooldownFont(b)
	RefreshCooldownFontForFrame(b, true)
end

function NS.RefreshCompanionCooldownFont(frame)
	RefreshCooldownFontForFrame(frame, false)
end

-- Blizzard's CooldownFrameTemplate ships a fixed small countdown font, scale it with
-- the icon so large buttons don't show tiny "12.3" text lost in the swipe.
function NS.ApplyCooldownFontSize(cooldown, size, isMain)
	NS.ApplyCooldownTextAppearance(cooldown, size, { isMain = isMain })
end

-- ---------------------------------------------------------------------
-- Companion readiness rendering
-- ---------------------------------------------------------------------

-- Shared secret-safe cooldown swipe renderer for the companion icons (interrupt +
-- trinket/queue/defensive). Renders the swipe onto `cd` and returns readiness:
--   true  = ready (off cooldown)
--   false = on cooldown
--   nil   = unknown (off-bar on Midnight, where reading the number isn't secret-safe)
function NS.RenderCooldownReadiness(cd, spellID)
	if not cd then
		return nil
	end
	if not spellID then
		cd:Clear()
		cd:Hide()
		return nil
	end

	local slot = NS.ResolveActionSlot(spellID)
	if slot and C_ActionBar_GetActionCooldown then
		local info = C_ActionBar_GetActionCooldown(slot)
		if info then
			if info.isActive then
				if C_ActionBar_GetActionCooldownDuration then
					cd:SetCooldownFromDurationObject(C_ActionBar_GetActionCooldownDuration(slot))
				end
				cd:Show()
				NS.RefreshCompanionCooldownFont(cd:GetParent())
				return false
			end
			cd:Clear()
			cd:Hide()
			return true
		end
	end

	-- Spell-based path (Midnight): GetSpellCooldownDuration has MayReturnNothing=true:
	-- nil = spell is NOT on cooldown (ready), non-nil DurationObject = on cooldown.
	-- This lets us return confirmed true/false readiness from the off-bar path instead
	-- of the previous nil-always fallback that caused false-positive interrupt glows
	-- when the spell was clearly on CD (swipe showed) but readiness was reported unknown.
	if C_Spell_GetSpellCooldownDuration then
		local ok, durObj = NS.pcall(C_Spell_GetSpellCooldownDuration, spellID)
		if ok then
			if durObj ~= nil then
				-- Non-nil DurationObject = spell IS on cooldown.
				cd:SetCooldownFromDurationObject(durObj)
				cd:Show()
				NS.RefreshCompanionCooldownFont(cd:GetParent())
				return false
			else
				-- nil = no active cooldown = spell is ready.
				cd:Clear()
				cd:Hide()
				return true
			end
		end
	end

	-- Pre-Midnight only: cooldown numbers are never secret, so off-bar readiness is
	-- safe to compute. On Midnight we deliberately don't read them (see Constants).
	if not NS.IS_MIDNIGHT and NS.C_Spell_GetSpellCooldown then
		local sc = NS.C_Spell_GetSpellCooldown(spellID)
		if sc and sc.duration ~= nil then
			local onCd = sc.duration > 1.5 and (sc.startTime or 0) > 0
			if onCd then
				if sc.startTime and sc.duration then
					NS.SafeSetCooldown(cd, sc.startTime, sc.duration, sc.modRate)
				end
				return false
			end
			cd:Clear()
			cd:Hide()
			return true
		end
	end

	return nil
end
