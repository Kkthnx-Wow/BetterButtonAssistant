local _, NS = ...

-- ---------------------------------------------------------------------
-- Update driver
--
-- One C_Timer.NewTicker polling loop for the whole addon (rate from the
-- Performance settings, faster in combat), plus a next-frame coalescer:
--   NS.Ticker.RequestUpdate()           -> full NS.UpdateNow() next frame
--   NS.Ticker.ScheduleCooldownRefresh() -> NS.UpdateCooldownsOnly() next frame
-- Event handlers call these instead of updating inline so a burst of events
-- collapses into a single refresh. The coalescer frame is hidden whenever
-- nothing is pending, so it costs nothing between bursts.
--
-- Why a poll at all: the suggestion itself is event driven (AssistedCombatManager
-- callbacks, cooldown and cast events), but range and usability coloring, the
-- range readout and the gap closer depend on distance to the target, which has
-- no event. The poll runs only while the button is shown (UpdateVisibility).
-- ---------------------------------------------------------------------

local Ticker = {}
NS.Ticker = Ticker

local ticker
local tickerRate

local function DesiredTickRate()
	local rate = NS.db.updateRate or 0.12
	if not NS.UnitAffectingCombat("player") then
		-- Out of combat the slower of the two rates wins.
		local ooc = NS.db.updateRateOOC or 0.25
		if ooc > rate then
			rate = ooc
		end
	end
	if rate < 0.05 then
		rate = 0.05
	end
	return rate
end

local function OnTick()
	NS.UpdateNow()
end

function Ticker.Stop()
	if ticker then
		ticker:Cancel()
		ticker = nil
		tickerRate = nil
	end
end

-- Starts/refreshes the ticker, restarting it only when the desired rate changed
-- (e.g. on entering/leaving combat) so we don't churn timers needlessly.
function Ticker.Start()
	local rate = DesiredTickRate()
	if ticker then
		if tickerRate == rate then
			return
		end
		ticker:Cancel()
	end
	tickerRate = rate
	ticker = NS.C_Timer_NewTicker(rate, OnTick)
end

-- One-shot OnUpdate frame: several events can request work in the same frame,
-- the work runs once on the next frame and the frame hides itself again.
local updateDriver = NS.CreateFrame("Frame")
local pendingUpdate = false
local pendingCooldowns = false
updateDriver:Hide()
updateDriver:SetScript("OnUpdate", function(self)
	self:Hide()
	local full, cooldowns = pendingUpdate, pendingCooldowns
	pendingUpdate, pendingCooldowns = false, false
	if full then
		-- A full update renders the swipes too.
		NS.UpdateNow()
	elseif cooldowns then
		NS.UpdateCooldownsOnly()
	end
end)

function Ticker.RequestUpdate()
	pendingUpdate = true
	updateDriver:Show()
end

-- SPELL_UPDATE_COOLDOWN / ACTIONBAR_UPDATE_COOLDOWN fire in bursts.
function Ticker.ScheduleCooldownRefresh()
	pendingCooldowns = true
	updateDriver:Show()
end
