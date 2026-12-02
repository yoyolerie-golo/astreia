--!strict
--[[
	ASTREIA - Cozy Emotes Wheel & Multi-Player Emote VFX (V6 Phase 2)
	Provides 4 cozy atmospheric emotes synced across all players:
	  1. SitSky       - Contempler le ciel (sit + serene gaze upward)
	  2. RaiseLantern - Lever sa lanterne (raised right arm + warm lantern light & fireflies)
	  3. Celebrate    - Célébrer (2.5 s festive arms & hop + champagne sparkle burst)
	  4. Meditate     - Méditer / Flotter (locked until 5/10 Codex or VIP; gentle float
	                    + rotating luminous ground ring tinted to EquippedAura)

	Controls:
	  - Hotkey X (disabled when typing or when UIBus.IsFocused() is true, e.g. PhotoMode)
	  - Discreet 34x34 HUD button aligned right of SettingsButton (hides on Modal & Focus)
	  - Auto-cancels naturally when walking (MoveDirection.Magnitude > 0.15) or entering FocusMode
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local Modules = script.Parent:WaitForChild("Modules")
local ClientState = require(Modules:WaitForChild("ClientState"))
local Theme = require(Modules:WaitForChild("Theme"))
local UIUtil = require(Modules:WaitForChild("UIUtil"))
local UIBus = require(Modules:WaitForChild("UIBus"))
local Audio = require(Modules:WaitForChild("Audio"))
local Toast = require(Modules:WaitForChild("Toast"))
local Ornate = require(Modules:WaitForChild("Ornate"))
local Icons = require(Modules:WaitForChild("Icons"))
local Settings = require(Modules:WaitForChild("Settings"))

local create = UIUtil.create
local DS = Theme.DS
local D = DS.Colors
local DSF = DS.Fonts

local NIGHT_BG = Color3.fromHex("#0D152B")
local GOLD_BORDER = Color3.fromHex("#E6C27A")
local GOLD_LIGHT = Color3.fromHex("#F5E6C4")
local IVORY_TEXT = Color3.fromHex("#F5F0E6")
local LANTERN_WARM = Color3.fromRGB(240, 196, 126)

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui")
local isTouchOnly = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

ClientState.Start()

-- ============================================================================
-- Emote Definitions
-- ============================================================================

type EmoteId = Types.EmoteId

type EmoteDef = {
	id: EmoteId,
	title: string,
	subtitle: string,
	iconKey: string,
	requiresUnlock: boolean,
	duration: number?,
}

local EMOTES: { EmoteDef } = {
	{
		id = "SitSky",
		title = "Contempler",
		subtitle = "Observer le ciel étoilé",
		iconKey = "Twilight",
		requiresUnlock = false,
		duration = nil,
	},
	{
		id = "RaiseLantern",
		title = "Lanterne",
		subtitle = "Lever sa lueur chaude",
		iconKey = "LanternCelestial",
		requiresUnlock = false,
		duration = nil,
	},
	{
		id = "Celebrate",
		title = "Célébrer",
		subtitle = "Joie & étincelles d'or",
		iconKey = "MeteorShower",
		requiresUnlock = false,
		duration = 2.5,
	},
	{
		id = "Meditate",
		title = "Méditer",
		subtitle = "Flottement & anneau astral",
		iconKey = "Aurora",
		requiresUnlock = true,
		duration = nil,
	},
}

local VALID_EMOTES: { [string]: EmoteDef } = {}
for _, def in ipairs(EMOTES) do
	VALID_EMOTES[def.id] = def
end

local MEDITATE_REQUIRED_CODEX = 5
local CELEBRATE_DURATION = 2.5
local WALK_CANCEL_SPEED = 0.15
local WALK_GRACE_SECONDS = 0.25

-- ============================================================================
-- Remotes (RequestSetEmote & PlayerEmoteChanged)
-- ============================================================================

local RequestSetEmoteEvent = Remotes.GetEvent("RequestSetEmote")
local PlayerEmoteChangedEvent = Remotes.GetEvent("PlayerEmoteChanged")

local function sendSetEmote(emoteId: EmoteId?)
	local payload: Types.SetEmotePayload = {
		emoteId = emoteId,
	}
	RequestSetEmoteEvent:FireServer(payload)
end

-- ============================================================================
-- Unlock Status (Client Mirror of Server: Codex >= 5 or VIP)
-- ============================================================================

local function getDiscoveredCodexCount(): number
	local profile = ClientState.GetProfile()
	if profile and type(profile.UnlockedAuras) == "table" then
		local count = 0
		for _ in profile.UnlockedAuras do
			count += 1
		end
		return count
	end
	local attr = localPlayer:GetAttribute("DiscoveredStars")
	if type(attr) == "number" then
		return math.max(0, math.floor(attr))
	end
	return 0
end

local function isLocalPlayerVIP(): boolean
	if localPlayer:GetAttribute("IsVIP") == true or localPlayer:GetAttribute("VIPGolden") == true then
		return true
	end
	local mon = ClientState.GetMonetization()
	if type(mon) == "table" then
		if mon.IsVIP == true then
			return true
		end
		if type(mon.OwnedGamepasses) == "table" and mon.OwnedGamepasses.VIPGolden == true then
			return true
		end
	end
	return false
end

local function isMeditateUnlocked(): boolean
	return isLocalPlayerVIP() or getDiscoveredCodexCount() >= MEDITATE_REQUIRED_CODEX
end

-- ============================================================================
-- Multi-Player 3D Emote VFX & Procedural Poses
-- ============================================================================

local fxRootFolder: Folder = create("Folder", {
	Name = "AstreiaEmoteFX",
	Parent = Workspace,
})

type MeditateRingVisual = {
	part: BasePart,
	outerStroke: UIStroke,
	innerStroke: UIStroke,
	glowDisc: Frame,
	diamonds: { Frame },
	light: PointLight,
	emitter: ParticleEmitter,
}

type PlayerEmoteState = {
	player: Player,
	emoteId: EmoteId?,
	startedAt: number,
	character: Model?,
	humanoid: Humanoid?,
	root: BasePart?,
	ownedInstances: { Instance },
	meditateRing: MeditateRingVisual?,
	didSitLocal: boolean,
	celebrateStopToken: number,
	playerConns: { RBXScriptConnection },
	charConns: { RBXScriptConnection },
}

local playerStates: { [Player]: PlayerEmoteState } = {}
local localActiveEmote: EmoteId? = nil
local localEmoteStartedAt = 0

local refreshMenuCards: () -> () = function() end
local refreshHudTriggerVisual: () -> () = function() end

local function getPlayerAuraColors(player: Player): (Color3, Color3)
	local attr = player:GetAttribute("EquippedAura")
	if type(attr) == "string" and attr ~= "" then
		local star = Config.StarsById[attr :: any]
		if star then
			return star.AuraColor, star.SecondaryColor
		end
	end
	if player == localPlayer then
		local profile = ClientState.GetProfile()
		if profile and profile.EquippedAura then
			local star = Config.StarsById[profile.EquippedAura]
			if star then
				return star.AuraColor, star.SecondaryColor
			end
		end
	end
	return GOLD_BORDER, GOLD_LIGHT
end

local function updateMeditateRingColors(state: PlayerEmoteState)
	local ring = state.meditateRing
	if not ring or not ring.part.Parent then
		return
	end
	local primary, secondary = getPlayerAuraColors(state.player)
	ring.outerStroke.Color = primary
	ring.innerStroke.Color = secondary
	ring.glowDisc.BackgroundColor3 = primary
	for _, d in ipairs(ring.diamonds) do
		d.BackgroundColor3 = secondary
	end
	ring.light.Color = primary
	ring.emitter.Color = ColorSequence.new(primary, secondary)
end

local function cleanupVisuals(state: PlayerEmoteState)
	state.celebrateStopToken += 1

	if state.didSitLocal then
		state.didSitLocal = false
		local hum = state.humanoid
		if hum and hum.Parent and hum.SeatPart == nil and hum.Sit then
			hum.Sit = false
		end
	end

	state.meditateRing = nil
	for _, inst in ipairs(state.ownedInstances) do
		if inst.Parent then
			inst:Destroy()
		end
	end
	table.clear(state.ownedInstances)
end

local function trackOwned(state: PlayerEmoteState, inst: Instance): Instance
	table.insert(state.ownedInstances, inst)
	return inst
end

local function buildLanternFX(state: PlayerEmoteState)
	local char = state.character
	local root = state.root
	if not char or not root then
		return
	end

	local hand = char:FindFirstChild("RightHand") or char:FindFirstChild("Right Arm") or root
	local targetPart = if hand and hand:IsA("BasePart") then hand else root

	local attachment: Attachment = create("Attachment", {
		Name = "AstreiaEmoteLanternAnchor",
		Position = Vector3.new(0, 0.35, -0.35),
		Parent = targetPart,
	})
	trackOwned(state, attachment)

	create("PointLight", {
		Name = "LanternGlow",
		Color = LANTERN_WARM,
		Brightness = 1.6,
		Range = 18,
		Shadows = false,
		Parent = attachment,
	})

	create("ParticleEmitter", {
		Name = "LanternFireflies",
		Color = ColorSequence.new(GOLD_LIGHT, LANTERN_WARM),
		LightEmission = 0.72,
		LightInfluence = 0,
		Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(0.25, 0.14),
			NumberSequenceKeypoint.new(0.75, 0.12),
			NumberSequenceKeypoint.new(1, 0),
		}),
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.2, 0.28),
			NumberSequenceKeypoint.new(0.8, 0.35),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Lifetime = NumberRange.new(1.8, 2.8),
		Rate = 4,
		Speed = NumberRange.new(0.25, 0.85),
		SpreadAngle = Vector2.new(180, 180),
		Acceleration = Vector3.new(0, 0.45, 0),
		Drag = 1.4,
		Parent = attachment,
	})
end

local function buildCelebrateFX(state: PlayerEmoteState)
	local root = state.root
	local hum = state.humanoid
	if not root then
		return
	end

	local attachment: Attachment = create("Attachment", {
		Name = "AstreiaEmoteCelebrateAnchor",
		Position = Vector3.new(0, 0.6, 0),
		Parent = root,
	})
	trackOwned(state, attachment)

	local burst: ParticleEmitter = create("ParticleEmitter", {
		Name = "ChampagneSparkles",
		Color = ColorSequence.new(GOLD_LIGHT, GOLD_BORDER),
		LightEmission = 0.78,
		LightInfluence = 0,
		Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.06),
			NumberSequenceKeypoint.new(0.25, 0.24),
			NumberSequenceKeypoint.new(1, 0),
		}),
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.2),
			NumberSequenceKeypoint.new(0.7, 0.35),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Lifetime = NumberRange.new(0.8, 1.5),
		Rate = 0,
		Speed = NumberRange.new(5, 11),
		SpreadAngle = Vector2.new(75, 180),
		EmissionDirection = Enum.NormalId.Top,
		Acceleration = Vector3.new(0, -8, 0),
		Drag = 2.0,
		RotSpeed = NumberRange.new(-140, 140),
		Parent = attachment,
	})
	burst:Emit(28)

	local shimmer: ParticleEmitter = create("ParticleEmitter", {
		Name = "ChampagneShimmer",
		Color = ColorSequence.new(GOLD_BORDER, GOLD_LIGHT),
		LightEmission = 0.65,
		LightInfluence = 0,
		Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(0.3, 0.16),
			NumberSequenceKeypoint.new(1, 0),
		}),
		Transparency = NumberSequence.new(0.28, 1),
		Lifetime = NumberRange.new(0.9, 1.4),
		Rate = 10,
		Speed = NumberRange.new(1.2, 3.0),
		SpreadAngle = Vector2.new(180, 180),
		Acceleration = Vector3.new(0, 1.2, 0),
		Drag = 1.6,
		Parent = attachment,
	})

	if state.player == localPlayer then
		Audio.PlayUI("Gain", 1.12)
		if hum and hum.Parent and hum.FloorMaterial ~= Enum.Material.Air then
			hum.Jump = true
		end
	end

	local token = state.celebrateStopToken
	task.delay(1.4, function()
		if state.celebrateStopToken == token and shimmer.Parent then
			shimmer.Rate = 0
		end
	end)

	task.delay(CELEBRATE_DURATION, function()
		if state.celebrateStopToken ~= token then
			return
		end
		if state.emoteId == "Celebrate" then
			if state.player == localPlayer then
				sendSetEmote(nil)
			end
			state.emoteId = nil
			cleanupVisuals(state)
			if state.player == localPlayer then
				localActiveEmote = nil
				refreshMenuCards()
				refreshHudTriggerVisual()
			end
		end
	end)
end

local function computeGroundY(root: BasePart, humanoid: Humanoid): number
	local offset = humanoid.HipHeight + root.Size.Y * 0.5
	if humanoid.RigType == Enum.HumanoidRigType.R6 then
		offset = 2.95
	end
	return root.Position.Y - offset + 0.08
end

local function buildMeditateFX(state: PlayerEmoteState)
	local root = state.root
	local hum = state.humanoid
	if not root or not hum then
		return
	end

	local primary, secondary = getPlayerAuraColors(state.player)
	local groundY = computeGroundY(root, hum)

	local ringPart: Part = create("Part", {
		Name = "MeditateRing_" .. tostring(state.player.UserId),
		Anchored = true,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		CastShadow = false,
		Transparency = 1,
		Size = Vector3.new(7.4, 0.12, 7.4),
		CFrame = CFrame.new(root.Position.X, groundY, root.Position.Z),
		Parent = fxRootFolder,
	})
	trackOwned(state, ringPart)

	local surface: SurfaceGui = create("SurfaceGui", {
		Name = "AstralRingGui",
		Face = Enum.NormalId.Top,
		SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud,
		PixelsPerStud = 50,
		LightInfluence = 0,
		Brightness = 1.12,
		AlwaysOnTop = false,
		Parent = ringPart,
	})

	local canvasFrame: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Parent = surface,
	})

	-- Soft anti-bloom center aura disc
	local glowDisc: Frame = create("Frame", {
		Name = "GlowDisc",
		BackgroundColor3 = primary,
		BackgroundTransparency = 0.88,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.84, 0.84),
		ZIndex = 1,
		Parent = canvasFrame,
	}, {
		create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	})

	-- Outer crisp luminous ring
	local outerRing: Frame = create("Frame", {
		Name = "OuterRing",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.92, 0.92),
		ZIndex = 2,
		Parent = canvasFrame,
	}, {
		create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	})
	local outerStroke: UIStroke = create("UIStroke", {
		Color = primary,
		Thickness = 5,
		Transparency = 0.24,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = outerRing,
	})

	-- Inner concentric filigree ring
	local innerRing: Frame = create("Frame", {
		Name = "InnerRing",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.68, 0.68),
		ZIndex = 2,
		Parent = canvasFrame,
	}, {
		create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	})
	local innerStroke: UIStroke = create("UIStroke", {
		Color = secondary,
		Thickness = 3,
		Transparency = 0.42,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = innerRing,
	})

	-- 4 cardinal celestial diamonds along the outer ring
	local diamonds: { Frame } = {}
	for _, pos in {
		UDim2.fromScale(0.5, 0.04),
		UDim2.fromScale(0.96, 0.5),
		UDim2.fromScale(0.5, 0.96),
		UDim2.fromScale(0.04, 0.5),
	} do
		local dFrame: Frame = create("Frame", {
			BackgroundColor3 = secondary,
			BackgroundTransparency = 0.18,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = pos,
			Size = UDim2.fromScale(0.055, 0.055),
			Rotation = 45,
			ZIndex = 3,
			Parent = canvasFrame,
		})
		table.insert(diamonds, dFrame)
	end

	local light: PointLight = create("PointLight", {
		Name = "MeditateLight",
		Color = primary,
		Brightness = 0.95,
		Range = 13,
		Shadows = false,
		Parent = ringPart,
	})

	local emitter: ParticleEmitter = create("ParticleEmitter", {
		Name = "MeditateMotes",
		Color = ColorSequence.new(primary, secondary),
		LightEmission = 0.65,
		LightInfluence = 0,
		Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(0.3, 0.15),
			NumberSequenceKeypoint.new(1, 0),
		}),
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.25, 0.34),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Lifetime = NumberRange.new(1.5, 2.4),
		Rate = 6,
		Speed = NumberRange.new(0.8, 1.6),
		EmissionDirection = Enum.NormalId.Top,
		SpreadAngle = Vector2.new(18, 18),
		Acceleration = Vector3.new(0, 0.7, 0),
		Parent = ringPart,
	})

	state.meditateRing = {
		part = ringPart,
		outerStroke = outerStroke,
		innerStroke = innerStroke,
		glowDisc = glowDisc,
		diamonds = diamonds,
		light = light,
		emitter = emitter,
	}
end

local function applyEmoteVisuals(state: PlayerEmoteState)
	cleanupVisuals(state)

	local emoteId = state.emoteId
	if not emoteId or not state.character or not state.humanoid or not state.root then
		return
	end

	if emoteId == "SitSky" then
		if state.player == localPlayer and state.humanoid.SeatPart == nil then
			state.humanoid.Sit = true
			state.didSitLocal = true
		end
	elseif emoteId == "RaiseLantern" then
		buildLanternFX(state)
	elseif emoteId == "Celebrate" then
		buildCelebrateFX(state)
	elseif emoteId == "Meditate" then
		buildMeditateFX(state)
	end
end

local function setPlayerEmote(player: Player, rawEmoteId: any)
	local state = playerStates[player]
	if not state then
		return
	end

	local nextId: EmoteId? = nil
	if type(rawEmoteId) == "string" and VALID_EMOTES[rawEmoteId] ~= nil then
		nextId = rawEmoteId :: EmoteId
	end

	if state.emoteId == nextId then
		return
	end

	state.emoteId = nextId
	state.startedAt = os.clock()
	applyEmoteVisuals(state)

	if player == localPlayer then
		localActiveEmote = nextId
		localEmoteStartedAt = state.startedAt
		refreshMenuCards()
		refreshHudTriggerVisual()
	end
end

-- ============================================================================
-- Procedural Motor6D Pose Stepper (Zero C0/C1 Mutation, Clean R15 + R6)
-- ============================================================================

local function findMotor(character: Model, partName: string, motorName: string): Motor6D?
	local part = character:FindFirstChild(partName)
	if not part then
		return nil
	end
	local motor = part:FindFirstChild(motorName)
	if motor and motor:IsA("Motor6D") then
		return motor
	end
	return nil
end

local function blendMotor(motor: Motor6D?, targetTransform: CFrame, alpha: number)
	if not motor then
		return
	end
	motor.Transform = motor.Transform:Lerp(targetTransform, alpha)
end

RunService.Stepped:Connect(function()
	local now = os.clock()

	-- 1. Auto-stop local player emote naturally when walking or standing up from SitSky
	local localState = playerStates[localPlayer]
	if localState and localState.emoteId ~= nil then
		local hum = localState.humanoid
		if hum and hum.Parent then
			local elapsed = now - localEmoteStartedAt
			local stoodUp = localState.emoteId == "SitSky" and localState.didSitLocal and elapsed >= 0.4 and not hum.Sit
			if (elapsed >= WALK_GRACE_SECONDS and hum.MoveDirection.Magnitude > WALK_CANCEL_SPEED) or stoodUp then
				setPlayerEmote(localPlayer, nil)
				sendSetEmote(nil)
			end
		end
	end

	-- 2. Apply procedural poses & update grounded rings for all active emoters
	for _, state in playerStates do
		local emoteId = state.emoteId
		local char = state.character
		local hum = state.humanoid
		local root = state.root
		if not emoteId or not char or not hum or not root or not char.Parent then
			continue
		end

		local t = now - state.startedAt
		local blend = math.clamp(t / 0.32, 0, 1)
		-- Smoothstep easing
		blend = blend * blend * (3 - 2 * blend)
		local isR15 = hum.RigType == Enum.HumanoidRigType.R15

		if emoteId == "SitSky" then
			local gazeSway = math.sin(t * 1.15) * math.rad(3.5)
			local turnSway = math.sin(t * 0.65) * math.rad(6)
			if isR15 then
				blendMotor(findMotor(char, "Head", "Neck"), CFrame.Angles(math.rad(28) + gazeSway, turnSway, 0), blend)
				blendMotor(findMotor(char, "UpperTorso", "Waist"), CFrame.Angles(math.rad(-8), 0, 0), blend * 0.75)
			else
				blendMotor(findMotor(char, "Torso", "Neck"), CFrame.Angles(math.rad(-26) - gazeSway, 0, turnSway), blend)
			end
		elseif emoteId == "RaiseLantern" then
			local armSway = math.sin(t * 1.8) * math.rad(4.5)
			if isR15 then
				blendMotor(findMotor(char, "RightUpperArm", "RightShoulder"), CFrame.Angles(math.rad(132) + armSway, 0, math.rad(12)), blend)
				blendMotor(findMotor(char, "RightLowerArm", "RightElbow"), CFrame.Angles(math.rad(16), 0, 0), blend)
				blendMotor(findMotor(char, "Head", "Neck"), CFrame.Angles(math.rad(10), math.rad(-8), 0), blend * 0.65)
			else
				blendMotor(findMotor(char, "Torso", "Right Shoulder"), CFrame.Angles(0, 0, math.rad(132) + armSway), blend)
			end
		elseif emoteId == "Celebrate" then
			local wave = math.sin(t * 9.5) * math.rad(14)
			local bounce = math.abs(math.sin(t * 6.5)) * 0.22
			if isR15 then
				blendMotor(findMotor(char, "RightUpperArm", "RightShoulder"), CFrame.Angles(math.rad(158), 0, math.rad(22) + wave), blend)
				blendMotor(findMotor(char, "LeftUpperArm", "LeftShoulder"), CFrame.Angles(math.rad(158), 0, math.rad(-22) - wave), blend)
				blendMotor(findMotor(char, "RightLowerArm", "RightElbow"), CFrame.Angles(math.rad(12), 0, 0), blend)
				blendMotor(findMotor(char, "LeftLowerArm", "LeftElbow"), CFrame.Angles(math.rad(12), 0, 0), blend)
				blendMotor(findMotor(char, "LowerTorso", "Root"), CFrame.new(0, bounce, 0), blend * 0.6)
			else
				blendMotor(findMotor(char, "Torso", "Right Shoulder"), CFrame.Angles(0, 0, math.rad(156) + wave), blend)
				blendMotor(findMotor(char, "Torso", "Left Shoulder"), CFrame.Angles(0, 0, math.rad(-156) - wave), blend)
			end
		elseif emoteId == "Meditate" then
			local bob = if Settings.reducedMotion() then 0 else math.sin(t * 2.0) * 0.28
			local lift = (1.35 + bob) * blend
			local breath = math.sin(t * 1.4) * math.rad(3)
			if isR15 then
				blendMotor(findMotor(char, "LowerTorso", "Root"), CFrame.new(0, lift, 0), 1)
				blendMotor(findMotor(char, "LeftUpperLeg", "LeftHip"), CFrame.Angles(math.rad(66), math.rad(32), math.rad(-26)), blend)
				blendMotor(findMotor(char, "RightUpperLeg", "RightHip"), CFrame.Angles(math.rad(66), math.rad(-32), math.rad(26)), blend)
				blendMotor(findMotor(char, "LeftLowerLeg", "LeftKnee"), CFrame.Angles(math.rad(-96), 0, 0), blend)
				blendMotor(findMotor(char, "RightLowerLeg", "RightKnee"), CFrame.Angles(math.rad(-96), 0, 0), blend)
				blendMotor(findMotor(char, "LeftUpperArm", "LeftShoulder"), CFrame.Angles(math.rad(26) + breath, 0, math.rad(-18)), blend)
				blendMotor(findMotor(char, "RightUpperArm", "RightShoulder"), CFrame.Angles(math.rad(26) + breath, 0, math.rad(18)), blend)
				blendMotor(findMotor(char, "LeftLowerArm", "LeftElbow"), CFrame.Angles(math.rad(46), 0, 0), blend)
				blendMotor(findMotor(char, "RightLowerArm", "RightElbow"), CFrame.Angles(math.rad(46), 0, 0), blend)
				blendMotor(findMotor(char, "Head", "Neck"), CFrame.Angles(math.rad(-6) + breath * 0.5, 0, 0), blend)
			else
				blendMotor(findMotor(char, "HumanoidRootPart", "RootJoint"), CFrame.new(0, 0, lift), 1)
				blendMotor(findMotor(char, "Torso", "Left Hip"), CFrame.Angles(0, 0, math.rad(-58)), blend)
				blendMotor(findMotor(char, "Torso", "Right Hip"), CFrame.Angles(0, 0, math.rad(58)), blend)
				blendMotor(findMotor(char, "Torso", "Left Shoulder"), CFrame.Angles(0, 0, math.rad(-24)), blend)
				blendMotor(findMotor(char, "Torso", "Right Shoulder"), CFrame.Angles(0, 0, math.rad(24)), blend)
			end

			local ring = state.meditateRing
			if ring and ring.part.Parent then
				local groundY = computeGroundY(root, hum)
				local spin = if Settings.reducedMotion() then 0 else t * 0.72
				ring.part.CFrame = CFrame.new(root.Position.X, groundY, root.Position.Z) * CFrame.Angles(0, spin, 0)
				local pulse = 0.85 + math.sin(t * 2.2) * 0.18
				ring.light.Brightness = pulse
			end
		end
	end
end)

-- ============================================================================
-- Player Lifecycle & Sync
-- ============================================================================

local function bindCharacter(state: PlayerEmoteState, character: Model)
	for _, conn in ipairs(state.charConns) do
		conn:Disconnect()
	end
	table.clear(state.charConns)
	cleanupVisuals(state)

	state.character = character
	local hum = character:WaitForChild("Humanoid", 8)
	local root = character:WaitForChild("HumanoidRootPart", 8)
	if state.character ~= character then
		return
	end
	state.humanoid = if hum and hum:IsA("Humanoid") then hum else nil
	state.root = if root and root:IsA("BasePart") then root else nil

	if state.humanoid then
		table.insert(
			state.charConns,
			state.humanoid.Died:Connect(function()
				state.emoteId = nil
				cleanupVisuals(state)
				if state.player == localPlayer then
					localActiveEmote = nil
					refreshMenuCards()
					refreshHudTriggerVisual()
				end
			end)
		)
	end

	-- Re-apply active emote if player already has ActiveEmote attribute set
	local attr = state.player:GetAttribute("ActiveEmote")
	if type(attr) == "string" and VALID_EMOTES[attr] ~= nil then
		state.emoteId = attr :: EmoteId
		state.startedAt = os.clock()
	end
	if state.emoteId then
		applyEmoteVisuals(state)
	end
end

local function trackPlayer(player: Player)
	if playerStates[player] then
		return
	end

	local state: PlayerEmoteState = {
		player = player,
		emoteId = nil,
		startedAt = 0,
		character = nil,
		humanoid = nil,
		root = nil,
		ownedInstances = {},
		meditateRing = nil,
		didSitLocal = false,
		celebrateStopToken = 0,
		playerConns = {},
		charConns = {},
	}
	playerStates[player] = state

	table.insert(
		state.playerConns,
		player:GetAttributeChangedSignal("ActiveEmote"):Connect(function()
			setPlayerEmote(player, player:GetAttribute("ActiveEmote"))
		end)
	)

	table.insert(
		state.playerConns,
		player:GetAttributeChangedSignal("EquippedAura"):Connect(function()
			updateMeditateRingColors(state)
		end)
	)

	table.insert(
		state.playerConns,
		player.CharacterAdded:Connect(function(char: Model)
			task.spawn(bindCharacter, state, char)
		end)
	)

	table.insert(
		state.playerConns,
		player.CharacterRemoving:Connect(function()
			for _, conn in ipairs(state.charConns) do
				conn:Disconnect()
			end
			table.clear(state.charConns)
			cleanupVisuals(state)
			state.character = nil
			state.humanoid = nil
			state.root = nil
		end)
	)

	if player.Character then
		task.spawn(bindCharacter, state, player.Character)
	end
	local existingAttr = player:GetAttribute("ActiveEmote")
	if existingAttr ~= nil then
		setPlayerEmote(player, existingAttr)
	end
end

local function untrackPlayer(player: Player)
	local state = playerStates[player]
	if not state then
		return
	end
	playerStates[player] = nil
	for _, conn in ipairs(state.charConns) do
		conn:Disconnect()
	end
	table.clear(state.charConns)
	for _, conn in ipairs(state.playerConns) do
		conn:Disconnect()
	end
	table.clear(state.playerConns)
	cleanupVisuals(state)
end

for _, p in ipairs(Players:GetPlayers()) do
	trackPlayer(p)
end
Players.PlayerAdded:Connect(trackPlayer)
Players.PlayerRemoving:Connect(untrackPlayer)

PlayerEmoteChangedEvent.OnClientEvent:Connect(function(payload: Types.PlayerEmoteChangedPayload)
	if type(payload) ~= "table" or type(payload.userId) ~= "number" then
		return
	end
	local target = Players:GetPlayerByUserId(payload.userId)
	if target then
		setPlayerEmote(target, payload.emoteId)
	end
end)

-- ============================================================================
-- UI Construction: Discreet 34x34 HUD Trigger + 340x240 Cozy Emote Menu
-- ============================================================================

local screenGui: ScreenGui = create("ScreenGui", {
	Name = "AstreiaEmotesUI",
	ResetOnSpawn = false,
	IgnoreGuiInset = false,
	DisplayOrder = 18,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Parent = playerGui,
})

local canvas: Frame = create("Frame", {
	Name = "Canvas",
	BackgroundTransparency = 1,
	Parent = screenGui,
})
UIUtil.attachAutoScale(canvas)

-- Placement: aligned cleanly right next to SettingsButton (Stardust ends 204, Settings is 210..244, Emotes sits 250..284, Y=23).
-- Leaves 86+ px clearance on desktop and 169+ px on mobile before Top-Center Weather, and 100% clear of touch joystick/jump.
local HUD_BTN_X = 250
local HUD_BTN_Y = 23
local HUD_BTN_SIZE = 34

local triggerButton: TextButton = create("TextButton", {
	Name = "EmotesHudButton",
	AutoButtonColor = false,
	BackgroundColor3 = NIGHT_BG,
	BackgroundTransparency = 0.16,
	Position = UDim2.fromOffset(HUD_BTN_X, HUD_BTN_Y),
	Size = UDim2.fromOffset(HUD_BTN_SIZE, HUD_BTN_SIZE),
	Text = "",
	ZIndex = 6,
	Parent = canvas,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 8) }),
})

local triggerStroke: UIStroke = create("UIStroke", {
	Name = "OuterStroke",
	Color = GOLD_BORDER,
	Thickness = 1.5,
	Transparency = 0.18,
	ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	Parent = triggerButton,
})

Icons.new(triggerButton, "Crest", {
	Name = "Icon",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(20, 20),
	ZIndex = 7,
})

local triggerActiveDot: Frame = create("Frame", {
	Name = "ActiveDot",
	BackgroundColor3 = GOLD_LIGHT,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.new(1, -2, 0, 2),
	Size = UDim2.fromOffset(8, 8),
	Visible = false,
	ZIndex = 9,
	Parent = triggerButton,
}, {
	create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	create("UIStroke", { Color = NIGHT_BG, Thickness = 1.5, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }),
})

if not isTouchOnly then
	create("TextLabel", {
		Name = "KeyChip",
		BackgroundColor3 = NIGHT_BG,
		BackgroundTransparency = 0.12,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(1, -1, 1, -1),
		Size = UDim2.fromOffset(14, 14),
		FontFace = DSF.BodyBold,
		Text = "X",
		TextColor3 = D.Secondary,
		TextSize = 9,
		ZIndex = 9,
		Parent = triggerButton,
	}, {
		create("UICorner", { CornerRadius = UDim.new(0, 4) }),
		create("UIStroke", { Color = GOLD_BORDER, Thickness = 1, Transparency = 0.5 }),
	})
end

local triggerTooltip: TextLabel = create("TextLabel", {
	Name = "EmotesTip",
	BackgroundColor3 = NIGHT_BG,
	BackgroundTransparency = 0.1,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 1, 6),
	AutomaticSize = Enum.AutomaticSize.X,
	Size = UDim2.fromOffset(0, 22),
	FontFace = DSF.BodyBold,
	Text = if isTouchOnly then "Emotes" else "Emotes (X)",
	TextColor3 = IVORY_TEXT,
	TextSize = 11,
	Visible = false,
	ZIndex = 12,
	Parent = triggerButton,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 6) }),
	create("UIStroke", { Color = GOLD_BORDER, Thickness = 1.2, Transparency = 0.25 }),
	create("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }),
})

triggerButton.MouseEnter:Connect(function()
	if not isTouchOnly then
		triggerTooltip.Visible = true
	end
end)
triggerButton.MouseLeave:Connect(function()
	triggerTooltip.Visible = false
end)

-- Click-outside backdrop (transparent, closes menu in 1 click)
local menuBackdrop: TextButton = create("TextButton", {
	Name = "Backdrop",
	BackgroundTransparency = 1,
	AutoButtonColor = false,
	Text = "",
	Size = UDim2.fromScale(1, 1),
	Visible = false,
	ZIndex = 20,
	Parent = canvas,
})

-- Centered Cozy Emotes Panel: 340x240 px, double gold frame, #0D152B at 0.10
local PANEL_W = 340
local PANEL_H = 240

local menuPanel: Frame = Ornate.frame({
	Name = "EmotesMenu",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(PANEL_W, PANEL_H),
	BackgroundTransparency = 0.10,
	Visible = false,
	ZIndex = 22,
	Parent = canvas,
}, { corners = false })

local menuScale: UIScale = create("UIScale", {
	Scale = 1,
	Parent = menuPanel,
})

-- Header title + fine gold rule
create("TextLabel", {
	Name = "Title",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 11),
	Size = UDim2.new(1, -68, 0, 22),
	FontFace = DSF.Title,
	Text = "EMOTES",
	TextColor3 = D.Title,
	TextSize = 18,
	TextStrokeColor3 = D.WindowBottom,
	TextStrokeTransparency = DS.TitleStrokeTransparency,
	ZIndex = 25,
	Parent = menuPanel,
})

Ornate.line(menuPanel, {
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 38),
	Size = UDim2.new(1, -40, 0, 1),
	ZIndex = 25,
}, true, true)

local closeBtn: TextButton = create("TextButton", {
	Name = "Close",
	AutoButtonColor = false,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -10, 0, 9),
	Size = UDim2.fromOffset(26, 26),
	BackgroundColor3 = D.SecondaryBg,
	BackgroundTransparency = DS.SecondaryTransparency,
	FontFace = DSF.BodyBold,
	Text = "X",
	TextColor3 = GOLD_BORDER,
	TextSize = 13,
	ZIndex = 28,
	Parent = menuPanel,
}, {
	create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	create("UIStroke", {
		Color = GOLD_BORDER,
		Thickness = 1.2,
		Transparency = 0.35,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
})

-- 2x2 Grid for the 4 Emote cards
local gridHolder: Frame = create("Frame", {
	Name = "Grid",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(14, 46),
	Size = UDim2.new(1, -28, 1, -76),
	ZIndex = 24,
	Parent = menuPanel,
}, {
	create("UIGridLayout", {
		CellSize = UDim2.fromOffset(150, 74),
		CellPadding = UDim2.fromOffset(12, 10),
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

local footerHint: TextLabel = create("TextLabel", {
	Name = "Hint",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 1),
	Position = UDim2.new(0.5, 0, 1, -9),
	Size = UDim2.new(1, -24, 0, 16),
	FontFace = DSF.Body,
	Text = if isTouchOnly then "Touche l'emote active pour l'arrêter" else "Clique l'emote active pour l'arrêter  •  X ou Échap",
	TextColor3 = D.Muted,
	TextSize = 10,
	ZIndex = 25,
	Parent = menuPanel,
})
local _ = footerHint

type CardBinding = {
	def: EmoteDef,
	button: TextButton,
	stroke: UIStroke,
	icon: ImageLabel,
	titleLabel: TextLabel,
	subLabel: TextLabel,
	activePill: TextLabel,
	lockBadge: Frame,
	lockLabel: TextLabel,
}

local cardBindings: { CardBinding } = {}
local menuOpen = false
local focusActive = UIBus.IsFocused()
local modalOpen = UIBus.IsModalOpen()

local function setMenuOpen(open: boolean)
	if open and focusActive then
		return
	end
	if menuOpen == open then
		return
	end
	menuOpen = open
	menuBackdrop.Visible = open
	menuPanel.Visible = open
	triggerTooltip.Visible = false

	if open then
		refreshMenuCards()
		Audio.PlayUI("Open")
		if Settings.reducedMotion() then
			menuScale.Scale = 1
		else
			menuScale.Scale = 0.92
			UIUtil.tween(menuScale, Theme.Motion.Pop, { Scale = 1 })
		end
	else
		Audio.PlayUI("Close")
	end
end

local lastEmoteRequestAt = 0
local EMOTE_SWITCH_COOLDOWN = 0.48

local function onEmoteClicked(def: EmoteDef)
	if def.requiresUnlock and not isMeditateUnlocked() then
		Audio.PlayUI("Denied")
		Toast.show("Méditer se débloque à 5/10 du Codex ou avec le VIP Doré.", "Info", 3.2)
		return
	end

	if localActiveEmote == def.id then
		setPlayerEmote(localPlayer, nil)
		sendSetEmote(nil)
	else
		local now = os.clock()
		if now - lastEmoteRequestAt < EMOTE_SWITCH_COOLDOWN then
			return
		end
		lastEmoteRequestAt = now
		setPlayerEmote(localPlayer, def.id)
		sendSetEmote(def.id)
	end
	setMenuOpen(false)
end

for idx, def in ipairs(EMOTES) do
	local cardObj, stroke = Ornate.card({
		ClassName = "TextButton",
		Name = "Emote_" .. def.id,
		AutoButtonColor = false,
		Text = "",
		BackgroundColor3 = D.SecondaryBg,
		BackgroundTransparency = 0.18,
		LayoutOrder = idx,
		ZIndex = 25,
		Parent = gridHolder,
	}, false)
	local cardBtn = (cardObj :: any) :: TextButton
	Ornate.hover(cardBtn)

	local icon = Icons.new(cardBtn, def.iconKey, {
		Name = "Icon",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 10, 0.5, 0),
		Size = UDim2.fromOffset(34, 34),
		ZIndex = 26,
	})

	local titleLabel: TextLabel = create("TextLabel", {
		Name = "Name",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(50, 13),
		Size = UDim2.new(1, -56, 0, 18),
		FontFace = DSF.BodyBold,
		Text = def.title,
		TextColor3 = IVORY_TEXT,
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 26,
		Parent = cardBtn,
	})

	local subLabel: TextLabel = create("TextLabel", {
		Name = "Sub",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(50, 32),
		Size = UDim2.new(1, -56, 0, 28),
		FontFace = DSF.Body,
		Text = def.subtitle,
		TextColor3 = D.Secondary,
		TextSize = 10,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		ZIndex = 26,
		Parent = cardBtn,
	})

	local activePill: TextLabel = create("TextLabel", {
		Name = "ActivePill",
		BackgroundColor3 = GOLD_BORDER,
		BackgroundTransparency = 0.08,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -6, 0, 6),
		Size = UDim2.fromOffset(42, 15),
		FontFace = DSF.BodyBold,
		Text = "ACTIF",
		TextColor3 = NIGHT_BG,
		TextSize = 9,
		Visible = false,
		ZIndex = 28,
		Parent = cardBtn,
	}, {
		create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	})

	-- Discreet lock badge (used on Meditate when locked)
	local lockBadge: Frame = create("Frame", {
		Name = "LockBadge",
		BackgroundColor3 = NIGHT_BG,
		BackgroundTransparency = 0.08,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -5),
		Size = UDim2.new(1, -12, 0, 18),
		Visible = false,
		ZIndex = 29,
		Parent = cardBtn,
	}, {
		create("UICorner", { CornerRadius = UDim.new(0, 6) }),
		create("UIStroke", { Color = GOLD_BORDER, Thickness = 1, Transparency = 0.45 }),
	})

	Icons.new(lockBadge, "Lock", {
		Name = "LockIcon",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 5, 0.5, 0),
		Size = UDim2.fromOffset(12, 12),
		ZIndex = 30,
	})

	local lockLabel: TextLabel = create("TextLabel", {
		Name = "LockText",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(20, 0),
		Size = UDim2.new(1, -24, 1, 0),
		FontFace = DSF.BodyBold,
		Text = "5/10 Codex ou VIP",
		TextColor3 = GOLD_BORDER,
		TextSize = 9,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 30,
		Parent = lockBadge,
	})

	UIUtil.bindButton(cardBtn, function()
		onEmoteClicked(def)
	end, { silent = true })

	table.insert(cardBindings, {
		def = def,
		button = cardBtn,
		stroke = stroke,
		icon = icon,
		titleLabel = titleLabel,
		subLabel = subLabel,
		activePill = activePill,
		lockBadge = lockBadge,
		lockLabel = lockLabel,
	})
end

refreshMenuCards = function()
	local meditateUnlocked = isMeditateUnlocked()
	for _, binding in ipairs(cardBindings) do
		local isActive = localActiveEmote == binding.def.id
		local isLocked = binding.def.requiresUnlock and not meditateUnlocked

		binding.activePill.Visible = isActive
		binding.lockBadge.Visible = isLocked
		if isLocked then
			binding.lockLabel.Text = "5/10 Codex ou VIP"
		end

		Ornate.setHighlight(binding.stroke, isActive)
		binding.button.BackgroundColor3 = if isActive then Color3.fromHex("#1B2B52") else D.SecondaryBg
		binding.button.BackgroundTransparency = if isLocked then 0.38 else (if isActive then 0.08 else 0.18)
		binding.icon.ImageTransparency = if isLocked then 0.45 else 0
		binding.titleLabel.TextColor3 = if isActive then GOLD_LIGHT elseif isLocked then D.Muted else IVORY_TEXT
		binding.subLabel.Visible = not isLocked
	end
end

refreshHudTriggerVisual = function()
	local hasActive = localActiveEmote ~= nil
	triggerActiveDot.Visible = hasActive
	triggerStroke.Color = if hasActive then GOLD_LIGHT else GOLD_BORDER
	triggerStroke.Thickness = if hasActive then 2 else 1.5
	triggerStroke.Transparency = if hasActive then 0.05 else 0.18
end

local function refreshHudVisibility()
	local showTrigger = (not focusActive) and (not modalOpen)
	triggerButton.Visible = showTrigger
	if not showTrigger then
		triggerTooltip.Visible = false
	end
	if focusActive and menuOpen then
		setMenuOpen(false)
	end
end

-- ============================================================================
-- Bindings & Bus Integration
-- ============================================================================

UIUtil.bindButton(triggerButton, function()
	setMenuOpen(not menuOpen)
end, { silent = true })

UIUtil.bindButton(closeBtn, function()
	setMenuOpen(false)
end, { silent = true })

menuBackdrop.Activated:Connect(function()
	setMenuOpen(false)
end)

UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
	if processed or UserInputService:GetFocusedTextBox() then
		return
	end
	if input.KeyCode == Enum.KeyCode.Escape and menuOpen then
		setMenuOpen(false)
		return
	end
	if UIBus.IsFocused() then
		return
	end
	if input.KeyCode == Enum.KeyCode.X then
		if menuOpen then
			setMenuOpen(false)
		elseif not UIBus.IsModalOpen() then
			setMenuOpen(true)
		end
	end
end)

UIBus.FocusModeChanged:Connect(function(focused: boolean)
	focusActive = focused
	refreshHudVisibility()
	if focused and localActiveEmote ~= nil then
		setPlayerEmote(localPlayer, nil)
		sendSetEmote(nil)
	end
end)

UIBus.ModalOpenChanged:Connect(function(isOpen: boolean)
	modalOpen = isOpen
	refreshHudVisibility()
	if isOpen and menuOpen then
		setMenuOpen(false)
	end
end)

UIBus.PanelStateChanged:Connect(function(_panel: UIBus.PanelName, isOpen: boolean)
	if isOpen and menuOpen then
		setMenuOpen(false)
	end
end)

UIBus.CloseAllPanels:Connect(function()
	if menuOpen then
		setMenuOpen(false)
	end
end)

ClientState.ProfileChanged:Connect(function()
	if menuOpen then
		refreshMenuCards()
	end
	local localState = playerStates[localPlayer]
	if localState then
		updateMeditateRingColors(localState)
	end
end)

ClientState.MonetizationChanged:Connect(function()
	if menuOpen then
		refreshMenuCards()
	end
end)

localPlayer:GetAttributeChangedSignal("IsVIP"):Connect(function()
	if menuOpen then
		refreshMenuCards()
	end
end)

refreshMenuCards()
refreshHudTriggerVisual()
refreshHudVisibility()
