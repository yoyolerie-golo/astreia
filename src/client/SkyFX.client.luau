--!strict
--[[
	ASTREIA - Living sky (Phase 6)
	Local-only weather dressing, driven by ClientState.WeatherChanged:
	  - Fireflies drifting around the player (strongest in Crépuscule Paisible).
	  - Meteor streaks across the sky (frequent in Pluie de Météores, rare
	    otherwise; rate scales with SpawnRateMultiplier).
	  - A huge crimson moon with a halo (Lune de Sang).
	Everything lives in Workspace.AstreiaSkyFX on this client only and fades
	between weathers. "Réduire les animations" lowers the meteor rate.
	(The aurora curtains are drawn by WeatherVisuals.client.)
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

local activeFadeTweens: { [Instance]: Tween } = {}

local function fade(instance: Instance, seconds: number, goals: { [string]: any })
	local prev = activeFadeTweens[instance]
	if prev then
		prev:Cancel()
		activeFadeTweens[instance] = nil
	end
	local tween = TweenService:Create(instance, TweenInfo.new(seconds, Enum.EasingStyle.Sine), goals)
	activeFadeTweens[instance] = tween
	tween.Completed:Once(function()
		if activeFadeTweens[instance] == tween then
			activeFadeTweens[instance] = nil
		end
	end)
	tween:Play()
end

local currentWeather: string = "TwilightCalm"
local spawnRate = 1
local teaseWeatherId: string? = nil
local teaseProgress = 0
local auroraTeaseActive = false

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

local auroraTeaseAnchor = skyPart({
	Name = "AuroraTeaseAnchor",
	Transparency = 1,
	Size = Vector3.one,
	Material = Enum.Material.SmoothPlastic,
	CFrame = CFrame.new(center),
})
local auroraTeaseVolume = skyPart({
	Name = "AuroraTeaseVolume",
	Transparency = 1,
	Size = Vector3.new(320, 24, 320),
	Material = Enum.Material.SmoothPlastic,
	CFrame = CFrame.new(center + Vector3.new(0, 75, 0)),
})

RunService.Heartbeat:Connect(function()
	local character = localPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local camera = Workspace.CurrentCamera
	local focus = if root then root.Position elseif camera then camera.Focus.Position else center
	fireflyVolume.CFrame = CFrame.new(focus + Vector3.new(0, 4, 0))
	if auroraTeaseActive then
		auroraTeaseAnchor.Position = focus
		auroraTeaseVolume.Position = focus + Vector3.new(0, 75, 0)
	end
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
	local tint = if currentWeather == "BloodMoon"
		then Color3.fromRGB(255, 120, 120)
		elseif teaseWeatherId == "MeteorShower" then Color3.fromRGB(246, 186, 146)
		else Color3.fromRGB(190, 170, 255)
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
	TweenService:Create(head, TweenInfo.new(duration, Enum.EasingStyle.Sine), {
		CFrame = CFrame.new(finish),
		Size = Vector3.one * 0.6,
	}):Play()
	task.delay(duration * 0.7, function()
		if head.Parent then
			TweenService:Create(head, TweenInfo.new(duration * 0.3, Enum.EasingStyle.Sine), {
				Transparency = 1,
			}):Play()
		end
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
		local reduced = Settings.reducedMotion()
		local waitSeconds: number
		if teaseWeatherId == "MeteorShower" and currentWeather ~= "MeteorShower" and not reduced then
			-- Herald shooting stars during the last 60s before MeteorShower (~6-8s interval).
			local heraldBase = 7.8 - 1.8 * teaseProgress
			waitSeconds = heraldBase * (0.9 + math.random() * 0.2)
		else
			local base = METEOR_INTERVAL[currentWeather] or 8
			local interval = base / math.max(0.5, spawnRate)
			if reduced then
				interval *= 3
			end
			waitSeconds = interval * (0.6 + math.random() * 0.8)
		end

		local deadline = os.clock() + waitSeconds
		local wasTeasingMeteors = teaseWeatherId == "MeteorShower"
		local startedWeather = currentWeather
		while folder.Parent and os.clock() < deadline do
			task.wait(0.5)
			if currentWeather ~= startedWeather then
				break
			end
			if not wasTeasingMeteors and teaseWeatherId == "MeteorShower" and not Settings.reducedMotion() then
				if deadline - os.clock() > 6.5 then
					break
				end
			end
		end
		if not folder.Parent then
			break
		end
		spawnMeteor()
	end
end)

-- ============================================================================
-- 3. Blood moon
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
local MOON_HALO_DEFAULT_COLOR = Color3.fromRGB(255, 110, 120)
local MOON_HALO_TEASE_COLOR = Color3.fromRGB(154, 46, 68)

local moonHalo = skyPart({
	Name = "BloodMoonHalo",
	Shape = Enum.PartType.Ball,
	Color = MOON_HALO_DEFAULT_COLOR,
	Transparency = 1,
	Size = Vector3.one * 230,
	CFrame = CFrame.new(moonPosition),
})
local bloodTeaseHalo = skyPart({
	Name = "BloodMoonTeaseHalo",
	Shape = Enum.PartType.Ball,
	Color = Color3.fromRGB(122, 32, 54),
	Transparency = 1,
	Size = Vector3.one * 340,
	CFrame = CFrame.new(moonPosition),
})

local function setMoon(visible: boolean)
	moonHalo.Color = MOON_HALO_DEFAULT_COLOR
	fade(moon, 5, { Transparency = if visible then 0.05 else 1 })
	fade(moonHalo, 6, { Transparency = if visible then 0.9 else 1 })
	fade(bloodTeaseHalo, 2.5, { Transparency = 1 })
end

-- ============================================================================
-- 4. V6.5 Phase 4: Pre-sign sky teasing (T - 60s before rare weather)
-- ============================================================================

local AURORA_TEASE_TEXTURE = "rbxassetid://110621375704212"
local auroraTeaseBeams: { Beam } = {}

do
	local stripCount = 6
	local radius = 450
	local stripHeight = 115
	local veilTransparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.18, 0.62),
		NumberSequenceKeypoint.new(0.55, 0.72),
		NumberSequenceKeypoint.new(0.85, 0.88),
		NumberSequenceKeypoint.new(1, 1),
	})
	local veilColor = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(92, 224, 194)),
		ColorSequenceKeypoint.new(0.45, Color3.fromRGB(110, 198, 212)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(148, 138, 212)),
	})

	for i = 1, stripCount do
		local angle = (i - 1) / stripCount * math.pi * 2 + 0.35
		local out = Vector3.new(math.cos(angle), 0, math.sin(angle))
		local base0 = out * radius + Vector3.new(0, 48, 0)
		local base1 = base0 - out * 40 + Vector3.new(0, stripHeight, 0)
		local a0 = create("Attachment", { Position = base0, Parent = auroraTeaseAnchor })
		local a1 = create("Attachment", { Position = base1, Parent = auroraTeaseAnchor })
		local beam: Beam = create("Beam", {
			Name = "AuroraTeaseVeil" .. i,
			Attachment0 = a0,
			Attachment1 = a1,
			Texture = AURORA_TEASE_TEXTURE,
			TextureMode = Enum.TextureMode.Stretch,
			TextureLength = 1,
			TextureSpeed = 0,
			Color = veilColor,
			Transparency = veilTransparency,
			LightEmission = 1,
			LightInfluence = 0,
			Brightness = 0,
			Enabled = false,
			Width0 = 230,
			Width1 = 190,
			CurveSize0 = 32,
			CurveSize1 = 0,
			Segments = 8,
			FaceCamera = true,
			Parent = auroraTeaseAnchor,
		})
		table.insert(auroraTeaseBeams, beam)
	end
end

local auroraTeaseEmitter: ParticleEmitter = create("ParticleEmitter", {
	Name = "AuroraTeaseMist",
	Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(92, 224, 194)),
		ColorSequenceKeypoint.new(0.55, Color3.fromRGB(116, 206, 214)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(154, 142, 216)),
	}),
	LightEmission = 0.85,
	LightInfluence = 0,
	Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 4),
		NumberSequenceKeypoint.new(0.5, 16),
		NumberSequenceKeypoint.new(1, 8),
	}),
	Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.3, 0.84),
		NumberSequenceKeypoint.new(0.7, 0.88),
		NumberSequenceKeypoint.new(1, 1),
	}),
	Lifetime = NumberRange.new(6, 10),
	Rate = 0,
	Speed = NumberRange.new(1.5, 4),
	SpreadAngle = Vector2.new(180, 20),
	RotSpeed = NumberRange.new(-8, 8),
	Drag = 0.3,
	Parent = auroraTeaseVolume,
})

local TEASE_WINDOW_SECONDS = 60
local TEASE_GRACE_SECONDS = 4
local TEASE_TICK_SECONDS = 0.5
local RARE_WEATHERS: { [string]: boolean } = {
	MeteorShower = true,
	AuroraBorealis = true,
	BloodMoon = true,
}

local activeTeaseStartTime: number? = nil
local bloodTeaseActive = false

local function setAuroraTeaseLevel(level: number)
	local active = level > 0.001
	auroraTeaseActive = active
	if active then
		local brightness = 0.04 + 0.34 * level
		for _, beam in ipairs(auroraTeaseBeams) do
			beam.Enabled = true
			beam.Brightness = brightness
		end
		auroraTeaseEmitter.Rate = 1 + math.floor(level * 6.5)
	else
		for _, beam in ipairs(auroraTeaseBeams) do
			beam.Enabled = false
			beam.Brightness = 0
		end
		auroraTeaseEmitter.Rate = 0
	end
end

local function setBloodTeaseLevel(level: number)
	if level > 0.001 and currentWeather ~= "BloodMoon" then
		bloodTeaseActive = true
		moonHalo.Color = MOON_HALO_TEASE_COLOR
		fade(bloodTeaseHalo, 0.6, { Transparency = 1 - 0.08 * level })
		fade(moonHalo, 0.6, { Transparency = 1 - 0.05 * level })
	elseif bloodTeaseActive then
		bloodTeaseActive = false
		fade(bloodTeaseHalo, 1.5, { Transparency = 1 })
		if currentWeather ~= "BloodMoon" then
			moonHalo.Color = MOON_HALO_DEFAULT_COLOR
			fade(moonHalo, 1.5, { Transparency = 1 })
		end
	end
end

local function clearSkyTease()
	teaseWeatherId = nil
	teaseProgress = 0
	activeTeaseStartTime = nil
	setAuroraTeaseLevel(0)
	setBloodTeaseLevel(0)
end

local function readForecast(): (string?, number?)
	local nextId, nextStart = ClientState.GetNextWeather()
	if nextId ~= nil and nextStart ~= nil then
		return nextId, nextStart
	end
	local attrId = Workspace:GetAttribute("NextWeather")
	local attrStart = Workspace:GetAttribute("NextWeatherStartTime")
	if type(attrId) == "string" and type(attrStart) == "number" and attrStart > 0 then
		return attrId, attrStart
	end
	return nil, nil
end

local function stepSkyTease()
	if Settings.reducedMotion() then
		if teaseWeatherId ~= nil or auroraTeaseActive or bloodTeaseActive then
			clearSkyTease()
		end
		return
	end

	local nextId, nextStart = readForecast()
	if nextId ~= nil and RARE_WEATHERS[nextId] == true and nextId ~= currentWeather and nextStart ~= nil then
		local remaining = nextStart - ClientState.Now()
		if remaining > 0 and remaining <= TEASE_WINDOW_SECONDS then
			local progress = math.clamp((TEASE_WINDOW_SECONDS - remaining) / TEASE_WINDOW_SECONDS, 0, 1)
			teaseWeatherId = nextId
			teaseProgress = progress
			activeTeaseStartTime = nextStart

			if nextId == "AuroraBorealis" then
				setAuroraTeaseLevel(progress)
				setBloodTeaseLevel(0)
			elseif nextId == "BloodMoon" then
				setAuroraTeaseLevel(0)
				setBloodTeaseLevel(progress)
			else
				-- MeteorShower: herald shooting stars are driven directly in the meteor loop above.
				setAuroraTeaseLevel(0)
				setBloodTeaseLevel(0)
			end
			return
		elseif
			teaseWeatherId == nextId
			and activeTeaseStartTime == nextStart
			and remaining <= 0
			and remaining > -TEASE_GRACE_SECONDS
		then
			-- Hold pre-signs briefly until WeatherChanged arrives to avoid a flicker.
			return
		end
	end

	if teaseWeatherId ~= nil or auroraTeaseActive or bloodTeaseActive then
		clearSkyTease()
	end
end

-- ============================================================================
-- Weather wiring
-- ============================================================================

local function applyWeather(state: Types.WeatherState, _isInitial: boolean)
	currentWeather = state.WeatherId
	spawnRate = state.SpawnRateMultiplier or 1
	clearSkyTease()

	local blood = state.WeatherId == "BloodMoon"
	fireflies.Rate = FIREFLY_RATES[state.WeatherId] or 5
	embers.Rate = if blood then 7 else 0
	fireflies.Color = FIREFLY_COLORS

	setMoon(blood)
	stepSkyTease()
end

ClientState.WeatherChanged:Connect(applyWeather)
ClientState.WeatherForecastChanged:Connect(function()
	stepSkyTease()
end)
Workspace:GetAttributeChangedSignal("NextWeather"):Connect(stepSkyTease)
Workspace:GetAttributeChangedSignal("NextWeatherStartTime"):Connect(stepSkyTease)

local initial = ClientState.GetWeather()
if initial then
	applyWeather(initial, true)
else
	stepSkyTease()
end

task.spawn(function()
	while folder.Parent do
		stepSkyTease()
		task.wait(TEASE_TICK_SECONDS)
	end
end)
