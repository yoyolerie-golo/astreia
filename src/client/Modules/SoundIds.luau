--!strict
--[[
	ASTREIA - Client sound asset table
	Fill in your own uploaded / licensed audio asset ids ("rbxassetid://123...").
	An empty string means "not configured": the sound is silently skipped, so the
	game runs fine before any audio is uploaded.

	The UI defaults below point to sounds bundled with the Roblox client
	(rbxasset://sounds/...). Replace them with cozier ones when you have them.
]]

local SoundIds = {
	-- Background music, one loop per weather (crossfaded by Ambience.client).
	Music = {
		TwilightCalm = "",
		MeteorShower = "",
		AuroraBorealis = "",
		BloodMoon = "",
	},

	-- Ambient beds layered under the music.
	Ambience = {
		Wind = "", -- soft high-altitude wind loop
		Chimes = "", -- sparse wind chimes loop
	},

	-- 3D world sounds (played at the star's position).
	World = {
		StarFall = "", -- whoosh while a shooting star falls
		StarLand = "", -- soft chime when it lands
	},

	-- One-shot stingers.
	Stingers = {
		WeatherChange = "",
		RareDiscovery = "",
		MythicAwaken = "", -- epic crystalline swell for the Mythic cutscene
	},

	-- UI feedback.
	UI = {
		Click = "rbxasset://sounds/button.wav",
		Hover = "",
		Open = "rbxasset://sounds/swoosh.wav",
		Close = "",
		Gain = "rbxasset://sounds/electronicpingshort.wav",
		Denied = "",
		Toast = "",

		-- Catch minigame (Phase 2)
		CatchOpen = "rbxasset://sounds/swoosh.wav",
		CatchHit = "rbxasset://sounds/electronicpingshort.wav",
		CatchPerfect = "rbxasset://sounds/electronicpingshort.wav",
		CatchMiss = "",
		CatchSeal = "",
		CatchSuccess = "",
		CatchFail = "",

		-- Gacha reveal (Phase 3)
		GachaRoll = "rbxasset://sounds/swoosh.wav",
		GachaBuild = "", -- rising shimmer, played while the orb charges
		GachaReveal = "rbxasset://sounds/electronicpingshort.wav",
		GachaCardFlip = "rbxasset://sounds/button.wav",
		GachaRare = "", -- Epic+ reveal
		GachaLegendary = "", -- Legendary / Mythic reveal
	},
}

return SoundIds
