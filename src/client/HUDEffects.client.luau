--!strict
--[[
	ASTREIA - HUD effects (Phase 4)
	Adds game-feel layers on top of the Phase 1 HUD without touching its layout:
	  - Sparkles fly from a caught star into the Stardust counter / Index button
	    (UIBus.FlyToHud, fired by CatchMinigame).
	  - Weather card pulses during the last 10 s of a weather.
	  - Screen-edge tint for Blood Moon (crimson) and Aurora (teal).
	  - Nearby stars on the compass (dots in rarity colour, top row).
	  - Big banner + flash for Legendary / Mythic discoveries server-wide.
	  - Settings button (gear) under the Stardust counter, hotkey O.
]]

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local Modules = script.Parent:WaitForChild("Modules")
local ClientState = require(Modules:WaitForChild("ClientState"))
local Theme = require(Modules:WaitForChild("Theme"))
local UIUtil = require(Modules:WaitForChild("UIUtil"))
local UIBus = require(Modules:WaitForChild("UIBus"))
local Audio = require(Modules:WaitForChild("Audio"))
local Settings = require(Modules:WaitForChild("Settings"))

local create = UIUtil.create
local Colors = Theme.Colors

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui")

local hud = playerGui:WaitForChild("AstreiaHUD")
local canvas = hud:WaitForChild("Canvas") :: Frame
local stardustWrapper = canvas:WaitForChild("Stardust") :: Frame
local weatherWrapper = canvas:WaitForChild("Weather") :: Frame
local compassWrapper = canvas:WaitForChild("Compass") :: Frame
local sideMenu = canvas:WaitForChild("SideMenu") :: Frame

ClientState.Start()

-- Unscaled, inset-ignoring overlay: works directly in viewport pixels.
local overlay = create("ScreenGui", {
	Name = "AstreiaHUDEffects",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	DisplayOrder = 12,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Parent = playerGui,
})

-- ============================================================================
-- 1. Fly-in sparkles
-- ============================================================================

local function centerOf(gui: GuiObject): Vector2
	-- AbsolutePosition of a non-IgnoreGuiInset ScreenGui is below the top bar.
	local inset = GuiService:GetGuiInset()
	return gui.AbsolutePosition + gui.AbsoluteSize / 2 + inset
end

local function pulse(gui: GuiObject, amount: number)
	local s = gui:FindFirstChild("FxScale") :: UIScale?
	if not s then
		s = create("UIScale", { Name = "FxScale", Parent = gui })
	end
	local scale = s :: UIScale
	scale.Scale = 1 + amount
	UIUtil.tween(scale, Theme.Motion.Pop, { Scale = 1 })
end

UIBus.FlyToHud:Connect(function(kind: string, from: Vector2, color: Color3)
	local target: GuiObject? = nil
	if kind == "Stardust" then
		target = stardustWrapper
	elseif kind == "Index" then
		target = sideMenu:FindFirstChild("IndexButton") :: GuiObject?
	elseif kind == "Inventory" then
		target = sideMenu:FindFirstChild("InventoryButton") :: GuiObject?
	end
	if not target then
		return
	end
	local goal = centerOf(target)
	local count = if Settings.reducedMotion() then 4 else 10
	local arrived = 0

	for i = 1, count do
		local size = math.random(6, 11)
		local spark: Frame = create("Frame", {
			BackgroundColor3 = if i % 3 == 0 then Colors.StardustGlow else color,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(from.X + math.random(-24, 24), from.Y + math.random(-24, 24)),
			Size = UDim2.fromOffset(size, size),
			Rotation = 45,
			ZIndex = 5,
			Parent = overlay,
		}, { UIUtil.corner(UDim.new(0, 2)) })

		task.delay((i - 1) * 0.035, function()
			-- First drift outward a little, then dive into the widget.
			local drift = UIUtil.tween(spark, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				Position = spark.Position + UDim2.fromOffset(math.random(-40, 40), math.random(-50, -10)),
			})
			drift.Completed:Wait()
			local dive = UIUtil.tween(spark, TweenInfo.new(0.5 + math.random() * 0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
				Position = UDim2.fromOffset(goal.X, goal.Y),
				Size = UDim2.fromOffset(4, 4),
			})
			dive.Completed:Wait()
			spark:Destroy()
			arrived += 1
			if arrived == 1 or arrived == count then
				pulse(target :: GuiObject, if arrived == count then 0.12 else 0.06)
			end
		end)
	end
end)

-- ============================================================================
-- 2. Weather end pulse + 3. edge tint
-- ============================================================================

local weatherFace = weatherWrapper:WaitForChild("Face") :: Frame
local weatherStroke = weatherFace:FindFirstChildOfClass("UIStroke")

local edgeTint: Frame = create("Frame", {
	Name = "EdgeTint",
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	ZIndex = 1,
	Parent = overlay,
})
type Edge = { frame: Frame, gradient: UIGradient }
local edges: { Edge } = {}
for _, spec in {
	{ anchor = Vector2.new(0.5, 0), size = UDim2.fromScale(1, 0.22), rotation = 90 },
	{ anchor = Vector2.new(0.5, 1), size = UDim2.fromScale(1, 0.22), rotation = -90 },
	{ anchor = Vector2.new(0, 0.5), size = UDim2.fromScale(0.16, 1), rotation = 0 },
	{ anchor = Vector2.new(1, 0.5), size = UDim2.fromScale(0.16, 1), rotation = 180 },
} do
	local frame: Frame = create("Frame", {
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		AnchorPoint = spec.anchor,
		Position = UDim2.fromScale(spec.anchor.X, spec.anchor.Y),
		Size = spec.size,
		ZIndex = 1,
		Parent = edgeTint,
	})
	local gradient: UIGradient = create("UIGradient", {
		Rotation = spec.rotation,
		Transparency = NumberSequence.new(0, 1),
		Parent = frame,
	})
	table.insert(edges, { frame = frame, gradient = gradient })
end

local EDGE_TINTS: { [string]: { color: Color3, strength: number } } = {
	BloodMoon = { color = Color3.fromRGB(170, 20, 50), strength = 0.55 },
	AuroraBorealis = { color = Color3.fromRGB(60, 200, 180), strength = 0.3 },
	MeteorShower = { color = Color3.fromRGB(200, 120, 170), strength = 0.18 },
}

local function applyEdgeTint(state: Types.WeatherState)
	local tint = EDGE_TINTS[state.WeatherId]
	for i, edge in edges do
		edge.frame.BackgroundColor3 = if tint then tint.color else Color3.new(0, 0, 0)
		-- Top/bottom stronger than the sides.
		local strength = if tint then tint.strength * (if i <= 2 then 1 else 0.7) else 0
		UIUtil.tween(edge.frame, TweenInfo.new(3, Enum.EasingStyle.Sine), { BackgroundTransparency = 1 - strength })
	end
end
ClientState.WeatherChanged:Connect(applyEdgeTint)
local initialWeather = ClientState.GetWeather()
if initialWeather then
	applyEdgeTint(initialWeather)
end

-- Blood Moon breathes slowly; end-of-weather makes the card pulse.
task.spawn(function()
	local t = 0
	while overlay.Parent do
		local dt = task.wait(0.1)
		t += dt
		local state = ClientState.GetWeather()
		if state then
			local remaining = state.EndsAt - ClientState.Now()
			if weatherStroke then
				if remaining > 0 and remaining <= 10 then
					weatherStroke.Thickness = Theme.STROKE + (math.sin(t * 6) + 1) * 1.2
					weatherStroke.Transparency = 0.1
				elseif weatherStroke.Thickness ~= Theme.STROKE then
					weatherStroke.Thickness = Theme.STROKE
					weatherStroke.Transparency = 0.35
				end
			end
			local breathe = if state.WeatherId == "BloodMoon" and not Settings.reducedMotion()
				then (math.sin(t * 1.3) + 1) * 0.5 * 0.25
				else 0
			for _, edge in edges do
				edge.gradient.Transparency = NumberSequence.new(0.1 + breathe, 1)
			end
		end
	end
end)

-- ============================================================================
-- 4. Stars on the compass
-- ============================================================================

local compassFace = compassWrapper:WaitForChild("Face") :: Frame
local compassTrack = compassFace:WaitForChild("Track") :: Frame
local COMPASS_SPAN = 180
local STAR_MARKER_RANGE = 450

type StarMarker = { anchor: BasePart, dot: Frame }
local starMarkers: { [Instance]: StarMarker } = {}

local function addStarMarker(anchor: Instance)
	if not anchor:IsA("BasePart") or starMarkers[anchor] then
		return
	end
	local starId = anchor:GetAttribute("StarId")
	local star = if type(starId) == "string" then Config.StarsById[starId :: any] else nil
	local rarity = star and Config.RaritiesById[star.Rarity]
	local order = if rarity then rarity.Order else 1
	local size = 5 + order
	local dot: Frame = create("Frame", {
		Name = "StarMarker",
		BackgroundColor3 = if rarity then rarity.Color else Colors.Ink,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.2),
		Size = UDim2.fromOffset(size, size),
		Visible = false,
		ZIndex = 4,
		Parent = compassTrack,
	}, { UIUtil.corner(UDim.new(1, 0)) })
	if order >= 4 then
		create("UIStroke", { Color = Colors.StardustGlow, Thickness = 1, Transparency = 0.2, Parent = dot })
	end
	starMarkers[anchor] = { anchor = anchor, dot = dot }
	anchor.AncestryChanged:Connect(function(_, parent)
		if parent == nil then
			local marker = starMarkers[anchor]
			if marker then
				marker.dot:Destroy()
				starMarkers[anchor] = nil
			end
		end
	end)
end

local spawnedFolder = Workspace:WaitForChild("SpawnedStars")
spawnedFolder.ChildAdded:Connect(function(child)
	task.defer(addStarMarker, child)
end)
for _, child in spawnedFolder:GetChildren() do
	addStarMarker(child)
end

RunService.RenderStepped:Connect(function()
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	local show = Settings.get("ShowStarMarkers") == true
	local look = camera.CFrame.LookVector
	local heading = math.deg(math.atan2(look.X, -look.Z)) % 360
	local character = localPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local origin = if root then root.Position else camera.CFrame.Position

	for _, marker in starMarkers do
		local d = marker.anchor.Position - origin
		local flat = Vector3.new(d.X, 0, d.Z)
		local bearing = math.deg(math.atan2(d.X, -d.Z)) % 360
		local delta = ((bearing - heading + 540) % 360) - 180
		local reserved = marker.anchor:GetAttribute("IsReserved") == true
		marker.dot.Visible = show and not reserved and flat.Magnitude <= STAR_MARKER_RANGE and math.abs(delta) <= COMPASS_SPAN / 2
		marker.dot.Position = UDim2.fromScale(0.5 + delta / COMPASS_SPAN, 0.2)
	end
end)

-- ============================================================================
-- 5. Legendary / Mythic banner
-- ============================================================================

local flash: Frame = create("Frame", {
	Name = "Flash",
	BackgroundColor3 = Color3.new(1, 1, 1),
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	ZIndex = 20,
	Parent = overlay,
})

local bannerCanvas: Frame = create("Frame", { Name = "BannerCanvas", BackgroundTransparency = 1, ZIndex = 21, Parent = overlay })
UIUtil.attachAutoScale(bannerCanvas)

-- V2: one celestial banner for every GlobalAnnouncement (drops, Celestial
-- mutations, Codex completion, comets, weather events). Big moments get a
-- flash and falling stars; comets/weather get a compact banner.
local BIG_KINDS: { [string]: boolean } = {
	MythicDrop = true,
	LegendaryDrop = true,
	CelestialMutation = true,
	IndexComplete = true,
}
local bannerQueue: { any } = {}
local bannerBusy = false
-- Set by GachaReveal for its whole sequence: banners wait so they never spoil the result.
local REVEAL_ATTRIBUTE = "AstreiaRevealActive"

local function revealActive(): boolean
	return playerGui:GetAttribute(REVEAL_ATTRIBUTE) == true
end

local function fallingStars(color: Color3, count: number)
	for i = 1, count do
		local size = math.random(6, 12)
		local star: Frame = create("Frame", {
			BackgroundColor3 = if i % 3 == 0 then Color3.new(1, 1, 1) else color,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(math.random(), 0, 0, -20),
			Size = UDim2.fromOffset(size, size),
			Rotation = 45,
			ZIndex = 22,
			Parent = overlay,
		}, { UIUtil.corner(UDim.new(0, 2)) })
		local fall = UIUtil.tween(star, TweenInfo.new(1.6 + math.random() * 1.4, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
			Position = UDim2.new(star.Position.X.Scale + (math.random() - 0.5) * 0.2, 0, 1.05, 0),
			Rotation = 45 + math.random(-180, 180),
			BackgroundTransparency = 0.4,
		})
		fall.Completed:Once(function()
			star:Destroy()
		end)
	end
end

-- Returns false when a gacha reveal cut it short: the caller plays it again later.
local function playBanner(payload: any): boolean
	local big = BIG_KINDS[payload.kind] == true
	local accent: Color3 = if typeof(payload.accentColor) == "Color3" then payload.accentColor else Colors.Stardust
	local mythic = payload.kind == "MythicDrop"

	if big and not Settings.reducedMotion() then
		flash.BackgroundColor3 = accent
		flash.BackgroundTransparency = if mythic then 0.45 else 0.7
		UIUtil.tween(flash, TweenInfo.new(1.4, Enum.EasingStyle.Quad), { BackgroundTransparency = 1 })
		fallingStars(accent, if mythic then 40 else 18)
	end
	if big then
		Audio.PlayStinger("RareDiscovery")
		Audio.Duck(4, 0.5)
	else
		Audio.PlayUI("Toast")
	end

	local width = if big then 860 else 620
	local banner: Frame = create("Frame", {
		Name = "GlobalBanner",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, if big then 0.24 else 0.2),
		Size = UDim2.fromOffset(width, if big then 118 else 74),
		ZIndex = 22,
		Parent = bannerCanvas,
	})
	-- Ribbon behind the text: accent gradient fading at both ends.
	local ribbon: Frame = create("Frame", {
		BackgroundColor3 = accent,
		BackgroundTransparency = 0.35,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 22,
		Parent = banner,
	}, {
		create("UIGradient", {
			Color = ColorSequence.new(accent:Lerp(Color3.new(0, 0, 0), 0.55), accent:Lerp(Color3.new(0, 0, 0), 0.3)),
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.18, 0.25),
				NumberSequenceKeypoint.new(0.82, 0.25),
				NumberSequenceKeypoint.new(1, 1),
			}),
		}),
	})
	local title = UIUtil.label({
		Text = tostring(payload.title or ""),
		FontFace = Theme.Fonts.Title,
		TextSize = if big then (if mythic then 44 else 36) else 24,
		TextColor3 = accent:Lerp(Color3.new(1, 1, 1), 0.55),
		TextStrokeColor3 = Colors.Shadow,
		TextStrokeTransparency = 0.4,
		TextTransparency = 1,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(0, if big then 10 else 6),
		Size = UDim2.new(1, 0, 0, if big then 50 else 30),
		ZIndex = 23,
		Parent = banner,
	})
	local line = UIUtil.label({
		Text = tostring(payload.message or ""),
		TextSize = if big then 20 else 16,
		FontFace = Theme.Fonts.BodyBold,
		TextColor3 = Colors.Ink,
		TextStrokeColor3 = Colors.Shadow,
		TextStrokeTransparency = 0.5,
		TextTransparency = 1,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(20, if big then 62 else 38),
		Size = UDim2.new(1, -40, 0, if big then 46 else 30),
		ZIndex = 23,
		Parent = banner,
	})
	if payload.crossServer == true then
		local chip = create("TextLabel", {
			Name = "CrossServer",
			BackgroundColor3 = Colors.Panel,
			BackgroundTransparency = 0.1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 22),
			FontFace = Theme.Fonts.BodyBold,
			Text = "INTER-SERVEURS",
			TextColor3 = accent:Lerp(Color3.new(1, 1, 1), 0.6),
			TextSize = 12,
			ZIndex = 24,
			Parent = banner,
		}, { UIUtil.corner(UDim.new(1, 0)), UIUtil.padding(0, 9), UIUtil.stroke(accent, 0.2) })
		local _ = chip
	end

	local s = create("UIScale", { Scale = if big then 1.35 else 0.9, Parent = banner })
	ribbon.BackgroundTransparency = 1
	UIUtil.tween(s, TweenInfo.new(0.6, Enum.EasingStyle.Back), { Scale = 1 })
	UIUtil.tween(ribbon, TweenInfo.new(0.4), { BackgroundTransparency = 0.35 })
	UIUtil.tween(title, TweenInfo.new(0.4), { TextTransparency = 0 })
	UIUtil.tween(line, TweenInfo.new(0.6), { TextTransparency = 0 })

	local deadline = os.clock() + (if big then 4.5 else 3.2)
	while os.clock() < deadline do
		if revealActive() then
			UIUtil.tween(flash, TweenInfo.new(0.1), { BackgroundTransparency = 1 })
			banner:Destroy()
			return false
		end
		task.wait(0.1)
	end
	UIUtil.tween(ribbon, TweenInfo.new(0.7), { BackgroundTransparency = 1 })
	UIUtil.tween(title, TweenInfo.new(0.7), { TextTransparency = 1, TextStrokeTransparency = 1 })
	UIUtil.tween(line, TweenInfo.new(0.7), { TextTransparency = 1, TextStrokeTransparency = 1 })
	for _, d in banner:GetDescendants() do
		if d:IsA("TextLabel") and d.Name == "CrossServer" then
			UIUtil.tween(d, TweenInfo.new(0.7), { TextTransparency = 1, BackgroundTransparency = 1 })
		end
	end
	task.wait(0.75)
	banner:Destroy()
	return true
end

-- Banners play one after another so bursts of announcements stay readable.
local function pumpBanners()
	if bannerBusy then
		return
	end
	bannerBusy = true
	task.spawn(function()
		-- The server announces a gacha drop just before the roll reply: give the
		-- reveal that reply starts a moment to claim the screen first.
		task.wait(0.3)
		while #bannerQueue > 0 do
			while revealActive() do
				playerGui:GetAttributeChangedSignal(REVEAL_ATTRIBUTE):Wait()
			end
			local payload = table.remove(bannerQueue, 1)
			if not playBanner(payload) then
				table.insert(bannerQueue, 1, payload)
			end
		end
		bannerBusy = false
	end)
end

Remotes.GetEvent("GlobalAnnouncement").OnClientEvent:Connect(function(payload: any)
	if type(payload) ~= "table" then
		return
	end
	-- Your own Mythic drop gets the full MythicCutscene ("MYTHIC AWAKENED").
	if payload.kind == "MythicDrop" and payload.userId == localPlayer.UserId then
		return
	end
	-- Keep the queue short: drop the oldest small banners if it piles up
	-- (never while a reveal holds them back: those are only delayed).
	if #bannerQueue >= 4 and not revealActive() then
		for i, queued in bannerQueue do
			if not BIG_KINDS[queued.kind] then
				table.remove(bannerQueue, i)
				break
			end
		end
	end
	table.insert(bannerQueue, payload)
	pumpBanners()
end)

-- ============================================================================
-- 6. Settings button (gear) + hotkey O
-- ============================================================================

local gear: TextButton = create("TextButton", {
	Name = "SettingsButton",
	BackgroundTransparency = 1,
	Text = "",
	AutoButtonColor = false,
	Position = UDim2.fromOffset(Theme.EDGE_MARGIN, Theme.EDGE_MARGIN + 60 + 10),
	Size = UDim2.fromOffset(44, 44),
	Parent = canvas,
})
local _, gearFace = UIUtil.glassPanel({ Size = UDim2.fromScale(1, 1), Parent = gear })
gearFace.ZIndex = 1
local gearIcon: Frame = create("Frame", {
	Name = "Icon",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(24, 24),
	ZIndex = 3,
	Parent = gearFace,
})
-- Gear: 4 crossed bars (8 teeth) + ring + hub.
for i = 0, 3 do
	create("Frame", {
		BackgroundColor3 = Colors.InkSoft,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(24, 6),
		Rotation = i * 45,
		ZIndex = 3,
		Parent = gearIcon,
	}, { UIUtil.corner(UDim.new(0, 2)) })
end
create("Frame", {
	BackgroundColor3 = Colors.InkSoft,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(17, 17),
	ZIndex = 4,
	Parent = gearIcon,
}, { UIUtil.corner(UDim.new(1, 0)) })
create("Frame", {
	BackgroundColor3 = Colors.PanelBottom,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(7, 7),
	ZIndex = 5,
	Parent = gearIcon,
}, { UIUtil.corner(UDim.new(1, 0)) })

UIUtil.bindButton(gear, function()
	UIUtil.tween(gearIcon, TweenInfo.new(0.5, Enum.EasingStyle.Back), { Rotation = gearIcon.Rotation + 90 })
	UIBus.TogglePanel:Fire("Settings")
end)

UIBus.PanelStateChanged:Connect(function(panel, isOpen)
	if panel == "Settings" then
		local stroke = gearFace:FindFirstChildOfClass("UIStroke")
		if stroke then
			UIUtil.tween(stroke, Theme.Motion.Normal, {
				Color = if isOpen then Colors.Stardust else Colors.Stroke,
				Transparency = if isOpen then 0 else 0.35,
			})
		end
	end
end)

UserInputService.InputBegan:Connect(function(input, processed)
	if processed or UserInputService:GetFocusedTextBox() then
		return
	end
	if input.KeyCode == Enum.KeyCode.O then
		Audio.PlayUI("Click")
		UIBus.TogglePanel:Fire("Settings")
	end
end)

UIBus.FocusModeChanged:Connect(function(focused)
	gear.Visible = not focused
end)
