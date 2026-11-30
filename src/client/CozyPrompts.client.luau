--!strict
--[[
	ASTREIA - Cozy proximity prompts (Phase 5)
	Replaces the default Roblox prompt look (locally, Style = Custom) for:
	  - AstreiaCatchPrompt (stars, client-made)   -> rarity colour
	  - TeleportPrompt     (island steles, server)  -> destination island tint
	  - HarvestPrompt      (comet event, server)    -> gold, shows hold progress
	Keyboard / gamepad input keeps working through ProximityPromptService;
	on touch the card itself is the button (InputHoldBegin / InputHoldEnd).
]]

local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local Modules = script.Parent:WaitForChild("Modules")
local Theme = require(Modules:WaitForChild("Theme"))
local UIUtil = require(Modules:WaitForChild("UIUtil"))
local Audio = require(Modules:WaitForChild("Audio"))

local create = UIUtil.create
local Colors = Theme.Colors

local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")

local HANDLED: { [string]: boolean } = {
	AstreiaCatchPrompt = true,
	TeleportPrompt = true,
	HarvestPrompt = true,
	-- Sanctuary props & boards (server)
	OpenDailyRewardPrompt = true,
	ToggleLeaderboardTabPrompt = true,
	InspectOrRenewQuestsPrompt = true,
}

local ISLAND_TINTS: { [string]: Color3 } = {
	SanctuaryIsle = Color3.fromRGB(255, 204, 148),
	WhisperingAtoll = Color3.fromRGB(118, 222, 214),
	CelestialSpire = Color3.fromRGB(200, 160, 255),
}

-- ============================================================================
-- Style switch
-- ============================================================================

local function adopt(instance: Instance)
	if instance:IsA("ProximityPrompt") and HANDLED[instance.Name] then
		instance.Style = Enum.ProximityPromptStyle.Custom
	end
end

Workspace.DescendantAdded:Connect(adopt)
for _, descendant in Workspace:GetDescendants() do
	adopt(descendant)
end

-- ============================================================================
-- Look-up helpers
-- ============================================================================

local function findAttribute(start: Instance, name: string): any
	local node: Instance? = start
	while node and node ~= Workspace do
		local value = node:GetAttribute(name)
		if value ~= nil then
			return value
		end
		node = node.Parent
	end
	return nil
end

local function accentFor(prompt: ProximityPrompt): Color3
	if prompt.Name == "AstreiaCatchPrompt" then
		local starId = findAttribute(prompt, "StarId")
		local star = if type(starId) == "string" then Config.StarsById[starId :: any] else nil
		local rarity = star and Config.RaritiesById[star.Rarity]
		return if rarity then rarity.Color else Colors.Stardust
	elseif prompt.Name == "TeleportPrompt" then
		local target = findAttribute(prompt, "TargetIslandId")
		return (if type(target) == "string" then ISLAND_TINTS[target] else nil) or Colors.Info
	end
	return Colors.Stardust
end

local function keyText(prompt: ProximityPrompt, inputType: Enum.ProximityPromptInputType): string
	if inputType == Enum.ProximityPromptInputType.Touch then
		return "•"
	elseif inputType == Enum.ProximityPromptInputType.Gamepad then
		return (string.gsub(prompt.GamepadKeyCode.Name, "^Button", ""))
	end
	local text = UserInputService:GetStringForKeyCode(prompt.KeyboardKeyCode)
	return if text ~= "" then text else prompt.KeyboardKeyCode.Name
end

-- ============================================================================
-- Card
-- ============================================================================

type Card = {
	gui: BillboardGui,
	scale: UIScale,
	keyScale: UIScale,
	holdFill: Frame?,
	connections: { RBXScriptConnection },
}
local cards: { [ProximityPrompt]: Card } = {}

local function destroyCard(prompt: ProximityPrompt, animate: boolean)
	local card = cards[prompt]
	if not card then
		return
	end
	cards[prompt] = nil
	for _, conn in card.connections do
		conn:Disconnect()
	end
	if animate then
		local out = UIUtil.tween(card.scale, TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Scale = 0 })
		out.Completed:Once(function()
			card.gui:Destroy()
		end)
	else
		card.gui:Destroy()
	end
end

local function showCard(prompt: ProximityPrompt, inputType: Enum.ProximityPromptInputType)
	destroyCard(prompt, false)
	local adornee = prompt.Parent
	if not adornee or not (adornee:IsA("BasePart") or adornee:IsA("Attachment") or adornee:IsA("Model")) then
		return
	end
	local accent = accentFor(prompt)
	local touch = inputType == Enum.ProximityPromptInputType.Touch
	local hasHold = prompt.HoldDuration > 0

	local gui: BillboardGui = create("BillboardGui", {
		Name = "AstreiaPrompt",
		Adornee = adornee,
		AlwaysOnTop = true,
		LightInfluence = 0,
		ResetOnSpawn = false,
		Active = touch,
		Size = UDim2.fromOffset(250, 72),
		StudsOffset = Vector3.new(0, if prompt.Name == "AstreiaCatchPrompt" then 2.8 else 1.5, 0),
		MaxDistance = prompt.MaxActivationDistance + 20,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = playerGui,
	})

	local root: TextButton = create("TextButton", {
		Name = "Root",
		BackgroundTransparency = 1,
		Text = "",
		AutoButtonColor = false,
		Size = UDim2.fromScale(1, 1),
		Parent = gui,
	})
	local scale: UIScale = create("UIScale", { Scale = 0.4, Parent = root })

	local _, face = UIUtil.glassPanel({ Size = UDim2.fromScale(1, 1), Parent = root })
	local stroke = face:FindFirstChildOfClass("UIStroke")
	if stroke then
		stroke.Color = accent
		stroke.Transparency = 0.15
	end

	-- Key bubble
	local keyBubble: Frame = create("Frame", {
		Name = "Key",
		BackgroundColor3 = Colors.PanelBottom,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(38, 36),
		Size = UDim2.fromOffset(46, 46),
		ZIndex = 3,
		Parent = face,
	}, {
		UIUtil.corner(UDim.new(1, 0)),
		create("UIStroke", { Color = accent, Thickness = 3 }),
	})
	local keyScale: UIScale = create("UIScale", { Parent = keyBubble })
	create("TextLabel", {
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		FontFace = Theme.Fonts.Title,
		Text = keyText(prompt, inputType),
		TextColor3 = Colors.Ink,
		TextSize = if touch then 30 else 22,
		TextScaled = false,
		ZIndex = 4,
		Parent = keyBubble,
	})

	UIUtil.label({
		Name = "Action",
		Text = prompt.ActionText,
		FontFace = Theme.Fonts.Title,
		TextSize = 20,
		TextColor3 = Colors.Ink,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(72, 12),
		Size = UDim2.new(1, -84, 0, 24),
		ZIndex = 3,
		Parent = face,
	})
	UIUtil.label({
		Name = "Object",
		Text = prompt.ObjectText,
		TextSize = 14,
		TextColor3 = accent:Lerp(Colors.Ink, 0.35),
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(72, 38),
		Size = UDim2.new(1, -84, 0, 18),
		ZIndex = 3,
		Parent = face,
	})

	local holdFill: Frame? = nil
	if hasHold then
		local track: Frame = create("Frame", {
			Name = "Hold",
			BackgroundColor3 = Colors.Shadow,
			BackgroundTransparency = 0.3,
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 1, -6),
			Size = UDim2.new(1, -24, 0, 4),
			ZIndex = 3,
			Parent = face,
		}, { UIUtil.corner(UDim.new(1, 0)) })
		holdFill = create("Frame", {
			BackgroundColor3 = accent,
			Size = UDim2.fromScale(0, 1),
			ZIndex = 4,
			Parent = track,
		}, { UIUtil.corner(UDim.new(1, 0)) })
	end

	UIUtil.tween(scale, Theme.Motion.Pop, { Scale = 1 })

	local card: Card = { gui = gui, scale = scale, keyScale = keyScale, holdFill = holdFill, connections = {} }
	cards[prompt] = card

	local holdTween: Tween? = nil
	table.insert(card.connections, prompt.PromptButtonHoldBegan:Connect(function()
		local fill = card.holdFill
		if fill then
			fill.Size = UDim2.fromScale(0, 1)
			holdTween = UIUtil.tween(fill, TweenInfo.new(prompt.HoldDuration, Enum.EasingStyle.Linear), { Size = UDim2.fromScale(1, 1) })
		end
		UIUtil.tween(keyScale, Theme.Motion.Fast, { Scale = 0.88 })
	end))
	table.insert(card.connections, prompt.PromptButtonHoldEnded:Connect(function()
		if holdTween then
			holdTween:Cancel()
			holdTween = nil
		end
		local fill = card.holdFill
		if fill then
			UIUtil.tween(fill, Theme.Motion.Fast, { Size = UDim2.fromScale(0, 1) })
		end
		UIUtil.tween(keyScale, Theme.Motion.Pop, { Scale = 1 })
	end))
	table.insert(card.connections, prompt.Triggered:Connect(function()
		keyScale.Scale = 1.3
		UIUtil.tween(keyScale, Theme.Motion.Pop, { Scale = 1 })
		Audio.PlayUI("Click", 1.2)
	end))
	table.insert(card.connections, prompt:GetPropertyChangedSignal("Enabled"):Connect(function()
		if not prompt.Enabled then
			destroyCard(prompt, true)
		end
	end))

	-- Touch: the card is the button.
	if touch then
		table.insert(card.connections, root.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.Touch then
				prompt:InputHoldBegin()
			end
		end))
		table.insert(card.connections, root.InputEnded:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.Touch then
				prompt:InputHoldEnd()
			end
		end))
	end
end

ProximityPromptService.PromptShown:Connect(function(prompt: ProximityPrompt, inputType: Enum.ProximityPromptInputType)
	if prompt.Style ~= Enum.ProximityPromptStyle.Custom or not HANDLED[prompt.Name] then
		return
	end
	showCard(prompt, inputType)
end)

ProximityPromptService.PromptHidden:Connect(function(prompt: ProximityPrompt)
	destroyCard(prompt, true)
end)
