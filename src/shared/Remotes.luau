--!strict
--[[
	ASTREIA - Shared Remotes Registry
	Centralizes all RemoteFunction and RemoteEvent names and typed getters
	matching default.project.json (ReplicatedStorage.Remotes) and NetworkContract.md.
	ReplicatedStorage.Shared.Remotes
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local DEFAULT_WAIT_TIMEOUT = 10

local FunctionNames = table.freeze({
	GetPlayerProfile = "GetPlayerProfile",
	GetWorldState = "GetWorldState",
	RequestCatchStart = "RequestCatchStart",
	RequestCatchComplete = "RequestCatchComplete",
	RequestGachaRoll = "RequestGachaRoll",
	RequestBuyEquipment = "RequestBuyEquipment",
	RequestEquipItem = "RequestEquipItem",
	RequestEquipAura = "RequestEquipAura",
	RequestSellStars = "RequestSellStars",
	RequestToggleStarLock = "RequestToggleStarLock",
	RequestClaimDailyQuest = "RequestClaimDailyQuest",
	RequestClaimIndexMilestone = "RequestClaimIndexMilestone",
	RequestEquipTitle = "RequestEquipTitle",
	RequestEquipCompanion = "RequestEquipCompanion",
	GetLeaderboards = "GetLeaderboards",
	GetSocialRoster = "GetSocialRoster",
	GetMonetizationState = "GetMonetizationState",
	RequestPromptPurchase = "RequestPromptPurchase",
	RequestRedeemCode = "RequestRedeemCode",
	GetDailyLoginState = "GetDailyLoginState",
	RequestClaimDailyLogin = "RequestClaimDailyLogin",
	RequestTradeInvite = "RequestTradeInvite",
	RequestTradeRespond = "RequestTradeRespond",
	RequestTradeUpdateOffer = "RequestTradeUpdateOffer",
	RequestTradeSetReady = "RequestTradeSetReady",
	RequestTradeConfirm = "RequestTradeConfirm",
	RequestTradeCancel = "RequestTradeCancel",
	GetTutorialState = "GetTutorialState",
	RequestSkipTutorial = "RequestSkipTutorial",
	GetForgeCatalog = "GetForgeCatalog",
	RequestForgeCraft = "RequestForgeCraft",
	GetRitualState = "GetRitualState",
	RequestAfkTeleport = "RequestAfkTeleport",
	GetPlayerInspect = "GetPlayerInspect",
	RequestCollectLoreFragment = "RequestCollectLoreFragment",
	RequestEquipCelestialAura = "RequestEquipCelestialAura",
	RequestAdminAction = "RequestAdminAction",
})

local EventNames = table.freeze({
	ProfileUpdated = "ProfileUpdated",
	StarSpawned = "StarSpawned",
	StarDespawned = "StarDespawned",
	WeatherChanged = "WeatherChanged",
	RareDiscoveryAnnounced = "RareDiscoveryAnnounced",
	PlayerAuraChanged = "PlayerAuraChanged",
	CatchCancelled = "CatchCancelled",
	DailyQuestUpdated = "DailyQuestUpdated",
	IndexMilestoneUnlocked = "IndexMilestoneUnlocked",
	PlayerTitleChanged = "PlayerTitleChanged",
	PlayerCompanionChanged = "PlayerCompanionChanged",
	GlobalAnnouncement = "GlobalAnnouncement",
	MonetizationUpdated = "MonetizationUpdated",
	ActiveBoostsUpdated = "ActiveBoostsUpdated",
	TradeInviteReceived = "TradeInviteReceived",
	TradeStateChanged = "TradeStateChanged",
	TutorialUpdated = "TutorialUpdated",
	ForgeCompleted = "ForgeCompleted",
	AfkRewardTick = "AfkRewardTick",
	RitualStateChanged = "RitualStateChanged",
	BadgeUnlocked = "BadgeUnlocked",
	RequestMarkIntroSeen = "RequestMarkIntroSeen",
	RequestSetEmote = "RequestSetEmote",
	PlayerEmoteChanged = "PlayerEmoteChanged",
	PodiumUpdated = "PodiumUpdated",
	AuraUnlocked = "AuraUnlocked",
})

export type FunctionName =
	"GetPlayerProfile"
	| "GetWorldState"
	| "RequestCatchStart"
	| "RequestCatchComplete"
	| "RequestGachaRoll"
	| "RequestBuyEquipment"
	| "RequestEquipItem"
	| "RequestEquipAura"
	| "RequestSellStars"
	| "RequestToggleStarLock"
	| "RequestClaimDailyQuest"
	| "RequestClaimIndexMilestone"
	| "RequestEquipTitle"
	| "RequestEquipCompanion"
	| "GetLeaderboards"
	| "GetSocialRoster"
	| "GetMonetizationState"
	| "RequestPromptPurchase"
	| "RequestRedeemCode"
	| "GetDailyLoginState"
	| "RequestClaimDailyLogin"
	| "RequestTradeInvite"
	| "RequestTradeRespond"
	| "RequestTradeUpdateOffer"
	| "RequestTradeSetReady"
	| "RequestTradeConfirm"
	| "RequestTradeCancel"
	| "GetTutorialState"
	| "RequestSkipTutorial"
	| "GetForgeCatalog"
	| "RequestForgeCraft"
	| "GetRitualState"
	| "RequestAfkTeleport"
	| "GetPlayerInspect"
	| "RequestCollectLoreFragment"
	| "RequestEquipCelestialAura"
	| "RequestAdminAction"

export type EventName =
	"ProfileUpdated"
	| "StarSpawned"
	| "StarDespawned"
	| "WeatherChanged"
	| "RareDiscoveryAnnounced"
	| "PlayerAuraChanged"
	| "CatchCancelled"
	| "DailyQuestUpdated"
	| "IndexMilestoneUnlocked"
	| "PlayerTitleChanged"
	| "PlayerCompanionChanged"
	| "GlobalAnnouncement"
	| "MonetizationUpdated"
	| "ActiveBoostsUpdated"
	| "TradeInviteReceived"
	| "TradeStateChanged"
	| "TutorialUpdated"
	| "ForgeCompleted"
	| "AfkRewardTick"
	| "RitualStateChanged"
	| "BadgeUnlocked"
	| "RequestMarkIntroSeen"
	| "RequestSetEmote"
	| "PlayerEmoteChanged"
	| "PodiumUpdated"
	| "AuraUnlocked"

local function getRemotesFolder(timeoutSeconds: number?): Folder
	local timeout = timeoutSeconds or DEFAULT_WAIT_TIMEOUT
	local folder = ReplicatedStorage:WaitForChild("Remotes", timeout)
	if not folder or not folder:IsA("Folder") then
		error("[ASTREIA.Remotes] ReplicatedStorage.Remotes Folder introuvable. Vérifie default.project.json.")
	end
	return folder
end

local function getRemoteFunction(name: FunctionName, timeoutSeconds: number?): RemoteFunction
	local folder = getRemotesFolder(timeoutSeconds)
	local timeout = timeoutSeconds or DEFAULT_WAIT_TIMEOUT
	local instance = folder:WaitForChild(name, timeout)
	if not instance or not instance:IsA("RemoteFunction") then
		error(string.format("[ASTREIA.Remotes] RemoteFunction '%s' introuvable dans ReplicatedStorage.Remotes.", name))
	end
	return instance
end

local function getRemoteEvent(name: EventName, timeoutSeconds: number?): RemoteEvent
	local folder = getRemotesFolder(timeoutSeconds)
	local timeout = timeoutSeconds or DEFAULT_WAIT_TIMEOUT
	local instance = folder:WaitForChild(name, timeout)
	if not instance or not instance:IsA("RemoteEvent") then
		error(string.format("[ASTREIA.Remotes] RemoteEvent '%s' introuvable dans ReplicatedStorage.Remotes.", name))
	end
	return instance
end

local function getAllFunctions(timeoutSeconds: number?): { [FunctionName]: RemoteFunction }
	local result: { [FunctionName]: RemoteFunction } = {
		GetPlayerProfile = getRemoteFunction("GetPlayerProfile", timeoutSeconds),
		GetWorldState = getRemoteFunction("GetWorldState", timeoutSeconds),
		RequestCatchStart = getRemoteFunction("RequestCatchStart", timeoutSeconds),
		RequestCatchComplete = getRemoteFunction("RequestCatchComplete", timeoutSeconds),
		RequestGachaRoll = getRemoteFunction("RequestGachaRoll", timeoutSeconds),
		RequestBuyEquipment = getRemoteFunction("RequestBuyEquipment", timeoutSeconds),
		RequestEquipItem = getRemoteFunction("RequestEquipItem", timeoutSeconds),
		RequestEquipAura = getRemoteFunction("RequestEquipAura", timeoutSeconds),
		RequestSellStars = getRemoteFunction("RequestSellStars", timeoutSeconds),
		RequestToggleStarLock = getRemoteFunction("RequestToggleStarLock", timeoutSeconds),
		RequestClaimDailyQuest = getRemoteFunction("RequestClaimDailyQuest", timeoutSeconds),
		RequestClaimIndexMilestone = getRemoteFunction("RequestClaimIndexMilestone", timeoutSeconds),
		RequestEquipTitle = getRemoteFunction("RequestEquipTitle", timeoutSeconds),
		RequestEquipCompanion = getRemoteFunction("RequestEquipCompanion", timeoutSeconds),
		GetLeaderboards = getRemoteFunction("GetLeaderboards", timeoutSeconds),
		GetSocialRoster = getRemoteFunction("GetSocialRoster", timeoutSeconds),
		GetMonetizationState = getRemoteFunction("GetMonetizationState", timeoutSeconds),
		RequestPromptPurchase = getRemoteFunction("RequestPromptPurchase", timeoutSeconds),
		RequestRedeemCode = getRemoteFunction("RequestRedeemCode", timeoutSeconds),
		GetDailyLoginState = getRemoteFunction("GetDailyLoginState", timeoutSeconds),
		RequestClaimDailyLogin = getRemoteFunction("RequestClaimDailyLogin", timeoutSeconds),
		RequestTradeInvite = getRemoteFunction("RequestTradeInvite", timeoutSeconds),
		RequestTradeRespond = getRemoteFunction("RequestTradeRespond", timeoutSeconds),
		RequestTradeUpdateOffer = getRemoteFunction("RequestTradeUpdateOffer", timeoutSeconds),
		RequestTradeSetReady = getRemoteFunction("RequestTradeSetReady", timeoutSeconds),
		RequestTradeConfirm = getRemoteFunction("RequestTradeConfirm", timeoutSeconds),
		RequestTradeCancel = getRemoteFunction("RequestTradeCancel", timeoutSeconds),
		GetTutorialState = getRemoteFunction("GetTutorialState", timeoutSeconds),
		RequestSkipTutorial = getRemoteFunction("RequestSkipTutorial", timeoutSeconds),
		GetForgeCatalog = getRemoteFunction("GetForgeCatalog", timeoutSeconds),
		RequestForgeCraft = getRemoteFunction("RequestForgeCraft", timeoutSeconds),
		GetRitualState = getRemoteFunction("GetRitualState", timeoutSeconds),
		RequestAfkTeleport = getRemoteFunction("RequestAfkTeleport", timeoutSeconds),
		GetPlayerInspect = getRemoteFunction("GetPlayerInspect", timeoutSeconds),
		RequestCollectLoreFragment = getRemoteFunction("RequestCollectLoreFragment", timeoutSeconds),
		RequestEquipCelestialAura = getRemoteFunction("RequestEquipCelestialAura", timeoutSeconds),
		RequestAdminAction = getRemoteFunction("RequestAdminAction", timeoutSeconds),
	}
	return table.freeze(result)
end

local function getAllEvents(timeoutSeconds: number?): { [EventName]: RemoteEvent }
	local result: { [EventName]: RemoteEvent } = {
		ProfileUpdated = getRemoteEvent("ProfileUpdated", timeoutSeconds),
		StarSpawned = getRemoteEvent("StarSpawned", timeoutSeconds),
		StarDespawned = getRemoteEvent("StarDespawned", timeoutSeconds),
		WeatherChanged = getRemoteEvent("WeatherChanged", timeoutSeconds),
		RareDiscoveryAnnounced = getRemoteEvent("RareDiscoveryAnnounced", timeoutSeconds),
		PlayerAuraChanged = getRemoteEvent("PlayerAuraChanged", timeoutSeconds),
		CatchCancelled = getRemoteEvent("CatchCancelled", timeoutSeconds),
		DailyQuestUpdated = getRemoteEvent("DailyQuestUpdated", timeoutSeconds),
		IndexMilestoneUnlocked = getRemoteEvent("IndexMilestoneUnlocked", timeoutSeconds),
		PlayerTitleChanged = getRemoteEvent("PlayerTitleChanged", timeoutSeconds),
		PlayerCompanionChanged = getRemoteEvent("PlayerCompanionChanged", timeoutSeconds),
		GlobalAnnouncement = getRemoteEvent("GlobalAnnouncement", timeoutSeconds),
		MonetizationUpdated = getRemoteEvent("MonetizationUpdated", timeoutSeconds),
		ActiveBoostsUpdated = getRemoteEvent("ActiveBoostsUpdated", timeoutSeconds),
		TradeInviteReceived = getRemoteEvent("TradeInviteReceived", timeoutSeconds),
		TradeStateChanged = getRemoteEvent("TradeStateChanged", timeoutSeconds),
		TutorialUpdated = getRemoteEvent("TutorialUpdated", timeoutSeconds),
		ForgeCompleted = getRemoteEvent("ForgeCompleted", timeoutSeconds),
		AfkRewardTick = getRemoteEvent("AfkRewardTick", timeoutSeconds),
		RitualStateChanged = getRemoteEvent("RitualStateChanged", timeoutSeconds),
		BadgeUnlocked = getRemoteEvent("BadgeUnlocked", timeoutSeconds),
		RequestMarkIntroSeen = getRemoteEvent("RequestMarkIntroSeen", timeoutSeconds),
		RequestSetEmote = getRemoteEvent("RequestSetEmote", timeoutSeconds),
		PlayerEmoteChanged = getRemoteEvent("PlayerEmoteChanged", timeoutSeconds),
		PodiumUpdated = getRemoteEvent("PodiumUpdated", timeoutSeconds),
		AuraUnlocked = getRemoteEvent("AuraUnlocked", timeoutSeconds),
	}
	return table.freeze(result)
end

local Remotes = {
	FunctionNames = FunctionNames,
	EventNames = EventNames,
	GetFolder = getRemotesFolder,
	GetFunction = getRemoteFunction,
	GetEvent = getRemoteEvent,
	GetAllFunctions = getAllFunctions,
	GetAllEvents = getAllEvents,
}

return table.freeze(Remotes)
