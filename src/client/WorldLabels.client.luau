--!strict

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
local HIDDEN_ATTRIBUTE = "AstreiaWorldLabelsHidden"

-- Only scenery and navigation labels; player tags and comet markers stay untouched.
local distances: { [string]: number } = {
	DestinationLabel = 160,
	ShrineLabel = 30,
	NpcBillboard = 30,
	CampfireBillboard = 30,
	WishingWellBillboard = 30,
}
local normalEnabled: { [BillboardGui]: boolean } = {}

local function trackLabel(instance: Instance)
	if not instance:IsA("BillboardGui") or normalEnabled[instance] ~= nil then
		return
	end
	local distance = distances[instance.Name]
	if not distance or not instance:IsDescendantOf(Workspace) then
		return
	end

	normalEnabled[instance] = instance.Enabled
	instance.MaxDistance = distance
	instance.AlwaysOnTop = false
	if playerGui:GetAttribute(HIDDEN_ATTRIBUTE) == true then
		instance.Enabled = false
	end
end

Workspace.DescendantAdded:Connect(trackLabel)
Workspace.DescendantRemoving:Connect(function(instance)
	if instance:IsA("BillboardGui") then
		local enabled = normalEnabled[instance]
		if enabled ~= nil then
			normalEnabled[instance] = nil
			instance.Enabled = enabled
		end
	end
end)
playerGui:GetAttributeChangedSignal(HIDDEN_ATTRIBUTE):Connect(function()
	local hidden = playerGui:GetAttribute(HIDDEN_ATTRIBUTE) == true
	for gui, enabled in pairs(normalEnabled) do
		gui.Enabled = enabled and not hidden
	end
end)

for _, instance in Workspace:GetDescendants() do
	trackLabel(instance)
end
