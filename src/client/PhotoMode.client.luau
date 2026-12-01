--!strict
--[[
	ASTREIA - Photo mode (Phase 6)
	P (or the Settings panel button) toggles it. While active:
	  - every ScreenGui and proximity prompt is hidden, controls are frozen;
	  - the default camera still orbits / zooms (mouse, touch, right stick);
	  - F cycles colour filters, D toggles depth of field, Z / X change the
	    field of view, H hides the help bar. P or Échap-like B button exits.
	All effects are local and removed on exit.
]]

local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Modules = script.Parent:WaitForChild("Modules")
local Theme = require(Modules:WaitForChild("Theme"))
local UIUtil = require(Modules:WaitForChild("UIUtil"))
local UIBus = require(Modules:WaitForChild("UIBus"))
local Audio = require(Modules:WaitForChild("Audio"))

local create = UIUtil.create
local Colors = Theme.Colors

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui")

type Filter = { name: string, saturation: number, contrast: number, brightness: number, tint: Color3 }
local FILTERS: { Filter } = {
	{ name = "Naturel", saturation = 0, contrast = 0, brightness = 0, tint = Color3.new(1, 1, 1) },
	{ name = "Rêverie", saturation = 0.25, contrast = 0.05, brightness = 0.03, tint = Color3.fromRGB(255, 225, 240) },
	{ name = "Nuit bleue", saturation = -0.1, contrast = 0.15, brightness = -0.02, tint = Color3.fromRGB(200, 215, 255) },
	{ name = "Ambre", saturation = -0.35, contrast = 0.1, brightness = 0.02, tint = Color3.fromRGB(255, 225, 190) },
	{ name = "Monochrome", saturation = -1, contrast = 0.2, brightness = 0, tint = Color3.new(1, 1, 1) },
}

local active = false
local filterIndex = 1
local hiddenGuis: { ScreenGui } = {}
local savedFov = 70
local savedPromptsEnabled = true
local colorCorrection: ColorCorrectionEffect? = nil
local depthOfField: DepthOfFieldEffect? = nil

-- Help bar (its own ScreenGui so it stays visible).
local photoGui = create("ScreenGui", {
	Name = "AstreiaPhotoMode",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	DisplayOrder = 300,
	Enabled = false,
	Parent = playerGui,
})
local canvas: Frame = create("Frame", { BackgroundTransparency = 1, Parent = photoGui })
UIUtil.attachAutoScale(canvas)

local _, helpFace = UIUtil.glassPanel({
	Name = "Help",
	AnchorPoint = Vector2.new(0.5, 1),
	Position = UDim2.new(0.5, 0, 1, -24),
	Size = UDim2.fromOffset(760, 46),
	Parent = canvas,
})
local helpWrapper = helpFace.Parent :: Frame
local helpLabel: TextLabel = UIUtil.label({
	RichText = true,
	Text = "",
	TextSize = 15,
	TextColor3 = Colors.InkSoft,
	TextXAlignment = Enum.TextXAlignment.Center,
	Size = UDim2.fromScale(1, 1),
	ZIndex = 3,
	Parent = helpFace,
})

-- Touch users get on-screen buttons instead of keys.
local touchBar: Frame = create("Frame", {
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -20, 0, 20),
	Size = UDim2.fromOffset(150, 220),
	Visible = UserInputService.TouchEnabled,
	Parent = canvas,
}, { create("UIListLayout", { Padding = UDim.new(0, 10), SortOrder = Enum.SortOrder.LayoutOrder }) })

local function refreshHelp()
	local filter = FILTERS[filterIndex]
	helpLabel.Text = string.format(
		'<b>Mode photo</b>  ·  P quitter  ·  F filtre : <font color="#FFD680">%s</font>  ·  D profondeur %s  ·  Z/X champ  ·  H aide',
		filter.name,
		if depthOfField and depthOfField.Enabled then "ON" else "OFF"
	)
end

local function applyFilter()
	local cc = colorCorrection
	if not cc then
		return
	end
	local filter = FILTERS[filterIndex]
	UIUtil.tween(cc, Theme.Motion.Normal, {
		Saturation = filter.saturation,
		Contrast = filter.contrast,
		Brightness = filter.brightness,
		TintColor = filter.tint,
	})
	refreshHelp()
end

local function setFov(delta: number)
	local camera = Workspace.CurrentCamera
	if camera then
		camera.FieldOfView = math.clamp(camera.FieldOfView + delta, 20, 100)
	end
end

local function cycleFilter()
	filterIndex = filterIndex % #FILTERS + 1
	applyFilter()
end

local function toggleDof()
	if depthOfField then
		depthOfField.Enabled = not depthOfField.Enabled
		refreshHelp()
	end
end

local function enter()
	if active or UIBus.IsFocused() then
		return
	end
	UIBus.CloseAllPanels:Fire()
	active = true
	UIBus.PanelStateChanged:Fire("Photo", true)
	UIBus.SetFocus("Photo", true)
	Audio.PlayUI("Open")

	-- Hide every other ScreenGui we can see.
	table.clear(hiddenGuis)
	for _, gui in playerGui:GetChildren() do
		if gui:IsA("ScreenGui") and gui ~= photoGui and gui.Enabled then
			gui.Enabled = false
			table.insert(hiddenGuis, gui)
		end
	end
	savedPromptsEnabled = ProximityPromptService.Enabled
	ProximityPromptService.Enabled = false

	local camera = Workspace.CurrentCamera
	if camera then
		savedFov = camera.FieldOfView
		colorCorrection = create("ColorCorrectionEffect", { Name = "AstreiaPhotoColor", Parent = camera })
		depthOfField = create("DepthOfFieldEffect", {
			Name = "AstreiaPhotoDepth",
			Enabled = false,
			FarIntensity = 0.6,
			FocusDistance = 18,
			InFocusRadius = 14,
			NearIntensity = 0.3,
			Parent = camera,
		})
	end

	-- Freeze the character so WASD does not walk out of frame.
	pcall(function()
		local playerModule = localPlayer:WaitForChild("PlayerScripts"):FindFirstChild("PlayerModule")
		if playerModule then
			(require(playerModule :: ModuleScript) :: any):GetControls():Disable()
		end
	end)

	photoGui.Enabled = true
	helpWrapper.Visible = true
	applyFilter()
end

local function exit()
	if not active then
		return
	end
	active = false
	Audio.PlayUI("Close")
	for _, gui in hiddenGuis do
		if gui.Parent then
			gui.Enabled = true
		end
	end
	table.clear(hiddenGuis)
	ProximityPromptService.Enabled = savedPromptsEnabled

	local camera = Workspace.CurrentCamera
	if camera then
		camera.FieldOfView = savedFov
	end
	if colorCorrection then
		colorCorrection:Destroy()
		colorCorrection = nil
	end
	if depthOfField then
		depthOfField:Destroy()
		depthOfField = nil
	end
	pcall(function()
		local playerModule = localPlayer:WaitForChild("PlayerScripts"):FindFirstChild("PlayerModule")
		if playerModule then
			(require(playerModule :: ModuleScript) :: any):GetControls():Enable()
		end
	end)

	photoGui.Enabled = false
	UIBus.SetFocus("Photo", false)
	UIBus.PanelStateChanged:Fire("Photo", false)
end

local function toggle()
	if active then
		exit()
	else
		enter()
	end
end

-- Touch buttons
local function touchButton(text: string, order: number, action: () -> ())
	local b = create("TextButton", {
		BackgroundColor3 = Colors.Panel,
		BackgroundTransparency = 0.25,
		AutoButtonColor = false,
		Size = UDim2.fromOffset(150, 40),
		FontFace = Theme.Fonts.BodyBold,
		Text = text,
		TextColor3 = Colors.Ink,
		TextSize = 15,
		LayoutOrder = order,
		Parent = touchBar,
	}, { UIUtil.corner(UDim.new(0, 12)), UIUtil.stroke() })
	UIUtil.bindButton(b, action)
end
touchButton("Quitter", 1, exit)
touchButton("Filtre", 2, cycleFilter)
touchButton("Profondeur", 3, toggleDof)
touchButton("Zoom +", 4, function()
	setFov(-5)
end)

UserInputService.InputBegan:Connect(function(input, processed)
	if processed or UserInputService:GetFocusedTextBox() then
		return
	end
	local key = input.KeyCode
	if key == Enum.KeyCode.P then
		toggle()
	elseif not active then
		return
	elseif key == Enum.KeyCode.F then
		cycleFilter()
	elseif key == Enum.KeyCode.D then
		toggleDof()
	elseif key == Enum.KeyCode.Z then
		setFov(-5)
	elseif key == Enum.KeyCode.X then
		setFov(5)
	elseif key == Enum.KeyCode.H then
		helpWrapper.Visible = not helpWrapper.Visible
	elseif key == Enum.KeyCode.ButtonB then
		exit()
	end
end)

-- Other scripts (Settings panel) can open it through the bus.
UIBus.TogglePanel:Connect(function(name: UIBus.PanelName)
	if name == "Photo" then
		toggle()
	end
end)

UIBus.OpenPanel:Connect(function(name: UIBus.PanelName)
	if name == "Photo" then
		enter()
	end
end)

UIBus.PanelStateChanged:Connect(function(otherName: UIBus.PanelName, isOpen: boolean)
	if isOpen and otherName ~= "Photo" and active then
		exit()
	end
end)

UIBus.CloseAllPanels:Connect(function()
	if active then
		exit()
	end
end)

-- Safety: leaving on respawn.
localPlayer.CharacterAdded:Connect(function()
	if active then
		exit()
	end
end)
