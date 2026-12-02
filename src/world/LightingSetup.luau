--!strict
--[[
	ASTREIA - LightingSetup (World Phase 1)
	Twilight lighting for the archipelago: deep night-blue sky, soft violet
	atmospheric haze, warm gold sun low on the horizon, bloom + gentle colour
	grading. Palette: bleu nuit / turquoise aurore / violet nébuleux / or chaud.

	Usage (Studio Command Bar, Edit mode, then save the place):
		require(game.ServerStorage.World.LightingSetup).Apply()

	Non-destructive: only creates / updates objects named "Astreia*" and the
	first Atmosphere / Sky found. Re-running it is safe.

	Note: Lighting.Technology cannot be set by game scripts at runtime; from the
	Command Bar it usually works. If it does not, set Lighting > Technology to
	"Future" by hand in the Properties panel.
]]

local Lighting = game:GetService("Lighting")

local LightingSetup = {}

LightingSetup.Palette = table.freeze({
	NightBlue = Color3.fromRGB(18, 22, 52),
	DeepViolet = Color3.fromRGB(58, 38, 104),
	NebulaViolet = Color3.fromRGB(140, 96, 210),
	AuroraTeal = Color3.fromRGB(88, 232, 214),
	WarmGold = Color3.fromRGB(255, 196, 120),
	HazeLavender = Color3.fromRGB(122, 98, 168),
})

local P = LightingSetup.Palette

local function findOrCreate(className: string, name: string): Instance
	local existing = Lighting:FindFirstChild(name)
	if existing and existing.ClassName == className then
		return existing
	end
	local instance = Instance.new(className)
	instance.Name = name
	instance.Parent = Lighting
	return instance
end

local function setProps(instance: Instance, props: { [string]: any })
	for key, value in props do
		local ok, err = pcall(function()
			(instance :: any)[key] = value
		end)
		if not ok then
			warn(string.format("[ASTREIA.LightingSetup] %s.%s : %s", instance.Name, key, tostring(err)))
		end
	end
end

function LightingSetup.Apply()
	-- Future lighting (may require manual setting outside the Command Bar).
	pcall(function()
		(Lighting :: any).Technology = Enum.Technology.Future
	end)

	setProps(Lighting, {
		-- Sun just below the horizon: long warm light, deep blue sky.
		ClockTime = 18.35,
		GeographicLatitude = 23,
		Brightness = 1.95,
		-- Lifted with WeatherVisuals (same values as its TwilightCalm look): the ambient terms light the whole world.
		Ambient = Color3.fromRGB(85, 74, 144),
		OutdoorAmbient = Color3.fromRGB(135, 116, 207),
		ColorShift_Top = Color3.fromRGB(255, 186, 120),
		ColorShift_Bottom = Color3.fromRGB(70, 60, 140),
		EnvironmentDiffuseScale = 1,
		EnvironmentSpecularScale = 0.7,
		ExposureCompensation = 0.4,
		GlobalShadows = true,
		ShadowSoftness = 0.35,
		FogEnd = 100000,
	})

	-- Atmosphere: soft lavender haze that hides the void below the islands.
	local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere") or findOrCreate("Atmosphere", "AstreiaAtmosphere")
	setProps(atmosphere, {
		Density = 0.36,
		Offset = 0.22,
		Color = P.HazeLavender,
		Decay = Color3.fromRGB(64, 46, 120),
		Glare = 0.45,
		Haze = 1.9,
	})

	-- Sky: keep any custom skybox textures, only tune the celestial settings.
	local sky = Lighting:FindFirstChildOfClass("Sky") or findOrCreate("Sky", "AstreiaSky")
	setProps(sky, {
		StarCount = 5000,
		CelestialBodiesShown = true,
		SunAngularSize = 14,
		MoonAngularSize = 13,
	})

	-- Bloom: neon flowers, crystals and lanterns softly bleed light.
	setProps(findOrCreate("BloomEffect", "AstreiaBloom"), {
		Enabled = true,
		-- Controlled threshold & intensity so emissive accents stay crisp and cozy.
		Intensity = 0.25,
		Size = 20,
		Threshold = 1.42,
	})

	-- Colour grading: balanced twilight palette, gentle contrast and low saturation.
	setProps(findOrCreate("ColorCorrectionEffect", "AstreiaGrade"), {
		Enabled = true,
		Brightness = 0.01,
		Contrast = 0.08,
		Saturation = 0.04,
		TintColor = Color3.fromRGB(238, 234, 250),
	})

	-- Sun rays from the low golden sun.
	setProps(findOrCreate("SunRaysEffect", "AstreiaSunRays"), {
		Enabled = true,
		Intensity = 0.05,
		Spread = 0.65,
	})

	-- Very light depth haze on distant islands.
	setProps(findOrCreate("DepthOfFieldEffect", "AstreiaDepth"), {
		Enabled = true,
		FarIntensity = 0.12,
		FocusDistance = 120,
		InFocusRadius = 140,
		NearIntensity = 0,
	})

	print("[ASTREIA.LightingSetup] Lighting crépusculaire appliqué.")
end

-- Removes the Astreia-named effects (keeps Atmosphere / Sky).
function LightingSetup.Remove()
	for _, name in { "AstreiaBloom", "AstreiaGrade", "AstreiaSunRays", "AstreiaDepth" } do
		local instance = Lighting:FindFirstChild(name)
		if instance then
			instance:Destroy()
		end
	end
end

return LightingSetup
