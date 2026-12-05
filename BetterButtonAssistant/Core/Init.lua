local ADDON_NAME, NS = ...

-- ---------------------------------------------------------------------
-- Boot + update pipeline
--
-- Last file in the load order. Owns SavedVariables init (ADDON_LOADED),
-- LibEditMode/plain position restore, the always-on event registrations,
-- the master per-tick NS.UpdateNow, and the proc-glow event mirror.
-- ---------------------------------------------------------------------

-- Midnight (12.0) secret-value detector, nil on pre-Midnight clients (no-op guard).
local issecretvalue = NS.issecretvalue

local addonFrame = NS.addonFrame
local Ticker = NS.Ticker

-- ---------------------------------------------------------------------
-- Master tick
-- ---------------------------------------------------------------------

function NS.UpdateNow()
	-- If the frame is hidden (e.g. by UpdateVisibility due to OOC/Vehicle/Disabled),
	-- we don't need to process anything.
	local f = NS.frame
	if not f or not f:IsVisible() then
		return
	end

	NS.RenderMain(NS.CollectNextSpell())

	if NS.db.interruptEnabled or NS.db.sootheEnabled then
		NS.UpdateInterrupt()
	end
	if NS.db.defensivesEnabled then
		NS.UpdateDefensives()
	end
	if NS.db.gapCloserEnabled then
		NS.UpdateGapClosers()
	end
	NS.RelayoutCompanionAnchorsIfNeeded()

	if NS.db.nameplateCounterEnabled then
		NS.UpdateNameplateCounter()
	end
	if NS.db.rangeReadoutEnabled then
		NS.UpdateRangeReadout()
	end
end

-- Cooldown events only matter while the button is on screen. ACTIONBAR_UPDATE_COOLDOWN
-- fires for every bar cooldown change, so a hidden button (out of combat with
-- showWhen InCombat, mounted, in a vehicle) unregisters instead of waking up to
-- early-out. UpdateVisibility calls this after every show/hide.
local cooldownEventsOn = false
function NS.UpdateCooldownEventRegistration()
	local on = NS.db and NS.db.enabled and NS.frame and NS.frame:IsShown() or false
	if on == cooldownEventsOn then
		return
	end
	cooldownEventsOn = on
	if on then
		addonFrame:RegisterEvent("SPELL_UPDATE_COOLDOWN")
		addonFrame:RegisterEvent("ACTIONBAR_UPDATE_COOLDOWN")
	else
		addonFrame:UnregisterEvent("SPELL_UPDATE_COOLDOWN")
		addonFrame:UnregisterEvent("ACTIONBAR_UPDATE_COOLDOWN")
	end
end

-- ---------------------------------------------------------------------
-- Assisted Combat hooks
-- ---------------------------------------------------------------------

local function OnAssistedCombatUpdate()
	Ticker.RequestUpdate()
end

local function OnRotationSpellsUpdated()
	NS.InvalidateRotationSpells()
	Ticker.RequestUpdate()
end

local function RegisterAssistedCombatEvents()
	if not EventRegistry or not EventRegistry.RegisterCallback then
		return
	end

	-- Blizzard's internal rotation manager events (Patch 11.1.7+)
	EventRegistry:RegisterCallback("AssistedCombatManager.OnAssistedHighlightSpellChange", OnAssistedCombatUpdate, NS)
	EventRegistry:RegisterCallback("AssistedCombatManager.RotationSpellsUpdated", OnRotationSpellsUpdated, NS)
	EventRegistry:RegisterCallback("AssistedCombatManager.OnSetActionSpell", OnAssistedCombatUpdate, NS)
end

-- ---------------------------------------------------------------------
-- Always-on event registrations
-- ---------------------------------------------------------------------

addonFrame:RegisterEvent("ADDON_LOADED")

-- Binding / bar / spec / form changes => rebuild the (memoized) keybind cache.
-- UPDATE_STEALTH is required because stealth & druid prowl remap which action bar
-- the keybind comes from, and that mapping is otherwise only re-evaluated lazily.
addonFrame:RegisterEvent("UPDATE_BINDINGS")
addonFrame:RegisterEvent("ACTIONBAR_SLOT_CHANGED")
addonFrame:RegisterEvent("SPELLS_CHANGED")
addonFrame:RegisterEvent("ACTIONBAR_PAGE_CHANGED")
addonFrame:RegisterEvent("UPDATE_BONUS_ACTIONBAR")
addonFrame:RegisterEvent("UPDATE_VEHICLE_ACTIONBAR")
addonFrame:RegisterEvent("UPDATE_OVERRIDE_ACTIONBAR")
addonFrame:RegisterEvent("UPDATE_SHAPESHIFT_FORM")
addonFrame:RegisterEvent("UPDATE_STEALTH")
addonFrame:RegisterEvent("PLAYER_TALENT_UPDATE")
addonFrame:RegisterEvent("TRAIT_CONFIG_UPDATED")
addonFrame:RegisterEvent("ACTIVE_PLAYER_SPECIALIZATION_CHANGED")
-- PLAYER_SPECIALIZATION_CHANGED is a unit event, only the player's matters.
addonFrame:RegisterUnitEvent("PLAYER_SPECIALIZATION_CHANGED", "player")

-- Visibility drivers. Vehicle events are unit events, so filter to the player to
-- avoid waking up for every party/raid member's vehicle transitions.
addonFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
addonFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
addonFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
addonFrame:RegisterEvent("PLAYER_STARTED_MOVING")
addonFrame:RegisterEvent("PLAYER_STOPPED_MOVING")
addonFrame:RegisterUnitEvent("UNIT_ENTERED_VEHICLE", "player")
addonFrame:RegisterUnitEvent("UNIT_EXITED_VEHICLE", "player")
-- showWhen (HasTarget / TargetInCombat) + hideWhenMounted drivers. A hidden frame
-- can't re-show itself from the ticker, so these must re-run UpdateVisibility.
addonFrame:RegisterEvent("PLAYER_TARGET_CHANGED")
addonFrame:RegisterEvent("PLAYER_MOUNT_DISPLAY_CHANGED")
addonFrame:RegisterUnitEvent("UNIT_FLAGS", "target")

-- Proc/activation glow tracking, so we can mirror it on the suggestion button.
addonFrame:RegisterEvent("SPELL_ACTIVATION_OVERLAY_GLOW_SHOW")
addonFrame:RegisterEvent("SPELL_ACTIVATION_OVERLAY_GLOW_HIDE")

-- The assisted-combat action spell firing means the recommended spell almost
-- certainly just advanced, refresh immediately for a snappier suggestion instead of
-- waiting for the next tick. This is the synchronous ASSISTED_COMBAT_ACTION_SPELL_CAST
-- event (12.0+), pcall-guarded so registering it is a no-op on clients without it.
NS.pcall(addonFrame.RegisterEvent, addonFrame, "ASSISTED_COMBAT_ACTION_SPELL_CAST")

-- ---------------------------------------------------------------------
-- Keybind rebuild + boot
-- ---------------------------------------------------------------------

-- One rebuild per burst. Login, spec swaps and bar paging fire a dozen of these
-- events back to back. The old code kept the return of C_Timer.After to cancel it,
-- but After returns nothing in 12.0.7 (UITimer docs), so every event ran its own
-- full rebuild. Now the first event opens a 0.2s window and later events in that
-- window ride along. A fixed window rather than a push-back, so a steady stream
-- of slot changes in combat can never starve the rebuild.
local rebuildPending = false
local function RebuildKeybindings()
	rebuildPending = false
	-- Spells or spec changed, in case the rotation callback did not fire.
	NS.InvalidateRotationSpells()
	NS.ReadKeybindings()
	-- Spec/talent/spellbook may have changed the active interrupt / soothe, re-detect.
	if NS.db.interruptEnabled then
		NS.DetectInterruptSpell()
	end
	if NS.db.sootheEnabled then
		NS.DetectSootheSpell()
	end
	NS.UpdateNow()
end

local function DelayedUpdateKeybindings()
	if not NS.db then
		return
	end
	if rebuildPending then
		return
	end
	rebuildPending = true
	NS.C_Timer_After(0.2, RebuildKeybindings)
end

local function OnAddonLoaded(name)
	if name ~= ADDON_NAME or NS.loaded then
		return
	end
	NS.loaded = true
	-- One-shot: no longer needed once our SavedVariables are initialized.
	addonFrame:UnregisterEvent("ADDON_LOADED")

	BetterButtonAssistantDB = BetterButtonAssistantDB or {}
	NS.db = BetterButtonAssistantDB

	-- Migrate the legacy onlyInCombat checkbox into the richer showWhen dropdown
	-- (only for existing saves that predate showWhen). Runs before defaults fill in.
	-- onlyInCombat is no longer a default, so drop the stale key once migrated.
	if NS.db.onlyInCombat ~= nil then
		if NS.db.showWhen == nil and NS.db.onlyInCombat == true then
			NS.db.showWhen = "InCombat"
		end
		NS.db.onlyInCombat = nil
	end

	NS.MigrateDatabase(NS.db)

	NS.CopyDefaults(NS.db, NS.defaults)

	RegisterAssistedCombatEvents() -- Hook into Blizzard's internal events

	local frame = NS.frame

	-- Restore saved frame position if available (or use LibEditMode if loaded).
	local LEM = LibStub and LibStub("LibEditMode", true)
	-- Stash it so the plain-drag OnDragStop can sync into the active LEM layout.
	NS.LibEditMode = LEM
	if LEM then
		local function onPositionChanged(frameObj, layoutName, point, x, y)
			if not NS.db.layouts then
				NS.db.layouts = {}
			end
			if not NS.db.layouts[layoutName] then
				NS.db.layouts[layoutName] = {}
			end
			NS.db.layouts[layoutName].point = point
			NS.db.layouts[layoutName].x = x
			NS.db.layouts[layoutName].y = y
		end

		local defaultPosition = {
			point = NS.db.framePoint or "CENTER",
			x = NS.db.frameX or 0,
			y = NS.db.frameY or -120,
		}

		LEM:RegisterCallback("layout", function(layoutName)
			if not NS.db.layouts then
				NS.db.layouts = {}
			end
			if not NS.db.layouts[layoutName] then
				NS.db.layouts[layoutName] = {
					point = NS.db.framePoint or "CENTER",
					x = NS.db.frameX or 0,
					y = NS.db.frameY or -120,
				}
			end
			frame:ClearAllPoints()
			frame:SetPoint(
				NS.db.layouts[layoutName].point or "CENTER",
				NS.UIParent,
				NS.db.layouts[layoutName].point or "CENTER",
				NS.db.layouts[layoutName].x or 0,
				NS.db.layouts[layoutName].y or -120
			)
		end)

		-- Keep saved positions with their layout when Edit Mode renames or deletes it.
		LEM:RegisterCallback("rename", function(oldName, newName)
			local layouts = NS.db.layouts
			if layouts and layouts[oldName] then
				layouts[newName] = layouts[oldName]
				layouts[oldName] = nil
			end
		end)
		LEM:RegisterCallback("delete", function(layoutName)
			if NS.db.layouts then
				NS.db.layouts[layoutName] = nil
			end
		end)
		-- Visibility rules are suspended while editing, see UpdateVisibility.
		LEM:RegisterCallback("enter", NS.UpdateVisibility)
		LEM:RegisterCallback("exit", NS.UpdateVisibility)

		LEM:AddFrame(frame, onPositionChanged, defaultPosition, "Better Button Assistant")
	else
		if NS.db.framePoint then
			-- Restore with the point as both anchor and relative point against UIParent,
			-- matching how OnDragStop now saves it (point + x + y only). This round-trips
			-- cleanly, the old frameRelPoint form could apply the saved offsets against a
			-- mismatched relative point and shift the frame on reload.
			frame:ClearAllPoints()
			frame:SetPoint(NS.db.framePoint, NS.UIParent, NS.db.framePoint, NS.db.frameX, NS.db.frameY)
		end
	end

	NS.UpdateLayout()
	NS.UpdateVisibility() -- Call UpdateVisibility after layout

	-- After the core boot, so a Settings API error can't leave the button dead.
	local settingsOk, settingsErr = NS.pcall(NS.RegisterSettings)
	if not settingsOk then
		geterrorhandler()(settingsErr)
	end

	-- Companion features: register their (conditional) events and lay them out.
	NS.UpdateInterruptRegistration()
	NS.UpdateNameplateRegistration()
	NS.UpdateDefensiveRegistration()
	NS.UpdateGapCloserRegistration()
	NS.UpdateKeyPressFlash()

	DelayedUpdateKeybindings() -- Ensure hotkeys are scanned after bars are ready
end

-- ---------------------------------------------------------------------
-- Proc glow mirror
-- ---------------------------------------------------------------------

-- Marks/unmarks a spell (and its current display/override variant) as glowing.
-- Shared by the SHOW/HIDE handlers so the variant-tracking logic lives in one place.
local function MarkSpellGlow(spellID, on)
	-- A secret value can't be a table key, check before indexing.
	if not spellID or (issecretvalue and issecretvalue(spellID)) then
		return
	end
	local v = on or nil
	NS.GlowingSpells[spellID] = v
	local displayID = NS.GetDisplaySpellID and NS.GetDisplaySpellID(spellID)
	if displayID and not (issecretvalue and issecretvalue(displayID)) and displayID ~= spellID then
		NS.GlowingSpells[displayID] = v
	end
end

local function OnGlowShow(spellID)
	MarkSpellGlow(spellID, true)
	Ticker.RequestUpdate()
end

local function OnGlowHide(spellID)
	MarkSpellGlow(spellID, false)
	Ticker.RequestUpdate()
end

-- ---------------------------------------------------------------------
-- Handler contributions (dispatch lives in Core/Events.lua)
-- ---------------------------------------------------------------------

NS.Events.Register({
	ADDON_LOADED = OnAddonLoaded,

	-- Binding / bar / spec / form / stealth changes => rebuild keybind cache.
	UPDATE_BINDINGS = DelayedUpdateKeybindings,
	ACTIONBAR_SLOT_CHANGED = DelayedUpdateKeybindings,
	SPELLS_CHANGED = DelayedUpdateKeybindings,
	ACTIONBAR_PAGE_CHANGED = DelayedUpdateKeybindings,
	UPDATE_BONUS_ACTIONBAR = DelayedUpdateKeybindings,
	UPDATE_VEHICLE_ACTIONBAR = DelayedUpdateKeybindings,
	UPDATE_OVERRIDE_ACTIONBAR = DelayedUpdateKeybindings,
	-- Shapeshift changes both keybinds and (travel-form) visibility.
	UPDATE_SHAPESHIFT_FORM = function()
		DelayedUpdateKeybindings()
		NS.UpdateVisibility()
	end,
	UPDATE_STEALTH = DelayedUpdateKeybindings,
	PLAYER_TALENT_UPDATE = DelayedUpdateKeybindings,
	PLAYER_SPECIALIZATION_CHANGED = DelayedUpdateKeybindings,
	TRAIT_CONFIG_UPDATED = DelayedUpdateKeybindings,
	ACTIVE_PLAYER_SPECIALIZATION_CHANGED = DelayedUpdateKeybindings,

	-- Cooldown swipes: coalesced refresh so the ticker does not need to poll CDs.
	SPELL_UPDATE_COOLDOWN = Ticker.ScheduleCooldownRefresh,
	ACTIONBAR_UPDATE_COOLDOWN = Ticker.ScheduleCooldownRefresh,

	-- Visibility drivers (combat / vehicle / world entry / target / mount).
	PLAYER_REGEN_ENABLED = NS.UpdateVisibility,
	PLAYER_REGEN_DISABLED = NS.UpdateVisibility,
	UNIT_ENTERED_VEHICLE = NS.UpdateVisibility,
	UNIT_EXITED_VEHICLE = NS.UpdateVisibility,
	PLAYER_ENTERING_WORLD = function()
		NS.UpdateVisibility()
		if IsPlayerMoving then
			NS.playerIsMoving = IsPlayerMoving()
		end
	end,
	PLAYER_MOUNT_DISPLAY_CHANGED = NS.UpdateVisibility,
	UNIT_FLAGS = NS.UpdateVisibility,
	-- Movement flips the moving override, coalesced so start/stop strafing in one
	-- frame costs a single refresh.
	PLAYER_STARTED_MOVING = function()
		NS.playerIsMoving = true
		Ticker.RequestUpdate()
	end,
	PLAYER_STOPPED_MOVING = function()
		NS.playerIsMoving = false
		Ticker.RequestUpdate()
	end,
	-- Target change drives visibility, the interrupt module registers its own
	-- PLAYER_TARGET_CHANGED / PLAYER_FOCUS_CHANGED / cast-event handlers.
	PLAYER_TARGET_CHANGED = NS.UpdateVisibility,

	-- Proc/activation glow tracking.
	SPELL_ACTIVATION_OVERLAY_GLOW_SHOW = OnGlowShow,
	SPELL_ACTIVATION_OVERLAY_GLOW_HIDE = OnGlowHide,

	-- Assisted-combat action cast -> the next recommended spell likely changed, so
	-- coalesce an immediate refresh (handler is a no-op if the event never fires).
	ASSISTED_COMBAT_ACTION_SPELL_CAST = OnAssistedCombatUpdate,
})
