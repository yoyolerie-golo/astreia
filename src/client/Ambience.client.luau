--!strict
--[[
	ASTREIA - Ambience (Phase 1)
	- Crossfades the background music to the active weather's loop.
	- Starts the ambient beds (wind, chimes).
	- Plays a stinger on weather transitions.
	- Gently tints the LOCAL Lighting toward the weather palette
	  (Config.WeathersById[id].AmbientColor / AtmosphereColor).

	Lighting is only tweened, never created: an Atmosphere is touched only if the
	level designer placed one in Studio. Set APPLY_WEATHER_LIGHTING = false to
	leave the Studio lighting completely untouched.
]]

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))

local Modules = script.Parent:WaitForChild("Modules")
local ClientState = require(Modules:WaitForChild("ClientState"))
local Audio = require(Modules:WaitForChild("Audio"))

-- Lighting is now owned by WeatherVisuals.client (V3); Ambience keeps the music.
local APPLY_WEATHER_LIGHTING = false
local LIGHTING_TRANSITION_SECONDS = 6
-- How far the Studio colours are pulled toward the weather palette (0..1).
local LIGHTING_BLEND = 0.55

-- Remember the designer's original values so blends never drift over time.
local baseOutdoorAmbient = Lighting.OutdoorAmbient
local baseAmbient = Lighting.Ambient
local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere")
local baseAtmosphereColor = if atmosphere then atmosphere.Color else nil
local baseAtmosphereDecay = if atmosphere then atmosphere.Decay else nil

local function applyLighting(cfg: Types.WeatherConfig, instant: boolean)
	if not APPLY_WEATHER_LIGHTING then
		return
	end
	local info = TweenInfo.new(if instant then 0 else LIGHTING_TRANSITION_SECONDS, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)

	TweenService:Create(Lighting, info, {
		OutdoorAmbient = baseOutdoorAmbient:Lerp(cfg.AmbientColor, LIGHTING_BLEND),
		Ambient = baseAmbient:Lerp(cfg.AmbientColor, LIGHTING_BLEND * 0.6),
	}):Play()

	if atmosphere and baseAtmosphereColor and baseAtmosphereDecay then
		TweenService:Create(atmosphere, info, {
			Color = baseAtmosphereColor:Lerp(cfg.AtmosphereColor, LIGHTING_BLEND),
			Decay = baseAtmosphereDecay:Lerp(cfg.AmbientColor, LIGHTING_BLEND * 0.5),
		}):Play()
	end
end

local function onWeather(state: Types.WeatherState, isInitial: boolean)
	local cfg = Config.WeathersById[state.WeatherId]
	if not cfg then
		return
	end
	Audio.SetMusic(state.WeatherId)
	applyLighting(cfg, isInitial)
	if not isInitial then
		Audio.PlayStinger("WeatherChange")
		Audio.Duck(4, 0.4)
	end
end

ClientState.WeatherChanged:Connect(onWeather)

Audio.StartAmbience()

local existing = ClientState.GetWeather()
if existing then
	onWeather(existing, true)
else
	-- Before the server answers, play the default twilight loop.
	Audio.SetMusic("TwilightCalm")
end

ClientState.Start()
