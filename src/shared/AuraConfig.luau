--!strict
--[[
	ASTREIA - Celestial Auras Configuration (read-only, shared)
	The 7 sculpted auras of src/client/Modules/AuraShows, unlocked by play activities and
	equipped one at a time. Not to be confused with star auras (profile.UnlockedAuras /
	EquippedAura / RequestEquipAura), which are Codex stars.

	Unlock rule: an aura unlocks as soon as ANY clause of its UnlockAnyOf list is met (OR).
	Each clause is a single fact (no AND). Validation lives only on the server (AuraService);
	the client may read this module to display names, hints and progress.
	ReplicatedStorage.Shared.AuraConfig
]]

local Config = require(script.Parent.Config)

export type AuraId =
	"SilverMoth"
	| "BloodPetals"
	| "GreatCometWake"
	| "MidnightMantle"
	| "AuroraWhale"
	| "AstralClock"
	| "FirmamentWolf"

-- Where an unlock came from, sent to the client in the AuraUnlocked payload.
export type AuraUnlockSource = "Catch" | "Comet" | "Codex" | "Lore" | "Forge" | "DailyLogin" | "Mythic" | "Admin"

-- "State" clauses are read from the saved profile (retroactive for existing players).
-- "Event" clauses are checked when the action happens (CatchDuringWeather, CometHarvest).
export type AuraUnlockClause =
	{ Kind: "OwnStar", StarId: string, Source: AuraUnlockSource }
	| { Kind: "IndexPercent", Percent: number, Source: AuraUnlockSource }
	| { Kind: "AllLoreFragments", Source: AuraUnlockSource }
	| { Kind: "ForgeCount", Count: number, Source: AuraUnlockSource }
	| { Kind: "OwnTitle", TitleId: string, Source: AuraUnlockSource }
	| { Kind: "DailyStreak", Days: number, Source: AuraUnlockSource }
	| { Kind: "BestRarityOrder", Order: number, Source: AuraUnlockSource }
	| { Kind: "CatchDuringWeather", StarId: string, WeatherId: string, Source: AuraUnlockSource }
	| { Kind: "CometHarvest", Source: AuraUnlockSource }

-- Absent = purely cosmetic aura (V1 choice: no aura grants a gameplay bonus).
export type AuraPassiveBonus = {
	CatchStardustMultiplier: number,
}

export type AuraConfigEntry = {
	Id: AuraId,
	DisplayName: string,
	Rarity: string,
	Description: string,
	UnlockHint: string,
	UnlockAnyOf: { AuraUnlockClause },
	PassiveBonus: AuraPassiveBonus?,
	SortOrder: number,
	Enabled: boolean,
}

local Auras: { AuraConfigEntry } = {
	{
		Id = "SilverMoth",
		DisplayName = "Phalène d'Argent",
		Rarity = "Rare",
		Description = "Une phalène de clair de lune qui veille sur les rêveurs et poudre leurs pas d'argent.",
		UnlockHint = "Capture le Soupir du Sanctuaire, ou découvre 25 % de l'Index.",
		UnlockAnyOf = {
			{ Kind = "OwnStar", StarId = "SanctuaryVeil", Source = "Catch" },
			{ Kind = "IndexPercent", Percent = 25, Source = "Codex" },
		},
		SortOrder = 1,
		Enabled = true,
	},
	{
		Id = "BloodPetals",
		DisplayName = "Pétales de la Lune de Sang",
		Rarity = "Epic",
		Description = "Des pétales carmin qui ne tombent du ciel que lorsque la lune rougit.",
		UnlockHint = "Capture le Zénith Écarlate, l'astre secret de la Lune de Sang.",
		UnlockAnyOf = {
			-- CrimsonZenith only spawns on CelestialSpire during BloodMoon (Config SecretCondition).
			{ Kind = "OwnStar", StarId = "CrimsonZenith", Source = "Catch" },
		},
		SortOrder = 2,
		Enabled = true,
	},
	{
		Id = "AuroraWhale",
		DisplayName = "Baleine d'Aurore",
		Rarity = "Epic",
		Description = "Le grand esprit-baleine qui nage dans les voiles de l'aurore et chante pour l'archipel.",
		UnlockHint = "Capture un Éclat Boréal pendant l'Aurore Boréale, ou l'Écho des Aurores.",
		UnlockAnyOf = {
			{ Kind = "CatchDuringWeather", StarId = "BorealShard", WeatherId = "AuroraBorealis", Source = "Catch" },
			{ Kind = "OwnStar", StarId = "AtollPrism", Source = "Catch" },
		},
		SortOrder = 3,
		Enabled = true,
	},
	{
		Id = "GreatCometWake",
		DisplayName = "Sillage de la Grande Comète",
		Rarity = "Legendary",
		Description = "La traîne d'une comète millénaire qui a choisi de suivre tes pas plutôt que les étoiles.",
		UnlockHint = "Récolte une Comète, ou capture le Cœur de Météore.",
		UnlockAnyOf = {
			{ Kind = "CometHarvest", Source = "Comet" },
			{ Kind = "OwnStar", StarId = "SpireMeteorCore", Source = "Catch" },
		},
		SortOrder = 4,
		Enabled = true,
	},
	{
		Id = "MidnightMantle",
		DisplayName = "Manteau de Minuit",
		Rarity = "Legendary",
		Description = "Un pan de ciel nocturne piqué d'étoiles, jeté sur les épaules d'un veilleur fidèle.",
		UnlockHint = "Retrouve les 10 fragments du Carnet d'Histoire, ou forge 10 fois.",
		UnlockAnyOf = {
			{ Kind = "AllLoreFragments", Source = "Lore" },
			{ Kind = "ForgeCount", Count = 10, Source = "Forge" },
		},
		SortOrder = 5,
		Enabled = true,
	},
	{
		Id = "AstralClock",
		DisplayName = "Horloge Astrale",
		Rarity = "Legendary",
		Description = "Une horloge d'étoiles qui ne sonne que pour ceux qui reviennent chaque jour.",
		UnlockHint = "Atteins 7 jours de connexion d'affilée, ou découvre 50 % de l'Index.",
		UnlockAnyOf = {
			{ Kind = "DailyStreak", Days = 7, Source = "DailyLogin" },
			-- DawnKeeper is granted on day 7 and never lost: covers players whose streak already reset.
			{ Kind = "OwnTitle", TitleId = "DawnKeeper", Source = "DailyLogin" },
			{ Kind = "IndexPercent", Percent = 50, Source = "Codex" },
		},
		SortOrder = 6,
		Enabled = true,
	},
	{
		Id = "FirmamentWolf",
		DisplayName = "Loup du Firmament",
		Rarity = "Mythic",
		Description = "Le gardien du firmament, qui ne suit que ceux qui ont touché l'astre le plus rare.",
		UnlockHint = "Obtiens une étoile Mythique, ou complète 100 % de l'Index.",
		UnlockAnyOf = {
			{ Kind = "BestRarityOrder", Order = 6, Source = "Mythic" },
			{ Kind = "IndexPercent", Percent = 100, Source = "Codex" },
		},
		SortOrder = 7,
		Enabled = true,
	},
}

local AurasById: { [string]: AuraConfigEntry } = {}

-- Fails loudly at require time if an entry references something Config does not know.
local function validate()
	local starsById = Config.StarsById :: { [string]: any }
	local weathersById = Config.WeathersById :: { [string]: any }
	local titlesById = Config.TitlesById :: { [string]: any }
	local raritiesById = Config.RaritiesById :: { [string]: any }
	local sortOrders: { [number]: boolean } = {}

	for _, aura in Auras do
		assert(AurasById[aura.Id] == nil, "[ASTREIA.AuraConfig] Id en double : " .. aura.Id)
		assert(raritiesById[aura.Rarity] ~= nil, "[ASTREIA.AuraConfig] Rareté inconnue : " .. aura.Rarity)
		assert(not sortOrders[aura.SortOrder], "[ASTREIA.AuraConfig] SortOrder en double : " .. aura.Id)
		assert(#aura.UnlockAnyOf > 0, "[ASTREIA.AuraConfig] Aucune condition : " .. aura.Id)
		sortOrders[aura.SortOrder] = true

		for _, clause in aura.UnlockAnyOf do
			if clause.Kind == "OwnStar" then
				assert(starsById[clause.StarId] ~= nil, "[ASTREIA.AuraConfig] Étoile inconnue : " .. clause.StarId)
			elseif clause.Kind == "CatchDuringWeather" then
				assert(starsById[clause.StarId] ~= nil, "[ASTREIA.AuraConfig] Étoile inconnue : " .. clause.StarId)
				assert(weathersById[clause.WeatherId] ~= nil, "[ASTREIA.AuraConfig] Météo inconnue : " .. clause.WeatherId)
			elseif clause.Kind == "OwnTitle" then
				assert(titlesById[clause.TitleId] ~= nil, "[ASTREIA.AuraConfig] Titre inconnu : " .. clause.TitleId)
			elseif clause.Kind == "IndexPercent" then
				assert(clause.Percent > 0 and clause.Percent <= 100, "[ASTREIA.AuraConfig] Pourcentage invalide : " .. aura.Id)
			end
		end
		if aura.PassiveBonus then
			local mult = aura.PassiveBonus.CatchStardustMultiplier
			assert(mult >= 1 and mult <= 1.1, "[ASTREIA.AuraConfig] Bonus hors bornes (1.0..1.1) : " .. aura.Id)
		end

		AurasById[aura.Id] = aura
	end

	table.sort(Auras, function(a, b)
		return a.SortOrder < b.SortOrder
	end)
end

validate()

-- Number of Codex stars needed for an IndexPercent clause (25 % of 14 stars = 4).
local function requiredIndexStars(percent: number): number
	return math.clamp(math.ceil(#Config.Stars * percent / 100 - 1e-9), 1, #Config.Stars)
end

assert(#Config.Stars ~= 14 or requiredIndexStars(25) == 4, "[ASTREIA.AuraConfig] requiredIndexStars(25)")
assert(#Config.Stars ~= 14 or requiredIndexStars(50) == 7, "[ASTREIA.AuraConfig] requiredIndexStars(50)")
assert(requiredIndexStars(100) == #Config.Stars, "[ASTREIA.AuraConfig] requiredIndexStars(100)")

for _, aura in Auras do
	table.freeze(aura.UnlockAnyOf)
	for _, clause in aura.UnlockAnyOf do
		table.freeze(clause)
	end
	if aura.PassiveBonus then
		table.freeze(aura.PassiveBonus)
	end
	table.freeze(aura)
end

return table.freeze({
	Auras = table.freeze(Auras),
	AurasById = table.freeze(AurasById),
	RequiredIndexStars = requiredIndexStars,
})
