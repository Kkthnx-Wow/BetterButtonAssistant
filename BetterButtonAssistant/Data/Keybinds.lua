local _, NS = ...

-- ---------------------------------------------------------------------
-- Keybind lookup
--
-- Scans action bars (default + Bartender4/Dominos/ElvUI/ConsolePort) into
-- NS.Hotkeys, then answers NS.GetKeyBindForSpellID(spellID) from memoized
-- caches. ReadKeybindings is the master cache-invalidation point: it wipes
-- every spell/spec-derived memo in the addon when bars/bindings/spec change.
-- ---------------------------------------------------------------------

-- File-level locals for hot-path performance (avoids NS.* table lookup overhead).
-- Core/Constants.lua loads before this file, so the cached API refs already exist.
local math_floor = math.floor
local math_ceil = math.ceil
local C_Spell_GetOverrideSpell = NS.C_Spell_GetOverrideSpell
local FindSpellOverrideByID = NS.FindSpellOverrideByID
-- Midnight (12.0) secret-value detector; nil on pre-Midnight clients (no-op guard).
local issecretvalue = NS.issecretvalue

function NS.improvedGetBindingText(binding)
	if not binding then
		return ""
	end

	local cache = NS.KeybindTextCache
	local cached = cache[binding]
	if cached then
		return cached
	end

	local original = binding
	for _, rep in NS.ipairs(NS.BindingSubs) do
		binding = binding:gsub(rep[1], rep[2])
	end

	cache[original] = binding
	return binding
end

-- Returns the spell currently displayed/executed for a base spell when Blizzard's
-- override systems are active (proc transforms, stance/form replacements, talent
-- replacements). Cached per rebuild window; callers must not compare secret IDs.
function NS.GetDisplaySpellID(spellID)
	if not spellID or spellID == 0 then
		return spellID
	end
	if issecretvalue and issecretvalue(spellID) then
		return spellID
	end

	local cache = NS.SpellVariantCache
	local cached = cache[spellID]
	if cached ~= nil then
		return cached or spellID
	end

	local overrideID
	if C_Spell_GetOverrideSpell then
		local ok, result = NS.pcall(C_Spell_GetOverrideSpell, spellID, 0, false)
		if ok and result and not (issecretvalue and issecretvalue(result)) and result ~= 0 and result ~= spellID then
			overrideID = result
		end
	end
	if not overrideID and FindSpellOverrideByID then
		local ok, result = NS.pcall(FindSpellOverrideByID, spellID)
		if ok and result and not (issecretvalue and issecretvalue(result)) and result ~= 0 and result ~= spellID then
			overrideID = result
		end
	end

	cache[spellID] = overrideID or false
	return overrideID or spellID
end

function NS.StoreKeybindInfo(page, key, aType, id, console)
	if not key or not aType or not id then
		return
	end

	-- Skip Blizzard's Assisted Combat placeholder action. On the default-bar path
	-- the 3rd GetActionInfo return (subType) arrives here as `console`, and an
	-- assisted-combat slot reports subType == "assistedcombat". Its resolved spell
	-- changes every GCD, so caching a binding for it would map whatever spell is
	-- currently suggested onto the one-button assist key (transient and wrong). The
	-- spell's real keybind on an actual bar slot is still captured separately.
	if console == "assistedcombat" or (aType == "spell" and id == "assistedcombat") then
		return
	end

	local keys = NS.Hotkeys

	-- We key the database by the action's ID string (the spell ID we later look the
	-- keybind up by). Items never get queried — the suggestion is always a spell —
	-- so item slots are only relevant when a macro resolves to a spell (handled below).
	local action = NS.tostring(id)

	if action then
		if aType == "macro" then
			local _, _, spellID = NS.GetMacroSpell(id)
			if spellID then
				action = NS.tostring(spellID)
			else
				local _, link = NS.GetMacroItem(id)
				if link then
					local itemID = link:match("item:(%d+)")
					if itemID then
						action = itemID
					end
				end
			end
		end

		local function save(act)
			keys[act] = keys[act] or {
				lower = {},
				upper = {},
				console = {},
			}

			if console == "cPort" then
				local newKey = key:gsub(":%d+:%d+:0:0", ":0:0:0:0")
				keys[act].console[page] = newKey
			else
				keys[act].upper[page] = NS.improvedGetBindingText(key)
				keys[act].lower[page] = NS.string_lower(keys[act].upper[page])
			end
		end

		save(action)

		-- If it's a spell, also store it under the base ID
		if aType == "spell" then
			local spellNum = NS.tonumber(action)
			if spellNum then
				local baseID = NS.FindBaseSpellByID(spellNum)
				if baseID and baseID ~= spellNum then
					save(NS.tostring(baseID))
				end
				local displayID = NS.GetDisplaySpellID(spellNum)
				if displayID and displayID ~= spellNum then
					save(NS.tostring(displayID))
				end
			end
		end
	end
end

function NS.ReadKeybindings(event)
	local keys = NS.Hotkeys

	for _, v in NS.pairs(keys) do
		NS.wipe(v.console)
		NS.wipe(v.upper)
		NS.wipe(v.lower)
	end
	NS.wipe(NS.KeybindCache)
	NS.wipe(NS.ActionSlotCache)
	NS.wipe(NS.SpellVariantCache)
	NS.wipe(NS.KeybindTextCache)
	-- Pooled-power type can change with talents/spec, so drop it on rebuilds too.
	if NS.PoolPowerCache then
		NS.wipe(NS.PoolPowerCache)
	end
	-- The active spec key can change here too, so drop the parsed range list memo.
	if NS.SpecSpellRangeCache then
		NS.wipe(NS.SpecSpellRangeCache)
	end
	if NS.SpecDefensiveCache then
		NS.wipe(NS.SpecDefensiveCache)
	end
	if NS.SpecGapCloserCache then
		NS.wipe(NS.SpecGapCloserCache)
	end

	local slotsUsed = {}

	-- Bartender4 support
	if NS._G["Bartender4"] then
		for i = 1, 180 do
			local keybind = "CLICK BT4Button" .. i .. ":Keybind"
			local bar = math_floor((i - 1) / 12) + 1
			local key = NS.GetBindingKey(keybind)
			if key then
				NS.StoreKeybindInfo(bar, key, NS.GetActionInfo(i))
				slotsUsed[i] = true
			end
		end

	-- Dominos support
	elseif NS.C_AddOns_IsAddOnLoaded("Dominos") then
		for i = 1, 14 do
			local bar = NS._G["DominosFrame" .. i]
			if bar and bar.buttons then
				for b = 1, 12 do
					local btn = bar.buttons[b]
					if btn and btn.action then
						local keybind
						local action = btn.action
						if action <= 0 then
							keybind = "CLICK " .. btn:GetName() .. ":HOTKEY"
						elseif action <= 12 then
							keybind = "ACTIONBUTTON" .. action
						elseif action <= 24 then
							keybind = "CLICK " .. btn:GetName() .. ":HOTKEY"
						elseif action <= 36 then
							keybind = "MULTIACTIONBAR3BUTTON" .. (action - 24)
						elseif action <= 48 then
							keybind = "MULTIACTIONBAR4BUTTON" .. (action - 36)
						elseif action <= 60 then
							keybind = "MULTIACTIONBAR2BUTTON" .. (action - 48)
						elseif action <= 72 then
							keybind = "MULTIACTIONBAR1BUTTON" .. (action - 60)
						elseif action <= 132 then
							keybind = "CLICK " .. btn:GetName() .. ":HOTKEY"
						elseif action <= 144 then
							keybind = "MULTIACTIONBAR5BUTTON" .. (action - 132)
						elseif action <= 156 then
							keybind = "MULTIACTIONBAR6BUTTON" .. (action - 144)
						elseif action <= 168 then
							keybind = "MULTIACTIONBAR7BUTTON" .. (action - 156)
						end

						local key = keybind and NS.GetBindingKey(keybind)
						if key then
							NS.StoreKeybindInfo(i, key, NS.GetActionInfo(btn.action))
							slotsUsed[btn.action] = true
						end
					end
				end
			end
		end

	-- ElvUI support (Use ElvUI's actionbars only if they are actually enabled)
	elseif NS._G["ElvUI"] and NS._G["ElvUI_Bar1Button1"] then
		for i = 1, 15 do
			for b = 1, 12 do
				local btn = NS._G["ElvUI_Bar" .. i .. "Button" .. b]
				if btn then
					local binding = btn.bindstring or btn.keyBoundTarget or ("CLICK " .. btn:GetName() .. ":LeftButton")
					if i > 6 then
						local bar = NS._G["ElvUI_Bar" .. i]
						if not bar or not bar.db.enabled then
							binding = "ACTIONBUTTON" .. b
						end
					end

					local action = btn._state_action
					if action and NS.type(action) == "number" then
						slotsUsed[action] = true
						local key = NS.GetBindingKey(binding)
						local aType, id = NS.GetActionInfo(action)
						if key and aType then
							NS.StoreKeybindInfo(i, key, aType, id)
						end
					end
				end
			end
		end
	end

	-- Default Action Bar fallbacks
	for i = 1, 12 do
		if not slotsUsed[i] then
			NS.StoreKeybindInfo(1, NS.GetBindingKey("ACTIONBUTTON" .. i), NS.GetActionInfo(i))
		end
	end

	for i = 13, 24 do
		if not slotsUsed[i] then
			NS.StoreKeybindInfo(2, NS.GetBindingKey("ACTIONBUTTON" .. i - 12), NS.GetActionInfo(i))
		end
	end

	for i = 25, 36 do
		if not slotsUsed[i] then
			NS.StoreKeybindInfo(3, NS.GetBindingKey("MULTIACTIONBAR3BUTTON" .. i - 24), NS.GetActionInfo(i))
		end
	end

	for i = 37, 48 do
		if not slotsUsed[i] then
			NS.StoreKeybindInfo(4, NS.GetBindingKey("MULTIACTIONBAR4BUTTON" .. i - 36), NS.GetActionInfo(i))
		end
	end

	for i = 49, 60 do
		if not slotsUsed[i] then
			NS.StoreKeybindInfo(5, NS.GetBindingKey("MULTIACTIONBAR2BUTTON" .. i - 48), NS.GetActionInfo(i))
		end
	end

	for i = 61, 72 do
		if not slotsUsed[i] then
			NS.StoreKeybindInfo(6, NS.GetBindingKey("MULTIACTIONBAR1BUTTON" .. i - 60), NS.GetActionInfo(i))
		end
	end

	for i = 73, 144 do
		if not slotsUsed[i] then
			NS.StoreKeybindInfo(7 + math_floor((i - 73) / 12), NS.GetBindingKey("ACTIONBUTTON" .. 1 + (i - 73) % 12), NS.GetActionInfo(i))
			slotsUsed[i] = true
		end
	end

	for i = 145, 156 do
		if not slotsUsed[i] then
			NS.StoreKeybindInfo(13, NS.GetBindingKey("MULTIACTIONBAR5BUTTON" .. i - 144), NS.GetActionInfo(i))
		end
	end

	for i = 157, 168 do
		if not slotsUsed[i] then
			NS.StoreKeybindInfo(14, NS.GetBindingKey("MULTIACTIONBAR6BUTTON" .. i - 156), NS.GetActionInfo(i))
		end
	end

	for i = 169, 180 do
		if not slotsUsed[i] then
			NS.StoreKeybindInfo(15, NS.GetBindingKey("MULTIACTIONBAR7BUTTON" .. i - 168), NS.GetActionInfo(i))
		end
	end

	if NS._G.ConsolePort then
		for i = 1, 180 do
			local action, id = NS.GetActionInfo(i)
			if action and id then
				local bind = NS._G.ConsolePort:GetActionBinding(i)
				local key, mod = NS._G.ConsolePort:GetCurrentBindingOwner(bind)
				if key then
					NS.StoreKeybindInfo(math_ceil(i / 12), NS._G.ConsolePort:GetFormattedButtonCombination(key, mod), action, id, "cPort")
				end
			end
		end
	end
end

-- Returns the best keybind text for an action entry. Upper-case abbreviations
-- are always used (the "display" / "console" parameter path was dead code —
-- every caller passes one argument — and has been removed for clarity).
--
-- Bar priority order: Druid and Rogue form/stealth bar ordering is resolved via
-- GetShapeshiftFormID() (returns the stable form spell/type ID) so form
-- detection is correct regardless of which shapeshift button slot the form
-- occupies. Blizzard's own Midnight constants confirm:
--   DRUID_CAT_FORM = 1, DRUID_TRAVEL_FORM = 3, DRUID_BEAR_FORM = 5
function NS.GetBindingForAction(key)
	if not key then
		return ""
	end

	key = NS.tostring(key)

	local hotkey = NS.Hotkeys[key]
	if not hotkey then
		return ""
	end

	local db    = hotkey.upper
	local order = NS.BarOrder["DEFAULT"]

	local _, class = NS.UnitClass("player")
	if class == "DRUID" then
		-- Use GetShapeshiftFormID for stable form detection (returns form spell/type
		-- ID, not the shapeshift button slot index that GetShapeshiftForm returns).
		local formID = NS._G.GetShapeshiftFormID and NS._G.GetShapeshiftFormID() or 0
		local CAT    = NS._G.DRUID_CAT_FORM    or 1
		local TRAVEL = NS._G.DRUID_TRAVEL_FORM  or 3
		local BEAR   = NS._G.DRUID_BEAR_FORM    or 5

		if formID == CAT then
			order = NS._G.IsStealthed() and NS.BarOrder["DRUID_PROWL"] or NS.BarOrder["DRUID_CAT"]
		elseif formID == BEAR then
			order = NS.BarOrder["DRUID_BEAR"]
		elseif formID == TRAVEL then
			order = NS.BarOrder["DEFAULT"]  -- Travel uses the same bar as the main bar
		else
			-- Moonkin, Tree of Life, or any future form: default bar order.
			order = NS.BarOrder["DEFAULT"]
		end
	elseif class == "ROGUE" then
		if NS._G.IsStealthed() then
			order = NS.BarOrder["ROGUE_STEALTH"]
		end
	end

	for _, n in NS.ipairs(order) do
		local out = db[n]
		if out and out ~= "" then
			return out
		end
	end

	return ""
end

function NS.GetKeyBindForSpellID(identifier)
	if not identifier then
		return nil
	end
	if issecretvalue and issecretvalue(identifier) then
		return ""
	end

	-- Memoized: the cache is wiped in ReadKeybindings on any binding/bar/form/spec
	-- change, so a hit here is always current and skips the FindSpellActionButtons
	-- fallback scan on the hot path.
	local cache = NS.KeybindCache
	local cached = cache[identifier]
	if cached ~= nil then
		return cached
	end

	-- Instant lookup from the database. Try all spell variants JustAC taught us
	-- matter in practice: original ID, base ID, and current display/override ID.
	-- This catches proc/form/talent transforms without scanning action bars.
	local baseID = NS.FindBaseSpellByID(identifier) or identifier
	local displayID = NS.GetDisplaySpellID(identifier)
	local text = NS.GetBindingForAction(identifier)
	if not text or text == "" then
		text = NS.GetBindingForAction(baseID)
	end
	if (not text or text == "") and displayID and displayID ~= identifier and displayID ~= baseID then
		text = NS.GetBindingForAction(displayID)
	end

	-- Fallback: Use Retail API to find the spell on bars if cache missed or empty
	if (not text or text == "") and NS.C_ActionBar_FindSpellActionButtons then
		local slots = NS.C_ActionBar_FindSpellActionButtons(identifier)
		if not slots or #slots == 0 then
			slots = NS.C_ActionBar_FindSpellActionButtons(baseID)
		end
		if (not slots or #slots == 0) and displayID and displayID ~= identifier and displayID ~= baseID then
			slots = NS.C_ActionBar_FindSpellActionButtons(displayID)
		end

		if slots and #slots > 0 then
			for _, slot in NS.ipairs(slots) do
				local bName
				if slot <= 12 then
					bName = "ACTIONBUTTON" .. slot
				elseif slot <= 24 then
					bName = "ACTIONBUTTON" .. (slot - 12)
				elseif slot <= 36 then
					bName = "MULTIACTIONBAR3BUTTON" .. (slot - 24)
				elseif slot <= 48 then
					bName = "MULTIACTIONBAR4BUTTON" .. (slot - 36)
				elseif slot <= 60 then
					bName = "MULTIACTIONBAR2BUTTON" .. (slot - 48)
				elseif slot <= 72 then
					bName = "MULTIACTIONBAR1BUTTON" .. (slot - 60)
				elseif slot <= 144 then
					bName = "ACTIONBUTTON" .. (1 + (slot - 73) % 12)
				end

				if bName then
					local key = NS.GetBindingKey(bName)
					if key and key ~= "" then
						text = NS.improvedGetBindingText(key)
						break
					end
				end
			end
		end
	end

	-- Store under the identifier (never nil, so cache hits are unambiguous).
	cache[identifier] = text or ""
	return cache[identifier]
end

-- Keybind cache is wiped at the top of ReadKeybindings; no separate wipe function needed.
