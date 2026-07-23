local _, NS = ...

-- ---------------------------------------------------------------------
-- Options: General pages
--
-- The root page plus the Visuals / Visibility / Keybinds & Cooldowns /
-- Rotation (queue bar) / Performance subcategories. Receives the shared
-- control builders from Options/Core.lua via the ui table.
-- ---------------------------------------------------------------------

local O = NS.Options

function O.BuildGeneral(ui)
	local category, layout = ui.category, ui.layout
	local Settings = Settings
	local AddCheckbox, AddSlider, AddDropdown = ui.AddCheckbox, ui.AddSlider, ui.AddDropdown
	local AddSectionHeader, AddSettingsButton = ui.AddSectionHeader, ui.AddSettingsButton
	local cbNow, cbLayout, cbVisibility, cbRestartTicker = ui.cbNow, ui.cbLayout, ui.cbVisibility, ui.cbRestartTicker
	local fmtPx, fmtPt, fmtPctRaw, fmtPct100, fmtMs, fmtNum =
		ui.fmtPx, ui.fmtPt, ui.fmtPctRaw, ui.fmtPct100, ui.fmtMs, ui.fmtNum

	-- ---- General (root page) ----
	AddCheckbox(category, "enabled", "Enabled", true, "Toggle BetterAssistant on/off.", cbVisibility)
	AddCheckbox(category, "locked", "Locked", false, "Lock the suggestion button in place.", function()
		if NS.UpdateMouseState then
			NS.UpdateMouseState()
		end
	end)

	AddSettingsButton(layout, "Reset All Settings", "Reset All Settings", function()
		StaticPopup_Show("BETTERBUTTONASSISTANT_RESET_CONFIRM")
	end, "Restore all settings to their default values and reload the UI.")

	-- ---- Visuals (pure appearance of the button) ----
	local visualSubcat, visualLayout = Settings.RegisterVerticalLayoutSubcategory(category, "Visuals")

	AddSectionHeader(visualLayout, "Size & Placement", "How big the button is and where it sits in the UI draw order.")
	AddSlider(visualSubcat, "buttonSize", "Button Size", 80, 20, 100, 2, "Adjust the dimensions of the suggestion button.", cbLayout, fmtPx)
	AddSlider(visualSubcat, "scale", "Scale", 1.0, 0.5, 2.0, 0.05, "Overall scale of the assistant UI.", cbLayout, fmtPct100)
	AddCheckbox(visualSubcat, "trueScale", "Pixel-Perfect Scale", false, "Snap the button to whole physical pixels so the icon art stays crisp. The scale slider then multiplies on top of this.", cbLayout)
	AddDropdown(visualSubcat, "strata", "Frame Strata", "MEDIUM", function()
		local c = Settings.CreateControlTextContainer()
		c:Add("BACKGROUND", "Background")
		c:Add("LOW", "Low")
		c:Add("MEDIUM", "Medium")
		c:Add("HIGH", "High")
		c:Add("DIALOG", "Dialog")
		c:Add("FULLSCREEN", "Fullscreen")
		c:Add("FULLSCREEN_DIALOG", "Fullscreen Dialog")
		c:Add("TOOLTIP", "Tooltip")
		return c:GetData()
	end, "Draw order of the button relative to the rest of the UI. Raise it if other frames cover the suggestion.", cbLayout)

	AddSectionHeader(visualLayout, "Icon & Glow", "The button's border, proc glow, and range/usability tinting of the icon.")
	AddCheckbox(visualSubcat, "showBorder", "Show Border", true, "Toggle the Blizzard-style border around the button.", cbLayout)
	AddCheckbox(visualSubcat, "glowEnabled", "Proc Glow", true, "Glow the suggestion when the recommended spell is procced (mirrors Blizzard's action-button glow).", cbNow)
	AddDropdown(visualSubcat, "glowStyle", "Glow Style", "actionbar", function()
		local c = Settings.CreateControlTextContainer()
		c:Add("actionbar", "Action Bar")
		c:Add("onebutton", "Assisted (One Button)")
		return c:GetData()
	end, "Art used for the proc glow. 'Action Bar' is Blizzard's standard button glow; 'Assisted' is the dedicated One Button rotation glow Blizzard shows on the assisted-combat action.", cbLayout)
	AddDropdown(visualSubcat, "glowColor", "Proc Glow Color", "gold", function()
		local c = Settings.CreateControlTextContainer()
		c:Add("gold", "Gold")
		c:Add("green", "Green")
		c:Add("blue", "Blue")
		c:Add("red", "Red")
		c:Add("purple", "Purple")
		c:Add("white", "White (Blizzard)")
		return c:GetData()
	end, "Color tint of the suggestion's proc glow.", cbLayout)
	AddCheckbox(visualSubcat, "rangeColoring", "Range & Usability Coloring", true, "Tint the suggestion red when out of range, blue when out of power, and grey when unusable.", cbNow)

	AddSectionHeader(visualLayout, "Tooltip & Skinning", "Hover tooltip and Masque skin support.")
	AddCheckbox(visualSubcat, "showTooltip", "Show Tooltip", false, "Show the spell tooltip on hover. While the frame is locked this keeps the mouse active; otherwise a locked frame is click-through.", function()
		if NS.UpdateMouseState then
			NS.UpdateMouseState()
		end
	end)
	AddCheckbox(visualSubcat, "useMasque", "Use Masque", true, "Skin the button with Masque if it's installed. Requires a UI reload to apply.", function()
		if DEFAULT_CHAT_FRAME then
			DEFAULT_CHAT_FRAME:AddMessage(NS.ADDON_DISPLAY_NAME .. ": Reload your UI (/reload) to apply the Masque change.")
		end
	end)

	-- ---- Visibility (when/how strongly the button shows) ----
	local visibilitySubcat = Settings.RegisterVerticalLayoutSubcategory(category, "Visibility")

	AddDropdown(visibilitySubcat, "showWhen", "Show When", "Always", function()
		local c = Settings.CreateControlTextContainer()
		c:Add("Always", "Always")
		c:Add("HasTarget", "Has Target")
		c:Add("InCombat", "In Combat")
		c:Add("TargetInCombat", "Target In Combat")
		return c:GetData()
	end, "When the button is shown at all: always, only with a target, only in combat, or only when your target is in combat.", cbVisibility)
	AddSlider(visibilitySubcat, "alphaCombat", "Alpha (In Combat)", 1.0, 0.0, 1.0, 0.05, "Opacity of the frame when in combat.", cbVisibility, fmtPct100)
	AddSlider(visibilitySubcat, "alphaOOC", "Alpha (Out of Combat)", 0.5, 0.0, 1.0, 0.05, "Opacity of the frame when out of combat.", cbVisibility, fmtPct100)
	AddCheckbox(visibilitySubcat, "hideInVehicle", "Hide in Vehicle", true, "Hide the frame when in a vehicle.", cbVisibility)
	AddCheckbox(visibilitySubcat, "hideWhenMounted", "Hide When Mounted", false, "Hide the frame while mounted (includes druid Travel and Flight Form).", cbVisibility)

	-- ---- Keybinds & Cooldowns ----
	local keybindSubcat, keybindLayout = Settings.RegisterVerticalLayoutSubcategory(category, "Keybinds & Cooldowns")

	AddSectionHeader(keybindLayout, "Keybinds", "The bound key shown on the button, and its text size.")
	AddCheckbox(keybindSubcat, "showKeybind", "Show Keybinds", true, "Show the keybind text on the button.", cbNow)
	AddSlider(keybindSubcat, "keybindFontSize", "Keybind Font Size", 12, 6, 24, 1, "Adjust the size of the keybind text.", cbLayout, fmtPt)
	AddCheckbox(keybindSubcat, "flashOnKeyPress", "Flash On Key Press", true, "Pulse the button when you press the key bound to the current suggestion — a quick 'yes, that one' confirmation. Works even with the keybind text hidden.", function()
		if NS.UpdateKeyPressFlash then
			NS.UpdateKeyPressFlash()
		end
	end)

	AddSectionHeader(keybindLayout, "Cooldown & Cast", "The cooldown swipe and optional live cast/channel progress (including Evoker empower release).")
	AddCheckbox(keybindSubcat, "showCooldown", "Show Cooldown", true, "Show the cooldown swipe on the suggestion (where the client allows it; Midnight may mark cooldowns secret).", function()
		cbLayout()
		cbNow()
	end)
	AddCheckbox(keybindSubcat, "showCastProgress", "Show Cast Progress", false, "While casting or channeling, fill the swipe with your live cast progress. Evoker empowers clear the swipe once they reach the release stage below.", cbNow)
	AddSlider(keybindSubcat, "empowerMinStage", "Empower Release Stage", 1, 1, 4, 1, "Empowered spells read as 'ready to release' (swipe clears) once the channel reaches this stage.", cbNow, fmtNum)

	-- ---- Rotation (what gets suggested + resource hints) ----
	local rotationSubcat = Settings.RegisterVerticalLayoutSubcategory(category, "Rotation")

	AddCheckbox(rotationSubcat, "checkVisibleButton", "Check Visible Buttons", true, "Only suggest spells that are currently visible on your action bars.")
	-- Queue bar (queue-first display). A shared refresh: relayout + re-render.
	local function cbQueue()
		if NS.InvalidateCompanionLayout then
			NS.InvalidateCompanionLayout()
		end
		if NS.LayoutCompanions then
			NS.LayoutCompanions()
		end
		if NS.UpdateNow then
			NS.UpdateNow()
		end
	end
	AddSlider(rotationSubcat, "queueLength", "Queue Length", 4, 1, 8, 1, "Total icons in the queue, including the main button. 1 = the classic single-button look; higher values preview the upcoming rotation (procs float to the front).", cbQueue, fmtNum)
	AddSlider(rotationSubcat, "queueIconSize", "Queue Icon Size", 34, 16, 60, 2, "Size of each upcoming-spell icon (the main button keeps its own Button Size).", cbQueue, fmtPx)
	AddSlider(rotationSubcat, "queueSpacing", "Queue Icon Spacing", 4, 0, 20, 1, "Gap between queue icons.", cbQueue, fmtPx)
	AddDropdown(rotationSubcat, "queueGrowth", "Queue Growth", "RIGHT", function()
		local c = Settings.CreateControlTextContainer()
		c:Add("RIGHT", "Right (default)")
		c:Add("LEFT", "Left")
		c:Add("UP", "Up")
		c:Add("DOWN", "Down")
		return c:GetData()
	end, "The direction the upcoming-spell icons grow out of the main button.", cbQueue)
	AddCheckbox(rotationSubcat, "queueCombatOnly", "Queue: Combat Only", false, "Only show the upcoming-spell icons while you're in combat (the main button follows its own visibility rules).", cbQueue)
	AddCheckbox(rotationSubcat, "queueShowKeybinds2Plus", "Queue Keybinds", true, "Show keybind text on the upcoming-spell icons.", cbQueue)
	AddCheckbox(rotationSubcat, "queueShowCooldowns2Plus", "Queue Cooldowns", true, "Show the secret-safe cooldown swipe on the upcoming-spell icons (confirmed on-cooldown icons are dimmed).", cbQueue)
	AddCheckbox(rotationSubcat, "queueProcGlow2Plus", "Queue Proc Glow", true, "Glow upcoming-spell icons whose spell currently has an active proc.", cbQueue)
	AddCheckbox(rotationSubcat, "queueDimUnusable2Plus", "Queue Dim Unusable", true, "Desaturate upcoming-spell icons that are confirmed unusable or out of resources (only applies when Range & Usability Coloring is off).", cbQueue)
	AddCheckbox(rotationSubcat, "resourcePooling", "Resource Pooling Tint", false, "Tint the suggestion while you're below the pooling threshold for the resource it spends (energy, focus, rage, runic power, fury, ...). Tells you to bank a little more before spending. Mana is excluded.", cbNow)
	AddSlider(rotationSubcat, "resourcePoolThreshold", "Pooling Threshold", 40, 0, 100, 5, "The button is tinted while the spent resource is below this percent of its maximum.", cbNow, fmtPctRaw)

	-- ---- Performance (polling rates) ----
	local performanceSubcat = Settings.RegisterVerticalLayoutSubcategory(category, "Performance")

	AddSlider(performanceSubcat, "updateRate", "Update Rate", 0.12, 0.05, 0.5, 0.01, "How often (in seconds) the addon checks for a new spell suggestion. Lower = more responsive but higher CPU.", cbRestartTicker, fmtMs)
	AddSlider(performanceSubcat, "updateRateOOC", "Update Rate (Out of Combat)", 0.25, 0.05, 1.0, 0.01, "Polling rate when out of combat. Higher = lower idle CPU. The faster of this and the in-combat rate is used.", cbRestartTicker, fmtMs)
end
