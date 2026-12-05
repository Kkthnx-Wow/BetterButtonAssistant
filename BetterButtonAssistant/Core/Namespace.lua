local ADDON_NAME, NS = ...

-- ---------------------------------------------------------------------
-- Namespace bootstrap
--
-- First file in the load order. Every other file receives the same NS
-- table via `local _, NS = ...` and attaches its module functions to it.
-- Modules are plain NS subtables (NS.Range, NS.Events, ...), not LibStub
-- libraries, the .toc load order is the dependency order.
-- ---------------------------------------------------------------------

NS.ADDON_NAME = ADDON_NAME
