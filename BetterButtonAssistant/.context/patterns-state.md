# State & Architecture Patterns

Patterns used in BetterButtonAssistant. Verified against Blizzard 12.0.7 source
and Peterodox addons (Plumber, DialogueUI) for reference.

## Tri-state vs boolean for "readiness"

**Never collapse tri-state to boolean.** When an API can return:
- `true`  = confirmed YES
- `false` = confirmed NO
- `nil`   = unknown / data unavailable / secret

Storing the result as a boolean (`bool = (result == false)`) silently maps `nil` to
one of the two states, causing bugs whenever "unknown" is a meaningful third outcome.

```lua
-- BAD: collapses nil into "not on cooldown" → false-positive glows
local onCd = (RenderCooldownReadiness(cd, spellID) == false)
local wantGlow = not onCd  -- fires on nil ("unknown") too

-- GOOD: keep tri-state, require positive confirmation
local readiness = RenderCooldownReadiness(cd, spellID)
local wantGlow = (readiness == true)  -- fires ONLY when confirmed ready
```

**When to use fail-open vs fail-closed:**
- Fail-open (`val ~= false`): safe for "show something harmless when uncertain"
  — e.g. showing the interrupt ICON itself (dim it, but keep it visible so the
  player knows they HAVE an interrupt).
- Fail-closed (`val == true`): required for "take an action" signals — glows,
  alerts, auto-actions where a false positive wastes a player resource.

## Per-tick update pattern

BetterButtonAssistant drives all companion updates from a single `NS.UpdateNow`
ticker at `updateRate` Hz (in combat) / `updateRateOOC` Hz (out of combat).

Rules for the hot path:
1. **Guard the frame first.** `if not f or not f:IsVisible() then return end`
2. **Gate companion calls behind their enabled flag.** Every companion does
   `if not NS.db.xEnabled then ... return end` before any work.
3. **Memoize text/color state.** Use `lastXxx` upvalues; reset when the widget hides.
4. **Cache volatile lookups once per tick.** Action-slot cache (`NS.ActionSlotCache`)
   and keybind cache (`NS.KeybindCache`) are wiped on bar/spec/talent events, not
   per-tick, so within a tick they're O(1).
5. **Never allocate tables on the hot path.** Reuse `slotData` / `visible` / etc.
6. **Companion layout memo (1.0.5):** `ComputeQueueLayoutSig` / `ComputeLeftStackSig` —
   skip `ClearAllPoints`/`SetPoint` when visible count + presets unchanged. Layout
   passes set `last*Sig = nil` then force full reanchor.

## Event registration patterns

### Conditional event registration
Register events only while a feature is enabled. Never leave events running
for disabled features — they still cost CPU even when the handler exits early:

```lua
-- On enable:
addonFrame:RegisterUnitEvent("UNIT_SPELLCAST_START", "target")
-- On disable:
addonFrame:UnregisterEvent("UNIT_SPELLCAST_START")
```

### Unit events vs global events
Prefer `RegisterUnitEvent(event, unit, ...)` over global `RegisterEvent(event)`
for events like `UNIT_SPELLCAST_START`. The client filters by unit in C++ before
calling Lua at all — much cheaper than registering globally and filtering in Lua.

### Deferred registration (escape protected context)
`frame:RegisterEvent()` called from Blizzard's Settings panel callbacks during
combat triggers ADDON_ACTION_FORBIDDEN. Defer one frame:

```lua
function Module:OnSettingChanged()
    C_Timer.After(0, RefreshEvents)  -- escapes Settings panel execution context
end
```

### One-shot timer retry pattern
For async data (item info, spec data loaded after login):
```lua
local MAX_RETRIES = 5
local function TryLoadData(attempt)
    if data then return end
    attempt = (attempt or 0) + 1
    if attempt > MAX_RETRIES then return end
    -- try to load...
    if not loaded then
        C_Timer.After(1, function() TryLoadData(attempt) end)
    end
end
```

## Cache invalidation groups

All these caches must be wiped together on bar/spec/talent/form/stealth events:
- `NS.KeybindCache`      — keybind text per spellID
- `NS.ActionSlotCache`   — action-bar slot per spellID
- `NS.SpellVariantCache` — override/talent-transform memos
- `NS.PoolPowerCache`    — power type per spell (talent changes which resource)
- `NS.SpecSpellRangeCache` — per-spec range spell list (spec change)
- `NS.SpecDefensiveCache`  — per-spec defensive spell list (spec change)
- `NS.TrinketBlacklistCache` — parsed trinket blacklist (user setting change)

**Rule:** any new per-spell cache keyed on talent/spec/bar data belongs in this wipe.

## Per-spec settings architecture

Settings specific to a class/spec combination live under:
`NS.db.specSettings["<classID>-<specID>"]` (string key, never just specID —
spec IDs can collide across classes in theory).

Code-only defaults live in `NS.SpecDefaults` (NOT in `NS.defaults`) so that
SavedVariables only store USER changes, not redundant default values. Access via:

```lua
function NS.GetSpecConfig(specKey)
    specKey = specKey or NS.GetSpecKey()
    if not specKey then return nil end
    local cfg = NS.db.specSettings[specKey]
    if type(cfg) ~= "table" then cfg = {}; NS.db.specSettings[specKey] = cfg end
    return cfg
end

function NS.GetSpecValue(key)
    local cfg = NS.GetSpecConfig()
    if cfg and cfg[key] ~= nil then return cfg[key] end
    return NS.SpecDefaults[key]  -- code default
end
```

## Saved-variable migration pattern

When renaming or restructuring a saved variable, migrate on first load BEFORE
calling `CopyDefaults`, then nil the old key so it doesn't linger:

```lua
-- Old: NS.db.onlyInCombat (bool) → New: NS.db.showWhen (string)
if NS.db.onlyInCombat ~= nil then
    if NS.db.showWhen == nil and NS.db.onlyInCombat == true then
        NS.db.showWhen = "InCombat"
    end
    NS.db.onlyInCombat = nil  -- drop stale key from SavedVariables
end
NS.CopyDefaults(NS.db, NS.defaults)  -- fill in defaults AFTER migration
```

## Companion lazy-creation (EnsureX pattern)

Companion frames (interrupt, trinkets, defensives, counter, range readout) are
created lazily on first use to avoid allocating unused frames:

```lua
local companionFrame

local function EnsureCompanion()
    if companionFrame then return companionFrame end
    companionFrame = BuildCompanionIcon(parentFrame, size)
    return companionFrame
end

-- In LayoutCompanions (settings pass): create AND size when the feature is on.
-- IMPORTANT: also create here (not just on tick), so the font/size is correct
-- from the first frame instead of appearing at default size then snapping.
if NS.db.featureEnabled then
    EnsureCompanion()
    -- ... size it
elseif companionFrame then
    companionFrame:Hide()
end
```

## Druid form detection (verified from Midnight 12.0.7 Blizzard constants)

Use `GetShapeshiftFormID()` (returns stable form spell/type ID), NOT `GetShapeshiftForm()` (returns shapeshift BAR button index — position-dependent and wrong).

Blizzard constants confirmed from `Blizzard_FrameXMLBase/Constants.lua` in the Peterodox 12.0.7 resources:
```lua
DRUID_CAT_FORM    = 1
DRUID_TRAVEL_FORM = 3
DRUID_BEAR_FORM   = 5
```

Pattern:
```lua
local formID = GetShapeshiftFormID() or 0
if formID == (DRUID_BEAR_FORM or 5) then
    -- Bear form logic
elseif formID == (DRUID_CAT_FORM or 1) then
    -- Cat form logic
end
```

Note: Moonkin and Tree of Life don't have named constants in the 12.0.7 source and don't switch action bars in current retail. Fall through to DEFAULT bar order for those.

## `GetBindingForAction` dead parameters (cleaned up)

The `display`, `caps`, and `console` parameters in the original `GetBindingForAction(key, display, i)` were never passed by any caller. All callers use one argument. The ConsolePort icon-reformatting path (`output:gsub(":0|t", ...)`) was also dead. Simplified to `GetBindingForAction(key)` — one argument, always uses `hotkey.upper`, no console formatting.

## `BarOrder` entries

Only non-DEFAULT entries need to exist. DRUID_TRAVEL and DRUID_TREE were duplicates of DEFAULT — removed. Current set: DEFAULT, DRUID_PROWL, DRUID_CAT, DRUID_BEAR, ROGUE_STEALTH.

## Spec change must re-evaluate companion event registration

`UpdateDefensiveRegistration` controls whether `UNIT_HEALTH` is registered (only when threshold > 0). Must be called from `DelayedUpdateKeybindings` because spec changes alter the per-spec threshold. Previously only called at addon load.

## Peterodox (Plumber) patterns to study

- `CallbackRegistry` in Plumber: pub/sub signal bus — similar to NexEnhance's
  `ns:RegisterCallback`/`TriggerCallback`. Use for "one module reacts to another
  module's setting change" without a hard reference.
- Object pools in Plumber: explicit free-list with acquire/release — our `F.CreatePool`
  in NexEnhance is modeled on it. Reuse for any "list that rebuilds from scratch."
- Declarative settings (`ControlCenter` style): settings defined as data tables,
  rendered by a shared widget factory — reduces per-setting boilerplate.
