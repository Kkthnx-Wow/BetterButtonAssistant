local _, NS = ...

-- ---------------------------------------------------------------------
-- Target range readout
--
-- An estimated distance (yards) to the current target, drawn below the
-- button. The number comes from the item-distance module (Data/Range.lua);
-- the color reflects whether the target is in range of the spec's
-- spell-range list, falling back to the suggested spell's own range. Both
-- inputs are secret-safe (they return nil when they can't measure), so
-- this never branches on a secret value.
-- ---------------------------------------------------------------------

local string_format = string.format
local C_Spell_IsSpellInRange = NS.C_Spell_IsSpellInRange

-- Range readout display bounds. In retail nothing combat-relevant reaches past ~40yd
-- (the standard ability-range ceiling), so anything beyond is clamped to "40+ yd"
-- rather than printing a noisy, unactionable distance.
local RANGE_READOUT_CAP = 40

local rangeReadout
local lastRangeText
local lastMinR, lastMaxR
local lastRangeColor

local function UpdateRangeReadoutAnchor()
	if not rangeReadout then
		return
	end
	rangeReadout:ClearAllPoints()

	-- Use the chained below-side extent (whatever else stacked on "below").
	local belowUsed = NS.Companions.GetSideUsed("below")
	if belowUsed > 0 then
		rangeReadout:SetPoint("TOP", NS.frame, "BOTTOM", 0, -(belowUsed + 2))
	else
		rangeReadout:SetPoint("TOP", NS.frame, "BOTTOM", 0, -2)
	end
end

local function EnsureRangeReadout()
	if rangeReadout then
		return rangeReadout
	end
	rangeReadout = NS.frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	rangeReadout:SetPoint("TOP", NS.frame, "BOTTOM", 0, -2)
	rangeReadout:SetJustifyH("CENTER")
	rangeReadout:SetWordWrap(false)
	rangeReadout:Hide()
	-- Seat it under any existing below-side stack right away, later moves come from
	-- the relayout post hook.
	UpdateRangeReadoutAnchor()
	if NS.Range and NS.Range.Init then
		NS.Range.Init()
	end
	return rangeReadout
end

function NS.UpdateRangeReadout()
	if not NS.db or not NS.db.rangeReadoutEnabled then
		if rangeReadout then
			rangeReadout:Hide()
		end
		return
	end

	local t = EnsureRangeReadout()
	if NS.db.rangeReadoutCombatOnly and not NS.UnitAffectingCombat("player") then
		t:Hide()
		lastRangeText = nil
		return
	end

	local minR, maxR
	if NS.Range and NS.Range.GetTargetRange then
		minR, maxR = NS.Range.GetTargetRange()
	end
	if not minR then
		t:Hide()
		lastRangeText = nil
		return
	end

	-- Point-blank reads carry no useful distance, so don't show anything: this is the
	-- "0 yd" case (band collapses to zero, or an open-ended band whose floor is 0).
	if (maxR and maxR <= 0) or (not maxR and minR <= 0) then
		t:Hide()
		lastRangeText = nil
		return
	end

	-- Honest band: "n-m yd", "<m yd" for the melee bracket (lower bound 0), or "n+ yd"
	-- when the target is beyond our longest checker. Past the cap the exact distance is
	-- unactionable, so clamp to "<cap>+ yd". Only repaint when the text actually changes
	-- (the tick runs many times a second, the band rarely moves between reads).
	-- Only format and repaint when the band changes, this runs every tick.
	if minR ~= lastMinR or maxR ~= lastMaxR or not lastRangeText then
		lastMinR, lastMaxR = minR, maxR
		local text
		if minR >= RANGE_READOUT_CAP then
			text = string_format("%d+ yd", RANGE_READOUT_CAP)
		elseif not maxR then
			text = string_format("%d+ yd", minR)
		elseif minR <= 0 then
			text = string_format("<%d yd", maxR)
		else
			text = string_format("%d-%d yd", minR, maxR)
		end
		if text ~= lastRangeText then
			t:SetText(text)
			lastRangeText = text
		end
	end

	-- Color the readout in/out of range. Default source is the suggested spell's
	-- own range, a per-spec list (Advanced) overrides when filled in.
	-- IsSpellInRange returns are plain (SecretArguments only, Resources 12.0.7).
	local inRange = NS.IsTargetInSpecRange and NS.IsTargetInSpecRange()
	if inRange == nil then
		local b = NS.frame.button
		local sid = b and b.spellID
		if sid and C_Spell_IsSpellInRange then
			local r = C_Spell_IsSpellInRange(sid, "target")
			if r == true then
				inRange = true
			elseif r == false then
				inRange = false
			end
		end
	end

	-- Repaint the color only when the in/out/neutral state flips.
	local colorState = (inRange == true and "in") or (inRange == false and "out") or "neutral"
	if colorState ~= lastRangeColor then
		if colorState == "in" then
			local c = NS.db.colorInRange
			t:SetTextColor(c[1], c[2], c[3])
		elseif colorState == "out" then
			local c = NS.db.colorOutRange
			t:SetTextColor(c[1], c[2], c[3])
		else
			t:SetTextColor(1, 1, 1)
		end
		lastRangeColor = colorState
	end
	-- Anchoring is left to the companion relayout post hook below. The anchor only
	-- depends on the below-side stack, which changes only on a relayout, and
	-- re-anchoring every tick forced a layout pass for nothing.
	t:Show()
end

-- Layout pass (from settings, not per tick): create up front when enabled, scale
-- the font to the button, and give the text a stable centered box so a changing
-- band ("5-8"/"85-100"/"100+ yd") doesn't look like the readout is sliding around.
function NS.LayoutRangeReadout()
	if NS.db.rangeReadoutEnabled then
		EnsureRangeReadout()
	end
	if rangeReadout then
		local size = NS.db.buttonSize or 80
		local fontPath, _, fontFlags = rangeReadout:GetFont()
		rangeReadout:SetFont(fontPath, math.max(9, size * 0.34), fontFlags)
		rangeReadout:SetWidth(math.max(size * 2.4, 92))
	end
end

-- Re-anchor last (priority 90) so the
-- readout hangs below whatever else landed on the "below" side.
NS.Companions.RegisterPost(UpdateRangeReadoutAnchor, 90)
