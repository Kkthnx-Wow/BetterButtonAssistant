local _, NS = ...

-- ---------------------------------------------------------------------
-- Spell / item info helpers
--
-- Spell & item validators for the settings editors, comma-list parsing,
-- the per-spec memoized spell lists (range / defensives / gap closers),
-- the defensive health gate, and the range and usability action state.
-- ---------------------------------------------------------------------

-- File-level locals for hot-path performance (avoids NS.* table lookup overhead).
-- Core/Constants.lua loads before this file, so the cached API refs already exist.
local math_floor = math.floor
local table_concat = table.concat
local C_Spell_GetSpellInfo = NS.C_Spell_GetSpellInfo
local C_Spell_GetSpellTexture = NS.C_Spell_GetSpellTexture
local C_Spell_IsSpellUsable = NS.C_Spell_IsSpellUsable
local C_Spell_IsSpellInRange = NS.C_Spell_IsSpellInRange
local C_SpellBook_IsSpellInSpellBook = NS.C_SpellBook_IsSpellInSpellBook
local C_SpellBook_IsSpellKnown = NS.C_SpellBook_IsSpellKnown
local UnitHealthPercent = UnitHealthPercent

local BANK_PLAYER = Enum.SpellBookSpellBank.Player
local BANK_PET = Enum.SpellBookSpellBank.Pet

-- ---------------------------------------------------------------------
-- Spell ownership
-- ---------------------------------------------------------------------

-- True when the spell is in the player's spellbook. 12.0.7 signature is
-- C_SpellBook.IsSpellInSpellBook(spellID, spellBank, includeOverrides).
function NS.IsSpellInPlayerBook(spellID)
	if not spellID or not C_SpellBook_IsSpellInSpellBook then
		return false
	end
	return C_SpellBook_IsSpellInSpellBook(spellID, BANK_PLAYER, false) == true
end

-- "Does the player have this spell" for the curated defensive and gap-closer lists.
-- C_SpellBook.IsSpellKnown also covers talent-granted actives that are not in the
-- spellbook, the pet bank covers pet abilities (Spell Lock and similar).
function NS.PlayerKnowsSpell(spellID)
	if not spellID then
		return false
	end
	if C_SpellBook_IsSpellKnown and C_SpellBook_IsSpellKnown(spellID, BANK_PLAYER) then
		return true
	end
	if C_SpellBook_IsSpellInSpellBook then
		return C_SpellBook_IsSpellInSpellBook(spellID, BANK_PLAYER, false)
			or C_SpellBook_IsSpellInSpellBook(spellID, BANK_PET, false)
			or false
	end
	return false
end

-- ---------------------------------------------------------------------
-- Settings editor validators and list parsing
-- ---------------------------------------------------------------------

function NS.ValidateSpellID(spellID)
	spellID = math_floor(NS.tonumber(spellID) or 0)
	if spellID <= 0 then
		return 0, "None", false, nil
	end

	local name
	if C_Spell_GetSpellInfo then
		local info = C_Spell_GetSpellInfo(spellID)
		name = info and info.name
	end

	local texture = C_Spell_GetSpellTexture and C_Spell_GetSpellTexture(spellID)
	if name and name ~= "" then
		return spellID, name .. " (" .. spellID .. ")", true, texture
	end
	return spellID, "Unknown spell (" .. spellID .. ")", false, texture
end


function NS.ParseSpellIDList(raw)
	local ids, invalid, seen = {}, {}, {}
	if NS.type(raw) ~= "string" or raw == "" then
		return ids, invalid
	end

	for token in raw:gmatch("[^,%s]+") do
		local id = NS.tonumber(token)
		if id and id > 0 and math_floor(id) == id then
			if not seen[id] then
				ids[#ids + 1] = id
				seen[id] = true
			end
		else
			invalid[#invalid + 1] = token
		end
	end

	return ids, invalid
end

function NS.FormatSpellIDList(ids)
	if NS.type(ids) ~= "table" or #ids == 0 then
		return ""
	end

	local out = {}
	for i = 1, #ids do
		out[i] = NS.tostring(ids[i])
	end
	return table_concat(out, ", ")
end

-- Parses (and memoizes per spec) the current spec's comma/space-separated
-- spell-range list into an array of numeric spell IDs. Returns an empty array
-- when unset. The cache is wiped on spec/talent changes via ReadKeybindings.
function NS.GetSpecSpellRangeList()
	local specKey = NS.GetSpecKey()
	if not specKey then
		return nil
	end

	local cache = NS.SpecSpellRangeCache
	local cached = cache[specKey]
	if cached then
		return cached
	end

	local list = {}
	local cfg = NS.GetSpecConfig(specKey)
	local raw = cfg and cfg.spellRangeList
	if NS.ParseSpellIDList then
		list = NS.ParseSpellIDList(raw)
	end

	cache[specKey] = list
	return list
end

-- Whether the target is within range of any spell in the spec's range list.
-- Returns true / false / nil (nil = no list or no usable info).
-- IsSpellInRange: SecretArguments only, return is plain (Resources 12.0.7).
function NS.IsTargetInSpecRange()
	if not C_Spell_IsSpellInRange then
		return nil
	end
	local list = NS.GetSpecSpellRangeList()
	if not list or #list == 0 then
		return nil
	end

	local sawInfo = false
	for i = 1, #list do
		local inRange = C_Spell_IsSpellInRange(list[i], "target")
		if inRange == true then
			return true
		elseif inRange == false then
			sawInfo = true
		end
	end

	if sawInfo then
		return false
	end
	return nil
end

-- Parsed per-spec defensive spell list (comma-separated IDs in Advanced settings).
function NS.GetSpecDefensiveList()
	local specKey = NS.GetSpecKey()
	if not specKey then
		return nil
	end

	local cache = NS.SpecDefensiveCache
	local cached = cache[specKey]
	if cached then
		return cached
	end

	-- A per-spec override list wins when the player has set one. Otherwise fall
	-- back to the built-in defaults for this spec so the tracker works with no setup.
	local cfg = NS.GetSpecConfig(specKey)
	local raw = cfg and cfg.defensiveSpellList
	local list = NS.ParseSpellIDList and NS.ParseSpellIDList(raw) or {}
	if #list == 0 and NS.ResolveDefaultDefensives then
		list = NS.ResolveDefaultDefensives()
	end

	cache[specKey] = list
	return list
end

-- Health gate for defensives. UnitHealth and UnitHealthPercent are SecretReturns
-- in 12.x, so the old compare-in-Lua gate always failed open and the threshold
-- did nothing. The gate is now a step curve: UnitHealthPercent evaluates it in
-- the engine and the secret result goes straight to the glow's alpha, never into
-- a Lua branch. Returns nil when the gate is off or the APIs are missing, which
-- callers treat as "always show". One curve per threshold value, built on demand.
local healthGateCurves = {}
function NS.GetDefensiveHealthAlpha(threshold)
	threshold = threshold or 0
	if threshold <= 0 or not UnitHealthPercent or not NS.C_CurveUtil or not NS.C_CurveUtil.CreateCurve then
		return nil
	end
	local stepType = Enum and Enum.LuaCurveType and Enum.LuaCurveType.Step
	if not stepType then
		return nil
	end
	local curve = healthGateCurves[threshold]
	if not curve then
		curve = NS.C_CurveUtil.CreateCurve()
		curve:SetType(stepType)
		-- Input is health as 0..1. Alpha 1 up to the threshold, 0 above it.
		curve:AddPoint(0, 1)
		curve:AddPoint(threshold / 100 + 0.0001, 0)
		healthGateCurves[threshold] = curve
	end
	-- The curve result is secret, so callers can't test it. The plain second
	-- return says whether a gate applies at all.
	return UnitHealthPercent("player", true, curve), true
end

-- Whether a configured defensive should pulse the kick-now glow: off cooldown,
-- usable (not greyed unusable). The health gate is applied as glow alpha, see
-- NS.GetDefensiveHealthAlpha.
function NS.ShouldSuggestDefensive(spellID)
	if not spellID then
		return false
	end

	local state = NS.GetActionState(spellID, "player")
	if state == "unusable" then
		return false
	end

	return true
end

-- Parsed per-spec gap-closer spell list (comma-separated IDs in Advanced settings).
function NS.GetSpecGapCloserList()
	local specKey = NS.GetSpecKey()
	if not specKey then
		return nil
	end

	local cache = NS.SpecGapCloserCache
	local cached = cache[specKey]
	if cached then
		return cached
	end

	local list = {}
	local cfg = NS.GetSpecConfig(specKey)
	local raw = cfg and cfg.gapCloserSpellList
	if NS.ParseSpellIDList then
		list = NS.ParseSpellIDList(raw)
	end

	cache[specKey] = list
	return list
end

-- True when the current target sits beyond melee reach, so a gap closer is worth
-- surfacing. Reads the Range module's yard band (LibRangeCheck, item fallback). A nil
-- band means "can't measure", we fail SAFE (return false) so we never nag with a gap
-- closer when the distance is actually unknown. minR is the band's lower bound, so
-- minR >= meleeYards means the target is definitely at/past melee, not straddling it.
function NS.IsTargetBeyondMelee()
	local yards = (NS.db and NS.db.gapCloserMeleeYards) or 5
	if not NS.Range or not NS.Range.GetTargetRange then
		return false
	end
	local minR = NS.Range.GetTargetRange()
	return minR ~= nil and minR >= yards
end

-- ---------------------------------------------------------------------
-- Action state (range and usability)
--
-- The suggestion is keyed off a spellID, so we read the spell-level state,
-- C_Spell.IsSpellUsable (isUsable, insufficientPower) and C_Spell.IsSpellInRange
-- (true, false, or nil). The returned state string is one of "normal", "oor",
-- "oom", "unusable".
-- ---------------------------------------------------------------------
function NS.GetActionState(spellID, unit)
	if not spellID then
		return "normal", true, false, false
	end

	-- Usability + power. Default to usable if the API is unavailable so we never
	-- grey out a perfectly castable suggestion on an older client.
	local isUsable, notEnoughMana = true, false
	if C_Spell_IsSpellUsable then
		isUsable, notEnoughMana = C_Spell_IsSpellUsable(spellID)
	end

	-- Range: IsSpellInRange returns true (in range), false (out of range), or nil
	-- (no valid range check, like no target or a spell with no range). Only an
	-- explicit false counts as out of range.
	local outOfRange = false
	if C_Spell_IsSpellInRange then
		local inRange = C_Spell_IsSpellInRange(spellID, unit)
		-- Explicit false only, nil means "no valid range check".
		outOfRange = inRange == false
	end

	-- IsSpellUsable: SecretArguments only, returns are plain (Resources 12.0.7).
	local state
	if isUsable then
		state = outOfRange and "oor" or "normal"
	else
		state = notEnoughMana and "oom" or "unusable"
	end

	return state, isUsable, notEnoughMana, outOfRange
end
