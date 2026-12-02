--!strict
--[[
	ASTREIA - World Events (Decluttered HUD Integration)
	  - Comète d'Astreia (Workspace.CelestialEvents / Model "AstreiaComet"):
	      * Announces arrival through the unified Toast queue
	      * Displays a gold diamond marker on the minimalist Compass
	      * Publishes PlayerGui attributes (AstreiaCometActive, AstreiaCometIsland,
	        AstreiaCometEndsAt, AstreiaCometDistance) for the single horizontal buff row
	        in ProgressHUD.client.luau (zero floating left-side CometCard!)
	  - Island teleporters (TeleportPrompt): soft #0D152B twilight transition veil
	  - Codex rank up: announcement via Toast.luau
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
local Audio = require(Modules:WaitForChild("Audio"))
local Toast = require(Modules:WaitForChild("Toast"))
local Settings = require(Modules:WaitForChild("Settings"))

local create = UIUtil.create
local D = Theme.DS.Colors
local DSF = Theme.DS.Fonts

local NIGHT_BG = Color3.fromHex("#0D152B")
local COMET_GOLD = Color3.fromHex("#FFD77A")

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui")

local hud = playerGui:WaitForChild("AstreiaHUD")
local canvas = hud:WaitForChild("Canvas") :: Frame
local compassTrack = canvas:WaitForChild("Compass"):WaitForChild("Face"):WaitForChild("Track") :: Frame

ClientState.Start()

-- ============================================================================
-- 1. Comet event (Compass marker + Toast + PlayerGui attributes for BuffBar)
-- ============================================================================

type CometEntry = {
	model: Model,
	islandName: string,
	marker: Frame,
	position: Vector3,
	endsAt: number,
	ancestryConn: RBXScriptConnection?,
}
local comets: { [Model]: CometEntry } = {}

local function publishCometAttributes(origin: Vector3?)
	local nearest: CometEntry? = nil
	local nearestDist = math.huge
	for _, entry in pairs(comets) do
		if origin then
			local d = entry.position - origin
			local dist = Vector3.new(d.X, 0, d.Z).Magnitude
			if dist < nearestDist then
				nearestDist = dist
				nearest = entry
			end
		else
			nearest = entry
			break
		end
	end

	if nearest then
		playerGui:SetAttribute("AstreiaCometActive", true)
		playerGui:SetAttribute("AstreiaCometIsland", nearest.islandName)
		playerGui:SetAttribute("AstreiaCometEndsAt", nearest.endsAt)
		if origin then
			playerGui:SetAttribute("AstreiaCometDistance", math.floor(nearestDist))
		end
	else
		playerGui:SetAttribute("AstreiaCometActive", false)
		playerGui:SetAttribute("AstreiaCometIsland", nil)
		playerGui:SetAttribute("AstreiaCometEndsAt", nil)
		playerGui:SetAttribute("AstreiaCometDistance", nil)
	end
end

local function addComet(instance: Instance, announce: boolean)
	if not instance:IsA("Model") or instance.Name ~= "AstreiaComet" or comets[instance] then
		return
	end
	local model = instance
	local islandId = model:GetAttribute("IslandId")
	local island = if type(islandId) == "string" then Config.IslandsById[islandId :: any] else nil
	local islandName = if island then island.DisplayName else "l'archipel"
	local endsAtAttr = model:GetAttribute("EndsAt")
	local endsAt = if type(endsAtAttr) == "number" then endsAtAttr else ClientState.Now() + 60

	local marker: Frame = create("Frame", {
		Name = "CometMarker",
		BackgroundColor3 = COMET_GOLD,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(9, 9),
		Rotation = 45,
		Visible = false,
		ZIndex = 7,
		Parent = compassTrack,
	}, {
		create("UICorner", { CornerRadius = UDim.new(0, 2) }),
		create("UIStroke", { Color = NIGHT_BG, Thickness = 1.2, Transparency = 0.25 }),
	})

	local entry: CometEntry = {
		model = model,
		islandName = islandName,
		marker = marker,
		position = model:GetPivot().Position,
		endsAt = endsAt,
		ancestryConn = nil,
	}
	comets[model] = entry

	if announce then
		Toast.show("Comète d'Astreia sur " .. islandName .. " !", "Rare", 4.2)
	end
	publishCometAttributes(nil)

	entry.ancestryConn = model.AncestryChanged:Connect(function(_, parent)
		if parent ~= nil then
			return
		end
		local active = comets[model]
		if not active then
			return
		end
		comets[model] = nil
		if active.ancestryConn then
			active.ancestryConn:Disconnect()
			active.ancestryConn = nil
		end
		if active.marker.Parent then
			active.marker:Destroy()
		end
		publishCometAttributes(nil)
	end)
end

task.spawn(function()
	local folder = Workspace:WaitForChild("CelestialEvents", 60)
	if not folder then
		return
	end
	folder.ChildAdded:Connect(function(child)
		task.defer(addComet, child, true)
	end)
	for _, child in ipairs(folder:GetChildren()) do
		addComet(child, false)
	end
end)

-- Compass marker (every frame) + distance attribute update (2 Hz)
local attrAccumulator = 0
RunService.RenderStepped:Connect(function(dt: number)
	if next(comets) == nil or not compassTrack.Parent then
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

	for _, entry in pairs(comets) do
		local d = entry.position - origin
		local bearing = math.deg(math.atan2(d.X, -d.Z)) % 360
		local delta = ((bearing - heading + 540) % 360) - 180
		local absDelta = math.abs(delta)
		local visible = absDelta <= 90
		entry.marker.Visible = visible
		if visible then
			entry.marker.Position = UDim2.fromScale(0.5 + delta / 180, 0.5)
			entry.marker.BackgroundTransparency = math.clamp((absDelta - 60) / 30, 0, 1)
		end
	end

	attrAccumulator += dt
	if attrAccumulator >= 0.5 then
		attrAccumulator = 0
		publishCometAttributes(origin)
	end
end)

-- ============================================================================
-- 2. Teleport fade
-- ============================================================================

local fadeGui: ScreenGui = create("ScreenGui", {
	Name = "AstreiaTravel",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	DisplayOrder = 150,
	Enabled = true,
	Parent = playerGui,
})
local veil: Frame = create("Frame", {
	BackgroundColor3 = NIGHT_BG,
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	ZIndex = 1,
	Parent = fadeGui,
})
local travelCanvas: Frame = create("Frame", { BackgroundTransparency = 1, ZIndex = 2, Parent = fadeGui })
UIUtil.attachAutoScale(travelCanvas)
local travelTitle: TextLabel = UIUtil.label({
	Text = "",
	FontFace = DSF.TitleBold,
	TextSize = 42,
	TextColor3 = D.GoldBright,
	TextStrokeColor3 = NIGHT_BG,
	TextStrokeTransparency = 1,
	TextTransparency = 1,
	TextXAlignment = Enum.TextXAlignment.Center,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.45),
	Size = UDim2.fromOffset(800, 56),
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
				if type(luck) == "number" then string.format(" (chance x%s)", (string.format("%.2f", luck):gsub("%.?0+$", ""):gsub("%.", ","))) else ""
			),
			"Rare",
			4.5
		)
	end
	lastTier = tier
end)
