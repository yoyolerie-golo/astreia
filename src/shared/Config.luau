--!strict
--[[
	ASTREIA - Immutable Game Configuration
	Contains rarities, 10 stars/auras, 4 mutations, 4 weather states,
	equipment (nets & lanterns), islands, and global gameplay/gacha constants.
	ReplicatedStorage.Shared.Config
]]

local Types = require(script.Parent.Types)

export type RarityId = Types.RarityId
export type StarId = Types.StarId
export type MutationId = Types.MutationId
export type WeatherId = Types.WeatherId
export type IslandId = Types.IslandId
export type EquipmentId = Types.EquipmentId
export type TitleId = Types.TitleId
export type IndexMilestoneId = Types.IndexMilestoneId
export type DailyQuestEventType = Types.DailyQuestEventType
export type GamepassKey = Types.GamepassKey
export type DevProductKey = Types.DevProductKey
export type RarityConfig = Types.RarityConfig
export type StarConfig = Types.StarConfig
export type MutationConfig = Types.MutationConfig
export type WeatherConfig = Types.WeatherConfig
export type EquipmentConfig = Types.EquipmentConfig
export type IslandConfig = Types.IslandConfig
export type TitleConfig = Types.TitleConfig
export type IndexMilestoneConfig = Types.IndexMilestoneConfig
export type DailyQuestConfig = Types.DailyQuestConfig
export type GamepassConfig = Types.GamepassConfig
export type DevProductConfig = Types.DevProductConfig
export type DailyLoginRewardConfig = Types.DailyLoginRewardConfig
export type PromoCodeConfig = Types.PromoCodeConfig
export type ActiveBoostEntry = Types.ActiveBoostEntry
export type TutorialStepId = Types.TutorialStepId
export type TutorialStepConfig = Types.TutorialStepConfig
export type ForgeRecipeId = Types.ForgeRecipeId
export type ForgeRecipeConfig = Types.ForgeRecipeConfig
export type AfkZoneConfig = Types.AfkZoneConfig
export type BadgeKey = Types.BadgeKey
export type BadgeConfig = Types.BadgeConfig
export type RitualConfig = Types.RitualConfig
export type GoldenHourConfig = Types.GoldenHourConfig

local function deepFreeze<T>(value: T): T
	if type(value) ~= "table" then
		return value
	end

	local tbl = (value :: any) :: { [any]: any }
	for _, child in pairs(tbl) do
		if type(child) == "table" and not table.isfrozen(child) then
			deepFreeze(child)
		end
	end

	if not table.isfrozen(tbl) then
		table.freeze(tbl)
	end

	return value
end

-- ============================================================================
-- 1. Rarities (6 Tiers: Common -> Mythic)
-- ============================================================================

local Rarities: { RarityConfig } = {
	{
		Id = "Common",
		DisplayName = "Commun",
		Order = 1,
		Color = Color3.fromRGB(205, 214, 232),
		GlowColor = Color3.fromRGB(230, 236, 250),
		Weight = 8200,
		ValueMultiplier = 1.0,
		AuraTier = 1,
		AnnounceGlobally = false,
	},
	{
		Id = "Uncommon",
		DisplayName = "Inhabituel",
		Order = 2,
		Color = Color3.fromRGB(122, 214, 180),
		GlowColor = Color3.fromRGB(168, 245, 214),
		Weight = 1900,
		ValueMultiplier = 1.35,
		AuraTier = 2,
		AnnounceGlobally = false,
	},
	{
		Id = "Rare",
		DisplayName = "Rare",
		Order = 3,
		Color = Color3.fromRGB(102, 178, 255),
		GlowColor = Color3.fromRGB(158, 212, 255),
		Weight = 430,
		ValueMultiplier = 1.9,
		AuraTier = 3,
		AnnounceGlobally = false,
	},
	{
		Id = "Epic",
		DisplayName = "Épique",
		Order = 4,
		Color = Color3.fromRGB(192, 128, 255),
		GlowColor = Color3.fromRGB(224, 178, 255),
		Weight = 70,
		ValueMultiplier = 3.0,
		AuraTier = 4,
		AnnounceGlobally = false,
	},
	{
		Id = "Legendary",
		DisplayName = "Légendaire",
		Order = 5,
		Color = Color3.fromRGB(255, 198, 92),
		GlowColor = Color3.fromRGB(255, 232, 160),
		Weight = 4,
		ValueMultiplier = 6.0,
		AuraTier = 5,
		AnnounceGlobally = true,
	},
	{
		Id = "Mythic",
		DisplayName = "Mythique",
		Order = 6,
		Color = Color3.fromRGB(255, 118, 196),
		GlowColor = Color3.fromRGB(255, 196, 245),
		Weight = 1,
		ValueMultiplier = 12.0,
		AuraTier = 6,
		AnnounceGlobally = true,
	},
}

-- ============================================================================
-- 2. Stars & Auras (Exactly 10 Stars from Common to Mythic)
-- ============================================================================

local Stars: { StarConfig } = {
	-- Common (2)
	{
		Id = "DawnSpark",
		DisplayName = "Éclat d'Aube",
		Rarity = "Common",
		Weight = 5000,
		DisplayOdds = "1 sur 2",
		BaseStardust = 12,
		CatchDifficulty = 0.15,
		MinCatchDuration = 1.8,
		MaxCatchDuration = 10.0,
		AuraColor = Color3.fromRGB(255, 214, 176),
		SecondaryColor = Color3.fromRGB(255, 242, 224),
		Biomes = { "SanctuaryIsle", "WhisperingAtoll", "CelestialSpire" },
		PreferredWeather = "TwilightCalm",
		Description = "Une douce étincelle née des premières lueurs rosées du crépuscule.",
	},
	{
		Id = "TwilightMote",
		DisplayName = "Luciole du Crépuscule",
		Rarity = "Common",
		Weight = 3200,
		DisplayOdds = "1 sur 3",
		BaseStardust = 18,
		CatchDifficulty = 0.22,
		MinCatchDuration = 2.0,
		MaxCatchDuration = 10.5,
		AuraColor = Color3.fromRGB(178, 196, 245),
		SecondaryColor = Color3.fromRGB(224, 232, 255),
		Biomes = { "SanctuaryIsle", "WhisperingAtoll" },
		PreferredWeather = "TwilightCalm",
		Description = "Un grain de lumière paresseux qui danse au ras des herbes argentées.",
	},

	-- Uncommon (2)
	{
		Id = "VesperaTear",
		DisplayName = "Larme de Vespéra",
		Rarity = "Uncommon",
		Weight = 1200,
		DisplayOdds = "1 sur 8",
		BaseStardust = 38,
		CatchDifficulty = 0.35,
		MinCatchDuration = 2.4,
		MaxCatchDuration = 12.0,
		AuraColor = Color3.fromRGB(118, 222, 196),
		SecondaryColor = Color3.fromRGB(176, 248, 234),
		Biomes = { "SanctuaryIsle", "WhisperingAtoll" },
		PreferredWeather = "TwilightCalm",
		Description = "Une goutte de rosée stellaire cristallisée en tombant des nuages violets.",
	},
	{
		Id = "NimbusWhisper",
		DisplayName = "Souffle de Nimbus",
		Rarity = "Uncommon",
		Weight = 700,
		DisplayOdds = "1 sur 14",
		BaseStardust = 55,
		CatchDifficulty = 0.42,
		MinCatchDuration = 2.6,
		MaxCatchDuration = 12.5,
		AuraColor = Color3.fromRGB(154, 212, 255),
		SecondaryColor = Color3.fromRGB(226, 244, 255),
		Biomes = { "WhisperingAtoll", "CelestialSpire" },
		PreferredWeather = "MeteorShower",
		Description = "Un tourbillon de brume lumineuse qui fredonne au gré des vents d'altitude.",
	},

	-- Rare (2)
	{
		Id = "BorealShard",
		DisplayName = "Éclat Boréal",
		Rarity = "Rare",
		Weight = 280,
		DisplayOdds = "1 sur 35",
		BaseStardust = 120,
		CatchDifficulty = 0.55,
		MinCatchDuration = 3.0,
		MaxCatchDuration = 14.0,
		AuraColor = Color3.fromRGB(88, 232, 214),
		SecondaryColor = Color3.fromRGB(124, 152, 255),
		Biomes = { "WhisperingAtoll", "CelestialSpire" },
		PreferredWeather = "AuroraBorealis",
		Description = "Un fragment d'aurore figé en cristal, vibrant d'ondes turquoise et indigo.",
	},
	{
		Id = "SolsticeFlame",
		DisplayName = "Flamme du Solstice",
		Rarity = "Rare",
		Weight = 150,
		DisplayOdds = "1 sur 65",
		BaseStardust = 185,
		CatchDifficulty = 0.62,
		MinCatchDuration = 3.2,
		MaxCatchDuration = 14.5,
		AuraColor = Color3.fromRGB(255, 164, 96),
		SecondaryColor = Color3.fromRGB(255, 224, 138),
		Biomes = { "SanctuaryIsle", "CelestialSpire" },
		PreferredWeather = "MeteorShower",
		Description = "Une braise solaire apaisée qui réchauffe les lanternes des veilleurs d'étoiles.",
	},

	-- Epic (2)
	{
		Id = "NebulaVeil",
		DisplayName = "Voile de Nébuleuse",
		Rarity = "Epic",
		Weight = 50,
		DisplayOdds = "1 sur 200",
		BaseStardust = 420,
		CatchDifficulty = 0.72,
		MinCatchDuration = 3.6,
		MaxCatchDuration = 16.0,
		AuraColor = Color3.fromRGB(186, 114, 255),
		SecondaryColor = Color3.fromRGB(255, 146, 214),
		Biomes = { "WhisperingAtoll", "CelestialSpire" },
		PreferredWeather = "AuroraBorealis",
		Description = "Un ruban de poussière cosmique tissé aux confins des galaxies endormies.",
	},
	{
		Id = "EclipseCrown",
		DisplayName = "Couronne d'Éclipse",
		Rarity = "Epic",
		Weight = 20,
		DisplayOdds = "1 sur 500",
		BaseStardust = 750,
		CatchDifficulty = 0.80,
		MinCatchDuration = 4.0,
		MaxCatchDuration = 16.5,
		AuraColor = Color3.fromRGB(235, 92, 138),
		SecondaryColor = Color3.fromRGB(255, 206, 128),
		Biomes = { "CelestialSpire" },
		PreferredWeather = "BloodMoon",
		Description = "Un anneau d'or sombre né lorsque la lune embrasse l'horizon écarlate.",
	},

	-- Legendary (1)
	{
		Id = "AstralSovereign",
		DisplayName = "Souveraine Astrale",
		Rarity = "Legendary",
		Weight = 4,
		DisplayOdds = "1 sur 2 500",
		BaseStardust = 2400,
		CatchDifficulty = 0.88,
		MinCatchDuration = 4.5,
		MaxCatchDuration = 17.5,
		AuraColor = Color3.fromRGB(255, 208, 102),
		SecondaryColor = Color3.fromRGB(178, 142, 255),
		Biomes = { "CelestialSpire", "WhisperingAtoll" },
		PreferredWeather = "AuroraBorealis",
		Description = "Une constellation royale descendue sur les îles flottantes, drapée d'un halo d'or stellaire.",
	},

	-- Mythic (1)
	{
		Id = "AstreiaHeart",
		DisplayName = "Cœur d'Astreia",
		Rarity = "Mythic",
		Weight = 1,
		DisplayOdds = "1 sur 10 000",
		BaseStardust = 8500,
		CatchDifficulty = 0.95,
		MinCatchDuration = 5.0,
		MaxCatchDuration = 18.0,
		AuraColor = Color3.fromRGB(255, 128, 212),
		SecondaryColor = Color3.fromRGB(132, 242, 255),
		Biomes = { "SanctuaryIsle", "WhisperingAtoll", "CelestialSpire" },
		PreferredWeather = "BloodMoon",
		Description = "L'astre primordial qui maintient l'archipel d'Astreia en suspension dans le crépuscule éternel.",
	},

	-- [TODO PROD] V7 Phase 3: 4 Étoiles Secrètes « Lieu + Météo »
	{
		Id = "SanctuaryVeil",
		DisplayName = "Soupir du Sanctuaire",
		Rarity = "Rare",
		Weight = 450,
		DisplayOdds = "Secret",
		BaseStardust = 210,
		CatchDifficulty = 0.58,
		MinCatchDuration = 3.1,
		MaxCatchDuration = 14.5,
		AuraColor = Color3.fromRGB(168, 224, 255),
		SecondaryColor = Color3.fromRGB(246, 226, 172),
		Biomes = { "SanctuaryIsle" },
		PreferredWeather = "TwilightCalm",
		Description = "Un voile d'argent discret qui n'effleure l'herbe du Sanctuaire que lorsque le crépuscule repose en paix.",
		SecretCondition = {
			RequiredIsland = "SanctuaryIsle",
			RequiredWeather = "TwilightCalm",
			Clue = "Quand le ciel repose en paix au-dessus des lanternes du havre, une lueur timide effleure l'herbe du Sanctuaire.",
		},
	},
	{
		Id = "AtollPrism",
		DisplayName = "Écho des Aurores",
		Rarity = "Epic",
		Weight = 280,
		DisplayOdds = "Secret",
		BaseStardust = 580,
		CatchDifficulty = 0.74,
		MinCatchDuration = 3.7,
		MaxCatchDuration = 16.0,
		AuraColor = Color3.fromRGB(92, 245, 206),
		SecondaryColor = Color3.fromRGB(154, 212, 255),
		Biomes = { "WhisperingAtoll" },
		PreferredWeather = "AuroraBorealis",
		Description = "Un prisme cristallin qui résonne uniquement sur l'Atoll des Murmures sous les voiles d'une aurore boréale.",
		SecretCondition = {
			RequiredIsland = "WhisperingAtoll",
			RequiredWeather = "AuroraBorealis",
			Clue = "Là où murmurent les cristaux turquoise, lorsque les voiles d'émeraude dansent au ciel, l'Atoll répond en écho.",
		},
	},
	{
		Id = "SpireMeteorCore",
		DisplayName = "Cœur de Météore",
		Rarity = "Epic",
		Weight = 260,
		DisplayOdds = "Secret",
		BaseStardust = 660,
		CatchDifficulty = 0.78,
		MinCatchDuration = 3.9,
		MaxCatchDuration = 16.5,
		AuraColor = Color3.fromRGB(255, 168, 92),
		SecondaryColor = Color3.fromRGB(255, 230, 148),
		Biomes = { "CelestialSpire" },
		PreferredWeather = "MeteorShower",
		Description = "Une braise stellaire tombée sur la Flèche Céleste au cœur d'une pluie de météores ardente.",
		SecretCondition = {
			RequiredIsland = "CelestialSpire",
			RequiredWeather = "MeteorShower",
			Clue = "Au sommet le plus proche des nuées ardentes, une braise d'étoile tombe sur la Flèche quand pleuvent les météores.",
		},
	},
	{
		Id = "CrimsonZenith",
		DisplayName = "Zénith Écarlate",
		Rarity = "Legendary",
		Weight = 350,
		DisplayOdds = "Secret",
		BaseStardust = 2800,
		CatchDifficulty = 0.90,
		MinCatchDuration = 4.6,
		MaxCatchDuration = 17.5,
		AuraColor = Color3.fromRGB(238, 86, 120),
		SecondaryColor = Color3.fromRGB(255, 204, 156),
		Biomes = { "CelestialSpire" },
		PreferredWeather = "BloodMoon",
		Description = "La couronne carmin qui ne descend sur la Flèche Céleste que sous le regard souverain de la Lune de Sang.",
		SecretCondition = {
			RequiredIsland = "CelestialSpire",
			RequiredWeather = "BloodMoon",
			Clue = "Sous l'œil carmin de l'astre rouge, seul le plus haut pic de l'archipel attire la couronne du Zénith.",
		},
	},
}

-- ============================================================================
-- 3. Mutations (Exactly 4 Mutations)
-- ============================================================================

local Mutations: { MutationConfig } = {
	{
		Id = "Lunar",
		DisplayName = "Lunaire",
		Chance = 0.10,
		ValueMultiplier = 1.75,
		Color = Color3.fromRGB(196, 218, 255),
		BoostedByWeather = "TwilightCalm",
		Description = "Baignée d'une clarté argentée qui apaise son éclat.",
	},
	{
		Id = "Astral",
		DisplayName = "Astrale",
		Chance = 0.05,
		ValueMultiplier = 2.5,
		Color = Color3.fromRGB(154, 134, 255),
		BoostedByWeather = "MeteorShower",
		Description = "Entourée de runes orbitantes issues de la haute stratosphère.",
	},
	{
		Id = "Prismatic",
		DisplayName = "Prismatique",
		Chance = 0.025,
		ValueMultiplier = 4.0,
		Color = Color3.fromRGB(130, 246, 232),
		BoostedByWeather = "AuroraBorealis",
		Description = "Réfracte toutes les nuances de l'aurore en un prisme chatoyant.",
	},
	{
		Id = "Celestial",
		DisplayName = "Céleste",
		Chance = 0.008,
		ValueMultiplier = 7.5,
		Color = Color3.fromRGB(255, 214, 118),
		BoostedByWeather = "BloodMoon",
		Description = "Bénie par le firmament lui-même, d'une pureté presque irréelle.",
	},
}

-- ============================================================================
-- 4. Global Weather / Celestial Events (4 States)
-- ============================================================================

local Weathers: { WeatherConfig } = {
	{
		Id = "TwilightCalm",
		DisplayName = "Crépuscule Paisible",
		DurationSeconds = 240,
		Weight = 50,
		LuckMultiplier = 1.0,
		SpawnRateMultiplier = 1.0,
		MutationMultiplier = 1.0,
		AtmosphereColor = Color3.fromRGB(122, 98, 168),
		AmbientColor = Color3.fromRGB(72, 58, 108),
		Description = "Un ciel mauve tranquille où les étoiles filantes glissent doucement vers les îles.",
	},
	{
		Id = "MeteorShower",
		DisplayName = "Pluie de Météores",
		DurationSeconds = 150,
		Weight = 25,
		LuckMultiplier = 1.35,
		SpawnRateMultiplier = 2.0,
		MutationMultiplier = 1.4,
		AtmosphereColor = Color3.fromRGB(178, 112, 162),
		AmbientColor = Color3.fromRGB(102, 64, 108),
		Description = "Les cieux s'embrasent d'une nuée d'étoiles filantes qui tombent deux fois plus vite.",
	},
	{
		Id = "AuroraBorealis",
		DisplayName = "Aurore Boréale",
		DurationSeconds = 180,
		Weight = 18,
		LuckMultiplier = 1.65,
		SpawnRateMultiplier = 1.35,
		MutationMultiplier = 2.2,
		AtmosphereColor = Color3.fromRGB(88, 198, 192),
		AmbientColor = Color3.fromRGB(54, 112, 128),
		Description = "Des voiles émeraude et turquoise ondulent au-dessus de l'archipel, favorisant les mutations.",
	},
	{
		Id = "BloodMoon",
		DisplayName = "Lune de Sang",
		DurationSeconds = 120,
		Weight = 7,
		LuckMultiplier = 2.5,
		SpawnRateMultiplier = 1.6,
		MutationMultiplier = 3.0,
		AtmosphereColor = Color3.fromRGB(196, 74, 106),
		AmbientColor = Color3.fromRGB(118, 42, 68),
		Description = "Un astre carmin veille sur Astreia, attirant les étoiles les plus rares et célestes.",
	},
}

-- ============================================================================
-- 5. Equipment (4 Nets + 4 Lanterns)
-- ============================================================================

local Nets: { EquipmentConfig } = {
	{
		Id = "StarterNet",
		Category = "Net",
		DisplayName = "Filet d'Osier Stellaire",
		Tier = 1,
		Cost = 0,
		CatchBonus = 0.0,
		LuckMultiplier = 1.0,
		MutationBonus = 0.0,
		RangeBonus = 0,
		TimingZoneBonus = 0.0,
		CatchSpeedMultiplier = 1.0,
		Color = Color3.fromRGB(206, 184, 152),
		Description = "Un filet artisanal léger, parfait pour recueillir ses premiers éclats du crépuscule.",
	},
	{
		Id = "SilkweaveNet",
		Category = "Net",
		DisplayName = "Filet de Soie Lunaire",
		Tier = 2,
		Cost = 250,
		CatchBonus = 0.12,
		LuckMultiplier = 1.15,
		MutationBonus = 0.05,
		RangeBonus = 4,
		TimingZoneBonus = 0.10,
		CatchSpeedMultiplier = 1.12,
		Color = Color3.fromRGB(168, 212, 255),
		Description = "Tissé de fils d'argent souples qui stabilisent les étoiles agitées.",
	},
	{
		Id = "AuroraNet",
		Category = "Net",
		DisplayName = "Filet Tissé d'Aurore",
		Tier = 3,
		Cost = 1200,
		CatchBonus = 0.25,
		LuckMultiplier = 1.45,
		MutationBonus = 0.15,
		RangeBonus = 8,
		TimingZoneBonus = 0.22,
		CatchSpeedMultiplier = 1.25,
		Color = Color3.fromRGB(108, 238, 212),
		Description = "Imprégné de lumière boréale, il élargit la fenêtre de capture et attire les astres rares.",
	},
	{
		Id = "AstreiaNet",
		Category = "Net",
		DisplayName = "Filet du Firmament",
		Tier = 4,
		Cost = 5500,
		CatchBonus = 0.40,
		LuckMultiplier = 2.0,
		MutationBonus = 0.30,
		RangeBonus = 14,
		TimingZoneBonus = 0.35,
		CatchSpeedMultiplier = 1.45,
		Color = Color3.fromRGB(255, 204, 122),
		Description = "Relique des anciens gardiens d'Astreia, capable de saisir même les cœurs mythiques.",
	},
}

local Lanterns: { EquipmentConfig } = {
	{
		Id = "StarterLantern",
		Category = "Lantern",
		DisplayName = "Lanterne de Braise Douce",
		Tier = 1,
		Cost = 0,
		CatchBonus = 0.0,
		LuckMultiplier = 1.0,
		MutationBonus = 0.0,
		RangeBonus = 0,
		TimingZoneBonus = 0.0,
		CatchSpeedMultiplier = 1.0,
		Color = Color3.fromRGB(255, 204, 148),
		Description = "Une petite lanterne chaleureuse qui éclaire vos pas entre les îles flottantes.",
	},
	{
		Id = "AmberLantern",
		Category = "Lantern",
		DisplayName = "Lanterne d'Ambre Crépusculaire",
		Tier = 2,
		Cost = 300,
		CatchBonus = 0.05,
		LuckMultiplier = 1.25,
		MutationBonus = 0.10,
		RangeBonus = 6,
		TimingZoneBonus = 0.05,
		CatchSpeedMultiplier = 1.05,
		Color = Color3.fromRGB(255, 174, 92),
		Description = "Sa flamme dorée attire les étoiles inhabituelles et dévoile leur aura de plus loin.",
	},
	{
		Id = "PrismLantern",
		Category = "Lantern",
		DisplayName = "Lanterne Prismatique",
		Tier = 3,
		Cost = 1500,
		CatchBonus = 0.12,
		LuckMultiplier = 1.60,
		MutationBonus = 0.25,
		RangeBonus = 12,
		TimingZoneBonus = 0.10,
		CatchSpeedMultiplier = 1.12,
		Color = Color3.fromRGB(194, 142, 255),
		Description = "Ses facettes de cristal éveillent les mutations prismatiques lors de la capture.",
	},
	{
		Id = "CelestialLantern",
		Category = "Lantern",
		DisplayName = "Lanterne du Zénith",
		Tier = 4,
		Cost = 6500,
		CatchBonus = 0.20,
		LuckMultiplier = 2.25,
		MutationBonus = 0.45,
		RangeBonus = 20,
		TimingZoneBonus = 0.15,
		CatchSpeedMultiplier = 1.20,
		Color = Color3.fromRGB(255, 144, 214),
		Description = "Renferme une miniature d'étoile éternelle qui démultiplie la chance et les mutations célestes.",
	},
}

-- ============================================================================
-- 6. Floating Islands (3 Named Islands)
-- ============================================================================

local Islands: { IslandConfig } = {
	{
		Id = "SanctuaryIsle",
		DisplayName = "Île du Sanctuaire",
		Center = Vector3.new(0, 60, 0),
		Radius = 90,
		SpawnWeight = 45,
		Description = "Le havre central de l'archipel, bordé de lanternes suspendues et de ponts de bois.",
	},
	{
		Id = "WhisperingAtoll",
		DisplayName = "Atoll des Murmures",
		Center = Vector3.new(220, 95, -160),
		Radius = 75,
		SpawnWeight = 35,
		Description = "Un anneau d'îlots cristallins où les brises portent l'écho des aurores boréales.",
	},
	{
		Id = "CelestialSpire",
		DisplayName = "Flèche Céleste",
		Center = Vector3.new(-210, 140, -240),
		Radius = 65,
		SpawnWeight = 20,
		Description = "Le sommet le plus proche du firmament, refuge privilégié des étoiles épiques et légendaires.",
	},
}

-- ============================================================================
-- 7. Titles, Index Milestones & Daily Quests (V2)
-- ============================================================================

local Titles: { TitleConfig } = {
	{
		Id = "NoviceWatcher",
		DisplayName = "Veilleur Débutant",
		Color = Color3.fromRGB(214, 224, 245),
		GlowColor = Color3.fromRGB(172, 192, 232),
		Description = "Remis à tout voyageur qui pose le pied sur les îles flottantes d'Astreia.",
	},
	{
		Id = "TwilightObserver",
		DisplayName = "Observateur du Crépuscule",
		Color = Color3.fromRGB(154, 220, 255),
		GlowColor = Color3.fromRGB(108, 176, 248),
		Description = "Décerné aux veilleurs ayant catalogué au moins 25 % des étoiles du Codex.",
	},
	{
		Id = "AstralCartographer",
		DisplayName = "Cartographe Astral",
		Color = Color3.fromRGB(204, 148, 255),
		GlowColor = Color3.fromRGB(168, 108, 255),
		Description = "Honoré pour avoir cartographié la moitié de la voûte céleste d'Astreia.",
	},
	{
		Id = "CelestialArchivist",
		DisplayName = "Archiviste Céleste",
		Color = Color3.fromRGB(255, 152, 224),
		GlowColor = Color3.fromRGB(142, 242, 255),
		Description = "Titre suprême réservé à ceux qui ont découvert l'intégralité du Codex stellaire.",
	},
	{
		Id = "GoldenVIP",
		DisplayName = "Gardien Doré",
		Color = Color3.fromRGB(255, 214, 102),
		GlowColor = Color3.fromRGB(255, 238, 168),
		Description = "Emblème lumineux des mécènes et gardiens dorés de l'archipel d'Astreia.",
	},
	{
		Id = "LaunchPioneer",
		DisplayName = "Pionnier d'Astreia",
		Color = Color3.fromRGB(255, 198, 136),
		GlowColor = Color3.fromRGB(255, 234, 186),
		Description = "Titre exclusif des premiers voyageurs ayant célébré le lancement d'Astreia.",
	},
	{
		Id = "DawnKeeper",
		DisplayName = "Gardien de l'Aube",
		Color = Color3.fromRGB(255, 164, 198),
		GlowColor = Color3.fromRGB(255, 224, 148),
		Description = "Récompense spéciale du Jour 7 de présence crépusculaire sur les îles d'Astreia.",
	},
	-- [TODO PROD] V7 Phase 4: Titre exclusif des 10 Fragments d'Histoire
	{
		Id = "StarArchivist",
		DisplayName = "Archiviste des Étoiles",
		Color = Color3.fromRGB(142, 236, 255),
		GlowColor = Color3.fromRGB(214, 188, 255),
		Description = "A recueilli les dix fragments d'histoire dispersés dans l'archipel d'Astreia.",
	},
}

local IndexMilestones: { IndexMilestoneConfig } = {
	{
		Id = "Index25",
		ThresholdPercent = 25,
		RequiredStars = 3,
		DisplayName = "Aube du Codex",
		RewardStardust = 350,
		RewardTitleId = "TwilightObserver",
		LuckMultiplier = 1.10,
		MutationBonus = 0.0,
		Description = "Découvrez 3 étoiles distinctes pour éveiller un premier lien permanent avec le firmament.",
	},
	{
		Id = "Index50",
		ThresholdPercent = 50,
		RequiredStars = 5,
		DisplayName = "Atlas Crépusculaire",
		RewardStardust = 1000,
		RewardTitleId = "AstralCartographer",
		LuckMultiplier = 1.25,
		MutationBonus = 0.08,
		Description = "Découvrez 5 étoiles distinctes pour renforcer durablement votre chance et vos mutations.",
	},
	{
		Id = "Index100",
		ThresholdPercent = 100,
		RequiredStars = 10,
		DisplayName = "Voûte Complète d'Astreia",
		RewardStardust = 3500,
		RewardTitleId = "CelestialArchivist",
		LuckMultiplier = 1.50,
		MutationBonus = 0.20,
		Description = "Complétez les 10 étoiles du Codex pour recevoir la bénédiction permanente d'Astreia.",
	},
}

local DailyQuests: { DailyQuestConfig } = {
	{
		Id = "DailyCatch5",
		Title = "Moisson du Crépuscule",
		Description = "Capturez 5 étoiles filantes sur l'archipel.",
		EventType = "Catch",
		Target = 5,
		RewardStardust = 250,
	},
	{
		Id = "DailyPerfect3",
		Title = "Main de Velours",
		Description = "Réussissez 3 captures parfaites avec votre filet.",
		EventType = "PerfectCatch",
		Target = 3,
		RewardStardust = 400,
	},
	{
		Id = "DailyRare2",
		Title = "Chasseur d'Éclats Rares",
		Description = "Capturez 2 étoiles de rareté Rare ou supérieure.",
		EventType = "CatchRarePlus",
		Target = 2,
		RewardStardust = 500,
	},
	{
		Id = "DailyMutated1",
		Title = "Alchimie Stellaire",
		Description = "Capturez 1 étoile portant une mutation.",
		EventType = "CatchMutated",
		Target = 1,
		RewardStardust = 450,
	},
	{
		Id = "DailyGacha3",
		Title = "Appel des Constellations",
		Description = "Effectuez 3 tirages d'auras au sanctuaire Gacha.",
		EventType = "GachaRoll",
		Target = 3,
		RewardStardust = 300,
	},
	{
		Id = "DailyComet1",
		Title = "Éclat de Comète",
		Description = "Récoltez 1 noyau ou fragment de comète stellaire.",
		EventType = "CometHarvest",
		Target = 1,
		RewardStardust = 450,
	},
}

-- ============================================================================
-- 8. Monetization (Gamepasses, Developer Products & Social Constants - V2 Phase 6)
-- ============================================================================

local Gamepasses: { GamepassConfig } = {
	{
		Key = "DoubleLuck",
		AssetId = 2104774267,
		DisplayName = "Chance x2",
		PriceRobux = 249,
		Description = "Double de façon permanente votre chance lors des captures d'étoiles et des tirages Gacha.",
		LuckMultiplier = 2.0,
	},
	{
		Key = "VIPGolden",
		AssetId = 2104966276,
		DisplayName = "VIP • Gardien Doré",
		PriceRobux = 399,
		Description = "Confère le titre exclusif Gardien Doré, un bonus de chance x1,25 et +25 emplacements dans le sac stellaire.",
		LuckMultiplier = 1.25,
		ExtraInventorySlots = 25,
		RewardTitleId = "GoldenVIP",
	},
	{
		Key = "ExtraStorage50",
		AssetId = 2104696267,
		DisplayName = "Sac Stellaire +50",
		PriceRobux = 149,
		Description = "Agrandit définitivement votre sac d'étoiles de 50 emplacements supplémentaires.",
		ExtraInventorySlots = 50,
	},
	{
		Key = "AutoRollGacha",
		AssetId = 2105278260,
		DisplayName = "Auto-Roll Gacha",
		PriceRobux = 199,
		Description = "Débloque le mode de tirage automatique continu au sanctuaire Gacha.",
		UnlocksAutoRoll = true,
	},
}

local DevProducts: { DevProductConfig } = {
	{
		Key = "ServerMeteorShower",
		ProductId = 3737906847,
		DisplayName = "Pluie de Météores (Serveur)",
		PriceRobux = 99,
		Description = "Déclenche ou place en file une Pluie de Météores pour tout le serveur et offre 1 tirage Gacha gratuit.",
		TriggerWeatherId = "MeteorShower",
		BonusFreeRolls = 1,
	},
	{
		Key = "ServerAuroraBorealis",
		ProductId = 3737906858,
		DisplayName = "Aurore Boréale (Serveur)",
		PriceRobux = 149,
		Description = "Invoque une Aurore Boréale sur tout le serveur (mutations accrues) et offre 1 tirage Gacha gratuit.",
		TriggerWeatherId = "AuroraBorealis",
		BonusFreeRolls = 1,
	},
	{
		Key = "ServerBloodMoon",
		ProductId = 3737906870,
		DisplayName = "Lune de Sang (Serveur)",
		PriceRobux = 249,
		Description = "Invoque la légendaire Lune de Sang pour tout le serveur (chance x2,5, mutations x3) et offre 2 tirages Gacha gratuits.",
		TriggerWeatherId = "BloodMoon",
		BonusFreeRolls = 2,
	},
	{
		Key = "StardustPouchSmall",
		ProductId = 3737906882,
		DisplayName = "Bourse de Stardust (1 500)",
		PriceRobux = 79,
		Description = "Accorde immédiatement 1 500 Stardust pour vos équipements et tirages d'auras.",
		GrantStardust = 1500,
	},
	{
		Key = "StardustPouchLarge",
		ProductId = 3737906889,
		DisplayName = "Coffre de Stardust (5 000)",
		PriceRobux = 199,
		Description = "Accorde immédiatement 5 000 Stardust dans votre réserve stellaire.",
		GrantStardust = 5000,
	},
}

local Social = {
	FriendLuckPerFriend = 0.05,
	MaxFriendLuckBonus = 0.20,
	MaxQueuedWeatherEvents = 5,
}

-- ============================================================================
-- 9. Global Gameplay & Gacha Constants
-- ============================================================================

local Gameplay = {
	SchemaVersion = 3,
	BaseCatchRange = 24,
	MaxActiveStars = 18,
	StarLifetimeSeconds = 75,
	BaseSpawnIntervalSeconds = 6,
	CatchCooldownSeconds = 1.0,
	CatchDurationToleranceSeconds = 2.5,
	PerfectAccuracyThreshold = 0.90,
	PerfectAccuracyBonusMultiplier = 1.25,
	MaxInventoryStars = 200,
	ProfileAutoSaveIntervalSeconds = 120,
	PreferredWeatherStarWeightMultiplier = 1.75,
	WeatherMutationBoostMultiplier = 2.0,
	DailyQuestsPerDay = 3,
	DailyAllCompletedBonusStardust = 500,
	DailyLoginCooldownSeconds = 72000, -- 20h
	DailyLoginStreakWindowSeconds = 172800, -- 48h
}

local Gacha = {
	SingleRollCost = 100,
	MultiRollCount = 10,
	MultiRollCost = 900,
	PityThreshold = 50, -- Guaranteed Epic or better
	HardPityThreshold = 200, -- Guaranteed Legendary or better
	RollCooldownSeconds = 1.2,
	DuplicateAuraStardustRefundRatio = 0.35,
}

-- ============================================================================
-- 9B. Launch & Community Promo Codes (Redeemed once per player - V3 Phase 7)
-- ============================================================================

local PromoCodes: { PromoCodeConfig } = {
	{
		Code = "ASTREIA2026",
		RewardStardust = 500,
		Active = true,
		RewardTitleId = "LaunchPioneer",
		Description = "Code de lancement d'Astreia (+500 Stardust + titre Pionnier d'Astreia).",
	},
	{
		Code = "TWILIGHT",
		RewardStardust = 300,
		Active = true,
		RewardBoostLuck = 1.25,
		RewardBoostDurationSeconds = 300,
		Description = "Bienvenue sous le crépuscule (+300 Stardust + boost Chance x1,25 pendant 5 min).",
	},
	{
		Code = "STARWATCHER",
		RewardStardust = 250,
		Active = true,
		RewardBoostMutation = 0.15,
		RewardBoostDurationSeconds = 300,
		Description = "Offrande des veilleurs d'étoiles (+250 Stardust + boost Mutation +15 % pendant 5 min).",
	},
	{
		Code = "METEOR",
		RewardStardust = 400,
		Active = true,
		RewardBoostLuck = 1.50,
		RewardBoostDurationSeconds = 600,
		Description = "Célébration de la Pluie de Météores (+400 Stardust + boost Chance x1,50 pendant 10 min).",
	},
	-- Like-milestone promo codes (ready to activate: Active = false by default)
	{
		Code = "100LIKES",
		RewardStardust = 400,
		Active = false,
		Description = "Palier 100 Likes atteint ! (+400 Stardust).",
	},
	{
		Code = "500LIKES",
		RewardStardust = 750,
		Active = false,
		RewardBoostLuck = 1.50,
		RewardBoostDurationSeconds = 600,
		Description = "Palier 500 Likes atteint ! (+750 Stardust + boost Chance x1,50 pendant 10 min).",
	},
	{
		Code = "1KLIKES",
		RewardStardust = 1500,
		Active = false,
		RewardBoostLuck = 2.0,
		RewardBoostDurationSeconds = 900,
		Description = "Palier 1 000 Likes atteint ! (+1 500 Stardust + boost Chance x2,0 pendant 15 min).",
	},
}

-- ============================================================================
-- 9C. Daily Login 7-Day Rewards & Admin UserIds (V3 Phase 7)
-- ============================================================================

local DailyLoginRewards: { DailyLoginRewardConfig } = {
	{
		Day = 1,
		DisplayName = "Jour 1 • Première Lueur",
		RewardStardust = 150,
		IsSpecial = false,
		Description = "Une poignée de 150 Stardust pour bien débuter votre veillée crépusculaire.",
	},
	{
		Day = 2,
		DisplayName = "Jour 2 • Brise Stellaire",
		RewardStardust = 250,
		IsSpecial = false,
		Description = "250 Stardust offerts pour votre retour sur l'archipel d'Astreia.",
	},
	{
		Day = 3,
		DisplayName = "Jour 3 • Lanternes Allumées",
		RewardStardust = 400,
		IsSpecial = false,
		Description = "400 Stardust pour renforcer votre équipement et vos tirages d'auras.",
	},
	{
		Day = 4,
		DisplayName = "Jour 4 • Souffle de Chance",
		RewardStardust = 600,
		RewardBoostLuck = 1.25,
		RewardBoostDurationSeconds = 600,
		IsSpecial = false,
		Description = "600 Stardust et un boost temporaire de Chance x1,25 pendant 10 minutes.",
	},
	{
		Day = 5,
		DisplayName = "Jour 5 • Éclat Persistant",
		RewardStardust = 850,
		IsSpecial = false,
		Description = "850 Stardust récompensant votre assiduité sous les étoiles filantes.",
	},
	{
		Day = 6,
		DisplayName = "Jour 6 • Veille d'Aurore",
		RewardStardust = 1100,
		IsSpecial = false,
		Description = "1 100 Stardust à la veille de la grande récompense du septième jour.",
	},
	{
		Day = 7,
		DisplayName = "Jour 7 • Bénédiction de l'Aube",
		RewardStardust = 1500,
		RewardTitleId = "DawnKeeper",
		RewardBoostLuck = 1.50,
		RewardBoostMutation = 0.15,
		RewardBoostDurationSeconds = 1200,
		IsSpecial = true,
		Description = "Récompense spéciale : 1 500 Stardust, titre Gardien de l'Aube et boost Chance x1,50 + Mutation +15 % pendant 20 min.",
	},
}

-- Liste des UserIds supplémentaires autorisés à exécuter les commandes /admin* en production.
-- Note : le créateur de la place (game.CreatorId) et Roblox Studio (RunService:IsStudio())
-- sont déjà autorisés automatiquement en tant qu'administrateurs.
-- Exemple : local AdminUserIds: { number } = { 123456789, 987654321 }
local AdminUserIds: { number } = {}

-- ============================================================================
-- 9D. Trading & Launch / Group Constants (V3 Phase 8)
-- ============================================================================

local Trading = {
	MaxItemsPerSide = 6,
	MaxStardustOffer = 50000,
	InviteTimeoutSeconds = 30,
	ConfirmSafetyDelaySeconds = 2.0,
	TradeCooldownSeconds = 5.0,
}

local Launch = {
	RobloxGroupId = 0,
	GroupMemberLuckMultiplier = 1.10,
	GroupWelcomeStardust = 500,
	LaunchEventActive = true,
	LaunchEventStardustMultiplier = 1.50,
	LaunchEventLabel = "Semaine de Lancement (x1.5 Stardust)",
}

-- ============================================================================
-- 9E. Onboarding Tutorial (3 Steps - V4 Phase 10)
-- ============================================================================

local TutorialSteps: { TutorialStepConfig } = {
	{
		Id = "FirstCatch",
		Order = 1,
		Title = "Première capture",
		Description = "Approche-toi d'une étoile filante sur une île et capture-la avec ton filet.",
	},
	{
		Id = "FirstGacha",
		Order = 2,
		Title = "Premier tirage Gacha",
		Description = "Ouvre l'onglet Vœux (G) et effectue ton premier tirage stellaire.",
	},
	{
		Id = "FirstEquipAura",
		Order = 3,
		Title = "Première aura équipée",
		Description = "Ouvre ton Codex (C) ou ton Sac et équipe une aura débloquée.",
	},
}

local Tutorial = {
	CompletionRewardStardust = 150,
	Steps = TutorialSteps,
}

-- ============================================================================
-- 9F. Star Forge Recipes & AFK Zone Configuration (V5 Phase 12)
-- ============================================================================

local ForgeRecipes: { ForgeRecipeConfig } = {
	-- Star Ascension (Sacrifice 5 unlocked duplicates of a rarity -> 1 guaranteed star of next rarity)
	{
		Id = "AscendUncommon",
		Category = "Ascension",
		DisplayName = "Fusion Peu Commune",
		Description = "Sacrifie 5 étoiles Communes et 50 Stardust pour forger 1 étoile Peu Commune garantie (+5 % mutation).",
		RequiredRarity = "Common",
		RequiredStarCount = 5,
		StardustCost = 50,
		OutputRarity = "Uncommon",
		MutationRollBonus = 0.05,
	},
	{
		Id = "AscendRare",
		Category = "Ascension",
		DisplayName = "Fusion Rare",
		Description = "Sacrifie 5 étoiles Peu Communes et 150 Stardust pour forger 1 étoile Rare garantie (+10 % mutation).",
		RequiredRarity = "Uncommon",
		RequiredStarCount = 5,
		StardustCost = 150,
		OutputRarity = "Rare",
		MutationRollBonus = 0.10,
	},
	{
		Id = "AscendEpic",
		Category = "Ascension",
		DisplayName = "Fusion Épique",
		Description = "Sacrifie 5 étoiles Rares et 400 Stardust pour forger 1 étoile Épique garantie (+15 % mutation).",
		RequiredRarity = "Rare",
		RequiredStarCount = 5,
		StardustCost = 400,
		OutputRarity = "Epic",
		MutationRollBonus = 0.15,
	},
	{
		Id = "AscendLegendary",
		Category = "Ascension",
		DisplayName = "Fusion Légendaire",
		Description = "Sacrifie 5 étoiles Épiques et 1 200 Stardust pour forger 1 étoile Légendaire garantie (+20 % mutation).",
		RequiredRarity = "Epic",
		RequiredStarCount = 5,
		StardustCost = 1200,
		OutputRarity = "Legendary",
		MutationRollBonus = 0.20,
	},
	{
		Id = "AscendMythic",
		Category = "Ascension",
		DisplayName = "Ascension Mythique",
		Description = "Sacrifie 5 étoiles Légendaires et 3 500 Stardust pour forger le Cœur d'Astreia (+30 % mutation).",
		RequiredRarity = "Legendary",
		RequiredStarCount = 5,
		StardustCost = 3500,
		OutputRarity = "Mythic",
		MutationRollBonus = 0.30,
	},

	-- Temporary Elixirs / Potions (Persisted in profile.ActiveBoosts)
	{
		Id = "ElixirLuck",
		Category = "Elixir",
		DisplayName = "Élixir de Chance (+50 %)",
		Description = "Distille 3 étoiles Peu Communes et 250 Stardust : +50 % Chance pendant 10 min.",
		RequiredRarity = "Uncommon",
		RequiredStarCount = 3,
		StardustCost = 250,
		BoostId = "ForgeElixirLuck",
		BoostLabel = "Élixir de Chance (+50 %)",
		BoostLuckMultiplier = 1.50,
		BoostMutationBonus = 0.0,
		BoostSpeedMultiplier = 1.0,
		BoostDurationSeconds = 600,
	},
	{
		Id = "ElixirSpeed",
		Category = "Elixir",
		DisplayName = "Élixir de Vitesse (+35 %)",
		Description = "Distille 3 étoiles Communes et 150 Stardust : +35 % vitesse de capture et foulée légère pendant 10 min.",
		RequiredRarity = "Common",
		RequiredStarCount = 3,
		StardustCost = 150,
		BoostId = "ForgeElixirSpeed",
		BoostLabel = "Élixir de Vitesse (+35 %)",
		BoostLuckMultiplier = 1.0,
		BoostMutationBonus = 0.0,
		BoostSpeedMultiplier = 1.35,
		BoostDurationSeconds = 600,
	},
	{
		Id = "ElixirMutation",
		Category = "Elixir",
		DisplayName = "Élixir Prismatique (+25 % Mut.)",
		Description = "Distille 3 étoiles Rares et 450 Stardust : +25 % chance de mutation pendant 10 min.",
		RequiredRarity = "Rare",
		RequiredStarCount = 3,
		StardustCost = 450,
		BoostId = "ForgeElixirMutation",
		BoostLabel = "Élixir Prismatique (+25 % Mut.)",
		BoostLuckMultiplier = 1.0,
		BoostMutationBonus = 0.25,
		BoostSpeedMultiplier = 1.0,
		BoostDurationSeconds = 600,
	},
	{
		Id = "ElixirTwilight",
		Category = "Elixir",
		DisplayName = "Élixir du Crépuscule Pur",
		Description = "Catalyse 900 Stardust (sans étoile) : +50 % Chance, +15 % Mutation et +20 % Vitesse pendant 10 min.",
		RequiredRarity = nil,
		RequiredStarCount = 0,
		StardustCost = 900,
		BoostId = "ForgeElixirTwilight",
		BoostLabel = "Élixir du Crépuscule Pur",
		BoostLuckMultiplier = 1.50,
		BoostMutationBonus = 0.15,
		BoostSpeedMultiplier = 1.20,
		BoostDurationSeconds = 600,
	},
}

local AfkZone: AfkZoneConfig = {
	TickIntervalSeconds = 60,
	BaseStardustPerTick = 12,
	SeatedBonusStardust = 6,
	MultiplierStepMinutes = 10,
	MultiplierStepAmount = 0.10,
	MaxTimeMultiplier = 1.50,
	MaxSessionStardustCap = 2500,
	GraceLeaveSeconds = 8,
	DetectionRadius = 15,
}

-- ============================================================================
-- 9G. Roblox Badges & Co-op Server Ritual Event (V5 Phase 13)
-- ============================================================================

local Badges: { BadgeConfig } = {
	{
		Key = "FirstStar",
		BadgeId = 0,
		DisplayName = "Première Étoile",
		Description = "Capturez votre toute première étoile filante sur l'archipel d'Astreia.",
	},
	{
		Key = "FirstMythic",
		BadgeId = 0,
		DisplayName = "Première Mythique",
		Description = "Obtenez une étoile ou aura Mythique (Cœur d'Astreia).",
	},
	{
		Key = "MutationHunter",
		BadgeId = 0,
		DisplayName = "Chasseur de Mutations",
		Description = "Découvrez 3 mutations distinctes ou capturez 10 étoiles mutées.",
	},
	{
		Key = "Index100",
		BadgeId = 0,
		DisplayName = "Index 100 %",
		Description = "Complétez les 10 étoiles du Codex stellaire d'Astreia.",
	},
	{
		Key = "DawnKeeperDay7",
		BadgeId = 0,
		DisplayName = "Gardien de l'Aube (Jour 7)",
		Description = "Atteignez le Jour 7 de la série de connexion quotidienne.",
	},
	{
		Key = "ForgeMaster",
		BadgeId = 0,
		DisplayName = "Maître de la Forge",
		Description = "Réalisez 5 fusions ou élixirs à la Forge Stellaire.",
	},
}

local Ritual: RitualConfig = {
	TargetCaptures = 100,
	SmallServerThresholdPlayers = 4,
	SmallServerTargetCaptures = 60,
	BlessingDurationSeconds = 180,
	BlessingLuckMultiplier = 4.0,
	BlessingLabel = "Bénédiction Cosmique (x4 Chance)",
	MilestoneThresholds = { 50, 90 },
	TopContributorBonusFreeRolls = 1,
}

local GoldenHour: GoldenHourConfig = {
	Enabled = true,
	TriggerUtcMinute = 0,
	PreWarningMinutes = 5,
	DurationSeconds = 900, -- 15 minutes
	StardustMultiplier = 2.0,
	WeatherId = "MeteorShower",
	Label = "Heure Dorée (Pluie de Météores + x2 Stardust)",
}

-- ============================================================================
-- 10. O(1) Lookup Maps
-- ============================================================================

local RaritiesById: { [RarityId]: RarityConfig } = {}
for _, rarity in ipairs(Rarities) do
	RaritiesById[rarity.Id] = rarity
end

local StarsById: { [StarId]: StarConfig } = {}
for _, star in ipairs(Stars) do
	StarsById[star.Id] = star
end

local MutationsById: { [MutationId]: MutationConfig } = {}
for _, mutation in ipairs(Mutations) do
	MutationsById[mutation.Id] = mutation
end

local WeathersById: { [WeatherId]: WeatherConfig } = {}
for _, weather in ipairs(Weathers) do
	WeathersById[weather.Id] = weather
end

local EquipmentById: { [EquipmentId]: EquipmentConfig } = {}
for _, net in ipairs(Nets) do
	EquipmentById[net.Id] = net
end
for _, lantern in ipairs(Lanterns) do
	EquipmentById[lantern.Id] = lantern
end

local IslandsById: { [IslandId]: IslandConfig } = {}
for _, island in ipairs(Islands) do
	IslandsById[island.Id] = island
end

local TitlesById: { [TitleId]: TitleConfig } = {}
for _, title in ipairs(Titles) do
	TitlesById[title.Id] = title
end

local IndexMilestonesById: { [IndexMilestoneId]: IndexMilestoneConfig } = {}
for _, milestone in ipairs(IndexMilestones) do
	IndexMilestonesById[milestone.Id] = milestone
end

local DailyQuestsById: { [string]: DailyQuestConfig } = {}
for _, quest in ipairs(DailyQuests) do
	DailyQuestsById[quest.Id] = quest
end

local GamepassesByKey: { [GamepassKey]: GamepassConfig } = {}
for _, gamepass in ipairs(Gamepasses) do
	GamepassesByKey[gamepass.Key] = gamepass
end

local DevProductsByKey: { [DevProductKey]: DevProductConfig } = {}
for _, product in ipairs(DevProducts) do
	DevProductsByKey[product.Key] = product
end

local PromoCodesByCode: { [string]: PromoCodeConfig } = {}
for _, promo in ipairs(PromoCodes) do
	PromoCodesByCode[string.upper(promo.Code)] = promo
end

local DailyLoginRewardsByDay: { [number]: DailyLoginRewardConfig } = {}
for _, reward in ipairs(DailyLoginRewards) do
	DailyLoginRewardsByDay[reward.Day] = reward
end

local ForgeRecipesById: { [ForgeRecipeId]: ForgeRecipeConfig } = {}
for _, recipe in ipairs(ForgeRecipes) do
	ForgeRecipesById[recipe.Id] = recipe
end

local BadgesByKey: { [BadgeKey]: BadgeConfig } = {}
for _, badge in ipairs(Badges) do
	BadgesByKey[badge.Key] = badge
end

-- ============================================================================
-- Pure Helper Functions
-- ============================================================================

local function CalculateStarStardustValue(
	starId: StarId,
	mutationId: MutationId?,
	isPerfectCatch: boolean?
): number
	local star = StarsById[starId]
	if not star then
		return 0
	end

	local rarity = RaritiesById[star.Rarity]
	local value = star.BaseStardust * (if rarity then rarity.ValueMultiplier else 1)

	if mutationId then
		local mutation = MutationsById[mutationId]
		if mutation then
			value *= mutation.ValueMultiplier
		end
	end

	if isPerfectCatch then
		value *= Gameplay.PerfectAccuracyBonusMultiplier
	end

	return math.max(1, math.floor(value + 0.5))
end

local function GetCombinedEquipmentStats(
	netId: EquipmentId,
	lanternId: EquipmentId
): {
	CatchBonus: number,
	LuckMultiplier: number,
	MutationBonus: number,
	CatchRange: number,
	TimingZoneBonus: number,
	CatchSpeedMultiplier: number,
	SetBonusActive: boolean,
	SetBonusTier: number,
}
	local net = EquipmentById[netId] or EquipmentById.StarterNet
	local lantern = EquipmentById[lanternId] or EquipmentById.StarterLantern

	-- Equipment Set Synergy: equipping a matching Tier >= 2 Net & Lantern grants +10% Luck & +5% Timing Zone
	local setBonusActive = (net.Tier >= 2) and (net.Tier == lantern.Tier)
	local setLuckMultiplier = if setBonusActive then 1.10 else 1.0
	local setTimingBonus = if setBonusActive then 0.05 else 0.0

	return {
		CatchBonus = net.CatchBonus + lantern.CatchBonus,
		LuckMultiplier = net.LuckMultiplier * lantern.LuckMultiplier * setLuckMultiplier,
		MutationBonus = net.MutationBonus + lantern.MutationBonus,
		CatchRange = Gameplay.BaseCatchRange + net.RangeBonus + lantern.RangeBonus,
		TimingZoneBonus = net.TimingZoneBonus + lantern.TimingZoneBonus + setTimingBonus,
		CatchSpeedMultiplier = net.CatchSpeedMultiplier * lantern.CatchSpeedMultiplier,
		SetBonusActive = setBonusActive,
		SetBonusTier = if setBonusActive then net.Tier else 0,
	}
end

-- ============================================================================
-- Export Frozen Config Table
-- ============================================================================

-- [TODO PROD] V7 Phase 2: Constellations Célestes (4 constellations actives)
local Constellations: { Types.ConstellationConfig } = {
	{
		Id = "DawnTwilight",
		DisplayName = "Aube & Crépuscule",
		Description = "Relie les premières lueurs de l'aube aux lucioles paisibles du crépuscule.",
		BonusLabel = "+5 % Vitesse",
		StarIds = { "DawnSpark", "TwilightMote" },
		AzimuthDeg = 32,
		ElevationDeg = 34,
		Color = Color3.fromRGB(255, 214, 146),
		WalkSpeedBonus = 0.05,
	},
	{
		Id = "MistsAndShards",
		DisplayName = "Brumes & Éclats",
		Description = "Unit la rosée de Vespéra, les brises de Nimbus et les cristaux d'aurore boréale.",
		BonusLabel = "+4 % Chance",
		StarIds = { "VesperaTear", "NimbusWhisper", "BorealShard" },
		AzimuthDeg = -36,
		ElevationDeg = 36,
		Color = Color3.fromRGB(132, 234, 248),
		LuckBonus = 0.04,
	},
	{
		Id = "SolarEclipse",
		DisplayName = "Flamme & Nébuleuse",
		Description = "Scelle l'alliance entre la braise du solstice, les nébuleuses et la couronne d'éclipse.",
		BonusLabel = "+4 % Mutations",
		StarIds = { "SolsticeFlame", "NebulaVeil", "EclipseCrown" },
		AzimuthDeg = 62,
		ElevationDeg = 42,
		Color = Color3.fromRGB(214, 152, 255),
		MutationBonus = 0.04,
	},
	{
		Id = "CrownOfAstreia",
		DisplayName = "Cœur d'Astreia",
		Description = "Couronne suprême reliant la Souveraine Astrale au Cœur primordial d'Astreia.",
		BonusLabel = "+6 % Chance • +5 % Stardust",
		StarIds = { "AstralSovereign", "AstreiaHeart" },
		AzimuthDeg = 0,
		ElevationDeg = 52,
		Color = Color3.fromRGB(255, 224, 132),
		LuckBonus = 0.06,
		StardustBonus = 0.05,
	},
	-- [TODO PROD] V7 Phase 3: 5e Constellation (Astres Secrets)
	{
		Id = "SecretStars",
		DisplayName = "Astres Secrets",
		Description = "Les quatre éclats cachés qui ne répondent qu'à l'accord parfait d'un lieu et d'un ciel.",
		BonusLabel = "+5 % Vitesse • +5 % Chance",
		StarIds = { "SanctuaryVeil", "AtollPrism", "SpireMeteorCore", "CrimsonZenith" },
		AzimuthDeg = -64,
		ElevationDeg = 44,
		Color = Color3.fromRGB(255, 186, 224),
		WalkSpeedBonus = 0.05,
		LuckBonus = 0.05,
	},
}

local ConstellationsById: { [Types.ConstellationId]: Types.ConstellationConfig } = {}
for _, constellation in ipairs(Constellations) do
	ConstellationsById[constellation.Id] = constellation
end

-- [TODO PROD] V7 Phase 4: 10 Fragments d'Histoire de l'Archipel d'Astreia
local LoreFragments: { Types.LoreFragmentConfig } = {
	{
		Id = "Lore_01",
		Index = 1,
		Title = "Le Premier Veilleur",
		IslandId = "SanctuaryIsle",
		LocationHint = "Belvédère Nord-Ouest du Sanctuaire, face aux vents du firmament.",
		LoreText = "Avant que les îles ne s'élèvent au-dessus des nuages, un veilleur solitaire alluma la première braise contre la nuit sans fin. À sa lueur répondirent des milliers d'éclats timides qui choisirent cette terre suspendue pour y reposer. Depuis ce soir originel, le Sanctuaire demeure la clairière où le ciel descend écouter les mortels.",
		Position = Vector3.new(-20, 60, -72),
		StardustReward = 50,
	},
	{
		Id = "Lore_02",
		Index = 2,
		Title = "Serment des Podiums",
		IslandId = "SanctuaryIsle",
		LocationHint = "Cap Sud-Est du Sanctuaire, derrière les Monolithes.",
		LoreText = "Les anciens graveurs ont dressé ces pierres non pour glorifier la conquête, mais pour célébrer la patience de ceux qui observent le ciel avec douceur. Chaque nom inscrit sur le marbre rappelle qu'une étoile ne se possède jamais vraiment : elle se confie le temps d'une veillée. Tant que les monolithes veillent, la mémoire des plus grands chasseurs d'aurores ne s'efface point.",
		Position = Vector3.new(48, 60, 56),
		StardustReward = 50,
	},
	{
		Id = "Lore_03",
		Index = 3,
		Title = "Lanternes du Crépuscule",
		IslandId = "SanctuaryIsle",
		LocationHint = "Bosquet Sud-Ouest du Sanctuaire, près de l'Échoppe.",
		LoreText = "Les tisserands d'Astreia découvrirent jadis que la soie filée au crépuscule retenait le chant des astres sans jamais blesser leur lumière. Dans leurs lanternes d'ambre, ils capturèrent un souffle tiède capable de guider les voyageurs perdus dans la brume haute. C'est ainsi que naquit l'art paisible du filet et de la flamme.",
		Position = Vector3.new(-54, 60, 52),
		StardustReward = 50,
	},
	{
		Id = "Lore_04",
		Index = 4,
		Title = "L'Enclume d'Or",
		IslandId = "SanctuaryIsle",
		LocationHint = "Corniche Est du Sanctuaire, au-delà de la Forge Stellaire.",
		LoreText = "Au bord de la falaise dorée, la Forge Stellaire bat encore au rythme lent d'un cœur céleste tombé au premier âge. On raconte que cinq lueurs modestes, réunies par une main bienveillante, peuvent éveiller un éclat plus pur et plus ancien qu'elles-mêmes. L'enclume ne brûle jamais la peau : elle ne fond que l'oubli.",
		Position = Vector3.new(74, 60, -8),
		StardustReward = 50,
	},
	{
		Id = "Lore_05",
		Index = 5,
		Title = "Chœur de l'Atoll",
		IslandId = "WhisperingAtoll",
		LocationHint = "Récif Nord-Est de l'Atoll des Murmures, bercé par les courants.",
		LoreText = "Lorsque le vent glisse sur les arches turquoise de l'Atoll, les pierres se mettent à chanter à l'unisson des marées célestes. Les navigateurs d'autrefois y accordaient leurs boussoles à l'oreille, guidés par le murmure cristallin des brumes. Ceux qui s'arrêtent un instant entendent encore l'écho des constellations qui passent.",
		Position = Vector3.new(272, 95, -196),
		StardustReward = 50,
	},
	{
		Id = "Lore_06",
		Index = 6,
		Title = "Pont des Marées",
		IslandId = "WhisperingAtoll",
		LocationHint = "Promontoire Sud de l'Atoll des Murmures, tourné vers le Sanctuaire.",
		LoreText = "Les îles d'Astreia dérivaient jadis loin les unes des autres, séparées par de vastes océans de nuages silencieux. Les bâtisseurs tendirent des passerelles d'or et de bois clair entre les courants ascendants pour que nul veilleur ne reste isolé. Aujourd'hui encore, chaque pas sur ces ponts relie les rives de l'archipel.",
		Position = Vector3.new(236, 95, -96),
		StardustReward = 50,
	},
	{
		Id = "Lore_07",
		Index = 7,
		Title = "Voile d'Émeraude",
		IslandId = "WhisperingAtoll",
		LocationHint = "Pointe Nord de l'Atoll des Murmures, face aux aurores.",
		LoreText = "Quand l'Aurore Boréale drape l'horizon de rubans verts et violets, les cristaux de la pointe Nord s'éveillent comme une mer de lanternes. C'est sous ce voile lumineux que les premières mutations prismatiques furent observées par les cartographes. Le ciel y laisse parfois choir des secrets que seul le silence révèle.",
		Position = Vector3.new(212, 95, -224),
		StardustReward = 50,
	},
	{
		Id = "Lore_08",
		Index = 8,
		Title = "L'Aiguille Silencieuse",
		IslandId = "CelestialSpire",
		LocationHint = "Haut plateau Nord de la Flèche Céleste, sous la voûte pure.",
		LoreText = "Au sommet de la Flèche Céleste, l'air se fait si limpide que les étoiles semblent à portée de souffle. Les anciens astronomes y gravaient les trajectoires des pluies de météores et les cycles rares de la Lune de Sang. Ici, le temps lui-même ralentit pour laisser parler les astres les plus farouches.",
		Position = Vector3.new(-196, 140, -296),
		StardustReward = 50,
	},
	{
		Id = "Lore_09",
		Index = 9,
		Title = "Veille du Pont",
		IslandId = "CelestialSpire",
		LocationHint = "Balcon Sud-Ouest de la Flèche Céleste, au-dessus de l'abîme.",
		LoreText = "De ce balcon suspendu au-dessus des nuées, les guetteurs annonçaient jadis le passage des comètes aux villages en contrebas. Une seule lanterne levée vers le crépuscule suffisait à rassembler tous les veilleurs autour du même émerveillement. La hauteur n'était jamais une solitude, mais une promesse partagée.",
		Position = Vector3.new(-258, 140, -212),
		StardustReward = 50,
	},
	{
		Id = "Lore_10",
		Index = 10,
		Title = "L'Archipel des Aurores",
		IslandId = "CelestialSpire",
		LocationHint = "Rebord Sud de la Flèche Céleste, tourné vers les courants lointains.",
		LoreText = "Les chroniques anciennes affirment que nos trois îles ne forment que le seuil d'un royaume céleste bien plus vaste. Au-delà de la Flèche Céleste sommeille une arche éteinte, baignée par des courants stellaires qui attendent de retrouver leur éclat. Quand les veilleurs auront rassemblé assez de lumière, les routes oubliées de l'archipel s'ouvriront à nouveau.",
		Position = Vector3.new(-214, 140, -184),
		StardustReward = 50,
	},
}

local LoreFragmentsById: { [Types.LoreFragmentId]: Types.LoreFragmentConfig } = {}
for _, fragment in ipairs(LoreFragments) do
	LoreFragmentsById[fragment.Id] = fragment
end

local LoreCompletionReward: { Stardust: number, TitleId: Types.TitleId } = {
	Stardust = 1000,
	TitleId = "StarArchivist",
}

local Config = {
	Rarities = Rarities,
	RaritiesById = RaritiesById,

	Stars = Stars,
	StarsById = StarsById,

	Mutations = Mutations,
	MutationsById = MutationsById,

	Weathers = Weathers,
	WeathersById = WeathersById,

	Nets = Nets,
	Lanterns = Lanterns,
	EquipmentById = EquipmentById,

	Islands = Islands,
	IslandsById = IslandsById,

	Titles = Titles,
	TitlesById = TitlesById,

	IndexMilestones = IndexMilestones,
	IndexMilestonesById = IndexMilestonesById,

	DailyQuests = DailyQuests,
	DailyQuestsById = DailyQuestsById,

	Gamepasses = Gamepasses,
	GamepassesByKey = GamepassesByKey,

	DevProducts = DevProducts,
	DevProductsByKey = DevProductsByKey,

	Social = Social,

	Gameplay = Gameplay,
	Gacha = Gacha,

	PromoCodes = PromoCodes,
	PromoCodesByCode = PromoCodesByCode,

	DailyLoginRewards = DailyLoginRewards,
	DailyLoginRewardsByDay = DailyLoginRewardsByDay,

	AdminUserIds = AdminUserIds,

	Trading = Trading,
	Launch = Launch,
	Tutorial = Tutorial,

	ForgeRecipes = ForgeRecipes,
	ForgeRecipesById = ForgeRecipesById,
	AfkZone = AfkZone,

	Badges = Badges,
	BadgesByKey = BadgesByKey,
	Ritual = Ritual,
	GoldenHour = GoldenHour,

	CalculateStarStardustValue = CalculateStarStardustValue,
	GetCombinedEquipmentStats = GetCombinedEquipmentStats,

	-- [TODO PROD] V7 Phase 2: Constellations Célestes
	Constellations = Constellations,
	ConstellationsById = ConstellationsById,

	-- [TODO PROD] V7 Phase 4: Fragments d'Histoire
	LoreFragments = LoreFragments,
	LoreFragmentsById = LoreFragmentsById,
	LoreCompletionReward = LoreCompletionReward,
}

return deepFreeze(Config)
