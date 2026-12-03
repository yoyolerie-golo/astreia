--!strict
--[[
	ASTREIA - Client sound asset table
	An empty string means "not configured": the sound is silently skipped.

	Every id below is a free Creator Store asset from the Roblox-licensed
	catalogue (no upload needed): music by APMOfficial (APM Music), effects by
	ProSoundEffects (Pro Sound Effects). The trailing comment is the asset name
	in the Creator Store, to audition or swap it from the Toolbox.

	Roblox does not normalise loudness: picks were level-matched in a playtest
	(Sound.PlaybackLoudness), so measure a replacement before swapping it in.
]]

local SoundIds = {
	-- Background music, one loop per weather (crossfaded by Ambience.client).
	Music = {
		TwilightCalm = "rbxassetid://9045755059", -- APM "Lost in Thought (b)", pensive piano, 119 s
		MeteorShower = "rbxassetid://9044720271", -- APM "Dream State (c)", sparkling cascading synths, 156 s
		AuroraBorealis = "rbxassetid://9038196090", -- APM "Aurora" (Ambient Mix), 160 s
		BloodMoon = "rbxassetid://9039650215", -- APM "Mercury Lake 1", resonant delayed chimes, 193 s
	},

	-- Per-track volume trim (default 1) for loops mastered louder than TwilightCalm.
	MusicVolume = {
		MeteorShower = 0.4,
		BloodMoon = 0.6,
	} :: { [string]: number },

	-- Ambient beds layered under the music.
	Ambience = {
		Wind = "rbxassetid://9113286969", -- PSE "Barstow Wind Light Blustery Low Howl 2", 37 s
		Chimes = "rbxassetid://9120751110", -- PSE "Wind Chimes 3", scattered glass and ceramic ringing, 25 s
	},

	-- 3D world sounds (played at the star's position).
	World = {
		StarFall = "rbxassetid://9125647866", -- PSE "Magic Zoom Up Sharp Tubular Whoosh", 1.2 s (the fall lasts 1.15 s)
		StarLand = "rbxassetid://9126073302", -- PSE "Synth Sparkle Tone High Pitch Bell Tone Ding Ring", 1.6 s
	},

	-- One-shot stingers.
	Stingers = {
		WeatherChange = "rbxassetid://9116409574", -- PSE "Magic Swirling Tone 1", 3.2 s
		RareDiscovery = "rbxassetid://9125644323", -- PSE "Magic Twirling Small High Pitch Spinning Chime", 2.8 s
		MythicAwaken = "rbxassetid://9042206081", -- APM "Magical Memories (sting)", 6 s (MythicCutscene cuts at 8 s)
	},

	-- UI feedback.
	UI = {
		Click = "rbxassetid://9119976006", -- PSE "Temple Blocks Impact Single Soft Strikes 1"
		Hover = "rbxassetid://9119703221", -- PSE "Swish Paddle Swish Soft Various Versions 14" (quiet on purpose)
		Open = "rbxassetid://9119705102", -- PSE "Swish Paddle Swish Some Hard Some Soft 12"
		Close = "rbxassetid://9119704412", -- PSE "Swish Paddle Swish Some Hard Some Soft 2"
		Gain = "rbxassetid://9126076030", -- PSE "Synth Sparkle Tone ... Ping"
		Denied = "rbxassetid://9126161628", -- PSE "Violin String Pluck ... Muted", 0.9 s
		Toast = "rbxassetid://9126073953", -- PSE "Synth Sparkle Tone ... Ding, Glassy"

		-- Catch minigame (Phase 2)
		CatchOpen = "rbxassetid://9119705102", -- PSE "Swish Paddle Swish Some Hard Some Soft 12"
		CatchHit = "rbxassetid://9119834248", -- PSE "Synth Sparkle Tone High Pitch Tone Burst 4"
		CatchPerfect = "rbxassetid://9126071452", -- PSE "Synth Sparkle Tone High Pitch Bell Tone Burst"
		CatchMiss = "rbxassetid://9126162411", -- PSE "Violin String Pluck ... Muted", 1.0 s
		CatchSeal = "rbxassetid://9125644410", -- PSE "Magic Twirling Small High Pitch Spinning Chime", 2.1 s
		CatchSuccess = "rbxassetid://9126072698", -- PSE "Synth Sparkle Tone High Pitch Bell Tone Ding Ring", 2.3 s
		CatchFail = "rbxassetid://9125425927", -- PSE "Cascading Tones Falling Beeps"

		-- Gacha reveal (Phase 3)
		GachaRoll = "rbxassetid://9119705102", -- PSE "Swish Paddle Swish Some Hard Some Soft 12"
		GachaBuild = "rbxassetid://9114369623", -- PSE "Fairy Dust 1", 4.5 s shimmer while the orb charges
		GachaReveal = "rbxassetid://9126073001", -- PSE "Synth Sparkle Tone High Pitch Bell Tone Ding"
		GachaCardFlip = "rbxassetid://9119703087", -- PSE "Swish Paddle Swish Soft Various Versions 10"
		GachaRare = "rbxassetid://9125644661", -- PSE "Magic Twirling Small High Pitch Spinning Chime", 2.5 s (Epic+)
		GachaLegendary = "rbxassetid://9039420865", -- APM "Something Magical (sting)" (Legendary / Mythic)
		-- Cinematic reveal (V4). TODO PROD: replace with dedicated assets.
		GachaCardWhoosh = "rbxassetid://9119704412", -- TODO PROD airy whoosh as face-down cards fly in (placeholder: PSE swish)
		GachaFlipImpact = "rbxassetid://9126071452", -- TODO PROD magic "boom" / celestial bells on the flip flash (placeholder: bell tone burst)
		GachaEpicChord = "rbxassetid://9125644323", -- TODO PROD long shimmering chord for Epic+ (placeholder: spinning chime)
	},
}

return SoundIds
