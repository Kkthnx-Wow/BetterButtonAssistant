local _, NS = ...

-- ---------------------------------------------------------------------
-- Options: Companions page
--
-- One page, split into labelled sections (Interrupt / Nameplate Counter /
-- Target Range / Defensives / Gap Closer) so each companion's
-- controls read as their own group.
-- ---------------------------------------------------------------------

local O = NS.Options

function O.BuildCompanions(ui)
	local category = ui.category
	local AddCheckbox, AddSlider, AddDropdown = ui.AddCheckbox, ui.AddSlider, ui.AddDropdown
	local AddSectionHeader, Choices, Run = ui.AddSectionHeader, ui.Choices, ui.Run
	local cbLayout = ui.cbLayout
	local fmtPx, fmtNum, fmtYd = ui.fmtPx, ui.fmtNum, ui.fmtYd

	local companionSubcat, companionLayout = Settings.RegisterVerticalLayoutSubcategory(category, "Companions")

	-- Callbacks shared by several controls.
	local relayout = Run("LayoutCompanions")
	local interruptRegistration = Run("UpdateInterruptRegistration", "LayoutCompanions")

	-- Shared option lists.
	-- "right" / "left": icons stack vertically alongside the button.
	-- "above" / "below": icons stack horizontally above/below the button.
	local positionOptions = Choices(
		"right", "Right (vertical)",
		"left", "Left (vertical)",
		"above", "Above (horizontal)",
		"below", "Below (horizontal)"
	)
	local glowColorOptions = Choices(
		"gold", "Gold",
		"green", "Green",
		"blue", "Blue",
		"red", "Red",
		"purple", "Purple",
		"white", "White (Blizzard)"
	)

	AddSectionHeader(companionLayout, "Shared Display", "Display options shared by the small companion icons around the main suggestion.")
	AddCheckbox(companionSubcat, "companionCooldownNumbers", "Companion Cooldown Numbers", "Show Blizzard cooldown countdown numbers on companion cooldown swipes (interrupt and defensives). Off by default to keep the icons clean.", Run("LayoutCompanions", "UpdateNow"))

	-- ---- Interrupt ----
	AddSectionHeader(companionLayout, "Interrupt", "A companion icon that lights up when the watched unit is casting an interruptible spell and your interrupt is in range and ready. Optional enrage-cleanse overlay draws on the same slot when soothe is available.")
	AddCheckbox(companionSubcat, "interruptEnabled", "Interrupt Indicator", "Show a companion icon that lights up when the watched unit is casting an interruptible spell and your interrupt is in range and ready.", interruptRegistration)
	AddDropdown(companionSubcat, "interruptUnit", "Interrupt Watches", Choices(
		"target", "Target",
		"focus", "Focus",
		"auto", "Auto (Focus or Target)"
	), "Which unit the interrupt indicator watches. Auto follows whichever of your focus or target is currently casting (focus first), ideal for Mythic+ focus-kicking.", Run("UpdateInterruptRegistration"))
	AddCheckbox(companionSubcat, "interruptGlow", "Interrupt: Kick Now Glow", "Show a proc-style glow while the watched unit is casting or channeling and your interrupt is ready. Hides only when we can confirm the cast is not interruptible.", Run("UpdateInterrupt"))
	AddCheckbox(companionSubcat, "sootheEnabled", "Enrage Cleanse (Soothe)", "When the watched unit is enraged and you have a soothe (Soothe, Tranq Shot, Shiv, and similar), show a green cue on top of the interrupt icon. The overlay wins over the kick while it is up.", interruptRegistration)
	AddSlider(companionSubcat, "interruptSpacing", "Companion Spacing", 0, 50, 1, "Gap between the main button edge and the first companion on each side.", relayout, fmtPx)
	AddDropdown(companionSubcat, "interruptPosition", "Interrupt Position", positionOptions, "Which side of the main button the interrupt icon appears on.", relayout)

	-- ---- Nameplate counter ----
	AddSectionHeader(companionLayout, "Nameplate Counter", "A count above the button of how many attackable enemies have a nameplate up, a quick read on how many things are on you for AoE decisions.")
	AddCheckbox(companionSubcat, "nameplateCounterEnabled", "Nameplate Enemy Counter", "Show a count above the button of how many attackable enemies have a nameplate up (handy for AoE decisions).", Run("UpdateNameplateRegistration", "LayoutCompanions"))
	AddCheckbox(companionSubcat, "nameplateCounterCombatOnly", "Counter: Combat Only", "Only show the enemy counter while you are in combat.", Run("UpdateNameplateCounter"))
	AddSlider(companionSubcat, "nameplateCounterMin", "Counter: Minimum Enemies", 1, 10, 1, "Only show the counter once at least this many enemies are up.", Run("UpdateNameplateCounter"), fmtNum)

	-- ---- Target range readout ----
	AddSectionHeader(companionLayout, "Target Range Readout", "An estimated distance (yards) to your target below the button, colored by whether the suggested spell is in range. Works with zero setup. Optionally override the coloring per spec via the Advanced Spell Range List.")
	AddCheckbox(companionSubcat, "rangeReadoutEnabled", "Target Range Readout", "Show an estimated distance (yards) to your target below the button. It is colored green or red by whether the suggested spell is in range, no setup needed. Optionally override this per spec with a Spell Range List in Advanced.", Run("LayoutCompanions", "UpdateRangeReadout"))
	AddCheckbox(companionSubcat, "rangeReadoutCombatOnly", "Range Readout: Combat Only", "Only show the target range readout while you are in combat.", Run("UpdateRangeReadout"))

	-- ---- Personal defensives ----
	AddSectionHeader(companionLayout, "Personal Defensives", "Per-spec defensive cooldowns (configured in Advanced) shown as companion icons. Glow when ready, usable, and your health is at or below the optional threshold.")
	AddCheckbox(companionSubcat, "defensivesEnabled", "Defensives Tracker", "Show your defensive cooldowns as companion icons. Uses a built-in list per spec out of the box, override it per spec in Advanced.", Run("UpdateDefensives", "LayoutCompanions"))
	AddSlider(companionSubcat, "defensiveMax", "Max Defensives", 1, NS.MAX_DEFENSIVE_SLOTS, 1, "How many defensive icons to show at once. Limited by how many defensives are in your list for this spec.", Run("UpdateDefensives", "LayoutCompanions"), fmtNum)
	AddCheckbox(companionSubcat, "defensiveGlow", "Defensives: Ready Glow", "Proc-style glow when a defensive is off cooldown, usable, and the health gate passes.", Run("UpdateDefensives"))
	AddDropdown(companionSubcat, "defensiveGlowColor", "Defensives: Glow Color", glowColorOptions, "Color tint of the defensive ready glow.", cbLayout)
	AddCheckbox(companionSubcat, "defensiveCombatOnly", "Defensives: Combat Only", "Only show defensive icons while you are in combat.", Run("UpdateDefensives"))
	AddSlider(companionSubcat, "defensiveSize", "Defensive Icon Size", 16, 64, 1, "Size (in pixels) of each defensive icon.", relayout, fmtPx)
	AddSlider(companionSubcat, "defensiveSpacing", "Defensive Icon Spacing", 0, 50, 1, "Gap between defensive icons.", relayout, fmtPx)
	AddDropdown(companionSubcat, "defensivePosition", "Defensive Position", positionOptions, "Which side of the main button defensive icons appear on.", relayout)

	-- ---- Gap closer ----
	AddSectionHeader(companionLayout, "Gap Closer", "A single icon that surfaces your best movement spell (configured per spec in Advanced) whenever the target sits beyond melee range, a nudge to close the distance.")
	AddCheckbox(companionSubcat, "gapCloserEnabled", "Gap Closer", "Show a gap-closer icon while the target is past melee range. Add your movement spells per spec in Advanced, Gap Closer.", Run("UpdateGapClosers", "LayoutCompanions"))
	AddCheckbox(companionSubcat, "gapCloserGlow", "Gap Closer: Ready Glow", "Proc-style glow while the gap closer is off cooldown and ready to press.", Run("UpdateGapClosers"))
	AddDropdown(companionSubcat, "gapCloserGlowColor", "Gap Closer: Glow Color", glowColorOptions, "Color tint of the gap-closer ready glow.", cbLayout)
	AddCheckbox(companionSubcat, "gapCloserCombatOnly", "Gap Closer: Combat Only", "Only show the gap closer while you are in combat.", Run("UpdateGapClosers"))
	AddSlider(companionSubcat, "gapCloserMeleeYards", "Gap Closer: Melee Range", 5, 15, 1, "The target counts as out of melee beyond this many yards. Raise it for specs with extra reach.", Run("UpdateGapClosers"), fmtYd)
	AddSlider(companionSubcat, "gapCloserSize", "Gap Closer Icon Size", 16, 64, 1, "Size (in pixels) of the gap-closer icon.", relayout, fmtPx)
	AddSlider(companionSubcat, "gapCloserSpacing", "Gap Closer Icon Spacing", 0, 50, 1, "Gap between icons in the gap-closer group.", relayout, fmtPx)
	AddDropdown(companionSubcat, "gapCloserPosition", "Gap Closer Position", positionOptions, "Which side of the main button the gap-closer icon appears on. Shares a stack with any other group set to the same side.", relayout)
end
