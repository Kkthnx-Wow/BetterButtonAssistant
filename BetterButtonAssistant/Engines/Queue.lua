local _, NS = ...

-- ---------------------------------------------------------------------
-- Assisted Combat queue engine
--
-- CollectNextSpell: the current suggestion (3-tier API fallback, moving
-- override applied). CollectRotationQueue: the upcoming-spell preview.
-- Phase D rebuilds this into the queue-first engine (local re-ordering,
-- last-good retention, BBA_QUEUE_UPDATED broadcasts); the collection
-- logic below is the proven 1.1.0 behavior, moved intact.
-- ---------------------------------------------------------------------

local C_Spell_GetSpellInfo = NS.C_Spell_GetSpellInfo
-- Midnight (12.0) secret-value detector; nil on pre-Midnight clients (no-op guard).
local issecretvalue = NS.issecretvalue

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

function NS.CollectNextSpell()
	local checkVisible = NS.db.checkVisibleButton and true or false

	-- Returns sid when it's a usable spell ID: non-zero, or secret (can't compare to 0).
	local function AcceptSpellID(sid)
		return NS.AcceptSpellID and NS.AcceptSpellID(sid)
	end

	-- 1. Main Recommendation (The "One-Punch" logic that worked before)
	if NS.C_AssistedCombat_GetNextCastSpell then
		local ok, sid = NS.SafeCallAssisted(NS.C_AssistedCombat_GetNextCastSpell, checkVisible)
		if ok and AcceptSpellID(sid) then
			return ApplyMovingOverride(sid)
		end
	end

	-- 2. Highlights (Cyan highlights from the Assisted Combat menu)
	if NS.C_AssistedCombat_GetRotationSpells then
		local spells = NS.C_AssistedCombat_GetRotationSpells()
		if AcceptSpellID(spells and spells[1]) then
			return ApplyMovingOverride(spells[1])
		end
	end

	-- 3. Last Resort (12.0.0 specific recommendation)
	if NS.C_AssistedCombat_GetActionSpell then
		local sid = NS.C_AssistedCombat_GetActionSpell()
		if AcceptSpellID(sid) then
			return ApplyMovingOverride(sid)
		end
	end

	return nil
end

-- Upcoming rotation preview from Blizzard's assisted-combat list (same order as
-- AssistedCombatManager.rotationSpells / C_AssistedCombat.GetRotationSpells).
-- Starts after the current next-cast pick when it appears in the list; otherwise
-- skips the first entry (usually the same as the main suggestion).
function NS.CollectRotationQueue(maxCount, primarySpellID)
	maxCount = maxCount or 3
	if maxCount <= 0 or not NS.C_AssistedCombat_GetRotationSpells then
		return nil
	end

	local rotation = NS.C_AssistedCombat_GetRotationSpells()
	if not rotation or #rotation == 0 then
		return nil
	end

	local startIdx = 1
	if primarySpellID and NS.AcceptSpellID(primarySpellID) and not (issecretvalue and issecretvalue(primarySpellID)) then
		local displayPrimary = NS.GetDisplaySpellID and NS.GetDisplaySpellID(primarySpellID) or primarySpellID
		for i = 1, #rotation do
			local sid = rotation[i]
			if not (issecretvalue and issecretvalue(sid)) then
				if sid == primarySpellID or sid == displayPrimary then
					startIdx = i + 1
					break
				end
			end
		end
	else
		startIdx = 2
	end

	local out = {}
	for i = startIdx, #rotation do
		local sid = rotation[i]
		if NS.AcceptSpellID(sid) then
			out[#out + 1] = sid
			if #out >= maxCount then
				break
			end
		end
	end

	return #out > 0 and out or nil
end
