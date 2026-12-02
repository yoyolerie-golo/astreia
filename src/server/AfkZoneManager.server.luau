--!strict
--[[
	ASTREIA - AFK Cozy Zone Manager ("Feu du Crépuscule" - V5 Phase 12)
	Detects players seated on campfire benches or resting around the Twilight Campfire
	(SanctuaryCampfire) and grants a gentle passive Stardust reward every 60 seconds,
	with a capped continuous-time multiplier (up to x1.50) and an anti-abuse session cap
	that resets cleanly whenever the player resumes active star catching.
	Emits AfkRewardTick (RemoteEvent) and replicates AfkZone* Player attributes.
	ServerScriptService.Server.AfkZoneManager
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local ServerFolder = assert(script.Parent, "[ASTREIA.AfkZoneManager] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerUtils = require(ServerFolder:WaitForChild("ServerUtils"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))
local SecurityGuard = require(ServerFolder:WaitForChild("SecurityGuard"))

-- ============================================================================
-- Dependencies & Remotes
-- ============================================================================

local DataStoreManager: ServerTypes.DataStoreManagerApi = Services.WaitFor("DataStoreManager")
local SanctuaryCampfire: ServerTypes.SanctuaryCampfireApi = Services.WaitFor("SanctuaryCampfire")

local AfkRewardTickEvent = Remotes.GetEvent("AfkRewardTick")
local RequestAfkTeleportRemote = Remotes.GetFunction("RequestAfkTeleport")

-- ============================================================================
-- Constants & State
-- ============================================================================

local AFK_CFG = Config.AfkZone
local LOOP_INTERVAL_SECONDS = 1.0
local VIP_STARDUST_MULTIPLIER = 1.25
local TELEPORT_RATE_LIMIT = 8
local TELEPORT_COOLDOWN_SECONDS = 3.0

type PlayerAfkRecord = {
	Active: boolean,
	IsSeated: boolean,
	PresentSeconds: number,
	SecondsSinceLastTick: number,
	GraceOutsideSeconds: number,
	SessionStardustEarned: number,
	SessionCapReached: boolean,
	NextTickAt: number,
	LastSyncedMinutes: number,
	LastSyncedMultiplier: number,
	LastSyncedVip: boolean?,
}

local records: { [number]: PlayerAfkRecord } = {}
local teleportCooldowns = ServerUtils.CreateCooldownTracker()

-- ============================================================================
-- Helpers
-- ============================================================================

local function createDefaultRecord(): PlayerAfkRecord
	return {
		Active = false,
		IsSeated = false,
		PresentSeconds = 0,
		SecondsSinceLastTick = 0,
		GraceOutsideSeconds = 0,
		SessionStardustEarned = 0,
		SessionCapReached = false,
		NextTickAt = 0,
		LastSyncedMinutes = -1,
		LastSyncedMultiplier = -1,
		LastSyncedVip = nil,
	}
end

local function isPlayerVip(player: Player): boolean
	local monetization = Services.GetOptional("MonetizationManager") :: ServerTypes.MonetizationManagerApi?
	if monetization then
		return monetization.GetPlayerState(player).IsVIP == true
	end
	return false
end

local function computeTimeMultiplier(minutesPresent: number): number
	local steps = math.floor(math.max(0, minutesPresent) / math.max(1, AFK_CFG.MultiplierStepMinutes))
	local rawMult = 1.0 + (steps * AFK_CFG.MultiplierStepAmount)
	local clamped = math.min(AFK_CFG.MaxTimeMultiplier, rawMult)
	return math.floor(clamped * 100 + 0.5) / 100
end

local function syncPlayerAttributes(player: Player, rec: PlayerAfkRecord)
	local minutesPresent = math.floor(rec.PresentSeconds / 60)
	local multiplier = computeTimeMultiplier(minutesPresent)
	local isVip = isPlayerVip(player)

	player:SetAttribute("AfkZoneActive", rec.Active)
	player:SetAttribute("AfkZoneSeated", rec.IsSeated)
	player:SetAttribute("AfkZoneMinutes", minutesPresent)
	player:SetAttribute("AfkZoneMultiplier", multiplier)
	player:SetAttribute("AfkZoneNextTickAt", rec.NextTickAt)
	player:SetAttribute("AfkZoneSessionEarned", rec.SessionStardustEarned)
	player:SetAttribute("AfkZoneCapReached", rec.SessionCapReached)
	player:SetAttribute("AfkZoneVipBonus", isVip)

	rec.LastSyncedMinutes = minutesPresent
	rec.LastSyncedMultiplier = multiplier
	rec.LastSyncedVip = isVip
end

local function getAliveCharacterParts(player: Player): (Model?, Humanoid?, BasePart?)
	local character = player.Character
	if not character then
		return nil, nil, nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return nil, nil, nil
	end
	local hrp = character:FindFirstChild("HumanoidRootPart")
	if not hrp or not hrp:IsA("BasePart") then
		return nil, nil, nil
	end
	return character, humanoid, hrp
end

local function teleportPlayerNearCampfire(player: Player): boolean
	local character, humanoid, hrp = getAliveCharacterParts(player)
	if not character or not humanoid or not hrp then
		return false
	end

	if humanoid.Sit or humanoid.SeatPart ~= nil then
		humanoid.Sit = false
		task.wait()
		if player.Parent ~= Players or not character.Parent or humanoid.Health <= 0 or not hrp.Parent then
			return false
		end
	end

	local _, campfireCenter = SanctuaryCampfire.GetCampfireInfo()
	local targetPos = campfireCenter + Vector3.new(0, 3.5, -7.5)
	local lookTarget = Vector3.new(campfireCenter.X, targetPos.Y, campfireCenter.Z)

	hrp.AssemblyLinearVelocity = Vector3.zero
	hrp.AssemblyAngularVelocity = Vector3.zero
	character:PivotTo(CFrame.lookAt(targetPos, lookTarget))
	return true
end

local function teleportPlayerToSanctuaryPlaza(player: Player): boolean
	local character, humanoid, hrp = getAliveCharacterParts(player)
	if not character or not humanoid or not hrp then
		return false
	end

	if humanoid.Sit or humanoid.SeatPart ~= nil then
		humanoid.Sit = false
		task.wait()
		if player.Parent ~= Players or not character.Parent or humanoid.Health <= 0 or not hrp.Parent then
			return false
		end
	end

	local sanctuaryCfg = Config.IslandsById.SanctuaryIsle
	local targetPos = sanctuaryCfg.Center + Vector3.new(0, 5, 0)

	hrp.AssemblyLinearVelocity = Vector3.zero
	hrp.AssemblyAngularVelocity = Vector3.zero
	character:PivotTo(CFrame.new(targetPos))
	return true
end

local function grantAfkTickReward(
	player: Player,
	rec: PlayerAfkRecord,
	emitWhenCapped: boolean
): (boolean, boolean)
	local currentMinutes = math.floor(rec.PresentSeconds / 60)
	local currentMultiplier = computeTimeMultiplier(currentMinutes)
	local isVip = isPlayerVip(player)
	local remainingCap = math.max(0, AFK_CFG.MaxSessionStardustCap - rec.SessionStardustEarned)

	if remainingCap <= 0 then
		local capDirty = false
		if not rec.SessionCapReached then
			rec.SessionCapReached = true
			capDirty = true
		end
		if emitWhenCapped then
			local profile = DataStoreManager.GetProfile(player)
			local tickPayload: Types.AfkRewardTickPayload = {
				stardustEarned = 0,
				newStardustTotal = if profile then profile.Stardust else 0,
				minutesPresent = currentMinutes,
				multiplier = currentMultiplier,
				isSeated = rec.IsSeated,
				nextTickAt = rec.NextTickAt,
				sessionStardustEarned = rec.SessionStardustEarned,
				sessionStardustCap = AFK_CFG.MaxSessionStardustCap,
				sessionCapReached = true,
				vipBonusApplied = isVip,
			}
			AfkRewardTickEvent:FireClient(player, tickPayload)
			return true, capDirty
		end
		return false, capDirty
	end

	local profile = DataStoreManager.GetProfile(player)
	if not profile then
		return false, false
	end

	local basePerTick = AFK_CFG.BaseStardustPerTick
		+ (if rec.IsSeated then AFK_CFG.SeatedBonusStardust else 0)
	local vipFactor = if isVip then VIP_STARDUST_MULTIPLIER else 1.0
	local rawReward = math.max(1, math.floor(basePerTick * currentMultiplier * vipFactor + 0.5))
	local grantAmount = math.min(rawReward, remainingCap)

	local newTotal = profile.Stardust
	local ok = DataStoreManager.MutateProfile(
		player,
		"AfkZoneReward",
		function(mutableProfile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			mutableProfile.Stardust += grantAmount
			mutableProfile.Stats.TotalStardustEarned += grantAmount
			newTotal = mutableProfile.Stardust
			return true, nil, nil
		end
	)

	if not ok then
		return false, false
	end

	rec.SessionStardustEarned += grantAmount
	if rec.SessionStardustEarned >= AFK_CFG.MaxSessionStardustCap then
		rec.SessionCapReached = true
	end

	local tickPayload: Types.AfkRewardTickPayload = {
		stardustEarned = grantAmount,
		newStardustTotal = newTotal,
		minutesPresent = currentMinutes,
		multiplier = currentMultiplier,
		isSeated = rec.IsSeated,
		nextTickAt = rec.NextTickAt,
		sessionStardustEarned = rec.SessionStardustEarned,
		sessionStardustCap = AFK_CFG.MaxSessionStardustCap,
		sessionCapReached = rec.SessionCapReached,
		vipBonusApplied = isVip,
	}
	AfkRewardTickEvent:FireClient(player, tickPayload)

	if RunService:IsStudio() then
		print(string.format(
			"[ASTREIA.AfkZoneManager] %s +%d Stardust (assis=%s, vip=%s, min=%d, mult=x%.2f, session=%d/%d).",
			player.Name,
			grantAmount,
			tostring(rec.IsSeated),
			tostring(isVip),
			currentMinutes,
			currentMultiplier,
			rec.SessionStardustEarned,
			AFK_CFG.MaxSessionStardustCap
		))
	end

	return true, true
end

local function detectPlayerInAfkZone(
	player: Player,
	campfireModel: Model?,
	campfireCenter: Vector3,
	detectionRadius: number
): (boolean, boolean)
	local character = player.Character
	if not character then
		return false, false
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return false, false
	end

	local seatPart = humanoid.SeatPart
	if seatPart ~= nil then
		if campfireModel ~= nil and seatPart:IsDescendantOf(campfireModel) then
			return true, true
		end
		if (seatPart.Position - campfireCenter).Magnitude <= (detectionRadius + 4) then
			return true, true
		end
	end

	local hrp = character:FindFirstChild("HumanoidRootPart")
	if not hrp or not hrp:IsA("BasePart") then
		return false, false
	end

	local withinRadius = (hrp.Position - campfireCenter).Magnitude <= detectionRadius
	return withinRadius, false
end

local function initPlayer(player: Player)
	local userId = player.UserId
	local rec = records[userId]
	if not rec then
		rec = createDefaultRecord()
		records[userId] = rec
	end
	syncPlayerAttributes(player, rec)
end

-- ============================================================================
-- Public Service API
-- ============================================================================

local function getPlayerState(player: Player): ServerTypes.AfkZoneState
	local rec = records[player.UserId]
	if not rec then
		return {
			Active = false,
			IsSeated = false,
			MinutesPresent = 0,
			Multiplier = 1.0,
			SessionStardustEarned = 0,
			SessionCapReached = false,
			NextTickAt = 0,
		}
	end

	local minutesPresent = math.floor(rec.PresentSeconds / 60)
	return {
		Active = rec.Active,
		IsSeated = rec.IsSeated,
		MinutesPresent = minutesPresent,
		Multiplier = computeTimeMultiplier(minutesPresent),
		SessionStardustEarned = rec.SessionStardustEarned,
		SessionCapReached = rec.SessionCapReached,
		NextTickAt = rec.NextTickAt,
	}
end

local function resetSessionCapOnActivePlay(player: Player)
	local rec = records[player.UserId]
	if not rec then
		return
	end

	if rec.SessionStardustEarned > 0 or rec.SessionCapReached then
		rec.SessionStardustEarned = 0
		rec.SessionCapReached = false
		syncPlayerAttributes(player, rec)
	end
end

local function simulateTickForStudio(player: Player): boolean
	if not RunService:IsStudio() then
		return false
	end

	if player.Parent ~= Players then
		return false
	end

	local profile = DataStoreManager.WaitForProfile(player, 5)
	if not profile or player.Parent ~= Players then
		return false
	end

	local teleported = teleportPlayerNearCampfire(player)
	if not teleported then
		return false
	end

	local userId = player.UserId
	local rec = records[userId]
	if not rec then
		rec = createDefaultRecord()
		records[userId] = rec
	end

	local now = workspace:GetServerTimeNow()
	rec.Active = true
	rec.GraceOutsideSeconds = 0
	rec.SecondsSinceLastTick = 0
	rec.NextTickAt = now + AFK_CFG.TickIntervalSeconds

	local emitted = grantAfkTickReward(player, rec, true)
	syncPlayerAttributes(player, rec)

	print(string.format(
		"[ASTREIA.AfkZoneManager] Simulation Studio AFK pour %s (teleported=%s, tickEmitted=%s, session=%d/%d).",
		player.Name,
		tostring(teleported),
		tostring(emitted),
		rec.SessionStardustEarned,
		AFK_CFG.MaxSessionStardustCap
	))

	return emitted
end

-- ============================================================================
-- RemoteFunction: RequestAfkTeleport
-- ============================================================================

RequestAfkTeleportRemote.OnServerInvoke = function(
	player: Player,
	rawPayload: any
): Types.ApiResponse<Types.AfkTeleportResultData>
	if not SecurityGuard.CheckRateLimit(player, "RequestAfkTeleport", TELEPORT_RATE_LIMIT) then
		return SecurityGuard.RateLimitedError()
	end

	local payload = SecurityGuard.ValidateTable(rawPayload)
	if not payload then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Requête de téléportation AFK invalide.")
	end

	local rawAction = SecurityGuard.ValidateString(payload.action, 1, 16)
	if rawAction ~= "Enter" and rawAction ~= "Leave" then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Action AFK invalide (attendu : Enter ou Leave).")
	end

	local action: Types.AfkTeleportAction = if rawAction == "Enter" then "Enter" else "Leave"
	local userId = player.UserId

	local tradeManager = Services.GetOptional("TradeManager") :: ServerTypes.TradeManagerApi?
	if tradeManager and tradeManager.IsPlayerInTrade(userId) then
		return ServerUtils.Err("ERR_TRADE_BUSY", "Impossible de te téléporter pendant un échange actif.")
	end

	local character, humanoid, hrp = getAliveCharacterParts(player)
	if not character or not humanoid or not hrp then
		return ServerUtils.Err("ERR_INTERNAL", "Ton personnage n'est pas prêt pour la téléportation.")
	end

	if not teleportCooldowns:CheckAndConsume(userId, "AfkTeleport", TELEPORT_COOLDOWN_SECONDS) then
		return ServerUtils.Err("ERR_COOLDOWN_ACTIVE", "Patiente quelques secondes avant de te téléporter à nouveau.")
	end

	local teleported = if action == "Enter"
		then teleportPlayerNearCampfire(player)
		else teleportPlayerToSanctuaryPlaza(player)

	if not teleported then
		return ServerUtils.Err("ERR_INTERNAL", "La téléportation a été interrompue, réessaie.")
	end

	local rec = records[userId]
	if not rec then
		rec = createDefaultRecord()
		records[userId] = rec
	end

	if action == "Enter" then
		local now = workspace:GetServerTimeNow()
		rec.Active = true
		rec.GraceOutsideSeconds = 0
		rec.NextTickAt = now + math.max(1, AFK_CFG.TickIntervalSeconds - rec.SecondsSinceLastTick)
		syncPlayerAttributes(player, rec)
	else
		rec.IsSeated = false
		syncPlayerAttributes(player, rec)
	end

	local result: Types.AfkTeleportResultData = {
		action = action,
		teleported = true,
	}
	return ServerUtils.Ok(result)
end

local api: ServerTypes.AfkZoneManagerApi = {
	GetPlayerState = getPlayerState,
	ResetSessionCapOnActivePlay = resetSessionCapOnActivePlay,
	SimulateTickForStudio = simulateTickForStudio,
}

Services.Register("AfkZoneManager", api)

-- ============================================================================
-- Lifecycle & 1s Campfire AFK Heartbeat Loop
-- ============================================================================

Players.PlayerAdded:Connect(initPlayer)
Players.PlayerRemoving:Connect(function(player: Player)
	records[player.UserId] = nil
	teleportCooldowns:ClearPlayer(player.UserId)
end)

for _, existingPlayer in ipairs(Players:GetPlayers()) do
	initPlayer(existingPlayer)
end

task.spawn(function()
	while true do
		local dt = task.wait(LOOP_INTERVAL_SECONDS)
		local now = workspace:GetServerTimeNow()
		local campfireModel, campfireCenter, campfireRadius = SanctuaryCampfire.GetCampfireInfo()
		local effectiveRadius = math.max(campfireRadius, AFK_CFG.DetectionRadius)

		for _, player in ipairs(Players:GetPlayers()) do
			local userId = player.UserId
			local rec = records[userId]
			if not rec then
				rec = createDefaultRecord()
				records[userId] = rec
			end

			local inZone, isSeated = detectPlayerInAfkZone(player, campfireModel, campfireCenter, effectiveRadius)
			local isVip = isPlayerVip(player)
			local dirty = (isVip ~= rec.LastSyncedVip)

			if inZone then
				rec.GraceOutsideSeconds = 0

				if not rec.Active then
					rec.Active = true
					rec.NextTickAt = now + math.max(1, AFK_CFG.TickIntervalSeconds - rec.SecondsSinceLastTick)
					dirty = true
				end

				if rec.IsSeated ~= isSeated then
					rec.IsSeated = isSeated
					dirty = true
				end

				rec.PresentSeconds += dt
				rec.SecondsSinceLastTick += dt

				local currentMinutes = math.floor(rec.PresentSeconds / 60)
				local currentMultiplier = computeTimeMultiplier(currentMinutes)
				if currentMinutes ~= rec.LastSyncedMinutes or currentMultiplier ~= rec.LastSyncedMultiplier then
					dirty = true
				end

				if rec.SecondsSinceLastTick >= AFK_CFG.TickIntervalSeconds then
					rec.SecondsSinceLastTick -= AFK_CFG.TickIntervalSeconds
					rec.NextTickAt = now + AFK_CFG.TickIntervalSeconds
					dirty = true

					local _, capDirty = grantAfkTickReward(player, rec, false)
					if capDirty then
						dirty = true
					end
				end
			else
				if rec.Active then
					rec.GraceOutsideSeconds += dt
					if rec.IsSeated then
						rec.IsSeated = false
						dirty = true
					end

					if rec.GraceOutsideSeconds >= AFK_CFG.GraceLeaveSeconds then
						rec.Active = false
						rec.IsSeated = false
						rec.PresentSeconds = 0
						rec.SecondsSinceLastTick = 0
						rec.GraceOutsideSeconds = 0
						rec.NextTickAt = 0
						dirty = true
					end
				end
			end

			if dirty then
				syncPlayerAttributes(player, rec)
			end
		end
	end
end)

print(string.format(
	"[ASTREIA.AfkZoneManager] Actif autour du Feu du Crépuscule (%d/+%d Stardust / %ds, max x%.2f, plafond %d).",
	AFK_CFG.BaseStardustPerTick,
	AFK_CFG.SeatedBonusStardust,
	AFK_CFG.TickIntervalSeconds,
	AFK_CFG.MaxTimeMultiplier,
	AFK_CFG.MaxSessionStardustCap
))
