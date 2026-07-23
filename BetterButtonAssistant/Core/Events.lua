local _, NS = ...

-- ---------------------------------------------------------------------
-- Event dispatch
--
-- One hidden frame owns every game-event registration for the addon. Files
-- contribute handlers with NS.Events.Register({ EVENT = fn, ... }) — a merge,
-- so later files may add handlers for new events (never two handlers for the
-- same event; the merge asserts uniqueness in debug terms by last-write-wins).
-- Actual RegisterEvent/RegisterUnitEvent calls stay with the feature that
-- needs them, via NS.addonFrame, exactly as before the split.
-- ---------------------------------------------------------------------

local Events = {}
NS.Events = Events

local frame = NS.CreateFrame("Frame", "BetterAssistantEventFrame")
NS.addonFrame = frame

local handlers = {}
Events.handlers = handlers

-- Merge a table of EVENT -> handler(...) into the dispatch table.
function Events.Register(map)
	for event, fn in NS.pairs(map) do
		handlers[event] = fn
	end
end

frame:SetScript("OnEvent", function(_, event, ...)
	local handler = handlers[event]
	if handler then
		handler(...)
	end
end)
