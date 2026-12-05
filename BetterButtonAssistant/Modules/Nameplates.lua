local _, NS = ...

-- ---------------------------------------------------------------------
-- Nameplate enemy counter
--
-- A small count above the button of how many attackable enemies have a
-- nameplate up, a cheap "how many things are on me" readout for AoE
-- decisions. The set of plates only changes on NAME_PLATE_UNIT_ADDED /
-- REMOVED, so we recount only there and the per-tick render reads the
-- cached count O(1).
-- ---------------------------------------------------------------------

local issecretvalue = NS.issecretvalue
local UnitCanAttack = NS.UnitCanAttack
local C_NamePlate = NS.C_NamePlate

local counterText
local lastCounterText
local nameplateEnemyCount = 0

-- Sits above whatever companions stacked on the "above" side, so it never hides
-- under a gap closer or interrupt placed there.
local function UpdateCounterAnchor()
	if not counterText then
		return
	end
	counterText:ClearAllPoints()
	local aboveUsed = NS.Companions.GetSideUsed("above")
	counterText:SetPoint("BOTTOM", NS.frame, "TOP", 0, aboveUsed + 3)
end

local function EnsureCounter()
	if counterText then
		return counterText
	end
	counterText = NS.frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	counterText:Hide()
	UpdateCounterAnchor()
	return counterText
end

-- Last in the relayout pass (like the range readout), after the "above" stack is known.
NS.Companions.RegisterPost(UpdateCounterAnchor, 90)

-- excludeToken: the plate being removed. During NAME_PLATE_UNIT_REMOVED the
-- leaving plate can still be in the list, which left the count one too high.
local function CountEnemyNameplates(excludeToken)
	if not C_NamePlate or not C_NamePlate.GetNamePlates then
		return 0
	end
	local plates = C_NamePlate.GetNamePlates()
	local n = 0
	for i = 1, #plates do
		local plate = plates[i]
		local token = plate and plate.namePlateUnitToken
		if token and token ~= excludeToken then
			local attackable = UnitCanAttack("player", token)
			-- In instances attackability can be secret, counting the plate anyway is
			-- intentional fail-open (friendly nameplates are off by default).
			if issecretvalue and issecretvalue(attackable) then
				n = n + 1
			elseif attackable then
				n = n + 1
			end
		end
	end
	return n
end

-- Renders the cached count. Cheap enough to run on the per-tick path (it only
-- touches the font string when the displayed value actually changes).
function NS.UpdateNameplateCounter()
	if not NS.db or not NS.db.nameplateCounterEnabled then
		if counterText then
			counterText:Hide()
		end
		return
	end

	local t = EnsureCounter()
	if NS.db.nameplateCounterCombatOnly and not NS.UnitAffectingCombat("player") then
		t:Hide()
		lastCounterText = nil
		return
	end

	local count = nameplateEnemyCount
	if count >= (NS.db.nameplateCounterMin or 1) then
		-- Only repaint the font string when the count actually changes.
		if count ~= lastCounterText then
			t:SetText(count)
			lastCounterText = count
		end
		t:Show()
	else
		t:Hide()
		lastCounterText = nil
	end
end

-- Recount (only on plate add/remove) then render. This is the event handler, the
-- per-tick path uses the cached count via NS.UpdateNameplateCounter above.
function NS.RefreshNameplateCount()
	nameplateEnemyCount = CountEnemyNameplates()
	NS.UpdateNameplateCounter()
end

local function OnNameplateRemoved(unit)
	nameplateEnemyCount = CountEnemyNameplates(unit)
	NS.UpdateNameplateCounter()
end

function NS.UpdateNameplateRegistration()
	local on = NS.db and NS.db.nameplateCounterEnabled
	local addonFrame = NS.addonFrame
	if on then
		addonFrame:RegisterEvent("NAME_PLATE_UNIT_ADDED")
		addonFrame:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
		-- Seed the cached count immediately so the readout is correct without waiting
		-- for the next plate add/remove.
		NS.RefreshNameplateCount()
	else
		addonFrame:UnregisterEvent("NAME_PLATE_UNIT_ADDED")
		addonFrame:UnregisterEvent("NAME_PLATE_UNIT_REMOVED")
		NS.UpdateNameplateCounter()
	end
end

-- Layout pass (from settings, not per tick): create up front when enabled so the
-- counter is sized correctly from first show, and scale the font to the button.
function NS.LayoutNameplateCounter()
	if NS.db.nameplateCounterEnabled then
		EnsureCounter()
	end
	if counterText then
		local size = NS.db.buttonSize or 80
		local fontPath, _, fontFlags = counterText:GetFont()
		counterText:SetFont(fontPath, math.max(10, size * 0.45), fontFlags)
	end
end

-- The plate set only changes on these events, recount there, render from cache.
NS.Events.Register({
	NAME_PLATE_UNIT_ADDED = NS.RefreshNameplateCount,
	NAME_PLATE_UNIT_REMOVED = OnNameplateRemoved,
})
