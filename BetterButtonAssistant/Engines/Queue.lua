local _, NS = ...

-- ---------------------------------------------------------------------
-- Assisted Combat queue engine (data only, no frames)
--
-- Composes the full display queue each tick:
--   position 1  = C_AssistedCombat.GetNextCastSpell (live priority, 3-tier
--                 fallback + per-spec moving override — the proven 1.1.0 path)
--   positions 2+ = C_AssistedCombat.GetRotationSpells re-ordered locally:
--                 spells with an active proc glow float to the front (the
--                 glow set is event-driven via SPELL_ACTIVATION_OVERLAY_*,
--                 so ordering is stable between events); everything else
--                 keeps Blizzard's rotation order. The current pick (and
--                 its display variant) is skipped so it never appears twice.
--
-- NOTE (deliberate): there is no "sink on-cooldown spells to the back"
-- pass. On Midnight, cooldown *remaining* is secret, so the only readable
-- signal is the slot's boolean isActive — which is also true during every
-- GCD, and sorting on it would shuffle the whole tail once per global.
-- On-cooldown state is conveyed visually instead (the queue bar dims
-- confirmed-on-CD icons).
--
-- Blink prevention: if Blizzard returns nothing mid-combat (transient API
-- hiccups during heavy combat), the last good queue is re-emitted for up
-- to RETAIN_SECONDS instead of flashing the bar empty.
--
-- Fires BBA_QUEUE_UPDATED (composition changed) for interested modules;
-- the per-tick render path just uses the returned table directly.
-- ---------------------------------------------------------------------

local C_Spell_GetSpellInfo = NS.C_Spell_GetSpellInfo
local GetTime = NS.GetTime
-- Midnight (12.0) secret-value detector; nil on pre-Midnight clients (no-op guard).
local issecretvalue = NS.issecretvalue

local Queue = {}
NS.Queue = Queue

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

-- ---------------------------------------------------------------------
-- Composition
-- ---------------------------------------------------------------------

local RETAIN_SECONDS = 0.5

-- Reused scratch tables — the composer runs ~8x/sec, so no per-tick garbage.
local composed = {}
local procBucket = {}
local normalBucket = {}
local lastGood = {}
local lastGoodAt = 0
local lastEmitted = {}

-- True when `sid` is the primary pick or its current display/override variant
-- (a rotation entry can list the base spell while the pick is the override).
-- Secret-safe: SpellIDChanged handles every secret/plain combination.
local function MatchesPrimary(sid, primary, displayPrimary)
	if primary ~= nil and not NS.SpellIDChanged(sid, primary) then
		return true
	end
	if displayPrimary ~= nil and not NS.SpellIDChanged(sid, displayPrimary) then
		return true
	end
	return false
end

local function CopyInto(dst, src)
	NS.wipe(dst)
	for i = 1, #src do
		dst[i] = src[i]
	end
end

-- Composes (and memoizes into a reused table) the display queue, maxLen spells
-- total including the primary. Returns the composed array; do not retain it
-- across ticks — it is reused.
function Queue.Compose(maxLen)
	maxLen = maxLen or 1
	NS.wipe(composed)

	local primary = NS.CollectNextSpell()
	if primary then
		composed[1] = primary
	end

	if maxLen > 1 and NS.C_AssistedCombat_GetRotationSpells then
		local rotation = NS.C_AssistedCombat_GetRotationSpells()
		if rotation and #rotation > 0 then
			-- The primary's display variant, resolved once (never on secret IDs).
			local displayPrimary
			if primary and not (issecretvalue and issecretvalue(primary)) and NS.GetDisplaySpellID then
				local dp = NS.GetDisplaySpellID(primary)
				if dp and dp ~= primary then
					displayPrimary = dp
				end
			end

			NS.wipe(procBucket)
			NS.wipe(normalBucket)
			for i = 1, #rotation do
				local sid = rotation[i]
				if NS.AcceptSpellID(sid) and not MatchesPrimary(sid, primary, displayPrimary) then
					-- Secret IDs can't be looked up in the glow set; they keep rotation order.
					if not (issecretvalue and issecretvalue(sid)) and NS.IsSpellGlowing and NS.IsSpellGlowing(sid) then
						procBucket[#procBucket + 1] = sid
					else
						normalBucket[#normalBucket + 1] = sid
					end
				end
			end

			for i = 1, #procBucket do
				if #composed >= maxLen then
					break
				end
				composed[#composed + 1] = procBucket[i]
			end
			for i = 1, #normalBucket do
				if #composed >= maxLen then
					break
				end
				composed[#composed + 1] = normalBucket[i]
			end
		end
	end

	-- Blink prevention: an empty read mid-combat within the retention window
	-- re-emits the last good queue instead of flashing the bar empty.
	local now = GetTime()
	if #composed == 0 then
		if #lastGood > 0 and NS.UnitAffectingCombat("player") and (now - lastGoodAt) < RETAIN_SECONDS then
			return lastGood
		end
		NS.wipe(lastGood)
	else
		CopyInto(lastGood, composed)
		lastGoodAt = now
	end

	-- Broadcast only when the composition actually changed (secret-safe compare).
	local changed = #composed ~= #lastEmitted
	if not changed then
		for i = 1, #composed do
			if NS.SpellIDChanged(composed[i], lastEmitted[i]) then
				changed = true
				break
			end
		end
	end
	if changed then
		CopyInto(lastEmitted, composed)
		NS.Fire("BBA_QUEUE_UPDATED", composed)
	end

	return composed
end
