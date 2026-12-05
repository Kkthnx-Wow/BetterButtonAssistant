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

-- Spec tables that already had defaults filled. Weak keys, so a reset spec table
-- (replaced by a new one) is filled again and the old one can be collected.
local specDefaultsFilled = setmetatable({}, { __mode = "k" })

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
	-- Hot path (per tick while moving, per glowing defensive), fill only once.
	if not specDefaultsFilled[cfg] then
		NS.CopyDefaults(cfg, NS.SpecDefaults)
		specDefaultsFilled[cfg] = true
	end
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
		-- v2 -> v3: the rotation queue was removed. Drop its old keys so they do not
		-- linger in saved variables. The main button stands on its own now.
		for _, k in NS.ipairs({
			"queueEnabled", "queueCount", "queueSize", "queuePosition", "queueAlignment",
			"queueLayoutDirection", "queueLength", "queueIconSize", "queueSpacing",
			"queueGrowth", "queueCombatOnly", "queueShowKeybinds2Plus",
			"queueShowCooldowns2Plus", "queueProcGlow2Plus", "queueDimUnusable2Plus",
		}) do
			db[k] = nil
		end
		db.schemaVersion = 3
	end

end
