--!strict
--[[
	ASTREIA - Visible equipment (client)
	Shows every player's equipped net (in the right hand) and lantern (on the
	left hip), from the Player attributes EquippedNet / EquippedLantern
	(NetworkContract 6.2), using src/world AssetModels.AttachEquipment.
	The local player's net swings when a catch ends (UIBus.CatchFinished);
	lanterns sway gently. Local visuals only; skipped if AssetModels is absent.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Modules = script.Parent:WaitForChild("Modules")
local WorldAssets = require(Modules:WaitForChild("WorldAssets"))
local UIBus = require(Modules:WaitForChild("UIBus"))
local Settings = require(Modules:WaitForChild("Settings"))

local AssetModels = WorldAssets.get()
if not AssetModels or not AssetModels.AttachEquipment then
	return
end

local handles: { [Player]: any } = {}

local function attribute(player: Player, name: string, fallback: string): string
	local value = player:GetAttribute(name)
	return if type(value) == "string" and value ~= "" then value else fallback
end

local function refresh(player: Player)
	local old = handles[player]
	if old then
		handles[player] = nil
		pcall(old.Destroy)
	end
	local character = player.Character
	if not character or not character:FindFirstChild("HumanoidRootPart") then
		return
	end
	local ok, handle = pcall(
		AssetModels.AttachEquipment,
		character,
		attribute(player, "EquippedNet", "StarterNet"),
		attribute(player, "EquippedLantern", "StarterLantern")
	)
	if ok and handle then
		handles[player] = handle
	else
		warn("[ASTREIA.Equipment] " .. tostring(handle))
	end
end

-- RightGripAttachment lives inside RightHand / Right Arm, not directly in the model.
local function waitForRig(character: Model)
	character:WaitForChild("HumanoidRootPart", 10)
	local deadline = os.clock() + 10
	while not character:FindFirstChild("RightGripAttachment", true) and os.clock() < deadline do
		task.wait(0.2)
	end
end

local function watch(player: Player)
	player.CharacterAdded:Connect(function(character)
		-- Wait for the hand / torso rig to exist before welding.
		waitForRig(character)
		refresh(player)
	end)
	player.CharacterRemoving:Connect(function()
		handles[player] = nil
	end)
	player:GetAttributeChangedSignal("EquippedNet"):Connect(function()
		refresh(player)
	end)
	player:GetAttributeChangedSignal("EquippedLantern"):Connect(function()
		refresh(player)
	end)
	if player.Character then
		task.spawn(function()
			waitForRig(player.Character :: Model)
			refresh(player)
		end)
	end
end

for _, player in Players:GetPlayers() do
	watch(player)
end
Players.PlayerAdded:Connect(watch)
Players.PlayerRemoving:Connect(function(player)
	local handle = handles[player]
	handles[player] = nil
	if handle then
		pcall(handle.Destroy)
	end
end)

UIBus.CatchFinished:Connect(function()
	local handle = handles[Players.LocalPlayer]
	if handle then
		handle.Swing()
	end
end)

RunService.RenderStepped:Connect(function()
	if Settings.reducedMotion() then
		return
	end
	local t = os.clock()
	for _, handle in handles do
		handle.Update(t)
	end
end)
