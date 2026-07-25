local _, NS = ...

-- ---------------------------------------------------------------------
-- SavedVariables / per-spec configuration
--
-- Defaults live in Core/Constants.lua (NS.defaults / NS.SpecDefaults).
-- MigrateDatabase runs before CopyDefaults on load, bump NS.SCHEMA_VERSION
-- when adding steps.
-- ---------------------------------------------------------------------

local UnitClass = NS.UnitClass
local GetSpecialization = NS.GetSpecialization
local GetSpecializationInfo = NS.GetSpecializationInfo

function NS.CopyDefaults(dst, src)
	for k, v in NS.pairs(src) do
		if NS.type(v) == "table" then
			if NS.type(dst[k]) ~= "table" then
				dst[k] = {}
			end
			NS.CopyDefaults(dst[k], v)
		elseif dst[k] == nil then
			dst[k] = v
		end
	end
end

-- Current specialization key for per-spec combat settings. The class ID makes the
-- key stable across classes even if spec IDs ever collide in future content.
function NS.GetSpecKey()
	if not UnitClass or not GetSpecialization or not GetSpecializationInfo then
		return nil
	end

	local _, _, classID = UnitClass("player")
	local specIndex = GetSpecialization()
	if not classID or not specIndex then
		return nil
	end

	local specID = GetSpecializationInfo(specIndex)
	if not specID then
		return nil
	end

	return classID .. "-" .. specID
end

-- Player-facing specialization label for settings UI (e.g. "Vengeance (Demon Hunter)").
-- The internal storage key remains GetSpecKey()'s "classID-specID" form.
function NS.GetSpecDisplayName()
	if not UnitClass or not GetSpecialization or not GetSpecializationInfo then
		return nil
	end

	local className = UnitClass("player")
	local specIndex = GetSpecialization()
	if not specIndex then
		return nil
	end

	local _, specName = GetSpecializationInfo(specIndex)
	if not specName or specName == "" then
		return className
	end
	if className and className ~= "" then
		return specName .. " (" .. className .. ")"
	end
	return specName
end

function NS.GetSpecConfig(specKey)
	if not NS.db then
		return nil
	end
	specKey = specKey or NS.GetSpecKey()
	if not specKey then
		return nil
	end

	local all = NS.db.specSettings
	if NS.type(all) ~= "table" then
		all = {}
		NS.db.specSettings = all
	end

	local cfg = all[specKey]
	if NS.type(cfg) ~= "table" then
		cfg = {}
		all[specKey] = cfg
	end
	NS.CopyDefaults(cfg, NS.SpecDefaults)
	return cfg
end

-- Run before NS.CopyDefaults on load. Bump NS.SCHEMA_VERSION when adding steps.
-- Steps are idempotent and never delete keys they don't understand (protects
-- users who downgrade).
function NS.MigrateDatabase(db)
	if not db then
		return
	end
	local version = db.schemaVersion or 1
	if version < 2 then
		-- v1 -> v2: formal schemaVersion field (inline onlyInCombat migration stays in Init).
		db.schemaVersion = 2
	end
	if version < 3 then
		-- v2 -> v3: the queue PREVIEW becomes the queue-first display.
		--   queueEnabled + queueCount -> queueLength (total icons incl. the main
		--   button, 1 = classic single-button look)
		if db.queueEnabled ~= nil then
			if db.queueEnabled then
				db.queueLength = (NS.tonumber(db.queueCount) or 3) + 1
			else
				db.queueLength = 1
			end
			db.queueEnabled = nil
		end
		db.queueCount = nil
		--   queueSize -> queueIconSize
		if db.queueSize ~= nil then
			db.queueIconSize = db.queueSize
			db.queueSize = nil
		end
		--   queuePosition (+ direction/alignment, both dropped) -> queueGrowth:
		--   the trail is now always a straight chain out of the main button.
		local pos = db.queuePosition
		if pos ~= nil then
			local map = { right = "RIGHT", left = "LEFT", above = "UP", below = "DOWN" }
			db.queueGrowth = map[pos] or "RIGHT"
			db.queuePosition = nil
		end
		db.queueAlignment = nil
		db.queueLayoutDirection = nil
		db.schemaVersion = 3
	end

	-- Renamed glow style values (safe to run every load).
	if db.glowStyle == "actionbar" then
		db.glowStyle = "proc"
	elseif db.glowStyle == "onebutton" then
		db.glowStyle = "ants"
	end
end
