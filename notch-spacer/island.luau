--!nonstrict
-- Dynamic-island panel shown when the cursor enters the notch trigger above.
-- Renders clock/date, CPU/RAM/battery chips and media controls inside
-- Noctalia's native panel shell (attached concave corners or floating).

local player = nil
local stats = nil
local battery = nil
local artPath = nil
local artPending = {}
local artFailed = {}
local onArtReady = nil
local hoveredKeys = {}
local lastHoverPublished = nil
local isOpen = false

local function trim(value)
	if type(value) ~= "string" then
		return ""
	end
	return value:match("^%s*(.-)%s*$") or ""
end

local function readBattery()
	local entries = noctalia.listDir("/sys/class/power_supply") or {}
	for _, entry in ipairs(entries) do
		local base = "/sys/class/power_supply/" .. tostring(entry)
		if trim(noctalia.readFile(base .. "/type")) == "Battery" then
			local capacity = tonumber(trim(noctalia.readFile(base .. "/capacity")))
			local status = trim(noctalia.readFile(base .. "/status"))
			if capacity ~= nil then
				return { percent = capacity, status = status }
			end
		end
	end
	return nil
end

local function hashUrl(url)
	local hash = 2166136261
	for i = 1, #url do
		hash = (hash * 31 + url:byte(i)) % 4294967296
	end
	return string.format("%08x", hash)
end

local function decodeFileUrl(url)
	local rest = url:sub(8)
	if rest:sub(1,9) == "localhost" then
		rest = rest:sub(10)
	elseif rest:sub(1,2) == "//" then
		rest = rest:sub(2)
	end
	if noctalia.string and noctalia.string.urlDecode then
		return noctalia.string.urlDecode(rest)
	end
	return rest
end

local function resolveArt()
	if player == nil then
		return nil
	end
	local url = trim(player.artUrl or "")
	if url == "" then
		return nil
	end

	if url:sub(1, 7) == "file://" then
		local path = decodeFileUrl(url)
		if path ~= "" and noctalia.fileExists(path) then
			return path
		end
		return nil
	end

	if url:sub(1, 1) == "/" then
		if noctalia.fileExists(url) then
			return url
		end
		return nil
	end

	if url:sub(1, 7) == "http://" or url:sub(1, 8) == "https://" then
		local dir = noctalia.pluginDataDir and noctalia.pluginDataDir() or nil
		if dir == nil then
			return nil
		end
		local cleaned = url:gsub("[?#].*$", "")
		local ext = cleaned:match("%.([%w]+)$")
		ext = ext and ext:lower() or "img"
		if not ext:match("^[%w]+$") or #ext > 5 then
			ext = "img"
		end
		local dest = dir .. "/art-" .. hashUrl(url) .. "." .. ext
		if noctalia.fileExists(dest) then
			return dest
		end
		if artPending[url] or artFailed[url] then
			return nil
		end
		if not (noctalia.download and noctalia.fileExists) then
			artFailed[url] = true
			return nil
		end
		artPending[url] = true
		local accepted = noctalia.download(url, dest, function(ok)
			artPending[url] = nil
			if ok and noctalia.fileExists(dest) then
				if onArtReady ~= nil then
					onArtReady()
				end
			else
				artFailed[url] = true
			end
		end)
		if not accepted then
			artPending[url] = nil
			artFailed[url] = true
		end
		return nil
	end
	return nil
end

local function refreshData()
	player = noctalia.mediaPlayer and noctalia.mediaPlayer() or nil
	stats = noctalia.systemStats and noctalia.systemStats() or nil
	battery = readBattery()
	artPath = resolveArt()
end

local function chip(glyph, text)
	return ui.row({ gap = 4, align = "center" }, {
		ui.glyph({ name = glyph, size = 14, color = "primary" }),
		ui.label({ text = text, fontSize = 11, color = "on_surface_variant" }),
	})
end

local function buildStatusChips()
	local chips = {}
	if stats ~= nil then
		if stats.cpu ~= nil and stats.cpu.usagePercent ~= nil then
			table.insert(chips, chip("cpu", tostring(math.floor(stats.cpu.usagePercent + 0.5)) .. "%"))
		end
		if stats.ram ~= nil and stats.ram.usagePercent ~= nil then
			table.insert(chips, chip("device-desktop", tostring(math.floor(stats.ram.usagePercent + 0.5)) .. "%"))
		end
	end
	if battery ~= nil then
		table.insert(chips, chip("battery", tostring(math.floor(battery.percent + 0.5)) .. "%"))
	end
	return chips
end

local function buildMediaRow()
	if player ~= nil and type(player.title) == "string" and player.title ~= "" then
		local playing = player.status == "Playing"
		local artist = ""
		if type(player.artists) == "table" and #player.artists > 0 then
			artist = table.concat(player.artists, ", ")
		elseif type(player.identity) == "string" then
			artist = player.identity
		end

		local metaChildren = {
			ui.label({
				text = player.title,
				fontSize = 13,
				fontWeight = "bold",
				color = "on_surface",
				maxLines = 1,
			}),
		}
		if artist ~= "" then
			table.insert(metaChildren, ui.label({
				text = artist,
				fontSize = 11,
				color = "on_surface_variant",
				maxLines = 1,
			}))
		end

		local artNode
		if artPath ~= nil and artPath ~= "" then
			local info = noctalia.fileInfo and noctalia.fileInfo(artPath) or nil
			local version = info ~= nil and tostring(info.mtime) or "0"
			artNode = ui.image({
				key = "media-art:" .. artPath .. ":" .. version,
				path = artPath,
				width = 40,
				height = 40,
				radius = 10,
				fit = "cover",
			})
		else
			artNode = ui.column({
				key = "media-art-placeholder",
				width = 40,
				height = 40,
				radius = 10,
				fill = "surface_container_high",
				align = "center",
				justify = "center",
			}, {
				ui.glyph({ name = "music", size = 18, color = "on_surface_variant" }),
			})
		end

		return ui.row({ gap = 10, align = "center" }, {
			artNode,
			ui.column({ gap = 0, flexGrow = 1 }, metaChildren),
			ui.row({ gap = 2, align = "center" }, {
				ui.button({
					key = "media-prev",
					glyph = "player-track-prev",
					variant = "ghost",
					controlSize = "sm",
					tooltip = "Previous",
					onClick = "mediaPrevious",
					onHover = "onIslandHover",
				}),
				ui.button({
					key = "media-play",
					glyph = playing and "player-pause" or "player-play",
					variant = "ghost",
					controlSize = "sm",
					tooltip = playing and "Pause" or "Play",
					onClick = "mediaPlayPause",
					onHover = "onIslandHover",
				}),
				ui.button({
					key = "media-next",
					glyph = "player-track-next",
					variant = "ghost",
					controlSize = "sm",
					tooltip = "Next",
					onClick = "mediaNext",
					onHover = "onIslandHover",
				}),
			}),
		})
	end

	return ui.row({ gap = 8, align = "center" }, {
		ui.glyph({ name = "music", size = 16, color = "on_surface_variant" }),
		ui.label({ text = "No media playing", fontSize = 12, color = "on_surface_variant" }),
	})
end

local function render()
	local timeText = noctalia.formatTime(noctalia.timeFormat and noctalia.timeFormat() or "{:%H:%M}")
	local dateText = noctalia.formatTime(noctalia.dateFormat and noctalia.dateFormat() or "%A, %B %d")

	local statusChips = buildStatusChips()
	table.insert(statusChips, ui.button({
		key = "island-settings",
		glyph = "settings",
		variant = "ghost",
		controlSize = "sm",
		tooltip = "Notch island settings",
		onClick = "openPluginSettings",
		onHover = "onIslandHover",
	}))

	local header = ui.row({ gap = 12, align = "center", justify = "space_between" }, {
		ui.column({ gap = 0 }, {
			ui.label({ text = timeText, fontSize = 26, fontWeight = "bold", color = "on_surface" }),
			ui.label({ text = dateText, fontSize = 11, color = "on_surface_variant", maxLines = 1 }),
		}),
		ui.row({ gap = 8, align = "center" }, statusChips),
	})

	panel.render(ui.column({
		key = "island-root",
		gap = 10,
		onHover = "onIslandHover",
	}, {
		header,
		buildMediaRow(),
	}))
end

local function publishHover()
	local anyHovered = false
	for _, hovered in pairs(hoveredKeys) do
		if hovered then
			anyHovered = true
			break
		end
	end
	if anyHovered ~= lastHoverPublished then
		lastHoverPublished = anyHovered
		noctalia.state.set("island.hover", anyHovered)
	end
end

function onIslandHover(state, key)
	local hoverKey = if type(key) == "string" and key ~= "" then key else "island-root"
	hoveredKeys[hoverKey] = state == "true"
	publishHover()
end

function onOpen(_context)
	isOpen = true
	hoveredKeys = {}
	lastHoverPublished = false
	noctalia.state.set("island.hover", false)
	noctalia.state.set("island.open", true)
	panel.setWantsSecondTicks(true)
	refreshData()
	render()
end

function onClose()
	isOpen = false
	hoveredKeys = {}
	lastHoverPublished = false
	noctalia.state.set("island.hover", false)
	noctalia.state.set("island.open", false)
end

function update()
	if not isOpen then
		return
	end
	refreshData()
	render()
end

function openPluginSettings()
	if noctalia.openSettings then
		noctalia.openSettings()
	end
end

local function mediaCommand(action)
	-- Use the shell's own media handler, the same one bound to XF86AudioPlay:
	-- it targets Noctalia's active/pinned MPRIS player instead of the first
	-- playerctl happens to list.
	noctalia.runAsync({ "noctalia", "msg", "media", action }, function()
		if isOpen then
			refreshData()
			render()
		end
	end)
end

function mediaPrevious()
	mediaCommand("previous")
end

function mediaPlayPause()
	mediaCommand("toggle")
end

function mediaNext()
	mediaCommand("next")
end

onArtReady = function()
	if isOpen then
		refreshData()
		render()
	end
end

refreshData()
