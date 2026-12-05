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
local GetShapeshiftFormID = NS.GetShapeshiftFormID
local IsStealthed = IsStealthed
-- Midnight (12.0) secret-value detector, nil on pre-Midnight clients (no-op guard).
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
-- replacements). Cached per rebuild window, callers must not compare secret IDs.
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

-- keys[action][page] = display text. One entry per bar page so the form/stealth
-- bar order in GetBindingForAction can pick the bind from the right bar.
local function SaveKeybind(keys, action, page, text)
	local entry = keys[action]
	if not entry then
		entry = {}
		keys[action] = entry
	end
	entry[page] = text
end

function NS.StoreKeybindInfo(page, key, aType, id, console)
	if not key or not aType or not id then
		return
	end

	-- Skip Blizzard's Assisted Combat placeholder action. On the default-bar path
	-- the 3rd GetActionInfo return (subType) arrives here as `console`, and an
	-- assisted-combat slot reports subType == "assistedcombat". Its resolved spell
	-- changes every GCD, so caching a binding for it would map whatever spell is
	-- currently suggested onto the assist key (transient and wrong). The
	-- spell's real keybind on an actual bar slot is still captured separately.
	if console == "assistedcombat" then
		return
	end

	local keys = NS.Hotkeys

	-- We key the database by the action's ID string (the spell ID we later look the
	-- keybind up by). Items never get queried, the suggestion is always a spell,
	-- so item slots are only relevant when a macro resolves to a spell (handled below).
	local action = NS.tostring(id)
	local spellNum = aType == "spell" and NS.tonumber(id) or nil

	-- For a macro slot GetActionInfo already returns the spell the macro shows:
	-- ("macro", spellID, "spell"). Any other macro has no spell to key on.
	if aType == "macro" and console == "spell" then
		spellNum = NS.tonumber(id)
	end

	-- ConsolePort hands over its own formatted button string, everything else is a
	-- binding token that gets abbreviated.
	local text
	if console == "cPort" then
		text = key:gsub(":%d+:%d+:0:0", ":0:0:0:0")
	else
		text = NS.improvedGetBindingText(key)
	end

	SaveKeybind(keys, action, page, text)

	-- Spells (direct or through a macro) are also stored under their base and
	-- current display ID so talent/proc transforms still find the bind.
	if spellNum then
		local baseID = NS.FindBaseSpellByID and NS.FindBaseSpellByID(spellNum)
		if baseID and baseID ~= spellNum then
			SaveKeybind(keys, NS.tostring(baseID), page, text)
		end
		local displayID = NS.GetDisplaySpellID(spellNum)
		if displayID and displayID ~= spellNum then
			SaveKeybind(keys, NS.tostring(displayID), page, text)
		end
	end
end

-- Bumped on every rebuild so holders of derived text (the main button's cached
-- hotkey) know to re-resolve it even when their spell did not change.
NS.KeybindGeneration = 0

function NS.ReadKeybindings()
	NS.KeybindGeneration = NS.KeybindGeneration + 1
	-- Full wipe, not per-entry: entries for spells that left the bars must not linger.
	NS.wipe(NS.Hotkeys)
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
						if not bar or not bar.db or not bar.db.enabled then
							binding = "ACTIONBUTTON" .. b
						end
					end

					local action = btn._state_action
					if action and NS.type(action) == "number" then
						slotsUsed[action] = true
						local key = NS.GetBindingKey(binding)
						-- subType carries "assistedcombat" and the macro "spell" marker.
						local aType, id, subType = NS.GetActionInfo(action)
						if key and aType then
							NS.StoreKeybindInfo(i, key, aType, id, subType)
						end
					end
				end
			end
		end
	end

	-- Default Action Bar fallbacks
	for slot = 1, 180 do
		if not slotsUsed[slot] then
			local bindName, page = NS.SlotBindingName(slot)
			if bindName then
				NS.StoreKeybindInfo(page, NS.GetBindingKey(bindName), NS.GetActionInfo(slot))
			end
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

-- Returns the best keybind text for an action entry, walking the bar pages in the
-- priority order for the current form/stealth state.
--
-- Bar priority order: Druid and Rogue form/stealth bar ordering is resolved via
-- GetShapeshiftFormID() (returns the stable form spell/type ID) so form
-- detection is correct regardless of which shapeshift button slot the form
-- occupies. Blizzard's own Midnight constants confirm:
--   DRUID_CAT_FORM = 1, DRUID_BEAR_FORM = 5
local function ActiveBarOrder()
	local _, class = NS.UnitClass("player")
	if class == "DRUID" then
		local formID = GetShapeshiftFormID and GetShapeshiftFormID() or 0
		if formID == (NS._G.DRUID_CAT_FORM or 1) then
			return IsStealthed() and NS.BarOrder.DRUID_PROWL or NS.BarOrder.DRUID_CAT
		elseif formID == (NS._G.DRUID_BEAR_FORM or 5) then
			return NS.BarOrder.DRUID_BEAR
		end
	elseif class == "ROGUE" and IsStealthed() then
		return NS.BarOrder.ROGUE_STEALTH
	end
	return NS.BarOrder.DEFAULT
end

function NS.GetBindingForAction(key)
	if not key then
		return ""
	end
	local pages = NS.Hotkeys[NS.tostring(key)]
	if not pages then
		return ""
	end
	local order = ActiveBarOrder()
	for i = 1, #order do
		local out = pages[order[i]]
		if out and out ~= "" then
			return out
		end
	end
	return ""
end

-- Binding command and bar page for a default action slot (1-180), or nil.
-- Slot ranges follow Blizzard's bar layout: 1-12 main page, 13-24 page two,
-- 25-72 the four classic MultiBars, 73-144 bonus/stance pages that reuse the
-- ACTIONBUTTON binds, 145-180 MultiBars 5-7.
local MULTIBAR_RANGES = {
	{ first = 25, last = 36, bind = "MULTIACTIONBAR3BUTTON", page = 3 },
	{ first = 37, last = 48, bind = "MULTIACTIONBAR4BUTTON", page = 4 },
	{ first = 49, last = 60, bind = "MULTIACTIONBAR2BUTTON", page = 5 },
	{ first = 61, last = 72, bind = "MULTIACTIONBAR1BUTTON", page = 6 },
	{ first = 145, last = 156, bind = "MULTIACTIONBAR5BUTTON", page = 13 },
	{ first = 157, last = 168, bind = "MULTIACTIONBAR6BUTTON", page = 14 },
	{ first = 169, last = 180, bind = "MULTIACTIONBAR7BUTTON", page = 15 },
}

function NS.SlotBindingName(slot)
	if slot >= 1 and slot <= 12 then
		return "ACTIONBUTTON" .. slot, 1
	elseif slot <= 24 then
		return "ACTIONBUTTON" .. (slot - 12), 2
	elseif slot >= 73 and slot <= 144 then
		return "ACTIONBUTTON" .. (1 + (slot - 73) % 12), 7 + math_floor((slot - 73) / 12)
	end
	for i = 1, #MULTIBAR_RANGES do
		local r = MULTIBAR_RANGES[i]
		if slot >= r.first and slot <= r.last then
			return r.bind .. (slot - r.first + 1), r.page
		end
	end
	return nil
end

local function HasText(text)
	return text and text ~= ""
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

	-- Instant lookup from the database. Try every spell variant that matters in
	-- practice, the original ID, the base ID, and the current display or override ID.
	-- This catches proc/form/talent transforms without scanning action bars.
	local baseID = NS.FindBaseSpellByID and NS.FindBaseSpellByID(identifier) or identifier
	local displayID = NS.GetDisplaySpellID(identifier)
	local hasDisplay = displayID and displayID ~= identifier and displayID ~= baseID
	local text = NS.GetBindingForAction(identifier)
	if not HasText(text) then
		text = NS.GetBindingForAction(baseID)
	end
	if not HasText(text) and hasDisplay then
		text = NS.GetBindingForAction(displayID)
	end

	-- Fallback: ask the client which slots hold the spell and read their binds.
	if not HasText(text) and NS.C_ActionBar_FindSpellActionButtons then
		local find = NS.C_ActionBar_FindSpellActionButtons
		local slots = find(identifier)
		if not slots or #slots == 0 then
			slots = find(baseID)
		end
		if (not slots or #slots == 0) and hasDisplay then
			slots = find(displayID)
		end
		if slots then
			for i = 1, #slots do
				local bindName = NS.SlotBindingName(slots[i])
				local key = bindName and NS.GetBindingKey(bindName)
				if HasText(key) then
					text = NS.improvedGetBindingText(key)
					break
				end
			end
		end
	end

	-- Store under the identifier (never nil, so cache hits are unambiguous).
	text = text or ""
	cache[identifier] = text
	return text
end
