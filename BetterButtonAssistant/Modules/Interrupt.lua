local _, NS = ...

-- ---------------------------------------------------------------------
-- Interrupt indicator + enrage soothe cue
--
-- A companion icon that lights up when the watched unit (target / focus /
-- auto) is casting something interruptible and the player's kick is off
-- cooldown, plus the DispelType-9 soothe overlay pinned over the same slot.
-- The two share unit-watch plumbing (interruptUnit mode, cast events,
-- UNIT_AURA), which is why they live in one module.
-- ---------------------------------------------------------------------

-- Midnight (12.0) secret-value detector; nil on pre-Midnight clients (no-op guard).
local issecretvalue = NS.issecretvalue
local math_floor = NS.math_floor

local UnitExists = NS.UnitExists
local UnitCanAttack = NS.UnitCanAttack
local UnitCastingInfo = NS.UnitCastingInfo
local UnitChannelInfo = NS.UnitChannelInfo
local C_SpellBook_IsSpellInSpellBook = NS.C_SpellBook_IsSpellInSpellBook
local C_Spell_GetOverrideSpell = NS.C_Spell_GetOverrideSpell
local C_Spell_GetSpellTexture = NS.C_Spell_GetSpellTexture
local C_Spell_IsSpellInRange = NS.C_Spell_IsSpellInRange
local C_UnitAuras = NS.C_UnitAuras
local C_CurveUtil = NS.C_CurveUtil
local CreateColor = NS.CreateColor
local INTERRUPT_SPELLS = NS.INTERRUPT_SPELLS
local SOOTHE_SPELLS = NS.SOOTHE_SPELLS
local SOOTHE_MAX_AURA_SLOTS = NS.SOOTHE_MAX_AURA_SLOTS or 5

-- Shared services (load earlier in the .toc).
local frame = NS.frame
local addonFrame = NS.addonFrame
local BuildCompanionIcon = NS.BuildCompanionIcon
local SetupCompanionTooltip = NS.SetupCompanionTooltip
local SetGlowShown = NS.SetGlowShown
local RenderCooldownReadiness = NS.RenderCooldownReadiness
local AttachProcGlow = NS.AttachProcGlow
local GetProcGlowFrame = NS.GetProcGlowFrame
local LayoutCompanionCooldown = NS.LayoutCompanionCooldown
local ApplyGlowStyle = NS.ApplyGlowStyle
local ApplyCompanionCooldownNumbers = NS.ApplyCompanionCooldownNumbers
local AllocateSide = NS.Companions.AllocateSide

-- Module state.
local interruptFrame
local interruptSpellID
local interruptCastMode = {}
local sootheCue
local sootheSpellID
local sootheSelectorCurve -- DispelType-9 step curve, or false if unavailable

-- =====================================================================
-- Interrupt indicator  (MODULE: Companions — Modules/Companions.lua)
-- =====================================================================
local INTERRUPT_DIM = 0.25 -- nothing to kick / out of range / on cooldown-ish
local INTERRUPT_ON_CD = 0.5 -- castable target but our interrupt is down
local INTERRUPT_READY = 1.0 -- kick it now

-- Forward decl: UpdateSoothe (above) and interrupt tooltip need this at runtime;
-- Lua 5.1 would otherwise bind a global nil if we only define it later.
local ActiveInterruptUnit

local function EnsureInterruptFrame()
	if interruptFrame then
		return interruptFrame
	end
	-- Shared companion-icon builder (icon-frame skin + rounded mask + proc "kick now"
	-- glow + Masque), sized to the main button so the interrupt matches it exactly.
	local f = BuildCompanionIcon(frame, NS.db.buttonSize or 40)
	f.isInterrupt = true
	f:SetAlpha(INTERRUPT_DIM)

	-- Hover tooltip: spell name + live cast/cooldown status so the user can
	-- confirm what the icon is tracking and why it's dim/bright/glowing.
	SetupCompanionTooltip(f,
		function()
			if not interruptSpellID then return "Interrupt" end
			local name
			if NS.C_Spell_GetSpellInfo then
				local info = NS.C_Spell_GetSpellInfo(interruptSpellID)
				name = info and info.name
			end
			return name or ("Interrupt (spell " .. interruptSpellID .. ")")
		end,
		function()
			-- NOTE: cannot call ActiveInterruptUnit() here — it is declared
			-- later in the file, so Lua 5.1 resolves it as a global (nil).
			-- Inline the essential watch-unit resolution directly instead.
			local setting = (NS.db and NS.db.interruptUnit) or "target"
			local unit
			if setting == "auto" then
				if interruptCastMode.focus and UnitExists("focus") then
					unit = "focus"
				elseif interruptCastMode.target and UnitExists("target") then
					unit = "target"
				elseif UnitExists("focus") then
					unit = "focus"
				else
					unit = "target"
				end
			else
				unit = setting
			end

			local castMode = interruptCastMode[unit]
			local uName    = UnitExists(unit) and UnitName(unit)
			if uName and NS.issecretvalue and NS.issecretvalue(uName) then
				uName = nil
			end
			local unitLabel = uName or unit
			if castMode then
				return unitLabel .. " is casting — interrupt!"
			elseif UnitExists(unit) then
				return "Watching " .. unitLabel .. " (no cast)"
			end
			return "No target"
		end
	)

	interruptFrame = f
	return f
end

-- Picks the player's interrupt for the current spec: first known line in the table,
-- resolved through its active override (talented variants). Player-owned data only.
function NS.DetectInterruptSpell()
	interruptSpellID = nil
	if not C_SpellBook_IsSpellInSpellBook or not INTERRUPT_SPELLS then
		return
	end

	local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player
	for i = 1, #INTERRUPT_SPELLS do
		local id = INTERRUPT_SPELLS[i]
		-- The API signature has varied across builds; try with the bank, then without.
		local known
		if bank ~= nil then
			local ok, res = NS.pcall(C_SpellBook_IsSpellInSpellBook, id, bank)
			known = ok and res
		end
		if known == nil then
			local ok, res = NS.pcall(C_SpellBook_IsSpellInSpellBook, id)
			known = ok and res
		end

		if known == true then
			local resolved = id
			if C_Spell_GetOverrideSpell then
				local ok, ov = NS.pcall(C_Spell_GetOverrideSpell, id, 0, false)
				if ok and ov and not (issecretvalue and issecretvalue(ov)) then
					resolved = ov
				end
			end
			interruptSpellID = resolved
			local f = EnsureInterruptFrame()
			if C_Spell_GetSpellTexture then
				f.icon:SetTexture(C_Spell_GetSpellTexture(resolved))
			end
			return
		end
	end
end

-- ---------------------------------------------------------------------
-- Enrage soothe overlay (DispelType 9 via GetAuraDispelTypeColor)
-- Separate frame pinned over the interrupt icon — not a child, because the
-- kick dims/hides with no cast while soothe must show for enrage alone.
-- Slot alphas are engine-secret; we never branch on "is enraged".
-- ---------------------------------------------------------------------

local function IsSpellInPlayerBook(spellID)
	if not spellID or not C_SpellBook_IsSpellInSpellBook then
		return false
	end
	local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player
	local known
	if bank ~= nil then
		local ok, res = NS.pcall(C_SpellBook_IsSpellInSpellBook, spellID, bank)
		known = ok and res
	end
	if known == nil then
		local ok, res = NS.pcall(C_SpellBook_IsSpellInSpellBook, spellID)
		known = ok and res
	end
	return known == true
end

local function ResolveSpellOverride(spellID)
	local resolved = spellID
	if C_Spell_GetOverrideSpell then
		local ok, ov = NS.pcall(C_Spell_GetOverrideSpell, spellID, 0, false)
		if ok and ov and not (issecretvalue and issecretvalue(ov)) then
			resolved = ov
		end
	end
	return resolved
end

-- Step curve: alpha 1 only at dispel type x=9 (Enrage). Built once.
local function GetSootheSelectorCurve()
	if sootheSelectorCurve ~= nil then
		return sootheSelectorCurve or nil
	end
	local cu = C_CurveUtil
	local stepType = Enum and Enum.LuaCurveType and Enum.LuaCurveType.Step
	if not (cu and cu.CreateColorCurve and stepType and CreateColor
		and C_UnitAuras and C_UnitAuras.GetAuraDispelTypeColor
		and C_UnitAuras.GetAuraDataByIndex) then
		sootheSelectorCurve = false
		return nil
	end
	local c = cu.CreateColorCurve()
	c:SetType(stepType)
	c:AddPoint(0, CreateColor(0, 0, 0, 0))
	c:AddPoint(9, CreateColor(1, 1, 1, 1)) -- Enrage
	c:AddPoint(10, CreateColor(0, 0, 0, 0))
	sootheSelectorCurve = c
	return c
end

local function SootheCueAvailable()
	return GetSootheSelectorCurve() ~= nil
end

-- First known soothe for this character (talent-gated entries need any requires ID).
function NS.DetectSootheSpell()
	sootheSpellID = nil
	if not SOOTHE_SPELLS then
		return
	end
	for i = 1, #SOOTHE_SPELLS do
		local entry = SOOTHE_SPELLS[i]
		local id = entry and entry.id
		if id and IsSpellInPlayerBook(id) then
			local gated = false
			local reqs = entry.requires
			if reqs then
				gated = true
				for j = 1, #reqs do
					if IsSpellInPlayerBook(reqs[j]) then
						gated = false
						break
					end
				end
			end
			if not gated then
				sootheSpellID = ResolveSpellOverride(id)
				return
			end
		end
	end
end

local function CompanionSlotNeedsInterruptChrome()
	return NS.db and (NS.db.interruptEnabled or NS.db.sootheEnabled)
end

local function HideSootheCue()
	if not sootheCue then
		return
	end
	if sootheCue.slots then
		for i = 1, SOOTHE_MAX_AURA_SLOTS do
			local slot = sootheCue.slots[i]
			if slot then
				slot:SetAlpha(0)
				SetGlowShown(slot, false)
			end
		end
	end
	sootheCue:Hide()
end

local function BuildSootheSlot(cue, sz)
	local slot = NS.CreateFrame("Frame", nil, cue)
	slot:SetAllPoints(cue)
	slot:EnableMouse(false)
	slot.isSootheGlow = true

	local icon = slot:CreateTexture(nil, "ARTWORK")
	icon:SetAllPoints(slot)
	slot.iconTexture = icon
	-- Same rounded mask ratio as BuildCompanionIcon (mask inset 64/45).
	if slot.CreateMaskTexture then
		local okMask = NS.pcall(function()
			local mask = slot:CreateMaskTexture()
			mask:SetAllPoints(icon)
			mask:SetAtlas("UI-HUD-ActionBar-IconFrame-Mask")
			mask:SetSize(sz * (64 / 45), sz * (64 / 45))
			icon:AddMaskTexture(mask)
			slot.IconMask = mask
		end)
		if not okMask then
			icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
		end
	end

	local border = slot:CreateTexture(nil, "OVERLAY")
	border:SetAtlas("UI-HUD-ActionBar-IconFrame")
	border:SetSize(sz * (46 / 45), sz)
	border:SetPoint("CENTER", slot, "CENTER", 0, 0)
	slot.Border = border

	local hkFrame = NS.CreateFrame("Frame", nil, slot)
	hkFrame:SetAllPoints(slot)
	hkFrame:SetFrameLevel(slot:GetFrameLevel() + 3)
	local hk = hkFrame:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
	hk:SetJustifyH("RIGHT")
	hk:SetPoint("TOPRIGHT", slot, "TOPRIGHT", -3, -3)
	slot.hotkeyText = hk

	-- Small clone of the enrage buff icon (texture sink; never read the ID).
	local auraSz = math_floor(sz * 0.7)
	local aura = NS.CreateFrame("Frame", nil, slot)
	aura:SetSize(auraSz, auraSz)
	aura:SetPoint("BOTTOM", slot, "TOP", 0, 2)
	local aicon = aura:CreateTexture(nil, "ARTWORK")
	aicon:SetAllPoints(aura)
	slot.auraIcon = aicon
	local aborder = aura:CreateTexture(nil, "OVERLAY")
	aborder:SetAtlas("UI-HUD-ActionBar-IconFrame")
	aborder:SetSize(auraSz * (46 / 45), auraSz)
	aborder:SetPoint("CENTER", aura, "CENTER", 0, 0)
	slot.auraClone = aura

	AttachProcGlow(slot)
	slot:SetAlpha(0)
	return slot
end

local function ApplySootheSpellChrome(cue)
	if not cue or not sootheSpellID then
		return
	end
	local iconID = C_Spell_GetSpellTexture and C_Spell_GetSpellTexture(sootheSpellID)
	local hotkey = ""
	if NS.db and NS.db.showKeybind and NS.GetKeyBindForSpellID then
		hotkey = NS.GetKeyBindForSpellID(sootheSpellID) or ""
	end
	for i = 1, SOOTHE_MAX_AURA_SLOTS do
		local slot = cue.slots[i]
		if slot then
			if iconID then
				slot.iconTexture:SetTexture(iconID)
			end
			if slot.hotkeyText then
				slot.hotkeyText:SetText(hotkey)
				slot.hotkeyText:SetShown(hotkey ~= "")
			end
		end
	end
end

local function EnsureSootheCue(anchor)
	if not anchor or not SootheCueAvailable() then
		return nil
	end
	if sootheCue then
		sootheCue:SetParent(anchor:GetParent())
		sootheCue:ClearAllPoints()
		sootheCue:SetAllPoints(anchor)
		local ok, lvl = NS.pcall(function()
			return anchor:GetFrameLevel()
		end)
		sootheCue:SetFrameLevel((ok and lvl or 0) + 16)
		ApplySootheSpellChrome(sootheCue)
		return sootheCue
	end

	local sz = (anchor.GetWidth and anchor:GetWidth()) or (NS.db and NS.db.buttonSize) or 40
	if not sz or sz <= 0 then
		sz = (NS.db and NS.db.buttonSize) or 40
	end
	local cue = NS.CreateFrame("Frame", nil, anchor:GetParent())
	cue:SetAllPoints(anchor)
	cue:SetFrameStrata(anchor:GetFrameStrata())
	cue:EnableMouse(false)
	local ok, lvl = NS.pcall(function()
		return anchor:GetFrameLevel()
	end)
	cue:SetFrameLevel((ok and lvl or 0) + 16)
	cue.slots = {}
	for i = 1, SOOTHE_MAX_AURA_SLOTS do
		cue.slots[i] = BuildSootheSlot(cue, sz)
	end
	-- Hidden cooldown host: drives soothe readiness without covering the kick.
	cue.cooldown = NS.CreateFrame("Cooldown", nil, cue, "CooldownFrameTemplate")
	cue.cooldown:Hide()
	cue:Hide()
	sootheCue = cue
	ApplySootheSpellChrome(cue)
	return cue
end

-- Active unit for soothe when interrupt isn't casting (auto falls back to target).
local function ActiveSootheUnit()
	local mode = (NS.db and NS.db.interruptUnit) or "target"
	if mode == "target" or mode == "focus" then
		return mode
	end
	-- Auto: prefer focus if it exists (same as interrupt at-rest preference).
	if UnitExists("focus") then
		return "focus"
	end
	return "target"
end

local function DriveSootheCue(unit)
	local cue = sootheCue
	if not cue or not cue.slots then
		return
	end
	local sel = GetSootheSelectorCurve()
	local gadbi = C_UnitAuras and C_UnitAuras.GetAuraDataByIndex
	local gadtc = C_UnitAuras and C_UnitAuras.GetAuraDispelTypeColor

	local readiness = sootheSpellID and RenderCooldownReadiness(cue.cooldown, sootheSpellID) or nil
	-- Probe host only — never leave a swipe over the kick icon.
	if cue.cooldown then
		cue.cooldown:Clear()
		cue.cooldown:Hide()
	end
	local onCd = readiness == false
	local live = sel and gadbi and gadtc and sootheSpellID and not onCd
		and unit and UnitExists(unit) and UnitCanAttack("player", unit)

	-- Range gate — IsSpellInRange returns are plain (SecretArguments only).
	if live and C_Spell_IsSpellInRange then
		local inRange = C_Spell_IsSpellInRange(sootheSpellID, unit)
		if inRange == false then
			live = false
		end
	end

	local anyAura = false
	for i = 1, SOOTHE_MAX_AURA_SLOTS do
		local slot = cue.slots[i]
		local a = live and gadbi(unit, i, "HELPFUL") or nil
		if a then
			anyAura = true
			NS.pcall(function()
				local c = gadtc(unit, a.auraInstanceID, sel)
				slot:SetAlpha(c.a) -- secret in combat; 1 iff DispelType 9
			end)
			-- Pass-through enrage buff icon (texture sink; never read).
			if slot.auraIcon and a.icon then
				slot.auraIcon:SetTexture(a.icon)
			end
		else
			slot:SetAlpha(0)
		end
	end

	-- Green glow on every slot; invisible slots stay alpha 0 so the OR is render-only.
	-- Fail-closed: confirmed ready only (same rule as kick / defensives).
	local wantGlow = live and readiness == true
	for i = 1, SOOTHE_MAX_AURA_SLOTS do
		SetGlowShown(cue.slots[i], wantGlow)
	end

	if anyAura or live then
		cue:Show()
	else
		cue:Show()
	end
end

function NS.UpdateSoothe()
	if not NS.db or not NS.db.sootheEnabled or not SootheCueAvailable() then
		HideSootheCue()
		return
	end

	if not sootheSpellID then
		NS.DetectSootheSpell()
	end
	if not sootheSpellID then
		HideSootheCue()
		return
	end

	-- Need the interrupt chrome as the layout anchor (shared footprint).
	local f = EnsureInterruptFrame()
	f:Show()
	local cue = EnsureSootheCue(f)
	if not cue then
		return
	end

	local unit = ActiveSootheUnit()
	-- When interrupt is also watching casts, prefer the same active cast unit so
	-- focus-kick M+ setups keep enrage and kick on one subject.
	if NS.db.interruptEnabled then
		unit = ActiveInterruptUnit()
	end
	DriveSootheCue(unit)
end

-- Routes the (possibly secret) notInterruptible flag to alpha without ever reading
-- it in a conditional. SetAlphaFromBoolean is the Blizzard-sanctioned secret sink;
-- fall back gracefully on older clients, and fail open if we somehow can't read it.
local function SetInterruptActiveAlpha(f, notInterruptible, activeAlpha)
	-- Secret flag: route it through the sanctioned sink (never branch on it). Fail
	-- open to "kickable" on clients without the method so we never hide a needed kick.
	-- Return nil because the glow is a Show/Hide decision, not a secret sink.
	if issecretvalue and issecretvalue(notInterruptible) then
		if f.SetAlphaFromBoolean then
			f:SetAlphaFromBoolean(notInterruptible, INTERRUPT_DIM, activeAlpha)
		else
			f:SetAlpha(activeAlpha)
		end
		return nil
	end

	-- Non-secret (including nil/false/true): safe to read directly.
	if notInterruptible then
		f:SetAlpha(INTERRUPT_DIM)
		return false
	else
		f:SetAlpha(activeAlpha)
		return true
	end
end

-- Returns tri-state cooldown readiness for the player's interrupt spell:
--   true  = confirmed off cooldown (ready to kick)
--   false = confirmed on cooldown  (can't kick)
--   nil   = unknown                (no bar slot, no API data)
-- Now that GetSpellCooldownDuration nil=ready / non-nil=on-CD is confirmed by
-- API docs (MayReturnNothing=true), RenderCooldownReadiness returns a proper
-- tri-state instead of always-nil for the off-bar path.
local function GetInterruptReadiness(f)
	return RenderCooldownReadiness(f.cooldown, interruptSpellID)
end

-- Resolves which unit the indicator reflects, per the interruptUnit setting.
--   "target"/"focus": that unit, always.
--   "auto": prefer a focus that's mid-cast, else a target that's mid-cast, else a
--           focus if one exists (so a focus-kicker still sees range/CD at rest),
--           else the target. This makes the single icon track whatever is actually
--           interruptible without the player having to pick.
ActiveInterruptUnit = function()
	local mode = (NS.db and NS.db.interruptUnit) or "target"
	if mode == "target" or mode == "focus" then
		return mode
	end
	if interruptCastMode.focus and UnitExists("focus") then
		return "focus"
	end
	if interruptCastMode.target and UnitExists("target") then
		return "target"
	end
	if UnitExists("focus") then
		return "focus"
	end
	return "target"
end

function NS.UpdateInterrupt()
	local wantSlot = CompanionSlotNeedsInterruptChrome()
	if not wantSlot then
		if interruptFrame then
			interruptFrame:Hide()
		end
		HideSootheCue()
		return
	end

	local f = EnsureInterruptFrame()
	f:Show()

	-- Soothe-only: still show the shared slot chrome (dimmed kick placeholder /
	-- empty until DetectInterrupt fills it), then drive the overlay.
	if NS.db.sootheEnabled and not NS.db.interruptEnabled then
		f:SetAlpha(INTERRUPT_DIM)
		f.cooldown:Clear()
		SetGlowShown(f, false)
		NS.UpdateSoothe()
		return
	end

	if not interruptSpellID then
		NS.DetectInterruptSpell()
	end

	local unit = ActiveInterruptUnit()
	local mode = interruptCastMode[unit]

	-- Nothing to kick: dim and clear.
	if not interruptSpellID or not mode or not UnitExists(unit) or not UnitCanAttack("player", unit) then
		f:SetAlpha(INTERRUPT_DIM)
		f.cooldown:Clear()
		SetGlowShown(f, false)
		NS.UpdateSoothe()
		return
	end

	-- Range gate — IsSpellInRange returns are plain (SecretArguments only).
	if C_Spell_IsSpellInRange then
		local inRange = C_Spell_IsSpellInRange(interruptSpellID, unit)
		if inRange == false then
			f:SetAlpha(INTERRUPT_DIM)
			f.cooldown:Clear()
			SetGlowShown(f, false)
			NS.UpdateSoothe()
			return
		end
	end

	-- Tri-state: true=confirmed ready, false=confirmed on-CD, nil=unknown.
	-- Using tri-state instead of the old boolean lets the glow require positive
	-- confirmation on BOTH conditions, eliminating false positives.
	local readiness = GetInterruptReadiness(f)
	local onCd = readiness == false  -- true only when we can confirm the CD is active
	local activeAlpha = onCd and INTERRUPT_ON_CD or INTERRUPT_READY

	local notInterruptible
	if mode == "channel" then
		notInterruptible = select(7, UnitChannelInfo(unit))
	else
		notInterruptible = select(8, UnitCastingInfo(unit))
	end

	local canKick = SetInterruptActiveAlpha(f, notInterruptible, activeAlpha)

	-- Glow only when BOTH conditions are positively confirmed (fail-closed):
	--   readiness == true : we KNOW the interrupt is off cooldown (not just "unknown")
	--   canKick == true   : we KNOW the target's cast IS interruptible (not secret/nil)
	-- Previously the glow used `not onCd and canKick ~= false` (fail-open): unknown
	-- cooldown (nil) counted as "ready" and secret notInterruptible (nil) counted as
	-- "interruptible", causing the glow to fire when the interrupt was on CD or the
	-- spell was immune. The strict == true check removes both false-positive paths.
	local wantGlow = false
	if NS.db.interruptGlow and readiness == true then
		if issecretvalue and issecretvalue(notInterruptible) then
			-- Secret interruptibility: drive glow visibility via the sanctioned sink
			-- (visible when cast IS interruptible) instead of fail-closed Show/Hide.
			wantGlow = true
		elseif canKick == true then
			wantGlow = true
		end
	end
	SetGlowShown(f, wantGlow)

	if wantGlow and issecretvalue and issecretvalue(notInterruptible) then
		local glowFrame = GetProcGlowFrame(f)
		if glowFrame and glowFrame.SetAlphaFromBoolean then
			glowFrame:SetAlphaFromBoolean(notInterruptible, 0, 1)
		end
	elseif wantGlow then
		local glowFrame = GetProcGlowFrame(f)
		if glowFrame then
			glowFrame:SetAlpha(1)
		end
	end

	-- Soothe overlay: same unit footprint; draws above kick when DispelType-9 is up.
	NS.UpdateSoothe()
end

-- True if this unit's cast events should drive the interrupt indicator under the
-- current interruptUnit setting (target / focus / auto = both). Cast events for the
-- non-watched unit are filtered out cheaply so a target cast can't drive a focus-only
-- indicator and vice-versa.
local function IsWatchedInterruptUnit(unit)
	local mode = (NS.db and NS.db.interruptUnit) or "target"
	if mode == "auto" then
		return unit == "target" or unit == "focus"
	end
	return unit == mode
end

-- Target/focus cast/channel tracking. The event *firing* is public even when its
-- payload is secret, so the per-unit mode flag is always safe to set here. The unit
-- arrives as the event's first arg (RegisterUnitEvent guarantees it's one we watch).
local function OnTargetCastStart(unit)
	if not IsWatchedInterruptUnit(unit) then
		return
	end
	interruptCastMode[unit] = "cast"
	NS.UpdateInterrupt()
end

local function OnTargetChannelStart(unit)
	if not IsWatchedInterruptUnit(unit) then
		return
	end
	interruptCastMode[unit] = "channel"
	NS.UpdateInterrupt()
end

local function OnTargetCastStop(unit)
	if unit ~= "target" and unit ~= "focus" then
		return
	end
	interruptCastMode[unit] = nil
	NS.UpdateInterrupt()
end

-- On a target/focus swap the in-progress cast won't re-fire its START event, so probe
-- once. Guarded: if the cast name is secret we can't read it, and just wait for the
-- next START event instead of risking a conditional on a secret value.
local function PollInterruptUnit(unit)
	interruptCastMode[unit] = nil
	if not UnitExists(unit) then
		return
	end
	local castName = UnitCastingInfo(unit)
	if not (issecretvalue and issecretvalue(castName)) then
		if castName then
			interruptCastMode[unit] = "cast"
			return
		end
	end
	local channelName = UnitChannelInfo(unit)
	if not (issecretvalue and issecretvalue(channelName)) then
		if channelName then
			interruptCastMode[unit] = "channel"
		end
	end
end

local function PollAllInterruptUnits()
	PollInterruptUnit("target")
	PollInterruptUnit("focus")
end

local INTERRUPT_TARGET_EVENTS = {
	"UNIT_SPELLCAST_START",
	"UNIT_SPELLCAST_STOP",
	"UNIT_SPELLCAST_CHANNEL_START",
	"UNIT_SPELLCAST_CHANNEL_STOP",
	"UNIT_SPELLCAST_INTERRUPTED",
}

-- Conditional event registration: cast events only while interrupt is enabled;
-- UNIT_AURA only while soothe is enabled. Shared interruptUnit watch mode.
-- Focus-changed is registered when either feature watches focus/auto.
function NS.UpdateInterruptRegistration()
	local interruptOn = NS.db and NS.db.interruptEnabled
	local sootheOn = NS.db and NS.db.sootheEnabled and SootheCueAvailable()
	local on = interruptOn or sootheOn
	local mode = (NS.db and NS.db.interruptUnit) or "target"
	local watchFocus = on and (mode == "focus" or mode == "auto")

	for i = 1, #INTERRUPT_TARGET_EVENTS do
		local ev = INTERRUPT_TARGET_EVENTS[i]
		if interruptOn then
			if mode == "focus" then
				addonFrame:RegisterUnitEvent(ev, "focus")
			elseif mode == "auto" then
				addonFrame:RegisterUnitEvent(ev, "target", "focus")
			else
				addonFrame:RegisterUnitEvent(ev, "target")
			end
		else
			if addonFrame.UnregisterUnitEvent then
				addonFrame:UnregisterUnitEvent(ev)
			else
				addonFrame:UnregisterEvent(ev)
			end
		end
	end

	-- Enrage auras: unit-scoped UNIT_AURA (never raid-wide).
	if sootheOn then
		if mode == "focus" then
			addonFrame:RegisterUnitEvent("UNIT_AURA", "focus")
		elseif mode == "auto" then
			addonFrame:RegisterUnitEvent("UNIT_AURA", "target", "focus")
		else
			addonFrame:RegisterUnitEvent("UNIT_AURA", "target")
		end
	else
		if addonFrame.UnregisterUnitEvent then
			addonFrame:UnregisterUnitEvent("UNIT_AURA")
		else
			addonFrame:UnregisterEvent("UNIT_AURA")
		end
		HideSootheCue()
	end

	if watchFocus then
		addonFrame:RegisterEvent("PLAYER_FOCUS_CHANGED")
	else
		addonFrame:UnregisterEvent("PLAYER_FOCUS_CHANGED")
	end

	if interruptOn then
		NS.DetectInterruptSpell()
		PollAllInterruptUnits()
	end
	if sootheOn then
		NS.DetectSootheSpell()
	end
	NS.UpdateInterrupt()
end

function NS.OnSootheUnitAura(unit)
	if not NS.db or not NS.db.sootheEnabled then
		return
	end
	if not IsWatchedInterruptUnit(unit) then
		return
	end
	NS.UpdateSoothe()
end

-- ---------------------------------------------------------------------
-- Layout + hooks
-- ---------------------------------------------------------------------

local function AnchorInterruptFrame()
	if not interruptFrame or not NS.db or not CompanionSlotNeedsInterruptChrome() or not frame then
		return
	end
	local size = NS.db.buttonSize or 40
	local iPos = NS.db.interruptPosition or "right"
	interruptFrame:ClearAllPoints()
	if iPos == "left" or iPos == "right" then
		local off = AllocateSide(iPos, size)
		if iPos == "left" then
			interruptFrame:SetPoint("RIGHT", frame, "LEFT", -off, 0)
		else
			interruptFrame:SetPoint("LEFT", frame, "RIGHT", off, 0)
		end
	elseif iPos == "above" then
		local off = AllocateSide("above", size)
		interruptFrame:SetPoint("BOTTOM", frame, "TOP", 0, off)
	else
		local off = AllocateSide("below", size)
		interruptFrame:SetPoint("TOP", frame, "BOTTOM", 0, -off)
	end
	-- Keep soothe cue locked to the interrupt footprint after moves/resizes.
	if sootheCue and NS.db.sootheEnabled then
		EnsureSootheCue(interruptFrame)
	end
end

-- Sizes the interrupt slot to the main button and keeps the soothe chrome in
-- sync (called from the layout pass, not per tick).
function NS.LayoutInterrupt()
	local size = NS.db.buttonSize or 80
	if CompanionSlotNeedsInterruptChrome() then
		local f = EnsureInterruptFrame()
		f:SetSize(size, size)
		LayoutCompanionCooldown(f, size)
		ApplyGlowStyle(f)
		ApplyCompanionCooldownNumbers(f)
		if NS.db.strata then
			f:SetFrameStrata(NS.db.strata)
		end
		if NS.db.sootheEnabled and sootheSpellID then
			EnsureSootheCue(f)
			ApplySootheSpellChrome(sootheCue)
		elseif sootheCue and not NS.db.sootheEnabled then
			HideSootheCue()
		end
	elseif interruptFrame then
		interruptFrame:Hide()
		HideSootheCue()
	end
end

-- Cooldown-event refresh (SPELL_UPDATE_COOLDOWN): only re-render when the slot
-- is actually on screen.
function NS.InterruptCooldownTick()
	if (NS.db.interruptEnabled or NS.db.sootheEnabled) and interruptFrame and interruptFrame:IsShown() then
		NS.UpdateInterrupt()
	end
end

NS.Companions.RegisterPrimary(AnchorInterruptFrame)
NS.Companions.RegisterSig(function()
	if not NS.db then
		return ""
	end
	return (NS.db.interruptEnabled and 1 or 0) .. ":" .. (NS.db.sootheEnabled and 1 or 0) .. ":" .. (NS.db.interruptPosition or "right")
end)

NS.Events.Register({
	-- Interrupt: cast/channel start/stop on watched units (RegisterUnitEvent
	-- filtering happens in NS.UpdateInterruptRegistration).
	UNIT_SPELLCAST_START = OnTargetCastStart,
	UNIT_SPELLCAST_CHANNEL_START = OnTargetChannelStart,
	UNIT_SPELLCAST_STOP = OnTargetCastStop,
	UNIT_SPELLCAST_CHANNEL_STOP = OnTargetCastStop,
	UNIT_SPELLCAST_INTERRUPTED = OnTargetCastStop,

	-- Soothe: enrage auras on the watched unit (registered only while enabled).
	UNIT_AURA = NS.OnSootheUnitAura,

	-- Target/focus swaps re-probe the in-progress cast (a swap never re-fires
	-- the START event) and refresh the indicator.
	PLAYER_TARGET_CHANGED = function()
		if NS.db and (NS.db.interruptEnabled or NS.db.sootheEnabled) then
			if NS.db.interruptEnabled then
				PollInterruptUnit("target")
			end
			NS.UpdateInterrupt()
		end
	end,
	PLAYER_FOCUS_CHANGED = function()
		if NS.db and (NS.db.interruptEnabled or NS.db.sootheEnabled) then
			if NS.db.interruptEnabled then
				PollInterruptUnit("focus")
			end
			NS.UpdateInterrupt()
		end
	end,
})
