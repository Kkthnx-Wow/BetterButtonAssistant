local _, NS = ...

-- ---------------------------------------------------------------------
-- Companion layout engine
--
-- Positions companion widget groups around the main button without any
-- feature knowing about the others. Sides ("left"/"right"/"above"/"below")
-- are allocated outward from the button: the first group on a side sits
-- next to the button, the next chains past it, so nothing overlaps.
--
-- Features plug in through a small registry (all optional):
--   Companions.RegisterPrimary(fn) , anchored FIRST (the interrupt slot);
--                                     fn allocates its own side space.
--   Companions.RegisterGroup(spec) , a stackable icon group. spec fields
--                                     (all functions, evaluated per pass):
--                                       frames() -> array|nil, enabled(),
--                                       size(), gap(), position()
--                                     Groups on the same side merge into one
--                                     centered stack in registration order.
--   Companions.RegisterPost(fn)    , anchored LAST (readouts);
--                                     may read GetSideUsed() for chaining.
--   Companions.RegisterSig(fn)     , extra layout-signature material, the
--                                     relayout only runs when the combined
--                                     signature changes (cheap per tick).
-- ---------------------------------------------------------------------

local Companions = {}
NS.Companions = Companions

local primaries = {}
local groups = {}
local posts = {}
local sigFns = {}

function Companions.RegisterPrimary(fn)
	primaries[#primaries + 1] = fn
end

function Companions.RegisterGroup(spec)
	groups[#groups + 1] = spec
end

-- Lower priority runs first (default 50). The range readout registers at 90 so
-- it always anchors after the other groups have consumed their side, regardless of the
-- order the modules load in.
function Companions.RegisterPost(fn, priority)
	posts[#posts + 1] = { fn = fn, priority = priority or 50, order = #posts }
	table.sort(posts, function(a, b)
		if a.priority ~= b.priority then
			return a.priority < b.priority
		end
		return a.order < b.order
	end)
end

function Companions.RegisterSig(fn)
	sigFns[#sigFns + 1] = fn
end

-- ---------------------------------------------------------------------
-- Side allocation
-- ---------------------------------------------------------------------

-- px consumed on each side of the button so far this pass.
local sideUsed = { left = 0, right = 0, above = 0, below = 0 }

local function ResetSideLayout()
	sideUsed.left = 0
	sideUsed.right = 0
	sideUsed.above = 0
	sideUsed.below = 0
end

-- Chained extent already consumed on a side (the range readout hangs below
-- whatever else is stacked there).
function Companions.GetSideUsed(side)
	return sideUsed[side] or 0
end

local function CompanionBaseGap()
	local size = (NS.db and NS.db.buttonSize) or 40
	local spacing = NS.db and NS.db.interruptSpacing
	if spacing == nil then
		spacing = math.max(2, size * 0.1)
	end
	return spacing
end

-- Returns the near-edge offset (px from the button) for a group occupying `extent`
-- on that axis, and advances the side counter so the next group chains outward.
function Companions.AllocateSide(side, extent)
	local gap = CompanionBaseGap()
	local used = sideUsed[side] or 0
	local start = used == 0 and gap or (used + gap)
	sideUsed[side] = start + extent
	return start
end

-- ---------------------------------------------------------------------
-- Stack positioning
-- ---------------------------------------------------------------------

-- Positions a list of {f, size, gap} records as a centered stack on one side of
-- the main button. Vertical stack (left/right) centered on the button's Y
-- midpoint, horizontal row (above/below) centered on its X midpoint.
local function PositionCompanionGroup(items, position)
	if #items == 0 then return end
	local frame = NS.frame
	local btnSize = (NS.db and NS.db.buttonSize) or 40

	if position == "left" or position == "right" then
		local totalH = 0
		local colW = 0
		for i = 1, #items do
			totalH = totalH + items[i].size
			if i > 1 then totalH = totalH + items[i].gap end
			if items[i].size > colW then colW = items[i].size end
		end
		local off = Companions.AllocateSide(position, colW)
		local y = totalH / 2 - btnSize / 2
		for i = 1, #items do
			items[i].f:ClearAllPoints()
			if position == "left" then
				items[i].f:SetPoint("TOPRIGHT", frame, "TOPLEFT", -off, y)
			else
				items[i].f:SetPoint("TOPLEFT", frame, "TOPRIGHT", off, y)
			end
			local nextGap = (i < #items) and items[i + 1].gap or 0
			y = y - items[i].size - nextGap
		end

	else
		local totalW = 0
		local rowH = 0
		for i = 1, #items do
			totalW = totalW + items[i].size
			if i > 1 then totalW = totalW + items[i].gap end
			if items[i].size > rowH then rowH = items[i].size end
		end
		local off = Companions.AllocateSide(position, rowH)
		local x = (btnSize - totalW) / 2
		for i = 1, #items do
			items[i].f:ClearAllPoints()
			if position == "above" then
				items[i].f:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", x, off)
			else
				items[i].f:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", x, -off)
			end
			local nextGap = (i < #items) and items[i + 1].gap or 0
			x = x + items[i].size + nextGap
		end
	end
end

-- Collect every registered group's shown frames into per-side buckets, then lay
-- each side out as one centered stack (registration order = stack order).
local STACK_SIDES = { "left", "right", "above", "below" }
local function ReanchorStacks()
	local buckets = { left = {}, right = {}, above = {}, below = {} }
	for g = 1, #groups do
		local spec = groups[g]
		local frames = spec.frames()
		if frames and spec.enabled() then
			local size = spec.size()
			local gap = spec.gap()
			local bucket = buckets[spec.position()] or buckets.left
			for i = 1, #frames do
				if frames[i]:IsShown() then
					bucket[#bucket + 1] = { f = frames[i], size = size, gap = gap }
				end
			end
		end
	end

	for i = 1, #STACK_SIDES do
		local side = STACK_SIDES[i]
		if #buckets[side] > 0 then
			PositionCompanionGroup(buckets[side], side)
		end
	end
end

-- ---------------------------------------------------------------------
-- Relayout driver + signature
-- ---------------------------------------------------------------------

-- The signature captures everything that can move an anchor: global bits here,
-- per-feature bits from the registered sig fns (shown-frame counts, positions,
-- sizes). Comparing it per tick keeps the actual relayout off the hot path.
-- Kept as two flat value arrays compared in place, so the per-tick check
-- allocates nothing (it used to build a format string and a concat every tick).
local sigCur, sigPrev = {}, {}
local sigCount, sigPrevCount = 0, -1

local function PushSig(v)
	sigCount = sigCount + 1
	sigCur[sigCount] = v
end

-- Fills sigCur. Returns true when it differs from the last accepted signature.
local function LayoutSigChanged()
	sigCount = 0
	if NS.frame and NS.db then
		PushSig(NS.db.buttonSize or 80)
		for g = 1, #groups do
			local spec = groups[g]
			local shown = 0
			local frames = spec.frames()
			if frames and spec.enabled() then
				for i = 1, #frames do
					if frames[i]:IsShown() then
						shown = shown + 1
					end
				end
			end
			PushSig(shown)
			PushSig(spec.position())
			PushSig(spec.size())
			PushSig(spec.gap())
		end
		for i = 1, #sigFns do
			PushSig(sigFns[i]())
		end
	end
	if sigCount ~= sigPrevCount then
		return true
	end
	for i = 1, sigCount do
		if sigCur[i] ~= sigPrev[i] then
			return true
		end
	end
	return false
end

function Companions.InvalidateLayout()
	sigPrevCount = -1
end
-- Legacy name used by Config.lua and the feature code.
NS.InvalidateCompanionLayout = Companions.InvalidateLayout

function NS.RelayoutCompanionAnchors()
	if not NS.frame then
		return
	end
	ResetSideLayout()
	for i = 1, #primaries do
		primaries[i]()
	end
	ReanchorStacks()
	for i = 1, #posts do
		posts[i].fn()
	end
end

function NS.RelayoutCompanionAnchorsIfNeeded()
	if not LayoutSigChanged() then
		return
	end
	-- Accept the new signature: swap buffers so the next tick compares against it.
	sigCur, sigPrev = sigPrev, sigCur
	sigPrevCount = sigCount
	NS.RelayoutCompanionAnchors()
end

-- Full layout pass (settings/spec changes, not per tick): every feature sizes
-- its own widgets, then everything is re-anchored. Each pass is nil-guarded so
-- a feature file can be removed without touching this list.
local LAYOUT_PASSES = {
	"LayoutInterrupt",
	"LayoutNameplateCounter",
	"LayoutRangeReadout",
	"DefensiveLayoutPass",
	"GapCloserLayoutPass",
}

function NS.LayoutCompanions()
	for i = 1, #LAYOUT_PASSES do
		local fn = NS[LAYOUT_PASSES[i]]
		if fn then
			fn()
		end
	end
	NS.RelayoutCompanionAnchors()
end
