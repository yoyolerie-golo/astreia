--!strict
--[[
	ASTREIA - Catch minigame orchestrator (Phase 2)

	1. Adds a LOCAL ProximityPrompt + sparkles to every star anchor the server
	   puts in Workspace.SpawnedStars (attributes: StarInstanceId, StarId,
	   IsReserved, ExpiresAt). Prompt range = Config.GetCombinedEquipmentStats
	   from the Player's EquippedNet / EquippedLantern attributes.
	2. On trigger: RequestCatchStart -> CatchBar minigame -> RequestCatchComplete
	   (or CatchCancelled when the player closes it, dies, walks off, or the
	   star disappears).
	3. Shows the result card + a burst of particles, scaled by rarity.

	The server stays authoritative; the client only reports success + accuracy.
]]

local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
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
local CatchBar = require(Modules:WaitForChild("CatchBar"))
local Settings = require(Modules:WaitForChild("Settings"))

local create = UIUtil.create
local Colors = Theme.Colors

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui")

local RequestCatchStart = Remotes.GetFunction("RequestCatchStart")
local RequestCatchComplete = Remotes.GetFunction("RequestCatchComplete")
local CatchCancelled = Remotes.GetEvent("CatchCancelled")
local StarDespawned = Remotes.GetEvent("StarDespawned")

local PROMPT_NAME = "AstreiaCatchPrompt"
local FX_NAME = "AstreiaStarFX"
-- Server allows CatchRange + 4 studs; cancel a bit before the hard limit.
local WALK_AWAY_TOLERANCE = 2
local FOV_LOCK_DELTA = 5
local FOV_PUNCH_DELTA = 8
local RESULT_SECONDS = 3.4
local GOLD_CHAMPAGNE = Color3.fromHex("#E6C27A")
local GOLD_LIGHT = Color3.fromHex("#F5E6C4")
local SPARKLE_TEX_PRIMARY = "rbxassetid://117030931093084"
local SPARKLE_TEX_SECONDARY = "rbxassetid://102648375149008"

ClientState.Start()

-- ============================================================================
-- UI root
-- ============================================================================

local screenGui = create("ScreenGui", {
	Name = "AstreiaCatch",
	ResetOnSpawn = false,
	IgnoreGuiInset = false,
	DisplayOrder = 20,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Parent = playerGui,
})
local canvas: Frame = create("Frame", { Name = "Canvas", BackgroundTransparency = 1, Parent = screenGui })
UIUtil.attachAutoScale(canvas)

-- Full-screen colour flash for rare catches (lives outside the scaled canvas).
local flash: Frame = create("Frame", {
	Name = "Flash",
	BackgroundColor3 = Color3.new(1, 1, 1),
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	ZIndex = 100,
	Parent = screenGui,
})

-- ============================================================================
-- Equipment-driven catch range
-- ============================================================================

local function getCatchRange(): number
	local toolRange = localPlayer:GetAttribute("ToolCatchRange")
	if type(toolRange) == "number" and toolRange > 0 then
		return toolRange
	end
	local net = localPlayer:GetAttribute("EquippedNet")
	local lantern = localPlayer:GetAttribute("EquippedLantern")
	local stats = Config.GetCombinedEquipmentStats(
		(if type(net) == "string" then net else "StarterNet") :: any,
		(if type(lantern) == "string" then lantern else "StarterLantern") :: any
	)
	return stats.CatchRange
end

-- ============================================================================
-- Star anchors: prompts + local sparkles
-- ============================================================================

type TrackedStar = {
	anchor: BasePart,
	prompt: ProximityPrompt,
	starId: string,
	position: Vector3,
	connections: { RBXScriptConnection },
}

local tracked: { [string]: TrackedStar } = {} -- by StarInstanceId
local busy = false

local function refreshPrompt(entry: TrackedStar)
	local reserved = entry.anchor:GetAttribute("IsReserved") == true
	entry.prompt.Enabled = not busy and not reserved
	entry.prompt.MaxActivationDistance = getCatchRange()
end

local function refreshAllPrompts()
	for _, entry in tracked do
		refreshPrompt(entry)
	end
end

local startCatch: (entry: TrackedStar) -> ()

local function addSparkles(anchor: BasePart, star: Types.StarConfig, rarityOrder: number)
	if anchor:FindFirstChild(FX_NAME) then
		return
	end
	local attachment = create("Attachment", { Name = FX_NAME })
	create("ParticleEmitter", {
		Name = "Sparkles",
		Color = ColorSequence.new(star.AuraColor, star.SecondaryColor),
		LightEmission = 1,
		LightInfluence = 0,
		Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.15),
			NumberSequenceKeypoint.new(0.3, 0.35 + rarityOrder * 0.05),
			NumberSequenceKeypoint.new(1, 0),
		}),
		Transparency = NumberSequence.new(0.1, 1),
		Lifetime = NumberRange.new(0.8, 1.6),
		Rate = 4 + rarityOrder * 3,
		Speed = NumberRange.new(0.5, 1.5 + rarityOrder * 0.3),
		SpreadAngle = Vector2.new(180, 180),
		Drag = 2,
		Parent = attachment,
	})
	attachment.Parent = anchor
end

local function trackAnchor(instance: Instance)
	if not instance:IsA("BasePart") then
		return
	end
	local anchor = instance
	local starId = anchor:GetAttribute("StarId")
	local instanceId = anchor:GetAttribute("StarInstanceId")
	if type(starId) ~= "string" then
		-- Attributes are set before parenting, but be safe if they replicate late.
		local deadline = os.clock() + 5
		while type(starId) ~= "string" and anchor:IsDescendantOf(game) and os.clock() < deadline do
			task.wait(0.1)
			starId = anchor:GetAttribute("StarId")
			instanceId = anchor:GetAttribute("StarInstanceId")
		end
	end
	if type(starId) ~= "string" or not anchor:IsDescendantOf(game) then
		return
	end
	local id = if type(instanceId) == "string" then instanceId else anchor.Name
	if tracked[id] then
		return
	end

	local star = Config.StarsById[starId :: any]
	local rarity = star and Config.RaritiesById[star.Rarity]
	local rarityOrder = if rarity then rarity.Order else 1

	local prompt: ProximityPrompt = create("ProximityPrompt", {
		Name = PROMPT_NAME,
		ActionText = "Capturer",
		ObjectText = if star then star.DisplayName .. " · " .. (if rarity then rarity.DisplayName else "") else "Étoile",
		KeyboardKeyCode = Enum.KeyCode.E,
		GamepadKeyCode = Enum.KeyCode.ButtonX,
		HoldDuration = 0,
		RequiresLineOfSight = false,
		MaxActivationDistance = getCatchRange(),
		Exclusivity = Enum.ProximityPromptExclusivity.OnePerButton,
		Parent = anchor,
	})

	if star then
		addSparkles(anchor, star, rarityOrder)
	end

	local entry: TrackedStar = {
		anchor = anchor,
		prompt = prompt,
		starId = starId,
		position = anchor.Position,
		connections = {},
	}
	tracked[id] = entry

	table.insert(entry.connections, prompt.Triggered:Connect(function()
		startCatch(entry)
	end))
	table.insert(entry.connections, anchor:GetAttributeChangedSignal("IsReserved"):Connect(function()
		refreshPrompt(entry)
	end))
	table.insert(entry.connections, anchor.AncestryChanged:Connect(function(_, parent)
		if parent == nil then
			for _, conn in entry.connections do
				conn:Disconnect()
			end
			-- Keep the entry briefly so StarDespawned can still find its position.
			task.delay(3, function()
				if tracked[id] == entry then
					tracked[id] = nil
				end
			end)
		end
	end))

	refreshPrompt(entry)
end

local spawnedFolder = Workspace:WaitForChild("SpawnedStars")
spawnedFolder.ChildAdded:Connect(function(child)
	task.spawn(trackAnchor, child)
end)
for _, child in spawnedFolder:GetChildren() do
	task.spawn(trackAnchor, child)
end

localPlayer:GetAttributeChangedSignal("EquippedNet"):Connect(refreshAllPrompts)
localPlayer:GetAttributeChangedSignal("EquippedLantern"):Connect(refreshAllPrompts)
localPlayer:GetAttributeChangedSignal("ToolCatchRange"):Connect(refreshAllPrompts)

-- ============================================================================
-- World VFX
-- ============================================================================

local function burstAt(position: Vector3, colorA: Color3, colorB: Color3, amount: number)
	local part = create("Part", {
		Name = "AstreiaBurst",
		Anchored = true,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		Transparency = 1,
		Size = Vector3.one,
		Position = position,
		Parent = Workspace,
	})
	local emitter = create("ParticleEmitter", {
		Color = ColorSequence.new(colorA, colorB),
		LightEmission = 1,
		LightInfluence = 0,
		Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.5),
			NumberSequenceKeypoint.new(1, 0),
		}),
		Transparency = NumberSequence.new(0, 1),
		Lifetime = NumberRange.new(0.6, 1.4),
		Speed = NumberRange.new(8, 22),
		SpreadAngle = Vector2.new(180, 180),
		Drag = 4,
		Rate = 0,
		Parent = part,
	})
	local light = create("PointLight", {
		Color = colorA,
		Brightness = 4,
		Range = 18,
		Parent = part,
	})
	emitter:Emit(amount)
	TweenService:Create(light, TweenInfo.new(1.2, Enum.EasingStyle.Quad), { Brightness = 0 }):Play()
	Debris:AddItem(part, 2.5)
end

-- 3D shockwave + central star burst scaled by rarity (Bloom-calmed).
local function spawnCaptureShockwave(
	worldPos: Vector3,
	rarityId: string,
	auraColor: Color3,
	secondaryColor: Color3,
	isPerfect: boolean,
	streakTierUp: boolean
)
	local rarity = Config.RaritiesById[rarityId :: any]
	local order = if rarity then rarity.Order else 1
	local ringColor = if rarity then rarity.Color else auraColor
	local reduced = Settings.reducedMotion()

	local container = create("Folder", {
		Name = "AstreiaCaptureShockwave",
		Parent = Workspace,
	})
	Debris:AddItem(container, 1.4)

	-- Central star burst sphere + radiant particle burst
	local burst: Part = create("Part", {
		Name = "Burst",
		Shape = Enum.PartType.Ball,
		Anchored = true,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		CastShadow = false,
		Material = Enum.Material.Neon,
		Color = auraColor:Lerp(Color3.new(1, 1, 1), 0.35),
		Transparency = if reduced then 0.45 else 0.25,
		Size = Vector3.new(0.6, 0.6, 0.6),
		CFrame = CFrame.new(worldPos),
		Parent = container,
	})

	local burstTarget = if reduced then 1.4 else (2.0 + order * 0.35)
	TweenService:Create(burst, TweenInfo.new(0.28, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = Vector3.new(burstTarget, burstTarget, burstTarget),
		Transparency = 1,
	}):Play()

	local bonusParticles = (if isPerfect then 6 else 0) + (if streakTierUp then 4 else 0)
	local particleCount = 12 + order * 6 + bonusParticles
	if reduced then
		particleCount = math.max(6, math.floor(particleCount * 0.4))
	end

	local accentTail = if isPerfect or streakTierUp then GOLD_CHAMPAGNE else secondaryColor
	local mainEmitter: ParticleEmitter = create("ParticleEmitter", {
		Name = "StarBurstPrimary",
		Texture = SPARKLE_TEX_PRIMARY,
		Color = ColorSequence.new(auraColor, accentTail),
		LightEmission = 1,
		LightInfluence = 0,
		Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.42 + order * 0.05),
			NumberSequenceKeypoint.new(0.45, 0.24 + order * 0.02),
			NumberSequenceKeypoint.new(1, 0),
		}),
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.05),
			NumberSequenceKeypoint.new(0.7, 0.35),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Lifetime = NumberRange.new(0.42, 0.88),
		Speed = NumberRange.new(6 + order * 1.1, 13 + order * 2.0),
		SpreadAngle = Vector2.new(180, 180),
		RotSpeed = NumberRange.new(-140, 140),
		Drag = 4.5,
		Rate = 0,
		Parent = burst,
	})
	mainEmitter:Emit(particleCount)

	if not reduced and (isPerfect or streakTierUp or order >= 3) then
		local glintEmitter: ParticleEmitter = create("ParticleEmitter", {
			Name = "StarBurstGlint",
			Texture = SPARKLE_TEX_SECONDARY,
			Color = ColorSequence.new(GOLD_LIGHT, if streakTierUp then GOLD_CHAMPAGNE else secondaryColor),
			LightEmission = 1,
			LightInfluence = 0,
			Size = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.35 + order * 0.04),
				NumberSequenceKeypoint.new(1, 0),
			}),
			Transparency = NumberSequence.new(0.1, 1),
			Lifetime = NumberRange.new(0.35, 0.72),
			Speed = NumberRange.new(5 + order * 0.9, 11 + order * 1.6),
			SpreadAngle = Vector2.new(180, 180),
			Drag = 5,
			Rate = 0,
			Parent = burst,
		})
		glintEmitter:Emit(math.max(4, math.floor(particleCount * 0.38)))
	end

	if reduced then
		return
	end

	-- Horizontal shockwave ring (Cylinder axis is local X -> rotate 90 deg Z to lie flat on XZ)
	local ringDiameter = 4.5 + order * 1.4 + (if isPerfect then 0.6 else 0)
	local ring: Part = create("Part", {
		Name = "Ring",
		Shape = Enum.PartType.Cylinder,
		Anchored = true,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		CastShadow = false,
		Material = Enum.Material.Neon,
		Color = ringColor,
		Transparency = 0.35,
		Size = Vector3.new(0.14, 0.8, 0.8),
		CFrame = CFrame.new(worldPos) * CFrame.Angles(0, 0, math.rad(90)),
		Parent = container,
	})
	TweenService:Create(ring, TweenInfo.new(0.42, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = Vector3.new(0.04, ringDiameter, ringDiameter),
		Transparency = 1,
	}):Play()

	-- Rare+ (order >= 3): tilted golden/secondary orbital ring + calmed PointLight
	if order >= 3 then
		local light: PointLight = create("PointLight", {
			Name = "CalmGlow",
			Color = ringColor,
			Brightness = math.min(1.0 + order * 0.2, 2.2),
			Range = 10 + order * 2,
			Parent = burst,
		})
		TweenService:Create(light, TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Brightness = 0,
		}):Play()

		task.delay(0.06, function()
			if not container.Parent then
				return
			end
			local secondDiameter = ringDiameter * 0.92
			local ring2: Part = create("Part", {
				Name = "RingSecondary",
				Shape = Enum.PartType.Cylinder,
				Anchored = true,
				CanCollide = false,
				CanQuery = false,
				CanTouch = false,
				CastShadow = false,
				Material = Enum.Material.Neon,
				Color = if isPerfect or streakTierUp then GOLD_CHAMPAGNE else secondaryColor,
				Transparency = 0.4,
				Size = Vector3.new(0.1, 0.75, 0.75),
				CFrame = CFrame.new(worldPos) * CFrame.Angles(math.rad(28), math.rad(18), math.rad(108)),
				Parent = container,
			})
			TweenService:Create(ring2, TweenInfo.new(0.42, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				Size = Vector3.new(0.03, secondDiameter, secondDiameter),
				Transparency = 1,
			}):Play()
		end)
	end
end

-- Other players' catches and expirations also get a little puff.
StarDespawned.OnClientEvent:Connect(function(payload: Types.StarDespawnedPayload)
	if type(payload) ~= "table" then
		return
	end
	local entry = tracked[payload.starInstanceId]
	if not entry then
		return
	end
	local star = Config.StarsById[entry.starId :: any]
	if not star then
		return
	end
	if payload.reason == "Caught" and payload.caughtByUserId ~= localPlayer.UserId then
		burstAt(entry.position, star.AuraColor, star.SecondaryColor, 25)
	elseif payload.reason == "Expired" then
		burstAt(entry.position, star.SecondaryColor, Colors.InkMuted, 8)
	end
end)

local function screenFlash(color: Color3, strength: number)
	if Settings.reducedMotion() then
		strength *= 0.3
	end
	flash.BackgroundColor3 = color
	flash.BackgroundTransparency = 1 - strength
	TweenService:Create(flash, TweenInfo.new(0.9, Enum.EasingStyle.Quad), { BackgroundTransparency = 1 }):Play()
end

-- Shakes through Humanoid.CameraOffset so it composes with the default camera
-- scripts instead of fighting them for Camera.CFrame.
local function cameraShake(intensity: number, duration: number)
	if Settings.reducedMotion() then
		return
	end
	local character = localPlayer.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return
	end
	task.spawn(function()
		local elapsed = 0
		while elapsed < duration and humanoid.Parent do
			local dt = task.wait()
			elapsed += dt
			local falloff = 1 - elapsed / duration
			humanoid.CameraOffset = Vector3.new(math.random() - 0.5, math.random() - 0.5, 0) * intensity * falloff
		end
		humanoid.CameraOffset = Vector3.zero
	end)
end

-- ============================================================================
-- Player control helpers
-- ============================================================================

local controls: any = nil
do
	local ok, result = pcall(function()
		local playerModule = localPlayer:WaitForChild("PlayerScripts"):WaitForChild("PlayerModule", 10)
		return if playerModule then (require(playerModule :: ModuleScript) :: any):GetControls() else nil
	end)
	if ok then
		controls = result
	end
end

local function setControlsEnabled(enabled: boolean)
	if controls then
		pcall(function()
			if enabled then
				controls:Enable()
			else
				controls:Disable()
			end
		end)
	end
end

local savedFov: number? = nil
local activeCameraTween: Tween? = nil
local cameraZoomToken = 0

local function cancelCameraTween()
	if activeCameraTween then
		activeCameraTween:Cancel()
		activeCameraTween = nil
	end
end

local function beginCameraLockIn()
	cameraZoomToken += 1
	cancelCameraTween()
	local camera = Workspace.CurrentCamera
	if not camera or camera.CameraType == Enum.CameraType.Scriptable or Settings.reducedMotion() then
		return
	end
	if savedFov == nil then
		savedFov = camera.FieldOfView
	end
	local baseFov = savedFov :: number
	local targetFov = math.clamp(baseFov - FOV_LOCK_DELTA, 50, 75)
	local tween = TweenService:Create(
		camera,
		TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ FieldOfView = targetFov }
	)
	activeCameraTween = tween
	tween:Play()
end

local function restoreCameraFov(duration: number?)
	cameraZoomToken += 1
	local token = cameraZoomToken
	cancelCameraTween()
	local baseFov = savedFov
	local camera = Workspace.CurrentCamera
	if baseFov == nil or not camera or camera.CameraType == Enum.CameraType.Scriptable then
		savedFov = nil
		return
	end
	local tween = TweenService:Create(
		camera,
		TweenInfo.new(duration or 0.25, Enum.EasingStyle.Sine, Enum.EasingDirection.Out),
		{ FieldOfView = baseFov }
	)
	activeCameraTween = tween
	tween.Completed:Once(function()
		if cameraZoomToken == token then
			savedFov = nil
			activeCameraTween = nil
		end
	end)
	tween:Play()
end

local function pulseCaptureCamera(usePunch: boolean)
	cameraZoomToken += 1
	local token = cameraZoomToken
	cancelCameraTween()
	local baseFov = savedFov
	local camera = Workspace.CurrentCamera
	if baseFov == nil or not camera or camera.CameraType == Enum.CameraType.Scriptable then
		savedFov = nil
		return
	end

	local function playReturn()
		if cameraZoomToken ~= token then
			return
		end
		local cam = Workspace.CurrentCamera
		if not cam or cam.CameraType == Enum.CameraType.Scriptable then
			savedFov = nil
			activeCameraTween = nil
			return
		end
		local returnTween = TweenService:Create(
			cam,
			TweenInfo.new(0.42, Enum.EasingStyle.Sine, Enum.EasingDirection.Out),
			{ FieldOfView = baseFov }
		)
		activeCameraTween = returnTween
		returnTween.Completed:Once(function()
			if cameraZoomToken == token then
				savedFov = nil
				activeCameraTween = nil
			end
		end)
		returnTween:Play()
	end

	if usePunch and not Settings.reducedMotion() then
		local punchFov = math.clamp(baseFov - FOV_PUNCH_DELTA, 46, 75)
		local punchTween = TweenService:Create(
			camera,
			TweenInfo.new(0.10, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ FieldOfView = punchFov }
		)
		activeCameraTween = punchTween
		punchTween.Completed:Once(function()
			if cameraZoomToken == token then
				playReturn()
			end
		end)
		punchTween:Play()
	else
		playReturn()
	end
end

local function faceTowards(position: Vector3)
	local character = localPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root then
		return
	end
	local flatTarget = Vector3.new(position.X, root.Position.Y, position.Z)
	if (flatTarget - root.Position).Magnitude > 0.5 then
		root.CFrame = CFrame.lookAt(root.Position, flatTarget)
	end
end

-- ============================================================================
-- Result card
-- ============================================================================

local function chip(parent: Instance, text: string, color: Color3, order: number)
	create("TextLabel", {
		Name = "Chip",
		BackgroundColor3 = color,
		BackgroundTransparency = 0.78,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 22),
		FontFace = Theme.Fonts.BodyBold,
		Text = text,
		TextColor3 = color,
		TextSize = 13,
		LayoutOrder = order,
		ZIndex = 63,
		Parent = parent,
	}, { UIUtil.corner(UDim.new(1, 0)), UIUtil.padding(0, 9), UIUtil.stroke(color, 0.4) })
end

local currentCard: Instance? = nil

local function showResultCard(result: Types.CatchResultData?, failedText: string?)
	if currentCard then
		currentCard:Destroy()
		currentCard = nil
	end

	local caught = result ~= nil and result.caught
	local star = result and Config.StarsById[result.starId]
	local rarity = star and Config.RaritiesById[star.Rarity]
	local mutation = result and result.mutationId and Config.MutationsById[result.mutationId]
	local accent = if caught and rarity then rarity.Color else Colors.InkMuted

	local resultAny: any = result
	local streakVal = if caught and resultAny and type(resultAny.streak) == "number"
		then math.max(0, math.floor(resultAny.streak))
		else 0
	local streakTierUp = caught and resultAny ~= nil and resultAny.streakTierUp == true
	local streakLuckBonus = if caught and resultAny and type(resultAny.streakLuckBonus) == "number"
		then math.clamp(resultAny.streakLuckBonus, 0, 0.20)
		else math.min(streakVal * 0.02, 0.20)
	local showStreakChip = caught and streakVal >= 1

	local holder: TextButton = create("TextButton", {
		Name = "CatchResult",
		BackgroundTransparency = 1,
		Text = "",
		AutoButtonColor = false,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -120),
		Size = UDim2.fromOffset(440, if caught then (if showStreakChip then 176 else 150) else 70),
		ZIndex = 60,
		Parent = canvas,
	})
	currentCard = holder

	local _, face = UIUtil.glassPanel({ Size = UDim2.fromScale(1, 1), ZIndex = 60, Parent = holder })
	local stroke = face:FindFirstChildOfClass("UIStroke")
	if stroke then
		stroke.Color = accent
		stroke.Transparency = 0.1
	end

	if caught and star then
		UIUtil.label({
			Text = if result and result.isNewDiscovery then "NOUVELLE DÉCOUVERTE" else "ÉTOILE CAPTURÉE",
			FontFace = Theme.Fonts.BodyBold,
			TextSize = 12,
			TextColor3 = if result and result.isNewDiscovery then Colors.StardustGlow else Colors.InkMuted,
			TextXAlignment = Enum.TextXAlignment.Center,
			Position = UDim2.fromOffset(0, 12),
			Size = UDim2.new(1, 0, 0, 14),
			ZIndex = 62,
			Parent = face,
		})
		UIUtil.label({
			Text = star.DisplayName .. (if mutation then " " .. mutation.DisplayName else ""),
			FontFace = Theme.Fonts.Title,
			TextSize = 28,
			TextColor3 = if rarity then rarity.GlowColor else Colors.Ink,
			TextStrokeColor3 = Colors.Shadow,
			TextStrokeTransparency = 0.6,
			TextXAlignment = Enum.TextXAlignment.Center,
			Position = UDim2.fromOffset(0, 28),
			Size = UDim2.new(1, 0, 0, 36),
			ZIndex = 62,
			Parent = face,
		})

		local chips = create("Frame", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(0, 70),
			Size = UDim2.new(1, 0, 0, 22),
			ZIndex = 62,
			Parent = face,
		}, {
			create("UIListLayout", {
				FillDirection = Enum.FillDirection.Horizontal,
				HorizontalAlignment = Enum.HorizontalAlignment.Center,
				Padding = UDim.new(0, 8),
				SortOrder = Enum.SortOrder.LayoutOrder,
			}),
		})
		if rarity then
			chip(chips, rarity.DisplayName, rarity.Color, 1)
		end
		if mutation then
			chip(chips, "Mutation " .. mutation.DisplayName, mutation.Color, 2)
		end
		if result and result.perfectBonusApplied then
			chip(chips, "Parfait ×1,25", Colors.StardustGlow, 3)
		end

		if showStreakChip then
			local bonusPct = math.floor(streakLuckBonus * 100 + 0.5)
			local streakText = if streakTierUp
				then string.format("Palier x%d ! +%d%% Chance", streakVal, bonusPct)
				elseif bonusPct > 0 then string.format("Série x%d • +%d%% Chance", streakVal, bonusPct)
				else string.format("Série x%d", streakVal)
			local streakColor = if streakTierUp then GOLD_LIGHT else GOLD_CHAMPAGNE
			local streakPill: TextLabel = create("TextLabel", {
				Name = "StreakChip",
				BackgroundColor3 = GOLD_CHAMPAGNE,
				BackgroundTransparency = if streakTierUp then 0.68 else 0.78,
				AutomaticSize = Enum.AutomaticSize.X,
				AnchorPoint = Vector2.new(0.5, 0),
				Position = UDim2.new(0.5, 0, 0, 98),
				Size = UDim2.fromOffset(0, 22),
				FontFace = Theme.DS.Fonts.BodyBold,
				Text = streakText,
				TextColor3 = streakColor,
				TextSize = 12,
				ZIndex = 63,
				Parent = face,
			}, {
				UIUtil.corner(UDim.new(1, 0)),
				UIUtil.padding(0, 11),
				UIUtil.stroke(streakColor, if streakTierUp then 0.15 else 0.35),
			})
			if streakTierUp and not Settings.reducedMotion() then
				local pillScale = create("UIScale", { Scale = 1.18, Parent = streakPill })
				UIUtil.tween(pillScale, Theme.Motion.Pop, { Scale = 1 })
			end
		end

		UIUtil.label({
			Text = "+" .. UIUtil.formatNumber(if result then result.stardustEarned else 0) .. " Stardust",
			FontFace = Theme.Fonts.Number,
			TextSize = 24,
			TextColor3 = Colors.Stardust,
			TextXAlignment = Enum.TextXAlignment.Center,
			Position = UDim2.fromOffset(0, if showStreakChip then 128 else 102),
			Size = UDim2.new(1, 0, 0, 32),
			ZIndex = 62,
			Parent = face,
		})
	else
		UIUtil.label({
			Text = failedText or "L'étoile s'est échappée…",
			FontFace = Theme.Fonts.Title,
			TextSize = 22,
			TextColor3 = Colors.InkSoft,
			TextXAlignment = Enum.TextXAlignment.Center,
			Size = UDim2.fromScale(1, 1),
			ZIndex = 62,
			Parent = face,
		})
	end

	local scale = create("UIScale", { Scale = 0.6, Parent = holder })
	UIUtil.tween(scale, Theme.Motion.Pop, { Scale = 1 })

	local function dismiss()
		if currentCard ~= holder then
			return
		end
		currentCard = nil
		local out = UIUtil.tween(scale, TweenInfo.new(0.2, Enum.EasingStyle.Back, Enum.EasingDirection.In), { Scale = 0.6 })
		out.Completed:Once(function()
			holder:Destroy()
		end)
	end
	holder.Activated:Connect(dismiss)
	task.delay(if caught then RESULT_SECONDS else 2, dismiss)
end

local function celebrate(result: Types.CatchResultData, position: Vector3)
	local star = Config.StarsById[result.starId]
	local rarity = star and Config.RaritiesById[star.Rarity]
	if not star then
		restoreCameraFov(0.25)
		return
	end
	local order = if rarity then rarity.Order else 1
	local isPerfect = result.perfectBonusApplied == true

	local resultAny: any = result
	local streakAttr = localPlayer:GetAttribute("PerfectCatchStreak")
	local streak = if type(resultAny.streak) == "number"
		then resultAny.streak
		elseif isPerfect and type(streakAttr) == "number" then streakAttr
		else 0
	local streakTierUp = resultAny.streakTierUp == true

	-- 3D shockwave + central star burst scaled by rarity
	spawnCaptureShockwave(position, star.Rarity, star.AuraColor, star.SecondaryColor, isPerfect, streakTierUp)

	-- Ascending pitch feedback with Perfect streak (1.00 -> 1.35) + tier-up harmonic
	local pitch = 1.0 + math.min(math.max(0, streak), 10) * 0.035
	Audio.PlayUI("CatchSuccess", pitch)
	if streakTierUp then
		task.delay(0.09, function()
			Audio.PlayUI("GachaReveal", math.min(pitch + 0.12, 1.48))
		end)
	end

	-- Micro-punch on Perfect or Rare+ followed by smooth FOV return
	pulseCaptureCamera(isPerfect or order >= 3)

	if order >= 4 or result.mutationId ~= nil then
		screenFlash(if rarity then rarity.GlowColor else Color3.new(1, 1, 1), if order >= 5 then 0.65 else 0.4)
		cameraShake(if order >= 5 then 0.35 else 0.18, if order >= 5 then 0.6 else 0.35)
		Audio.Duck(3, 0.5)
	end
end

-- ============================================================================
-- Catch flow
-- ============================================================================

local function distanceToStar(position: Vector3): number
	local character = localPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root then
		return math.huge
	end
	return (root.Position - position).Magnitude
end

startCatch = function(entry: TrackedStar)
	if busy then
		return
	end
	busy = true
	refreshAllPrompts()

	local instanceId = entry.anchor:GetAttribute("StarInstanceId")
	local startOk, startResult = pcall(function()
		return RequestCatchStart:InvokeServer({
			starInstanceId = if type(instanceId) == "string" then instanceId else entry.anchor.Name,
		})
	end)
	local startResponse: Types.ApiResponse<Types.CatchSessionData>? = if startOk then startResult else nil

	if not startOk or type(startResponse) ~= "table" or not startResponse.ok or not startResponse.data then
		if not startOk then
			warn("[ASTREIA.CatchMinigame] RequestCatchStart failed: " .. tostring(startResult))
			Toast.show("Connexion interrompue. Réessaie.", "Warning")
		elseif type(startResponse) == "table" then
			Toast.fromError(startResponse)
		end
		setControlsEnabled(true)
		UIBus.SetFocus("Catch", false)
		busy = false
		refreshAllPrompts()
		return
	end

	local session = startResponse.data
	local star = Config.StarsById[session.starId]
	local rarity = star and Config.RaritiesById[star.Rarity]

	-- Enter focus
	UIBus.CloseAllPanels:Fire()
	UIBus.SetFocus("Catch", true)
	setControlsEnabled(false)
	beginCameraLockIn()
	faceTowards(entry.position)

	local buildOk, barOrErr = pcall(function()
		return CatchBar.new({
			parent = canvas,
			starName = if star then star.DisplayName else tostring(session.starId),
			rarityName = if rarity then rarity.DisplayName else "",
			rarityColor = if rarity then rarity.Color else Colors.Stroke,
			starColor = if star then star.AuraColor else Colors.Stardust,
			starSecondaryColor = if star then star.SecondaryColor else Colors.StardustGlow,
			difficulty = session.difficulty,
			catchBonus = session.effectiveCatchBonus,
			serverStartTime = session.serverStartTime,
			minDuration = session.minDuration,
			maxDuration = session.maxDuration,
			now = ClientState.Now,
			timingZoneBonus = (session :: any).timingZoneBonus,
			catchSpeedMultiplier = (session :: any).catchSpeedMultiplier,
			toolLabel = (function(): string?
				local data = session :: any
				if data.timingZoneBonus == nil and data.catchSpeedMultiplier == nil then
					return nil
				end
				local net = data.equippedNet and Config.EquipmentById[data.equippedNet]
				return string.format(
					"%sZone +%d %% · Vitesse ×%s",
					if net then net.DisplayName .. " · " else "",
					math.floor((data.timingZoneBonus or 0) * 100 + 0.5),
					(string.format("%.2f", data.catchSpeedMultiplier or 1):gsub("%.?0+$", ""):gsub("%.", ","))
				)
			end)(),
		})
	end)
	if not buildOk then
		warn("[ASTREIA.CatchMinigame] CatchBar.new error: " .. tostring(barOrErr))
		pcall(function()
			CatchCancelled:FireServer({ sessionId = session.sessionId })
		end)
		restoreCameraFov(0.25)
		setControlsEnabled(true)
		UIBus.SetFocus("Catch", false)
		busy = false
		refreshAllPrompts()
		return
	end
	local bar = barOrErr :: CatchBar.CatchBar

	-- Abort conditions while the bar is open.
	local cancelReason: string? = nil
	local watchers: { RBXScriptConnection } = {}
	local range = getCatchRange()

	local character = localPlayer.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		table.insert(watchers, humanoid.Died:Connect(function()
			cancelReason = "Died"
			bar:Cancel()
		end))
	end
	table.insert(watchers, entry.anchor.AncestryChanged:Connect(function(_, parent)
		if parent == nil then
			cancelReason = "StarGone"
			bar:Cancel()
		end
	end))
	local watching = true
	task.spawn(function()
		while watching do
			if distanceToStar(entry.position) > range + WALK_AWAY_TOLERANCE then
				cancelReason = "TooFar"
				bar:Cancel()
				break
			end
			task.wait(0.25)
		end
	end)

	local runOk, outcomeOrErr = pcall(function()
		return bar:Run()
	end)

	watching = false
	for _, conn in watchers do
		conn:Disconnect()
	end

	if not runOk then
		warn("[ASTREIA.CatchMinigame] CatchBar error: " .. tostring(outcomeOrErr))
		pcall(function()
			CatchCancelled:FireServer({ sessionId = session.sessionId })
		end)
		pcall(function()
			bar:Destroy()
		end)
		restoreCameraFov(0.25)
		setControlsEnabled(true)
		UIBus.SetFocus("Catch", false)
		busy = false
		refreshAllPrompts()
		return
	end

	local outcome = outcomeOrErr
	local cameraHandled = false

	if outcome.outcome == "Cancelled" then
		pcall(function()
			CatchCancelled:FireServer({ sessionId = session.sessionId })
		end)
		bar:Destroy()
		if cancelReason == "StarGone" then
			Toast.show("L'étoile s'est dissipée.", "Info")
		elseif cancelReason == "TooFar" then
			Toast.show("Tu t'es trop éloigné de l'étoile.", "Warning")
		end
	else
		local success = outcome.outcome == "Success"
		local completeOk, completeResult = pcall(function()
			return RequestCatchComplete:InvokeServer({
				sessionId = session.sessionId,
				success = success,
				accuracy = outcome.accuracy,
			})
		end)
		local completeResponse: Types.ApiResponse<Types.CatchResultData>? = if completeOk then completeResult else nil

		local ok = completeOk and type(completeResponse) == "table" and completeResponse.ok and completeResponse.data ~= nil
		local result = if ok and completeResponse then completeResponse.data else nil

		if result and result.caught then
			bar:Destroy(true)
			UIBus.CatchFinished:Fire(true)
			cameraHandled = true
			celebrate(result, entry.position)
			showResultCard(result)
			-- Sparkles fly from the star into the Stardust counter (and Index if new).
			local camera = Workspace.CurrentCamera
			local from = Vector2.new(0, 0)
			if camera then
				local point, onScreen = camera:WorldToViewportPoint(entry.position)
				from = if onScreen then Vector2.new(point.X, point.Y) else camera.ViewportSize / 2
			end
			local flyStar = Config.StarsById[result.starId]
			local flyColor = if flyStar then flyStar.AuraColor else Colors.Stardust
			UIBus.FlyToHud:Fire("Stardust", from, flyColor)
			if result.isNewDiscovery then
				task.delay(0.35, function()
					UIBus.FlyToHud:Fire("Index", from, flyColor)
				end)
			end
		else
			bar:Destroy()
			if not completeOk then
				warn("[ASTREIA.CatchMinigame] RequestCatchComplete failed: " .. tostring(completeResult))
				Toast.show("Connexion interrompue pendant la capture.", "Warning")
			elseif ok then
				UIBus.CatchFinished:Fire(false)
				Audio.PlayUI("CatchFail")
				showResultCard(nil, if outcome.outcome == "Timeout" then "L'étoile s'est envolée…" else nil)
			elseif type(completeResponse) == "table" then
				Toast.fromError(completeResponse)
			end
		end
	end

	-- Leave focus
	if not cameraHandled then
		restoreCameraFov(0.25)
	end
	setControlsEnabled(true)
	UIBus.SetFocus("Catch", false)
	-- Server cooldown is 1 s; re-enable prompts just after it.
	task.delay(Config.Gameplay.CatchCooldownSeconds, function()
		busy = false
		refreshAllPrompts()
	end)
end

-- Respawn safety: never leave controls disabled or camera zoomed after a reset.
localPlayer.CharacterAdded:Connect(function()
	if not busy then
		restoreCameraFov(0.25)
		setControlsEnabled(true)
	end
end)
