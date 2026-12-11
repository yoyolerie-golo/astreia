--!strict
--[[
	ASTREIA - Character Auras Entry Point
	Starts the single AuraReplicationController (Domain Q EquippedAuraId + Domain C
	EquippedAura + /adminaura preview) and forwards /adminaura server notes to Toast
	and TextChatService.
]]

local Players = game:GetService("Players")
local TextChatService = game:GetService("TextChatService")

local Modules = script.Parent:WaitForChild("Modules")
Modules:WaitForChild("AuraReplicationController")
Modules:WaitForChild("Toast")

local AuraReplicationController = require(script.Parent.Modules.AuraReplicationController)
local Toast = require(script.Parent.Modules.Toast)

local NOTE_ATTRIBUTE = "AstreiaAuraNote"
local localPlayer = Players.LocalPlayer

local function stringAttribute(player: Player, name: string): string?
	local value = player:GetAttribute(name)
	return if type(value) == "string" and value ~= "" then value else nil
end

-- /adminaura answers with a toast and a chat line: the server writes "<counter>|<text>" on the admin's own Player.
local noteConnection = localPlayer:GetAttributeChangedSignal(NOTE_ATTRIBUTE):Connect(function()
	local note = stringAttribute(localPlayer, NOTE_ATTRIBUTE)
	local text = if note then string.match(note, "^%d+|(.+)$") else nil
	if not text then
		return
	end
	for _, id in string.split(text, " ") do
		local showName = AuraReplicationController.GetShowName(id)
		if showName then
			text = (string.gsub(text, id, showName .. " (" .. id .. ")", 1))
		end
	end
	-- The list is too long for a toast: it goes to the chat only.
	if #text <= 90 then
		Toast.show(text, "Info", 4)
	else
		Toast.show("Liste des auras envoyée dans le chat", "Info", 4)
	end
	local channels = TextChatService:FindFirstChild("TextChannels")
	local general = if channels then channels:FindFirstChild("RBXGeneral") else nil
	if general and general:IsA("TextChannel") then
		general:DisplaySystemMessage("[Auras] " .. text)
	end
end)

AuraReplicationController.Start()

script.Destroying:Connect(function()
	noteConnection:Disconnect()
	AuraReplicationController.Destroy()
end)
