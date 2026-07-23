local _, NS = ...

-- ---------------------------------------------------------------------
-- Options: Advanced canvas
--
-- The per-spec custom canvas page: moving override, spell range list,
-- personal defensives (+ health threshold), gap closers, and the
-- account-wide trinket blacklist — all with drag-and-drop editors from
-- Options/Widgets.lua.
-- ---------------------------------------------------------------------

local O = NS.Options
local math_floor = NS.math_floor
local CreateFrame = NS.CreateFrame

local CreateSettingsButton = O.CreateSettingsButton
local CreateModernScrollFrame = O.CreateModernScrollFrame
local SyncAdvancedContentWidth = O.SyncAdvancedContentWidth
local UpdateAdvancedContentHeight = O.UpdateAdvancedContentHeight
local CreateSpellInput = O.CreateSpellInput
local CreateSpellListEditor = O.CreateSpellListEditor
local InvalidateRangeList = O.InvalidateRangeList
local InvalidateDefensiveList = O.InvalidateDefensiveList
local InvalidateGapCloserList = O.InvalidateGapCloserList

local function GetAdvancedCanvasSpecText()
	local label = NS.GetSpecDisplayName and NS.GetSpecDisplayName()
	if not label then
		return "No active specialization."
	end
	return "Current spec: " .. label
end

local function RefreshAdvancedCanvas(canvas)
	if not canvas then
		return
	end

	local cfg = NS.GetSpecConfig and NS.GetSpecConfig()
	if canvas.specText then
		canvas.specText:SetText(GetAdvancedCanvasSpecText())
	end
	if canvas.movingEnabled then
		canvas.movingEnabled:SetChecked(cfg and cfg.movingOverrideEnabled or false)
	end
	if canvas.movingSpellInput then
		canvas.movingSpellInput:SetSpellID((cfg and cfg.movingOverrideSpellID) or 0)
	end
	if canvas.rangeEditor then
		canvas.rangeEditor:SetSpellList((cfg and cfg.spellRangeList) or "")
	end
	if canvas.defensiveEditor then
		canvas.defensiveEditor:SetSpellList((cfg and cfg.defensiveSpellList) or "")
	end
	if canvas.gapCloserEditor then
		canvas.gapCloserEditor:SetSpellList((cfg and cfg.gapCloserSpellList) or "")
	end
	if canvas.trinketBlacklistEditor then
		canvas.trinketBlacklistEditor:SetSpellList((NS.db and NS.db.trinketBlacklist) or "")
	end
	if canvas.defensiveThreshold then
		canvas.defensiveThreshold:SetValue((cfg and cfg.defensiveHealthThreshold) or 0)
	end
	SyncAdvancedContentWidth(canvas)
	UpdateAdvancedContentHeight(canvas)
end

local function RegisterAdvancedCanvas(category)
	if not (Settings and Settings.RegisterCanvasLayoutSubcategory) then
		return
	end

	local canvas = CreateFrame("Frame")
	canvas.scroll = CreateModernScrollFrame(canvas, 8)
	canvas.content = CreateFrame("Frame", nil, canvas.scroll)
	canvas.content:SetWidth(580)
	canvas.content:SetHeight(1)
	canvas.scroll:SetScrollChild(canvas.content)
	canvas.scroll:SetScript("OnSizeChanged", function()
		SyncAdvancedContentWidth(canvas)
	end)

	local content = canvas.content
	local MARGIN = 16   -- left edge indent

	-- ─── Shared layout helpers ───────────────────────────────────────────────

	-- Thin horizontal rule; drawn from the left margin to the right edge.
	local function Divider(anchor, yOff)
		local line = content:CreateTexture(nil, "ARTWORK")
		line:SetHeight(1)
		line:SetColorTexture(1, 1, 1, 0.08)
		line:SetPoint("TOPLEFT",  anchor, "BOTTOMLEFT",  0, yOff or -10)
		line:SetPoint("TOPRIGHT", content, "TOPRIGHT", -MARGIN, yOff or -10)
		return line
	end

	-- Gold section header + optional one-line body note.
	local function Section(anchor, yOff, title, note)
		local hdr = content:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
		hdr:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, yOff or -12)
		hdr:SetTextColor(0.93, 0.82, 0.35)
		hdr:SetText(title)
		if note then
			local body = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
			body:SetPoint("TOPLEFT",  hdr, "BOTTOMLEFT", 0, -4)
			body:SetPoint("TOPRIGHT", content, "TOPRIGHT", -MARGIN, 0)
			body:SetJustifyH("LEFT")
			body:SetWordWrap(true)
			body:SetTextColor(0.65, 0.65, 0.65)
			body:SetText(note)
			return hdr, body
		end
		return hdr
	end

	-- ─── Title block ─────────────────────────────────────────────────────────

	local titleFS = content:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	titleFS:SetPoint("TOPLEFT", content, "TOPLEFT", MARGIN, -14)
	titleFS:SetTextColor(0.93, 0.82, 0.35)
	titleFS:SetText("Advanced")

	canvas.specText = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	canvas.specText:SetPoint("TOPLEFT", titleFS, "BOTTOMLEFT", 0, -4)
	canvas.specText:SetTextColor(0.55, 0.75, 1.0)

	local div0 = Divider(canvas.specText, -8)

	-- ─── Moving Override ──────────────────────────────────────────────────────

	local _, movNote = Section(div0, -10,
		"MOVING OVERRIDE",
		"Replace cast-time suggestions with an instant fallback while you are moving. Instant suggestions are kept as-is.")

	canvas.movingEnabled = CreateFrame("CheckButton", nil, content, "UICheckButtonTemplate")
	canvas.movingEnabled:SetPoint("TOPLEFT", movNote, "BOTTOMLEFT", -2, -8)
	canvas.movingEnabled.Text:SetText("Enable for this spec")
	canvas.movingEnabled:SetScript("OnClick", function(self)
		local cfg = NS.GetSpecConfig and NS.GetSpecConfig()
		if cfg then
			cfg.movingOverrideEnabled = self:GetChecked() and true or false
			if NS.UpdateNow then NS.UpdateNow() end
		end
	end)

	local spellLabel = content:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	spellLabel:SetPoint("TOPLEFT", canvas.movingEnabled, "BOTTOMLEFT", 4, -10)
	spellLabel:SetText("Fallback Spell:")

	canvas.movingSpellInput = CreateSpellInput(content, 490, function(spellID)
		local cfg = NS.GetSpecConfig and NS.GetSpecConfig()
		if cfg then
			cfg.movingOverrideSpellID = spellID
			if NS.UpdateNow then NS.UpdateNow() end
		end
	end)
	canvas.movingSpellInput:SetPoint("LEFT", spellLabel, "RIGHT", 8, 0)

	local div1 = Divider(spellLabel, -8)

	-- ─── Spell Range List ─────────────────────────────────────────────────────

	local _, rangeNote = Section(div1, -10,
		"SPELL RANGE LIST  ·  Per Spec",
		"Overrides the Target Range readout color for this spec. Green = target in range of any listed spell; red = out of range. Leave empty to use the suggested spell automatically.")

	local rangeAddLabel = content:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	rangeAddLabel:SetPoint("TOPLEFT", rangeNote, "BOTTOMLEFT", 0, -10)
	rangeAddLabel:SetText("Add Spell ID(s):")

	canvas.rangeEditor = CreateSpellListEditor(content, 560)
	canvas.rangeEditor.canvas = canvas
	canvas.rangeEditor:SetPoint("TOPLEFT", rangeAddLabel, "BOTTOMLEFT", 0, -6)

	local div2 = Divider(canvas.rangeEditor, -8)

	-- ─── Personal Defensives ─────────────────────────────────────────────────

	local _, defNote = Section(div2, -10,
		"PERSONAL DEFENSIVES  ·  Per Spec",
		"Defensive cooldowns shown as companion icons, in priority order (top = used first). Set a health threshold so the icon only glows when you are at or below that percent. 0 = always glow when ready. Secret health values in combat fail open (always glow).")

	local defAddLabel = content:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	defAddLabel:SetPoint("TOPLEFT", defNote, "BOTTOMLEFT", 0, -10)
	defAddLabel:SetText("Defensive Spell IDs:")

	canvas.defensiveEditor = CreateSpellListEditor(
		content, 560,
		"defensiveSpellList", InvalidateDefensiveList,
		"Empty: drag or enter defensive spell IDs for this spec.",
		nil, NS.ValidateDefensiveSpellID
	)
	canvas.defensiveEditor.canvas = canvas
	canvas.defensiveEditor:SetPoint("TOPLEFT", defAddLabel, "BOTTOMLEFT", 0, -6)

	-- Threshold: single inline row — label | slider | live value label | hint
	local threshLabel = content:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	threshLabel:SetPoint("TOPLEFT", canvas.defensiveEditor, "BOTTOMLEFT", 0, -12)
	threshLabel:SetText("Glow at health ≤")

	canvas.defensiveThreshold = CreateFrame("Slider", nil, content, "OptionsSliderTemplate")
	canvas.defensiveThreshold:SetPoint("LEFT", threshLabel, "RIGHT", 10, 2)
	canvas.defensiveThreshold:SetWidth(160)
	canvas.defensiveThreshold:SetMinMaxValues(0, 100)
	canvas.defensiveThreshold:SetValueStep(5)
	canvas.defensiveThreshold:SetObeyStepOnDrag(true)
	-- Hide the template's built-in Low/High/Value labels; we draw them inline.
	if canvas.defensiveThreshold.Low   then canvas.defensiveThreshold.Low:SetText("0")   end
	if canvas.defensiveThreshold.High  then canvas.defensiveThreshold.High:SetText("100") end

	local threshValueFS = content:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	threshValueFS:SetPoint("LEFT", canvas.defensiveThreshold, "RIGHT", 6, 0)
	threshValueFS:SetText("0")

	local threshPctFS = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	threshPctFS:SetPoint("LEFT", threshValueFS, "RIGHT", 2, 0)
	threshPctFS:SetText("% health  (0 = always glow)")
	threshPctFS:SetTextColor(0.6, 0.6, 0.6)

	canvas.defensiveThreshold:SetScript("OnValueChanged", function(self, value)
		local v = math_floor(value + 0.5)
		threshValueFS:SetText(v)
		local cfg = NS.GetSpecConfig and NS.GetSpecConfig()
		if cfg then
			cfg.defensiveHealthThreshold = v
			if NS.UpdateDefensives then NS.UpdateDefensives() end
		end
	end)

	local div3 = Divider(threshLabel, -14)

	-- ─── Gap Closer ───────────────────────────────────────────────────────────

	local _, gapNote = Section(div3, -10,
		"GAP CLOSER  ·  Per Spec",
		"Movement spells shown one at a time (top = highest priority) whenever the target is beyond melee range. Only known, ready, in-range spells are surfaced. Enable the Gap Closer companion under Companions.")

	local gapAddLabel = content:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	gapAddLabel:SetPoint("TOPLEFT", gapNote, "BOTTOMLEFT", 0, -10)
	gapAddLabel:SetText("Gap Closer Spell IDs:")

	canvas.gapCloserEditor = CreateSpellListEditor(
		content, 560,
		"gapCloserSpellList", InvalidateGapCloserList,
		"Empty: drag or enter movement spell IDs for this spec.",
		nil, NS.ValidateSpellID
	)
	canvas.gapCloserEditor.canvas = canvas
	canvas.gapCloserEditor:SetPoint("TOPLEFT", gapAddLabel, "BOTTOMLEFT", 0, -6)

	local div3b = Divider(canvas.gapCloserEditor, -8)

	-- ─── Trinket Blacklist ────────────────────────────────────────────────────

	local _, blNote = Section(div3b, -10,
		"TRINKET BLACKLIST  ·  Account-wide",
		"Item IDs to hide from the Trinket Tracker — useful for passive trinkets, teleports, or utility items you don't want cluttering the companion. Drag a trinket here to add it.")

	local blAddLabel = content:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	blAddLabel:SetPoint("TOPLEFT", blNote, "BOTTOMLEFT", 0, -10)
	blAddLabel:SetText("Blacklisted Item ID(s):")

	canvas.trinketBlacklistEditor = CreateSpellListEditor(
		content, 560,
		"trinketBlacklist",
		function()
			if NS.wipe then NS.wipe(NS.TrinketBlacklistCache) end
			if NS.UpdateTrinkets then NS.UpdateTrinkets()
			elseif NS.UpdateNow then NS.UpdateNow() end
		end,
		"Empty: no items blacklisted. Drag trinkets here to hide them.",
		function() return NS.db end,
		NS.ValidateItemID,
		true
	)
	canvas.trinketBlacklistEditor.canvas = canvas
	canvas.trinketBlacklistEditor:SetPoint("TOPLEFT", blAddLabel, "BOTTOMLEFT", 0, -6)

	local div4 = Divider(canvas.trinketBlacklistEditor, -8)

	-- ─── Reset ───────────────────────────────────────────────────────────────

	canvas.resetSpec = CreateSettingsButton(content, "Reset Current Spec", 140)
	canvas.resetSpec:SetPoint("TOPLEFT", div4, "BOTTOMLEFT", 0, -10)
	canvas.resetSpec:SetScript("OnClick", function()
		local specKey = NS.GetSpecKey and NS.GetSpecKey()
		if specKey and NS.db and NS.db.specSettings then
			NS.db.specSettings[specKey] = nil
			InvalidateRangeList()
			InvalidateDefensiveList()
			InvalidateGapCloserList()
			RefreshAdvancedCanvas(canvas)
		end
	end)

	local resetNote = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	resetNote:SetPoint("LEFT", canvas.resetSpec, "RIGHT", 10, 0)
	resetNote:SetText("Clears all per-spec settings for the current specialization.")
	resetNote:SetTextColor(0.6, 0.6, 0.6)

	canvas.layoutBottom = canvas.resetSpec

	canvas:SetScript("OnShow", function(self)
		SyncAdvancedContentWidth(self)
		RefreshAdvancedCanvas(self)
	end)

	Settings.RegisterCanvasLayoutSubcategory(category, canvas, "Advanced")
end

O.RefreshAdvancedCanvas = RefreshAdvancedCanvas
O.RegisterAdvancedCanvas = RegisterAdvancedCanvas
