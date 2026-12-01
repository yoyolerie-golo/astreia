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
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))

-- ============================================================================
-- Dependencies & Remotes
-- ============================================================================

local DataStoreManager: ServerTypes.DataStoreManagerApi = Services.WaitFor("DataStoreManager")
local SanctuaryCampfire: ServerTypes.SanctuaryCampfireApi = Services.WaitFor("SanctuaryCampfire")

local AfkRewardTickEvent = Remotes.GetEvent("AfkRewardTick")

-- ============================================================================
-- Constants & State
-- ============================================================================

local AFK_CFG = Config.AfkZone
local LOOP_INTERVAL_SECONDS = 1.0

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
}

local records: { [number]: PlayerAfkRecord } = {}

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
	}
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

	player:SetAttribute("AfkZoneActive", rec.Active)
	player:SetAttribute("AfkZoneSeated", rec.IsSeated)
	player:SetAttribute("AfkZoneMinutes", minutesPresent)
	player:SetAttribute("AfkZoneMultiplier", multiplier)
	player:SetAttribute("AfkZoneNextTickAt", rec.NextTickAt)
	player:SetAttribute("AfkZoneSessionEarned", rec.SessionStardustEarned)
	player:SetAttribute("AfkZoneCapReached", rec.SessionCapReached)

	rec.LastSyncedMinutes = minutesPresent
	rec.LastSyncedMultiplier = multiplier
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

local api: ServerTypes.AfkZoneManagerApi = {
	GetPlayerState = getPlayerState,
	ResetSessionCapOnActivePlay = resetSessionCapOnActivePlay,
}

Services.Register("AfkZoneManager", api)

-- ============================================================================
-- Lifecycle & 1s Campfire AFK Heartbeat Loop
-- ============================================================================

Players.PlayerAdded:Connect(initPlayer)
Players.PlayerRemoving:Connect(function(player: Player)
	records[player.UserId] = nil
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
			local dirty = false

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

					local remainingCap = math.max(0, AFK_CFG.MaxSessionStardustCap - rec.SessionStardustEarned)
					if remainingCap <= 0 then
						if not rec.SessionCapReached then
							rec.SessionCapReached = true
							dirty = true
						end
					else
						local profile = DataStoreManager.GetProfile(player)
						if profile then
							local basePerTick = AFK_CFG.BaseStardustPerTick
								+ (if rec.IsSeated then AFK_CFG.SeatedBonusStardust else 0)
							local rawReward = math.max(1, math.floor(basePerTick * currentMultiplier + 0.5))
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

							if ok then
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
								}
								AfkRewardTickEvent:FireClient(player, tickPayload)

								if RunService:IsStudio() then
									print(string.format(
										"[ASTREIA.AfkZoneManager] %s +%d Stardust (assis=%s, min=%d, mult=x%.2f, session=%d/%d).",
										player.Name,
										grantAmount,
										tostring(rec.IsSeated),
										currentMinutes,
										currentMultiplier,
										rec.SessionStardustEarned,
										AFK_CFG.MaxSessionStardustCap
									))
								end
							end
						end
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
