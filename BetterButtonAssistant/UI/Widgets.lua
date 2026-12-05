local _, NS = ...

-- ---------------------------------------------------------------------
-- Shared widget factory
--
-- Everything that makes an icon look like a real Blizzard action button:
-- Masque routing, the icon-frame skin (slot backing + metal border on an
-- overlay), the rounded icon mask, the native flipbook proc glow with
-- off-debounce, the key-press flash, companion icon construction with
-- tooltips, and the main suggestion button. Shared by the main button and
-- every companion so all icons in the addon are framed identically.
-- ---------------------------------------------------------------------

-- Midnight (12.0) secret-value detector, nil on pre-Midnight clients (no-op guard).
local issecretvalue = NS.issecretvalue
local GetTime = NS.GetTime

-- ---------------------------------------------------------------------
-- Masque skinning (optional)
-- ---------------------------------------------------------------------
local Masque = NS.LibStub and NS.LibStub("Masque", true)
local masqueGroup
if Masque then
	masqueGroup = Masque:Group("BetterButtonAssistant")
end

-- Registers a button's regions with Masque so users' skins apply. No-op if Masque
-- isn't installed or the option is off.
function NS.SkinButton(b)
	if not masqueGroup or not NS.db.useMasque then
		return
	end
	masqueGroup:AddButton(b, {
		Icon = b.icon,
		Cooldown = b.cooldown,
		HotKey = b.hotkey,
		Normal = b.border,
	})

	-- Masque draws its own backdrop/frame, so drop our slot backing to avoid
	-- doubling it up. UpdateLayout honors this flag when toggling the slot.
	b.masqued = true
	if b.slot then
		b.slot:Hide()
	end
	-- Masque applies its own icon mask (per its skin), remove ours so the two don't
	-- compound into a smaller intersection shape.
	if b.iconMask then
		b.icon:RemoveMaskTexture(b.iconMask)
		-- The flash was masked by it too, a leftover mask would clip it wrong.
		if b.flash then
			pcall(b.flash.RemoveMaskTexture, b.flash, b.iconMask)
		end
		b.iconMask:Hide()
		b.iconMask = nil
	end
end

-- ---------------------------------------------------------------------
-- Icon-frame skin (Blizzard action-button art)
-- ---------------------------------------------------------------------

-- Positions Blizzard's icon-frame art (metal border + slot backing) for a square
-- icon of the given size. The ratios come straight from
-- Blizzard's BaseActionButtonMixin:UpdateButtonArt: a 45px action button draws its
-- UI-HUD-ActionBar-IconFrame at 46x45 (so the frame is ~1.022x wide, 1.0x tall and
-- barely overlaps the icon), centered. Matching that ratio makes the metal lip hug
-- the icon at any size. Shared by the suggestion button and interrupt companion so
-- both skins line up identically.
local FRAME_W_RATIO = 46 / 45 -- IconFrame width vs button
local FRAME_H_RATIO = 45 / 45 -- IconFrame height vs button
local COOLDOWN_INSET_LEFT_RATIO = 1.7 / 45 -- SmallActionButtonMixin cooldown top-left inset
local COOLDOWN_INSET_RIGHT_RATIO = 1 / 45 -- SmallActionButtonMixin cooldown bottom-right inset

-- Blizzard's recipe (BaseActionButtonMixin): the icon is shown full-bleed and the
-- IconMask is the atlas-native 64px centered over the 45px button (76 over the 52px
-- Extra Action button) -- i.e. ~1.42x the button. The oversized mask's solid centre
-- fills the frame while its feathered/rounded corners tuck under the metal ring.
local ICON_MASK_FILL_RATIO = 64 / 45

function NS.LayoutIconFrameSkin(b, size, showBorder)
	local borderWidth = size * FRAME_W_RATIO
	local borderHeight = size * FRAME_H_RATIO
	if b.border then
		b.border:ClearAllPoints()
		b.border:SetPoint("CENTER", b, "CENTER", 0, 0)
		b.border:SetSize(borderWidth, borderHeight)
		b.border:SetShown(showBorder)
	end
	if b.slot then
		-- Dark slot backing sits centered just under the frame, matched to the frame
		-- footprint so its recessed edge reads under the metal lip (not flaring past).
		b.slot:ClearAllPoints()
		b.slot:SetPoint("CENTER", b, "CENTER", 0, 0)
		b.slot:SetSize(borderWidth, borderHeight)
		b.slot:SetShown(showBorder and not b.masqued)
	end
	if b.iconMask and b.icon then
		-- Oversize the mask slightly past the icon. The rounded-square mask atlas, sized
		-- exactly to the icon, pulls the visible art in a hair (corners cut + edge
		-- padding), so the dark slot shows as a ring between the art and the metal frame.
		-- Growing the mask pushes its solid area out under the metal ring (whose own
		-- rounded corners hide the mask's cut corners), so the art fills with no gap.
		local maskSize = size * ICON_MASK_FILL_RATIO
		b.iconMask:ClearAllPoints()
		b.iconMask:SetPoint("CENTER", b.icon, "CENTER", 0, 0)
		b.iconMask:SetSize(maskSize, maskSize)
	end
	if b.cooldown and b.icon and not b.masqued then
		-- Cooldown swipes are not normal textures we can safely mask. Blizzard keeps
		-- the spiral inside the rounded icon by insetting it slightly from the icon
		-- bounds, scale those exact 45px-button offsets with our button size.
		local insetLeft = size * COOLDOWN_INSET_LEFT_RATIO
		local insetRight = size * COOLDOWN_INSET_RIGHT_RATIO
		b.cooldown:ClearAllPoints()
		b.cooldown:SetPoint("TOPLEFT", b.icon, "TOPLEFT", insetLeft, -insetLeft)
		b.cooldown:SetPoint("BOTTOMRIGHT", b.icon, "BOTTOMRIGHT", -insetRight, insetRight)
		NS.ApplyCooldownTextAppearance(b.cooldown, size)
	end
end

-- Re-skins a companion icon (border, mask, swipe inset) and sizes its countdown
-- font. Layout passes only run from settings and spec changes, so this always
-- re-applies: a size memo here used to swallow Show Border toggles.
function NS.LayoutCompanionCooldown(f, size)
	if not f or not f.cooldown then
		return
	end
	size = size or f:GetWidth() or 40
	NS.LayoutIconFrameSkin(f, size, NS.db and NS.db.showBorder)
	if NS.db and NS.db.companionCooldownNumbers then
		NS.ApplyCooldownFontSize(f.cooldown, size)
	end
end

-- Rounds the icon's corners with Blizzard's own action-button mask atlas
-- (UI-HUD-ActionBar-IconFrame-Mask), exactly like BaseActionButtonMixin. Blizzard
-- never trims the action icon -- it is shown full-bleed (0,1) and shaped purely by
-- the mask, which LayoutIconFrameSkin sizes to ~1.42x the button so its solid centre
-- fills the frame while the feathered corners tuck under the metal ring. No-op if
-- already applied.
function NS.ApplyIconMask(b)
	if not b.icon or b.iconMask then
		return
	end
	-- Match Blizzard: full icon, shaped only by the mask (no texcoord trim).
	b.icon:SetTexCoord(0, 1, 0, 1)
	-- Mask APIs (CreateMaskTexture / atlas-on-mask / AddMaskTexture) vary across
	-- client builds, and a thrown error here would abort the whole button setup,
	-- which breaks layout/sizing and the settings callbacks. Top priority is to
	-- never break, so guard the mask setup and fall back to the unmasked icon.
	local mask
	local ok = pcall(function()
		mask = b:CreateMaskTexture()
		mask:SetAtlas("UI-HUD-ActionBar-IconFrame-Mask")
		-- Seed it onto the icon, LayoutIconFrameSkin re-sizes it to ~1.42x so the art
		-- fills out under the metal ring (no dark slot ring at the edges).
		mask:SetAllPoints(b.icon)
		b.icon:AddMaskTexture(mask)
	end)
	if ok and mask then
		b.iconMask = mask
	else
		if mask then
			pcall(function()
				b.icon:RemoveMaskTexture(mask)
			end)
		end
		b.iconMask = nil
	end
end

-- Builds Blizzard's modern icon-frame skin on `b`: a dark slot backing (drawn
-- behind the icon) plus the metal border, the border hosted on a dedicated overlay
-- frame a few levels up so it always renders above the cooldown swipe rather than
-- sinking behind it. The caller is responsible for sizing via LayoutIconFrameSkin.
-- Shared so the suggestion button and the interrupt companion are skinned the same.
function NS.BuildIconFrameSkin(b)
	b.slot = b:CreateTexture(nil, "BACKGROUND")
	b.slot:SetAtlas("UI-HUD-ActionBar-IconFrame-Slot")
	b.slot:SetPoint("CENTER", b, "CENTER", 0, 0)

	b.frameOverlay = NS.CreateFrame("Frame", nil, b)
	b.frameOverlay:SetAllPoints(b)
	b.frameOverlay:SetFrameLevel(b:GetFrameLevel() + 4)

	b.border = b.frameOverlay:CreateTexture(nil, "OVERLAY", nil, 0)
	b.border:SetAtlas("UI-HUD-ActionBar-IconFrame")
	b.border:SetPoint("CENTER", b, "CENTER", 0, 0)
end

-- ---------------------------------------------------------------------
-- Proc glow (native flipbook)
-- ---------------------------------------------------------------------

-- The glow uses Blizzard's own action-button flipbook textures, animated with
-- a FlipBook animation, so it looks exactly like a real proc without any glow
-- library. proc is the standard gold action-button proc loop, ants is the blue
-- rotation-helper marching ants. Both sheets are a 6x5 grid of 30 frames.
local GLOW_ATLAS = {
	proc = "UI-HUD-ActionBar-Proc-Loop-Flipbook",
	ants = "rotationhelper_ants_flipbook",
}
-- The proc sheet is gold, the ants sheet is blue. To tint either one another
-- color we desaturate to grey first, then multiply the vertex color. white and
-- gold are left untinted so the proc sheet keeps its native gold and the ants
-- sheet keeps its native blue.
local GLOW_NO_TINT = { white = true, gold = true }

local function GetProcGlowFrame(b)
	return b and b._glowFrame
end
NS.GetProcGlowFrame = GetProcGlowFrame

-- Resolves the glow color for an icon from its role flags and the settings.
-- Returns r, g, b when the sheet should be desaturated and tinted, or nil to
-- leave the atlas at its native color.
local function ResolveGlowColor(b)
	local preset
	if b.isSootheGlow then
		preset = "green"
	elseif b.isDefensive then
		preset = NS.db.defensiveGlowColor or "green"
	elseif b.isGapCloser then
		preset = NS.db.gapCloserGlowColor or "blue"
	else
		preset = "gold"
	end
	if type(preset) == "table" then
		return preset[1], preset[2], preset[3]
	end
	if GLOW_NO_TINT[preset] then
		return nil
	end
	local g = NS.GlowColorPresets and NS.GlowColorPresets[preset]
	if g then
		return g[1], g[2], g[3]
	end
	return nil
end

local function BuildGlowFrame(b)
	local f = NS.CreateFrame("Frame", nil, b)
	f:SetAllPoints(b)
	f:SetFrameLevel(b:GetFrameLevel() + 6)
	f:Hide()

	local tex = f:CreateTexture(nil, "OVERLAY")
	tex:SetPoint("CENTER", f, "CENTER", 0, 0)
	f.tex = tex

	local ag = tex:CreateAnimationGroup()
	ag:SetLooping("REPEAT")
	local flip = ag:CreateAnimation("FlipBook")
	flip:SetDuration(1)
	flip:SetFlipBookRows(6)
	flip:SetFlipBookColumns(5)
	flip:SetFlipBookFrames(30)
	flip:SetFlipBookFrameWidth(0)
	flip:SetFlipBookFrameHeight(0)
	f.anim = ag

	f:SetScript("OnHide", function()
		if ag:IsPlaying() then
			ag:Stop()
		end
	end)
	b._glowFrame = f
	return f
end

local function DefaultGlowHostSize(b)
	if b.isDefensive then
		return (NS.db and NS.db.defensiveSize) or 32
	end
	if b.isGapCloser then
		return (NS.db and NS.db.gapCloserSize) or 36
	end
	return (NS.db and NS.db.buttonSize) or 80
end

-- Points the flipbook texture at the right sheet for the icon's glow mode,
-- sizes it, and applies the tint. Two modes:
--   assisted = the blue rotation-helper marching ants (the "cast this" cue on
--              the current pick), native blue, no tint
--   proc     = the gold action-button proc loop, tinted for companion glows
-- Reconfigured every time the glow starts so a settings, mode, or size change
-- takes effect on the next glow.
local function ConfigureGlow(b, f)
	local size = b:GetWidth()
	if not size or size <= 0 then
		size = DefaultGlowHostSize(b)
		b:SetSize(size, size)
	end

	local assisted = b._glowMode == "assisted"
	f.tex:SetAtlas(assisted and GLOW_ATLAS.ants or GLOW_ATLAS.proc)
	-- The flipbook art extends past the icon so the glow rings the outside edge,
	-- a bit wider for the ants sheet.
	local mul = assisted and (66 / 45) or 1.4
	local dim = size * mul
	f.tex:SetSize(dim, dim)

	if assisted then
		-- Native blue, no tint.
		f.tex:SetDesaturated(false)
		f.tex:SetVertexColor(1, 1, 1, 1)
		return
	end

	local r, g, bl = ResolveGlowColor(b)
	if r then
		f.tex:SetDesaturated(true)
		f.tex:SetVertexColor(r, g, bl, 1)
	else
		f.tex:SetDesaturated(false)
		f.tex:SetVertexColor(1, 1, 1, 1)
	end
end

local function ProcGlowStop(b)
	local f = b._glowFrame
	if f then
		if f.anim:IsPlaying() then
			f.anim:Stop()
		end
		f:Hide()
	end
	b._glowActive = false
end

-- Plays the flipbook in combat, freezes it on the current frame out of combat.
-- The glow still shows while frozen, it just does not crawl, which keeps it calm
-- when nothing is happening.
local function SyncGlowAnim(f)
	if not f then
		return
	end
	local anim = f.anim
	if NS.UnitAffectingCombat("player") then
		if not anim:IsPlaying() then
			anim:Play()
		end
	elseif anim:IsPlaying() then
		anim:Pause()
	end
end

local function ProcGlowStart(b)
	local f = b._glowFrame or BuildGlowFrame(b)
	b._glowActive = true
	ConfigureGlow(b, f)
	f:Show()
	if not f.anim:IsPlaying() then
		f.anim:Play()
	end
	SyncGlowAnim(f)
	return true
end

function NS.AttachProcGlow(b)
	b:HookScript("OnHide", function(self)
		ProcGlowStop(self)
	end)
end

-- Re-applies the glow with current settings. No-op when not glowing.
function NS.ApplyGlowStyle(b)
	if b and b._glowActive then
		ProcGlowStart(b)
	end
end

NS.ApplyGlowColor = NS.ApplyGlowStyle

-- Shows or hides the glow on an icon. mode is "proc" (default) or "assisted".
-- Restarts when the mode changes on an already-glowing icon so the atlas swaps.
function NS.SetGlowShown(b, shown, mode)
	if not b then
		return
	end
	shown = not not shown
	mode = mode or "proc"
	if b._glowActive == shown and (not shown or b._glowMode == mode) then
		-- Already glowing: still follow combat transitions, or a companion glow that
		-- started out of combat stays frozen through the whole fight.
		if shown then
			SyncGlowAnim(b._glowFrame)
		end
		return
	end
	if shown then
		b._glowMode = mode
		ProcGlowStart(b)
	else
		ProcGlowStop(b)
	end
end

-- Drives the main button glow. The current pick always shows the blue assisted
-- highlight (when enabled), and a real proc overrides it with the gold proc
-- glow. A short hold keeps a flickering proc from strobing between gold and blue
-- on the one-tick builder handoff.
local PROC_HOLD = 0.25
function NS.UpdateMainGlow(b, spellID, visibleEnough)
	if not b then
		return
	end
	local hasPick = spellID and spellID ~= "placeholder"
	if not hasPick or not visibleEnough then
		b._procHoldUntil = nil
		NS.SetGlowShown(b, false)
		return
	end

	local now = GetTime()
	if NS.IsSpellGlowing(spellID) then
		b._procHoldUntil = now + PROC_HOLD
	end
	local wantProc = b._procHoldUntil and now < b._procHoldUntil

	if wantProc then
		NS.SetGlowShown(b, true, "proc")
	elseif NS.db.assistedHighlight then
		NS.SetGlowShown(b, true, "assisted")
	else
		NS.SetGlowShown(b, false)
	end
end

-- True if the given spell (or its base form) currently has an active proc glow.
function NS.IsSpellGlowing(spellID)
	-- Secret IDs cannot be table keys, compared, or resolved to variants.
	if not spellID or (issecretvalue and issecretvalue(spellID)) then
		return false
	end
	-- Ask the client directly when possible. It survives a /reload mid-proc and
	-- can't get stuck when an override changes between SHOW and HIDE.
	local isOverlayed = NS.C_SpellActivationOverlay_IsSpellOverlayed
	if isOverlayed then
		if isOverlayed(spellID) then
			return true
		end
		local displayID = NS.GetDisplaySpellID and NS.GetDisplaySpellID(spellID)
		if displayID and displayID ~= spellID and not (issecretvalue and issecretvalue(displayID))
			and isOverlayed(displayID) then
			return true
		end
		local base = NS.FindBaseSpellByID and NS.FindBaseSpellByID(spellID)
		return base ~= nil and base ~= spellID and isOverlayed(base) or false
	end
	local glowing = NS.GlowingSpells
	if glowing[spellID] then
		return true
	end
	local displayID = NS.GetDisplaySpellID and NS.GetDisplaySpellID(spellID)
	if displayID and displayID ~= spellID and glowing[displayID] then
		return true
	end
	local base = NS.FindBaseSpellByID and NS.FindBaseSpellByID(spellID)
	return base ~= nil and glowing[base] == true
end

-- ---------------------------------------------------------------------------
-- Key-press flash, "yes, that one" feedback
-- ---------------------------------------------------------------------------
-- When the pressed key matches the current suggestion's keybind, pop the flash on
-- the main button. Matching reuses the SAME display string we already cache on the
-- button (b._hotkeyText): take the canonical chord for the press (Blizzard's own
-- CreateKeyChordStringUsingMetaKeyState, identical modifier ordering to the binds
-- we stored), run it through our binding-substitution, and compare. No new keybind
-- DB, no secret values, pure input feedback, and it costs nothing until a key moves.
local function StartMainFlash(b)
	if not b or not b.flashAnim then
		return
	end
	if b.flashAnim:IsPlaying() then
		b.flashAnim:Stop()
	end
	b.flashAnim:Play()
end

-- Mouse buttons 4/5 (side buttons), OnKeyDown never fires for the mouse, so we poll
-- these on a light throttle. Left/right/middle are excluded: they fire constantly and
-- are almost never bound to a rotational spell. The ~50ms poll latency is invisible next
-- to human reaction time. NOTE two different spellings: IsMouseButtonDown wants the API
-- name ("Button4"), while the keybind/chord token is uppercase ("BUTTON4"), mixing them
-- up silently never matches (verified in Blizzard_SharedXML/BindingUtil.lua).
local KEYPRESS_MOUSE_BUTTONS = {
	{ api = "Button4", token = "BUTTON4" },
	{ api = "Button5", token = "BUTTON5" },
}
local keyPressFrame
local mousePollAccum = 0
local prevMouseDown = {}

-- Compare a pressed chord (already canonical, e.g. "SHIFT-3") against the main
-- button's cached hotkey display text and flash on a match.
local function MatchKeyPressAndFlash(chord)
	local b = NS.frame and NS.frame.button
	if not b or not b:IsVisible() then
		return
	end
	-- Typing in chat/macro/search? The keys aren't casts, don't blink on a coincidental
	-- match. GetCurrentKeyBoardFocus returns the focused edit box (Blizzard uses it the
	-- same way in UIParent's ClearCurrentKeyboardFocus).
	if NS.GetCurrentKeyBoardFocus and NS.GetCurrentKeyBoardFocus() then
		return
	end
	local want = b._hotkeyText
	if not want or want == "" then
		return
	end
	if NS.improvedGetBindingText(chord) == want then
		StartMainFlash(b)
	end
end

local MODIFIER_KEYS = { LSHIFT = true, RSHIFT = true, LCTRL = true, RCTRL = true, LALT = true, RALT = true }

local function OnKeyPressDown(_, key)
	-- Bare modifier presses can't match a bind, skip them cheaply.
	if MODIFIER_KEYS[key] or not NS.CreateKeyChordStringUsingMetaKeyState then
		return
	end
	MatchKeyPressAndFlash(NS.CreateKeyChordStringUsingMetaKeyState(key))
end

local function OnMousePoll(_, elapsed)
	mousePollAccum = mousePollAccum + elapsed
	if mousePollAccum < 0.05 then
		return
	end
	mousePollAccum = 0
	if not NS.IsMouseButtonDown or not NS.CreateKeyChordStringUsingMetaKeyState then
		return
	end
	for i = 1, #KEYPRESS_MOUSE_BUTTONS do
		local btn = KEYPRESS_MOUSE_BUTTONS[i]
		local down = NS.IsMouseButtonDown(btn.api)
		if down and not prevMouseDown[i] then
			MatchKeyPressAndFlash(NS.CreateKeyChordStringUsingMetaKeyState(btn.token))
		end
		prevMouseDown[i] = down
	end
end

-- Builds the detector once. EnableKeyboard is IsProtectedFunction and
-- SetPropagateKeyboardInput HasRestrictions in 12.0.7, so both are called here
-- exactly once and only out of combat. After that the setting only shows/hides it.
-- Parented to the anchor frame, so the keyboard hook and the mouse poll stop
-- whenever the button is hidden, instead of running every frame forever.
local function CreateKeyPressFrame()
	local f = NS.CreateFrame("Frame", nil, NS.frame)
	f:SetPropagateKeyboardInput(true)
	f:EnableKeyboard(true)
	f:SetScript("OnKeyDown", OnKeyPressDown)
	f:SetScript("OnUpdate", OnMousePoll)
	f:Hide()
	return f
end

-- Match the detector to the flashOnKeyPress setting. Keyboard input propagates, so
-- the game still receives every key, we only watch, never swallow.
function NS.UpdateKeyPressFlash()
	local on = NS.db and NS.db.flashOnKeyPress and true or false
	if on and not keyPressFrame then
		if NS.InCombatLockdown() then
			-- Retried by the PLAYER_REGEN_ENABLED handler below.
			NS.keyPressFlashPending = true
			return
		end
		keyPressFrame = CreateKeyPressFrame()
	end
	NS.keyPressFlashPending = nil
	if keyPressFrame then
		keyPressFrame:SetShown(on)
	end
end

NS.Events.Register({
	PLAYER_REGEN_ENABLED = function()
		if NS.keyPressFlashPending then
			NS.UpdateKeyPressFlash()
		end
	end,
})

-- ---------------------------------------------------------------------
-- Companion icons + tooltips
-- ---------------------------------------------------------------------

-- Companion cooldown numbers are opt-in. Keep this out of the tick path unless a
-- companion is being created or relaid out from settings.
function NS.ApplyCompanionCooldownNumbers(f)
	if f and f.cooldown then
		f.cooldown:SetHideCountdownNumbers(not (NS.db and NS.db.companionCooldownNumbers))
	end
end

-- Attaches a lightweight GameTooltip hover to a companion icon frame.
-- `titleFn()` returns the first tooltip line (spell/item name).
-- `bodyFn()` optionally returns a second status line. Both are evaluated lazily
-- on hover so they always reflect the current state.
function NS.CompanionSpellTooltipTitle(spellID, fallback)
	if not spellID then
		return fallback
	end
	if issecretvalue and issecretvalue(spellID) then
		return fallback
	end
	if NS.C_Spell_GetSpellInfo then
		local info = NS.C_Spell_GetSpellInfo(spellID)
		local name = info and info.name
		if name and not (issecretvalue and issecretvalue(name)) then
			return name
		end
	end
	return fallback
end

-- Same rule as the main button (UpdateMouseState): mouse while unlocked or when
-- tooltips are on, otherwise click-through so icons don't eat world clicks.
NS.CompanionMouseFrames = {}

function NS.CompanionWantsMouse()
	return NS.db and ((not NS.db.locked) or NS.db.showTooltip) and true or false
end

function NS.SetupCompanionTooltip(f, titleFn, bodyFn)
	NS.CompanionMouseFrames[#NS.CompanionMouseFrames + 1] = f
	f:EnableMouse(NS.CompanionWantsMouse())
	f:SetScript("OnEnter", function(self)
		local tip = NS.GameTooltip
		if not tip or tip:IsForbidden() then return end
		tip:SetOwner(self, "ANCHOR_RIGHT")
		local ok = NS.pcall(function()
			local title = titleFn and titleFn()
			if title and title ~= "" then
				tip:AddLine(title, 1, 1, 1)
			end
			local body = bodyFn and bodyFn()
			if body and body ~= "" then
				tip:AddLine(body, 0.7, 0.7, 0.7, true)
			end
		end)
		if ok then
			tip:Show()
		end
	end)
	f:SetScript("OnLeave", function()
		local tip = NS.GameTooltip
		if tip and not tip:IsForbidden() then tip:Hide() end
	end)
end

-- Builds a companion icon button: icon + cooldown swipe + the shared Blizzard
-- icon-frame skin (slot backing + metal border) + rounded icon mask + proc glow +
-- Masque routing, sized and laid out. Shared by the interrupt indicator and the
-- trinket frames so every companion is built and skinned exactly like the main
-- button. The caller positions it and sets any per-companion data (slotID, alpha).
function NS.BuildCompanionIcon(parent, size)
	local f = NS.CreateFrame("Frame", nil, parent)
	-- Size before the skin/glow so their seed sizes are correct even if the per-tick
	-- path creates the frame before the next LayoutCompanions/LayoutTrinkets pass.
	f:SetSize(size, size)

	f.icon = f:CreateTexture(nil, "ARTWORK")
	f.icon:SetAllPoints()

	f.cooldown = NS.CreateFrame("Cooldown", nil, f, "CooldownFrameTemplate")
	f.cooldown:SetAllPoints()
	f.cooldown:SetDrawEdge(false)
	f.cooldown:SetDrawBling(false)
	NS.BindCooldownText(f.cooldown)
	-- No script handlers on the cooldown: 12.1.x refuses secret DurationObjects
	-- on a Cooldown that has any.
	NS.RegisterCooldownFontHost(f.cooldown, f, false)
	NS.ApplyCompanionCooldownNumbers(f)

	-- BuildIconFrameSkin must precede AttachProcGlow (LCG anchors to frameOverlay level).
	NS.BuildIconFrameSkin(f)
	NS.ApplyIconMask(f)
	NS.AttachProcGlow(f)
	NS.SkinButton(f)
	NS.ApplyGlowColor(f)
	NS.LayoutCompanionCooldown(f, size)

	f:Hide()
	return f
end

-- ---------------------------------------------------------------------
-- Range, usability, and pooling tint
-- ---------------------------------------------------------------------

local UnitPower = NS.UnitPower
local UnitPowerMax = NS.UnitPowerMax
local C_Spell_GetSpellPowerCost = NS.C_Spell_GetSpellPowerCost

-- Maps the state string to the configurable color in the DB.
local STATE_COLOR_KEY = {
	normal = "colorNormal",
	oor = "colorOOR",
	oom = "colorOOM",
	unusable = "colorUnusable",
}

-- Mana is excluded from pooling: "wait until X% mana before casting" is the wrong
-- mental model for healers/casters, whereas builder/spender pools (energy, focus,
-- rage, runic power, fury, maelstrom, ...) are exactly what pooling is about.
local POOL_EXCLUDED_POWER = (Enum and Enum.PowerType and Enum.PowerType.Mana) or 0

-- Returns the numeric power type a spell pools on (its main spendable resource),
-- or false when it spends nothing poolable. Memoized per spell ID, the cache is
-- wiped alongside the other spell caches on bar/spec/form changes.
local function GetPooledPowerType(spellID)
	if issecretvalue and issecretvalue(spellID) then
		return false
	end

	local cached = NS.PoolPowerCache[spellID]
	if cached ~= nil then
		return cached
	end

	local result = false
	local sawSecret = false
	if C_Spell_GetSpellPowerCost then
		local costs = C_Spell_GetSpellPowerCost(spellID)
		if type(costs) == "table" then
			for i = 1, #costs do
				local entry = costs[i]
				local ptype = entry and entry.type
				local cost = entry and entry.cost
				if issecretvalue and (issecretvalue(ptype) or issecretvalue(cost)) then
					sawSecret = true
				end
				-- Midnight: power cost fields can be secret in combat, never compare.
				if ptype and not (issecretvalue and issecretvalue(ptype))
					and ptype >= 0 and ptype ~= POOL_EXCLUDED_POWER
					and cost and not (issecretvalue and issecretvalue(cost)) and cost > 0 then
					result = ptype
					break
				end
			end
		end
	end

	-- A secret cost hides the answer, so don't memoize a "no pool" read from it.
	if result or not sawSecret then
		NS.PoolPowerCache[spellID] = result
	end
	return result
end

-- True when the suggested spell spends a poolable resource and the player is below
-- the configured pooling threshold (i.e. "bank a little more before spending").
local function ShouldShowPoolingTint(spellID)
	if issecretvalue and issecretvalue(spellID) then
		return false
	end
	local ptype = GetPooledPowerType(spellID)
	if not ptype then
		return false
	end
	local max = UnitPowerMax("player", ptype)
	local cur = UnitPower("player", ptype)
	-- Midnight: UnitPower/UnitPowerMax can be secret numbers in combat. Doing any
	-- arithmetic or comparison on a secret taints us, so detect-and-skip up front
	-- (treat as "no info" → no pooling tint) rather than branching on the value.
	if issecretvalue and (issecretvalue(cur) or issecretvalue(max)) then
		return false
	end
	if not max or max <= 0 then
		return false
	end
	local pct = (cur / max) * 100
	return pct < (NS.db.resourcePoolThreshold or 40)
end

-- Colors the suggestion icon and keybind by range and usability.
function NS.ApplyActionState(b, spellID)
	-- Coloring disabled: still honor pooling tint if it's on, otherwise reset.
	if not NS.db.rangeColoring then
		if NS.db.resourcePooling and ShouldShowPoolingTint(spellID) then
			local pool = NS.db.colorPool
			b.icon:SetVertexColor(pool[1], pool[2], pool[3])
		else
			b.icon:SetVertexColor(1, 1, 1)
		end
		b.icon:SetDesaturated(false)
		if b.hotkey then
			b.hotkey:SetVertexColor(1, 1, 1)
		end
		return
	end

	-- Check range against the current target (matching the range readout). With no
	-- target IsSpellInRange returns nil ("no info"), so this is a no-op out of combat
	-- / untargeted and only tints red/desaturates when the target is genuinely OOR.
	local state, _, _, outOfRange = NS.GetActionState(spellID, "target")

	-- Pooling tint takes precedence over the plain "castable" color: when the spell
	-- is otherwise ready but you're below the pooling threshold, say "wait".
	if state == "normal" and NS.db.resourcePooling and ShouldShowPoolingTint(spellID) then
		local pool = NS.db.colorPool
		b.icon:SetVertexColor(pool[1], pool[2], pool[3])
		b.icon:SetDesaturated(false)
		if b.hotkey then
			b.hotkey:SetVertexColor(1, 1, 1)
		end
		return
	end

	local color = NS.db[STATE_COLOR_KEY[state] or "colorNormal"]
	if color then
		b.icon:SetVertexColor(color[1], color[2], color[3])
	end
	-- Desaturate for out of range or out of power.
	b.icon:SetDesaturated(state == "oor" or state == "oom")

	if b.hotkey then
		if outOfRange then
			local oor = NS.db.colorOOR
			b.hotkey:SetVertexColor(oor[1], oor[2], oor[3])
		else
			b.hotkey:SetVertexColor(1, 1, 1)
		end
	end
end

-- ---------------------------------------------------------------------
-- Main suggestion button
-- ---------------------------------------------------------------------

function NS.CreateSuggestionButton(parent)
	local b = NS.CreateFrame("Frame", nil, parent, "BackdropTemplate")
	b.isMainSuggestion = true
	b:SetSize(NS.db.buttonSize, NS.db.buttonSize)
	b:SetFrameLevel(parent:GetFrameLevel() + 2)

	b.icon = b:CreateTexture(nil, "ARTWORK")
	b.icon:SetAllPoints()

	b.cooldown = NS.CreateFrame("Cooldown", nil, b, "CooldownFrameTemplate")
	b.cooldown:SetAllPoints(b.icon)
	b.cooldown:SetFrameLevel(b:GetFrameLevel())
	NS.BindCooldownText(b.cooldown)
	NS.RegisterCooldownFontHost(b.cooldown, b, true)

	-- Blizzard icon-frame art (dark slot backing + metal border on a dedicated overlay
	-- a few levels up, so the border always draws above the cooldown swipe instead of
	-- sinking behind it). Shared with the companion icons via BuildIconFrameSkin so
	-- every icon in the addon is framed identically. Built after the cooldown so the
	-- overlay's frame level lands above the swipe, sized in LayoutIconFrameSkin.
	NS.BuildIconFrameSkin(b)

	-- Round the icon corners with Blizzard's own mask so it matches the frame's
	-- rounded interior (sized in LayoutIconFrameSkin).
	NS.ApplyIconMask(b)

	-- Keybind lives on the frame overlay (above the metal border) so it's never
	-- covered by the IconFrame art. The border is a child-frame region, which always
	-- draws above the button's own regions, so a hotkey on `b` would sit under it.
	b.hotkey = b.frameOverlay:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall") -- Using a cleaner number font
	b.hotkey:SetPoint("TOPRIGHT", b.icon, "TOPRIGHT", -6, -6)
	b.hotkey:SetJustifyH("RIGHT")
	b.hotkey:SetDrawLayer("OVERLAY", 7)

	-- Key-press flash: a quick additive shimmer over the icon when the player presses
	-- the key that matches the current suggestion. Lives on `b` (not frameOverlay) so it
	-- draws UNDER the metal border ring, masked to the icon so it keeps the rounded
	-- corners instead of flashing a hard square over the frame.
	b.flash = b:CreateTexture(nil, "OVERLAY", nil, 7)
	b.flash:SetAllPoints(b.icon)
	b.flash:SetColorTexture(1, 1, 1)
	b.flash:SetBlendMode("ADD")
	b.flash:SetAlpha(0)
	if b.iconMask then
		pcall(function()
			b.flash:AddMaskTexture(b.iconMask)
		end)
	end
	do
		-- Snap up, fade down, feels like a press "pop" rather than a slow glow.
		local ag = b.flash:CreateAnimationGroup()
		local up = ag:CreateAnimation("Alpha")
		up:SetFromAlpha(0)
		up:SetToAlpha(0.55)
		up:SetDuration(0.05)
		up:SetOrder(1)
		local down = ag:CreateAnimation("Alpha")
		down:SetFromAlpha(0.55)
		down:SetToAlpha(0)
		down:SetDuration(0.22)
		down:SetOrder(2)
		ag:SetScript("OnFinished", function()
			b.flash:SetAlpha(0)
		end)
		b.flashAnim = ag
	end

	-- Native flipbook proc glow (shared by suggestion + companions).
	NS.AttachProcGlow(b)

	b.spellID = nil

	NS.ApplyGlowColor(b)
	NS.SkinButton(b)

	return b
end
