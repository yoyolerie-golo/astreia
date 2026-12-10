--!strict
--[[
	ASTREIA - Sanctuary Cozy NPCs (Liora, l'Astronome & Orin, le Marchand de Lumiere)
	Spawns two low-poly stylized NPCs on SanctuaryIsle inside Workspace.SanctuaryProps:
	- Liora, l'Astronome: contextual dialogue reacting to active weather, Codex milestones,
	  4/4 Mutation Mastery, and Equipment Set synergy.
	- Orin, le Marchand de Lumiere: sells all unlocked stars in the player's inventory
	  via DataStoreManager.MutateProfile with CodexRewards.GetSellValueMultiplier (1.15x).
	ServerScriptService.Server.SanctuaryNPCs
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))

local ServerFolder = assert(script.Parent, "[ASTREIA.SanctuaryNPCs] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))
local ServerUtils = require(ServerFolder:WaitForChild("ServerUtils"))
local CodexRewards = require(ServerFolder:WaitForChild("CodexRewards"))
local SecurityGuard = require(ServerFolder:WaitForChild("SecurityGuard"))

-- ============================================================================
-- Core Service Dependencies
-- ============================================================================

local DataStoreManager: ServerTypes.DataStoreManagerApi = Services.WaitFor("DataStoreManager")
local _starSpawner: ServerTypes.StarSpawnerApi = Services.WaitFor("StarSpawner")
local WeatherSystem: ServerTypes.WeatherSystemApi = Services.WaitFor("WeatherSystem")

-- ============================================================================
-- Constants & Palette
-- ============================================================================

local PROPS_FOLDER_NAME = "SanctuaryProps"
local LIORA_MODEL_NAME = "LioraAstronomer"
local ORIN_MODEL_NAME = "OrinLightMerchant"

local LIORA_OFFSET = Vector3.new(-14, 0, 14)
local ORIN_OFFSET = Vector3.new(14, 0, 14)
local LOOK_TARGET_OFFSET = Vector3.new(0, 0, 24)

local RAYCAST_START_OFFSET_Y = 80
local RAYCAST_LENGTH = 160

local PROMPT_MAX_ACTIVATION_DISTANCE = 14
local MAX_INTERACTION_DISTANCE = 22
local LIORA_COOLDOWN_SECONDS = 1.5
local ORIN_COOLDOWN_SECONDS = 1.0
local DIALOGUE_DISPLAY_SECONDS = 6.0

local COOLDOWN_KEY_LIORA = "NPC_LioraTalk"
local COOLDOWN_KEY_ORIN = "NPC_OrinSell"
local RATE_LIMIT_KEY_LIORA = "NPC_LioraTalk"
local RATE_LIMIT_KEY_ORIN = "NPC_OrinSell"
local RATE_LIMIT_MAX_PER_WINDOW = 10

local EXCLUDED_RAYCAST_FOLDERS: { string } = {
	"SpawnedStars",
	"SanctuaryBoards",
	"CelestialEvents",
	"IslandTeleporters",
}

-- Shared UI & Stone Colors
local COLOR_STONE_BASE = Color3.fromRGB(48, 44, 68)
local COLOR_STONE_TRIM = Color3.fromRGB(234, 196, 118)
local COLOR_UI_BG = Color3.fromRGB(20, 16, 40)
local COLOR_UI_BUBBLE_BG = Color3.fromRGB(28, 22, 54)
local COLOR_UI_TEXT = Color3.fromRGB(242, 238, 255)
local COLOR_SOFT_GOLD = Color3.fromRGB(255, 220, 134)
local COLOR_WARM_GOLD_GLOW = Color3.fromRGB(255, 212, 116)

-- Liora Palette (Deep Indigo, Lavender, Soft Gold)
local COLOR_LIORA_ROBE_DARK = Color3.fromRGB(34, 28, 72)
local COLOR_LIORA_ROBE_MID = Color3.fromRGB(44, 36, 92)
local COLOR_LIORA_MANTLE = Color3.fromRGB(168, 146, 224)
local COLOR_LIORA_MANTLE_DEEP = Color3.fromRGB(148, 126, 206)
local COLOR_LIORA_COLLAR = Color3.fromRGB(202, 186, 242)
local COLOR_LIORA_SKIN = Color3.fromRGB(248, 228, 214)
local COLOR_LIORA_EYE = Color3.fromRGB(255, 236, 164)
local COLOR_LIORA_HAT = Color3.fromRGB(28, 22, 64)
local COLOR_LANTERN_FRAME = Color3.fromRGB(58, 48, 86)

-- Orin Palette (Amber-Brown, Turquoise, Gold, Glowing Shards)
local COLOR_ORIN_ROBE_DARK = Color3.fromRGB(108, 68, 42)
local COLOR_ORIN_ROBE_MID = Color3.fromRGB(128, 82, 50)
local COLOR_ORIN_LEATHER = Color3.fromRGB(72, 46, 30)
local COLOR_ORIN_CAPE = Color3.fromRGB(52, 174, 178)
local COLOR_ORIN_CAPE_DEEP = Color3.fromRGB(42, 148, 156)
local COLOR_ORIN_SKIN = Color3.fromRGB(242, 214, 192)
local COLOR_ORIN_EYE = Color3.fromRGB(164, 252, 240)
local COLOR_ORIN_PACK = Color3.fromRGB(94, 58, 36)
local COLOR_ORIN_PACK_TRIM = Color3.fromRGB(174, 124, 66)
local COLOR_ORIN_STAFF = Color3.fromRGB(92, 64, 44)
local COLOR_ORIN_NAME = Color3.fromRGB(154, 242, 234)

local SHARD_COLORS: { Color3 } = {
	Color3.fromRGB(255, 214, 118),
	Color3.fromRGB(118, 238, 224),
	Color3.fromRGB(196, 144, 255),
	Color3.fromRGB(255, 146, 210),
	Color3.fromRGB(132, 204, 255),
}

-- ============================================================================
-- Types & Internal State
-- ============================================================================

type DialogueController = {
	BubbleFrame: Frame,
	DialogueLabel: TextLabel,
	Version: number,
}

local LIORA_SECRET_CLUE_1 =
	"Quatre astres secrets attendent l'accord d'un lieu et d'un ciel : veille au Sanctuaire paisible, ou sur l'Atoll sous les Aurores."
local LIORA_SECRET_CLUE_2 =
	"Lorsque la Pluie de Météores ou la Lune de Sang embrase le ciel, la Flèche Céleste attire deux éclats secrets très convoités."

local ORIN_SECRET_SALE_CLUES: { string } = {
	"Psst : l'Atoll des Murmures cache un éclat secret sous les Aurores Boréales.",
	"Astuce : la Flèche Céleste attire des astres secrets sous Météores ou Lune de Sang.",
}
local ORIN_SECRET_IDLE_CLUES: { string } = {
	"Rien à vendre, %s ? File vers l'Atoll des Murmures sous une Aurore Boréale : un éclat secret y résonne en écho !",
	"Sac vide, %s ? Guette la Flèche Céleste sous la Pluie de Météores ou la Lune de Sang : des astres secrets y tombent !",
}

local cooldowns = ServerUtils.CreateCooldownTracker()
local lioraDialogueCursor: { [number]: number } = {}
local lioraLastSpecialWeather: { [number]: Types.WeatherId } = {}
local lioraSecretClueShown: { [number]: boolean } = {}
local orinDialogueCursor: { [number]: number } = {}
local sellingUsers: { [number]: boolean } = {}

-- ============================================================================
-- Workspace & Ground Raycast Helpers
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

local function buildGroundRaycastParams(propsFolder: Folder): RaycastParams
	local excluded: { Instance } = { propsFolder }

	for _, folderName in ipairs(EXCLUDED_RAYCAST_FOLDERS) do
		local folder = workspace:FindFirstChild(folderName)
		if folder then
			table.insert(excluded, folder)
		end
	end

	for _, player in ipairs(Players:GetPlayers()) do
		if player.Character then
			table.insert(excluded, player.Character)
		end
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = excluded
	return params
end

local function sampleGroundY(x: number, z: number, fallbackY: number, rayParams: RaycastParams): number
	local origin = Vector3.new(x, fallbackY + RAYCAST_START_OFFSET_Y, z)
	local direction = Vector3.new(0, -RAYCAST_LENGTH, 0)
	local result = workspace:Raycast(origin, direction, rayParams)
	if result then
		return result.Position.Y
	end
	return fallbackY
end

-- ============================================================================
-- Low-Poly 3D Geometry Helpers
-- ============================================================================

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

local function createBallPart(
	parent: Instance,
	name: string,
	diameter: number,
	cframe: CFrame,
	color: Color3,
	material: Enum.Material,
	canCollide: boolean,
	castShadow: boolean
): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Shape = Enum.PartType.Ball
	part.Size = Vector3.new(diameter, diameter, diameter)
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

local function attachWarmMotes(parent: Instance, colorStart: Color3, colorEnd: Color3, rate: number): ParticleEmitter
	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = "LanternMotes"
	emitter.Color = ColorSequence.new(colorStart, colorEnd)
	emitter.LightEmission = 0.85
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.16),
		NumberSequenceKeypoint.new(0.6, 0.10),
		NumberSequenceKeypoint.new(1, 0),
	})
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.2),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.Lifetime = NumberRange.new(1.2, 2.2)
	emitter.Rate = rate
	emitter.Speed = NumberRange.new(0.5, 1.2)
	emitter.SpreadAngle = Vector2.new(35, 35)
	emitter.Parent = parent
	return emitter
end

local function buildPedestal(model: Model, baseCFrame: CFrame, trimColor: Color3): number
	local stoneHeight = 0.42
	createCylinderPart(
		model,
		"PedestalStone",
		4.6,
		stoneHeight,
		baseCFrame * CFrame.new(0, stoneHeight * 0.5, 0),
		COLOR_STONE_BASE,
		Enum.Material.Slate,
		true,
		true
	)

	local trimHeight = 0.08
	createCylinderPart(
		model,
		"PedestalTrim",
		4.2,
		trimHeight,
		baseCFrame * CFrame.new(0, stoneHeight + trimHeight * 0.5, 0),
		trimColor,
		Enum.Material.SmoothPlastic,
		false,
		false
	)

	return stoneHeight + trimHeight
end

-- ============================================================================
-- Overhead BillboardGui & Dynamic Dialogue Bubble
-- ============================================================================

local function createNpcBillboard(
	anchorPart: BasePart,
	displayNameText: string,
	nameColor: Color3,
	strokeColor: Color3,
	studsOffsetY: number
): DialogueController
	local billboard = Instance.new("BillboardGui")
	billboard.Name = "NpcBillboard"
	billboard.Adornee = anchorPart
	billboard.Size = UDim2.fromOffset(360, 150)
	billboard.StudsOffset = Vector3.new(0, studsOffsetY, 0)
	billboard.MaxDistance = 85
	billboard.LightInfluence = 0
	billboard.AlwaysOnTop = false
	billboard.Parent = anchorPart

	-- Dynamic dialogue bubble (hidden until a player interacts)
	local bubbleFrame = Instance.new("Frame")
	bubbleFrame.Name = "DialogueBubble"
	bubbleFrame.Size = UDim2.new(1, 0, 0, 88)
	bubbleFrame.Position = UDim2.new(0, 0, 0, 2)
	bubbleFrame.BackgroundColor3 = COLOR_UI_BUBBLE_BG
	bubbleFrame.BackgroundTransparency = 0.12
	bubbleFrame.BorderSizePixel = 0
	bubbleFrame.Visible = false
	bubbleFrame.Parent = billboard

	local bubbleCorner = Instance.new("UICorner")
	bubbleCorner.CornerRadius = UDim.new(0, 12)
	bubbleCorner.Parent = bubbleFrame

	local bubbleStroke = Instance.new("UIStroke")
	bubbleStroke.Color = strokeColor
	bubbleStroke.Thickness = 1.6
	bubbleStroke.Transparency = 0.2
	bubbleStroke.Parent = bubbleFrame

	local bubblePadding = Instance.new("UIPadding")
	bubblePadding.PaddingLeft = UDim.new(0, 12)
	bubblePadding.PaddingRight = UDim.new(0, 12)
	bubblePadding.PaddingTop = UDim.new(0, 8)
	bubblePadding.PaddingBottom = UDim.new(0, 8)
	bubblePadding.Parent = bubbleFrame

	local dialogueLabel = Instance.new("TextLabel")
	dialogueLabel.Name = "DialogueLabel"
	dialogueLabel.Size = UDim2.fromScale(1, 1)
	dialogueLabel.BackgroundTransparency = 1
	dialogueLabel.Font = Enum.Font.GothamMedium
	dialogueLabel.Text = ""
	dialogueLabel.TextColor3 = COLOR_UI_TEXT
	dialogueLabel.TextSize = 15
	dialogueLabel.TextWrapped = true
	dialogueLabel.TextXAlignment = Enum.TextXAlignment.Center
	dialogueLabel.TextYAlignment = Enum.TextYAlignment.Center
	dialogueLabel.Parent = bubbleFrame

	-- Persistent cozy nameplate
	local nameFrame = Instance.new("Frame")
	nameFrame.Name = "NamePlate"
	nameFrame.Size = UDim2.fromOffset(278, 42)
	nameFrame.AnchorPoint = Vector2.new(0.5, 0)
	nameFrame.Position = UDim2.new(0.5, 0, 0, 100)
	nameFrame.BackgroundColor3 = COLOR_UI_BG
	nameFrame.BackgroundTransparency = 0.18
	nameFrame.BorderSizePixel = 0
	nameFrame.Parent = billboard

	local nameCorner = Instance.new("UICorner")
	nameCorner.CornerRadius = UDim.new(0, 10)
	nameCorner.Parent = nameFrame

	local nameStroke = Instance.new("UIStroke")
	nameStroke.Color = strokeColor
	nameStroke.Thickness = 1.5
	nameStroke.Transparency = 0.25
	nameStroke.Parent = nameFrame

	local nameLabel = Instance.new("TextLabel")
	nameLabel.Name = "NameLabel"
	nameLabel.Size = UDim2.new(1, -16, 1, 0)
	nameLabel.Position = UDim2.new(0, 8, 0, 0)
	nameLabel.BackgroundTransparency = 1
	nameLabel.Font = Enum.Font.GothamBold
	nameLabel.Text = displayNameText
	nameLabel.TextColor3 = nameColor
	nameLabel.TextSize = 17
	nameLabel.TextXAlignment = Enum.TextXAlignment.Center
	nameLabel.TextYAlignment = Enum.TextYAlignment.Center
	nameLabel.Parent = nameFrame

	return {
		BubbleFrame = bubbleFrame,
		DialogueLabel = dialogueLabel,
		Version = 0,
	}
end

local function showNpcDialogue(controller: DialogueController, text: string)
	controller.Version += 1
	local currentVersion = controller.Version

	controller.DialogueLabel.Text = text
	controller.BubbleFrame.Visible = true

	task.delay(DIALOGUE_DISPLAY_SECONDS, function()
		if controller.Version == currentVersion then
			controller.BubbleFrame.Visible = false
		end
	end)
end

-- ============================================================================
-- PNJ 1 : Liora, l'Astronome
-- ============================================================================

local function buildLioraDialogue(player: Player): string
	local displayName = player.DisplayName
	local weatherState = WeatherSystem.GetCurrentWeatherState()
	local weatherId = weatherState.WeatherId
	local profile = DataStoreManager.GetProfile(player)

	local candidates: { string } = {}

	-- 1. Active Weather Reaction
	if weatherId == "BloodMoon" then
		table.insert(
			candidates,
			string.format(
				"La Lune de Sang illumine l'archipel, %s ! Chance x2,5 et mutations x3 : profite de cet instant rare !",
				displayName
			)
		)
	elseif weatherId == "AuroraBorealis" then
		table.insert(
			candidates,
			string.format(
				"Regarde cette Aurore Boreale, %s ! Ses voiles turquoise multiplient les mutations par 2,2.",
				displayName
			)
		)
	elseif weatherId == "MeteorShower" then
		table.insert(
			candidates,
			string.format(
				"Une Pluie de Meteores traverse le ciel, %s ! Les etoiles tombent deux fois plus vite !",
				displayName
			)
		)
	else
		table.insert(
			candidates,
			string.format(
				"Le Crepuscule Paisible repose sur le Sanctuaire, %s. Un moment parfait pour observer le ciel.",
				displayName
			)
		)
	end

	local hasUndiscoveredSecretStars = false
	if profile then
		local secretTotal = 0
		local secretDiscovered = 0
		for _, starCfg in ipairs(Config.Stars) do
			if starCfg.SecretCondition ~= nil then
				secretTotal += 1
				if (profile.UnlockedAuras[starCfg.Id] or 0) > 0 then
					secretDiscovered += 1
				end
			end
		end
		hasUndiscoveredSecretStars = secretTotal > 0 and secretDiscovered < secretTotal
	end

	-- Prioritize Secret Star clues early in the rotation if the player hasn't discovered all secret stars
	if hasUndiscoveredSecretStars then
		table.insert(candidates, LIORA_SECRET_CLUE_1)
	end

	if profile then
		-- 2. Codex Milestone Progression (25% / 50% / 100%)
		local discoveredCount = CodexRewards.CountDiscoveredStars(profile)
		local totalStars = #Config.Stars
		local nextMilestone: Types.IndexMilestoneConfig? = nil

		for _, milestone in ipairs(Config.IndexMilestones) do
			if discoveredCount < milestone.RequiredStars then
				nextMilestone = milestone
				break
			end
		end

		if nextMilestone then
			local remaining = nextMilestone.RequiredStars - discoveredCount
			local starWord = if remaining == 1 then "etoile" else "etoiles"
			table.insert(
				candidates,
				string.format(
					"Ton Codex compte %d/%d etoiles, %s. Plus que %d %s pour le palier %d%% (%s) !",
					discoveredCount,
					totalStars,
					displayName,
					remaining,
					starWord,
					nextMilestone.ThresholdPercent,
					nextMilestone.DisplayName
				)
			)
		else
			table.insert(
				candidates,
				string.format(
					"Merveilleux, %s ! Ton Codex est complet (%d/%d etoiles) et la benediction d'Astreia brille sur toi !",
					displayName,
					discoveredCount,
					totalStars
				)
			)
		end

		if hasUndiscoveredSecretStars then
			table.insert(candidates, LIORA_SECRET_CLUE_2)
		end

		-- 3. Mutation Mastery (4/4)
		local discoveredMutations = CodexRewards.CountDiscoveredMutations(profile)
		local totalMutations = #Config.Mutations
		if CodexRewards.HasMutationMastery(profile) then
			table.insert(
				candidates,
				string.format(
					"Felicitations %s ! Tu as decouvert %d/%d mutations : Orin t'offre +15%% de Stardust a chaque vente !",
					displayName,
					discoveredMutations,
					totalMutations
				)
			)
		else
			local missingMutations = totalMutations - discoveredMutations
			local mutWord = if missingMutations == 1 then "mutation" else "mutations"
			table.insert(
				candidates,
				string.format(
					"Mutations cataloguees : %d/%d. Decouvre encore %d %s pour debloquer le bonus de vente +15%% chez Orin !",
					discoveredMutations,
					totalMutations,
					missingMutations,
					mutWord
				)
			)
		end

		-- 4. Equipment Set Synergy
		local equipStats = Config.GetCombinedEquipmentStats(
			profile.Equipment.EquippedNet,
			profile.Equipment.EquippedLantern
		)
		if equipStats.SetBonusActive then
			local netCfg = Config.EquipmentById[profile.Equipment.EquippedNet]
			local lanternCfg = Config.EquipmentById[profile.Equipment.EquippedLantern]
			local netName = if netCfg then netCfg.DisplayName else "Filet"
			local lanternName = if lanternCfg then lanternCfg.DisplayName else "Lanterne"
			table.insert(
				candidates,
				string.format(
					"Superbe synergie de palier %d (%s + %s) : tu profites de +10%% Chance et +5%% zone de capture !",
					equipStats.SetBonusTier,
					netName,
					lanternName
				)
			)
		else
			table.insert(
				candidates,
				"Astuce d'astronome : equipe un Filet et une Lanterne du meme palier (2 ou plus) pour activer +10% Chance !"
			)
		end
	end

	if not hasUndiscoveredSecretStars then
		table.insert(candidates, LIORA_SECRET_CLUE_1)
		table.insert(candidates, LIORA_SECRET_CLUE_2)
	end

	-- Prioritize fresh special weather events on the player's first talk during that weather
	if weatherId ~= "TwilightCalm" and lioraLastSpecialWeather[player.UserId] ~= weatherId then
		lioraLastSpecialWeather[player.UserId] = weatherId
		lioraDialogueCursor[player.UserId] = 1
		return candidates[1]
	end

	if weatherId == "TwilightCalm" then
		lioraLastSpecialWeather[player.UserId] = nil
	end

	-- Prioritize a secret-star clue on the player's next talk if they haven't discovered all secret stars
	if hasUndiscoveredSecretStars and not lioraSecretClueShown[player.UserId] then
		lioraSecretClueShown[player.UserId] = true
		lioraDialogueCursor[player.UserId] = 2
		return candidates[2]
	end

	local nextCursor = (lioraDialogueCursor[player.UserId] or 0) + 1
	if nextCursor > #candidates then
		nextCursor = 1
	end
	lioraDialogueCursor[player.UserId] = nextCursor
	return candidates[nextCursor]
end

local function buildLioraNpc(propsFolder: Folder, basePos: Vector3, lookTarget: Vector3)
	local existing = propsFolder:FindFirstChild(LIORA_MODEL_NAME)
	if existing then
		existing:Destroy()
	end

	local horizontalLook = Vector3.new(lookTarget.X, basePos.Y, lookTarget.Z)
	local baseCFrame = if (horizontalLook - basePos).Magnitude > 0.01
		then CFrame.lookAt(basePos, horizontalLook)
		else CFrame.new(basePos)

	local model = Instance.new("Model")
	model.Name = LIORA_MODEL_NAME
	model.Parent = propsFolder

	local standY = buildPedestal(model, baseCFrame, COLOR_STONE_TRIM)

	-- Dark Indigo Robe (tiered cozy silhouette)
	local robeLower = createCylinderPart(
		model,
		"RobeSkirtLower",
		2.45,
		1.50,
		baseCFrame * CFrame.new(0, standY + 0.75, 0),
		COLOR_LIORA_ROBE_DARK,
		Enum.Material.SmoothPlastic,
		true,
		true
	)
	model.PrimaryPart = robeLower

	createCylinderPart(
		model,
		"RobeSkirtUpper",
		2.05,
		1.30,
		baseCFrame * CFrame.new(0, standY + 2.05, 0),
		COLOR_LIORA_ROBE_MID,
		Enum.Material.SmoothPlastic,
		true,
		true
	)

	-- Soft Gold Sash & Front Clasp
	createCylinderPart(
		model,
		"GoldSash",
		1.90,
		0.22,
		baseCFrame * CFrame.new(0, standY + 2.66, 0),
		COLOR_SOFT_GOLD,
		Enum.Material.SmoothPlastic,
		false,
		false
	)
	createBlockPart(
		model,
		"GoldClasp",
		Vector3.new(0.32, 0.32, 0.16),
		baseCFrame * CFrame.new(0, standY + 2.66, -0.96) * CFrame.Angles(0, 0, math.rad(45)),
		COLOR_WARM_GOLD_GLOW,
		Enum.Material.Neon,
		false,
		false
	)

	-- Torso
	createBlockPart(
		model,
		"Torso",
		Vector3.new(1.54, 1.46, 1.04),
		baseCFrame * CFrame.new(0, standY + 3.36, 0),
		COLOR_LIORA_ROBE_MID,
		Enum.Material.SmoothPlastic,
		true,
		true
	)

	-- Lavender Mantle, Collar & Draped Cape
	createBlockPart(
		model,
		"MantleShoulders",
		Vector3.new(2.08, 0.56, 1.32),
		baseCFrame * CFrame.new(0, standY + 3.92, 0.04),
		COLOR_LIORA_MANTLE,
		Enum.Material.SmoothPlastic,
		false,
		true
	)
	createBlockPart(
		model,
		"MantleBack",
		Vector3.new(1.94, 2.55, 0.32),
		baseCFrame * CFrame.new(0, standY + 2.72, 0.72) * CFrame.Angles(math.rad(-8), 0, 0),
		COLOR_LIORA_MANTLE_DEEP,
		Enum.Material.SmoothPlastic,
		false,
		true
	)
	createCylinderPart(
		model,
		"MantleCollar",
		1.42,
		0.28,
		baseCFrame * CFrame.new(0, standY + 4.24, 0),
		COLOR_LIORA_COLLAR,
		Enum.Material.SmoothPlastic,
		false,
		false
	)

	-- Sleeves & Hands
	createBlockPart(
		model,
		"LeftSleeve",
		Vector3.new(0.46, 1.34, 0.48),
		baseCFrame * CFrame.new(-1.06, standY + 3.24, -0.06) * CFrame.Angles(math.rad(8), 0, math.rad(-10)),
		COLOR_LIORA_MANTLE,
		Enum.Material.SmoothPlastic,
		false,
		true
	)
	createBallPart(
		model,
		"LeftHand",
		0.36,
		baseCFrame * CFrame.new(-1.18, standY + 2.54, -0.14),
		COLOR_LIORA_SKIN,
		Enum.Material.SmoothPlastic,
		false,
		false
	)

	createBlockPart(
		model,
		"RightSleeve",
		Vector3.new(0.46, 1.34, 0.48),
		baseCFrame * CFrame.new(1.10, standY + 3.36, -0.34) * CFrame.Angles(math.rad(42), 0, math.rad(12)),
		COLOR_LIORA_MANTLE,
		Enum.Material.SmoothPlastic,
		false,
		true
	)
	createBallPart(
		model,
		"RightHand",
		0.36,
		baseCFrame * CFrame.new(1.26, standY + 2.94, -0.78),
		COLOR_LIORA_SKIN,
		Enum.Material.SmoothPlastic,
		false,
		false
	)

	-- Soft Head & 2 Glowing Eyes (facing -Z)
	createBallPart(
		model,
		"Head",
		1.38,
		baseCFrame * CFrame.new(0, standY + 4.92, 0),
		COLOR_LIORA_SKIN,
		Enum.Material.SmoothPlastic,
		false,
		true
	)
	createBallPart(
		model,
		"LeftEye",
		0.20,
		baseCFrame * CFrame.new(-0.26, standY + 4.96, -0.60),
		COLOR_LIORA_EYE,
		Enum.Material.Neon,
		false,
		false
	)
	createBallPart(
		model,
		"RightEye",
		0.20,
		baseCFrame * CFrame.new(0.26, standY + 4.96, -0.60),
		COLOR_LIORA_EYE,
		Enum.Material.Neon,
		false,
		false
	)

	-- Pointed Astronomer Hat with Golden Band
	local hatTilt = CFrame.Angles(math.rad(6), 0, 0)
	createCylinderPart(
		model,
		"HatBrim",
		3.15,
		0.18,
		baseCFrame * CFrame.new(0, standY + 5.46, 0.04) * hatTilt,
		COLOR_LIORA_HAT,
		Enum.Material.SmoothPlastic,
		false,
		true
	)
	createCylinderPart(
		model,
		"HatGoldBand",
		1.58,
		0.24,
		baseCFrame * CFrame.new(0, standY + 5.66, 0.06) * hatTilt,
		COLOR_WARM_GOLD_GLOW,
		Enum.Material.Neon,
		false,
		false
	)
	createCylinderPart(
		model,
		"HatConeLower",
		1.42,
		0.62,
		baseCFrame * CFrame.new(0, standY + 6.06, 0.10) * hatTilt,
		COLOR_LIORA_HAT,
		Enum.Material.SmoothPlastic,
		false,
		true
	)
	createCylinderPart(
		model,
		"HatConeMid",
		1.02,
		0.58,
		baseCFrame * CFrame.new(0.05, standY + 6.60, 0.18) * CFrame.Angles(math.rad(11), 0, math.rad(-5)),
		COLOR_LIORA_HAT,
		Enum.Material.SmoothPlastic,
		false,
		true
	)
	createCylinderPart(
		model,
		"HatConeUpper",
		0.62,
		0.52,
		baseCFrame * CFrame.new(0.12, standY + 7.08, 0.28) * CFrame.Angles(math.rad(16), 0, math.rad(-9)),
		COLOR_LIORA_HAT,
		Enum.Material.SmoothPlastic,
		false,
		true
	)
	createCylinderPart(
		model,
		"HatConeTip",
		0.28,
		0.38,
		baseCFrame * CFrame.new(0.20, standY + 7.46, 0.40) * CFrame.Angles(math.rad(22), 0, math.rad(-12)),
		COLOR_LIORA_HAT,
		Enum.Material.SmoothPlastic,
		false,
		false
	)
	createBallPart(
		model,
		"HatTipStar",
		0.24,
		baseCFrame * CFrame.new(0.26, standY + 7.66, 0.48),
		COLOR_WARM_GOLD_GLOW,
		Enum.Material.Neon,
		false,
		false
	)

	-- Small Floating Golden Lantern beside her raised hand
	local lanternOrigin = baseCFrame * CFrame.new(1.80, standY + 3.55, -1.05)
	local lanternCore = createBlockPart(
		model,
		"FloatingLanternCore",
		Vector3.new(0.46, 0.62, 0.46),
		lanternOrigin,
		COLOR_WARM_GOLD_GLOW,
		Enum.Material.Neon,
		false,
		false
	)
	local lanternCap = createCylinderPart(
		model,
		"FloatingLanternCap",
		0.62,
		0.16,
		lanternOrigin * CFrame.new(0, 0.39, 0),
		COLOR_LANTERN_FRAME,
		Enum.Material.SmoothPlastic,
		false,
		false
	)
	local lanternBottom = createCylinderPart(
		model,
		"FloatingLanternBottom",
		0.56,
		0.14,
		lanternOrigin * CFrame.new(0, -0.38, 0),
		COLOR_LANTERN_FRAME,
		Enum.Material.SmoothPlastic,
		false,
		false
	)

	local lanternLight = Instance.new("PointLight")
	lanternLight.Name = "LanternGlow"
	lanternLight.Color = COLOR_WARM_GOLD_GLOW
	lanternLight.Brightness = 1.45
	lanternLight.Range = 15
	lanternLight.Shadows = false
	lanternLight.Parent = lanternCore

	attachWarmMotes(lanternCore, COLOR_WARM_GOLD_GLOW, Color3.fromRGB(255, 246, 210), 5)

	local bobInfo = TweenInfo.new(2.1, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true)
	local bobOffset = Vector3.new(0, 0.34, 0)
	TweenService:Create(lanternCore, bobInfo, { CFrame = lanternCore.CFrame + bobOffset }):Play()
	TweenService:Create(lanternCap, bobInfo, { CFrame = lanternCap.CFrame + bobOffset }):Play()
	TweenService:Create(lanternBottom, bobInfo, { CFrame = lanternBottom.CFrame + bobOffset }):Play()

	-- Prompt Anchor, BillboardGui & ProximityPrompt
	local promptAnchor = Instance.new("Part")
	promptAnchor.Name = "PromptAnchor"
	promptAnchor.Size = Vector3.new(1, 1, 1)
	promptAnchor.CFrame = baseCFrame * CFrame.new(0, standY + 3.4, -0.3)
	promptAnchor.Anchored = true
	promptAnchor.CanCollide = false
	promptAnchor.CanTouch = false
	promptAnchor.CanQuery = false
	promptAnchor.Transparency = 1
	promptAnchor.Parent = model

	local dialogueCtrl = createNpcBillboard(
		promptAnchor,
		"Liora • Astronome",
		COLOR_SOFT_GOLD,
		COLOR_SOFT_GOLD,
		5.3
	)

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "TalkToLioraPrompt"
	prompt.ActionText = "Parler"
	prompt.ObjectText = "Liora, l'Astronome"
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = PROMPT_MAX_ACTIVATION_DISTANCE
	prompt.RequiresLineOfSight = false
	prompt.KeyboardKeyCode = Enum.KeyCode.E
	prompt.GamepadKeyCode = Enum.KeyCode.ButtonX
	prompt.Parent = promptAnchor

	local anchorPosition = promptAnchor.Position
	prompt.Triggered:Connect(function(player: Player)
		if not SecurityGuard.CheckRateLimit(player, RATE_LIMIT_KEY_LIORA, RATE_LIMIT_MAX_PER_WINDOW) then
			return
		end

		if not SecurityGuard.IsPlayerWithinRange(player, anchorPosition, MAX_INTERACTION_DISTANCE) then
			SecurityGuard.RecordSuspiciousActivity(player, "LioraTalkOutOfRange")
			return
		end

		if not cooldowns:CheckAndConsume(player.UserId, COOLDOWN_KEY_LIORA, LIORA_COOLDOWN_SECONDS) then
			return
		end

		local line = buildLioraDialogue(player)
		showNpcDialogue(dialogueCtrl, line)
	end)
end

-- ============================================================================
-- PNJ 2 : Orin, le Marchand de Lumiere
-- ============================================================================

local function buildOrinNpc(propsFolder: Folder, basePos: Vector3, lookTarget: Vector3)
	local existing = propsFolder:FindFirstChild(ORIN_MODEL_NAME)
	if existing then
		existing:Destroy()
	end

	local horizontalLook = Vector3.new(lookTarget.X, basePos.Y, lookTarget.Z)
	local baseCFrame = if (horizontalLook - basePos).Magnitude > 0.01
		then CFrame.lookAt(basePos, horizontalLook)
		else CFrame.new(basePos)

	local model = Instance.new("Model")
	model.Name = ORIN_MODEL_NAME
	model.Parent = propsFolder

	local standY = buildPedestal(model, baseCFrame, COLOR_STONE_TRIM)

	-- Warm Amber-Brown Merchant Robe
	local robeLower = createCylinderPart(
		model,
		"RobeLower",
		2.42,
		1.50,
		baseCFrame * CFrame.new(0, standY + 0.75, 0),
		COLOR_ORIN_ROBE_DARK,
		Enum.Material.SmoothPlastic,
		true,
		true
	)
	model.PrimaryPart = robeLower

	createCylinderPart(
		model,
		"RobeUpper",
		2.04,
		1.30,
		baseCFrame * CFrame.new(0, standY + 2.05, 0),
		COLOR_ORIN_ROBE_MID,
		Enum.Material.SmoothPlastic,
		true,
		true
	)

	-- Leather Belt & Gold Buckle
	createCylinderPart(
		model,
		"MerchantBelt",
		1.94,
		0.26,
		baseCFrame * CFrame.new(0, standY + 2.66, 0),
		COLOR_ORIN_LEATHER,
		Enum.Material.SmoothPlastic,
		false,
		false
	)
	createBlockPart(
		model,
		"BeltBuckle",
		Vector3.new(0.38, 0.30, 0.16),
		baseCFrame * CFrame.new(0, standY + 2.66, -0.96),
		COLOR_WARM_GOLD_GLOW,
		Enum.Material.Neon,
		false,
		false
	)

	-- Torso
	createBlockPart(
		model,
		"Torso",
		Vector3.new(1.62, 1.48, 1.08),
		baseCFrame * CFrame.new(0, standY + 3.36, 0),
		COLOR_ORIN_ROBE_MID,
		Enum.Material.SmoothPlastic,
		true,
		true
	)

	-- Turquoise & Gold Cape / Mantle
	createBlockPart(
		model,
		"CapeShoulders",
		Vector3.new(2.14, 0.56, 1.34),
		baseCFrame * CFrame.new(0, standY + 3.94, 0.04),
		COLOR_ORIN_CAPE,
		Enum.Material.SmoothPlastic,
		false,
		true
	)
	createBlockPart(
		model,
		"CapeGoldTrimFront",
		Vector3.new(2.18, 0.14, 0.16),
		baseCFrame * CFrame.new(0, standY + 3.68, -0.62),
		COLOR_SOFT_GOLD,
		Enum.Material.SmoothPlastic,
		false,
		false
	)
	createBlockPart(
		model,
		"CapeBackDrape",
		Vector3.new(1.92, 2.35, 0.28),
		baseCFrame * CFrame.new(0, standY + 2.68, 0.64) * CFrame.Angles(math.rad(-6), 0, 0),
		COLOR_ORIN_CAPE_DEEP,
		Enum.Material.SmoothPlastic,
		false,
		true
	)
	createBlockPart(
		model,
		"CapeHemGold",
		Vector3.new(1.94, 0.16, 0.30),
		baseCFrame * CFrame.new(0, standY + 1.54, 0.76),
		COLOR_SOFT_GOLD,
		Enum.Material.SmoothPlastic,
		false,
		false
	)
	createCylinderPart(
		model,
		"ScarfCollar",
		1.46,
		0.30,
		baseCFrame * CFrame.new(0, standY + 4.24, 0),
		COLOR_ORIN_CAPE,
		Enum.Material.SmoothPlastic,
		false,
		false
	)

	-- Arms & Hands (Left arm holds lantern staff, right arm rests welcomingly)
	createBlockPart(
		model,
		"LeftArm",
		Vector3.new(0.48, 1.36, 0.48),
		baseCFrame * CFrame.new(-1.14, standY + 3.34, -0.28) * CFrame.Angles(math.rad(34), 0, math.rad(-14)),
		COLOR_ORIN_CAPE,
		Enum.Material.SmoothPlastic,
		false,
		true
	)
	createBallPart(
		model,
		"LeftHand",
		0.38,
		baseCFrame * CFrame.new(-1.38, standY + 2.86, -0.58),
		COLOR_ORIN_SKIN,
		Enum.Material.SmoothPlastic,
		false,
		false
	)

	createBlockPart(
		model,
		"RightArm",
		Vector3.new(0.48, 1.36, 0.48),
		baseCFrame * CFrame.new(1.10, standY + 3.24, -0.08) * CFrame.Angles(math.rad(14), 0, math.rad(10)),
		COLOR_ORIN_CAPE,
		Enum.Material.SmoothPlastic,
		false,
		true
	)
	createBallPart(
		model,
		"RightHand",
		0.38,
		baseCFrame * CFrame.new(1.22, standY + 2.58, -0.22),
		COLOR_ORIN_SKIN,
		Enum.Material.SmoothPlastic,
		false,
		false
	)

	-- Soft Head, Bright Eyes & Cozy Merchant Cap
	createBallPart(
		model,
		"Head",
		1.38,
		baseCFrame * CFrame.new(0, standY + 4.92, 0),
		COLOR_ORIN_SKIN,
		Enum.Material.SmoothPlastic,
		false,
		true
	)
	createBallPart(
		model,
		"LeftEye",
		0.20,
		baseCFrame * CFrame.new(-0.26, standY + 4.96, -0.60),
		COLOR_ORIN_EYE,
		Enum.Material.Neon,
		false,
		false
	)
	createBallPart(
		model,
		"RightEye",
		0.20,
		baseCFrame * CFrame.new(0.26, standY + 4.96, -0.60),
		COLOR_ORIN_EYE,
		Enum.Material.Neon,
		false,
		false
	)
	createCylinderPart(
		model,
		"MerchantCapBase",
		1.58,
		0.22,
		baseCFrame * CFrame.new(0, standY + 5.44, 0.04) * CFrame.Angles(math.rad(8), 0, 0),
		COLOR_SOFT_GOLD,
		Enum.Material.SmoothPlastic,
		false,
		false
	)
	createCylinderPart(
		model,
		"MerchantCapCrown",
		1.66,
		0.48,
		baseCFrame * CFrame.new(0, standY + 5.74, 0.08) * CFrame.Angles(math.rad(10), 0, 0),
		COLOR_ORIN_CAPE,
		Enum.Material.SmoothPlastic,
		false,
		true
	)

	-- Backpack Filled with Neon Star Shards (+Z side)
	createBlockPart(
		model,
		"ShardBackpack",
		Vector3.new(1.54, 1.72, 0.90),
		baseCFrame * CFrame.new(0, standY + 3.24, 1.04),
		COLOR_ORIN_PACK,
		Enum.Material.SmoothPlastic,
		false,
		true
	)
	createBlockPart(
		model,
		"BackpackCuff",
		Vector3.new(1.66, 0.24, 1.00),
		baseCFrame * CFrame.new(0, standY + 4.10, 1.04),
		COLOR_ORIN_PACK_TRIM,
		Enum.Material.SmoothPlastic,
		false,
		false
	)

	local shardLayouts = {
		{ Offset = Vector3.new(-0.42, standY + 4.44, 1.02), Size = Vector3.new(0.28, 0.72, 0.28), Rot = Vector3.new(12, 20, -18) },
		{ Offset = Vector3.new(-0.10, standY + 4.58, 1.12), Size = Vector3.new(0.32, 0.88, 0.32), Rot = Vector3.new(-14, 35, -6) },
		{ Offset = Vector3.new(0.24, standY + 4.52, 0.96), Size = Vector3.new(0.30, 0.80, 0.30), Rot = Vector3.new(10, 45, 14) },
		{ Offset = Vector3.new(0.48, standY + 4.38, 1.10), Size = Vector3.new(0.26, 0.66, 0.26), Rot = Vector3.new(-10, 15, 22) },
		{ Offset = Vector3.new(0.02, standY + 4.36, 0.86), Size = Vector3.new(0.26, 0.60, 0.26), Rot = Vector3.new(18, 30, 4) },
	}
	for index, spec in ipairs(shardLayouts) do
		local shardColor = SHARD_COLORS[((index - 1) % #SHARD_COLORS) + 1]
		local shard = createBlockPart(
			model,
			"PackShard_" .. tostring(index),
			spec.Size,
			baseCFrame
				* CFrame.new(spec.Offset)
				* CFrame.Angles(math.rad(spec.Rot.X), math.rad(spec.Rot.Y), math.rad(spec.Rot.Z)),
			shardColor,
			Enum.Material.Neon,
			false,
			false
		)
		if index == 2 then
			local packGlow = Instance.new("PointLight")
			packGlow.Name = "ShardPackGlow"
			packGlow.Color = shardColor
			packGlow.Brightness = 0.9
			packGlow.Range = 9
			packGlow.Shadows = false
			packGlow.Parent = shard
		end
	end

	-- Lantern Staff beside Left Hand
	local staffX = -1.48
	local staffZ = -0.60
	createCylinderPart(
		model,
		"LanternStaffPole",
		0.18,
		5.45,
		baseCFrame * CFrame.new(staffX, standY + 2.72, staffZ),
		COLOR_ORIN_STAFF,
		Enum.Material.Wood,
		false,
		true
	)
	createBlockPart(
		model,
		"LanternStaffArm",
		Vector3.new(0.18, 0.18, 0.72),
		baseCFrame * CFrame.new(staffX, standY + 5.38, staffZ - 0.30),
		COLOR_ORIN_STAFF,
		Enum.Material.Wood,
		false,
		false
	)
	createCylinderPart(
		model,
		"StaffLanternCap",
		0.62,
		0.16,
		baseCFrame * CFrame.new(staffX, standY + 5.08, staffZ - 0.56),
		COLOR_ORIN_LEATHER,
		Enum.Material.SmoothPlastic,
		false,
		false
	)
	local staffLanternCore = createBlockPart(
		model,
		"StaffLanternCore",
		Vector3.new(0.48, 0.66, 0.48),
		baseCFrame * CFrame.new(staffX, standY + 4.68, staffZ - 0.56),
		COLOR_WARM_GOLD_GLOW,
		Enum.Material.Neon,
		false,
		false
	)
	createCylinderPart(
		model,
		"StaffLanternBase",
		0.56,
		0.14,
		baseCFrame * CFrame.new(staffX, standY + 4.28, staffZ - 0.56),
		COLOR_ORIN_LEATHER,
		Enum.Material.SmoothPlastic,
		false,
		false
	)

	local staffLight = Instance.new("PointLight")
	staffLight.Name = "MerchantLanternGlow"
	staffLight.Color = COLOR_WARM_GOLD_GLOW
	staffLight.Brightness = 1.55
	staffLight.Range = 16
	staffLight.Shadows = false
	staffLight.Parent = staffLanternCore

	local lanternMotes = attachWarmMotes(staffLanternCore, COLOR_WARM_GOLD_GLOW, COLOR_ORIN_NAME, 5)

	-- Prompt Anchor, BillboardGui & ProximityPrompt
	local promptAnchor = Instance.new("Part")
	promptAnchor.Name = "PromptAnchor"
	promptAnchor.Size = Vector3.new(1, 1, 1)
	promptAnchor.CFrame = baseCFrame * CFrame.new(0, standY + 3.4, -0.3)
	promptAnchor.Anchored = true
	promptAnchor.CanCollide = false
	promptAnchor.CanTouch = false
	promptAnchor.CanQuery = false
	promptAnchor.Transparency = 1
	promptAnchor.Parent = model

	local dialogueCtrl = createNpcBillboard(
		promptAnchor,
		"Orin • Marchand de Lumière",
		COLOR_ORIN_NAME,
		COLOR_SOFT_GOLD,
		4.7
	)

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "SellToOrinPrompt"
	prompt.ActionText = "Vendre mes étoiles"
	prompt.ObjectText = "Orin, Marchand"
	prompt.HoldDuration = 0.25
	prompt.MaxActivationDistance = PROMPT_MAX_ACTIVATION_DISTANCE
	prompt.RequiresLineOfSight = false
	prompt.KeyboardKeyCode = Enum.KeyCode.E
	prompt.GamepadKeyCode = Enum.KeyCode.ButtonX
	prompt.Parent = promptAnchor

	local anchorPosition = promptAnchor.Position
	prompt.Triggered:Connect(function(player: Player)
		if not SecurityGuard.CheckRateLimit(player, RATE_LIMIT_KEY_ORIN, RATE_LIMIT_MAX_PER_WINDOW) then
			return
		end

		if not SecurityGuard.IsPlayerWithinRange(player, anchorPosition, MAX_INTERACTION_DISTANCE) then
			SecurityGuard.RecordSuspiciousActivity(player, "OrinSellOutOfRange")
			return
		end

		if not cooldowns:CheckAndConsume(player.UserId, COOLDOWN_KEY_ORIN, ORIN_COOLDOWN_SECONDS) then
			return
		end

		if sellingUsers[player.UserId] then
			return
		end
		sellingUsers[player.UserId] = true

		local soldCount = 0
		local stardustEarned = 0
		local masteryBonusApplied = false

		local ok, errCode = DataStoreManager.MutateProfile(
			player,
			"SellStars",
			function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
				local tradeManager = Services.GetOptional("TradeManager") :: ServerTypes.TradeManagerApi?
				local launchBonuses = Services.GetOptional("LaunchBonuses") :: ServerTypes.LaunchBonusesApi?
				local remaining: { Types.CaughtStarEntry } = {}
				local localSoldCount = 0
				local baseStardust = 0

				for _, entry in ipairs(profile.StarInventory) do
					local isLockedInTrade = tradeManager ~= nil
						and tradeManager.IsEntryLockedInTrade(player.UserId, entry.EntryId)
					if entry.Locked == true or isLockedInTrade then
						table.insert(remaining, entry)
					else
						localSoldCount += 1
						baseStardust += math.max(0, math.floor(entry.StardustValue))
					end
				end

				if localSoldCount == 0 then
					return false, "ERR_NO_STARS_TO_SELL", "Aucune etoile deverrouillee a vendre."
				end

				local sellMultiplier = CodexRewards.GetSellValueMultiplier(profile)
				local launchMultiplier = if launchBonuses
					then launchBonuses.GetLaunchStardustMultiplier()
					else 1.0
				local finalEarned = if baseStardust > 0
					then math.max(1, math.floor(baseStardust * sellMultiplier * launchMultiplier + 0.5))
					else 0

				profile.StarInventory = remaining
				profile.Stardust += finalEarned
				profile.Stats.TotalStardustEarned += finalEarned

				soldCount = localSoldCount
				stardustEarned = finalEarned
				masteryBonusApplied = sellMultiplier > 1.0
				return true, nil, nil
			end
		)

		sellingUsers[player.UserId] = nil

		if ok and soldCount > 0 then
			local nextOrinCursor = (orinDialogueCursor[player.UserId] or 0) + 1
			orinDialogueCursor[player.UserId] = nextOrinCursor

			local bonusSuffix = if masteryBonusApplied then " (bonus Maitrise +15% !)" else ""
			local message: string
			if nextOrinCursor % 3 == 0 then
				local clueIdx = ((math.floor(nextOrinCursor / 3) - 1) % #ORIN_SECRET_SALE_CLUES) + 1
				message = string.format(
					"Merci %s ! +%d Stardust (%d)%s — %s",
					player.DisplayName,
					stardustEarned,
					soldCount,
					bonusSuffix,
					ORIN_SECRET_SALE_CLUES[clueIdx]
				)
			else
				message = string.format(
					"Merci %s ! Voici +%d Stardust pour %d etoiles !%s",
					player.DisplayName,
					stardustEarned,
					soldCount,
					bonusSuffix
				)
			end
			showNpcDialogue(dialogueCtrl, message)
			lanternMotes:Emit(14)
		elseif errCode == "ERR_NO_STARS_TO_SELL" then
			local nextOrinCursor = (orinDialogueCursor[player.UserId] or 0) + 1
			orinDialogueCursor[player.UserId] = nextOrinCursor

			if nextOrinCursor % 2 == 0 then
				local clueIdx = ((math.floor(nextOrinCursor / 2) - 1) % #ORIN_SECRET_IDLE_CLUES) + 1
				showNpcDialogue(
					dialogueCtrl,
					string.format(ORIN_SECRET_IDLE_CLUES[clueIdx], player.DisplayName)
				)
			else
				showNpcDialogue(
					dialogueCtrl,
					string.format("Ton sac ne contient aucune etoile deverrouillee, %s !", player.DisplayName)
				)
			end
		elseif errCode == "ERR_PROFILE_NOT_LOADED" then
			showNpcDialogue(
				dialogueCtrl,
				string.format("Patiente un instant, %s, ton sac stellaire finit de charger !", player.DisplayName)
			)
		end
	end)
end

-- ============================================================================
-- Initialization & Player Cleanup
-- ============================================================================

local function initializeSanctuaryNpcs()
	local sanctuary = Config.IslandsById.SanctuaryIsle
	if not sanctuary then
		warn("[ASTREIA.SanctuaryNPCs] Configuration de SanctuaryIsle introuvable.")
		return
	end

	local propsFolder = ensurePropsFolder()
	local rayParams = buildGroundRaycastParams(propsFolder)
	local lookTarget = sanctuary.Center + LOOK_TARGET_OFFSET

	local lioraXZ = sanctuary.Center + LIORA_OFFSET
	local lioraGroundY = sampleGroundY(lioraXZ.X, lioraXZ.Z, sanctuary.Center.Y, rayParams)
	buildLioraNpc(propsFolder, Vector3.new(lioraXZ.X, lioraGroundY, lioraXZ.Z), lookTarget)

	local orinXZ = sanctuary.Center + ORIN_OFFSET
	local orinGroundY = sampleGroundY(orinXZ.X, orinXZ.Z, sanctuary.Center.Y, rayParams)
	buildOrinNpc(propsFolder, Vector3.new(orinXZ.X, orinGroundY, orinXZ.Z), lookTarget)
end

Players.PlayerRemoving:Connect(function(player: Player)
	local userId = player.UserId
	cooldowns:ClearPlayer(userId)
	lioraDialogueCursor[userId] = nil
	lioraLastSpecialWeather[userId] = nil
	lioraSecretClueShown[userId] = nil
	orinDialogueCursor[userId] = nil
	sellingUsers[userId] = nil
end)

initializeSanctuaryNpcs()
