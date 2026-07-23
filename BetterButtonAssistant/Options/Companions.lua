local _, NS = ...

-- ---------------------------------------------------------------------
-- Options: Companions page
--
-- One page, split into labelled sections (Interrupt / Nameplate Counter /
-- Target Range / Defensives / Trinkets / Gap Closer) so each companion's
-- controls read as their own group.
-- ---------------------------------------------------------------------

local O = NS.Options

function O.BuildCompanions(ui)
	local category = ui.category
	local AddCheckbox, AddSlider, AddDropdown = ui.AddCheckbox, ui.AddSlider, ui.AddDropdown
	local AddSectionHeader = ui.AddSectionHeader
	local cbLayout = ui.cbLayout
	local fmtPx, fmtNum, fmtYd = ui.fmtPx, ui.fmtNum, ui.fmtYd

	-- ---- Companions (extra widgets around the button) ----
	-- One page, split into labelled sections (Interrupt / Nameplate Counter / Target
	-- Range / Trinkets) so each companion's controls read as their own group.
	local companionSubcat, companionLayout = Settings.RegisterVerticalLayoutSubcategory(category, "Companions")

	AddSectionHeader(companionLayout, "Shared Display", "Display options shared by the small companion icons around the main suggestion.")
	AddCheckbox(companionSubcat, "companionCooldownNumbers", "Companion Cooldown Numbers", false, "Show Blizzard cooldown countdown numbers on companion cooldown swipes (interrupt, defensives, trinkets, and rotation queue). Off by default to keep the icons clean.", function()
		if NS.LayoutCompanions then
			NS.LayoutCompanions()
		end
		if NS.UpdateNow then
			NS.UpdateNow()
		end
	end)

	-- Shared position-preset option list reused by all four companion groups.
	-- "right" / "left": icons stack vertically alongside the button.
	-- "above" / "below": icons stack horizontally above/below the button.
	local function positionOptions()
		local c = Settings.CreateControlTextContainer()
		c:Add("right",  "Right (vertical)")
		c:Add("left",   "Left (vertical)")
		c:Add("above",  "Above (horizontal)")
		c:Add("below",  "Below (horizontal)")
		return c:GetData()
	end

	AddSectionHeader(companionLayout, "Interrupt", "A companion icon that lights up when the watched unit is casting an interruptible spell and your interrupt is in range and ready. Optional enrage-cleanse overlay draws on the same slot when soothe is available.")
	AddCheckbox(companionSubcat, "interruptEnabled", "Interrupt Indicator", false, "Show a companion icon (right of the button) that lights up when the watched unit is casting an interruptible spell and your interrupt is in range and ready.", function()
		if NS.UpdateInterruptRegistration then
			NS.UpdateInterruptRegistration()
		end
		if NS.LayoutCompanions then
			NS.LayoutCompanions()
		end
	end)
	AddDropdown(companionSubcat, "interruptUnit", "Interrupt Watches", "target", function()
		local c = Settings.CreateControlTextContainer()
		c:Add("target", "Target")
		c:Add("focus", "Focus")
		c:Add("auto", "Auto (Focus or Target)")
		return c:GetData()
	end, "Which unit the interrupt indicator watches. 'Auto' follows whichever of your focus or target is currently casting (focus first) — ideal for Mythic+ focus-kicking.", function()
		if NS.UpdateInterruptRegistration then
			NS.UpdateInterruptRegistration()
		end
	end)
	AddCheckbox(companionSubcat, "interruptGlow", "Interrupt: Kick Now Glow", true, "Show a proc-style glow while the watched unit is casting or channeling and your interrupt is ready. Hides only when we can confirm the cast is not interruptible.", function()
		if NS.UpdateInterrupt then
			NS.UpdateInterrupt()
		end
	end)
	AddCheckbox(companionSubcat, "sootheEnabled", "Enrage Cleanse (Soothe)", false, "When the watched unit is enraged and you have a soothe (Soothe, Tranq Shot, Shiv, …), show a green cue on top of the interrupt icon. Enrage is detected via Blizzard's DispelType color curve (never read as a Lua boolean). Overlay wins over the kick while up.", function()
		if NS.UpdateInterruptRegistration then
			NS.UpdateInterruptRegistration()
		end
		if NS.LayoutCompanions then
			NS.LayoutCompanions()
		end
	end)
	AddSlider(companionSubcat, "interruptSpacing", "Interrupt Icon Spacing", 4, 0, 50, 1, "Gap between the main button edge and the interrupt icon.", function()
		if NS.LayoutCompanions then
			NS.LayoutCompanions()
		end
	end, fmtPx)
	AddDropdown(companionSubcat, "interruptPosition", "Interrupt Position", "right", positionOptions,
		"Which side of the main button the interrupt icon appears on.", function()
		if NS.LayoutCompanions then NS.LayoutCompanions() end
	end)

	AddSectionHeader(companionLayout, "Nameplate Counter", "A count above the button of how many attackable enemies have a nameplate up — a quick read on how many things are on you for AoE decisions.")
	AddCheckbox(companionSubcat, "nameplateCounterEnabled", "Nameplate Enemy Counter", false, "Show a count above the button of how many attackable enemies have a nameplate up (handy for AoE decisions).", function()
		if NS.UpdateNameplateRegistration then
			NS.UpdateNameplateRegistration()
		end
	end)
	AddCheckbox(companionSubcat, "nameplateCounterCombatOnly", "Counter: Combat Only", true, "Only show the enemy counter while you're in combat.", function()
		if NS.UpdateNameplateCounter then
			NS.UpdateNameplateCounter()
		end
	end)
	AddSlider(companionSubcat, "nameplateCounterMin", "Counter: Minimum Enemies", 1, 1, 10, 1, "Only show the counter once at least this many enemies are up.", function()
		if NS.UpdateNameplateCounter then
			NS.UpdateNameplateCounter()
		end
	end, fmtNum)

	AddSectionHeader(companionLayout, "Target Range Readout", "An estimated distance (yards) to your target below the button, colored by whether the suggested spell is in range. Works with zero setup; optionally override the coloring per spec via the Advanced Spell Range List.")
	AddCheckbox(companionSubcat, "rangeReadoutEnabled", "Target Range Readout", false, "Show an estimated distance (yards) to your target below the button. It's colored green/red by whether the suggested spell is in range — no setup needed. (Optionally override this per spec with a Spell Range List in Advanced.)", function()
		if NS.UpdateRangeReadout then
			NS.UpdateRangeReadout()
		end
		if NS.LayoutCompanions then
			NS.LayoutCompanions()
		end
	end)
	AddCheckbox(companionSubcat, "rangeReadoutCombatOnly", "Range Readout: Combat Only", false, "Only show the target range readout while you're in combat.", function()
		if NS.UpdateRangeReadout then
			NS.UpdateRangeReadout()
		end
	end)

	AddSectionHeader(companionLayout, "Personal Defensives", "Per-spec defensive cooldowns (configured in Advanced) shown as companion icons. Glow when ready, usable, and your health is at or below the optional threshold.")
	AddCheckbox(companionSubcat, "defensivesEnabled", "Defensives Tracker", false, "Show your configured defensive spells for this spec. Add spell IDs in Advanced → Personal Defensives.", function()
		if NS.UpdateDefensiveRegistration then
			NS.UpdateDefensiveRegistration()
		end
		if NS.LayoutCompanions then
			NS.LayoutCompanions()
		end
	end)
	AddCheckbox(companionSubcat, "defensiveGlow", "Defensives: Ready Glow", true, "Proc-style glow when a defensive is off cooldown, usable, and the health gate passes.", function()
		if NS.UpdateDefensives then
			NS.UpdateDefensives()
		end
	end)
	AddDropdown(companionSubcat, "defensiveGlowColor", "Defensives: Glow Color", "green", function()
		local c = Settings.CreateControlTextContainer()
		c:Add("gold", "Gold")
		c:Add("green", "Green")
		c:Add("blue", "Blue")
		c:Add("red", "Red")
		c:Add("purple", "Purple")
		c:Add("white", "White (Blizzard)")
		return c:GetData()
	end, "Color tint of the defensive ready glow.", cbLayout)
	AddCheckbox(companionSubcat, "defensiveCombatOnly", "Defensives: Combat Only", false, "Only show defensive icons while you're in combat.", function()
		if NS.UpdateDefensives then
			NS.UpdateDefensives()
		end
	end)
	AddSlider(companionSubcat, "defensiveSize", "Defensive Icon Size", 32, 16, 64, 1, "Size (in pixels) of each defensive icon.", function()
		if NS.LayoutCompanions then
			NS.LayoutCompanions()
		end
	end, fmtPx)
	AddSlider(companionSubcat, "defensiveSpacing", "Defensive Icon Spacing", 4, 0, 50, 1, "Gap between the button and the defensive group, and between defensive icons.", function()
		if NS.LayoutCompanions then
			NS.LayoutCompanions()
		end
	end, fmtPx)
	AddDropdown(companionSubcat, "defensivePosition", "Defensive Position", "left", positionOptions,
		"Which side of the main button defensive icons appear on. When set to the same side as Trinkets, both groups stack together (defensives below trinkets).", function()
		if NS.LayoutCompanions then NS.LayoutCompanions() end
	end)

	AddSectionHeader(companionLayout, "Trinkets", "Your equipped trinkets with a cooldown swipe and a brief glow when one comes off cooldown. Optionally filter to on-use trinkets only and restrict to combat.")
	AddCheckbox(companionSubcat, "trinketEnabled", "Trinket Tracker", false, "Show your equipped trinkets with a cooldown swipe and a brief glow when one comes off cooldown.", function()
		if NS.UpdateTrinketRegistration then
			NS.UpdateTrinketRegistration()
		end
		if NS.LayoutCompanions then
			NS.LayoutCompanions()
		end
	end)
	AddCheckbox(companionSubcat, "trinketOnUseOnly", "Trinkets: On-Use Only", true, "Only show trinkets that have an on-use effect (hide passive/stat trinkets).", function()
		if NS.UpdateTrinkets then
			NS.UpdateTrinkets()
		end
	end)
	AddCheckbox(companionSubcat, "trinketCombatOnly", "Trinkets: Combat Only", false, "Only show the trinkets while you're in combat.", function()
		if NS.UpdateTrinkets then
			NS.UpdateTrinkets()
		end
	end)
	AddSlider(companionSubcat, "trinketSize", "Trinket Icon Size", 36, 16, 64, 1, "Size (in pixels) of the trinket icons.", function()
		if NS.LayoutCompanions then
			NS.LayoutCompanions()
		end
	end, fmtPx)
	AddSlider(companionSubcat, "trinketSpacing", "Trinket Icon Spacing", 4, 0, 50, 1, "Gap between the main button and the trinket group, and between the two trinket icons.", function()
		if NS.LayoutCompanions then
			NS.LayoutCompanions()
		end
	end, fmtPx)
	AddDropdown(companionSubcat, "trinketPosition", "Trinket Position", "above", positionOptions,
		"Which side of the main button the trinket icons appear on. When set to the same side as Defensives, both groups stack together (trinkets closer to the button).", function()
		if NS.LayoutCompanions then NS.LayoutCompanions() end
	end)

	AddSectionHeader(companionLayout, "Gap Closer", "A single icon that surfaces your best movement spell (configured per spec in Advanced) whenever the target sits beyond melee range — a nudge to close the distance.")
	AddCheckbox(companionSubcat, "gapCloserEnabled", "Gap Closer", false, "Show a gap-closer icon while the target is past melee range. Add your movement spells per spec in Advanced → Gap Closer.", function()
		if NS.UpdateGapCloserRegistration then
			NS.UpdateGapCloserRegistration()
		end
		if NS.LayoutCompanions then
			NS.LayoutCompanions()
		end
	end)
	AddCheckbox(companionSubcat, "gapCloserGlow", "Gap Closer: Ready Glow", true, "Proc-style glow while the gap closer is off cooldown and ready to press.", function()
		if NS.UpdateGapClosers then
			NS.UpdateGapClosers()
		end
	end)
	AddDropdown(companionSubcat, "gapCloserGlowColor", "Gap Closer: Glow Color", "blue", function()
		local c = Settings.CreateControlTextContainer()
		c:Add("gold", "Gold")
		c:Add("green", "Green")
		c:Add("blue", "Blue")
		c:Add("red", "Red")
		c:Add("purple", "Purple")
		c:Add("white", "White (Blizzard)")
		return c:GetData()
	end, "Color tint of the gap-closer ready glow.", cbLayout)
	AddCheckbox(companionSubcat, "gapCloserCombatOnly", "Gap Closer: Combat Only", false, "Only show the gap closer while you're in combat.", function()
		if NS.UpdateGapClosers then
			NS.UpdateGapClosers()
		end
	end)
	AddSlider(companionSubcat, "gapCloserMeleeYards", "Gap Closer: Melee Range", 5, 5, 15, 1, "The target counts as 'out of melee' beyond this many yards. Raise it for specs with extra reach.", function()
		if NS.UpdateGapClosers then
			NS.UpdateGapClosers()
		end
	end, fmtYd)
	AddSlider(companionSubcat, "gapCloserSize", "Gap Closer Icon Size", 36, 16, 64, 1, "Size (in pixels) of the gap-closer icon.", function()
		if NS.LayoutCompanions then
			NS.LayoutCompanions()
		end
	end, fmtPx)
	AddSlider(companionSubcat, "gapCloserSpacing", "Gap Closer Icon Spacing", 4, 0, 50, 1, "Gap between the main button and the gap-closer icon.", function()
		if NS.LayoutCompanions then
			NS.LayoutCompanions()
		end
	end, fmtPx)
	AddDropdown(companionSubcat, "gapCloserPosition", "Gap Closer Position", "above", positionOptions,
		"Which side of the main button the gap-closer icon appears on. Shares a stack with any other group set to the same side.", function()
		if NS.LayoutCompanions then NS.LayoutCompanions() end
	end)
end
