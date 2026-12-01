--!strict

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
local Theme = require(script.Parent:WaitForChild("Modules"):WaitForChild("Theme"))
local HIDDEN_ATTRIBUTE = "AstreiaWorldLabelsHidden"
-- Labels are sized in pixels: below the reference viewport they shrink with it, down to
-- this floor (about the HUD's own phone scale, so their text stays as legible as the HUD's).
local MIN_LABEL_SCALE = 0.5

-- Only scenery and navigation labels; player tags and comet markers stay untouched.
local distances: { [string]: number } = {
	DestinationLabel = 160,
	ShrineLabel = 30,
	NpcBillboard = 30,
	CampfireBillboard = 30,
	WishingWellBillboard = 30,
}
local normalEnabled: { [BillboardGui]: boolean } = {}
local baseSizes: { [BillboardGui]: UDim2 } = {}
local labelScale = 1

-- Size and content shrink together: the UIScale draws the original layout at labelScale.
local function applyScale(gui: BillboardGui)
	local base = baseSizes[gui]
	gui.Size = UDim2.new(base.X.Scale, base.X.Offset * labelScale, base.Y.Scale, base.Y.Offset * labelScale)
	local uiScale = (gui:FindFirstChild("AstreiaLabelScale") :: UIScale?) or Instance.new("UIScale")
	uiScale.Name = "AstreiaLabelScale"
	uiScale.Scale = labelScale
	uiScale.Parent = gui
end

local function updateLabelScale()
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	local viewport = camera.ViewportSize
	local ref = Theme.REFERENCE_SIZE
	labelScale = math.clamp(math.min(viewport.X / ref.X, viewport.Y / ref.Y), MIN_LABEL_SCALE, 1)
	for gui in baseSizes do
		applyScale(gui)
	end
end

local function trackLabel(instance: Instance)
	if not instance:IsA("BillboardGui") or normalEnabled[instance] ~= nil then
		return
	end
	local distance = distances[instance.Name]
	if not distance or not instance:IsDescendantOf(Workspace) then
		return
	end

	normalEnabled[instance] = instance.Enabled
	baseSizes[instance] = instance.Size
	applyScale(instance)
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
			instance.Size = baseSizes[instance]
			baseSizes[instance] = nil
			local uiScale = instance:FindFirstChild("AstreiaLabelScale")
			if uiScale then
				uiScale:Destroy()
			end
		end
	end
end)
playerGui:GetAttributeChangedSignal(HIDDEN_ATTRIBUTE):Connect(function()
	local hidden = playerGui:GetAttribute(HIDDEN_ATTRIBUTE) == true
	for gui, enabled in pairs(normalEnabled) do
		gui.Enabled = enabled and not hidden
	end
end)

local cameraConn: RBXScriptConnection? = nil
local function bindCamera()
	if cameraConn then
		cameraConn:Disconnect()
	end
	local camera = Workspace.CurrentCamera
	if camera then
		cameraConn = camera:GetPropertyChangedSignal("ViewportSize"):Connect(updateLabelScale)
	end
	updateLabelScale()
end
Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(bindCamera)
bindCamera()

for _, instance in Workspace:GetDescendants() do
	trackLabel(instance)
end
