--!nonstrict
-- Transparent spacer matching the logical width of the display notch.
-- With width = 0 it reads panel_geometry from /sys/class/drm and scales the
-- cutout width from panel pixels to the output's logical coordinates.
-- It also acts as the hover trigger for the dynamic island panel.

local currentWidth = -1
local lastDetectMs = -100000
local lastActiveMs = 0
local hoverStartedMs = nil
local notchHovered = false
local islandHovered = false
local islandOpen = false
local islandRequested = false
local forcedOpen = false

local PANEL_ID = "docbobo/notch-spacer:island"

local function nowMs()
	return noctalia.nowMs()
end

local function intConfig(key, fallback)
	local value = tonumber(noctalia.getConfig(key))
	if value == nil then
		return fallback
	end
	return math.floor(value + 0.5)
end

local function detectNotch()
	local override = intConfig("width", 0)

	local outputs = noctalia.outputs() or {}
	local byName = {}
	for _, output in ipairs(outputs) do
		if type(output) == "table" and type(output.name) == "string" then
			byName[output.name] = output
		end
	end

	local entries = noctalia.listDir("/sys/class/drm") or {}
	for _, entry in ipairs(entries) do
		local name = tostring(entry)
		local connector = name:match("^card%d%-(.+)$")
		if connector then
			local base = "/sys/class/drm/" .. name
			local geometry = noctalia.readFile(base .. "/panel_geometry")
			if type(geometry) == "string" then
				local panelWidth = tonumber(geometry:match("panel_width%s+(%d+)"))
				local cutoutWidth = tonumber(geometry:match("cutout%s+%-?%d+%s+%-?%d+%s+(%d+)"))
				local output = byName[connector]
				local logicalWidth = output and tonumber(output.width) or nil
				if panelWidth and cutoutWidth and cutoutWidth > 0 and logicalWidth and logicalWidth > 0 then
					local scale = logicalWidth / panelWidth
					local width = override > 0 and override or math.ceil(cutoutWidth * scale - 1e-6)
					return width
				end
			end
		end
	end
	return nil
end

local function findHostBarConfig()
	local bars = noctalia.getSetting and noctalia.getSetting("bar") or nil
	if type(bars) ~= "table" then
		return nil
	end

	local instanceName = nil
	local widgets = noctalia.getSetting and noctalia.getSetting("widget") or nil
	if type(widgets) == "table" then
		for name, cfg in pairs(widgets) do
			if type(cfg) == "table" and cfg.type == "docbobo/notch-spacer:notch" then
				instanceName = tostring(name)
				break
			end
		end
	end
	if instanceName == nil then
		instanceName = "notch"
	end

	local names = {}
	local seen = {}
	if type(bars.order) == "table" then
		for _, name in ipairs(bars.order) do
			local key = tostring(name)
			if not seen[key] then
				seen[key] = true
				table.insert(names, key)
			end
		end
	end
	for name, cfg in pairs(bars) do
		local key = tostring(name)
		if key ~= "order" and type(cfg) == "table" and not seen[key] then
			seen[key] = true
			table.insert(names, key)
		end
	end

	local function containsWidget(cfg, widgetName)
		for _, lane in ipairs({ "start", "center", "end" }) do
			local list = cfg[lane]
			if type(list) == "table" then
				for _, widget in ipairs(list) do
					if tostring(widget) == widgetName then
						return true
					end
				end
			end
		end
		return false
	end

	for _, name in ipairs(names) do
		local cfg = bars[name]
		if type(cfg) == "table" and containsWidget(cfg, instanceName) then
			return cfg
		end
	end
	if #names > 0 and type(bars[names[1]]) == "table" then
		return bars[names[1]]
	end
	return nil
end

local function barMargin()
	local source = tostring(noctalia.getConfig("margin_source") or "margin_ends")
	if source == "none" then
		return 0
	end
	if source == "custom" then
		return math.max(0, intConfig("margin", 0))
	end

	local bar = findHostBarConfig()
	local value = bar and bar[source] or nil
	if type(value) == "string" then
		local percent = tonumber(value:match("^(%-?[%d%.]+)%%$"))
		if percent ~= nil then
			local width = 0
			local outputName = barWidget.outputName and barWidget.outputName() or nil
			for _, output in ipairs(noctalia.outputs() or {}) do
				if outputName == nil or output.name == outputName then
					width = tonumber(output.width) or 0
					break
				end
			end
			value = width * percent / 100
		end
	end
	local margin = tonumber(value)
	if margin == nil then
		if source == "padding" then
			margin = 14
		elseif source == "widget_spacing" then
			margin = 6
		else
			margin = 0
		end
	end
	return math.max(0, math.floor(margin + 0.5))
end

local function renderTrigger()
	if currentWidth <= 0 then
		barWidget.setVisible(false)
		return
	end
	barWidget.setVisible(true)
	barWidget.render(ui.box({
		key = "notch-trigger-" .. tostring(currentWidth),
		width = currentWidth,
		height = math.max(8, intConfig("trigger_height", 40)),
		onHover = "onNotchHover",
	}))
end

local function showIsland()
	if islandOpen or islandRequested then
		return
	end
	islandRequested = true
	noctalia.togglePanel(PANEL_ID)
end

local function hideIsland()
	if not islandOpen and not islandRequested then
		return
	end
	islandRequested = true
	noctalia.togglePanel(PANEL_ID)
end

local function refreshGeometry()
	lastDetectMs = nowMs()
	local notchWidth = detectNotch() or 0
	local width = 0
	if notchWidth > 0 then
		width = notchWidth + 2 * barMargin()
	end
	if width ~= currentWidth then
		currentWidth = width
		renderTrigger()
		if currentWidth > 0 then
			noctalia.log("notch-spacer: " .. tostring(currentWidth) .. " logical px")
		else
			forcedOpen = false
			hideIsland()
		end
	end
end

function onNotchHover(state, _key)
	local now = nowMs()
	notchHovered = state == "true"
	lastActiveMs = now
	if notchHovered then
		if hoverStartedMs == nil then
			hoverStartedMs = now
		end
	else
		hoverStartedMs = nil
	end
end

noctalia.state.watch("island.hover", function(value)
	islandHovered = value == true
	lastActiveMs = nowMs()
end)

noctalia.state.watch("island.open", function(value)
	islandOpen = value == true
	islandRequested = false
	lastActiveMs = nowMs()
	if not islandOpen then
		islandHovered = false
	end
end)

function update()
	local now = nowMs()
	if now - lastDetectMs >= 2000 then
		refreshGeometry()
	end
	if currentWidth <= 0 then
		return
	end

	if notchHovered or islandHovered then
		lastActiveMs = now
	end

	if forcedOpen then
		if not islandOpen and not islandRequested then
			showIsland()
		end
		return
	end

	if notchHovered then
		if hoverStartedMs == nil then
			hoverStartedMs = now
		end
		if not islandOpen and not islandRequested and now - hoverStartedMs >= intConfig("open_delay_ms", 150) then
			showIsland()
		end
	else
		hoverStartedMs = nil
	end

	if islandOpen and not notchHovered and not islandHovered and now - lastActiveMs >= intConfig("close_delay_ms", 350) then
		hideIsland()
	end
end

function onIpc(event, _payload)
	if event == "show" or event == "open" then
		forcedOpen = true
		showIsland()
	elseif event == "hide" or event == "close" then
		forcedOpen = false
		hideIsland()
	elseif event == "toggle" then
		if forcedOpen or islandOpen or islandRequested then
			forcedOpen = false
			hideIsland()
		else
			forcedOpen = true
			showIsland()
		end
	end
end

noctalia.setUpdateInterval(50)
refreshGeometry()
