local _, NS = ...

-- ---------------------------------------------------------------------
-- Suggestion picker
--
-- Works out the single spell to show on the main button, the one Blizzard's
-- Assisted Combat wants you to cast next. Three-tier fallback so it always
-- returns something usable, with the per-spec moving override applied on top.
-- ---------------------------------------------------------------------

local C_Spell_GetSpellInfo = NS.C_Spell_GetSpellInfo
-- Midnight (12.0) secret-value detector, nil on pre-Midnight clients (no-op guard).
local issecretvalue = NS.issecretvalue

-- While moving, swap a cast-time pick for the per-spec instant fallback. Instant
-- picks are left alone. Secret spell IDs are passed through untouched.
local function ApplyMovingOverride(spellID)
	if not spellID or not NS.playerIsMoving then
		return spellID
	end

	local cfg = NS.GetSpecConfig and NS.GetSpecConfig()
	if not cfg or not cfg.movingOverrideEnabled then
		return spellID
	end

	local fallback = NS.tonumber(cfg.movingOverrideSpellID) or 0
	if fallback <= 0 then
		return spellID
	end

	if issecretvalue and (issecretvalue(spellID) or issecretvalue(fallback)) then
		return spellID
	end

	local castTime = 0
	if C_Spell_GetSpellInfo then
		local info = C_Spell_GetSpellInfo(spellID)
		castTime = (info and info.castTime) or 0
	end

	if castTime > 0 then
		return fallback
	end
	return spellID
end

-- File-level so the per-tick pick doesn't build a closure every call.
local function AcceptSpellID(sid)
	return NS.AcceptSpellID and NS.AcceptSpellID(sid)
end

-- The rotation list only changes with spec, talents or spells, and the API builds
-- a fresh table per call. Cached until Blizzard says it changed.
local rotationSpells

function NS.InvalidateRotationSpells()
	rotationSpells = nil
end

function NS.CollectNextSpell()
	local checkVisible = NS.db.checkVisibleButton and true or false

	-- 1. The live next-cast pick.
	if NS.C_AssistedCombat_GetNextCastSpell then
		local ok, sid = NS.SafeCallAssisted(NS.C_AssistedCombat_GetNextCastSpell, checkVisible)
		if ok and AcceptSpellID(sid) then
			return ApplyMovingOverride(sid)
		end
	end

	-- 2. First entry of the rotation list.
	if NS.C_AssistedCombat_GetRotationSpells then
		local spells = rotationSpells
		if spells == nil then
			spells = NS.C_AssistedCombat_GetRotationSpells() or false
			rotationSpells = spells
		end
		if AcceptSpellID(spells and spells[1]) then
			return ApplyMovingOverride(spells[1])
		end
	end

	-- 3. Last resort (12.0.0 action-spell recommendation).
	if NS.C_AssistedCombat_GetActionSpell then
		local sid = NS.C_AssistedCombat_GetActionSpell()
		if AcceptSpellID(sid) then
			return ApplyMovingOverride(sid)
		end
	end

	return nil
end
