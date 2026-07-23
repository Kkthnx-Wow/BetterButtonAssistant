local _, NS = ...

-- ---------------------------------------------------------------------
-- Update driver
--
-- One C_Timer.NewTicker polling loop for the whole addon (rate from the
-- Performance settings; faster in combat), plus two coalescers:
--   NS.Ticker.RequestUpdate()          -> full NS.UpdateNow() next frame
--   NS.Ticker.ScheduleCooldownRefresh() -> NS.UpdateCooldownsOnly() next timer tick
-- Event handlers call these instead of updating inline so a burst of events
-- collapses into a single refresh.
-- ---------------------------------------------------------------------

local Ticker = {}
NS.Ticker = Ticker

local function DesiredTickRate()
	local rate = NS.db.updateRate or 0.12
	if not NS.UnitAffectingCombat("player") then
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

-- The running ticker stays on NS.ticker / NS.tickerRate (Config.lua cancels
-- NS.ticker directly when the update-rate sliders change).
function Ticker.Stop()
	if NS.ticker then
		NS.ticker:Cancel()
		NS.ticker = nil
		NS.tickerRate = nil
	end
end

-- Starts/refreshes the ticker, restarting it only when the desired rate changed
-- (e.g. on entering/leaving combat) so we don't churn timers needlessly.
function Ticker.Start()
	local rate = DesiredTickRate()
	if NS.ticker then
		if NS.tickerRate == rate then
			return
		end
		NS.ticker:Cancel()
		NS.ticker = nil
	end

	NS.tickerRate = rate
	NS.ticker = NS.C_Timer_NewTicker(rate, function()
		NS.UpdateNow()
	end)
end

-- One-shot OnUpdate frame: several events can request an update in the same
-- frame; the actual NS.UpdateNow runs once on the next frame draw.
local updateDriver = NS.CreateFrame("Frame")
local pendingUpdate = false
updateDriver:Hide()
updateDriver:SetScript("OnUpdate", function(self)
	if pendingUpdate then
		pendingUpdate = false
		self:Hide()
		NS.UpdateNow()
	end
end)

function Ticker.RequestUpdate()
	if not NS.UpdateNow then
		return
	end
	pendingUpdate = true
	updateDriver:Show()
end

-- Cooldown-event coalescer (SPELL_UPDATE_COOLDOWN fires in bursts).
local cooldownRefreshPending = false
function Ticker.ScheduleCooldownRefresh()
	if cooldownRefreshPending then
		return
	end
	cooldownRefreshPending = true
	NS.C_Timer_After(0, function()
		cooldownRefreshPending = false
		NS.UpdateCooldownsOnly()
	end)
end
