# Midnight 12.0 Taint & Secret-Value Patterns

Verified against `_retail_\Resources 12.0.7\` Blizzard source.

## The core rule
**Never branch (`if`, comparison, arithmetic) on a value that may be secret.**
Gate every combat API read through `issecretvalue` before touching it in Lua:

```lua
local issecretvalue = rawget(_G, "issecretvalue")  -- nil pre-Midnight (safe no-op)

local val = SomeAPI(...)
if issecretvalue and issecretvalue(val) then
    -- route val to a widget sink, never branch on it
else
    if val == expectedThing then ...  -- safe: confirmed not secret
end
```

## Confirmed NeverSecret / plain returns (safe to branch on)
- `C_ActionBar.GetActionCooldown(slot).isActive` — NeverSecret; safe to gate cooldown
  swipe on/off in all combat contexts.
- `C_ActionBar.GetActionCooldown(slot).isEnabled` — NeverSecret.
- `C_NamePlate` plate tokens themselves (the token, not the unit's properties).
- Player's own power type (not value): safe to read type constants.
- `GetTime()` return — never secret.
- Static spell data: `GetSpellInfo`, `GetSpellTexture`, power-cost tables — never secret.
- `C_Spell.IsSpellInRange` / `C_Spell.IsSpellUsable` / `C_Item.IsItemInRange` —
  **SecretArguments only** (Resources 12.0.7). Returns are plain; do not invent
  secret-return guards on these.

## Confirmed secret in combat
- `UnitCastingInfo(unit)` return values — name, texture, startTime, endTime, etc.
- `UnitChannelInfo(unit)` — same.
- `notInterruptible` field (index 8 of UnitCastingInfo, index 7 of UnitChannelInfo).
- `UnitPower("player", type)`, `UnitPowerMax` — secret under power predicates.
- `UnitClass(unit)` **className** only (`SecretWhenUnitIdentityRestricted`); prefer
  `classFilename` / `classID`.
- `C_Spell.GetSpellCooldown` numbers (start, duration) — `SecretWhenCooldownsRestricted`.
- `UnitName` / `UnitGUID` — `SecretWhenUnitIdentityRestricted`.

Do **not** invent secrecy for `UnitIsPlayer` (untagged in Resources).

## Secret boolean sink: SetAlphaFromBoolean
`frame:SetAlphaFromBoolean(secretBool, falseAlpha, trueAlpha)` is the Blizzard-
sanctioned way to route a secret boolean to a visual without ever reading it in Lua.
Confirmed available in 12.0.7 (`WidgetAPI.lua` line 102).

```lua
-- Pattern (UnitFrame.lua uses this for notInterruptible):
local notInterruptible = select(8, UnitCastingInfo(unit))
if issecretvalue and issecretvalue(notInterruptible) then
    -- can't read it, route to widget
    if frame.SetAlphaFromBoolean then
        frame:SetAlphaFromBoolean(notInterruptible, DIM_ALPHA, ACTIVE_ALPHA)
    else
        frame:SetAlpha(ACTIVE_ALPHA)  -- fallback: fail-open (never hide a needed cue)
    end
    return nil  -- caller: treat as "unknown", not "confirmed yes/no"
end
-- If we reach here, the value is safe to read
if notInterruptible then
    frame:SetAlpha(DIM_ALPHA)
    return false
else
    frame:SetAlpha(ACTIVE_ALPHA)
    return true
end
```

## DurationObject cooldown pattern (build 66562+)
`Cooldown:SetCooldown(start, duration)` REJECTS secret args from tainted code.
Use the DurationObject path instead:

```lua
-- Confirmed from APIDocumentation (MayReturnNothing = true):
--   nil return  = spell NOT on cooldown (ready)
--   non-nil     = LuaDurationObject for the active cooldown
local durObj = C_Spell.GetSpellCooldownDuration(spellID)
if durObj ~= nil then
    cooldown:SetCooldownFromDurationObject(durObj)  -- never reads secret numbers
    -- durObj non-nil = on cooldown
else
    cooldown:Clear()
    -- nil = ready
end
```

For action-bar slots use `C_ActionBar.GetActionCooldown(slot).isActive` (NeverSecret)
to gate on/off, then `C_ActionBar.GetActionCooldownDuration(slot)` for the swipe:

```lua
local info = C_ActionBar.GetActionCooldown(slot)
if info and info.isActive then       -- NeverSecret: safe to branch
    cooldown:SetCooldownFromDurationObject(C_ActionBar.GetActionCooldownDuration(slot))
    return false  -- on CD
end
cooldown:Clear()
return true   -- ready
```

## Tri-state readiness pattern (never collapse to boolean)
When a cooldown or interruptibility might be unknown, keep three states:
- `true`  = confirmed condition holds
- `false` = confirmed condition does NOT hold
- `nil`   = unknown (data unavailable or secret)

Collapsing `nil` to `false` (the old `(readiness == false)` pattern) silently
treats "unknown" as "off cooldown" and causes false-positive glows/highlights.
Always keep the tri-state and require `== true` for positive action:

```lua
local readiness = RenderCooldownReadiness(cooldown, spellID)
-- Glow: require positive confirmation on BOTH conditions (fail-closed):
local wantGlow = (readiness == true) and (canKick == true)
-- NOT: not onCd (nil counts as "not on CD") or canKick ~= false (nil counts as yes)
```

**Fail-open vs fail-closed**: choose based on consequence.
- Fail-open (show glow when uncertain): can cause false positives (user wastes kick).
- Fail-closed (suppress glow when uncertain): can cause false negatives (missed cue).
- For interrupt glow: fail-closed is correct — a false "kick now!" on an immune spell
  wastes a GCD; missing a glow on a genuinely kickable spell is less harmful.
