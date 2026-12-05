local _, NS = ...

-- ---------------------------------------------------------------------
-- Options: General pages
--
-- The root page plus the Button / Visibility / Keybinds & Cooldowns /
-- Performance subcategories. Receives the shared control builders from
-- Options/Core.lua via the ui table.
-- ---------------------------------------------------------------------

local O = NS.Options

function O.BuildGeneral(ui)
	local category, layout = ui.category, ui.layout
	local Settings = Settings
	local AddCheckbox, AddSlider, AddDropdown = ui.AddCheckbox, ui.AddSlider, ui.AddDropdown
	local AddSectionHeader, AddSettingsButton = ui.AddSectionHeader, ui.AddSettingsButton
	local Choices, Run = ui.Choices, ui.Run
	local cbNow, cbLayout, cbVisibility, cbRestartTicker = ui.cbNow, ui.cbLayout, ui.cbVisibility, ui.cbRestartTicker
	local fmtPx, fmtPt, fmtPctRaw, fmtPct100, fmtMs, fmtNum =
		ui.fmtPx, ui.fmtPt, ui.fmtPctRaw, ui.fmtPct100, ui.fmtMs, ui.fmtNum

	-- ---- General (root page) ----
	AddCheckbox(category, "enabled", "Enabled", "Turn Better Button Assistant on or off.", cbVisibility)
	-- Unlocking also lifts the visibility rules and shows the drag placeholder, so the
	-- lock toggle refreshes visibility and the button, not just the mouse state.
	AddCheckbox(category, "locked", "Locked", "Lock the suggestion button in place. While unlocked the button is always shown so you can drag it.", Run("UpdateMouseState", "UpdateVisibility", "UpdateNow"))

	AddSettingsButton(layout, "Reset All Settings", "Reset All Settings", function()
		StaticPopup_Show("BETTERBUTTONASSISTANT_RESET_CONFIRM")
	end, "Restore all settings to their default values and reload the UI.")

	-- ---- Button (everything about the main suggestion button) ----
	local visualSubcat, visualLayout = Settings.RegisterVerticalLayoutSubcategory(category, "Button")

	AddSectionHeader(visualLayout, "Size & Placement", "How big the button is and where it sits in the UI draw order.")
	AddSlider(visualSubcat, "buttonSize", "Button Size", 20, 100, 2, "Adjust the dimensions of the suggestion button.", cbLayout, fmtPx)
	AddSlider(visualSubcat, "scale", "Scale", 0.5, 2.0, 0.05, "Overall scale of the button.", cbLayout, fmtPct100)
	AddDropdown(visualSubcat, "strata", "Frame Strata", Choices(
		"BACKGROUND", "Background",
		"LOW", "Low",
		"MEDIUM", "Medium",
		"HIGH", "High",
		"DIALOG", "Dialog",
		"FULLSCREEN", "Fullscreen",
		"FULLSCREEN_DIALOG", "Fullscreen Dialog",
		"TOOLTIP", "Tooltip"
	), "Draw order of the button relative to the rest of the UI. Raise it if other frames cover the suggestion.", cbLayout)

	AddSectionHeader(visualLayout, "Glow & Coloring", "The border, assisted highlight, and how the icon tints by range, usability, and resource pooling.")
	AddCheckbox(visualSubcat, "showBorder", "Show Border", "Toggle the Blizzard-style border around the button.", cbLayout)
	AddCheckbox(visualSubcat, "assistedHighlight", "Assisted Highlight", "Always ring the current pick with the blue rotation-helper glow so it stands out. A real proc briefly overrides it with the gold proc glow.", cbNow)
	AddCheckbox(visualSubcat, "rangeColoring", "Range & Usability Coloring", "Tint the suggestion red when out of range, blue when out of power, and grey when unusable.", cbNow)
	AddCheckbox(visualSubcat, "resourcePooling", "Resource Pooling Tint", "Tint the suggestion while you're below the pooling threshold for the resource it spends (energy, focus, rage, runic power, fury, and so on). A nudge to bank a little more before spending. Mana is excluded.", cbNow)
	AddSlider(visualSubcat, "resourcePoolThreshold", "Pooling Threshold", 0, 100, 5, "The button is tinted while the spent resource is below this percent of its maximum.", cbNow, fmtPctRaw)

	AddSectionHeader(visualLayout, "Suggestion", "What the button is allowed to recommend.")
	AddCheckbox(visualSubcat, "checkVisibleButton", "Only Suggest Visible Buttons", "Only suggest spells that are currently on a visible action bar.", cbNow)

	AddSectionHeader(visualLayout, "Tooltip & Skin", "Hover tooltip and Masque skin support.")
	AddCheckbox(visualSubcat, "showTooltip", "Show Tooltip", "Show the spell tooltip on hover. While the frame is locked this keeps the mouse active, otherwise a locked frame is click-through.", Run("UpdateMouseState"))
	AddCheckbox(visualSubcat, "useMasque", "Use Masque", "Skin the button with Masque if it's installed. Requires a UI reload to apply.", function()
		if DEFAULT_CHAT_FRAME then
			DEFAULT_CHAT_FRAME:AddMessage(NS.ADDON_DISPLAY_NAME .. ": Reload your UI (/reload) to apply the Masque change.")
		end
	end)

	-- ---- Visibility (when/how strongly the button shows) ----
	local visibilitySubcat = Settings.RegisterVerticalLayoutSubcategory(category, "Visibility")

	AddDropdown(visibilitySubcat, "showWhen", "Show When", Choices(
		"Always", "Always",
		"HasTarget", "Has Target",
		"InCombat", "In Combat",
		"TargetInCombat", "Target In Combat"
	), "When the button is shown at all: always, only with a target, only in combat, or only when your target is in combat.", cbVisibility)
	AddSlider(visibilitySubcat, "alphaCombat", "Alpha (In Combat)", 0.0, 1.0, 0.05, "Opacity of the frame when in combat.", cbVisibility, fmtPct100)
	AddSlider(visibilitySubcat, "alphaOOC", "Alpha (Out of Combat)", 0.0, 1.0, 0.05, "Opacity of the frame when out of combat.", cbVisibility, fmtPct100)
	AddCheckbox(visibilitySubcat, "hideInVehicle", "Hide in Vehicle", "Hide the frame when in a vehicle.", cbVisibility)
	AddCheckbox(visibilitySubcat, "hideWhenMounted", "Hide When Mounted", "Hide the frame while mounted (includes druid Travel and Flight Form).", cbVisibility)

	-- ---- Keybinds & Cooldowns ----
	local keybindSubcat, keybindLayout = Settings.RegisterVerticalLayoutSubcategory(category, "Keybinds & Cooldowns")

	AddSectionHeader(keybindLayout, "Keybinds", "The bound key shown on the button, and its text size.")
	AddCheckbox(keybindSubcat, "showKeybind", "Show Keybinds", "Show the keybind text on the button.", cbNow)
	AddSlider(keybindSubcat, "keybindFontSize", "Keybind Font Size", 6, 24, 1, "Adjust the size of the keybind text.", cbLayout, fmtPt)
	AddCheckbox(keybindSubcat, "flashOnKeyPress", "Flash On Key Press", "Pulse the button when you press the key bound to the current suggestion, a quick 'yes, that one' confirmation. Works even with the keybind text hidden.", Run("UpdateKeyPressFlash"))

	AddSectionHeader(keybindLayout, "Cooldown & Cast", "The cooldown swipe and optional live cast/channel progress (including Evoker empower release).")
	AddCheckbox(keybindSubcat, "showCooldown", "Show Cooldown", "Show the cooldown swipe on the suggestion.", Run("UpdateLayout", "UpdateNow"))
	AddSlider(keybindSubcat, "cooldownTextScale", "Cooldown Text Scale", 0.5, 2.0, 0.05, "Size of the cooldown countdown numbers. The base size scales with the icon, this multiplies on top so you can tune it to taste.", cbLayout, fmtPct100)
	AddCheckbox(keybindSubcat, "showCastProgress", "Show Cast Progress", "While casting or channeling, fill the swipe with your live cast progress. Evoker empowers clear the swipe once they reach the release stage below.", cbNow)
	AddSlider(keybindSubcat, "empowerMinStage", "Empower Release Stage", 1, 4, 1, "Empowered spells read as 'ready to release' (swipe clears) once the channel reaches this stage.", cbNow, fmtNum)

	-- ---- Performance (polling rates) ----
	local performanceSubcat = Settings.RegisterVerticalLayoutSubcategory(category, "Performance")

	AddSlider(performanceSubcat, "updateRate", "Update Rate", 0.05, 0.5, 0.01, "How often the addon refreshes range coloring, companions and the suggestion in combat. Lower is more responsive but costs more CPU. Suggestion changes from Blizzard also refresh it right away.", cbRestartTicker, fmtMs)
	AddSlider(performanceSubcat, "updateRateOOC", "Update Rate (Out of Combat)", 0.05, 1.0, 0.01, "Polling rate when out of combat. Higher means lower idle CPU. Out of combat the slower of this and the in-combat rate is used.", cbRestartTicker, fmtMs)
end
