# WoW UI Layout Patterns

Verified against `_retail_\Resources 12.0.7\` Blizzard source and observed widget
behavior in BetterButtonAssistant.

## WoW coordinate system (critical)
- Positive X = right; Negative X = left.
- Positive Y = up; Negative Y = down.
- `SetPoint("TOPLEFT", anchor, "TOPLEFT", 0, 0)` = align top-left edges exactly.
- `frame:GetFrameLevel()` increases toward the viewer; higher = in front.

## Centering a vertical stack next to a frame

When stacking N companion icons vertically alongside a main button, use this formula
to center the entire stack on the button's vertical midpoint:

```lua
-- buttonSize: height of the main button (e.g. 40)
-- totalH: sum of all icon heights + vertical gaps between them
-- In WoW Y (positive=up), frame TOPLEFT is at y=0 for the button's top edge.

local totalH = 0
for i = 1, #items do
    totalH = totalH + items[i].size
    if i > 1 then totalH = totalH + items[i].vGap end
end

-- Y from frame TOPLEFT to the first icon's top edge, so mid of stack = mid of button:
local startY = totalH / 2 - buttonSize / 2

-- Positive startY: stack is taller than button, first icon sits above the button top.
-- Negative startY: stack is shorter than button, first icon sits below the button top.
-- Either way, the stack center == button center.

local y = startY
for i = 1, #items do
    items[i].f:SetPoint("TOPRIGHT", mainFrame, "TOPLEFT", -hGap, y)
    y = y - items[i].size - (nextVGap or 0)
end
```

**Example (2×36px trinkets, 6px gap, 40px button):**
- totalH = 78, startY = 39 - 20 = **19** (stack starts 19px ABOVE button top)
- Stack center at 19 - 39 = -20 = button center ✓

**Example (1×36px trinket, 40px button):**
- totalH = 36, startY = 18 - 20 = **-2** (stack starts 2px BELOW button top)
- Stack center at -2 - 18 = -20 = button center ✓

## Centering a single icon alongside another (horizontal)

Use the `LEFT`/`RIGHT` anchor points (which are at the vertical midpoint):

```lua
-- interrupt icon centered on the right of the main button
interruptFrame:SetPoint("LEFT", mainFrame, "RIGHT", hSpacing, 0)
-- y=0 means "align the LEFT-midpoints" = vertical center match
```

## Icon frame art proportions (Blizzard BaseActionButtonMixin, verified 12.0.7)

| Piece               | Size formula                 | Notes                              |
|---------------------|------------------------------|------------------------------------|
| Button icon         | buttonSize × buttonSize      | Full-bleed: SetTexCoord(0,1,0,1)   |
| IconFrame border    | buttonSize × 46/45           | ~1.022x wide (barely overlaps)     |
| IconFrame slot      | same as border               | BACKGROUND, behind icon            |
| IconMask            | buttonSize × 64/45 (~1.42x)  | Oversized so solid centre fills out |
| Cooldown inset TL   | buttonSize × 1.7/45          | Keep spiral inside rounded corners  |
| Cooldown inset BR   | buttonSize × 1.0/45          |                                    |
| Proc glow (alert)   | buttonSize × 1.4             | SpellActivationAlert template size  |

Never use a texcoord trim on the icon — Blizzard never does (the mask shapes it).

## Frame level ordering

For a button with border + cooldown + glow:

```
base level  (button frame)     : icon (ARTWORK)
base + 0    (cooldown frame)   : swipe (over icon, under border)
base + 4    (border overlay)   : metal border (always above swipe)
base + 6    (glow frame)       : proc glow (above border)
```

The border overlay being a child Frame (not a Texture on the button itself) ensures
it always draws above the Cooldown widget regardless of layer ordering.

## Proc glow (LibCustomGlow ProcGlow, 1.1.0)

- Embedded `LibCustomGlow-1.0` (LibStub dedupes if another addon ships a newer copy).
- `ProcGlow_Start(frame, { key, color, startAnim, frameLevel })` / `ProcGlow_Stop(frame, key)`.
- `glowStyle` `onebutton` swaps atlases on the LCG proc child after start.
- Interrupt secret path: `SetAlphaFromBoolean` on `frame["_ProcGlowBBA"]`.

## HookScript vs hooksecurefunc

- `frame:HookScript("OnEvent", fn)` — for hooking script handlers on a specific frame.
  Runs AFTER the original. Does not work on secure frame event handlers in combat.
- `hooksecurefunc("GlobalFunctionName", fn)` — for hooking a global Lua function.
  Safe to call during combat; the hook runs after the original.
- `hooksecurefunc(object, "MethodName", fn)` — for hooking a specific frame's method.
  Use for "every time THIS frame calls SetPoint" etc.

## Memoized text updates (per-tick optimization)

On a per-tick update (e.g. 8Hz in combat), only call `SetText`/`SetTextColor` when
the value actually changes. Keep a `lastXxx` upvalue; reset to nil when the widget hides:

```lua
local lastRangeText, lastRangeColor

if text ~= lastRangeText then
    fontString:SetText(text)
    lastRangeText = text
end
-- On hide: lastRangeText = nil (so next show repaints)
```

## Avoiding SetCVar/InCombatLockdown false triggers

`frame:RegisterEvent()` called from inside Blizzard's Settings panel callbacks during
combat causes ADDON_ACTION_FORBIDDEN on 12.0.7. Defer with `C_Timer.After(0, fn)` to
escape the Settings panel's protected execution context.
