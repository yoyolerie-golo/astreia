--!strict
--[[
	ASTREIA - Shared Luau Types
	Single source of truth for all data contracts between Server and Client.
	ReplicatedStorage.Shared.Types
]]

-- ============================================================================
-- Identifiers (String Literal Unions)
-- ============================================================================

export type RarityId =
	"Common"
	| "Uncommon"
	| "Rare"
	| "Epic"
	| "Legendary"
	| "Mythic"

export type StarId =
	"DawnSpark"
	| "TwilightMote"
	| "VesperaTear"
	| "NimbusWhisper"
	| "BorealShard"
	| "SolsticeFlame"
	| "NebulaVeil"
	| "EclipseCrown"
	| "AstralSovereign"
	| "AstreiaHeart"
	| "SanctuaryVeil"
	| "AtollPrism"
	| "SpireMeteorCore"
	| "CrimsonZenith"

export type MutationId =
	"Lunar"
	| "Astral"
	| "Prismatic"
	| "Celestial"

export type WeatherId =
	"TwilightCalm"
	| "MeteorShower"
	| "AuroraBorealis"
	| "BloodMoon"

export type IslandId =
	"SanctuaryIsle"
	| "WhisperingAtoll"
	| "CelestialSpire"

export type EquipmentCategory = "Net" | "Lantern"

export type EquipmentId =
	"StarterNet"
	| "SilkweaveNet"
	| "AuroraNet"
	| "AstreiaNet"
	| "StarterLantern"
	| "AmberLantern"
	| "PrismLantern"
	| "CelestialLantern"

export type StarDespawnReason = "Caught" | "Expired" | "ServerCleanup"

export type TitleId =
	"NoviceWatcher"
	| "TwilightObserver"
	| "AstralCartographer"
	| "CelestialArchivist"
	| "GoldenVIP"
	| "DawnKeeper"
	| "LaunchPioneer"
	| "StarArchivist"

export type LoreFragmentId =
	"Lore_01"
	| "Lore_02"
	| "Lore_03"
	| "Lore_04"
	| "Lore_05"
	| "Lore_06"
	| "Lore_07"
	| "Lore_08"
	| "Lore_09"
	| "Lore_10"

export type IndexMilestoneId =
	"Index25"
	| "Index50"
	| "Index100"

export type DailyQuestEventType =
	"Catch"
	| "PerfectCatch"
	| "CatchRarePlus"
	| "CatchMutated"
	| "GachaRoll"
	| "CometHarvest"

export type LeaderboardCategory = "Stardust" | "Rarity" | "Index"

export type GlobalAnnouncementKind =
	"MythicDrop"
	| "LegendaryDrop"
	| "CelestialMutation"
	| "IndexComplete"
	| "CometSpawned"
	| "WeatherEvent"

export type GamepassKey =
	"DoubleLuck"
	| "VIPGolden"
	| "ExtraStorage50"
	| "AutoRollGacha"

export type DevProductKey =
	"ServerMeteorShower"
	| "ServerAuroraBorealis"
	| "ServerBloodMoon"
	| "StardustPouchSmall"
	| "StardustPouchLarge"

export type TutorialStepId =
	"FirstCatch"
	| "FirstGacha"
	| "FirstEquipAura"

export type ForgeRecipeCategory = "Ascension" | "Elixir"

export type ForgeRecipeId =
	"AscendUncommon"
	| "AscendRare"
	| "AscendEpic"
	| "AscendLegendary"
	| "AscendMythic"
	| "ElixirLuck"
	| "ElixirSpeed"
	| "ElixirMutation"
	| "ElixirTwilight"

export type BadgeKey =
	"FirstStar"
	| "FirstMythic"
	| "MutationHunter"
	| "Index100"
	| "DawnKeeperDay7"
	| "ForgeMaster"

export type ErrorCode =
	"ERR_INVALID_PAYLOAD"
	| "ERR_PROFILE_NOT_LOADED"
	| "ERR_COOLDOWN_ACTIVE"
	| "ERR_STAR_NOT_FOUND"
	| "ERR_STAR_UNAVAILABLE"
	| "ERR_OUT_OF_RANGE"
	| "ERR_ALREADY_CATCHING"
	| "ERR_SESSION_NOT_FOUND"
	| "ERR_SESSION_EXPIRED"
	| "ERR_INVALID_DURATION"
	| "ERR_INVALID_ACCURACY"
	| "ERR_INSUFFICIENT_STARDUST"
	| "ERR_INVENTORY_FULL"
	| "ERR_ALREADY_OWNED"
	| "ERR_NOT_OWNED"
	| "ERR_INVALID_EQUIPMENT"
	| "ERR_INVALID_AURA"
	| "ERR_INVALID_COUNT"
	| "ERR_STAR_LOCKED"
	| "ERR_NO_STARS_TO_SELL"
	| "ERR_QUEST_NOT_FOUND"
	| "ERR_QUEST_INCOMPLETE"
	| "ERR_QUEST_ALREADY_CLAIMED"
	| "ERR_MILESTONE_NOT_FOUND"
	| "ERR_MILESTONE_LOCKED"
	| "ERR_MILESTONE_ALREADY_CLAIMED"
	| "ERR_INVALID_TITLE"
	| "ERR_INVALID_PRODUCT"
	| "ERR_PRODUCT_NOT_CONFIGURED"
	| "ERR_RATE_LIMITED"
	| "ERR_AUTO_ROLL_LOCKED"
	| "ERR_INVALID_CODE"
	| "ERR_CODE_ALREADY_REDEEMED"
	| "ERR_CODE_EXPIRED"
	| "ERR_DAILY_NOT_READY"
	| "ERR_TRADE_SELF"
	| "ERR_TARGET_NOT_FOUND"
	| "ERR_TRADE_BUSY"
	| "ERR_INVITE_NOT_FOUND"
	| "ERR_TRADE_NOT_FOUND"
	| "ERR_TRADE_INVALID_STATE"
	| "ERR_TRADE_ITEM_LOCKED"
	| "ERR_TRADE_TOO_MANY_ITEMS"
	| "ERR_TRADE_SAFETY_DELAY"
	| "ERR_INVALID_RECIPE"
	| "ERR_INSUFFICIENT_STARS"
	| "ERR_INVALID_STAR_RARITY"
	| "ERR_FRAGMENT_NOT_FOUND"
	| "ERR_FRAGMENT_ALREADY_FOUND"
	| "ERR_NOT_AUTHORIZED"
	| "ERR_INTERNAL"

-- ============================================================================
-- Static Configuration Types (Config.luau)
-- ============================================================================

export type RarityConfig = {
	Id: RarityId,
	DisplayName: string,
	Order: number,
	Color: Color3,
	GlowColor: Color3,
	Weight: number,
	ValueMultiplier: number,
	AuraTier: number,
	AnnounceGlobally: boolean,
}

export type SecretStarCondition = {
	RequiredIsland: IslandId,
	RequiredWeather: WeatherId,
	Clue: string,
}

export type StarConfig = {
	Id: StarId,
	DisplayName: string,
	Rarity: RarityId,
	Weight: number,
	DisplayOdds: string,
	BaseStardust: number,
	CatchDifficulty: number,
	MinCatchDuration: number,
	MaxCatchDuration: number,
	AuraColor: Color3,
	SecondaryColor: Color3,
	Biomes: { IslandId },
	PreferredWeather: WeatherId?,
	Description: string,
	SecretCondition: SecretStarCondition?,
}

export type MutationConfig = {
	Id: MutationId,
	DisplayName: string,
	Chance: number,
	ValueMultiplier: number,
	Color: Color3,
	BoostedByWeather: WeatherId,
	Description: string,
}

export type WeatherConfig = {
	Id: WeatherId,
	DisplayName: string,
	DurationSeconds: number,
	Weight: number,
	LuckMultiplier: number,
	SpawnRateMultiplier: number,
	MutationMultiplier: number,
	AtmosphereColor: Color3,
	AmbientColor: Color3,
	Description: string,
}

export type EquipmentConfig = {
	Id: EquipmentId,
	Category: EquipmentCategory,
	DisplayName: string,
	Tier: number,
	Cost: number,
	CatchBonus: number,
	LuckMultiplier: number,
	MutationBonus: number,
	RangeBonus: number,
	TimingZoneBonus: number,
	CatchSpeedMultiplier: number,
	Color: Color3,
	Description: string,
}

export type IslandConfig = {
	Id: IslandId,
	DisplayName: string,
	Center: Vector3,
	Radius: number,
	SpawnWeight: number,
	Description: string,
}

export type TitleConfig = {
	Id: TitleId,
	DisplayName: string,
	Color: Color3,
	GlowColor: Color3,
	Description: string,
}

export type IndexMilestoneConfig = {
	Id: IndexMilestoneId,
	ThresholdPercent: number,
	RequiredStars: number,
	DisplayName: string,
	RewardStardust: number,
	RewardTitleId: TitleId,
	LuckMultiplier: number,
	MutationBonus: number,
	Description: string,
}

export type DailyQuestConfig = {
	Id: string,
	Title: string,
	Description: string,
	EventType: DailyQuestEventType,
	Target: number,
	RewardStardust: number,
}

export type GamepassConfig = {
	Key: GamepassKey,
	AssetId: number,
	DisplayName: string,
	PriceRobux: number,
	Description: string,
	LuckMultiplier: number?,
	ExtraInventorySlots: number?,
	UnlocksAutoRoll: boolean?,
	RewardTitleId: TitleId?,
}

export type DevProductConfig = {
	Key: DevProductKey,
	ProductId: number,
	DisplayName: string,
	PriceRobux: number,
	Description: string,
	TriggerWeatherId: WeatherId?,
	GrantStardust: number?,
	BonusFreeRolls: number?,
}

export type DailyLoginRewardConfig = {
	Day: number,
	DisplayName: string,
	RewardStardust: number,
	RewardTitleId: TitleId?,
	RewardBoostLuck: number?,
	RewardBoostMutation: number?,
	RewardBoostDurationSeconds: number?,
	IsSpecial: boolean,
	Description: string,
}

export type TutorialStepConfig = {
	Id: TutorialStepId,
	Order: number,
	Title: string,
	Description: string,
}

export type ForgeRecipeConfig = {
	Id: ForgeRecipeId,
	Category: ForgeRecipeCategory,
	DisplayName: string,
	Description: string,
	RequiredRarity: RarityId?,
	RequiredStarCount: number,
	StardustCost: number,
	OutputRarity: RarityId?,
	MutationRollBonus: number?,
	BoostId: string?,
	BoostLabel: string?,
	BoostLuckMultiplier: number?,
	BoostMutationBonus: number?,
	BoostSpeedMultiplier: number?,
	BoostDurationSeconds: number?,
}

export type AfkZoneConfig = {
	TickIntervalSeconds: number,
	BaseStardustPerTick: number,
	SeatedBonusStardust: number,
	MultiplierStepMinutes: number,
	MultiplierStepAmount: number,
	MaxTimeMultiplier: number,
	MaxSessionStardustCap: number,
	GraceLeaveSeconds: number,
	DetectionRadius: number,
}

export type BadgeConfig = {
	Key: BadgeKey,
	BadgeId: number,
	DisplayName: string,
	Description: string,
}

export type RitualConfig = {
	TargetCaptures: number,
	SmallServerThresholdPlayers: number,
	SmallServerTargetCaptures: number,
	BlessingDurationSeconds: number,
	BlessingLuckMultiplier: number,
	BlessingLabel: string,
	MilestoneThresholds: { number },
	TopContributorBonusFreeRolls: number,
}

export type GoldenHourConfig = {
	Enabled: boolean,
	TriggerUtcMinute: number,
	PreWarningMinutes: number,
	DurationSeconds: number,
	StardustMultiplier: number,
	WeatherId: WeatherId,
	Label: string,
}

-- ============================================================================
-- Runtime World & Player Data
-- ============================================================================

export type ActiveStarData = {
	InstanceId: string,
	StarId: StarId,
	IslandId: IslandId,
	Position: Vector3,
	SpawnedAt: number,
	ExpiresAt: number,
	IsReserved: boolean,
}

export type CaughtStarEntry = {
	EntryId: string,
	StarId: StarId,
	MutationId: MutationId?,
	StardustValue: number,
	CaughtAt: number,
	Locked: boolean,
}

export type PlayerEquipmentState = {
	EquippedNet: EquipmentId,
	EquippedLantern: EquipmentId,
	OwnedEquipment: { [EquipmentId]: boolean },
}

export type PlayerStats = {
	TotalStarsCaught: number,
	TotalGachaRolls: number,
	TotalStardustEarned: number,
	BestRarityOrder: number,
	TotalForges: number?,
}

export type DailyQuestProgress = {
	QuestId: string,
	Progress: number,
	Target: number,
	Claimed: boolean,
}

export type PlayerDailyQuestState = {
	DayKey: string,
	Quests: { DailyQuestProgress },
	AllCompletedBonusClaimed: boolean,
}

export type ActiveBoostEntry = {
	Id: string,
	Label: string,
	LuckMultiplier: number,
	MutationBonus: number,
	ExpiresAt: number,
	SpeedMultiplier: number?,
}

export type PlayerDailyLoginState = {
	LastClaimAt: number,
	StreakDay: number,
	TotalClaims: number,
}

export type PlayerTutorialState = {
	Steps: { [TutorialStepId]: boolean },
	Completed: boolean,
	Skipped: boolean,
	RewardClaimed: boolean,
}

export type PlayerProfile = {
	SchemaVersion: number,
	Stardust: number,
	PityCounter: number,
	HardPityCounter: number,
	EquippedAura: StarId?,
	EquippedCompanion: StarId?,
	UnlockedAuras: { [StarId]: number },
	DiscoveredMutations: { [MutationId]: number },
	StarInventory: { CaughtStarEntry },
	Equipment: PlayerEquipmentState,
	Stats: PlayerStats,
	EquippedTitle: TitleId?,
	UnlockedTitles: { [TitleId]: boolean },
	ClaimedIndexMilestones: { [IndexMilestoneId]: boolean },
	DailyQuests: PlayerDailyQuestState,
	RedeemedCodes: { [string]: boolean },
	DailyLogin: PlayerDailyLoginState,
	ActiveBoosts: { ActiveBoostEntry },
	GroupWelcomeClaimed: boolean?,
	Tutorial: PlayerTutorialState?,
	UnlockedBadges: { [BadgeKey]: boolean }?,
	IntroSeen: boolean?,
	FoundLoreFragments: { [LoreFragmentId]: boolean }?,
	-- Celestial Auras (AuraConfig ids, not StarIds): auraId -> unlock time (os.time)
	CelestialAuras: { [string]: number }?,
	EquippedCelestialAura: string?,
}

export type WeatherState = {
	WeatherId: WeatherId,
	StartedAt: number,
	EndsAt: number,
	LuckMultiplier: number,
	SpawnRateMultiplier: number,
	MutationMultiplier: number,
	NextWeatherId: WeatherId?,
	NextWeatherStartTime: number?,
}

export type WorldStateData = {
	ServerTime: number,
	Weather: WeatherState,
	ActiveStars: { ActiveStarData },
}

export type PlayerMonetizationState = {
	OwnedGamepasses: { [GamepassKey]: boolean },
	EffectiveMaxInventory: number,
	GamepassLuckMultiplier: number,
	FriendLuckMultiplier: number,
	FriendCountOnServer: number,
	HasAutoRoll: boolean,
	IsVIP: boolean,
	QueuedWeatherCount: number,
}

-- ============================================================================
-- Standardized Network Envelope
-- ============================================================================

export type ApiResponse<T> = {
	ok: boolean,
	data: T?,
	errorCode: ErrorCode?,
	message: string?,
}

-- ============================================================================
-- RemoteFunction Payloads & Responses
-- ============================================================================

export type CatchStartPayload = {
	starInstanceId: string,
}

export type CatchSessionData = {
	sessionId: string,
	starInstanceId: string,
	starId: StarId,
	difficulty: number,
	minDuration: number,
	maxDuration: number,
	effectiveCatchBonus: number,
	serverStartTime: number,
	timingZoneBonus: number?,
	catchSpeedMultiplier: number?,
	equippedNet: EquipmentId?,
	equippedLantern: EquipmentId?,
}

export type CatchCompletePayload = {
	sessionId: string,
	success: boolean,
	accuracy: number,
}

export type CatchResultData = {
	caught: boolean,
	starId: StarId,
	mutationId: MutationId?,
	stardustEarned: number,
	entry: CaughtStarEntry?,
	isNewDiscovery: boolean,
	perfectBonusApplied: boolean,
	newStardustTotal: number,
	streak: number?,
	streakLuckBonus: number?,
	streakTierUp: boolean?,
}

export type CatchCancelledPayload = {
	sessionId: string,
}

export type GachaRollPayload = {
	count: number,
}

export type GachaRollOutcome = {
	starId: StarId,
	rarity: RarityId,
	mutationId: MutationId?,
	isNewAura: boolean,
	triggeredPity: boolean,
	triggeredHardPity: boolean,
	duplicateRefundStardust: number,
}

export type GachaRollData = {
	results: { GachaRollOutcome },
	stardustSpent: number,
	stardustRefunded: number,
	newStardustTotal: number,
	pityCounter: number,
	hardPityCounter: number,
}

export type BuyEquipmentPayload = {
	equipmentId: EquipmentId,
}

export type BuyEquipmentResultData = {
	equipmentId: EquipmentId,
	category: EquipmentCategory,
	stardustSpent: number,
	newStardustTotal: number,
	autoEquipped: boolean,
}

export type EquipItemPayload = {
	category: EquipmentCategory,
	equipmentId: EquipmentId,
}

export type EquipItemResultData = {
	category: EquipmentCategory,
	equipmentId: EquipmentId,
}

export type EquipAuraPayload = {
	starId: StarId?,
}

export type EquipAuraResultData = {
	equippedAura: StarId?,
}

-- Celestial Auras (AuraConfig ids). auraId "" unequips.
export type EquipCelestialAuraPayload = {
	auraId: string,
}

export type EquipCelestialAuraResultData = {
	equipped: string,
}

export type AuraUnlockedPayload = {
	auraId: string,
	source: string,
}

export type SellStarsPayload = {
	entryIds: { string }?,
	sellAllUnlocked: boolean?,
}

export type SellStarsResultData = {
	soldCount: number,
	stardustEarned: number,
	newStardustTotal: number,
}

export type ToggleStarLockPayload = {
	entryId: string,
	locked: boolean,
}

export type ToggleStarLockResultData = {
	entryId: string,
	locked: boolean,
}

export type ClaimDailyQuestPayload = {
	questId: string?,
	claimAllBonus: boolean?,
}

export type ClaimDailyQuestResultData = {
	questId: string?,
	claimedAllBonus: boolean,
	stardustEarned: number,
	newStardustTotal: number,
	dailyQuests: PlayerDailyQuestState,
}

export type ClaimIndexMilestonePayload = {
	milestoneId: IndexMilestoneId,
}

export type ClaimIndexMilestoneResultData = {
	milestoneId: IndexMilestoneId,
	stardustEarned: number,
	unlockedTitleId: TitleId,
	newStardustTotal: number,
	luckMultiplier: number,
	mutationBonus: number,
}

export type EquipTitlePayload = {
	titleId: TitleId?,
}

export type EquipTitleResultData = {
	equippedTitle: TitleId?,
}

export type EquipCompanionPayload = {
	starId: StarId?,
}

export type EquipCompanionResultData = {
	equippedCompanion: StarId?,
}

export type PlayerSocialState = {
	userId: number,
	displayName: string,
	auraStarId: StarId?,
	companionStarId: StarId?,
	titleId: TitleId?,
	discoveredCount: number,
	bestRarityOrder: number,
}

export type SocialRosterData = {
	players: { PlayerSocialState },
}

export type PlayerInspectPayload = {
	targetUserId: number,
}

export type PlayerInspectData = {
	userId: number,
	displayName: string,
	username: string,
	titleId: TitleId?,
	titleName: string?,
	auraStarId: StarId?,
	companionStarId: StarId?,
	rarestStarId: StarId?,
	rarestStarName: string?,
	rarestRarity: RarityId?,
	rarestMutationId: MutationId?,
	discoveredCount: number,
	totalCaught: number,
	totalStardustEarned: number,
	isOnline: boolean,
	canTrade: boolean,
}

export type PodiumEntryData = {
	rank: number,
	userId: number,
	username: string,
	displayName: string,
	value: number,
	statLabel: string,
	titleId: TitleId?,
	companionStarId: StarId?,
	rarestStarId: StarId?,
}

export type PodiumUpdatedPayload = {
	updatedAt: number,
	category: string,
	entries: { PodiumEntryData },
}

export type LeaderboardEntryData = {
	rank: number,
	userId: number,
	displayName: string,
	score: number,
	label: string,
}

export type LeaderboardsSnapshotData = {
	updatedAt: number,
	stardust: { LeaderboardEntryData },
	rarity: { LeaderboardEntryData },
	index: { LeaderboardEntryData },
	podium: { PodiumEntryData }?,
}

export type PromptPurchasePayload = {
	kind: "Gamepass" | "Product",
	key: string,
}

export type PromptPurchaseResultData = {
	prompted: boolean,
	kind: "Gamepass" | "Product",
	key: string,
	assetId: number,
}

-- ============================================================================
-- RemoteEvent Broadcast Payloads
-- ============================================================================

export type ProfileUpdatedPayload = {
	reason: string,
	profile: PlayerProfile,
}

export type StarDespawnedPayload = {
	starInstanceId: string,
	reason: StarDespawnReason,
	caughtByUserId: number?,
}

export type RareDiscoveryPayload = {
	userId: number,
	displayName: string,
	starId: StarId,
	rarity: RarityId,
	mutationId: MutationId?,
	source: "Catch" | "Gacha",
}

export type PlayerAuraChangedPayload = {
	userId: number,
	auraStarId: StarId?,
}

export type DailyQuestUpdatedPayload = {
	dailyQuests: PlayerDailyQuestState,
	newlyCompletedQuestIds: { string },
}

export type IndexMilestoneUnlockedPayload = {
	milestoneId: IndexMilestoneId,
	discoveredCount: number,
	totalStars: number,
}

export type PlayerTitleChangedPayload = {
	userId: number,
	titleId: TitleId?,
}

export type PlayerCompanionChangedPayload = {
	userId: number,
	companionStarId: StarId?,
}

export type GlobalAnnouncementPayload = {
	kind: GlobalAnnouncementKind,
	title: string,
	message: string,
	accentColor: Color3,
	crossServer: boolean,
	userId: number?,
	displayName: string?,
	starId: StarId?,
	mutationId: MutationId?,
	rarity: RarityId?,
}

export type PromoCodeConfig = {
	Code: string,
	RewardStardust: number,
	Active: boolean,
	Description: string,
	RewardTitleId: TitleId?,
	RewardBoostLuck: number?,
	RewardBoostMutation: number?,
	RewardBoostDurationSeconds: number?,
}

export type RedeemCodePayload = {
	code: string,
}

export type RedeemCodeResultData = {
	code: string,
	stardustEarned: number,
	newStardustTotal: number,
	description: string,
	unlockedTitleId: TitleId?,
	grantedBoost: ActiveBoostEntry?,
}

export type DailyLoginStateData = {
	CurrentDay: number,
	NextRewardDay: number,
	CanClaim: boolean,
	ClaimedToday: boolean,
	NextClaimAt: number,
	StreakExpiresAt: number,
	TotalClaims: number,
	Rewards: { DailyLoginRewardConfig },
}

export type ClaimDailyLoginResultData = {
	claimedDay: number,
	stardustEarned: number,
	newStardustTotal: number,
	unlockedTitleId: TitleId?,
	grantedBoost: ActiveBoostEntry?,
	nextClaimAt: number,
	isSpecialDay7: boolean,
}

export type ActiveBoostsUpdatedPayload = {
	activeBoosts: { ActiveBoostEntry },
	combinedLuckMultiplier: number,
	combinedMutationBonus: number,
	combinedSpeedMultiplier: number?,
}

-- ============================================================================
-- Trading System Types (Domain J - V3 Phase 8)
-- ============================================================================

export type TradeStatus = "Negotiating" | "Confirming" | "Completed" | "Cancelled"

export type TradeSideSnapshot = {
	userId: number,
	displayName: string,
	offeredStars: { CaughtStarEntry },
	stardustOffer: number,
	isReady: boolean,
	isConfirmed: boolean,
}

export type TradeSessionSnapshot = {
	tradeId: string,
	status: TradeStatus,
	sideA: TradeSideSnapshot,
	sideB: TradeSideSnapshot,
	lastOfferUpdatedAt: number,
	confirmUnlockAt: number,
	cancelReason: string?,
}

export type TradeInvitePayload = {
	targetUserId: number,
}

export type TradeInviteResultData = {
	inviteId: string,
	targetUserId: number,
	expiresAt: number,
}

export type TradeInviteReceivedPayload = {
	inviteId: string,
	fromUserId: number,
	fromDisplayName: string,
	expiresAt: number,
}

export type TradeRespondPayload = {
	inviteId: string,
	accept: boolean,
}

export type TradeRespondResultData = {
	accepted: boolean,
	trade: TradeSessionSnapshot?,
}

export type TradeUpdateOfferPayload = {
	tradeId: string,
	entryIds: { string },
	stardustOffer: number?,
}

export type TradeSetReadyPayload = {
	tradeId: string,
	ready: boolean,
}

export type TradeConfirmPayload = {
	tradeId: string,
}

export type TradeCancelPayload = {
	tradeId: string,
}

export type TradeActionResultData = {
	trade: TradeSessionSnapshot,
}

-- ============================================================================
-- Onboarding Tutorial Types (Domain K - V4 Phase 10)
-- ============================================================================

export type TutorialStateData = {
	Steps: { [TutorialStepId]: boolean },
	CompletedCount: number,
	TotalSteps: number,
	CurrentStepId: TutorialStepId?,
	Completed: boolean,
	Skipped: boolean,
	RewardClaimed: boolean,
	RewardStardust: number,
}

export type TutorialUpdatedPayload = {
	state: TutorialStateData,
	newlyCompletedStepId: TutorialStepId?,
	justCompletedTutorial: boolean,
	stardustRewarded: number,
}

-- ============================================================================
-- Star Forge & AFK Zone Types (Domain L - V5 Phase 12)
-- ============================================================================

export type ForgeCatalogData = {
	Recipes: { ForgeRecipeConfig },
	TotalForges: number,
	ActiveBoosts: { ActiveBoostEntry },
	CombinedLuckMultiplier: number,
	CombinedMutationBonus: number,
	CombinedSpeedMultiplier: number,
	PityThreshold: number?,
	ForgesUntilGuaranteedMutation: number?,
}

export type ForgeCraftPayload = {
	recipeId: ForgeRecipeId,
	sacrificedEntryIds: { string }?,
	autoSelect: boolean?,
}

export type ForgeCraftResultData = {
	recipeId: ForgeRecipeId,
	category: ForgeRecipeCategory,
	stardustSpent: number,
	newStardustTotal: number,
	sacrificedCount: number,
	forgedEntry: CaughtStarEntry?,
	isNewDiscovery: boolean,
	grantedBoost: ActiveBoostEntry?,
	totalForges: number,
	triggeredMutationPity: boolean?,
}

export type ForgeCompletedPayload = {
	recipeId: ForgeRecipeId,
	category: ForgeRecipeCategory,
	displayName: string,
	forgedEntry: CaughtStarEntry?,
	isNewDiscovery: boolean,
	grantedBoost: ActiveBoostEntry?,
	totalForges: number,
	triggeredMutationPity: boolean?,
}

export type AfkRewardTickPayload = {
	stardustEarned: number,
	newStardustTotal: number,
	minutesPresent: number,
	multiplier: number,
	isSeated: boolean,
	nextTickAt: number,
	sessionStardustEarned: number,
	sessionStardustCap: number,
	sessionCapReached: boolean,
	vipBonusApplied: boolean?,
}

export type AfkTeleportAction = "Enter" | "Leave"

export type AfkTeleportPayload = {
	action: AfkTeleportAction,
}

export type AfkTeleportResultData = {
	action: AfkTeleportAction,
	teleported: boolean,
}

-- ============================================================================
-- Roblox Badges & Co-op Ritual Event Types (Domain M - V5 Phase 13)
-- ============================================================================

export type BadgeUnlockedPayload = {
	badgeKey: BadgeKey,
	badgeId: number,
	displayName: string,
	description: string,
	awardedViaRoblox: boolean,
}

export type RitualStateData = {
	Progress: number,
	Target: number,
	IsActive: boolean,
	LuckMultiplier: number,
	StartedAt: number,
	EndsAt: number,
	Label: string,
	LastContributorName: string?,
	TopContributorName: string?,
	TopContributorCount: number?,
}

-- ============================================================================
-- Cozy Emotes System Types (Domain N - V6 Phase 2)
-- ============================================================================

export type EmoteId = "SitSky" | "RaiseLantern" | "Celebrate" | "Meditate"

export type SetEmotePayload = {
	emoteId: EmoteId?,
}

export type PlayerEmoteChangedPayload = {
	userId: number,
	emoteId: EmoteId?,
}

-- ============================================================================
-- Constellations & Observatory Types (Domain P - V7 Phase 2)
-- ============================================================================

export type ConstellationId =
	"DawnTwilight"
	| "MistsAndShards"
	| "SolarEclipse"
	| "CrownOfAstreia"
	| "SecretStars"

export type ConstellationConfig = {
	Id: ConstellationId,
	DisplayName: string,
	Description: string,
	BonusLabel: string,
	StarIds: { StarId },
	AzimuthDeg: number,
	ElevationDeg: number,
	Color: Color3,
	LuckBonus: number?,
	MutationBonus: number?,
	WalkSpeedBonus: number?,
	StardustBonus: number?,
}

export type ConstellationBonusSummary = {
	CompletedCount: number,
	CompletedIds: { [ConstellationId]: boolean },
	LuckMultiplier: number,
	MutationBonus: number,
	WalkSpeedMultiplier: number,
	StardustMultiplier: number,
}

-- ============================================================================
-- Lore Fragments System Types (Domain Q - V7 Phase 4)
-- ============================================================================

export type LoreFragmentConfig = {
	Id: LoreFragmentId,
	Index: number,
	Title: string,
	IslandId: IslandId,
	LocationHint: string,
	LoreText: string,
	Position: Vector3,
	StardustReward: number,
}

export type CollectLoreFragmentPayload = {
	fragmentId: LoreFragmentId,
}

export type CollectLoreFragmentResult = {
	fragmentId: LoreFragmentId,
	title: string,
	loreText: string,
	foundCount: number,
	totalCount: number,
	stardustGranted: number,
	completedAll: boolean,
	unlockedTitleId: TitleId?,
}

-- ============================================================================
-- Admin Panel Types (Server-Locked Creator & Admin Tools)
-- ============================================================================

export type AdminActionPayload = {
	action: string,
	args: { [string]: any }?,
}

export type AdminActionResultData = {
	message: string,
}

return {}
