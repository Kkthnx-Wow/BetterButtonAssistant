local ADDON_NAME, NS = ...

-- ---------------------------------------------------------------------
-- Namespace bootstrap
--
-- First file in the load order. Every other file receives the same NS
-- table via `local _, NS = ...` and attaches its module functions to it.
-- Modules are plain NS subtables (NS.Range, NS.Queue, ...), not LibStub
-- libraries — the .toc load order is the dependency order.
-- ---------------------------------------------------------------------

NS.ADDON_NAME = ADDON_NAME

-- Broadcast callbacks (CallbackHandler is embedded and always available).
-- Used for the few genuine one-to-many notifications between modules:
--   BBA_QUEUE_UPDATED   (queue engine -> queue bar)
--   BBA_PROFILE_CHANGED (options -> everyone; re-read NS.db)
--   BBA_LAYOUT_DIRTY    (anything -> layout engines)
--   BBA_SPEC_CHANGED    (events -> per-spec consumers)
-- Synchronous, ordered work stays as direct NS.Module.Fn() calls.
local CallbackHandler = LibStub("CallbackHandler-1.0")
NS.callbacks = CallbackHandler:New(NS)

function NS.Fire(event, ...)
	NS.callbacks:Fire(event, ...)
end
