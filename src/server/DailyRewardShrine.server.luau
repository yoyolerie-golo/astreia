--!strict
--[[
	ASTREIA - Daily Offering Shrine ("Coffre d'Offrande Quotidienne")
	7-day cozy login streak shrine on SanctuaryIsle (West) inside Workspace.SanctuaryProps.
	Persists daily state in a dedicated DataStore ("ASTREIA_DailyRewards_v1") with
	automatic Studio/offline memory fallback, replicates Player attributes
	(DailyStreakDay, DailyRewardReady, DailyNextClaimAt), credits Stardust via
	DataStoreManager.MutateProfile, and registers the "DailyRewardShrine" service.
	ServerScriptService.Server.DailyRewardShrine
]]

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))

local ServerFolder = assert(script.Parent, "[ASTREIA.DailyRewardShrine] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerUtils = require(ServerFolder:WaitForChild("ServerUtils"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))

-- Wait for core dependencies (StarSpawner ensures FloatingIslands exist before raycasting)
local DataStoreManager: ServerTypes.DataStoreManagerApi = Services.WaitFor("DataStoreManager")
Services.WaitFor("StarSpawner")

-- ============================================================================
-- Constants & Types
-- ============================================================================

type DailyRecord = {
	LastClaimAt: number,
	StreakDay: number,
}

type PlayerDailyState = {
	LastClaimAt: number,
	StreakDay: number,
	Dirty: boolean,
}

local DATASTORE_NAME = "ASTREIA_DailyRewards_v1"
local KEY_PREFIX = "Daily_"
local RETRY_BACKOFF_SECONDS: { number } = { 0.5, 1.5, 3.0 }
local BIND_TO_CLOSE_TIMEOUT_SECONDS = 15

local DAILY_REWARDS: { number } = table.freeze({
	150, -- Jour 1
	250, -- Jour 2
	400, -- Jour 3
	600, -- Jour 4
	850, -- Jour 5
	1100, -- Jour 6
	1500, -- Jour 7
})
local MAX_STREAK_DAY = #DAILY_REWARDS

local CLAIM_COOLDOWN_SECONDS = 72000 -- 20 heures
local STREAK_WINDOW_SECONDS = 172800 -- 48 heures
local PROMPT_COOLDOWN_SECONDS = 1.0
local PROMPT_COOLDOWN_KEY = "DailyRewardClaim"
local MAX_INTERACTION_DISTANCE = 22
local ATTRIBUTE_REFRESH_INTERVAL_SECONDS = 30

local PROPS_FOLDER_NAME = "SanctuaryProps"
local SHRINE_MODEL_NAME = "DailyRewardShrine"
local SHRINE_OFFSET_FROM_SANCTUARY = Vector3.new(-28, 0, -4)
local RAYCAST_START_OFFSET_Y = 80
local RAYCAST_LENGTH = 160

-- Cozy Indigo & Gold Palette
local STONE_BASE_COLOR = Color3.fromRGB(34, 28, 56)
local STONE_DAIS_COLOR = Color3.fromRGB(46, 38, 76)
local STONE_PLINTH_COLOR = Color3.fromRGB(38, 31, 64)
local CHEST_INDIGO_BODY = Color3.fromRGB(28, 22, 58)
local CHEST_INDIGO_LID = Color3.fromRGB(38, 30, 78)
local CHEST_INDIGO_CROWN = Color3.fromRGB(48, 38, 94)
local NEON_GOLD_COLOR = Color3.fromRGB(255, 214, 118)
local SOFT_GOLD_END_COLOR = Color3.fromRGB(255, 244, 206)
local UI_BG_COLOR = Color3.fromRGB(20, 16, 40)
local UI_SUBTITLE_COLOR = Color3.fromRGB(230, 224, 250)

-- ============================================================================
-- State
-- ============================================================================

local dailyDataStore: GlobalDataStore? = nil
local memoryFallbackMode = false
local hasWarnedFallback = false
local memoryStore: { [string]: DailyRecord } = {}

local playerStates: { [number]: PlayerDailyState } = {}
local loadingUsers: { [number]: boolean } = {}
local claimingUsers: { [number]: boolean } = {}
local cooldowns = ServerUtils.CreateCooldownTracker()

local shrineAnchorPart: BasePart? = nil
local shrineParticles: ParticleEmitter? = nil

-- ============================================================================
-- DataStore & Fallback Helpers
-- ============================================================================

local function getRecordKey(userId: number): string
	return KEY_PREFIX .. tostring(userId)
end

local function isStudioOfflineError(errStr: string): boolean
	local lower = string.lower(errStr)
	return string.find(lower, "studio access", 1, true) ~= nil
		or string.find(lower, "api services", 1, true) ~= nil
		or string.find(lower, "502", 1, true) ~= nil
		or string.find(lower, "403", 1, true) ~= nil
		or string.find(lower, "not published", 1, true) ~= nil
		or string.find(lower, "cannot be accessed", 1, true) ~= nil
end

local function enableFallbackMode(reason: string)
	memoryFallbackMode = true
	if not hasWarnedFallback then
		hasWarnedFallback = true
		warn(string.format(
			"[ASTREIA.DailyRewardShrine] DataStore indisponible, bascule en mode mémoire locale : %s",
			reason
		))
	end
end

local function initDataStore()
	local ok, result = pcall(function(): GlobalDataStore
		return DataStoreService:GetDataStore(DATASTORE_NAME)
	end)

	if ok and result then
		dailyDataStore = result :: GlobalDataStore
	else
		enableFallbackMode(tostring(result))
	end
end

local function createFreshRecord(): DailyRecord
	return {
		LastClaimAt = 0,
		StreakDay = 1,
	}
end

local function sanitizeRecord(raw: any): DailyRecord
	if type(raw) ~= "table" then
		return createFreshRecord()
	end

	local tbl = raw :: { [any]: any }
	local rawLastClaim = tbl.LastClaimAt
	local rawStreakDay = tbl.StreakDay

	local lastClaimAt = 0
	if type(rawLastClaim) == "number" and ServerUtils.IsFiniteNumber(rawLastClaim) and rawLastClaim >= 0 then
		lastClaimAt = math.floor(rawLastClaim)
	end

	local streakDay = 1
	if type(rawStreakDay) == "number" and ServerUtils.IsFiniteNumber(rawStreakDay) then
		streakDay = math.clamp(math.floor(rawStreakDay), 1, MAX_STREAK_DAY)
	end

	return {
		LastClaimAt = lastClaimAt,
		StreakDay = streakDay,
	}
end

local function loadRecordFromStore(userId: number): DailyRecord
	local key = getRecordKey(userId)
	local store = dailyDataStore

	if memoryFallbackMode or store == nil then
		local cached = memoryStore[key]
		return if cached then sanitizeRecord(cached) else createFreshRecord()
	end

	local lastErr = ""

	for attempt = 1, #RETRY_BACKOFF_SECONDS do
		local ok, data = pcall(function(): any
			return store:GetAsync(key)
		end)

		if ok then
			local record = sanitizeRecord(data)
			memoryStore[key] = {
				LastClaimAt = record.LastClaimAt,
				StreakDay = record.StreakDay,
			}
			return record
		end

		lastErr = tostring(data)
		if isStudioOfflineError(lastErr) then
			enableFallbackMode(lastErr)
			local cached = memoryStore[key]
			return if cached then sanitizeRecord(cached) else createFreshRecord()
		end

		if attempt < #RETRY_BACKOFF_SECONDS then
			task.wait(RETRY_BACKOFF_SECONDS[attempt])
		end
	end

	warn(string.format(
		"[ASTREIA.DailyRewardShrine] Échec lecture DataStore pour userId=%d (%s) — utilisation du cache local.",
		userId,
		lastErr
	))
	local cached = memoryStore[key]
	return if cached then sanitizeRecord(cached) else createFreshRecord()
end

local function saveRecordToStore(userId: number, record: DailyRecord): boolean
	local key = getRecordKey(userId)
	local payload: DailyRecord = {
		LastClaimAt = math.max(0, math.floor(record.LastClaimAt)),
		StreakDay = math.clamp(math.floor(record.StreakDay), 1, MAX_STREAK_DAY),
	}
	memoryStore[key] = payload

	local store = dailyDataStore
	if memoryFallbackMode or store == nil then
		return true
	end

	local lastErr = ""

	for attempt = 1, #RETRY_BACKOFF_SECONDS do
		local ok, err = pcall(function()
			store:SetAsync(key, payload)
		end)

		if ok then
			return true
		end

		lastErr = tostring(err)
		if isStudioOfflineError(lastErr) then
			enableFallbackMode(lastErr)
			return true
		end

		if attempt < #RETRY_BACKOFF_SECONDS then
			task.wait(RETRY_BACKOFF_SECONDS[attempt])
		end
	end

	warn(string.format(
		"[ASTREIA.DailyRewardShrine] Échec sauvegarde DataStore pour userId=%d : %s",
		userId,
		lastErr
	))
	return false
end

-- ============================================================================
-- Daily Streak Logic & Player Attribute Replication
-- ============================================================================

local function normalizeStreakForTime(state: PlayerDailyState, now: number)
	state.StreakDay = math.clamp(math.floor(state.StreakDay), 1, MAX_STREAK_DAY)
	if state.LastClaimAt > 0 and (now - state.LastClaimAt) > STREAK_WINDOW_SECONDS then
		state.StreakDay = 1
	end
end

local function isDailyReady(state: PlayerDailyState, now: number): boolean
	return state.LastClaimAt == 0 or (now - state.LastClaimAt) >= CLAIM_COOLDOWN_SECONDS
end

local function syncPlayerAttributes(player: Player, state: PlayerDailyState)
	if player.Parent == nil then
		return
	end

	local now = os.time()
	normalizeStreakForTime(state, now)

	local ready = isDailyReady(state, now)
	local nextClaimAt = if ready then 0 else (state.LastClaimAt + CLAIM_COOLDOWN_SECONDS)

	player:SetAttribute("DailyStreakDay", state.StreakDay)
	player:SetAttribute("DailyRewardReady", ready)
	player:SetAttribute("DailyNextClaimAt", nextClaimAt)
end

local function loadPlayerState(player: Player)
	local userId = player.UserId
	if playerStates[userId] ~= nil or loadingUsers[userId] then
		return
	end
	loadingUsers[userId] = true

	local record = loadRecordFromStore(userId)
	loadingUsers[userId] = nil

	if player.Parent == nil then
		return
	end

	local state: PlayerDailyState = {
		LastClaimAt = record.LastClaimAt,
		StreakDay = record.StreakDay,
		Dirty = false,
	}
	playerStates[userId] = state
	syncPlayerAttributes(player, state)
end

local function claimDailyReward(player: Player)
	if player.Parent == nil then
		return
	end

	local userId = player.UserId

	-- Server-side distance check
	local anchor = shrineAnchorPart
	if anchor then
		local character = player.Character
		local hrp = if character then character:FindFirstChild("HumanoidRootPart") else nil
		if not hrp or not hrp:IsA("BasePart") then
			return
		end

		local distance = (hrp.Position - anchor.Position).Magnitude
		if distance > MAX_INTERACTION_DISTANCE then
			return
		end
	end

	-- Anti-spam cooldown
	if not cooldowns:CheckAndConsume(userId, PROMPT_COOLDOWN_KEY, PROMPT_COOLDOWN_SECONDS) then
		return
	end

	if claimingUsers[userId] then
		return
	end

	local state = playerStates[userId]
	if not state then
		return
	end

	local now = os.time()
	normalizeStreakForTime(state, now)

	if not isDailyReady(state, now) then
		syncPlayerAttributes(player, state)
		if RunService:IsStudio() then
			local remaining = math.max(0, (state.LastClaimAt + CLAIM_COOLDOWN_SECONDS) - now)
			print(string.format(
				"[ASTREIA.DailyRewardShrine] %s a déjà ouvert l'offrande (prochaine dans %ds, Jour %d). Utilise /daily en Studio pour tester.",
				player.Name,
				remaining,
				state.StreakDay
			))
		end
		return
	end

	local claimedDay = math.clamp(state.StreakDay, 1, MAX_STREAK_DAY)
	local rewardStardust = DAILY_REWARDS[claimedDay]
	local nextDay = if claimedDay >= MAX_STREAK_DAY then 1 else (claimedDay + 1)

	claimingUsers[userId] = true
	local newStardustTotal = 0

	local ok, errCode, errMsg = DataStoreManager.MutateProfile(
		player,
		"DailyReward",
		function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			profile.Stardust += rewardStardust
			profile.Stats.TotalStardustEarned += rewardStardust
			newStardustTotal = profile.Stardust
			return true, nil, nil
		end
	)

	if not ok then
		claimingUsers[userId] = nil
		warn(string.format(
			"[ASTREIA.DailyRewardShrine] Échec du crédit d'offrande quotidienne pour %s (%s): %s",
			player.Name,
			tostring(errCode),
			tostring(errMsg)
		))
		return
	end

	state.LastClaimAt = now
	state.StreakDay = nextDay
	state.Dirty = true
	syncPlayerAttributes(player, state)

	if shrineParticles then
		shrineParticles:Emit(18)
	end

	if RunService:IsStudio() then
		print(string.format(
			"[ASTREIA.DailyRewardShrine] %s a ouvert l'Offrande Quotidienne — Jour %d/%d : +%d Stardust (Total: %d, prochain: Jour %d).",
			player.Name,
			claimedDay,
			MAX_STREAK_DAY,
			rewardStardust,
			newStardustTotal,
			nextDay
		))
	end

	local snapshot: DailyRecord = {
		LastClaimAt = state.LastClaimAt,
		StreakDay = state.StreakDay,
	}

	task.spawn(function()
		local saved = saveRecordToStore(userId, snapshot)
		local current = playerStates[userId]
		if saved and current and current.LastClaimAt == snapshot.LastClaimAt and current.StreakDay == snapshot.StreakDay then
			current.Dirty = false
		end
	end)

	claimingUsers[userId] = nil
end

-- ============================================================================
-- Service API (ServerTypes.DailyRewardShrineApi)
-- ============================================================================

local function resetPlayerDaily(player: Player): boolean
	if player.Parent == nil then
		return false
	end

	local userId = player.UserId
	local state = playerStates[userId]
	if not state then
		state = {
			LastClaimAt = 0,
			StreakDay = 1,
			Dirty = true,
		}
		playerStates[userId] = state
	else
		state.LastClaimAt = 0
		state.StreakDay = math.clamp(math.floor(state.StreakDay), 1, MAX_STREAK_DAY)
		state.Dirty = true
	end

	syncPlayerAttributes(player, state)

	local snapshot: DailyRecord = {
		LastClaimAt = state.LastClaimAt,
		StreakDay = state.StreakDay,
	}
	task.spawn(function()
		local saved = saveRecordToStore(userId, snapshot)
		local current = playerStates[userId]
		if saved and current and current.LastClaimAt == snapshot.LastClaimAt and current.StreakDay == snapshot.StreakDay then
			current.Dirty = false
		end
	end)

	return true
end

local dailyShrineApi: ServerTypes.DailyRewardShrineApi = {
	ResetPlayerDaily = resetPlayerDaily,
}

-- ============================================================================
-- 3D Shrine Construction on SanctuaryIsle
-- ============================================================================

local function ensurePropsFolder(): Folder
	local existing = workspace:FindFirstChild(PROPS_FOLDER_NAME)
	if existing and existing:IsA("Folder") then
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = PROPS_FOLDER_NAME
	folder.Parent = workspace
	return folder
end

local function findGroundY(propsFolder: Folder, x: number, z: number, fallbackY: number): number
	local excluded: { Instance } = { propsFolder }

	local spawnedStars = workspace:FindFirstChild("SpawnedStars")
	if spawnedStars then
		table.insert(excluded, spawnedStars)
	end

	local sanctuaryBoards = workspace:FindFirstChild("SanctuaryBoards")
	if sanctuaryBoards then
		table.insert(excluded, sanctuaryBoards)
	end

	for _, player in ipairs(Players:GetPlayers()) do
		if player.Character then
			table.insert(excluded, player.Character)
		end
	end

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.FilterDescendantsInstances = excluded

	local origin = Vector3.new(x, fallbackY + RAYCAST_START_OFFSET_Y, z)
	local direction = Vector3.new(0, -RAYCAST_LENGTH, 0)
	local result = workspace:Raycast(origin, direction, rayParams)
	if result then
		return result.Position.Y
	end

	return fallbackY
end

local function createBlockPart(
	parent: Instance,
	name: string,
	size: Vector3,
	cframe: CFrame,
	color: Color3,
	material: Enum.Material,
	canCollide: boolean,
	castShadow: boolean
): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = cframe
	part.Color = color
	part.Material = material
	part.Anchored = true
	part.CanCollide = canCollide
	part.CastShadow = castShadow
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

local function createCylinderPart(
	parent: Instance,
	name: string,
	diameter: number,
	height: number,
	cframe: CFrame,
	color: Color3,
	material: Enum.Material,
	canCollide: boolean,
	castShadow: boolean
): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Shape = Enum.PartType.Cylinder
	-- Roblox cylinders align their height along local X; rotate Z by 90 deg to stand upright
	part.Size = Vector3.new(height, diameter, diameter)
	part.CFrame = cframe * CFrame.Angles(0, 0, math.rad(90))
	part.Color = color
	part.Material = material
	part.Anchored = true
	part.CanCollide = canCollide
	part.CastShadow = castShadow
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

local function buildDailyRewardShrine()
	local propsFolder = ensurePropsFolder()

	local existing = propsFolder:FindFirstChild(SHRINE_MODEL_NAME)
	if existing then
		existing:Destroy()
	end

	local sanctuary = Config.IslandsById.SanctuaryIsle
	local targetPos = sanctuary.Center + SHRINE_OFFSET_FROM_SANCTUARY
	local groundY = findGroundY(propsFolder, targetPos.X, targetPos.Z, sanctuary.Center.Y)

	local baseOrigin = Vector3.new(targetPos.X, groundY, targetPos.Z)
	local lookTarget = Vector3.new(sanctuary.Center.X, groundY, sanctuary.Center.Z)
	local baseCFrame = if (lookTarget - baseOrigin).Magnitude > 0.01
		then CFrame.lookAt(baseOrigin, lookTarget)
		else CFrame.new(baseOrigin)

	local model = Instance.new("Model")
	model.Name = SHRINE_MODEL_NAME
	model.Parent = propsFolder

	-- 1. Dark Stone Stepped Pedestal
	local baseHeight = 0.7
	local daisHeight = 0.55
	local plinthHeight = 0.85

	createCylinderPart(
		model,
		"PedestalBase",
		7.4,
		baseHeight,
		baseCFrame * CFrame.new(0, baseHeight * 0.5, 0),
		STONE_BASE_COLOR,
		Enum.Material.Slate,
		true,
		true
	)

	local daisCenterY = baseHeight + daisHeight * 0.5
	createCylinderPart(
		model,
		"PedestalDais",
		5.6,
		daisHeight,
		baseCFrame * CFrame.new(0, daisCenterY, 0),
		STONE_DAIS_COLOR,
		Enum.Material.SmoothPlastic,
		true,
		true
	)

	-- Golden inlaid rune ring around the dais
	createCylinderPart(
		model,
		"DaisGoldRing",
		5.85,
		0.12,
		baseCFrame * CFrame.new(0, baseHeight + 0.08, 0),
		NEON_GOLD_COLOR,
		Enum.Material.Neon,
		false,
		false
	)

	local plinthCenterY = baseHeight + daisHeight + plinthHeight * 0.5
	createBlockPart(
		model,
		"AltarPlinth",
		Vector3.new(4.3, plinthHeight, 3.0),
		baseCFrame * CFrame.new(0, plinthCenterY, 0),
		STONE_PLINTH_COLOR,
		Enum.Material.Slate,
		true,
		true
	)

	-- 2. Celestial Chest (Indigo & Neon Gold)
	local chestBottomY = baseHeight + daisHeight + plinthHeight
	local chestBodyHeight = 1.5
	local chestLidHeight = 0.55
	local chestBodyCenterY = chestBottomY + chestBodyHeight * 0.5
	local chestLidCenterY = chestBottomY + chestBodyHeight + chestLidHeight * 0.5

	local chestBody = createBlockPart(
		model,
		"ChestBody",
		Vector3.new(3.4, chestBodyHeight, 2.2),
		baseCFrame * CFrame.new(0, chestBodyCenterY, 0),
		CHEST_INDIGO_BODY,
		Enum.Material.SmoothPlastic,
		true,
		true
	)
	model.PrimaryPart = chestBody
	shrineAnchorPart = chestBody

	createBlockPart(
		model,
		"ChestLid",
		Vector3.new(3.55, chestLidHeight, 2.35),
		baseCFrame * CFrame.new(0, chestLidCenterY, 0),
		CHEST_INDIGO_LID,
		Enum.Material.SmoothPlastic,
		true,
		true
	)

	createBlockPart(
		model,
		"ChestLidCrown",
		Vector3.new(3.15, 0.24, 1.85),
		baseCFrame * CFrame.new(0, chestLidCenterY + chestLidHeight * 0.5 + 0.12, 0),
		CHEST_INDIGO_CROWN,
		Enum.Material.SmoothPlastic,
		false,
		true
	)

	-- Golden Neon Trim & Straps
	createBlockPart(
		model,
		"GoldTrimBottom",
		Vector3.new(3.52, 0.14, 2.32),
		baseCFrame * CFrame.new(0, chestBottomY + 0.08, 0),
		NEON_GOLD_COLOR,
		Enum.Material.Neon,
		false,
		false
	)

	createBlockPart(
		model,
		"GoldTrimSeam",
		Vector3.new(3.64, 0.14, 2.44),
		baseCFrame * CFrame.new(0, chestBottomY + chestBodyHeight, 0),
		NEON_GOLD_COLOR,
		Enum.Material.Neon,
		false,
		false
	)

	for _, xOffset in ipairs({ -1.15, 1.15 }) do
		createBlockPart(
			model,
			if xOffset < 0 then "GoldStrapLeft" else "GoldStrapRight",
			Vector3.new(0.22, chestBodyHeight + chestLidHeight + 0.12, 2.46),
			baseCFrame * CFrame.new(xOffset, chestBottomY + (chestBodyHeight + chestLidHeight) * 0.5, 0),
			NEON_GOLD_COLOR,
			Enum.Material.Neon,
			false,
			false
		)
	end

	-- Front clasp facing SanctuaryIsle center (-Z in CFrame.lookAt)
	createBlockPart(
		model,
		"GoldFrontClasp",
		Vector3.new(0.56, 0.68, 0.24),
		baseCFrame * CFrame.new(0, chestBottomY + chestBodyHeight - 0.05, -1.18),
		NEON_GOLD_COLOR,
		Enum.Material.Neon,
		false,
		false
	)

	-- 3. Floating Celestial Crystal above the Chest
	local crystalBaseY = chestBottomY + chestBodyHeight + chestLidHeight + 1.55
	local crystalStartCFrame = baseCFrame
		* CFrame.new(0, crystalBaseY, 0)
		* CFrame.Angles(math.rad(35), math.rad(45), math.rad(35))

	local crystal = createBlockPart(
		model,
		"FloatingCrystal",
		Vector3.new(1.0, 1.4, 1.0),
		crystalStartCFrame,
		NEON_GOLD_COLOR,
		Enum.Material.Neon,
		false,
		false
	)

	local floatTween = TweenService:Create(
		crystal,
		TweenInfo.new(2.2, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ CFrame = crystalStartCFrame + Vector3.new(0, 0.45, 0) }
	)
	floatTween:Play()

	-- Soft warm golden PointLight
	local pointLight = Instance.new("PointLight")
	pointLight.Name = "ShrineGlow"
	pointLight.Color = NEON_GOLD_COLOR
	pointLight.Brightness = 1.65
	pointLight.Range = 18
	pointLight.Shadows = false
	pointLight.Parent = crystal

	-- Subtle golden ParticleEmitter
	local particles = Instance.new("ParticleEmitter")
	particles.Name = "GoldenMotes"
	particles.Color = ColorSequence.new(NEON_GOLD_COLOR, SOFT_GOLD_END_COLOR)
	particles.LightEmission = 0.85
	particles.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.22),
		NumberSequenceKeypoint.new(0.65, 0.14),
		NumberSequenceKeypoint.new(1, 0),
	})
	particles.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.2),
		NumberSequenceKeypoint.new(1, 1),
	})
	particles.Lifetime = NumberRange.new(1.6, 2.8)
	particles.Rate = 7
	particles.Speed = NumberRange.new(0.7, 1.6)
	particles.SpreadAngle = Vector2.new(40, 40)
	particles.Parent = crystal
	shrineParticles = particles

	-- 4. Dedicated Upright Anchor for BillboardGui & ProximityPrompt
	local promptAnchor = Instance.new("Part")
	promptAnchor.Name = "PromptAnchor"
	promptAnchor.Size = Vector3.new(1, 1, 1)
	promptAnchor.CFrame = baseCFrame * CFrame.new(0, chestBodyCenterY + 0.4, -0.4)
	promptAnchor.Anchored = true
	promptAnchor.CanCollide = false
	promptAnchor.CanTouch = false
	promptAnchor.CanQuery = false
	promptAnchor.Transparency = 1
	promptAnchor.Parent = model

	-- Cozy BillboardGui
	local billboard = Instance.new("BillboardGui")
	billboard.Name = "ShrineLabel"
	billboard.Adornee = promptAnchor
	billboard.Size = UDim2.fromOffset(280, 62)
	billboard.StudsOffset = Vector3.new(0, 4.4, 0)
	billboard.MaxDistance = 85
	billboard.LightInfluence = 0
	billboard.AlwaysOnTop = false
	billboard.Parent = promptAnchor

	local bg = Instance.new("Frame")
	bg.Name = "Background"
	bg.Size = UDim2.fromScale(1, 1)
	bg.BackgroundColor3 = UI_BG_COLOR
	bg.BackgroundTransparency = 0.18
	bg.BorderSizePixel = 0
	bg.Parent = billboard

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 10)
	corner.Parent = bg

	local stroke = Instance.new("UIStroke")
	stroke.Color = NEON_GOLD_COLOR
	stroke.Thickness = 1.6
	stroke.Transparency = 0.2
	stroke.Parent = bg

	local titleLabel = Instance.new("TextLabel")
	titleLabel.Name = "Title"
	titleLabel.Size = UDim2.new(1, -16, 0, 28)
	titleLabel.Position = UDim2.new(0, 8, 0, 5)
	titleLabel.BackgroundTransparency = 1
	titleLabel.Font = Enum.Font.GothamBold
	titleLabel.Text = "✦ Offrande Quotidienne"
	titleLabel.TextColor3 = NEON_GOLD_COLOR
	titleLabel.TextSize = 18
	titleLabel.TextXAlignment = Enum.TextXAlignment.Center
	titleLabel.Parent = bg

	local subtitleLabel = Instance.new("TextLabel")
	subtitleLabel.Name = "Subtitle"
	subtitleLabel.Size = UDim2.new(1, -16, 0, 22)
	subtitleLabel.Position = UDim2.new(0, 8, 0, 34)
	subtitleLabel.BackgroundTransparency = 1
	subtitleLabel.Font = Enum.Font.GothamMedium
	subtitleLabel.Text = "Jour 1 à 7 • Jusqu'à 1 500 Stardust"
	subtitleLabel.TextColor3 = UI_SUBTITLE_COLOR
	subtitleLabel.TextSize = 13
	subtitleLabel.TextXAlignment = Enum.TextXAlignment.Center
	subtitleLabel.Parent = bg

	-- ProximityPrompt
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "OpenDailyRewardPrompt"
	prompt.ActionText = "Ouvrir l'Offrande"
	prompt.ObjectText = "Coffre Quotidien"
	prompt.HoldDuration = 0.25
	prompt.MaxActivationDistance = 14
	prompt.RequiresLineOfSight = false
	prompt.Parent = promptAnchor

	prompt.Triggered:Connect(function(player: Player)
		claimDailyReward(player)
	end)
end

-- ============================================================================
-- Initialization & Lifecycle
-- ============================================================================

initDataStore()
buildDailyRewardShrine()
Services.Register("DailyRewardShrine", dailyShrineApi)

Players.PlayerAdded:Connect(function(player: Player)
	task.spawn(loadPlayerState, player)
end)

Players.PlayerRemoving:Connect(function(player: Player)
	local userId = player.UserId
	cooldowns:ClearPlayer(userId)
	claimingUsers[userId] = nil

	local state = playerStates[userId]
	playerStates[userId] = nil

	if state and state.Dirty then
		saveRecordToStore(userId, {
			LastClaimAt = state.LastClaimAt,
			StreakDay = state.StreakDay,
		})
	end
end)

for _, existingPlayer in ipairs(Players:GetPlayers()) do
	task.spawn(loadPlayerState, existingPlayer)
end

-- Periodic refresh so online players see DailyRewardReady flip to true when cooldown ends
task.spawn(function()
	while true do
		task.wait(ATTRIBUTE_REFRESH_INTERVAL_SECONDS)
		for _, player in ipairs(Players:GetPlayers()) do
			local state = playerStates[player.UserId]
			if state then
				syncPlayerAttributes(player, state)
			end
		end
	end
end)

game:BindToClose(function()
	if memoryFallbackMode or dailyDataStore == nil then
		return
	end

	local pendingCount = 0
	for userId, state in pairs(playerStates) do
		if state.Dirty then
			pendingCount += 1
			local snapshot: DailyRecord = {
				LastClaimAt = state.LastClaimAt,
				StreakDay = state.StreakDay,
			}
			task.spawn(function()
				saveRecordToStore(userId, snapshot)
				pendingCount -= 1
			end)
		end
	end

	local deadline = os.clock() + BIND_TO_CLOSE_TIMEOUT_SECONDS
	while pendingCount > 0 and os.clock() < deadline do
		task.wait(0.1)
	end
end)
