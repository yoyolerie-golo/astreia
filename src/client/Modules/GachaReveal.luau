--!strict
--[[
	ASTREIA - Gacha reveal sequence "Tarot Céleste"

		GachaReveal.play(rollData, options?)   -- yields until the player closes it

	1. Fast twilight sky intro comet dive (< 0.8s Common/Uncommon, ~1.2-1.6s Epic+/Mythic)
	   with instant "Tout passer" button available from frame 1.
	2. Blurred night-blue Tarot table ("RÉSULTATS DE L'INVOCATION — ASTREIA"):
	   - x1: 1 heroic Tarot card (280 x 390 px) centered
	   - x10: 2 x 5 Tarot cards (178 x 248 px) responsive grid
	   Cards slide in face-down (celestial constellation gold-filigree back) with 0.04s stagger.
	3. 3D simulated Tarot flip (auto-cascade 0.09s + manual click on any face-down card +
	   "Tout révéler" button). Rare+ and new auras get a 0.18s suspense tremble + rarity halo
	   pulse before flipping, then a vertical Aurora Beam + diamond UI sparkles burst.
	4. Each card front displays a live 3D star model via StarViewport.create(...) with its
	   mutation, rarity badge, champagne-gold "Nouvelle aura !" ribbon, and summary + Continuer.
	5. Full cleanup of attributes (AstreiaRevealActive, AstreiaWorldLabelsHidden), UIBus focus,
	   modal blur, HUD visibility, camera, 3D folder, connections, and GUI on every exit path.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TextService = game:GetService("TextService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))

local StarViewport = require(script.Parent.Parent:WaitForChild("StarViewport"))
local Theme = require(script.Parent.Theme)
local UIUtil = require(script.Parent.UIUtil)
local UIBus = require(script.Parent.UIBus)
local Audio = require(script.Parent.Audio)
local Widgets = require(script.Parent.Widgets)
local Settings = require(script.Parent.Settings)
local Ornate = require(script.Parent.Ornate)
local SoundIds = require(script.Parent.SoundIds)

local create = UIUtil.create
local Colors = Theme.Colors
local DS = Theme.DS
local D = DS.Colors

local localPlayer = Players.LocalPlayer

-- Card dimensions (authored at 1280 x 720 reference)
local HERO_CARD = Vector2.new(280, 390)
local TAROT_CARD = Vector2.new(178, 248)
local GRID_GAP_X = 16
local GRID_GAP_Y = 18
local HEADER_RESERVE = 112
local FOOTER_RESERVE = 114

-- Timing constants
local ENTRY_STAGGER = 0.04
local ENTRY_DURATION = 0.28
local FLIP_STAGGER = 0.09
local FLIP_FOLD_TIME = 0.14
local FLIP_UNFOLD_PEAK_TIME = 0.14
local FLIP_UNFOLD_SETTLE_TIME = 0.10
local SUSPENSE_DURATION = 0.18

-- Attributes & camera
local LABELS_HIDDEN_ATTRIBUTE = "AstreiaWorldLabelsHidden"
local REVEAL_ATTRIBUTE = "AstreiaRevealActive"
local FOCUS_OWNER = "GachaReveal"
local BLUR_OWNER = "GachaReveal"
local BLUR_SIZE = 14
local DISPLAY_ORDER = 45
local CAMERA_TILT_DEGREES = 22
local SKY_DISTANCE = 140

-- Palette
local WHITE = Color3.new(1, 1, 1)
local VEIL_BG = Color3.fromHex("#080D1C")
local CARD_TOP = Color3.fromHex("#0D152B")
local CARD_BOTTOM = Color3.fromHex("#131E3A")
local CARD_FRONT_BOTTOM = Color3.fromHex("#152142")
local AURORA_TEAL = Color3.fromRGB(76, 214, 224)
local AURORA_VIOLET = Color3.fromRGB(154, 112, 245)
local RIBBON_TEXT = Color3.fromHex("#0D152B")
local GOLD_RIBBON = ColorSequence.new({
	ColorSequenceKeypoint.new(0, D.GoldLight),
	ColorSequenceKeypoint.new(0.45, D.Gold),
	ColorSequenceKeypoint.new(1, D.GoldDark),
})

local GachaReveal = {}

-- ============================================================================
-- Helpers
-- ============================================================================

local function rarityOf(outcome: Types.GachaRollOutcome): Types.RarityConfig?
	return Config.RaritiesById[outcome.rarity]
end

local function orderOf(outcome: Types.GachaRollOutcome): number
	local rarity = rarityOf(outcome)
	local order = if rarity then rarity.Order else 1
	if outcome.mutationId == "Celestial" then
		order = math.max(order, 5)
	end
	return math.clamp(order, 1, #Config.Rarities)
end

local function tierColor(tier: number): Color3
	if tier <= 1 then
		return WHITE
	end
	local rarity = Config.Rarities[math.clamp(tier, 1, #Config.Rarities)]
	return if rarity then rarity.Color else D.Gold
end

local ABORT = {}
local aborted = false

local function pause(seconds: number, skipFlag: { skip: boolean }?)
	if seconds <= 0 then
		if aborted then
			error(ABORT, 0)
		end
		return
	end
	local deadline = os.clock() + seconds
	while os.clock() < deadline do
		if aborted then
			error(ABORT, 0)
		end
		if skipFlag and skipFlag.skip then
			return
		end
		RunService.RenderStepped:Wait()
	end
	if aborted then
		error(ABORT, 0)
	end
end

local function fitTextSize(text: string, font: Enum.Font, maxSize: number, minSize: number, width: number, height: number): number
	local size = maxSize
	while size > minSize and TextService:GetTextSize(text, size, font, Vector2.new(width, 1000)).Y > height do
		size -= 1
	end
	return size
end

local function playSkySound(parent: Instance, key: string, volume: number)
	local id = (SoundIds.World :: any)[key]
	if type(id) ~= "string" or id == "" then
		return
	end
	local sound: Sound = create("Sound", { SoundId = id, Volume = volume, Parent = parent })
	sound:Play()
end

local function makeDiamond(parent: Instance, size: number, pos: UDim2, color: Color3, z: number, transparency: number?): Frame
	return create("Frame", {
		Name = "Diamond",
		BackgroundColor3 = color,
		BackgroundTransparency = transparency or 0,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = pos,
		Size = UDim2.fromOffset(size, size),
		Rotation = 45,
		ZIndex = z,
		Parent = parent,
	})
end

-- Soft concentric radial glow (no band seams).
local function softGlow(
	parent: Instance,
	color: Color3,
	diameter: number,
	steps: number,
	edgeOpacity: number,
	centerOpacity: number,
	z: number,
	core: Color3?
): Frame
	local glow: Frame = create("Frame", {
		Name = "Glow",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(diameter, diameter),
		ZIndex = z,
		Parent = parent,
	})
	for i = 1, steps do
		local t = (i - 1) / math.max(1, steps - 1)
		local scale = 1 - t * 0.88
		create("Frame", {
			BackgroundColor3 = if core then color:Lerp(core, t * t) else color,
			BackgroundTransparency = 1 - (edgeOpacity + (centerOpacity - edgeOpacity) * t * t),
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(scale, scale),
			ZIndex = z,
			Parent = glow,
		}, { UIUtil.corner(UDim.new(1, 0)) })
	end
	return glow
end

local function cameraShake(intensity: number, duration: number)
	if Settings.reducedMotion() then
		return
	end
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	local base = camera.CFrame
	task.spawn(function()
		local elapsed = 0
		while elapsed < duration do
			local dt = RunService.RenderStepped:Wait()
			elapsed += dt
			if aborted or not camera.Parent then
				break
			end
			local falloff = math.max(0, 1 - elapsed / duration)
			local offset = Vector3.new(math.random() - 0.5, math.random() - 0.5, 0) * intensity * falloff
			if camera.CameraType == Enum.CameraType.Scriptable then
				camera.CFrame = base * CFrame.new(offset * 0.35)
			end
		end
		if camera.Parent and camera.CameraType == Enum.CameraType.Scriptable then
			camera.CFrame = base
		end
	end)
end

-- ============================================================================
-- Fast Sky Intro (brief epic comet plunge leading into the Tarot table)
-- ============================================================================

local function makeIntroComet(folder: Folder, rotation: CFrame, startPos: Vector3, color: Color3, size: number): (Part, Trail, BillboardGui)
	local part: Part = create("Part", {
		Name = "WishComet",
		Shape = Enum.PartType.Ball,
		Material = Enum.Material.Neon,
		Color = color,
		Size = Vector3.one * size,
		Anchored = true,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		CastShadow = false,
		CFrame = rotation + startPos,
		Parent = folder,
	})
	local top: Attachment = create("Attachment", { Position = Vector3.new(0, size * 0.55, 0), Parent = part })
	local bottom: Attachment = create("Attachment", { Position = Vector3.new(0, -size * 0.55, 0), Parent = part })
	local trail: Trail = create("Trail", {
		Attachment0 = top,
		Attachment1 = bottom,
		Lifetime = 0.45,
		FaceCamera = true,
		LightEmission = 1,
		LightInfluence = 0,
		Color = ColorSequence.new(WHITE:Lerp(color, 0.55), color),
		Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.08), NumberSequenceKeypoint.new(1, 1) }),
		WidthScale = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(1, 0.12) }),
		Parent = part,
	})
	local glow: BillboardGui = create("BillboardGui", {
		Name = "CometGlow",
		Adornee = part,
		Size = UDim2.fromScale(size * 6.5, size * 6.5),
		LightInfluence = 0,
		Brightness = 1.6,
		Parent = part,
	})
	local sparkle = Ornate.star(glow, 10, color, 0, 2)
	sparkle.Position = UDim2.fromScale(0.5, 0.5)
	sparkle.Size = UDim2.fromScale(1, 1)
	return part, trail, glow
end

-- ============================================================================
-- Tarot Card Visual Effects (Aurora Beam + Fan Sparkles + Continuous Halo)
-- ============================================================================

local function spawnAuroraBeam(parent: Instance, color: Color3, glowColor: Color3, cardSize: Vector2, intense: boolean, z: number)
	local width = math.floor(cardSize.X * (if intense then 1.15 else 0.72))
	local height = math.floor(cardSize.Y * (if intense then 2.25 else 1.7))

	local holder: Frame = create("Frame", {
		Name = "AuroraBeam",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(math.floor(width * 0.22), math.floor(height * 0.65)),
		ZIndex = z,
		Parent = parent,
	})

	-- Outer rarity beam
	local outer: Frame = create("Frame", {
		Name = "Outer",
		BackgroundColor3 = color,
		BackgroundTransparency = if intense then 0.22 else 0.42,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		ZIndex = z,
		Parent = holder,
	}, {
		UIUtil.corner(UDim.new(1, 0)),
		create("UIGradient", {
			Rotation = 90,
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.25, 0.35),
				NumberSequenceKeypoint.new(0.5, 0),
				NumberSequenceKeypoint.new(0.75, 0.35),
				NumberSequenceKeypoint.new(1, 1),
			}),
		}),
	})

	-- Inner luminous core
	local core: Frame = create("Frame", {
		Name = "Core",
		BackgroundColor3 = glowColor:Lerp(WHITE, 0.65),
		BackgroundTransparency = if intense then 0.08 else 0.28,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.36, 0.92),
		ZIndex = z + 1,
		Parent = holder,
	}, {
		UIUtil.corner(UDim.new(1, 0)),
		create("UIGradient", {
			Rotation = 90,
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.3, 0.2),
				NumberSequenceKeypoint.new(0.5, 0),
				NumberSequenceKeypoint.new(0.7, 0.2),
				NumberSequenceKeypoint.new(1, 1),
			}),
		}),
	})

	local info = TweenInfo.new(if intense then 0.44 else 0.36, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	UIUtil.tween(holder, info, { Size = UDim2.fromOffset(width, height) })
	UIUtil.tween(outer, info, { BackgroundTransparency = 1 })
	UIUtil.tween(core, info, { BackgroundTransparency = 1 }).Completed:Once(function()
		if holder.Parent then
			holder:Destroy()
		end
	end)
end

local function spawnFlipSparkles(parent: Instance, color: Color3, glowColor: Color3, mutationColor: Color3?, count: number, cardSize: Vector2, z: number)
	local rng = Random.new()
	local radiusX = cardSize.X * 0.72
	local radiusY = cardSize.Y * 0.64
	for i = 1, count do
		local baseAngle = ((i - 1) / count) * math.pi * 2 + rng:NextNumber(-0.22, 0.22)
		local distScale = rng:NextNumber(0.68, 1.18)
		local endX = math.cos(baseAngle) * radiusX * distScale
		local endY = math.sin(baseAngle) * radiusY * distScale
		local startX = math.cos(baseAngle) * 14
		local startY = math.sin(baseAngle) * 14
		local size = rng:NextInteger(5, 11)
		local tint = if mutationColor and i % 3 == 0
			then mutationColor
			elseif i % 3 == 1 then WHITE
			elseif i % 3 == 2 then D.Gold
			else glowColor:Lerp(color, 0.4)

		local spark: Frame = create("Frame", {
			Name = "Spark",
			BackgroundColor3 = tint,
			BackgroundTransparency = 0.05,
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, startX, 0.5, startY),
			Size = UDim2.fromOffset(size, size),
			Rotation = 45,
			ZIndex = z,
			Parent = parent,
		})
		local duration = rng:NextNumber(0.36, 0.48)
		local info = TweenInfo.new(duration, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
		UIUtil.tween(spark, info, {
			Position = UDim2.new(0.5, endX, 0.5, endY),
			Size = UDim2.fromOffset(2, 2),
			Rotation = 45 + rng:NextNumber(-90, 90),
			BackgroundTransparency = 1,
		}).Completed:Once(function()
			if spark.Parent then
				spark:Destroy()
			end
		end)
	end
end

-- ============================================================================
-- Tarot Card Back (Deep Night Blue + Double Gold Frame + Gold Constellation)
-- ============================================================================

local CONSTELLATION_NODES: { Vector2 } = {
	Vector2.new(0, -0.26),
	Vector2.new(0.22, -0.10),
	Vector2.new(0.14, 0.16),
	Vector2.new(-0.14, 0.18),
	Vector2.new(-0.23, -0.06),
	Vector2.new(0, 0.01),
}

local CONSTELLATION_EDGES: { { number } } = {
	{ 1, 2 },
	{ 2, 3 },
	{ 3, 4 },
	{ 4, 5 },
	{ 5, 1 },
	{ 1, 6 },
	{ 2, 6 },
	{ 3, 6 },
	{ 4, 6 },
	{ 5, 6 },
}

local function buildCardBack(parent: Instance, cardSize: Vector2, hero: boolean, z: number): Frame
	local back: Frame = create("Frame", {
		Name = "CardBack",
		BackgroundColor3 = WHITE,
		BackgroundTransparency = 0.02,
		Size = UDim2.fromScale(1, 1),
		ZIndex = z,
		Parent = parent,
	}, {
		UIUtil.corner(UDim.new(0, if hero then 14 else 11)),
		create("UIGradient", {
			Color = ColorSequence.new(CARD_TOP, CARD_BOTTOM),
			Rotation = 90,
		}),
		create("UIStroke", {
			Name = "OuterGold",
			Color = D.Gold,
			Thickness = 1.5,
			Transparency = 0.16,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
	})

	-- Inner gold hairline (inset 5 px)
	create("Frame", {
		Name = "InnerGold",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(1, -10, 1, -10),
		ZIndex = z + 1,
		Parent = back,
	}, {
		UIUtil.corner(UDim.new(0, if hero then 10 else 7)),
		create("UIStroke", {
			Color = D.Gold,
			Thickness = 1,
			Transparency = 0.45,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
	})

	-- 4 corner gold diamonds (45 deg Frames, zero exotic glyphs)
	local cornerInset = if hero then 15 else 11
	local cornerSize = if hero then 8 else 6
	for _, corner in { Vector2.new(0, 0), Vector2.new(1, 0), Vector2.new(0, 1), Vector2.new(1, 1) } do
		makeDiamond(
			back,
			cornerSize,
			UDim2.new(corner.X, if corner.X == 0 then cornerInset else -cornerInset, corner.Y, if corner.Y == 0 then cornerInset else -cornerInset),
			D.Gold,
			z + 2,
			0.15
		)
	end

	-- Central golden constellation emblem
	local emblemSize = math.floor(cardSize.X * 0.68)
	local emblem: Frame = create("Frame", {
		Name = "Constellation",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.47),
		Size = UDim2.fromOffset(emblemSize, emblemSize),
		ZIndex = z + 1,
		Parent = back,
	})

	-- Outer & inner thin astrolabe circles
	create("Frame", {
		Name = "AstrolabeOuter",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.92, 0.92),
		ZIndex = z + 1,
		Parent = emblem,
	}, {
		UIUtil.corner(UDim.new(1, 0)),
		create("UIStroke", { Color = D.Gold, Thickness = 1, Transparency = 0.42 }),
	})
	create("Frame", {
		Name = "AstrolabeInner",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.62, 0.62),
		ZIndex = z + 1,
		Parent = emblem,
	}, {
		UIUtil.corner(UDim.new(1, 0)),
		create("UIStroke", { Color = D.Gold, Thickness = 1, Transparency = 0.68 }),
	})

	-- Constellation connecting lines (1px rotated frames)
	for _, edge in CONSTELLATION_EDGES do
		local a = CONSTELLATION_NODES[edge[1]]
		local b = CONSTELLATION_NODES[edge[2]]
		local ax, ay = a.X * emblemSize, a.Y * emblemSize
		local bx, by = b.X * emblemSize, b.Y * emblemSize
		local dx, dy = bx - ax, by - ay
		local length = math.sqrt(dx * dx + dy * dy)
		local midX = (ax + bx) * 0.5
		local midY = (ay + by) * 0.5
		local angle = math.deg(math.atan2(dy, dx))
		create("Frame", {
			Name = "ConstellationLine",
			BackgroundColor3 = D.Gold,
			BackgroundTransparency = 0.48,
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, midX, 0.5, midY),
			Size = UDim2.fromOffset(math.max(1, math.floor(length + 0.5)), 1),
			Rotation = angle,
			ZIndex = z + 2,
			Parent = emblem,
		})
	end

	-- Constellation star nodes
	for idx, node in CONSTELLATION_NODES do
		local px, py = node.X * emblemSize, node.Y * emblemSize
		local nodeSize = if idx == 6 then (if hero then 9 else 7) else (if hero then 6 else 5)
		makeDiamond(emblem, nodeSize, UDim2.new(0.5, px, 0.5, py), D.GoldLight, z + 3, 0.08)
	end

	-- Subtle "ASTREIA" imprint at bottom of card back
	UIUtil.label({
		Name = "BackBrand",
		Text = "ASTREIA",
		FontFace = DS.Fonts.Title,
		TextSize = if hero then 15 else 11,
		TextColor3 = D.Gold,
		TextTransparency = 0.35,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, if hero then -18 else -12),
		Size = UDim2.new(1, -24, 0, if hero then 20 else 16),
		ZIndex = z + 2,
		Parent = back,
	})

	return back
end

-- ============================================================================
-- Tarot Card Front (Night Blue + Double Frame + Live 3D StarViewport)
-- ============================================================================

local function buildCardFront(parent: Instance, outcome: Types.GachaRollOutcome, cardSize: Vector2, hero: boolean, z: number): Frame
	local star = Config.StarsById[outcome.starId]
	local rarity = rarityOf(outcome)
	local mutation = if outcome.mutationId then Config.MutationsById[outcome.mutationId] else nil
	local order = orderOf(outcome)
	local rarityColor = if rarity then rarity.Color else D.Gold
	local rarityGlow = if rarity then rarity.GlowColor else D.Title
	local isHighlight = order >= 3 or outcome.isNewAura

	local outerBorderColor = if order >= 3 then rarityColor else D.Gold

	local front: Frame = create("Frame", {
		Name = "CardFront",
		BackgroundColor3 = WHITE,
		BackgroundTransparency = 0.02,
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		ZIndex = z,
		Parent = parent,
	}, {
		UIUtil.corner(UDim.new(0, if hero then 14 else 11)),
		create("UIGradient", {
			Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, CARD_TOP:Lerp(rarityColor, if order >= 4 then 0.24 elseif order >= 3 then 0.16 else 0.08)),
				ColorSequenceKeypoint.new(0.52, CARD_TOP:Lerp(rarityColor, 0.04)),
				ColorSequenceKeypoint.new(1, CARD_FRONT_BOTTOM),
			}),
			Rotation = 90,
		}),
		create("UIStroke", {
			Name = "FrontOuterStroke",
			Color = outerBorderColor,
			Thickness = if hero then 2 else (if isHighlight then 1.8 else 1.5),
			Transparency = if isHighlight then 0.05 else 0.2,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
	})

	-- Inner gold/rarity hairline inset 5px
	create("Frame", {
		Name = "FrontInnerBorder",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(1, -10, 1, -10),
		ZIndex = z + 1,
		Parent = front,
	}, {
		UIUtil.corner(UDim.new(0, if hero then 10 else 7)),
		create("UIStroke", {
			Color = if order >= 5 then D.Gold else outerBorderColor:Lerp(D.Gold, 0.55),
			Thickness = 1,
			Transparency = if isHighlight then 0.32 else 0.55,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
	})

	-- 4 small corner diamonds
	local cornerInset = if hero then 14 else 10
	local cornerSize = if hero then 7 else 5
	local cornerTint = if order >= 4 then rarityGlow else D.Gold
	for _, corner in { Vector2.new(0, 0), Vector2.new(1, 0), Vector2.new(0, 1), Vector2.new(1, 1) } do
		makeDiamond(
			front,
			cornerSize,
			UDim2.new(corner.X, if corner.X == 0 then cornerInset else -cornerInset, corner.Y, if corner.Y == 0 then cornerInset else -cornerInset),
			cornerTint,
			z + 2,
			0.12
		)
	end

	if not star then
		return front
	end

	-- Top Rarity Badge
	if rarity then
		local pillH = if hero then 26 else 20
		create("TextLabel", {
			Name = "RarityBadge",
			BackgroundColor3 = CARD_TOP:Lerp(rarityColor, 0.25),
			BackgroundTransparency = 0.18,
			AutomaticSize = Enum.AutomaticSize.X,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, if hero then 13 else 9),
			Size = UDim2.fromOffset(0, pillH),
			FontFace = DS.Fonts.BodyBold,
			Text = rarity.DisplayName,
			TextColor3 = rarityGlow,
			TextSize = if hero then 13 else 11,
			ZIndex = z + 6,
			Parent = front,
		}, {
			UIUtil.corner(UDim.new(1, 0)),
			UIUtil.padding(0, if hero then 14 else 9),
			create("UIStroke", {
				Color = rarityColor,
				Thickness = 1.2,
				Transparency = 0.15,
				ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			}),
		})
	end

	-- Pity badge straddling top border if triggered
	if outcome.triggeredPity or outcome.triggeredHardPity then
		local pityChip = Widgets.chip(
			front,
			if outcome.triggeredHardPity then "Garantie légendaire" else "Garantie",
			Colors.Luck,
			0,
			z + 9
		)
		pityChip.AnchorPoint = Vector2.new(0.5, 0.5)
		pityChip.Position = UDim2.fromScale(0.5, 0)
		pityChip.BackgroundColor3 = CARD_TOP
		pityChip.BackgroundTransparency = 0.04
		pityChip.Size = UDim2.fromOffset(0, if hero then 22 else 18)
		pityChip.TextSize = if hero then 12 else 10
	end

	-- Center 3D Star Model via StarViewport
	local vpSize = if hero then 195 else 122
	local vpY = if hero then 138 else 92
	StarViewport.create(front, star, vpSize, {
		mutationId = outcome.mutationId,
		showHalo = true,
		showSparkle = true,
		anchor = Vector2.new(0.5, 0.5),
		position = UDim2.new(0.5, 0, 0, vpY),
		z = z + 3,
	})

	-- Mutation badge cleanly overlaid near the lower rim of the viewport
	if mutation then
		create("TextLabel", {
			Name = "MutationBadge",
			BackgroundColor3 = CARD_TOP:Lerp(mutation.Color, 0.22),
			BackgroundTransparency = 0.08,
			AutomaticSize = Enum.AutomaticSize.X,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0, if hero then 226 else 144),
			Size = UDim2.fromOffset(0, if hero then 22 else 18),
			FontFace = DS.Fonts.BodyBold,
			Text = mutation.DisplayName,
			TextColor3 = mutation.Color:Lerp(WHITE, 0.25),
			TextSize = if hero then 12 else 10,
			ZIndex = z + 7,
			Parent = front,
		}, {
			UIUtil.corner(UDim.new(1, 0)),
			UIUtil.padding(0, if hero then 10 else 8),
			create("UIStroke", {
				Color = mutation.Color,
				Thickness = 1.1,
				Transparency = 0.15,
				ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			}),
		})
	end

	-- Star Name
	local nameWidth = cardSize.X - (if hero then 34 else 22)
	local nameHeight = if hero then 46 else 36
	local nameY = if hero then 240 else 157
	local nameSize = fitTextSize(
		star.DisplayName,
		Enum.Font.Merriweather,
		if hero then 24 else 16,
		if hero then 16 else 12,
		nameWidth,
		nameHeight
	)
	local nameLabel = UIUtil.label({
		Name = "StarName",
		Text = star.DisplayName,
		FontFace = if hero then DS.Fonts.TitleBold else DS.Fonts.Title,
		TextSize = nameSize,
		TextWrapped = true,
		TextColor3 = D.Title,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextYAlignment = Enum.TextYAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, nameY),
		Size = UDim2.fromOffset(nameWidth, nameHeight),
		ZIndex = z + 5,
		Parent = front,
	})
	create("UIStroke", {
		Color = CARD_TOP,
		Thickness = 1.5,
		Transparency = 0.35,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual,
		Parent = nameLabel,
	})

	-- Rarity diamond + flanking fine gold lines beneath name
	local diamondY = if hero then 294 else 199
	local lineGap = if hero then 11 else 8
	local lineWidth = if hero then 0.28 else 0.26
	Ornate.line(front, {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(0.5, -lineGap, 0, diamondY),
		Size = UDim2.new(lineWidth, 0, 0, 1),
		ZIndex = z + 4,
	}, true, false)
	Ornate.line(front, {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0.5, lineGap, 0, diamondY),
		Size = UDim2.new(lineWidth, 0, 0, 1),
		ZIndex = z + 4,
	}, false, true)
	makeDiamond(front, if hero then 9 else 6, UDim2.new(0.5, 0, 0, diamondY), rarityColor, z + 5, 0)

	-- Poetic description on x1 hero card
	if hero then
		UIUtil.label({
			Name = "Description",
			Text = star.Description,
			FontFace = DS.Fonts.Body,
			TextSize = 13,
			TextColor3 = D.Secondary,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Center,
			TextYAlignment = Enum.TextYAlignment.Top,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 304),
			Size = UDim2.new(1, -36, 0, 42),
			ZIndex = z + 5,
			Parent = front,
		})
	end

	-- Bottom status: Champagne-gold ribbon "Nouvelle aura !" OR duplicate refund
	if outcome.isNewAura then
		local ribbonW = if hero then 172 else 136
		local ribbonH = if hero then 26 else 22
		local ribbon: Frame = create("Frame", {
			Name = "NewAuraRibbon",
			BackgroundColor3 = WHITE,
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 1, if hero then -14 else -11),
			Size = UDim2.fromOffset(ribbonW, ribbonH),
			ZIndex = z + 7,
			Parent = front,
		}, {
			UIUtil.corner(UDim.new(0, 5)),
			create("UIGradient", { Color = GOLD_RIBBON, Rotation = 90 }),
			create("UIStroke", {
				Color = D.GoldLight,
				Thickness = 1,
				Transparency = 0.25,
				ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			}),
		})
		UIUtil.label({
			Text = "Nouvelle aura !",
			FontFace = DS.Fonts.BodyBold,
			TextSize = if hero then 13 else 11,
			TextColor3 = RIBBON_TEXT,
			TextXAlignment = Enum.TextXAlignment.Center,
			Size = UDim2.fromScale(1, 1),
			ZIndex = z + 8,
			Parent = ribbon,
		})
	else
		local refund = outcome.duplicateRefundStardust
		UIUtil.label({
			Name = "DuplicateLabel",
			Text = if refund > 0 then "Doublon • +" .. UIUtil.formatNumber(refund) else "Doublon",
			FontFace = DS.Fonts.BodyBold,
			TextSize = if hero then 14 else 12,
			TextColor3 = if refund > 0 then D.Secondary else D.Muted,
			TextXAlignment = Enum.TextXAlignment.Center,
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 1, if hero then -14 else -12),
			Size = UDim2.new(1, -18, 0, 20),
			ZIndex = z + 5,
			Parent = front,
		})
	end

	return front
end

-- ============================================================================
-- Tarot Card Controller
-- ============================================================================

type TarotCard = {
	root: Frame,
	motionHolder: Frame,
	cardScale: UIScale,
	outcome: Types.GachaRollOutcome,
	order: number,
	isSpecial: boolean,
	isFlipped: () -> boolean,
	isFlippingOrFlipped: () -> boolean,
	enter: (delaySec: number) -> (),
	flip: (instant: boolean?, silent: boolean?) -> (),
}

local function makeTarotCard(
	parent: Instance,
	outcome: Types.GachaRollOutcome,
	hero: boolean,
	layoutOrder: number,
	reduced: boolean,
	addBreather: (GuiObject, number) -> (),
	onFlippedCallback: () -> ()
): TarotCard
	local cardSize = if hero then HERO_CARD else TAROT_CARD
	local rarity = rarityOf(outcome)
	local mutation = if outcome.mutationId then Config.MutationsById[outcome.mutationId] else nil
	local order = orderOf(outcome)
	local rarityColor = if rarity then rarity.Color else D.Gold
	local rarityGlow = if rarity then rarity.GlowColor else D.GoldLight
	local isSpecial = order >= 3 or outcome.isNewAura
	local baseZ = 68

	-- Layout cell root (never moves inside UIGridLayout)
	local root: Frame = create("Frame", {
		Name = "TarotCard" .. layoutOrder,
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(cardSize.X, cardSize.Y),
		LayoutOrder = layoutOrder,
		ZIndex = baseZ,
		Parent = parent,
	})

	-- Layer behind the card: suspense pulse, Aurora Beam, continuous halo, sparkles
	local behindLayer: Frame = create("Frame", {
		Name = "BehindFX",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		ZIndex = baseZ - 2,
		Parent = root,
	})

	-- Persistent subtle breathing halo for Rare+ / New Aura (revealed after flip)
	local persistentHalo: Frame? = nil
	if isSpecial then
		local haloColor = if order >= 3 then rarityColor else D.Gold
		local halo: Frame = create("Frame", {
			Name = "RarityHalo",
			BackgroundColor3 = haloColor,
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.new(1, if hero then 34 else 22, 1, if hero then 34 else 22),
			Visible = false,
			ZIndex = baseZ - 3,
			Parent = behindLayer,
		}, {
			UIUtil.corner(UDim.new(0, if hero then 22 else 16)),
			create("UIStroke", {
				Color = haloColor,
				Thickness = if order >= 5 then 3 else 2,
				Transparency = 0.38,
			}),
		})
		persistentHalo = halo
	end

	-- MotionHolder: slide-up entry, suspense micro-jitter, and zoom UIScale
	local motionHolder: Frame = create("Frame", {
		Name = "MotionHolder",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 36),
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		ZIndex = baseZ,
		Parent = root,
	})
	local cardScale: UIScale = create("UIScale", { Scale = 0.86, Parent = motionHolder })

	-- FlipHolder: scales X from 1 -> 0.02 -> 1 for 3D flip illusion
	local flipHolder: Frame = create("Frame", {
		Name = "FlipHolder",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		ZIndex = baseZ,
		Parent = motionHolder,
	})

	local cardBack = buildCardBack(flipHolder, cardSize, hero, baseZ + 1)
	local cardFront = buildCardFront(flipHolder, outcome, cardSize, hero, baseZ + 1)

	-- Click catcher over face-down card for immediate manual flip + gentle hover lift
	local hitButton: TextButton = create("TextButton", {
		Name = "ClickFlip",
		BackgroundTransparency = 1,
		Text = "",
		AutoButtonColor = false,
		Size = UDim2.fromScale(1, 1),
		ZIndex = baseZ + 12,
		Parent = flipHolder,
	})

	local state = "idle" -- "idle" | "flipping" | "flipped"
	local frontShown = false
	local activeTweens: { Tween } = {}
	local hovering = false
	local restingScale = 1

	local function cancelActiveTweens()
		for _, tw in activeTweens do
			tw:Cancel()
		end
		table.clear(activeTweens)
	end

	local function trackTween(inst: Instance, info: TweenInfo, goals: { [string]: any }): Tween
		local tw = TweenService:Create(inst, info, goals)
		table.insert(activeTweens, tw)
		tw:Play()
		return tw
	end

	local function activatePersistentHalo()
		if persistentHalo and not persistentHalo.Visible then
			persistentHalo.Visible = true
			local targetTrans = if order >= 5 then 0.72 elseif order >= 4 then 0.78 else 0.84
			UIUtil.tween(persistentHalo, TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				BackgroundTransparency = targetTrans,
			})
			addBreather(persistentHalo, 1.8 + order * 0.25)
		end
	end

	local function playFlipAudio()
		Audio.PlayUI("GachaCardFlip", 0.92 + order * 0.07)
		if order >= 5 then
			Audio.PlayUI("GachaLegendary", if order >= 6 then 0.94 else 1)
		elseif order == 4 then
			Audio.PlayUI("GachaRare", 1)
		elseif order == 3 then
			Audio.PlayUI("CatchHit", 1.15)
		elseif outcome.isNewAura then
			Audio.PlayUI("Gain", 1.05)
		end
	end

	local function swapToFront(withEffects: boolean, silent: boolean?)
		if frontShown then
			return
		end
		frontShown = true
		cardBack.Visible = false
		cardFront.Visible = true
		hitButton.Visible = false
		restingScale = if isSpecial and not hero then 1.02 else 1
		activatePersistentHalo()

		if withEffects then
			if not silent then
				playFlipAudio()
			end
			local sparkCount = if order >= 5 then 12 elseif isSpecial then 9 else 6
			local beamColor = if order >= 3 then rarityColor else D.Gold
			local beamGlow = if order >= 3 then rarityGlow else D.GoldLight
			spawnAuroraBeam(behindLayer, beamColor, beamGlow, cardSize, isSpecial, baseZ - 1)
			spawnFlipSparkles(
				behindLayer,
				beamColor,
				beamGlow,
				if mutation then mutation.Color else nil,
				sparkCount,
				cardSize,
				baseZ + 14
			)
		end
	end

	local function finishInstant(silent: boolean?)
		if state == "flipped" then
			return
		end
		cancelActiveTweens()
		state = "flipped"
		motionHolder.Visible = true
		motionHolder.Position = UDim2.fromScale(0.5, 0.5)
		motionHolder.Rotation = 0
		flipHolder.Size = UDim2.fromScale(1, 1)
		swapToFront(true, silent)
		cardScale.Scale = restingScale
		onFlippedCallback()
	end

	local function flip(instant: boolean?, silent: boolean?)
		if instant then
			finishInstant(silent)
			return
		end
		if state ~= "idle" then
			return
		end
		state = "flipping"
		motionHolder.Visible = true
		motionHolder.Position = UDim2.fromScale(0.5, 0.5)

		task.spawn(function()
			-- 1. Suspense pulse & micro-jitter on Rare+ or New Aura
			if isSpecial and not reduced then
				local suspenseHalo: Frame = create("Frame", {
					Name = "SuspenseHalo",
					BackgroundColor3 = if order >= 3 then rarityColor else D.Gold,
					BackgroundTransparency = 0.85,
					BorderSizePixel = 0,
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.fromScale(0.5, 0.5),
					Size = UDim2.new(1, 8, 1, 8),
					ZIndex = baseZ - 1,
					Parent = behindLayer,
				}, { UIUtil.corner(UDim.new(0, if hero then 20 else 15)) })
				UIUtil.tween(suspenseHalo, TweenInfo.new(SUSPENSE_DURATION, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
					Size = UDim2.new(1, if hero then 48 else 32, 1, if hero then 48 else 32),
					BackgroundTransparency = 0.45,
				})
				Audio.PlayUI("CatchHit", 0.82 + order * 0.08)

				local rng = Random.new()
				local startClock = os.clock()
				while os.clock() - startClock < SUSPENSE_DURATION do
					if state ~= "flipping" or aborted or not root.Parent then
						if suspenseHalo.Parent then
							suspenseHalo:Destroy()
						end
						return
					end
					motionHolder.Position = UDim2.new(0.5, rng:NextNumber(-2.2, 2.2), 0.5, rng:NextNumber(-2.2, 2.2))
					motionHolder.Rotation = rng:NextNumber(-1.8, 1.8)
					RunService.RenderStepped:Wait()
				end
				motionHolder.Position = UDim2.fromScale(0.5, 0.5)
				motionHolder.Rotation = 0
				if suspenseHalo.Parent then
					UIUtil.tween(suspenseHalo, TweenInfo.new(0.18), { BackgroundTransparency = 1 }).Completed:Once(function()
						if suspenseHalo.Parent then
							suspenseHalo:Destroy()
						end
					end)
				end
			end

			if state ~= "flipping" or aborted or not root.Parent then
				return
			end

			-- 2. Phase 1: fold width 1 -> 0.02 in 0.14s (Quad.In)
			local foldTween = trackTween(
				flipHolder,
				TweenInfo.new(FLIP_FOLD_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
				{ Size = UDim2.fromScale(0.02, 1) }
			)
			foldTween.Completed:Wait()

			if state ~= "flipping" or aborted or not root.Parent then
				return
			end

			-- 3. Midpoint swap + Aurora Beam + UI Sparkles + Audio
			swapToFront(true)

			-- 4. Phase 2: unfold 0.02 -> 1.06x1.03 -> 1x1 + scale bump
			local peakScale = if isSpecial then 1.08 else 1.05
			trackTween(
				cardScale,
				TweenInfo.new(FLIP_UNFOLD_PEAK_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{ Scale = peakScale }
			)
			local unfoldPeak = trackTween(
				flipHolder,
				TweenInfo.new(FLIP_UNFOLD_PEAK_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{ Size = UDim2.fromScale(1.06, 1.03) }
			)
			unfoldPeak.Completed:Wait()

			if state ~= "flipping" or aborted or not root.Parent then
				return
			end

			local settleInfo = TweenInfo.new(FLIP_UNFOLD_SETTLE_TIME, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
			trackTween(flipHolder, settleInfo, { Size = UDim2.fromScale(1, 1) })
			local scaleSettle = trackTween(cardScale, settleInfo, { Scale = restingScale })
			scaleSettle.Completed:Wait()

			if state == "flipping" then
				state = "flipped"
				onFlippedCallback()
			end
		end)
	end

	-- Manual click on face-down card flips immediately!
	hitButton.MouseEnter:Connect(function()
		hovering = true
		if state == "idle" then
			UIUtil.tween(cardScale, Theme.Motion.Fast, { Scale = 1.04 })
			Audio.PlayUI("Hover")
		end
	end)
	hitButton.MouseLeave:Connect(function()
		hovering = false
		if state == "idle" then
			UIUtil.tween(cardScale, Theme.Motion.Fast, { Scale = 1 })
		end
	end)
	hitButton.Activated:Connect(function()
		if state == "idle" then
			flip(false)
		end
	end)

	-- Gentle hover scale after flip for card inspection
	cardFront.MouseEnter:Connect(function()
		hovering = true
		if state == "flipped" then
			UIUtil.tween(cardScale, Theme.Motion.Fast, { Scale = restingScale * 1.03 })
		end
	end)
	cardFront.MouseLeave:Connect(function()
		hovering = false
		if state == "flipped" then
			UIUtil.tween(cardScale, Theme.Motion.Fast, { Scale = restingScale })
		end
	end)

	local function enter(delaySec: number)
		local function runEntry()
			if aborted or not root.Parent then
				return
			end
			motionHolder.Visible = true
			if reduced then
				motionHolder.Position = UDim2.fromScale(0.5, 0.5)
				cardScale.Scale = if hovering then 1.04 else 1
				return
			end
			motionHolder.Position = UDim2.new(0.5, 0, 0.5, 36)
			cardScale.Scale = 0.84
			local info = TweenInfo.new(ENTRY_DURATION, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
			UIUtil.tween(motionHolder, info, { Position = UDim2.fromScale(0.5, 0.5) })
			UIUtil.tween(cardScale, info, { Scale = if hovering then 1.04 else 1 })
		end
		if delaySec <= 0 then
			runEntry()
		else
			task.delay(delaySec, runEntry)
		end
	end

	return {
		root = root,
		motionHolder = motionHolder,
		cardScale = cardScale,
		outcome = outcome,
		order = order,
		isSpecial = isSpecial,
		isFlipped = function()
			return state == "flipped"
		end,
		isFlippingOrFlipped = function()
			return state ~= "idle"
		end,
		enter = enter,
		flip = flip,
	}
end

-- ============================================================================
-- Main Reveal Sequence
-- ============================================================================

export type PlayOptions = {
	autoContinue: number?,
}

local playing = false

function GachaReveal.play(data: Types.GachaRollData, options: PlayOptions?)
	local results = data.results
	if #results == 0 or playing then
		return
	end
	playing = true

	UIBus.CloseAllPanels:Fire()
	UIBus.SetFocus(FOCUS_OWNER, true)

	local playerGui = localPlayer:WaitForChild("PlayerGui")
	playerGui:SetAttribute(LABELS_HIDDEN_ATTRIBUTE, true)
	playerGui:SetAttribute(REVEAL_ATTRIBUTE, true)

	local hud = playerGui:FindFirstChild("AstreiaHUD") :: ScreenGui?
	local hudEnabled = if hud then hud.Enabled else false
	if hud then
		hud.Enabled = false
	end
	aborted = false

	local autoContinue = options and options.autoContinue
	local reduced = Settings.reducedMotion()
	local multi = #results > 1

	local bestOrder = 1
	local newAuraCount = 0
	for _, outcome in results do
		local o = orderOf(outcome)
		if o > bestOrder then
			bestOrder = o
		end
		if outcome.isNewAura then
			newAuraCount += 1
		end
	end
	local bestRarity = Config.Rarities[math.clamp(bestOrder, 1, #Config.Rarities)]

	-- Root GUI (DisplayOrder = 45, above standard modals 35..38)
	local gui: ScreenGui = create("ScreenGui", {
		Name = "AstreiaGachaReveal",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = DISPLAY_ORDER,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = playerGui,
	})

	-- Full-screen night-blue veil (#080D1C -> BackgroundTransparency 0.25)
	local backdrop: Frame = create("Frame", {
		Name = "Backdrop",
		BackgroundColor3 = VEIL_BG,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 60,
		Parent = gui,
	})

	-- Subtle twilight aurora ambience along top & bottom edges
	local auroraTop: Frame = create("Frame", {
		Name = "AuroraTop",
		BackgroundColor3 = WHITE,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0.34, 0),
		ZIndex = 60,
		Parent = backdrop,
	}, {
		create("UIGradient", {
			Color = ColorSequence.new(AURORA_TEAL, AURORA_VIOLET),
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.78),
				NumberSequenceKeypoint.new(1, 1),
			}),
			Rotation = 90,
		}),
	})

	local canvas: Frame = create("Frame", {
		Name = "Canvas",
		BackgroundTransparency = 1,
		ZIndex = 62,
		Parent = gui,
	})
	local canvasScale = UIUtil.attachAutoScale(canvas)
	local folder: Folder = create("Folder", { Name = "AstreiaGachaReveal3D", Parent = Workspace })

	-- Camera handling (gentle sky tilt for the quick comet intro)
	local viewCamera = Workspace.CurrentCamera
	local camera = if reduced then nil else viewCamera
	local savedType = if camera then camera.CameraType else Enum.CameraType.Custom
	local savedCFrame = if camera then camera.CFrame else CFrame.identity
	local savedFov = if camera then camera.FieldOfView else 70
	local cameraTween: Tween? = nil
	local function tweenCamera(info: TweenInfo, goals: { [string]: any })
		if camera then
			if cameraTween then
				cameraTween:Cancel()
			end
			cameraTween = UIUtil.tween(camera, info, goals)
		end
	end

	-- Radial bloom flash helper
	local function doBloomFlash(color: Color3, strength: number, duration: number)
		local effective = if reduced then strength * 0.35 else strength
		local bloom: Frame = create("Frame", {
			Name = "BloomFlash",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.48),
			Size = UDim2.fromOffset(780, 780),
			ZIndex = 94,
			Parent = canvas,
		})
		softGlow(bloom, color, 780, 16, 0.02 * effective, 0.16 * effective, 95, WHITE)
		local bloomScale: UIScale = create("UIScale", { Scale = 0.25, Parent = bloom })
		local info = TweenInfo.new(duration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		UIUtil.tween(bloomScale, info, { Scale = 1.35 })
		for _, child in bloom:GetDescendants() do
			if child:IsA("Frame") and child.BackgroundTransparency < 1 then
				UIUtil.tween(child, info, { BackgroundTransparency = 1 })
			end
		end
		task.delay(duration + 0.05, function()
			if bloom.Parent then
				bloom:Destroy()
			end
		end)
	end

	-- Shared RenderStepped loop for subtle breathing halos & spinning rings
	local connections: { RBXScriptConnection } = {}
	local spinners: { GuiObject } = {}
	local spinSpeeds: { number } = {}
	local breathers: { GuiObject } = {}
	local breathSpeeds: { number } = {}
	local breathBaseSizes: { UDim2 } = {}

	local function addSpinner(obj: GuiObject, speed: number)
		if not reduced then
			table.insert(spinners, obj)
			table.insert(spinSpeeds, speed)
		end
	end

	local function addBreather(obj: GuiObject, speed: number)
		if not reduced then
			table.insert(breathers, obj)
			table.insert(breathSpeeds, speed)
			table.insert(breathBaseSizes, obj.Size)
		end
	end

	table.insert(
		connections,
		RunService.RenderStepped:Connect(function(dt)
			local t = os.clock()
			for i, item in spinners do
				if item.Parent then
					item.Rotation = (item.Rotation + dt * spinSpeeds[i]) % 360
				end
			end
			for i, halo in breathers do
				if halo.Parent and halo.Visible then
					local base = breathBaseSizes[i]
					local pulse = math.sin(t * breathSpeeds[i] + i) * 4
					halo.Size = UDim2.new(base.X.Scale, base.X.Offset + pulse, base.Y.Scale, base.Y.Offset + pulse)
				end
			end
		end)
	)

	-- Phase & skip/reveal controls
	local phase = "intro" -- "intro" | "cards" | "result" | "closing"
	local introSkip = { skip = false }
	local revealAllSkip = { skip = false }
	local done = false
	local cards: { TarotCard } = {}
	local triggerRevealAll: () -> () = function() end

	-- Top-right secondary button: "Tout passer" during intro -> "Tout révéler" during cards -> hidden once all revealed
	local actionButton = Ornate.secondaryButton({
		text = "Tout passer",
		size = Vector2.new(152, 38),
		anchor = Vector2.new(1, 0),
		position = UDim2.new(1, -24, 0, 20),
		textSize = 15,
		parent = canvas,
		z = 92,
	})
	UIUtil.bindButton(actionButton, function()
		if phase == "intro" then
			introSkip.skip = true
		elseif phase == "cards" then
			triggerRevealAll()
		end
	end)

	-- Full-screen background tap during intro to skip cleanly
	local introClickSkip: TextButton = create("TextButton", {
		Name = "IntroSkipCatch",
		BackgroundTransparency = 1,
		Text = "",
		Size = UDim2.fromScale(1, 1),
		ZIndex = 65,
		Parent = canvas,
	})
	table.insert(
		connections,
		introClickSkip.Activated:Connect(function()
			if phase == "intro" then
				introSkip.skip = true
			end
		end)
	)

	table.insert(
		connections,
		UserInputService.InputBegan:Connect(function(input, processed)
			if processed then
				return
			end
			if
				input.KeyCode == Enum.KeyCode.Space
				or input.KeyCode == Enum.KeyCode.Return
				or input.KeyCode == Enum.KeyCode.ButtonA
			then
				if phase == "intro" then
					introSkip.skip = true
				elseif phase == "cards" then
					triggerRevealAll()
				elseif phase == "result" then
					done = true
				end
			end
		end)
	)

	local function abort()
		aborted = true
	end
	table.insert(connections, localPlayer.CharacterAdded:Connect(abort))
	table.insert(connections, UIBus.CloseAllPanels:Connect(abort))
	table.insert(
		connections,
		gui.AncestryChanged:Connect(function()
			if not gui:IsDescendantOf(game) then
				abort()
			end
		end)
	)

	local function cleanup()
		for _, conn in connections do
			conn:Disconnect()
		end
		table.clear(connections)
		table.clear(spinners)
		table.clear(spinSpeeds)
		table.clear(breathers)
		table.clear(breathSpeeds)
		table.clear(breathBaseSizes)
		if cameraTween then
			cameraTween:Cancel()
			cameraTween = nil
		end
		if camera then
			camera.CFrame = savedCFrame
			camera.FieldOfView = savedFov
			camera.CameraType = if savedType == Enum.CameraType.Scriptable then Enum.CameraType.Custom else savedType
		end
		if folder.Parent then
			folder:Destroy()
		end
		if gui.Parent then
			gui:Destroy()
		end
		if hud then
			hud.Enabled = hudEnabled
		end
		UIBus.SetModalBlur(BLUR_OWNER, false)
		playerGui:SetAttribute(LABELS_HIDDEN_ATTRIBUTE, false)
		playerGui:SetAttribute(REVEAL_ATTRIBUTE, false)
		UIBus.SetFocus(FOCUS_OWNER, false)
		aborted = false
		playing = false
	end

	local function run()
		Audio.Duck(24, 0.65)
		Audio.PlayUI("GachaRoll")

		-- ====================================================================
		-- Phase 1: Crisp, fast twilight comet dive (< 0.8s Common, ~1.2-1.6s Epic+)
		-- ====================================================================
		local viewCFrame = if viewCamera then viewCamera.CFrame else CFrame.identity
		local fov = if viewCamera then viewCamera.FieldOfView else 70

		if camera then
			camera.CameraType = Enum.CameraType.Scriptable
			local look = savedCFrame.LookVector
			local flat = Vector3.new(look.X, 0, look.Z)
			if flat.Magnitude < 1e-3 then
				flat = Vector3.new(0, 0, -1)
			end
			viewCFrame = CFrame.lookAt(savedCFrame.Position, savedCFrame.Position + flat.Unit)
				* CFrame.Angles(math.rad(CAMERA_TILT_DEGREES), 0, 0)
			fov = savedFov - 5
			tweenCamera(TweenInfo.new(0.45, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
				CFrame = viewCFrame,
				FieldOfView = fov,
			})
		end

		UIUtil.tween(backdrop, TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			BackgroundTransparency = 0.62,
		})

		-- Sky comet(s)
		local right, up, look = viewCFrame.RightVector, viewCFrame.UpVector, viewCFrame.LookVector
		local halfH = SKY_DISTANCE * math.tan(math.rad(fov * 0.5))
		local viewport = if viewCamera then viewCamera.ViewportSize else Vector2.new(1280, 720)
		local halfW = halfH * viewport.X / math.max(1, viewport.Y)
		local skyCenter = viewCFrame.Position + look * SKY_DISTANCE
		local function skyPoint(x: number, y: number): Vector3
			return skyCenter + right * (x * halfW) + up * (y * halfH)
		end

		local introScale = if autoContinue or reduced then 0.55 else 1
		local introDuration = (if bestOrder >= 5 then 1.35 elseif bestOrder == 4 then 1.05 elseif bestOrder == 3 then 0.78 else 0.52) * introScale

		playSkySound(gui, "StarFall", 0.55)
		local bestColor = tierColor(bestOrder)

		local cometCount = if multi then math.min(5, #results) else 1
		for i = 1, cometCount do
			local frac = if cometCount == 1 then 0 else ((i - 1) / (cometCount - 1) - 0.5)
			local startPos = skyPoint(-1.08 - math.abs(frac) * 0.25, 0.36 + frac * 0.42)
			local endPos = skyPoint(0.05 + frac * 0.28, 0.04 + frac * 0.14)
			local cColor = if i == 1 then bestColor else WHITE:Lerp(bestColor, 0.45)
			local part, _, glow = makeIntroComet(folder, viewCFrame.Rotation, startPos, cColor, if i == 1 then 1.35 else 0.8)
			UIUtil.tween(
				part,
				TweenInfo.new(introDuration * 0.68, Enum.EasingStyle.Cubic, Enum.EasingDirection.Out, 0, false, (i - 1) * 0.03),
				{ Position = endPos }
			)
			-- Shrink glow during plunge so it never flattens the screen
			task.delay(introDuration * 0.68, function()
				if part.Parent and glow.Parent and not introSkip.skip then
					local camPos = if viewCamera then viewCamera.CFrame.Position else viewCFrame.Position
					local camLook = if viewCamera then viewCamera.CFrame.LookVector else look
					UIUtil.tween(part, TweenInfo.new(introDuration * 0.32, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
						Position = camPos + camLook * 18,
					})
					UIUtil.tween(glow, TweenInfo.new(introDuration * 0.32, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
						Size = UDim2.fromScale(2.4, 2.4),
					})
				end
			end)
		end

		-- Epic+ / Mythic extra pulse ring during intro
		local introRing: Frame? = nil
		if bestOrder >= 4 and not reduced then
			local ringHolder: Frame = create("Frame", {
				Name = "IntroRing",
				BackgroundTransparency = 1,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.46),
				Size = UDim2.fromOffset(78, 78),
				ZIndex = 63,
				Parent = canvas,
			})
			create("Frame", {
				BackgroundTransparency = 1,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromScale(1, 1),
				ZIndex = 63,
				Parent = ringHolder,
			}, {
				UIUtil.corner(UDim.new(1, 0)),
				create("UIStroke", { Color = bestRarity.GlowColor, Thickness = 2, Transparency = 0.2 }),
			})
			local ringStar = Ornate.star(ringHolder, 30, bestRarity.GlowColor, 0, 64)
			ringStar.Position = UDim2.fromScale(0.5, 0.5)
			addSpinner(ringStar, 65)
			local rs = create("UIScale", { Scale = 0.4, Parent = ringHolder })
			UIUtil.tween(rs, TweenInfo.new(introDuration * 0.75, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), { Scale = 1.6 })
			introRing = ringHolder
			Audio.PlayUI("GachaBuild")
		end

		pause(introDuration, introSkip)

		-- Clean up intro 3D & transition into the Tarot Celestial table
		folder:ClearAllChildren()
		introClickSkip:Destroy()
		if introRing and introRing.Parent then
			introRing:Destroy()
		end

		Audio.PlayUI("GachaReveal", 0.92 + bestOrder * 0.04)
		if bestOrder >= 5 and not introSkip.skip then
			cameraShake(0.22, 0.25)
		end
		doBloomFlash(bestRarity.GlowColor, if bestOrder >= 5 then 0.85 elseif bestOrder >= 4 then 0.55 else 0.32, 0.55)

		-- Engage modal blur + twilight veil (#080D1C at 0.25)
		UIBus.SetModalBlur(BLUR_OWNER, true, BLUR_SIZE)
		UIUtil.tween(backdrop, TweenInfo.new(0.32, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			BackgroundTransparency = 0.25,
		})
		UIUtil.tween(auroraTop, TweenInfo.new(0.5, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
			BackgroundTransparency = 0,
		})

		-- ====================================================================
		-- Phase 2: Header + Tarot Table ("RÉSULTATS DE L'INVOCATION — ASTREIA")
		-- ====================================================================
		phase = "cards"
		actionButton.Text = "Tout révéler"

		local header: Frame = create("Frame", {
			Name = "Header",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 12),
			Size = UDim2.fromOffset(720, 86),
			ZIndex = 75,
			Parent = canvas,
		})

		local subtitleLabel = UIUtil.label({
			Name = "SubTitle",
			Text = "RÉSULTATS DE L'INVOCATION",
			FontFace = DS.Fonts.Title,
			TextSize = 22,
			TextColor3 = D.Title,
			TextStrokeColor3 = VEIL_BG,
			TextStrokeTransparency = 0.45,
			TextXAlignment = Enum.TextXAlignment.Center,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 4),
			Size = UDim2.new(1, 0, 0, 28),
			TextTransparency = 1,
			ZIndex = 76,
			Parent = header,
		})

		local brandRow: Frame = create("Frame", {
			Name = "BrandRow",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 36),
			Size = UDim2.fromOffset(520, 42),
			ZIndex = 76,
			Parent = header,
		})
		local brandTitle = UIUtil.label({
			Name = "BrandTitle",
			Text = "ASTREIA",
			FontFace = DS.Fonts.TitleBold,
			TextSize = 34,
			TextColor3 = D.Gold,
			TextStrokeColor3 = VEIL_BG,
			TextStrokeTransparency = 0.4,
			TextXAlignment = Enum.TextXAlignment.Center,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(220, 40),
			TextTransparency = 1,
			ZIndex = 77,
			Parent = brandRow,
		})

		-- Two fine 1px gold rules framing "ASTREIA" with tiny corner diamonds
		for side = -1, 1, 2 do
			Ornate.line(brandRow, {
				AnchorPoint = Vector2.new(if side < 0 then 1 else 0, 0.5),
				Position = UDim2.new(0.5, side * 118, 0.5, 0),
				Size = UDim2.fromOffset(132, 1),
				ZIndex = 76,
			}, side < 0, side > 0)
			makeDiamond(brandRow, 6, UDim2.new(0.5, side * 114, 0.5, 0), D.Gold, 77, 0.1)
		end

		UIUtil.tween(header, TweenInfo.new(0.32, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
			Position = UDim2.new(0.5, 0, 0, 18),
		})
		UIUtil.tween(subtitleLabel, TweenInfo.new(0.3), { TextTransparency = 0 })
		UIUtil.tween(brandTitle, TweenInfo.new(0.34), { TextTransparency = 0 })

		-- Track when all cards finish flipping so we hide "Tout révéler" cleanly
		local revealedCount = 0
		local totalCards = #results
		local allRevealed = false

		local function onCardFlipped()
			revealedCount += 1
			if revealedCount >= totalCards and not allRevealed then
				allRevealed = true
				actionButton.Visible = false
			end
		end

		-- Build Tarot card container (1 heroic card for x1, 2x5 responsive grid for x10)
		local boardYOffset = (HEADER_RESERVE - FOOTER_RESERVE) * 0.5
		if not multi then
			local heroHolder: Frame = create("Frame", {
				Name = "HeroCardHolder",
				BackgroundTransparency = 1,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.new(0.5, 0, 0.5, boardYOffset),
				Size = UDim2.fromOffset(HERO_CARD.X, HERO_CARD.Y),
				ZIndex = 66,
				Parent = canvas,
			})
			local heroFitScale: UIScale = create("UIScale", { Parent = heroHolder })
			local function fitHero()
				local cam = Workspace.CurrentCamera
				local vp = if cam then cam.ViewportSize else Vector2.new(1280, 720)
				local area = vp / math.max(0.1, canvasScale.Scale)
				local maxScale = math.min(
					1.12,
					(area.X - 64) / HERO_CARD.X,
					(area.Y - HEADER_RESERVE - FOOTER_RESERVE) / HERO_CARD.Y
				)
				heroFitScale.Scale = math.max(0.5, maxScale)
			end
			fitHero()
			table.insert(connections, canvasScale:GetPropertyChangedSignal("Scale"):Connect(fitHero))
			if viewCamera then
				table.insert(connections, viewCamera:GetPropertyChangedSignal("ViewportSize"):Connect(fitHero))
			end

			local card = makeTarotCard(heroHolder, results[1], true, 1, reduced, addBreather, onCardFlipped)
			table.insert(cards, card)
		else
			local cols = math.min(5, #results)
			local rows = math.ceil(#results / 5)
			local gridW = TAROT_CARD.X * cols + GRID_GAP_X * math.max(0, cols - 1)
			local gridH = TAROT_CARD.Y * rows + GRID_GAP_Y * math.max(0, rows - 1)

			local grid: Frame = create("Frame", {
				Name = "TarotGrid",
				BackgroundTransparency = 1,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.new(0.5, 0, 0.5, boardYOffset),
				Size = UDim2.fromOffset(gridW, gridH),
				ZIndex = 66,
				Parent = canvas,
			}, {
				create("UIGridLayout", {
					CellSize = UDim2.fromOffset(TAROT_CARD.X, TAROT_CARD.Y),
					CellPadding = UDim2.fromOffset(GRID_GAP_X, GRID_GAP_Y),
					SortOrder = Enum.SortOrder.LayoutOrder,
					HorizontalAlignment = Enum.HorizontalAlignment.Center,
					VerticalAlignment = Enum.VerticalAlignment.Center,
				}),
			})

			local gridScale: UIScale = create("UIScale", { Parent = grid })
			local function fitGrid()
				local cam = Workspace.CurrentCamera
				local vp = if cam then cam.ViewportSize else Vector2.new(1280, 720)
				local area = vp / math.max(0.1, canvasScale.Scale)
				local maxScale = math.min(
					1.12,
					(area.X - 64) / gridW,
					(area.Y - HEADER_RESERVE - FOOTER_RESERVE) / gridH
				)
				gridScale.Scale = math.max(0.42, maxScale)
			end
			fitGrid()
			table.insert(connections, canvasScale:GetPropertyChangedSignal("Scale"):Connect(fitGrid))
			if viewCamera then
				table.insert(connections, viewCamera:GetPropertyChangedSignal("ViewportSize"):Connect(fitGrid))
			end

			for i, outcome in results do
				table.insert(cards, makeTarotCard(grid, outcome, false, i, reduced, addBreather, onCardFlipped))
			end
		end

		-- Wire "Tout révéler" now that `cards` is populated
		triggerRevealAll = function()
			if revealAllSkip.skip then
				return
			end
			revealAllSkip.skip = true
			actionButton.Visible = false
			local bestRemaining = 0
			for _, card in cards do
				if not card.isFlipped() then
					bestRemaining = math.max(bestRemaining, card.order)
					card.flip(true, true)
				end
			end
			if bestRemaining > 0 then
				Audio.PlayUI("GachaCardFlip", 1 + bestRemaining * 0.05)
				if bestRemaining >= 5 then
					Audio.PlayUI("GachaLegendary", if bestRemaining >= 6 then 0.94 else 1)
				elseif bestRemaining == 4 then
					Audio.PlayUI("GachaRare", 1)
				elseif bestRemaining == 3 then
					Audio.PlayUI("CatchHit", 1.15)
				end
			end
		end

		-- Entry cascade: cards arrive face-down with 0.04s stagger
		for i, card in cards do
			card.enter((i - 1) * ENTRY_STAGGER)
		end
		local entryTotal = (totalCards - 1) * ENTRY_STAGGER + ENTRY_DURATION + 0.06
		pause(entryTotal, revealAllSkip)

		-- Flip cascade: 0.09s stagger (cards already clicked by player are skipped cleanly)
		if not revealAllSkip.skip then
			for _, card in cards do
				if revealAllSkip.skip then
					break
				end
				if not card.isFlippingOrFlipped() then
					card.flip(false)
					-- Give Rare+/New cards a slight extra beat so suspense + beam read cleanly
					local stagger = if not multi then 0.42 elseif card.isSpecial then FLIP_STAGGER + 0.16 else FLIP_STAGGER
					pause(stagger, revealAllSkip)
				end
			end
		end

		if revealAllSkip.skip then
			for _, card in cards do
				if not card.isFlipped() then
					card.flip(true, true)
				end
			end
		else
			-- Wait briefly for the last animated flip to complete
			local waitLimit = os.clock() + 0.65
			while not allRevealed and os.clock() < waitLimit do
				if aborted then
					error(ABORT, 0)
				end
				if revealAllSkip.skip then
					break
				end
				RunService.RenderStepped:Wait()
			end
			for _, card in cards do
				if not card.isFlipped() then
					card.flip(true, true)
				end
			end
		end
		actionButton.Visible = false

		-- ====================================================================
		-- Phase 3: Summary + Champagne-Gold "Continuer" button
		-- ====================================================================
		phase = "result"

		local newTag = if newAuraCount > 0
			then string.format(
				'   •   <font color="#E6C27A">%d nouvelle%s aura%s</font>',
				newAuraCount,
				if newAuraCount > 1 then "s" else "",
				if newAuraCount > 1 then "s" else ""
			)
			else ""
		local refundTag = if data.stardustRefunded > 0
			then string.format('   •   Remboursé <font color="#E6C27A">%s</font>', UIUtil.formatNumber(data.stardustRefunded))
			else ""

		local summary = UIUtil.label({
			Name = "Summary",
			RichText = true,
			Text = string.format(
				'Dépensé <font color="#E6C27A">%s</font>%s%s   •   Solde <font color="#E6C27A">%s</font>   •   Garantie Épique dans %d',
				UIUtil.formatNumber(data.stardustSpent),
				refundTag,
				newTag,
				UIUtil.formatNumber(data.newStardustTotal),
				math.max(0, Config.Gacha.PityThreshold - data.pityCounter)
			),
			FontFace = DS.Fonts.Body,
			TextSize = 14,
			TextColor3 = D.Secondary,
			TextStrokeColor3 = VEIL_BG,
			TextStrokeTransparency = 0.5,
			TextXAlignment = Enum.TextXAlignment.Center,
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 1, -80),
			Size = UDim2.fromOffset(960, 22),
			TextTransparency = 1,
			ZIndex = 82,
			Parent = canvas,
		})
		UIUtil.tween(summary, Theme.Motion.Normal, { TextTransparency = 0 })

		local continueButton = Widgets.button({
			text = if autoContinue then "Continuer (auto)" else "Continuer",
			variant = "primary",
			size = Vector2.new(236, 48),
			anchor = Vector2.new(0.5, 1),
			position = UDim2.new(0.5, 0, 1, -24),
			textSize = 19,
			parent = canvas,
			z = 84,
		})
		local btnScale = create("UIScale", { Scale = 0.85, Parent = continueButton })
		UIUtil.tween(btnScale, Theme.Motion.Pop, { Scale = 1 })
		UIUtil.bindButton(continueButton, function()
			done = true
		end)

		if autoContinue then
			task.delay(autoContinue, function()
				done = true
			end)
		end

		while not done do
			RunService.RenderStepped:Wait()
			if aborted then
				error(ABORT, 0)
			end
		end

		-- ====================================================================
		-- Phase 4: Clean exit animation
		-- ====================================================================
		phase = "closing"
		continueButton.Visible = false
		UIUtil.tween(summary, TweenInfo.new(0.18), { TextTransparency = 1 })
		UIUtil.tween(subtitleLabel, TweenInfo.new(0.18), { TextTransparency = 1 })
		UIUtil.tween(brandTitle, TweenInfo.new(0.18), { TextTransparency = 1 })
		UIUtil.tween(backdrop, TweenInfo.new(0.28), { BackgroundTransparency = 1 })
		UIUtil.tween(auroraTop, TweenInfo.new(0.22), { BackgroundTransparency = 1 })

		for _, card in cards do
			UIUtil.tween(card.cardScale, TweenInfo.new(0.2, Enum.EasingStyle.Back, Enum.EasingDirection.In), { Scale = 0 })
		end

		if camera then
			tweenCamera(TweenInfo.new(0.32, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), {
				CFrame = savedCFrame,
				FieldOfView = savedFov,
			})
			pause(0.32)
		else
			pause(0.22)
		end
	end

	local ok, err = xpcall(run, function(e: any): any
		return if e == ABORT then e else debug.traceback(tostring(e))
	end)
	cleanup()
	if not ok and err ~= ABORT then
		warn("[GachaReveal] " .. tostring(err))
	end
end

return GachaReveal
