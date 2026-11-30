--!strict
--[[
	ASTREIA - Client Audio
	Owns three local SoundGroups under SoundService (Music, Ambience, UI) and
	exposes:
		Audio.PlayUI("Click")                  -- one-shot UI feedback
		Audio.PlayStinger("WeatherChange")     -- one-shot event stinger
		Audio.SetMusic("BloodMoon")            -- crossfade to that weather loop
		Audio.StartAmbience()                  -- wind/chimes beds
		Audio.SetMusicMuted(true) / ToggleMusicMuted()

	Everything is created locally (never replicated) and every sound whose id is
	empty in SoundIds is skipped without error.
]]

local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local SoundIds = require(script.Parent.SoundIds)
local Signal = require(script.Parent.Signal)
local Settings = require(script.Parent.Settings)

local MUSIC_VOLUME = 0.35
local AMBIENCE_VOLUME = 0.25
local UI_VOLUME = 0.5
local CROSSFADE_SECONDS = 3

local Audio = {}
Audio.MusicMutedChanged = Signal.new() :: Signal.Signal<boolean>

local folder: Folder? = nil
local groups: { [string]: SoundGroup } = {}
local uiCache: { [string]: Sound } = {}
local currentMusic: Sound? = nil
local currentMusicKey: string? = nil
local musicMuted = false

local BASE_VOLUMES: { [string]: number } = { Music = MUSIC_VOLUME, Ambience = AMBIENCE_VOLUME, UI = UI_VOLUME }

-- Base volume of a group x the player's slider (Settings "<Group>Volume").
local function groupTarget(name: string): number
	local slider = Settings.get((name .. "Volume") :: any)
	local factor = if type(slider) == "number" then slider else 1
	if name == "Music" and musicMuted then
		return 0
	end
	return (BASE_VOLUMES[name] or 0.5) * factor
end

local function ensureSetup(): Folder
	if folder then
		return folder
	end

	local root = Instance.new("Folder")
	root.Name = "AstreiaClientAudio"
	root.Parent = SoundService
	folder = root

	for name in BASE_VOLUMES do
		local group = Instance.new("SoundGroup")
		group.Name = name
		group.Volume = groupTarget(name)
		group.Parent = root
		groups[name] = group
	end

	return root
end

local function makeSound(id: string, groupName: string, looped: boolean): Sound?
	if id == "" then
		return nil
	end
	local root = ensureSetup()
	local sound = Instance.new("Sound")
	sound.SoundId = id
	sound.Looped = looped
	sound.SoundGroup = groups[groupName]
	sound.Parent = root
	return sound
end

function Audio.PlayUI(name: string, pitch: number?)
	local id = (SoundIds.UI :: any)[name]
	if type(id) ~= "string" or id == "" then
		return
	end

	local sound = uiCache[name]
	if not sound then
		local created = makeSound(id, "UI", false)
		if not created then
			return
		end
		sound = created
		uiCache[name] = created
	end

	-- PlaybackSpeed jitter keeps repeated clicks from sounding robotic.
	sound.PlaybackSpeed = pitch or (0.96 + math.random() * 0.08)
	sound.TimePosition = 0
	sound:Play()
end

function Audio.PlayStinger(name: string)
	local id = (SoundIds.Stingers :: any)[name]
	if type(id) ~= "string" then
		return
	end
	local sound = makeSound(id, "Ambience", false)
	if not sound then
		return
	end
	sound.Volume = 1
	sound:Play()
	sound.Ended:Once(function()
		sound:Destroy()
	end)
end

local function fadeOutAndDestroy(sound: Sound)
	local tween = TweenService:Create(sound, TweenInfo.new(CROSSFADE_SECONDS, Enum.EasingStyle.Sine), { Volume = 0 })
	tween.Completed:Once(function()
		sound:Destroy()
	end)
	tween:Play()
end

function Audio.SetMusic(key: string)
	if currentMusicKey == key then
		return
	end
	currentMusicKey = key

	if currentMusic then
		fadeOutAndDestroy(currentMusic)
		currentMusic = nil
	end

	local id = (SoundIds.Music :: any)[key]
	if type(id) ~= "string" then
		return
	end
	local sound = makeSound(id, "Music", true)
	if not sound then
		return
	end

	sound.Volume = 0
	sound:Play()
	local volume = SoundIds.MusicVolume[key] or 1
	TweenService:Create(sound, TweenInfo.new(CROSSFADE_SECONDS, Enum.EasingStyle.Sine), { Volume = volume }):Play()
	currentMusic = sound
end

local ambienceStarted = false
function Audio.StartAmbience()
	if ambienceStarted then
		return
	end
	ambienceStarted = true

	for _, id in SoundIds.Ambience :: { [string]: string } do
		local sound = makeSound(id, "Ambience", true)
		if sound then
			sound.Volume = 0
			sound:Play()
			TweenService:Create(sound, TweenInfo.new(4, Enum.EasingStyle.Sine), { Volume = 1 }):Play()
		end
	end
end

-- Briefly lowers the music under a big moment (gacha reveal, rare catch).
function Audio.Duck(seconds: number, amount: number?)
	ensureSetup()
	local group = groups.Music
	if not group or musicMuted then
		return
	end
	local target = groupTarget("Music") * (1 - (amount or 0.6))
	TweenService:Create(group, TweenInfo.new(0.3), { Volume = target }):Play()
	task.delay(seconds, function()
		if not musicMuted then
			TweenService:Create(group, TweenInfo.new(1.2), { Volume = groupTarget("Music") }):Play()
		end
	end)
end

function Audio.SetMusicMuted(muted: boolean)
	ensureSetup()
	musicMuted = muted
	TweenService:Create(groups.Music, TweenInfo.new(0.6), { Volume = groupTarget("Music") }):Play()
	Audio.MusicMutedChanged:Fire(muted)
end

function Audio.ToggleMusicMuted()
	Audio.SetMusicMuted(not musicMuted)
end

-- Restores a group's volume after the player moves a slider.
Settings.Changed:Connect(function(key: string)
	local name = string.match(key, "^(%a+)Volume$")
	if name and BASE_VOLUMES[name] then
		ensureSetup()
		local group = groups[name]
		if group then
			TweenService:Create(group, TweenInfo.new(0.2), { Volume = groupTarget(name) }):Play()
		end
	end
end)

function Audio.IsMusicMuted(): boolean
	return musicMuted
end

return Audio
