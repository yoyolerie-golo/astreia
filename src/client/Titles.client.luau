--!strict
--[[
	ASTREIA - Player titles above heads (V2, Domain F)
	Shows every player's EquippedTitle (Config.TitlesById) in a small glowing
	BillboardGui above the head, plus a gold "VIP" tag for VIPGolden owners.
	Sources: Player attributes EquippedTitle / IsVIP and PlayerTitleChanged.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local Remotes = require(Shared:WaitForChild("Remotes"))

local Modules = script.Parent:WaitForChild("Modules")
local Theme = require(Modules:WaitForChild("Theme"))
local UIUtil = require(Modules:WaitForChild("UIUtil"))

local create = UIUtil.create
local Colors = Theme.Colors
local GOLD = Color3.fromRGB(255, 210, 110)

local overrides: { [Player]: string? } = {}
local hasOverride: { [Player]: boolean } = {}

local function titleFor(player: Player): string?
	if hasOverride[player] then
		return overrides[player]
	end
	local value = player:GetAttribute("EquippedTitle")
	return if type(value) == "string" and value ~= "" then value else nil
end

local function refresh(player: Player)
	local character = player.Character
	local head = character and character:FindFirstChild("Head") :: BasePart?
	if not character or not head then
		return
	end
	local existing = head:FindFirstChild("AstreiaTitle")
	if existing then
		existing:Destroy()
	end
	-- The server (SocialManager) already draws title + flex badge in
	-- "AstreiaFlexOverhead". Only add ours if that one is absent, else the
	-- VIP tag alone would stack on top of it.
	if head:FindFirstChild("AstreiaFlexOverhead") then
		return
	end

	local titleId = titleFor(player)
	local title = titleId and Config.TitlesById and Config.TitlesById[titleId]
	local vip = player:GetAttribute("IsVIP") == true
	if not title and not vip then
		return
	end

	local gui: BillboardGui = create("BillboardGui", {
		Name = "AstreiaTitle",
		Adornee = head,
		Size = UDim2.fromOffset(220, 46),
		StudsOffset = Vector3.new(0, 2.6, 0),
		MaxDistance = 90,
		LightInfluence = 0,
		AlwaysOnTop = false,
		ResetOnSpawn = false,
		Parent = head,
	})
	local row: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Parent = gui,
	}, {
		create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	if vip then
		create("TextLabel", {
			Name = "VIP",
			BackgroundColor3 = Color3.fromRGB(120, 80, 20),
			BackgroundTransparency = 0.15,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 22),
			FontFace = Theme.Fonts.Title,
			Text = "VIP",
			TextColor3 = GOLD,
			TextSize = 15,
			LayoutOrder = 1,
			Parent = row,
		}, { UIUtil.corner(UDim.new(1, 0)), UIUtil.padding(0, 7), UIUtil.stroke(GOLD, 0.2) })
	end
	if title then
		create("TextLabel", {
			Name = "Title",
			BackgroundTransparency = 1,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 24),
			FontFace = Theme.Fonts.Title,
			Text = title.DisplayName,
			TextColor3 = title.Color,
			TextStrokeColor3 = title.GlowColor:Lerp(Colors.Shadow, 0.6),
			TextStrokeTransparency = 0.2,
			TextSize = 18,
			LayoutOrder = 2,
			Parent = row,
		})
	end
end

local function onCharacter(player: Player, character: Model)
	local head = character:WaitForChild("Head", 10)
	if not player.Parent or player.Character ~= character or not head then
		return
	end
	refresh(player)
	-- The server billboard may arrive after us: remove ours when it does.
	head.ChildAdded:Connect(function(child)
		if child.Name == "AstreiaFlexOverhead" then
			local mine = head:FindFirstChild("AstreiaTitle")
			if mine then
				mine:Destroy()
			end
		end
	end)
end

local function watch(player: Player)
	player.CharacterAdded:Connect(function(character)
		onCharacter(player, character)
	end)
	player:GetAttributeChangedSignal("EquippedTitle"):Connect(function()
		hasOverride[player] = nil
		overrides[player] = nil
		refresh(player)
	end)
	player:GetAttributeChangedSignal("IsVIP"):Connect(function()
		refresh(player)
	end)
	local initialCharacter = player.Character
	if initialCharacter then
		task.spawn(onCharacter, player, initialCharacter)
	end
end

for _, player in Players:GetPlayers() do
	watch(player)
end
Players.PlayerAdded:Connect(watch)
Players.PlayerRemoving:Connect(function(player)
	overrides[player] = nil
	hasOverride[player] = nil
end)

Remotes.GetEvent("PlayerTitleChanged").OnClientEvent:Connect(function(payload: any)
	if type(payload) ~= "table" then
		return
	end
	local player = Players:GetPlayerByUserId(payload.userId)
	if player then
		hasOverride[player] = true
		overrides[player] = payload.titleId
		refresh(player)
	end
end)
