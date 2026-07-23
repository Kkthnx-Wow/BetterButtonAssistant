local _, NS = ...

-- ---------------------------------------------------------------------
-- Client compatibility / safety guards
--
-- Home of the Midnight (12.0) secret-value guard helpers and the pcall
-- wrappers around Assisted Combat APIs. Phase B adds the probe-once
-- capability flags (NS.Caps.*) plus SafeSetCooldown/SetAlphaFromBoolean
-- extracted from the main file.
-- ---------------------------------------------------------------------

-- Midnight (12.0) secret-value detector; nil on pre-Midnight clients (no-op guard).
local issecretvalue = NS.issecretvalue

function NS.SafeCallAssisted(fn, arg)
	if not fn then
		return false
	end

	-- Single protected call. GetNextCastSpell is a documented, stable API; the
	-- pcall is only here to swallow rare transient errors (e.g. mid spec swap)
	-- without breaking the ~8/sec update tick.
	local ok, a, b, c, d, e = NS.pcall(fn, arg)
	if ok then
		return true, a, b, c, d, e
	end

	return false
end

function NS.IsAssistedCombatAvailable()
	if NS.C_AssistedCombat_IsAvailable then
		return NS.C_AssistedCombat_IsAvailable()
	end
	-- Fallback for pre-12.0.0 (TWW/Live)
	-- We can't easily check 'availability' without specific spec checks,
	-- so we just assume it's available if the API exists.
	return NS.C_AssistedCombat_GetNextCastSpell ~= nil
end

-- Secret spell IDs cannot be compared with ==; use this instead of `a ~= b` on hot paths.
function NS.SpellIDChanged(prev, cur)
	if prev == nil and cur == nil then
		return false
	end
	if prev == nil or cur == nil then
		return true
	end
	if issecretvalue then
		if issecretvalue(prev) or issecretvalue(cur) then
			if issecretvalue(prev) and issecretvalue(cur) then
				return false
			end
			return true
		end
	end
	return prev ~= cur
end

-- True when sid is a non-nil spell ID we can use (non-zero, or secret — can't compare).
function NS.AcceptSpellID(sid)
	if not sid then
		return false
	end
	if issecretvalue and issecretvalue(sid) then
		return true
	end
	return sid ~= 0
end
