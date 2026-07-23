local _, NS = ...

-- ---------------------------------------------------------------------
-- Options: shared widgets
--
-- First options file to load; creates the NS.Options table the other
-- options files attach to. Hand-built controls for the Advanced canvas:
-- edit boxes, spell inputs with cursor drag-and-drop, and the reusable
-- spell/item list editor (used for range list, defensives, gap closers,
-- and the trinket blacklist).
-- ---------------------------------------------------------------------

local O = {}
NS.Options = O

local math_floor = NS.math_floor
local CreateFrame = NS.CreateFrame

local function CreateSettingsEditBox(parent, width, height, numeric)
	local box = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
	box:SetAutoFocus(false)
	box:SetSize(width or 120, height or 24)
	-- Numeric for single-ID inputs; free text for comma-separated lists.
	box:SetNumeric(numeric ~= false)
	box:SetTextInsets(6, 6, 0, 0)
	box:SetScript("OnEscapePressed", function(self)
		self:ClearFocus()
	end)
	return box
end

local function CreateSettingsButton(parent, text, width)
	local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	button:SetSize(width or 70, 22)
	button:SetText(text)
	return button
end

local function ParseSpellList(raw)
	if NS.ParseSpellIDList then
		return NS.ParseSpellIDList(raw)
	end
	return {}, {}
end

local function FormatSpellList(ids)
	if NS.FormatSpellIDList then
		return NS.FormatSpellIDList(ids)
	end
	return ""
end

local function InvalidateRangeList()
	if NS.SpecSpellRangeCache then
		NS.wipe(NS.SpecSpellRangeCache)
	end
	if NS.UpdateNow then
		NS.UpdateNow()
	end
end

local function InvalidateDefensiveList()
	if NS.SpecDefensiveCache then
		NS.wipe(NS.SpecDefensiveCache)
	end
	if NS.UpdateDefensives then
		NS.UpdateDefensives()
	elseif NS.UpdateNow then
		NS.UpdateNow()
	end
end

local function InvalidateGapCloserList()
	if NS.SpecGapCloserCache then
		NS.wipe(NS.SpecGapCloserCache)
	end
	if NS.UpdateGapClosers then
		NS.UpdateGapClosers()
	elseif NS.UpdateNow then
		NS.UpdateNow()
	end
end

-- Modern MinimalScrollBar scroll container (ScrollFrameTemplate + ScrollFrame_OnLoad).
-- Falls back to the legacy UIPanelScrollFrameTemplate if the template is unavailable.
local function CreateModernScrollFrame(parent, inset)
	inset = inset or 4
	local scroll = CreateFrame("ScrollFrame", nil, parent, "ScrollFrameTemplate")
	if not (scroll and scroll.ScrollBar and ScrollUtil and ScrollUtil.InitScrollFrameWithScrollBar) then
		scroll = CreateFrame("ScrollFrame", nil, parent, "UIPanelScrollFrameTemplate")
	end
	scroll:SetPoint("TOPLEFT", parent, "TOPLEFT", inset, -inset)
	scroll:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -inset, inset)
	if scroll.ScrollBar and scroll.ScrollBar.SetHideIfUnscrollable then
		scroll.ScrollBar:SetHideIfUnscrollable(true)
	end
	return scroll
end

local function SyncAdvancedContentWidth(canvas)
	if not (canvas and canvas.scroll and canvas.content) then
		return
	end
	local w = canvas.scroll:GetWidth()
	if w and w > 0 then
		canvas.content:SetWidth(math.max(w - 16, 480))
	end
end

local function UpdateAdvancedContentHeight(canvas)
	if not (canvas and canvas.content and canvas.layoutBottom) then
		return
	end
	local content = canvas.content
	local bottom = canvas.layoutBottom
	local top = content:GetTop()
	local low = bottom:GetBottom()
	if top and low then
		content:SetHeight(math.max(top - low + 32, 1))
	end
	local scroll = canvas.scroll
	if scroll and scroll.ScrollBar and scroll.ScrollBar.Update then
		scroll.ScrollBar:Update()
	end
end

local function UpdateSpellInputDisplay(widget, spellID)
	local id, text, valid, texture = NS.ValidateSpellID(spellID)
	widget.spellID = id
	widget.box:SetText(id > 0 and NS.tostring(id) or "")
	widget.status:SetText(text)
	if texture then
		widget.icon:SetTexture(texture)
		widget.icon:Show()
	else
		widget.icon:Hide()
	end
	if id <= 0 then
		widget.status:SetTextColor(0.65, 0.65, 0.65)
	elseif valid then
		widget.status:SetTextColor(0.4, 1, 0.4)
	else
		widget.status:SetTextColor(1, 0.4, 0.4)
	end
end

-- Reads a spell or item off the cursor and hands its ID to onDropped.
-- GetCursorInfo for a spell returns "spell", spellIndex, bookType, spellID.
-- GetCursorInfo for an item returns "item", itemID, itemLink.
local function HandleCursorDrop(onDropped, isItem)
	if not GetCursorInfo then
		return false
	end
	local kind, arg2, _, arg4 = GetCursorInfo()
	if isItem then
		if kind == "item" and arg2 then
			if ClearCursor then
				ClearCursor()
			end
			onDropped(math_floor(NS.tonumber(arg2) or 0))
			return true
		end
	else
		if kind == "spell" and arg4 then
			if ClearCursor then
				ClearCursor()
			end
			onDropped(math_floor(NS.tonumber(arg4) or 0))
			return true
		end
	end
	return false
end

-- Makes a frame a drop target for spells or items.
local function AddDropTarget(frame, onDropped, isItem, alsoMouseUp)
	frame:EnableMouse(true)
	frame:SetScript("OnReceiveDrag", function()
		HandleCursorDrop(onDropped, isItem)
	end)
	if alsoMouseUp then
		frame:HookScript("OnMouseUp", function()
			HandleCursorDrop(onDropped, isItem)
		end)
	end
end

local function AddSpellDropTarget(frame, onSpell, alsoMouseUp)
	return AddDropTarget(frame, onSpell, false, alsoMouseUp)
end

local function CreateSpellInput(parent, width, onApply)
	local widget = CreateFrame("Frame", nil, parent)
	widget:SetSize(width or 520, 28)

	widget.box = CreateSettingsEditBox(widget, 110, 24)
	widget.box:SetPoint("LEFT")

	widget.apply = CreateSettingsButton(widget, "Apply", 56)
	widget.apply:SetPoint("LEFT", widget.box, "RIGHT", 8, 0)

	widget.clear = CreateSettingsButton(widget, "Clear", 54)
	widget.clear:SetPoint("LEFT", widget.apply, "RIGHT", 6, 0)

	widget.icon = widget:CreateTexture(nil, "ARTWORK")
	widget.icon:SetSize(22, 22)
	widget.icon:SetPoint("LEFT", widget.clear, "RIGHT", 10, 0)
	widget.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	widget.icon:Hide()

	widget.status = widget:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	widget.status:SetPoint("LEFT", widget.icon, "RIGHT", 8, 0)
	widget.status:SetPoint("RIGHT", widget, "RIGHT", 0, 0)
	widget.status:SetJustifyH("LEFT")
	widget.status:SetText("None")

	local function ApplyValue(value)
		local id = math_floor(NS.tonumber(value) or 0)
		onApply(id)
		UpdateSpellInputDisplay(widget, id)
	end

	-- Drag a spell onto the row (or its box) to fill the ID automatically.
	local function OnSpellDropped(id)
		ApplyValue(id)
		widget.box:SetText(tostring(id))
	end
	AddSpellDropTarget(widget, OnSpellDropped, true)
	AddSpellDropTarget(widget.box, OnSpellDropped)

	widget.box:SetScript("OnEnterPressed", function(self)
		ApplyValue(self:GetText())
		self:ClearFocus()
	end)
	widget.apply:SetScript("OnClick", function()
		ApplyValue(widget.box:GetText())
	end)
	widget.clear:SetScript("OnClick", function()
		ApplyValue(0)
	end)
	widget.SetSpellID = UpdateSpellInputDisplay

	return widget
end

local function SetRangeEditorStatus(editor, text, r, g, b)
	editor.status:SetText(text or "")
	editor.status:SetTextColor(r or 0.65, g or 0.65, b or 0.65)
end

local function CreateSpellRow(parent, editor, index)
	local row = CreateFrame("Frame", nil, parent)
	row:SetSize(500, 26)
	row:SetPoint("TOPLEFT", 0, -((index - 1) * 28))

	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(22, 22)
	row.icon:SetPoint("LEFT", 2, 0)
	row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

	row.text = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	row.text:SetPoint("LEFT", row.icon, "RIGHT", 8, 0)
	row.text:SetPoint("RIGHT", row, "RIGHT", -70, 0)
	row.text:SetJustifyH("LEFT")

	row.remove = CreateSettingsButton(row, "Remove", 64)
	row.remove:SetPoint("RIGHT", row, "RIGHT", 0, 0)
	row.remove:SetScript("OnClick", function(self)
		editor:RemoveSpellID(self:GetParent().spellID)
	end)

	return row
end

local function CreateSpellListEditor(parent, width, specField, invalidateFn, emptyHint, configGetter, validateFn, isItem)
	specField = specField or "spellRangeList"
	invalidateFn = invalidateFn or InvalidateRangeList
	emptyHint = emptyHint or "Empty: uses the suggested spell. Drag a spell here to add one."
	configGetter = configGetter or function()
		return NS.GetSpecConfig and NS.GetSpecConfig()
	end
	validateFn = validateFn or NS.ValidateSpellID

	local editor = CreateFrame("Frame", nil, parent)
	-- Start compact; SetSpellList auto-resizes to fit content.
	editor:SetSize(width or 540, 35)
	editor.rows = {}

	editor.addBox = CreateSettingsEditBox(editor, 150, 24, false)
	editor.addBox:SetPoint("TOPLEFT", 0, 0)
	editor.addBox:SetScript("OnEnterPressed", function(self)
		editor:AddFromInput()
		self:ClearFocus()
	end)

	editor.addButton = CreateSettingsButton(editor, "Add", 54)
	editor.addButton:SetPoint("LEFT", editor.addBox, "RIGHT", 8, 0)
	editor.addButton:SetScript("OnClick", function()
		editor:AddFromInput()
	end)

	editor.clearButton = CreateSettingsButton(editor, "Clear List", 78)
	editor.clearButton:SetPoint("LEFT", editor.addButton, "RIGHT", 6, 0)
	editor.clearButton:SetScript("OnClick", function()
		local cfg = configGetter()
		if cfg then
			cfg[specField] = ""
			invalidateFn()
		end
		O.RefreshAdvancedCanvas(editor.canvas)
	end)

	editor.status = editor:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	editor.status:SetPoint("LEFT", editor.clearButton, "RIGHT", 10, 0)
	editor.status:SetPoint("RIGHT", editor, "RIGHT", 0, 0)
	editor.status:SetJustifyH("LEFT")

	editor.scroll = CreateModernScrollFrame(editor, 0)
	editor.scroll:SetPoint("TOPLEFT", 0, -34)
	editor.scroll:SetPoint("BOTTOMRIGHT", 0, 0)

	editor.content = CreateFrame("Frame", nil, editor.scroll)
	editor.content:SetSize((width or 540) - 8, 1)
	editor.scroll:SetScrollChild(editor.content)

	function editor:SetSpellList(raw)
		local ids, invalid = ParseSpellList(raw)
		local rowH = 28
		self.content:SetHeight(math.max(1, #ids * rowH))
		-- Auto-resize the editor: compact when empty, up to 5 visible rows then scrolls.
		-- Layout: 34px for the input bar row + scroll area + 2px bottom pad.
		local visRows = #ids > 0 and math.min(#ids, 5) or 0
		self:SetHeight(34 + visRows * rowH + 2)

		for i = 1, #ids do
			local row = self.rows[i]
			if not row then
				row = CreateSpellRow(self.content, self, i)
				self.rows[i] = row
			end

			local id, text, valid, texture = validateFn(ids[i])
			row.spellID = id
			row.text:SetText(text)
			if valid then
				if text:find("not flagged as defensive", 1, true) then
					row.text:SetTextColor(1, 0.75, 0.3)
				else
					row.text:SetTextColor(1, 1, 1)
				end
			else
				row.text:SetTextColor(1, 0.45, 0.45)
			end
			if texture then
				row.icon:SetTexture(texture)
				row.icon:Show()
			else
				row.icon:Hide()
			end
			row:Show()
		end
		for i = #ids + 1, #self.rows do
			self.rows[i]:Hide()
		end

		if invalid and #invalid > 0 then
			SetRangeEditorStatus(self, "Ignored invalid token(s): " .. table.concat(invalid, ", "), 1, 0.45, 0.45)
		elseif #ids == 0 then
			SetRangeEditorStatus(self, emptyHint, 0.65, 0.65, 0.65)
		else
			local unitText = isItem and "item(s)" or "spell(s)"
			SetRangeEditorStatus(self, #ids .. " " .. unitText .. " configured.", 0.4, 1, 0.4)
		end
		if self.canvas then
			UpdateAdvancedContentHeight(self.canvas)
		end
		if self.scroll and self.scroll.ScrollBar and self.scroll.ScrollBar.Update then
			self.scroll.ScrollBar:Update()
		end
	end

	-- Merges ids into the current spec list (skipping duplicates) and refreshes.
	-- Returns the number of newly-added IDs.
	function editor:AddSpellIDs(ids)
		if not ids or #ids == 0 then
			return 0
		end

		local cfg = configGetter()
		if not cfg then
			return 0
		end

		local current = ParseSpellList(cfg[specField] or "")
		local seen = {}
		for i = 1, #current do
			seen[current[i]] = true
		end

		local added = 0
		for i = 1, #ids do
			if ids[i] and ids[i] > 0 and not seen[ids[i]] then
				current[#current + 1] = ids[i]
				seen[ids[i]] = true
				added = added + 1
			end
		end

		if added > 0 then
			cfg[specField] = FormatSpellList(current)
			invalidateFn()
			O.RefreshAdvancedCanvas(self.canvas)
		end
		return added
	end

	function editor:AddFromInput()
		local ids, invalid = ParseSpellList(self.addBox:GetText())
		if #ids == 0 then
			local dragText = isItem and "item" or "spell"
			SetRangeEditorStatus(self, "Enter " .. dragText .. " IDs, or drag an " .. dragText .. " here.", 1, 0.45, 0.45)
			return
		end

		self:AddSpellIDs(ids)
		self.addBox:SetText("")

		if invalid and #invalid > 0 then
			SetRangeEditorStatus(self, "Added valid IDs; ignored: " .. table.concat(invalid, ", "), 1, 0.65, 0.25)
		end
	end

	function editor:AddDroppedSpell(id)
		if not id or id <= 0 then
			return
		end
		if self:AddSpellIDs({ id }) > 0 then
			local _, text = validateFn(id)
			SetRangeEditorStatus(self, "Added " .. (text or id) .. ".", 0.4, 1, 0.4)
		else
			local labelText = isItem and "item" or "spell"
			SetRangeEditorStatus(self, "That " .. labelText .. " is already in the list.", 1, 0.65, 0.25)
		end
	end

	function editor:RemoveSpellID(spellID)
		local cfg = configGetter()
		if not cfg then
			return
		end

		local ids = ParseSpellList(cfg[specField] or "")
		local nextIDs = {}
		for i = 1, #ids do
			if ids[i] ~= spellID then
				nextIDs[#nextIDs + 1] = ids[i]
			end
		end
		cfg[specField] = FormatSpellList(nextIDs)
		invalidateFn()
		O.RefreshAdvancedCanvas(self.canvas)
	end

	-- Drag a spell or item from the spellbook/action bars onto any part of the editor to add it.
	local function OnDropped(id)
		editor:AddDroppedSpell(id)
	end
	AddDropTarget(editor, OnDropped, isItem, true)
	AddDropTarget(editor.scroll, OnDropped, isItem, true)
	AddDropTarget(editor.content, OnDropped, isItem, true)
	AddDropTarget(editor.addBox, OnDropped, isItem)

	return editor
end

-- Exports for the other options files.
O.CreateSettingsEditBox = CreateSettingsEditBox
O.CreateSettingsButton = CreateSettingsButton
O.CreateModernScrollFrame = CreateModernScrollFrame
O.SyncAdvancedContentWidth = SyncAdvancedContentWidth
O.UpdateAdvancedContentHeight = UpdateAdvancedContentHeight
O.CreateSpellInput = CreateSpellInput
O.CreateSpellListEditor = CreateSpellListEditor
O.InvalidateRangeList = InvalidateRangeList
O.InvalidateDefensiveList = InvalidateDefensiveList
O.InvalidateGapCloserList = InvalidateGapCloserList
