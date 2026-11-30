--!strict
--[[
	ASTREIA - Holographic leaderboard monoliths (V3 Phase 3)
	Mounts a blue/gold holographic SurfaceGui on every part named "Screen"
	with attribute LeaderboardCategory ("Stardust" | "Rarity" | "Index"),
	built by src/world/SocialHubBuilder on the Sanctuary island.

	Data: GetLeaderboards (server cache, 2 s cooldown), refreshed every 30 s
	while the player is near the hub (every 120 s otherwise).
	Each board: title, "EN DIRECT" pulse, top 3 podium with headshots,
	ranks 4-10, footer with the local player's rank and the data age.
	A scan line sweeps the glass; rows pop in when the data changes.
	"Réduire les animations" turns the scan line and pops off.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Modules = script.Parent:WaitForChild("Modules")
local Theme = require(Modules:WaitForChild("Theme"))
local UIUtil = require(Modules:WaitForChild("UIUtil"))
local Net = require(Modules:WaitForChild("Net"))
local Settings = require(Modules:WaitForChild("Settings"))
local ClientState = require(Modules:WaitForChild("ClientState"))

local create = UIUtil.create
local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local PIXELS_PER_STUD = 50
local NEAR_DISTANCE = 220
local REFRESH_NEAR = 30
local REFRESH_FAR = 120
local TOP_COUNT = 10

local HOLO = Color3.fromRGB(110, 190, 255)
local HOLO_DEEP = Color3.fromRGB(10, 22, 52)
local GOLD = Color3.fromRGB(255, 210, 120)
local INK = Color3.fromRGB(236, 244, 255)
local INK_SOFT = Color3.fromRGB(150, 182, 226)
local RANK_COLORS = {
	Color3.fromRGB(255, 214, 102),
	Color3.fromRGB(214, 226, 245),
	Color3.fromRGB(228, 162, 108),
}

local CATEGORY_INFO = {
	Stardust = { key = "stardust", title = "TOP STARDUST", subtitle = "Les veilleurs les plus lumineux" },
	Rarity = { key = "rarity", title = "TOP RARETÉS", subtitle = "Les plus belles captures du ciel" },
	Index = { key = "index", title = "TOP INDEX", subtitle = "Les plus grands cartographes d'étoiles" },
}

type Row = {
	frame: Frame,
	rank: TextLabel,
	name: TextLabel,
	score: TextLabel,
	headshot: ImageLabel?,
	initial: TextLabel?,
	scale: UIScale,
}

type Board = {
	screen: BasePart,
	category: string,
	gui: SurfaceGui,
	rows: { Row },
	footer: TextLabel,
	empty: TextLabel,
	scan: Frame,
	signature: string,
}

local boards: { [BasePart]: Board } = {}
local latest: any = nil
local latestAt = 0

-- ============================================================================
-- Building
-- ============================================================================

local function text(props: { [string]: any }): TextLabel
	props.BackgroundTransparency = 1
	props.TextColor3 = props.TextColor3 or INK
	props.FontFace = props.FontFace or Theme.Fonts.BodyBold
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	props.TextTruncate = Enum.TextTruncate.AtEnd
	return create("TextLabel", props)
end

local function makeRow(parent: Instance, index: number, y: number, height: number): Row
	local podium = index <= 3
	local rankColor = RANK_COLORS[index] or INK_SOFT
	local frame: Frame = create("Frame", {
		Name = "Row" .. index,
		BackgroundColor3 = if podium then rankColor:Lerp(HOLO_DEEP, 0.78) else HOLO:Lerp(HOLO_DEEP, if index % 2 == 0 then 0.9 else 0.86),
		BackgroundTransparency = if podium then 0.15 else 0.35,
		Position = UDim2.fromOffset(16, y),
		Size = UDim2.new(1, -32, 0, height - 6),
		Parent = parent,
	}, {
		UIUtil.corner(UDim.new(0, if podium then 14 else 9)),
		create("UIStroke", {
			Color = if podium then rankColor else HOLO,
			Transparency = if podium then 0.35 else 0.75,
			Thickness = if podium then 2 else 1,
		}),
	})
	local scale: UIScale = create("UIScale", { Parent = frame })

	local badgeSize = if podium then 40 else 28
	local rank = text({
		Name = "Rank",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 8, 0.5, 0),
		Size = UDim2.fromOffset(badgeSize, badgeSize),
		FontFace = Theme.Fonts.Number,
		Text = tostring(index),
		TextColor3 = if podium then HOLO_DEEP else rankColor,
		TextSize = if podium then 24 else 18,
		TextXAlignment = Enum.TextXAlignment.Center,
		BackgroundColor3 = rankColor,
		Parent = frame,
	})
	rank.BackgroundTransparency = if podium then 0 else 1
	UIUtil.corner(UDim.new(1, 0)).Parent = rank

	local nameX = 8 + badgeSize + 10
	local headshot: ImageLabel? = nil
	local initial: TextLabel? = nil
	if podium then
		local holder: ImageLabel = create("ImageLabel", {
			Name = "Headshot",
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(0, nameX, 0.5, 0),
			Size = UDim2.fromOffset(48, 48),
			BackgroundColor3 = HOLO_DEEP,
			Image = "",
			Parent = frame,
		}, {
			UIUtil.corner(UDim.new(1, 0)),
			create("UIStroke", { Color = rankColor, Thickness = 2 }),
		})
		headshot = holder
		initial = text({
			Size = UDim2.fromScale(1, 1),
			FontFace = Theme.Fonts.Title,
			Text = "",
			TextSize = 24,
			TextColor3 = rankColor,
			TextXAlignment = Enum.TextXAlignment.Center,
			Parent = holder,
		})
		nameX += 58
	end

	local name = text({
		Name = "PlayerName",
		Position = UDim2.new(0, nameX, 0, 0),
		Size = UDim2.new(0.62, -nameX, 1, 0),
		Text = "",
		TextSize = if podium then 22 else 17,
		Parent = frame,
	})
	local score = text({
		Name = "Score",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -12, 0, 0),
		Size = UDim2.new(0.38, 0, 1, 0),
		FontFace = Theme.Fonts.Number,
		Text = "",
		TextColor3 = if podium then GOLD else INK_SOFT,
		TextSize = if podium then 20 else 16,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = frame,
	})
	return { frame = frame, rank = rank, name = name, score = score, headshot = headshot, initial = initial, scale = scale }
end

local function buildBoard(screen: BasePart, category: string): Board?
	local info = CATEGORY_INFO[category]
	if not info then
		return nil
	end
	local accent = screen:GetAttribute("AccentColor")
	local titleColor: Color3 = if typeof(accent) == "Color3" then accent else GOLD

	local gui: SurfaceGui = create("SurfaceGui", {
		Name = "Monolith_" .. category,
		Adornee = screen,
		Face = Enum.NormalId.Front,
		SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud,
		PixelsPerStud = PIXELS_PER_STUD,
		LightInfluence = 0,
		Brightness = 1.4,
		MaxDistance = 260,
		ResetOnSpawn = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = playerGui,
	})

	local canvas: Frame = create("Frame", {
		Name = "Canvas",
		BackgroundColor3 = HOLO_DEEP,
		BackgroundTransparency = 0.12,
		Size = UDim2.fromScale(1, 1),
		ClipsDescendants = true,
		Parent = gui,
	}, {
		create("UIGradient", {
			Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, HOLO:Lerp(HOLO_DEEP, 0.55)),
				ColorSequenceKeypoint.new(0.35, HOLO_DEEP),
				ColorSequenceKeypoint.new(1, titleColor:Lerp(HOLO_DEEP, 0.7)),
			}),
			Rotation = 90,
		}),
	})

	-- Faint horizontal grid lines (holographic texture)
	for y = 0, 1, 0.05 do
		create("Frame", {
			BackgroundColor3 = HOLO,
			BackgroundTransparency = 0.93,
			BorderSizePixel = 0,
			Position = UDim2.fromScale(0, y),
			Size = UDim2.new(1, 0, 0, 1),
			Parent = canvas,
		})
	end

	-- Header
	text({
		Name = "Title",
		Position = UDim2.fromOffset(0, 14),
		Size = UDim2.new(1, 0, 0, 46),
		FontFace = Theme.Fonts.Title,
		Text = info.title,
		TextColor3 = titleColor,
		TextSize = 42,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextStrokeColor3 = HOLO_DEEP,
		TextStrokeTransparency = 0.4,
		Parent = canvas,
	})
	text({
		Name = "Subtitle",
		Position = UDim2.fromOffset(0, 60),
		Size = UDim2.new(1, 0, 0, 22),
		FontFace = Theme.Fonts.Body,
		Text = info.subtitle,
		TextColor3 = INK_SOFT,
		TextSize = 17,
		TextXAlignment = Enum.TextXAlignment.Center,
		Parent = canvas,
	})
	local live: Frame = create("Frame", {
		Name = "Live",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -14, 0, 10),
		Size = UDim2.fromOffset(92, 22),
		BackgroundColor3 = Color3.fromRGB(255, 90, 120),
		BackgroundTransparency = 0.7,
		Parent = canvas,
	}, { UIUtil.corner(UDim.new(1, 0)) })
	local dot: Frame = create("Frame", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 8, 0.5, 0),
		Size = UDim2.fromOffset(9, 9),
		BackgroundColor3 = Color3.fromRGB(255, 120, 150),
		Parent = live,
	}, { UIUtil.corner(UDim.new(1, 0)) })
	text({
		Position = UDim2.fromOffset(22, 0),
		Size = UDim2.new(1, -24, 1, 0),
		Text = "EN DIRECT",
		TextSize = 12,
		Parent = live,
	})
	create("Frame", {
		Name = "Divider",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 90),
		Size = UDim2.new(0.86, 0, 0, 2),
		BackgroundColor3 = GOLD,
		BorderSizePixel = 0,
		Parent = canvas,
	}, {
		create("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.5, 0),
				NumberSequenceKeypoint.new(1, 1),
			}),
		}),
	})

	-- Rows: podium 3 x 66 px, then 7 x 38 px
	local canvasHeight = screen.Size.Y * PIXELS_PER_STUD
	local footerH = 34
	local top = 100
	local available = canvasHeight - top - footerH - 8
	local podiumH = math.clamp(math.floor(available * 0.36 / 3), 48, 70)
	local smallH = math.clamp(math.floor((available - podiumH * 3) / (TOP_COUNT - 3)), 26, 42)
	local rows = {}
	local y = top
	for i = 1, TOP_COUNT do
		local h = if i <= 3 then podiumH else smallH
		rows[i] = makeRow(canvas, i, y, h)
		y += h
	end

	local empty = text({
		Name = "Empty",
		Position = UDim2.fromOffset(0, top + 40),
		Size = UDim2.new(1, 0, 0, 60),
		FontFace = Theme.Fonts.Body,
		Text = "Connexion aux étoiles...",
		TextColor3 = INK_SOFT,
		TextSize = 20,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextWrapped = true,
		Parent = canvas,
	})

	local footer = text({
		Name = "Footer",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 16, 1, -6),
		Size = UDim2.new(1, -32, 0, footerH - 6),
		FontFace = Theme.Fonts.Body,
		Text = "",
		TextColor3 = INK_SOFT,
		TextSize = 15,
		TextXAlignment = Enum.TextXAlignment.Center,
		Parent = canvas,
	})

	local scan: Frame = create("Frame", {
		Name = "Scan",
		BackgroundColor3 = HOLO,
		BackgroundTransparency = 0.82,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, 26),
		Position = UDim2.fromScale(0, -0.1),
		ZIndex = 10,
		Parent = canvas,
	}, {
		create("UIGradient", {
			Rotation = 90,
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.5, 0.2),
				NumberSequenceKeypoint.new(1, 1),
			}),
		}),
	})

	-- Pulse the live dot
	task.spawn(function()
		while gui.Parent do
			UIUtil.tween(dot, TweenInfo.new(0.7, Enum.EasingStyle.Sine), { BackgroundTransparency = 0.8 })
			task.wait(0.75)
			UIUtil.tween(dot, TweenInfo.new(0.7, Enum.EasingStyle.Sine), { BackgroundTransparency = 0 })
			task.wait(0.75)
		end
	end)

	return {
		screen = screen,
		category = category,
		gui = gui,
		rows = rows,
		footer = footer,
		empty = empty,
		scan = scan,
		signature = "",
	}
end

-- ============================================================================
-- Data -> board
-- ============================================================================

local function headshotUrl(userId: number): string
	return string.format("rbxthumb://type=AvatarHeadShot&id=%d&w=150&h=150", userId)
end

local function ageText(): string
	if latestAt <= 0 then
		return ""
	end
	local age = math.max(0, math.floor(os.clock() - latestAt))
	if age < 5 then
		return "Mis à jour à l'instant"
	elseif age < 60 then
		return string.format("Mis à jour il y a %d s", age)
	end
	return string.format("Mis à jour il y a %d min", math.floor(age / 60))
end

local function footerText(entries: { any }): string
	local mine: any = nil
	for _, entry in entries do
		if entry.userId == player.UserId then
			mine = entry
			break
		end
	end
	local you = if mine then string.format("Toi : #%d", mine.rank) else "Toi : hors du top"
	return you .. "   ·   " .. ageText()
end

local function render(board: Board)
	local info = CATEGORY_INFO[board.category]
	local entries: { any } = if latest and info then (latest[info.key] or {}) else {}
	local parts = {}
	for i = 1, TOP_COUNT do
		local e = entries[i]
		table.insert(parts, if e then string.format("%d:%s", e.userId, tostring(e.label)) else "-")
	end
	local signature = table.concat(parts, "|")
	local changed = signature ~= board.signature
	board.signature = signature

	board.empty.Visible = latest ~= nil and #entries == 0
	if latest ~= nil and #entries == 0 then
		board.empty.Text = "Aucun veilleur classé pour l'instant.\nSois le premier !"
	end
	board.footer.Text = footerText(entries)
	if not changed then
		return
	end

	local animate = not Settings.reducedMotion()
	for i, row in board.rows do
		local e = entries[i]
		row.frame.Visible = e ~= nil
		if e then
			local isMe = e.userId == player.UserId
			row.name.Text = tostring(e.displayName)
			row.name.TextColor3 = if isMe then GOLD else INK
			row.score.Text = tostring(e.label or UIUtil.formatNumber(e.score or 0))
			if row.headshot then
				row.headshot.Image = if e.userId > 0 then headshotUrl(e.userId) else ""
				if row.initial then
					row.initial.Text = if e.userId > 0 then "" else string.upper(string.sub(tostring(e.displayName), 1, 1))
				end
			end
			if animate then
				row.scale.Scale = 0.85
				task.delay((i - 1) * 0.05, function()
					UIUtil.tween(row.scale, Theme.Motion.Pop, { Scale = 1 })
				end)
			end
		end
	end
end

local function renderAll()
	for _, board in boards do
		render(board)
	end
end

-- ============================================================================
-- Discovery
-- ============================================================================

local function tryMount(instance: Instance)
	if not instance:IsA("BasePart") or instance.Name ~= "Screen" or boards[instance] then
		return
	end
	local category = instance:GetAttribute("LeaderboardCategory")
	if type(category) ~= "string" then
		return
	end
	local board = buildBoard(instance, category)
	if not board then
		return
	end
	boards[instance] = board
	render(board)
	instance.AncestryChanged:Connect(function(_, parent)
		if parent == nil then
			board.gui:Destroy()
			boards[instance] = nil
		end
	end)
end

local function watch(root: Instance)
	for _, d in root:GetDescendants() do
		tryMount(d)
	end
	root.DescendantAdded:Connect(function(d)
		task.defer(tryMount, d)
	end)
end

task.spawn(function()
	watch(Workspace:WaitForChild("FloatingIslands"))
end)

-- ============================================================================
-- Refresh loop + scan line
-- ============================================================================

local function distanceToHub(): number
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root then
		return math.huge
	end
	local best = math.huge
	for screen in boards do
		best = math.min(best, (screen.Position - root.Position).Magnitude)
	end
	return best
end

local function refresh(): boolean
	local response = Net.invoke("GetLeaderboards", nil, 10)
	if response.ok and response.data then
		latest = response.data
		latestAt = os.clock()
		renderAll()
		return true
	end
	return false
end

task.spawn(function()
	ClientState.Start()
	task.wait(3)
	local nextAt = 0
	while true do
		if next(boards) ~= nil and os.clock() >= nextAt then
			local ok = refresh()
			local near = distanceToHub() <= NEAR_DISTANCE
			nextAt = os.clock() + (if not ok then 4 elseif near then REFRESH_NEAR else REFRESH_FAR)
		end
		-- Keep the "updated X s ago" footer ticking
		for _, board in boards do
			local info = CATEGORY_INFO[board.category]
			board.footer.Text = footerText(if latest and info then (latest[info.key] or {}) else {})
		end
		task.wait(1)
	end
end)

local scanT = 0
RunService.RenderStepped:Connect(function(dt)
	if next(boards) == nil then
		return
	end
	local reduced = Settings.reducedMotion()
	scanT = (scanT + dt / 3.2) % 1
	local y = -0.1 + scanT * 1.2
	local camera = Workspace.CurrentCamera
	for screen, board in boards do
		local visible = not reduced and camera ~= nil and (camera.CFrame.Position - screen.Position).Magnitude < 140
		board.scan.Visible = visible
		if visible then
			board.scan.Position = UDim2.fromScale(0, y)
		end
	end
end)
