# BetterButtonAssistant — Module layout

Load order (see `.toc`):

| File | Responsibility |
|------|----------------|
| `Constants.lua` | APIs, defaults, caches |
| `Functions.lua` | DB, keybinds, spell helpers, `MigrateDatabase` |
| `Range.lua` | Target distance readout backend |
| `Config.lua` | Blizzard Settings + slash commands |
| `Modules/Internal.lua` | `NS.Internal` shared state bag (for future extractions) |
| `Modules/UI.lua` | Icon skin, proc glow, `BuildCompanionIcon`, tooltips |
| `Modules/Cooldown.lua` | Secret-safe cooldown swipes, `RenderCooldownReadiness` |
| `Modules/Companions.lua` | Interrupt, trinkets, queue, defensives, nameplate, range readout |
| `Modules/Suggestion.lua` | Main button update, pooling tint, visibility helpers |
| `Modules/Events.lua` | Ticker, event dispatch, `ADDON_LOADED` init |
| `BetterButtonAssistant.lua` | Frame bootstrap + `NS.UpdateNow` orchestration |

**Current status (1.1.0):** `Internal.lua` is active. Companion/UI/Cooldown/Events remain in
`BetterButtonAssistant.lua` until the next extraction pass — each block is marked with
`-- MODULE:` comments for navigation.

When extracting a block into `Modules/*.lua`:

1. Use `local _, NS = ...` and file-scope API locals (optimization guide).
2. Store cross-file mutable state on `NS.Internal` (assign `NS.Internal.queueFrames = x`, never
   `local q = I.queueFrames` then assign to `q`).
3. Export entry points on `NS` (`NS.UpdateQueue`, etc.).
4. Update `.toc` load order: Internal → UI → Cooldown → Companions → Suggestion → Events → bootstrap.
