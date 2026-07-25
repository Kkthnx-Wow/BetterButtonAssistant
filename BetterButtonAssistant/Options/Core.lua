local ADDON_NAME, NS = ...

-- ---------------------------------------------------------------------
-- Options: panel assembly
--
-- Builds the Blizzard Settings category, defines the shared control
-- builders (each control binds straight to NS.db[key]), hands them to the
-- per-page builders, registers the Advanced canvas, and owns the slash
-- commands. Every setting change also broadcasts BBA_PROFILE_CHANGED so
-- modules can re-read NS.db without a bespoke callback per control.
-- ---------------------------------------------------------------------

local O = NS.Options
local math_floor = NS.math_floor

-- Shared setting callbacks: the handful of refresh routines every control
-- re-runs on change, defined once so the registrations don't each carry an
-- identical closure. Guarded because some NS.* update functions load later.
local function cbNow()
	if NS.UpdateNow then
		NS.UpdateNow()
	end
end

local function cbLayout()
	if NS.UpdateLayout then
		NS.UpdateLayout()
	end
end

local function cbVisibility()
	if NS.UpdateVisibility then
		NS.UpdateVisibility()
	end
end

-- Update-rate sliders: drop the running ticker so UpdateVisibility restarts it at
-- the new rate.
local function cbRestartTicker()
	if NS.ticker then
		NS.ticker:Cancel()
		NS.ticker = nil
	end
	cbVisibility()
end

-- Slider label formatters (the "Right" value shown next to the slider).
local function fmtPx(v)
	return v .. "px"
end
local function fmtPt(v)
	return v .. "pt"
end
local function fmtPctRaw(v) -- the value is already a percent (0-100)
	return v .. "%"
end
local function fmtPct100(v) -- the value is a 0-1 fraction shown as a percent
	return math_floor(v * 100) .. "%"
end
local function fmtMs(v)
	return math_floor(v * 1000) .. "ms"
end
local function fmtNum(v)
	return tostring(v)
end
local function fmtYd(v)
	return v .. " yd"
end

StaticPopupDialogs["BETTERBUTTONASSISTANT_RESET_CONFIRM"] = {
	text = "Are you sure you want to reset all BetterButtonAssistant settings? This will reload your UI.",
	button1 = "Yes",
	button2 = "No",
	OnAccept = function()
		BetterButtonAssistantDB = {}
		ReloadUI()
	end,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
	preferredIndex = 3,
}

function NS.RegisterSettings()
	local category, layout = Settings.RegisterVerticalLayoutCategory(NS.ADDON_DISPLAY_NAME)
	NS.SettingsCategory = category

	local function AddSettingsButton(lyt, name, buttonText, onClick, tooltip)
		local init = rawget(_G, "CreateSettingsButtonInitializer")
		if lyt and init then
			lyt:AddInitializer(init(name, buttonText, onClick, tooltip, false))
		end
	end

	-- The "Right" label position shows the live value next to a slider.
	local labelRight = (MinimalSliderWithSteppersMixin and MinimalSliderWithSteppersMixin.Label and MinimalSliderWithSteppersMixin.Label.Right) or 2

	-- Registers a setting bound to NS.db[key]. Every change broadcasts
	-- BBA_PROFILE_CHANGED(key) after the control's own callback.
	local function Register(key, varType, name, default, callback)
		local setting = Settings.RegisterAddOnSetting(category, ADDON_NAME .. "_" .. key, key, NS.db, varType, name, default)
		setting:SetValueChangedCallback(function(...)
			if callback then
				callback(...)
			end
			NS.Fire("BBA_PROFILE_CHANGED", key)
		end)
		return setting
	end

	-- Boolean checkbox in one call.
	local function AddCheckbox(parent, key, name, default, tooltip, callback)
		local setting = Register(key, Settings.VarType.Boolean, name, default, callback)
		Settings.CreateCheckbox(parent, setting, tooltip)
		return setting
	end

	-- Numeric slider in one call (with optional value-label formatter).
	local function AddSlider(parent, key, name, default, minV, maxV, step, tooltip, callback, formatter)
		local setting = Register(key, Settings.VarType.Number, name, default, callback)
		local options = Settings.CreateSliderOptions(minV, maxV, step)
		if formatter then
			options:SetLabelFormatter(labelRight, formatter)
		end
		Settings.CreateSlider(parent, setting, options, tooltip)
		return setting
	end

	-- String dropdown in one call.
	local function AddDropdown(parent, key, name, default, optionsFn, tooltip, callback)
		local setting = Register(key, Settings.VarType.String, name, default, callback)
		Settings.CreateDropdown(parent, setting, optionsFn, tooltip)
		return setting
	end

	-- Section divider with a bold title (and a hover description) inside a vertical
	-- layout page. Guarded so a client missing the global degrades to an
	-- unsectioned (but working) page rather than erroring.
	local function AddSectionHeader(lyt, title, description)
		if lyt and CreateSettingsListSectionHeaderInitializer then
			lyt:AddInitializer(CreateSettingsListSectionHeaderInitializer(title, description))
		end
	end

	local ui = {
		category = category,
		layout = layout,
		Register = Register,
		AddCheckbox = AddCheckbox,
		AddSlider = AddSlider,
		AddDropdown = AddDropdown,
		AddSectionHeader = AddSectionHeader,
		AddSettingsButton = AddSettingsButton,
		cbNow = cbNow,
		cbLayout = cbLayout,
		cbVisibility = cbVisibility,
		cbRestartTicker = cbRestartTicker,
		fmtPx = fmtPx,
		fmtPt = fmtPt,
		fmtPctRaw = fmtPctRaw,
		fmtPct100 = fmtPct100,
		fmtMs = fmtMs,
		fmtNum = fmtNum,
		fmtYd = fmtYd,
	}

	O.BuildGeneral(ui)
	O.BuildCompanions(ui)
	O.RegisterAdvancedCanvas(category)

	Settings.RegisterAddOnCategory(category)
	NS.SettingsCategory = category
end

-- ---------------------------------------------------------------------
-- Slash commands
-- ---------------------------------------------------------------------
SLASH_BETTERBUTTONASSISTANT1 = "/betterbuttonassistant"
SLASH_BETTERBUTTONASSISTANT2 = "/bba"
SLASH_BETTERBUTTONASSISTANT3 = "/betterassistant"

SlashCmdList.BETTERBUTTONASSISTANT = function(msg)
	msg = msg and NS.string_lower(msg) or ""

	if msg == "toggle" then
		NS.db.enabled = not NS.db.enabled
		if NS.UpdateVisibility then
			NS.UpdateVisibility()
		end
		return
	end

	-- Open Settings Panel
	if Settings and Settings.OpenToCategory then
		Settings.OpenToCategory(NS.SettingsCategory:GetID())
	end
end
