--!strict
--[[
	ASTREIA - Internal Server Service Interfaces
	Shared typed contracts for inter-service calls via Services.luau.
	ServerScriptService.Server.ServerTypes
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared:WaitForChild("Types"))

export type DataStoreDiagnosticStatus = {
	MemoryFallbackMode: boolean,
	ActiveSessionsCount: number,
	PendingRetriesCount: number,
	UpdateAsyncBudget: number,
	BindToCloseRegistered: boolean,
}

export type DataStoreManagerApi = {
	WaitForProfile: (player: Player, timeoutSeconds: number?) -> Types.PlayerProfile?,
	GetProfile: (player: Player) -> Types.PlayerProfile?,
	GetProfileSnapshot: (player: Player) -> Types.PlayerProfile?,
	MutateProfile: (
		player: Player,
		reason: string,
		mutator: (profile: Types.PlayerProfile) -> (boolean, Types.ErrorCode?, string?)
	) -> (boolean, Types.ErrorCode?, string?),
	PushProfileUpdate: (player: Player, reason: string) -> (),
	SyncPlayerAttributes: (player: Player, profile: Types.PlayerProfile) -> (),
	SavePlayerNow: (player: Player) -> boolean,
	GetDiagnosticStatus: () -> DataStoreDiagnosticStatus,
}

export type StarSpawnerApi = {
	GetActiveStar: (instanceId: string) -> Types.ActiveStarData?,
	GetActiveStars: () -> { Types.ActiveStarData },
	ReserveStar: (instanceId: string, userId: number) -> (boolean, Types.ErrorCode?),
	ReleaseStar: (instanceId: string, userId: number) -> (),
	ConsumeStar: (instanceId: string, reason: Types.StarDespawnReason, caughtByUserId: number?) -> boolean,
	SpawnAdminBurst: (origin: Vector3, count: number) -> number,
	ForceSpawnSecretStar: (starId: Types.StarId, nearPlayer: Player?) -> boolean,
	GetActiveStarCount: () -> number,
}

export type WeatherSystemApi = {
	GetCurrentWeatherState: () -> Types.WeatherState,
	ForceWeather: (weatherId: Types.WeatherId, durationSeconds: number?) -> boolean,
	QueuePurchasedWeather: (weatherId: Types.WeatherId, sponsorDisplayName: string?) -> (boolean, number),
	GetQueueLength: () -> number,
	ForceWeatherTease: (weatherId: Types.WeatherId, secondsUntilStart: number) -> Types.WeatherState,
}

export type CometEventApi = {
	SpawnComet: (islandId: Types.IslandId?) -> boolean,
	IsCometActive: () -> boolean,
}

export type QuestEventType = "Catch" | "PerfectCatch" | "CometHarvest" | "GachaRoll"

export type QuestManagerApi = {
	RecordProgress: (player: Player, eventType: QuestEventType, amount: number?) -> (),
	ResetPlayerQuests: (player: Player) -> (),
}

export type CampfireBuffState = {
	Active: boolean,
	IsCoop: boolean,
	EndsAt: number,
	LuckMultiplier: number,
	MutationBonus: number,
}

export type SanctuaryCampfireApi = {
	GetPlayerBuff: (player: Player) -> CampfireBuffState,
	GetCampfireInfo: () -> (Model?, Vector3, number),
}

export type DailyRewardShrineApi = {
	ResetPlayerDaily: (player: Player) -> boolean,
}

export type ProgressionManagerApi = {
	RecordDailyEvent: (player: Player, eventType: Types.DailyQuestEventType, amount: number?) -> (),
	NotifyPossibleIndexUnlock: (player: Player, previousDiscoveredCount: number) -> (),
	ResetPlayerDailyQuests: (player: Player) -> boolean,
	EnsureDailyQuestsUpToDate: (player: Player) -> (),
}

export type SocialManagerApi = {
	RefreshPlayerOverhead: (player: Player) -> (),
	AnnounceDrop: (
		player: Player,
		starId: Types.StarId,
		mutationId: Types.MutationId?,
		source: "Catch" | "Gacha"
	) -> (),
	AnnounceIndexComplete: (player: Player) -> (),
	AnnounceSystemEvent: (
		kind: Types.GlobalAnnouncementKind,
		title: string,
		message: string,
		accentColor: Color3
	) -> (),
}

export type MonetizationManagerApi = {
	GetPlayerState: (player: Player) -> Types.PlayerMonetizationState,
	GetEffectiveMaxInventory: (player: Player) -> number,
	GetCombinedLuckMultiplier: (player: Player) -> number,
	SimulateGamepassGrant: (player: Player, key: Types.GamepassKey) -> boolean,
	SimulateDevProductPurchase: (player: Player, key: Types.DevProductKey) -> (boolean, string),
}

export type AnalyticsTrackerApi = {
	OnProfileMutated: (player: Player, reason: string) -> (),
}

export type ActiveBoostSummary = {
	LuckMultiplier: number,
	MutationBonus: number,
	SpeedMultiplier: number,
	LatestExpiresAt: number,
	ActiveBoosts: { Types.ActiveBoostEntry },
}

export type DailyLoginManagerApi = {
	GetState: (player: Player) -> Types.DailyLoginStateData?,
	ClaimDaily: (player: Player) -> Types.ApiResponse<Types.ClaimDailyLoginResultData>,
	ResetForStudio: (player: Player) -> boolean,
	GrantTemporaryBoost: (
		player: Player,
		id: string,
		label: string,
		luckMultiplier: number,
		mutationBonus: number,
		durationSeconds: number,
		speedMultiplier: number?
	) -> Types.ActiveBoostEntry?,
	GetActiveBoostMultipliers: (player: Player) -> ActiveBoostSummary,
}

export type TradeManagerApi = {
	IsPlayerInTrade: (userId: number) -> boolean,
	IsEntryLockedInTrade: (userId: number, entryId: string) -> boolean,
	StartSimulatedStudioTrade: (player: Player) -> boolean,
}

export type LaunchBonusesApi = {
	GetGroupLuckMultiplier: (player: Player) -> number,
	GetLaunchStardustMultiplier: () -> number,
	IsGroupMember: (player: Player) -> boolean,
}

export type ServerHealthSnapshot = {
	PlayersCount: number,
	ActiveStarsCount: number,
	SpawnedStarsFolderCount: number,
	OrphansCleanedTotal: number,
	WeatherId: Types.WeatherId,
	WeatherQueueLength: number,
	CometActive: boolean,
	UptimeSeconds: number,
}

export type ServerHealthApi = {
	GetSnapshot: () -> ServerHealthSnapshot,
	RunOrphanSweep: () -> number,
}

export type TutorialManagerApi = {
	GetState: (player: Player) -> Types.TutorialStateData?,
	OnProfileMutated: (player: Player, reason: string) -> (),
	ResetForStudio: (player: Player) -> boolean,
}

export type StarForgeManagerApi = {
	GetTotalForges: (player: Player) -> number,
	GrantTestSuppliesForStudio: (player: Player) -> boolean,
}

export type AfkZoneState = {
	Active: boolean,
	IsSeated: boolean,
	MinutesPresent: number,
	Multiplier: number,
	SessionStardustEarned: number,
	SessionCapReached: boolean,
	NextTickAt: number,
}

export type AfkZoneManagerApi = {
	GetPlayerState: (player: Player) -> AfkZoneState,
	ResetSessionCapOnActivePlay: (player: Player) -> (),
	SimulateTickForStudio: (player: Player) -> boolean,
}

export type BadgeManagerApi = {
	EvaluatePlayer: (player: Player, reason: string?) -> (),
	EmitTestBadgeForStudio: (player: Player, badgeKey: Types.BadgeKey?) -> boolean,
}

export type RitualEventManagerApi = {
	GetState: () -> Types.RitualStateData,
	GetActiveLuckMultiplier: () -> number,
	RecordServerCatch: (player: Player?, amount: number?) -> Types.RitualStateData,
	TriggerBlessingForAdmin: (player: Player) -> Types.RitualStateData,
}

export type GoldenHourManagerApi = {
	IsActive: () -> boolean,
	GetStardustMultiplier: () -> number,
	GetNextAt: () -> number,
	TriggerForAdmin: (player: Player, durationSeconds: number?) -> boolean,
}

export type CatchValidatorApi = {
	GetPlayerStreak: (player: Player) -> number,
	GetPlayerStreakLuckBonus: (player: Player) -> number,
	SetPlayerStreak: (player: Player, newStreak: number) -> (number, number),
}

export type OfflineLeaderboardSummary = {
	displayName: string?,
	username: string?,
	totalCaught: number,
	totalStardustEarned: number,
	discoveredCount: number,
	bestRarityOrder: number,
	titleId: Types.TitleId?,
	companionStarId: Types.StarId?,
	rarestStarId: Types.StarId?,
}

export type LeaderboardBoardApi = {
	RefreshPodiums: () -> (),
	GetCachedPlayerSummary: ((userId: number) -> OfflineLeaderboardSummary?)?,
}

export type LoreManagerApi = {
	CollectAllForPlayer: (player: Player) -> number,
}

export type AuraServiceApi = {
	EvaluatePlayer: (player: Player, reason: string?) -> (),
	OnCatch: (player: Player, starId: string, weatherId: string) -> (),
	OnCometHarvest: (player: Player) -> (),
	GetCatchStardustMultiplier: (player: Player) -> number,
	EquipAura: (player: Player, auraId: string) -> (boolean, Types.ErrorCode?, string?),
	GrantAura: (player: Player, auraId: string) -> boolean,
	ResetForTest: (player: Player) -> boolean,
}

return {}
