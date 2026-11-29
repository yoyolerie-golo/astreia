--!strict
--[[
	ASTREIA - Client settings (Phase 4)
	Local, per-session preferences. Not saved to the DataStore (the server
	profile has no settings field); they reset when the player rejoins.

		Settings.get("ReducedMotion")
		Settings.set("MusicVolume", 0.5)
		Settings.Changed:Connect(function(key, value) ... end)
]]

local Signal = require(script.Parent.Signal)

export type Key = "MusicVolume" | "AmbienceVolume" | "UIVolume" | "ReducedMotion" | "ShowStarMarkers"

local values: { [string]: any } = {
	MusicVolume = 1,
	AmbienceVolume = 1,
	UIVolume = 1,
	ReducedMotion = false,
	ShowStarMarkers = true,
}

local Settings = {}
Settings.Changed = Signal.new() :: Signal.Signal<Key, any>

function Settings.get(key: Key): any
	return values[key]
end

function Settings.set(key: Key, value: any)
	if values[key] == value then
		return
	end
	values[key] = value
	Settings.Changed:Fire(key, value)
end

-- Shortcut used by every flash / shake / camera move.
function Settings.reducedMotion(): boolean
	return values.ReducedMotion == true
end

return Settings
