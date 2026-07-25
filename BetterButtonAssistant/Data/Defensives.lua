local _, NS = ...

-- ---------------------------------------------------------------------
-- Built-in defensive spell lists
--
-- A sensible starting set of defensive cooldowns per class, so the
-- Defensives tracker works out of the box with nothing to configure.
-- Keys are the class token ("WARRIOR") for the shared list, plus optional
-- "CLASS_specIndex" overrides where a spec's toolkit differs enough to
-- matter (mostly tanks). Order is priority, first entry shown first.
--
-- Every list is filtered through IsSpellKnown at runtime, so talent-gated
-- entries just drop out for anyone who has not picked them up. That lets
-- one list cover a whole class without checking talents here.
--
-- A player can still override any spec with their own list in Advanced.
-- When that override is set it wins, otherwise these defaults are used.
-- ---------------------------------------------------------------------

local UnitClass = NS.UnitClass
local GetSpecialization = NS.GetSpecialization
local IsSpellKnown = NS.IsSpellKnown
local IsPlayerSpell = NS.IsPlayerSpell
local C_SpellBook_IsSpellInSpellBook = NS.C_SpellBook_IsSpellInSpellBook

-- Whether the player actually has a spell. IsSpellKnown by itself misses many
-- talent-granted actives, so we layer IsPlayerSpell and the spellbook on top,
-- with a choice-node guard so unpicked talent options do not slip through.
local function IsAvailable(id)
	if IsSpellKnown then
		local ok, known = NS.pcall(IsSpellKnown, id)
		if ok and known then
			return true
		end
		-- Second arg true also covers pet spells and a few extra cases.
		local ok2, known2 = NS.pcall(IsSpellKnown, id, true)
		if ok2 and known2 then
			return true
		end
	end
	if IsPlayerSpell then
		local ok, known = NS.pcall(IsPlayerSpell, id)
		if ok and known then
			return true
		end
	end
	if C_SpellBook_IsSpellInSpellBook then
		local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player
		if bank then
			local ok, inBook = NS.pcall(C_SpellBook_IsSpellInSpellBook, id, bank)
			if ok and inBook then
				-- The spellbook returns true for every option in a talent choice row,
				-- even the ones you did not pick. If both authoritative checks said no,
				-- treat it as an unpicked talent and reject.
				local knownNo = IsSpellKnown and not IsSpellKnown(id)
				local playerNo = not (IsPlayerSpell and IsPlayerSpell(id))
				if knownNo and playerNo then
					return false
				end
				return true
			end
		end
	end
	return false
end

-- Spell IDs are the standard live values any defensive tracker keys off.
NS.CLASS_DEFENSIVE_DEFAULTS = {
	-- Death Knight
	DEATHKNIGHT   = { 48707, 48792, 49028, 55233, 51052 }, -- Anti-Magic Shell, Icebound Fortitude, Dancing Rune Weapon, Vampiric Blood, Anti-Magic Zone
	DEATHKNIGHT_1 = { 55233, 48707, 194679, 48792, 49028 }, -- Blood: Vampiric Blood, AMS, Rune Tap, IBF, Dancing Rune Weapon

	-- Demon Hunter
	DEMONHUNTER   = { 198589, 196555, 196718 },            -- Havoc: Blur, Netherwalk, Darkness
	DEMONHUNTER_2 = { 203720, 204021, 187827, 198589 },    -- Vengeance: Demon Spikes, Fiery Brand, Metamorphosis, Blur

	-- Druid
	DRUID         = { 108238, 61336, 22812, 22842 },       -- Renewal, Survival Instincts, Barkskin, Frenzied Regeneration
	DRUID_3       = { 22842, 192081, 61336, 22812, 200851 }, -- Guardian: Frenzied Regen, Ironfur, Survival Instincts, Barkskin, Rage of the Sleeper

	-- Evoker
	EVOKER        = { 363916, 374348, 360995, 370960 },    -- Obsidian Scales, Renewing Blaze, Verdant Embrace, Emerald Communion

	-- Hunter
	HUNTER        = { 264735, 186265, 109304, 388035 },    -- Survival of the Fittest, Aspect of the Turtle, Exhilaration, Fortitude of the Bear

	-- Mage
	MAGE          = { 45438, 342245, 235450, 11426 },      -- Ice Block, Alter Time, Prismatic Barrier, Ice Barrier

	-- Monk
	MONK          = { 122278, 122783, 115203 },            -- Dampen Harm, Diffuse Magic, Fortifying Brew
	MONK_1        = { 115203, 322507, 119582, 122278, 122783 }, -- Brewmaster: Fortifying Brew, Celestial Brew, Purifying Brew, Dampen Harm, Diffuse Magic

	-- Paladin
	PALADIN       = { 642, 498, 184662, 633 },             -- Divine Shield, Divine Protection, Shield of Vengeance, Lay on Hands
	PALADIN_2     = { 31850, 86659, 642, 633, 184662 },    -- Protection: Ardent Defender, Guardian of Ancient Kings, Divine Shield, Lay on Hands, Shield of Vengeance

	-- Priest
	PRIEST        = { 19236, 47585, 586 },                 -- Desperate Prayer, Dispersion, Fade
	PRIEST_3      = { 19236, 47585, 586 },                 -- Shadow: same core toolkit

	-- Rogue
	ROGUE         = { 31224, 5277, 1966, 185311 },         -- Cloak of Shadows, Evasion, Feint, Crimson Vial

	-- Shaman
	SHAMAN        = { 108271, 198103, 8004 },              -- Astral Shift, Earth Elemental, Healing Surge

	-- Warlock
	WARLOCK       = { 104773, 108416, 212295 },            -- Unending Resolve, Dark Pact, Nether Ward

	-- Warrior
	WARRIOR       = { 118038, 184364, 97462, 23920 },      -- Die by the Sword, Enraged Regeneration, Rallying Cry, Spell Reflection
	WARRIOR_3     = { 871, 12975, 190456, 97462, 23920 },  -- Protection: Shield Wall, Last Stand, Ignore Pain, Rallying Cry, Spell Reflection
}

-- Returns the built-in defensive list for the current spec, gated to spells
-- the player actually knows. Prefers a spec override ("WARRIOR_3") over the
-- class list ("WARRIOR"). Returns an empty table when nothing matches.
function NS.ResolveDefaultDefensives()
	if not UnitClass then
		return {}
	end
	local _, classToken = UnitClass("player")
	if not classToken then
		return {}
	end

	local defaults = NS.CLASS_DEFENSIVE_DEFAULTS
	local specIndex = GetSpecialization and GetSpecialization()
	local base = (specIndex and defaults[classToken .. "_" .. specIndex]) or defaults[classToken]
	if not base then
		return {}
	end

	local out = {}
	for i = 1, #base do
		local id = base[i]
		if IsAvailable(id) then
			out[#out + 1] = id
		end
	end
	return out
end
