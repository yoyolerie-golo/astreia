--!strict
--[[
	ASTREIA - Living sky (Phase 6)
	Local-only weather dressing, driven by ClientState.WeatherChanged:
	  - Fireflies drifting around the player (strongest in Crépuscule Paisible).
	  - Meteor streaks across the sky (frequent in Pluie de Météores, rare
	    otherwise; rate scales with SpawnRateMultiplier).
	  - Aurora ribbons swaying high above the archipelago (Aurore Boréale).
	  - A huge crimson moon with a halo (Lune de Sang).
	Everything lives in Workspace.AstreiaSkyFX on this client only and fades
	between weathers. "Réduire les animations" lowers meteor rate and sway.
]]

local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))

local Modules = script.Parent:WaitForChild("Modules")
local ClientState = require(Modules:WaitForChild("ClientState"))
local UIUtil = require(Modules:WaitForChild("UIUtil"))
local Settings = require(Modules:WaitForChild("Settings"))

local create = UIUtil.create
local localPlayer = Players.LocalPlayer

ClientState.Start()

-- Archipelago centre (average of the islands), the sky is built around it.
local center = Vector3.zero
for _, island in Config.Islands do
	center += island.Center
end
center /= math.max(1, #Config.Islands)

local folder = create("Folder", { Name = "AstreiaSkyFX", Parent = Workspace })

local function skyPart(props: { [string]: any }): Part
	local base: { [string]: any } = {
		Anchored = true,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		CastShadow = false,
		Material = Enum.Material.Neon,
		Parent = folder,
	}
	for k, v in props do
		base[k] = v
	end
	return create("Part", base)
end

local function fade(instance: Instance, seconds: number, goals: { [string]: any })
	TweenService:Create(instance, TweenInfo.new(seconds, Enum.EasingStyle.Sine), goals):Play()
end

local currentWeather: string = "TwilightCalm"
local spawnRate = 1

-- ============================================================================
-- 1. Fireflies around the player
-- ============================================================================

local fireflyVolume = skyPart({
	Name = "FireflyVolume",
	Transparency = 1,
	Size = Vector3.new(70, 14, 70),
	Material = Enum.Material.SmoothPlastic,
})
local fireflies: ParticleEmitter = create("ParticleEmitter", {
	Name = "Fireflies",
	Color = ColorSequence.new(Color3.fromRGB(255, 236, 160), Color3.fromRGB(200, 255, 190)),
	LightEmission = 1,
	LightInfluence = 0,
	Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.2, 0.22),
		NumberSequenceKeypoint.new(0.8, 0.22),
		NumberSequenceKeypoint.new(1, 0),
	}),
	Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.3, 0.1),
		NumberSequenceKeypoint.new(0.6, 0.6),
		NumberSequenceKeypoint.new(0.8, 0.1),
		NumberSequenceKeypoint.new(1, 1),
	}),
	Lifetime = NumberRange.new(4, 7),
	Rate = 6,
	Speed = NumberRange.new(0.3, 1),
	SpreadAngle = Vector2.new(180, 180),
	RotSpeed = NumberRange.new(-30, 30),
	Drag = 0.5,
	Parent = fireflyVolume,
})

local FIREFLY_RATES: { [string]: number } = {
	TwilightCalm = 8,
	MeteorShower = 3,
	AuroraBorealis = 5,
	BloodMoon = 0,
}
local EMBER_COLORS = ColorSequence.new(Color3.fromRGB(255, 120, 110), Color3.fromRGB(255, 190, 150))
local FIREFLY_COLORS = ColorSequence.new(Color3.fromRGB(255, 236, 160), Color3.fromRGB(200, 255, 190))

-- Blood Moon swaps fireflies for slow rising embers.
local embers: ParticleEmitter = fireflies:Clone()
embers.Name = "Embers"
embers.Color = EMBER_COLORS
embers.Acceleration = Vector3.new(0, 0.6, 0)
embers.Rate = 0
embers.Parent = fireflyVolume

RunService.Heartbeat:Connect(function()
	local character = localPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local camera = Workspace.CurrentCamera
	local focus = if root then root.Position elseif camera then camera.Focus.Position else center
	fireflyVolume.CFrame = CFrame.new(focus + Vector3.new(0, 4, 0))
end)

-- ============================================================================
-- 2. Meteor streaks
-- ============================================================================

local function spawnMeteor()
	local camera = Workspace.CurrentCamera
	local focus = if camera then camera.Focus.Position else center
	local angle = math.random() * math.pi * 2
	local start = focus
		+ Vector3.new(math.cos(angle) * math.random(150, 450), math.random(220, 360), math.sin(angle) * math.random(150, 450))
	local dir = Vector3.new(math.random() - 0.5, -0.45, math.random() - 0.5).Unit
	local length = math.random(180, 320)
	local finish = start + dir * length

	local head = skyPart({
		Name = "Meteor",
		Shape = Enum.PartType.Ball,
		Color = Color3.fromRGB(255, 240, 220),
		Size = Vector3.one * 2.2,
		CFrame = CFrame.new(start),
	})
	local a0 = create("Attachment", { Position = Vector3.new(0, 0.9, 0), Parent = head })
	local a1 = create("Attachment", { Position = Vector3.new(0, -0.9, 0), Parent = head })
	local tint = if currentWeather == "BloodMoon" then Color3.fromRGB(255, 120, 120) else Color3.fromRGB(190, 170, 255)
	create("Trail", {
		Attachment0 = a0,
		Attachment1 = a1,
		Color = ColorSequence.new(Color3.new(1, 1, 1), tint),
		LightEmission = 1,
		LightInfluence = 0,
		Lifetime = 0.7,
		Transparency = NumberSequence.new(0, 1),
		WidthScale = NumberSequence.new(1, 0),
		FaceCamera = true,
		Parent = head,
	})
	local duration = 0.9 + math.random() * 0.6
	fade(head, duration, { CFrame = CFrame.new(finish), Size = Vector3.one * 0.6 })
	task.delay(duration * 0.7, function()
		fade(head, duration * 0.3, { Transparency = 1 })
	end)
	Debris:AddItem(head, duration + 1)
end

local METEOR_INTERVAL: { [string]: number } = {
	TwilightCalm = 9,
	MeteorShower = 0.7,
	AuroraBorealis = 6,
	BloodMoon = 3.5,
}

task.spawn(function()
	while folder.Parent do
		local base = METEOR_INTERVAL[currentWeather] or 8
		local interval = base / math.max(0.5, spawnRate)
		if Settings.reducedMotion() then
			interval *= 3
		end
		task.wait(interval * (0.6 + math.random() * 0.8))
		spawnMeteor()
	end
end)

-- ============================================================================
-- 3. Aurora ribbons
-- ============================================================================

type Ribbon = { parts: { Part }, baseCFrames: { CFrame }, phase: number }
local ribbons: { Ribbon } = {}
local auroraVisible = false

local AURORA_COLORS = {
	Color3.fromRGB(90, 240, 200),
	Color3.fromRGB(120, 200, 255),
	Color3.fromRGB(190, 140, 255),
}

for r = 1, 3 do
	local ribbon: Ribbon = { parts = {}, baseCFrames = {}, phase = r * 1.7 }
	local radius = 520 + r * 60
	local height = 300 + r * 35
	local arcStart = math.rad(200 + r * 12)
	local segments = 16
	for i = 0, segments - 1 do
		local a = arcStart + i * math.rad(7)
		local pos = center + Vector3.new(math.cos(a) * radius, height, math.sin(a) * radius)
		-- Each panel faces the archipelago centre.
		local cf = CFrame.lookAt(pos, Vector3.new(center.X, pos.Y, center.Z))
		local part = skyPart({
			Name = "Aurora",
			Color = AURORA_COLORS[r],
			Transparency = 1,
			Size = Vector3.new(70, 150 + math.sin(i * 0.8) * 30, 1),
			CFrame = cf,
		})
		table.insert(ribbon.parts, part)
		table.insert(ribbon.baseCFrames, cf)
	end
	table.insert(ribbons, ribbon)
end

local function setAurora(visible: boolean)
	if auroraVisible == visible then
		return
	end
	auroraVisible = visible
	for _, ribbon in ribbons do
		for i, part in ribbon.parts do
			task.delay(i * 0.05, function()
				fade(part, 4, { Transparency = if visible then 0.84 else 1 })
			end)
		end
	end
end

RunService.RenderStepped:Connect(function()
	if not auroraVisible then
		return
	end
	local t = os.clock()
	local sway = if Settings.reducedMotion() then 4 else 14
	for _, ribbon in ribbons do
		for i, part in ribbon.parts do
			local wave = math.sin(t * 0.5 + i * 0.45 + ribbon.phase)
			part.CFrame = ribbon.baseCFrames[i] * CFrame.new(0, wave * sway, wave * sway * 0.6)
		end
	end
end)

-- ============================================================================
-- 4. Blood moon
-- ============================================================================

local moonPosition = center + Vector3.new(-650, 420, -900)
local moon = skyPart({
	Name = "BloodMoon",
	Shape = Enum.PartType.Ball,
	Color = Color3.fromRGB(220, 60, 80),
	Transparency = 1,
	Size = Vector3.one * 140,
	CFrame = CFrame.new(moonPosition),
})
local moonHalo = skyPart({
	Name = "BloodMoonHalo",
	Shape = Enum.PartType.Ball,
	Color = Color3.fromRGB(255, 110, 120),
	Transparency = 1,
	Size = Vector3.one * 230,
	CFrame = CFrame.new(moonPosition),
})

local function setMoon(visible: boolean)
	fade(moon, 5, { Transparency = if visible then 0.05 else 1 })
	fade(moonHalo, 6, { Transparency = if visible then 0.9 else 1 })
end

-- ============================================================================
-- Weather wiring
-- ============================================================================

local function applyWeather(state: Types.WeatherState, _isInitial: boolean)
	currentWeather = state.WeatherId
	spawnRate = state.SpawnRateMultiplier or 1

	local blood = state.WeatherId == "BloodMoon"
	fireflies.Rate = FIREFLY_RATES[state.WeatherId] or 5
	embers.Rate = if blood then 7 else 0
	fireflies.Color = FIREFLY_COLORS

	setAurora(state.WeatherId == "AuroraBorealis")
	setMoon(blood)
end

ClientState.WeatherChanged:Connect(applyWeather)
local initial = ClientState.GetWeather()
if initial then
	applyWeather(initial, true)
end
