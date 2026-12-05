local _, NS = ...

-- ---------------------------------------------------------------------
-- Anchor frame + visibility
--
-- The movable/lockable frame the whole display hangs off (NS.frame). Owns
-- drag persistence (plain drag + LibEditMode layout sync), the suggestion
-- tooltip, click-through mouse state, and the visibility rules (enabled /
-- showWhen / vehicle / mounted / per-state alpha) that start and stop the
-- ticker.
-- ---------------------------------------------------------------------

local UnitExists = NS.UnitExists
local IsMounted = NS.IsMounted
local GetShapeshiftFormID = NS.GetShapeshiftFormID

-- Druid Travel Form reads as "mounted" for hide purposes. Since patch 7.0.3 the old
-- Aquatic / Flight / Swift Flight forms were merged into one Travel Form that changes
-- by location, so GetShapeshiftFormID reports a DIFFERENT constant depending on where
-- the druid is: land stag = 3, aquatic seal = 4, swift flight = 27, flight bird = 29.
-- All four must be covered or a flying/swimming druid in Travel Form never gets hidden.
-- (Verified against Wowpedia API_GetShapeshiftFormID + Travel Form 7.0.3 merge notes.)
local TRAVEL_FORM_IDS = { [3] = true, [4] = true, [27] = true, [29] = true }

local frame = NS.CreateFrame("Frame", "BetterAssistantFrame", NS.UIParent, "BackdropTemplate")
NS.frame = frame

frame:SetPoint("CENTER", NS.UIParent, "CENTER", 0, -120)
frame:SetMovable(true)
frame:EnableMouse(true)
frame:RegisterForDrag("LeftButton")
frame:SetClampedToScreen(true)

frame:SetScript("OnDragStart", function(self)
	if NS.db.locked then
		return
	end
	if NS.InCombatLockdown and NS.InCombatLockdown() then
		return
	end
	self:StartMoving()
end)

frame:SetScript("OnDragStop", function(self)
	self:StopMovingOrSizing()
	-- Persist position so it survives reloads. Save only point + x + y (dropping the
	-- relativePoint) and restore with the point as BOTH the anchor and the relative
	-- point against UIParent. GetPoint() after StartMoving can hand back a relativePoint
	-- and relativeTo that don't round-trip when fed straight back into SetPoint, so the
	-- old 5-arg save/restore drifted or didn't stick. This point-to-same-point-on-
	-- UIParent form always round-trips.
	local point, _, _, x, y = self:GetPoint()
	if point then
		NS.db.framePoint = point
		NS.db.frameX = x
		NS.db.frameY = y

		-- LibEditMode is bundled, so on reload the position is restored from the active
		-- LEM layout table (NS.db.layouts[layoutName]), NOT from framePoint. A plain drag
		-- only wrote framePoint, so the drag was lost on reload. Mirror the drag into the
		-- active layout too, so whichever restore path runs sees the fresh spot. Guarded:
		-- GetActiveLayoutName is nil until the layout has loaded from the server.
		local LEM = NS.LibEditMode
		if LEM and LEM.GetActiveLayoutName then
			local layoutName = LEM:GetActiveLayoutName()
			if layoutName then
				NS.db.layouts = NS.db.layouts or {}
				NS.db.layouts[layoutName] = NS.db.layouts[layoutName] or {}
				NS.db.layouts[layoutName].point = point
				NS.db.layouts[layoutName].x = x
				NS.db.layouts[layoutName].y = y
			end
		end
	end
end)

-- Hover tooltip for the current suggestion. Only fires when the frame has mouse
-- enabled (see UpdateMouseState): always while unlocked, and while locked only if
-- the tooltip option is on.
frame:SetScript("OnEnter", function(self)
	if not NS.db.showTooltip then
		return
	end
	local b = self.button
	-- The unlocked drag placeholder has no spell to describe.
	if not b or not b.spellID or b.spellID == "placeholder" then
		return
	end
	local tip = NS.GameTooltip
	if not tip then
		return
	end
	tip:SetOwner(self, "ANCHOR_RIGHT")
	if tip.SetSpellByID then
		NS.pcall(tip.SetSpellByID, tip, b.spellID)
	end
	tip:Show()
end)

frame:SetScript("OnLeave", function()
	if NS.GameTooltip then
		NS.GameTooltip:Hide()
	end
end)

-- Enables/disables mouse on the frame. Unlocked => mouse on (needed to drag).
-- Locked => mouse only if the tooltip is wanted, otherwise the frame is fully
-- click-through so it never eats clicks meant for whatever sits behind it.
function NS.UpdateMouseState()
	local f = NS.frame
	if not f then
		return
	end
	local wantMouse = (not NS.db.locked) or NS.db.showTooltip
	f:EnableMouse(wantMouse and true or false)
	local companions = NS.CompanionMouseFrames
	if companions then
		local companionMouse = NS.CompanionWantsMouse()
		for i = 1, #companions do
			companions[i]:EnableMouse(companionMouse)
		end
	end
end

-- ---------------------------------------------------------------------
-- Visibility
-- ---------------------------------------------------------------------

-- True while mounted, or in a druid travel/flight form (treated as mounted travel
-- for the hide-when-mounted option). All inputs are the player's own state.
local function IsEffectivelyMounted()
	if IsMounted and IsMounted() then
		return true
	end
	if GetShapeshiftFormID then
		local form = GetShapeshiftFormID()
		if form and TRAVEL_FORM_IDS[form] then
			return true
		end
	end
	return false
end

-- File level so UpdateVisibility (bound to frequent UNIT_FLAGS) builds no closure.
local function HideFrame(f)
	f:Hide()
	NS.Ticker.Stop()
	if NS.UpdateCooldownEventRegistration then
		NS.UpdateCooldownEventRegistration()
	end
end

function NS.UpdateVisibility()
	local f = NS.frame
	if not f then
		return
	end

	if not NS.db.enabled then
		HideFrame(f)
		return
	end

	local inCombat = NS.UnitAffectingCombat("player")
	local inVehicle = NS.UnitInVehicle("player")
	-- Edit Mode's selection overlay is a child of the button, so the button must
	-- stay shown while editing or it can't be found or moved.
	local LEM = NS.LibEditMode
	local editing = LEM and LEM:IsInEditMode()
	local applyRules = NS.db.locked and not editing

	-- Ignore visibility conditions when unlocked or editing so the user can see and place the button.
	if applyRules then
		-- Hide in Vehicle check
		if inVehicle and NS.db.hideInVehicle then
			HideFrame(f)
			return
		end

		-- Hide while mounted (druid Travel/Flight Form counts as mounted travel).
		if NS.db.hideWhenMounted and IsEffectivelyMounted() then
			HideFrame(f)
			return
		end

		-- showWhen visibility condition.
		local showWhen = NS.db.showWhen or "Always"
		if showWhen == "InCombat" then
			if not inCombat then
				HideFrame(f)
				return
			end
		elseif showWhen == "HasTarget" then
			if not UnitExists("target") then
				HideFrame(f)
				return
			end
		elseif showWhen == "TargetInCombat" then
			if not (UnitExists("target") and NS.UnitAffectingCombat("target")) then
				HideFrame(f)
				return
			end
		end
	end

	-- Apply Alpha (force 1.0 when unlocked so it's clearly visible)
	local targetAlpha = 1.0
	if applyRules then
		targetAlpha = inCombat and NS.db.alphaCombat or NS.db.alphaOOC
	end
	f:SetAlpha(targetAlpha)

	-- If we passed checks, show it (UpdateNow will determine if there's a spell to create/show sub-elements)
	f:Show()

	-- Check for availability to start/stop ticker
	if not applyRules or NS.IsAssistedCombatAvailable() then
		NS.Ticker.Start()
	else
		NS.Ticker.Stop()
	end
	if NS.UpdateCooldownEventRegistration then
		NS.UpdateCooldownEventRegistration()
	end
end
