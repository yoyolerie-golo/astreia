--!strict
--[[
	ASTREIA - World events (Phase 5)
	Client presentation for server features outside the original contract:
	  - Comète d'Astreia (Workspace.CelestialEvents / Model "AstreiaComet",
	    attributes IslandId, EndsAt): toast + stinger on arrival, an event card
	    with countdown under the settings gear, and a gold marker on the compass.
	  - Island teleporters (TeleportPrompt, attribute TargetIslandId): soft
	    twilight fade with the destination name while the server moves you.
	  - Codex rank (Player attributes CodexTierName / CodexLuckMultiplier):
	    toast when the rank goes up.
]]

local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local Modules = script.Parent:WaitForChild("Modules")
local ClientState = require(Modules:WaitForChild("ClientState"))
local Theme = require(Modules:WaitForChild("Theme"))
local UIUtil = require(Modules:WaitForChild("UIUtil"))
local UIBus = require(Modules:WaitForChild("UIBus"))
local Audio = require(Modules:WaitForChild("Audio"))
local Toast = require(Modules:WaitForChild("Toast"))
local Settings = require(Modules:WaitForChild("Settings"))

local create = UIUtil.create
local Colors = Theme.Colors

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui")

local hud = playerGui:WaitForChild("AstreiaHUD")
local canvas = hud:WaitForChild("Canvas") :: Frame
local compassTrack = canvas:WaitForChild("Compass"):WaitForChild("Face"):WaitForChild("Track") :: Frame

ClientState.Start()

local COMET_GOLD = Color3.fromRGB(255, 214, 128)

-- ============================================================================
-- 1. Comet event
-- ============================================================================

type CometEntry = {
	model: Model,
	card: Frame,
	timer: TextLabel,
	marker: Frame,
	position: Vector3,
	endsAt: number,
}
local comets: { [Model]: CometEntry } = {}
local cometOrder = 0

local function cometCard(islandName: string): (Frame, TextLabel)
	cometOrder += 1
	local wrapper, face = UIUtil.glassPanel({
		Name = "CometCard",
		Position = UDim2.fromOffset(Theme.EDGE_MARGIN, Theme.EDGE_MARGIN + 60 + 10 + 44 + 10 + 48 + 36 + (cometOrder - 1) % 3 * 60),
		Size = UDim2.fromOffset(250, 52),
		Parent = canvas,
	})
	local stroke = face:FindFirstChildOfClass("UIStroke")
	if stroke then
		stroke.Color = COMET_GOLD
		stroke.Transparency = 0.1
	end
	UIUtil.label({
		Text = "Comète d'Astreia",
		FontFace = Theme.Fonts.Title,
		TextSize = 17,
		TextColor3 = COMET_GOLD,
		Position = UDim2.fromOffset(14, 6),
		Size = UDim2.new(1, -28, 0, 20),
		ZIndex = 3,
		Parent = face,
	})
	local timer = UIUtil.label({
		Name = "Timer",
		Text = islandName,
		TextSize = 13,
		TextColor3 = Colors.InkSoft,
		Position = UDim2.fromOffset(14, 27),
		Size = UDim2.new(1, -28, 0, 18),
		ZIndex = 3,
		Parent = face,
	})
	local s = create("UIScale", { Scale = 0.6, Parent = wrapper })
	UIUtil.tween(s, Theme.Motion.Pop, { Scale = 1 })
	return wrapper, timer
end

local function addComet(instance: Instance)
	if not instance:IsA("Model") or instance.Name ~= "AstreiaComet" or comets[instance] then
		return
	end
	local model = instance
	local islandId = model:GetAttribute("IslandId")
	local island = if type(islandId) == "string" then Config.IslandsById[islandId :: any] else nil
	local islandName = if island then island.DisplayName else "l'archipel"
	local endsAtAttr = model:GetAttribute("EndsAt")
	local endsAt = if type(endsAtAttr) == "number" then endsAtAttr else ClientState.Now() + 60

	local card, timer = cometCard(islandName)
	local marker: Frame = create("Frame", {
		Name = "CometMarker",
		BackgroundColor3 = COMET_GOLD,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(12, 12),
		Rotation = 45,
		Visible = false,
		ZIndex = 5,
		Parent = compassTrack,
	}, { UIUtil.corner(UDim.new(0, 2)), create("UIStroke", { Color = Colors.Shadow, Thickness = 1, Transparency = 0.3 }) })

	comets[model] = {
		model = model,
		card = card,
		timer = timer,
		marker = marker,
		position = model:GetPivot().Position,
		endsAt = endsAt,
	}

	-- V2: the CometSpawned GlobalAnnouncement banner announces it; the card
	-- below keeps the countdown and the compass marker.

	model.AncestryChanged:Connect(function(_, parent)
		if parent ~= nil then
			return
		end
		local entry = comets[model]
		if not entry then
			return
		end
		comets[model] = nil
		entry.marker:Destroy()
		local s = entry.card:FindFirstChildOfClass("UIScale")
		if s then
			local out = UIUtil.tween(s, TweenInfo.new(0.2, Enum.EasingStyle.Back, Enum.EasingDirection.In), { Scale = 0 })
			out.Completed:Once(function()
				entry.card:Destroy()
			end)
		else
			entry.card:Destroy()
		end
	end)
end

task.spawn(function()
	local folder = Workspace:WaitForChild("CelestialEvents", 60)
	if not folder then
		return
	end
	folder.ChildAdded:Connect(function(child)
		task.defer(addComet, child)
	end)
	for _, child in folder:GetChildren() do
		addComet(child)
	end
end)

-- Countdown text (4 Hz) and compass marker (every frame).
local textAccumulator = 0
RunService.RenderStepped:Connect(function(dt)
	if next(comets) == nil then
		return
	end
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	local look = camera.CFrame.LookVector
	local heading = math.deg(math.atan2(look.X, -look.Z)) % 360
	local character = localPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local origin = if root then root.Position else camera.CFrame.Position

	textAccumulator += dt
	local updateText = textAccumulator >= 0.25
	if updateText then
		textAccumulator = 0
	end

	for _, entry in comets do
		local d = entry.position - origin
		local bearing = math.deg(math.atan2(d.X, -d.Z)) % 360
		local delta = ((bearing - heading + 540) % 360) - 180
		entry.marker.Visible = math.abs(delta) <= 90
		entry.marker.Position = UDim2.fromScale(0.5 + delta / 180, 0.5)

		if updateText then
			local remaining = math.max(0, entry.endsAt - ClientState.Now())
			local distance = Vector3.new(d.X, 0, d.Z).Magnitude
			entry.timer.Text = string.format("%s · %d m", UIUtil.formatClock(remaining), math.floor(distance))
			entry.timer.TextColor3 = if remaining <= 10 then Colors.Warning else Colors.InkSoft
		end
	end
end)

UIBus.FocusModeChanged:Connect(function(focused)
	for _, entry in comets do
		entry.card.Visible = not focused
	end
end)

-- ============================================================================
-- 2. Teleport fade
-- ============================================================================

local fadeGui = create("ScreenGui", {
	Name = "AstreiaTravel",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	DisplayOrder = 150,
	Enabled = true,
	Parent = playerGui,
})
local veil: Frame = create("Frame", {
	BackgroundColor3 = Color3.fromRGB(20, 14, 42),
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	ZIndex = 1,
	Parent = fadeGui,
})
local travelCanvas: Frame = create("Frame", { BackgroundTransparency = 1, ZIndex = 2, Parent = fadeGui })
UIUtil.attachAutoScale(travelCanvas)
local travelTitle: TextLabel = UIUtil.label({
	Text = "",
	FontFace = Theme.Fonts.Title,
	TextSize = 46,
	TextColor3 = Colors.StardustGlow,
	TextStrokeColor3 = Colors.Shadow,
	TextStrokeTransparency = 1,
	TextTransparency = 1,
	TextXAlignment = Enum.TextXAlignment.Center,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.45),
	Size = UDim2.fromOffset(800, 60),
	ZIndex = 3,
	Parent = travelCanvas,
})

local traveling = false
local function travel(destination: string)
	if traveling then
		return
	end
	traveling = true
	local fadeIn = if Settings.reducedMotion() then 0.1 else 0.3
	travelTitle.Text = destination
	Audio.PlayUI("Open", 0.8)
	UIUtil.tween(veil, TweenInfo.new(fadeIn), { BackgroundTransparency = 0 })
	UIUtil.tween(travelTitle, TweenInfo.new(fadeIn + 0.2), { TextTransparency = 0, TextStrokeTransparency = 0.5 })

	-- Wait for the server to move us (big jump), or give up after 2 s.
	local character = localPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local startPos = if root then root.Position else Vector3.zero
	local deadline = os.clock() + 2
	while os.clock() < deadline do
		task.wait(0.05)
		if root and (root.Position - startPos).Magnitude > 40 then
			break
		end
	end
	task.wait(0.35)
	UIUtil.tween(veil, TweenInfo.new(0.7, Enum.EasingStyle.Sine), { BackgroundTransparency = 1 })
	UIUtil.tween(travelTitle, TweenInfo.new(0.9, Enum.EasingStyle.Sine), { TextTransparency = 1, TextStrokeTransparency = 1 })
	task.wait(0.7)
	traveling = false
end

ProximityPromptService.PromptTriggered:Connect(function(prompt: ProximityPrompt, player: Player)
	if player ~= localPlayer or prompt.Name ~= "TeleportPrompt" then
		return
	end
	local node: Instance? = prompt
	local target: any = nil
	while node and node ~= Workspace do
		target = node:GetAttribute("TargetIslandId")
		if target ~= nil then
			break
		end
		node = node.Parent
	end
	local island = if type(target) == "string" then Config.IslandsById[target :: any] else nil
	task.spawn(travel, if island then island.DisplayName else prompt.ObjectText)
end)

-- ============================================================================
-- 3. Codex rank up
-- ============================================================================

local lastTier = localPlayer:GetAttribute("CodexTierName")
localPlayer:GetAttributeChangedSignal("CodexTierName"):Connect(function()
	local tier = localPlayer:GetAttribute("CodexTierName")
	if type(tier) == "string" and tier ~= "" and tier ~= lastTier and lastTier ~= nil then
		local luck = localPlayer:GetAttribute("CodexLuckMultiplier")
		Audio.PlayStinger("RareDiscovery")
		Toast.show(
			string.format(
				"Nouveau rang du Codex : %s%s",
				tier,
				if type(luck) == "number" then string.format(" (chance ×%s)", (string.format("%.2f", luck):gsub("%.?0+$", ""):gsub("%.", ","))) else ""
			),
			"Rare",
			5
		)
	end
	lastTier = tier
end)
