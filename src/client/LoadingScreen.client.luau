--!strict
--[[
	ASTREIA - Loading screen (Phase 4)
	Twilight overlay with falling stars shown until the profile is hydrated
	(ClientState.ProfileChanged), hydration fails, or MAX_SECONDS pass.
	Always visible at least MIN_SECONDS so it never just blinks.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Modules = script.Parent:WaitForChild("Modules")
local ClientState = require(Modules:WaitForChild("ClientState"))
local Theme = require(Modules:WaitForChild("Theme"))
local UIUtil = require(Modules:WaitForChild("UIUtil"))

local create = UIUtil.create
local Colors = Theme.Colors

local MIN_SECONDS = 1.6
local MAX_SECONDS = 14

local TIPS = {
	"Appuie sur E près d'une étoile filante pour lancer ton filet.",
	"La Lune de Sang attire les étoiles les plus rares.",
	"Un « Parfait » au mini-jeu augmente la valeur de ta capture.",
	"Verrouille tes plus belles étoiles avant de tout vendre.",
	"Chaque vœu te rapproche d'une aura Épique garantie.",
	"Les aurores boréales favorisent les mutations.",
}

local gui = create("ScreenGui", {
	Name = "AstreiaLoading",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	DisplayOrder = 200,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Parent = Players.LocalPlayer:WaitForChild("PlayerGui"),
})

local background: Frame = create("Frame", {
	Name = "Background",
	BackgroundColor3 = Color3.new(1, 1, 1),
	Size = UDim2.fromScale(1, 1),
	ZIndex = 1,
	Parent = gui,
}, {
	create("UIGradient", {
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(12, 8, 30)),
			ColorSequenceKeypoint.new(0.65, Color3.fromRGB(40, 26, 78)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(110, 60, 120)),
		}),
		Rotation = 90,
	}),
})

local canvas: Frame = create("Frame", { Name = "Canvas", BackgroundTransparency = 1, ZIndex = 3, Parent = gui })
UIUtil.attachAutoScale(canvas)

local title: TextLabel = UIUtil.label({
	Text = "ASTREIA",
	FontFace = Theme.Fonts.Title,
	TextSize = 84,
	TextColor3 = Colors.StardustGlow,
	TextStrokeColor3 = Color3.fromRGB(60, 30, 90),
	TextStrokeTransparency = 0.3,
	TextXAlignment = Enum.TextXAlignment.Center,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.42),
	Size = UDim2.fromOffset(700, 100),
	ZIndex = 4,
	Parent = canvas,
})
local subtitle: TextLabel = UIUtil.label({
	Text = "Les étoiles s'éveillent…",
	TextSize = 20,
	TextColor3 = Colors.InkSoft,
	TextXAlignment = Enum.TextXAlignment.Center,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.52),
	Size = UDim2.fromOffset(700, 28),
	ZIndex = 4,
	Parent = canvas,
})
local tip: TextLabel = UIUtil.label({
	Text = TIPS[math.random(1, #TIPS)],
	TextSize = 16,
	TextColor3 = Colors.InkMuted,
	TextXAlignment = Enum.TextXAlignment.Center,
	TextWrapped = true,
	AnchorPoint = Vector2.new(0.5, 1),
	Position = UDim2.new(0.5, 0, 1, -60),
	Size = UDim2.fromOffset(700, 40),
	ZIndex = 4,
	Parent = canvas,
})

-- Three dots that pulse in sequence.
local dots: { Frame } = {}
for i = 1, 3 do
	table.insert(
		dots,
		create("Frame", {
			BackgroundColor3 = Colors.Stardust,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, (i - 2) * 22, 0.58, 0),
			Size = UDim2.fromOffset(9, 9),
			ZIndex = 4,
			Parent = canvas,
		}, { UIUtil.corner(UDim.new(1, 0)) })
	)
end

-- Falling stars (diagonal streaks).
local streaks: { { frame: Frame, speed: number } } = {}
for _ = 1, 14 do
	local length = math.random(40, 110)
	local frame: Frame = create("Frame", {
		BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.fromScale(math.random(), math.random() * 0.8),
		Size = UDim2.fromOffset(length, 2),
		Rotation = 32,
		ZIndex = 2,
		Parent = gui,
	}, {
		create("UIGradient", {
			Transparency = NumberSequence.new(1, 0),
		}),
	})
	table.insert(streaks, { frame = frame, speed = 0.12 + math.random() * 0.25 })
end

local start = os.clock()
local renderConn = RunService.RenderStepped:Connect(function(dt)
	local t = os.clock() - start
	for i, dotFrame in dots do
		local s = (math.sin(t * 5 - i * 0.8) + 1) / 2
		dotFrame.BackgroundTransparency = 0.6 - s * 0.6
	end
	title.TextTransparency = 0.1 * (math.sin(t * 1.5) + 1) / 2
	for _, streak in streaks do
		local p = streak.frame.Position
		local x = p.X.Scale + streak.speed * dt
		local y = p.Y.Scale + streak.speed * dt * 0.62
		if x > 1.15 or y > 1.1 then
			x = math.random() * 0.8 - 0.2
			y = -0.05
		end
		streak.frame.Position = UDim2.fromScale(x, y)
	end
end)

-- Rotate tips every 4 s.
task.spawn(function()
	while gui.Parent do
		task.wait(4)
		if not gui.Parent then
			break
		end
		UIUtil.tween(tip, TweenInfo.new(0.3), { TextTransparency = 1 }).Completed:Wait()
		tip.Text = TIPS[math.random(1, #TIPS)]
		UIUtil.tween(tip, TweenInfo.new(0.3), { TextTransparency = 0 })
	end
end)

-- Wait for the profile (or failure / timeout).
local ready = ClientState.GetProfile() ~= nil
local c1 = ClientState.ProfileChanged:Connect(function()
	ready = true
end)
local c2 = ClientState.HydrationFailed:Connect(function(what)
	if what == "Profile" then
		ready = true
	end
end)
ClientState.Start()

while not ready and os.clock() - start < MAX_SECONDS do
	task.wait(0.1)
end
while os.clock() - start < MIN_SECONDS do
	task.wait(0.1)
end
c1:Disconnect()
c2:Disconnect()

subtitle.Text = "Bienvenue, veilleur."
task.wait(0.4)

-- Stop the idle animation so it does not fight the fade tweens.
renderConn:Disconnect()

-- Fade out everything.
local fade = TweenInfo.new(0.9, Enum.EasingStyle.Sine)
UIUtil.tween(background, fade, { BackgroundTransparency = 1 })
for _, d in gui:GetDescendants() do
	if d:IsA("TextLabel") then
		UIUtil.tween(d, fade, { TextTransparency = 1, TextStrokeTransparency = 1 })
	elseif d:IsA("Frame") and d ~= background and d.BackgroundTransparency < 1 then
		UIUtil.tween(d, fade, { BackgroundTransparency = 1 })
	end
end
task.wait(1)
gui:Destroy()
