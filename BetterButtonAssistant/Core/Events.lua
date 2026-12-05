local _, NS = ...

-- ---------------------------------------------------------------------
-- Event dispatch
--
-- One hidden frame owns every game-event registration for the addon. Files
-- contribute handlers with NS.Events.Register({ EVENT = fn, ... }), several
-- modules may register for the same event, handlers run in registration
-- (load) order. Actual RegisterEvent/RegisterUnitEvent calls stay with the
-- feature that needs them, via NS.addonFrame, exactly as before the split.
-- ---------------------------------------------------------------------

local Events = {}
NS.Events = Events

local frame = NS.CreateFrame("Frame", "BetterAssistantEventFrame")
NS.addonFrame = frame

-- event -> array of handler fns (single-handler events skip the array).
local handlers = {}
Events.handlers = handlers

-- Merge a table of EVENT -> handler(...) into the dispatch table. A second
-- registration for the same event appends rather than replacing.
function Events.Register(map)
	for event, fn in NS.pairs(map) do
		local existing = handlers[event]
		if existing == nil then
			handlers[event] = fn
		elseif NS.type(existing) == "table" then
			existing[#existing + 1] = fn
		else
			handlers[event] = { existing, fn }
		end
	end
end

frame:SetScript("OnEvent", function(_, event, ...)
	local handler = handlers[event]
	if handler == nil then
		return
	end
	if NS.type(handler) == "table" then
		-- Isolated, so one module's error doesn't skip the handlers after it.
		local onError = geterrorhandler()
		for i = 1, #handler do
			xpcall(handler[i], onError, ...)
		end
	else
		handler(...)
	end
end)
