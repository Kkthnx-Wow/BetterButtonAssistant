local ADDON_NAME, NS = ...

-- ---------------------------------------------------------------------
-- Options: panel assembly
--
-- Builds the Blizzard Settings category, defines the shared control
-- builders (each control binds straight to NS.db[key]), hands them to the
-- per-page builders, registers the Advanced canvas, and owns the slash
-- commands.
-- ---------------------------------------------------------------------

local O = NS.Options
local math_floor = NS.math_floor

-- Builds a setting callback that runs the named NS refresh functions in order.
-- Names are resolved when the setting changes, so a function defined in a file
-- that loads after this one still works.
local function Run(...)
	local names = { ... }
	return function()
		for i = 1, #names do
			NS[names[i]]()
		end
	end
end

-- The refresh routines most controls re-run on change.
local cbNow = Run("UpdateNow")
local cbLayout = Run("UpdateLayout")
local cbVisibility = Run("UpdateVisibility")

-- Update-rate sliders: stop the running ticker so UpdateVisibility restarts it at
-- the new rate.
local function cbRestartTicker()
	NS.Ticker.Stop()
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

	-- Registers a setting bound to NS.db[key]. The default always comes from
	-- NS.defaults, so the panel's "reset to default" can never drift from the
	-- value a fresh install gets. The setting object is kept in NS.SettingsByKey
	-- so code outside the panel (the /bba toggle) can change a value through it
	-- and the open panel stays in sync.
	NS.SettingsByKey = {}
	local function Register(key, varType, name, callback)
		local default = NS.defaults[key]
		assert(default ~= nil, "BetterButtonAssistant: no default for setting " .. key)
		local setting = Settings.RegisterAddOnSetting(category, ADDON_NAME .. "_" .. key, key, NS.db, varType, name, default)
		if callback then
			setting:SetValueChangedCallback(callback)
		end
		NS.SettingsByKey[key] = setting
		return setting
	end

	-- Boolean checkbox in one call.
	local function AddCheckbox(parent, key, name, tooltip, callback)
		local setting = Register(key, Settings.VarType.Boolean, name, callback)
		Settings.CreateCheckbox(parent, setting, tooltip)
		return setting
	end

	-- Numeric slider in one call (with optional value-label formatter).
	local function AddSlider(parent, key, name, minV, maxV, step, tooltip, callback, formatter)
		local setting = Register(key, Settings.VarType.Number, name, callback)
		local options = Settings.CreateSliderOptions(minV, maxV, step)
		if formatter then
			options:SetLabelFormatter(labelRight, formatter)
		end
		Settings.CreateSlider(parent, setting, options, tooltip)
		return setting
	end

	-- String dropdown in one call.
	local function AddDropdown(parent, key, name, optionsFn, tooltip, callback)
		local setting = Register(key, Settings.VarType.String, name, callback)
		Settings.CreateDropdown(parent, setting, optionsFn, tooltip)
		return setting
	end

	-- Dropdown option builder from a flat { value, label, value, label, ... } list.
	local function Choices(...)
		local pairsList = { ... }
		return function()
			local c = Settings.CreateControlTextContainer()
			for i = 1, #pairsList, 2 do
				c:Add(pairsList[i], pairsList[i + 1])
			end
			return c:GetData()
		end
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
		Choices = Choices,
		Run = Run,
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
end

-- ---------------------------------------------------------------------
-- Slash commands
-- ---------------------------------------------------------------------
SLASH_BETTERBUTTONASSISTANT1 = "/betterbuttonassistant"
SLASH_BETTERBUTTONASSISTANT2 = "/bba"
SLASH_BETTERBUTTONASSISTANT3 = "/betterassistant"

SlashCmdList.BETTERBUTTONASSISTANT = function(msg)
	msg = NS.string_lower(strtrim(msg or ""))

	if msg == "toggle" then
		-- Through the setting object so its callback runs and the panel stays in sync.
		local setting = NS.SettingsByKey and NS.SettingsByKey.enabled
		if setting then
			setting:SetValue(not setting:GetValue())
		end
		return
	end

	-- Open Settings Panel
	if Settings and Settings.OpenToCategory and NS.SettingsCategory then
		Settings.OpenToCategory(NS.SettingsCategory:GetID())
	end
end
