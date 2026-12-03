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
	V4 spotlight pass (reference "IDÉAL"): Rare+ / new auras and the x1 card
	   leave their slot and float big in the centre, tilted in 3D, under aurora
	   curtains + a light pillar, with tilted orbital rings, constellation nodes
	   and a golden comet spiral (Modules/RevealFX, texture sprites); glow
	   charges, 1.15x zoom + hit-stop, flip, impact burst, radiant rays, return.
	   Common cards flip quickly in place with a small textured burst.
	V4 cinematic pass:
	   - Entry (0-0.5 s): face-down cards fly in tilted (-14 deg), squeezed in
	     perspective, with two fading motion-blur ghosts; airy whoosh.
	   - Flip: freeze + 1.15x suspense zoom (hit-stop) on the active card
	     (x1 hero, Rare+/new auras, manual clicks), nervous fold/unfold, then at
	     the midpoint a vertical aurora sky ray (rarity colour + teal/violet
	     strands), a tilted stardust spiral, a card jolt (+ camera shake for
	     Legendary+), "boom" bells and a long chord for Epic+.
	   - A constellation (gold nodes + fine lines) orbits each card on a
	     tilted pseudo-3D ring during its reveal; Rare+ keep it softly, plus
	     twinkling stars around the card and a waving ribbon ("Nouvelle aura !"
	     or "Rare !", "Épique !"...) with sparkling tips.
	   - Skip ("Tout passer" / "Tout révéler" / Space): no cascade, everything
	     lands and reveals in one flash + bloom + one big burst on the best card.
	   VFX are UI-only: the modal blur would smear world ParticleEmitters.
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
local RevealFX = require(script.Parent.RevealFX)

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
local ENTRY_STAGGER = 0.025 -- 10 cards land within ~0.5 s
local ENTRY_DURATION = 0.3
local SUSPENSE_ZOOM = 1.15
-- Spotlight "rarity tell" colour steps per rarity order (1 = Common .. 6 = Mythic)
local TELL_STEPS: { { Color3 } } = {
	{ Color3.fromRGB(200, 220, 255) },
	{ Color3.fromRGB(170, 210, 255), Color3.fromRGB(140, 230, 200) },
	{ Color3.fromRGB(120, 180, 255), Color3.fromRGB(80, 200, 255) },
	{ Color3.fromRGB(110, 170, 255), Color3.fromRGB(170, 110, 255), Color3.fromRGB(200, 120, 255) },
	{ Color3.fromRGB(110, 170, 255), Color3.fromRGB(170, 110, 255), Color3.fromRGB(255, 205, 110) },
	{ Color3.fromRGB(110, 170, 255), Color3.fromRGB(170, 110, 255), Color3.fromRGB(255, 205, 110), Color3.fromRGB(255, 120, 200) },
}
local HITSTOP = 0.07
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

-- Spotlight stage shared by the cards of the current reveal (set in play()).
type StageEnv = { canvas: Frame, canvasScale: UIScale, cards: { any }, skip: { skip: boolean }, multi: boolean }
local stageEnv: StageEnv? = nil
local spotlightBusy = false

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
-- Cinematic flip VFX (V4 polish): sky ray, stardust spiral, orbiting
-- constellation, living twinkles. All pure UI (the modal blur would smear
-- world-space ParticleEmitters), driven by RenderStepped and self-cleaning.
-- ============================================================================

-- Intense vertical aurora ray bursting from behind the card at the flip midpoint.
local function spawnSkyRay(parent: Instance, color: Color3, cardSize: Vector2, intense: boolean, z: number)
	local height = cardSize.Y * (if intense then 4.2 else 3)
	local width = cardSize.X * (if intense then 0.95 else 0.6)
	local holder: Frame = create("Frame", {
		Name = "SkyRay",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(math.floor(width * 0.2), math.floor(height)),
		ZIndex = z,
		Parent = parent,
	})
	-- Three aurora strands (rarity colour, teal, violet) + a white-hot core
	local strands = {
		{ color = color, x = 0.5, w = 1, t = if intense then 0.18 else 0.35 },
		{ color = AURORA_TEAL:Lerp(color, 0.35), x = 0.3, w = 0.55, t = 0.45 },
		{ color = AURORA_VIOLET:Lerp(color, 0.35), x = 0.7, w = 0.5, t = 0.5 },
		{ color = WHITE:Lerp(color, 0.25), x = 0.5, w = 0.22, t = if intense then 0.02 else 0.15 },
	}
	local parts = {}
	for i, s in strands do
		local f: Frame = create("Frame", {
			BackgroundColor3 = s.color,
			BackgroundTransparency = s.t,
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(s.x, 0.5),
			Size = UDim2.fromScale(s.w, 1),
			ZIndex = z + (if i == 4 then 1 else 0),
			Parent = holder,
		}, {
			UIUtil.corner(UDim.new(1, 0)),
			create("UIGradient", {
				Rotation = 90,
				Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 1),
					NumberSequenceKeypoint.new(0.3, 0.25),
					NumberSequenceKeypoint.new(0.55, 0),
					NumberSequenceKeypoint.new(0.8, 0.35),
					NumberSequenceKeypoint.new(1, 1),
				}),
			}),
		})
		table.insert(parts, f)
	end
	local grow = TweenInfo.new(0.16, Enum.EasingStyle.Quart, Enum.EasingDirection.Out)
	UIUtil.tween(holder, grow, { Size = UDim2.fromOffset(math.floor(width), math.floor(height)) })
	task.delay(0.16, function()
		if not holder.Parent then
			return
		end
		local fade = TweenInfo.new(if intense then 0.75 else 0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		UIUtil.tween(holder, fade, { Size = UDim2.fromOffset(math.floor(width * 0.35), math.floor(height * 1.1)) })
		for _, f in parts do
			UIUtil.tween(f, fade, { BackgroundTransparency = 1 })
		end
		task.delay(fade.Time + 0.05, function()
			if holder.Parent then
				holder:Destroy()
			end
		end)
	end)
end

-- Stardust spiral: motes and tiny stars spin outward on a tilted ellipse
-- (reads as a 3D vortex around the card), shrinking and fading.
local function spawnSpiralBurst(parent: Instance, color: Color3, count: number, cardSize: Vector2, z: number)
	local rng = Random.new()
	type Mote = { obj: GuiObject, a: number, w: number, r0: number, r1: number, life: number, born: number }
	local motes: { Mote } = {}
	local now = os.clock()
	for i = 1, count do
		local isStar = i % 4 == 0
		local tint = if i % 3 == 0 then WHITE elseif i % 3 == 1 then D.GoldBright else color
		local size = if isStar then rng:NextInteger(10, 16) else rng:NextInteger(3, 6)
		local obj: GuiObject
		if isStar then
			obj = Ornate.star(parent, size, tint, 0, z)
		else
			obj = create("Frame", {
				BackgroundColor3 = tint,
				BorderSizePixel = 0,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Size = UDim2.fromOffset(size, size),
				ZIndex = z,
				Parent = parent,
			}, { UIUtil.corner(UDim.new(1, 0)) })
		end
		obj.Position = UDim2.fromScale(0.5, 0.5)
		table.insert(motes, {
			obj = obj,
			a = rng:NextNumber(0, math.pi * 2),
			w = rng:NextNumber(5, 8) * (if i % 2 == 0 then 1 else 0.8),
			r0 = rng:NextNumber(4, 18),
			r1 = cardSize.X * rng:NextNumber(0.75, 1.35),
			life = rng:NextNumber(0.85, 1.35),
			born = now + rng:NextNumber(0, 0.12),
		})
	end
	local conn: RBXScriptConnection
	conn = RunService.RenderStepped:Connect(function()
		local t = os.clock()
		local alive = 0
		for _, m in motes do
			if m.obj.Parent then
				local p = math.clamp((t - m.born) / m.life, 0, 1)
				if p >= 1 then
					m.obj:Destroy()
				else
					alive += 1
					local ease = 1 - (1 - p) ^ 3
					local r = m.r0 + (m.r1 - m.r0) * ease
					local a = m.a + m.w * ease
					local x = math.cos(a) * r
					local y = math.sin(a) * r * 0.42 - x * 0.18 - p * 26 -- tilted plane, drifting up
					m.obj.Position = UDim2.new(0.5, x, 0.5, y)
					if m.obj:IsA("Frame") and m.obj.Name ~= "Star" then
						m.obj.BackgroundTransparency = p * p
					else
						m.obj.Rotation = a * 40
						local s = (1 - p) * 1.15
						m.obj.Size = UDim2.fromOffset(16 * s, 16 * s)
					end
				end
			end
		end
		if alive == 0 or aborted or not parent.Parent then
			conn:Disconnect()
			for _, m in motes do
				if m.obj.Parent then
					m.obj:Destroy()
				end
			end
		end
	end)
end

export type Orbit = { fadeTo: (alpha: number, seconds: number) -> (), destroy: () -> () }

-- Constellation micro-lights orbiting the card on a tilted 3D ring: gold
-- nodes joined by fine lines; nodes behind the card draw under it (zBack),
-- nodes in front draw over it (zFront).
local function makeConstellationOrbit(parent: Instance, color: Color3, cardSize: Vector2, zBack: number, zFront: number): Orbit
	local NODES = 7
	local rx = cardSize.X * 0.78
	local ry = cardSize.Y * 0.16
	local nodes: { Frame } = {}
	local lines: { Frame } = {}
	local alpha = 0
	local targetAlpha = 1
	local fadeSpeed = 4
	local phase = math.random() * math.pi * 2
	for i = 1, NODES do
		nodes[i] = create("Frame", {
			Name = "OrbitNode",
			BackgroundColor3 = if i % 3 == 0 then color else D.GoldBright,
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.fromOffset(6, 6),
			BackgroundTransparency = 1,
			ZIndex = zFront,
			Parent = parent,
		}, { UIUtil.corner(UDim.new(1, 0)) })
		lines[i] = create("Frame", {
			Name = "OrbitLine",
			BackgroundColor3 = D.GoldLight,
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.fromOffset(1, 1),
			BackgroundTransparency = 1,
			ZIndex = zFront,
			Parent = parent,
		})
	end
	local function point(i: number, t: number): (Vector2, number)
		local a = phase + t * 0.9 + (i / NODES) * math.pi * 2 + math.sin(i * 1.7) * 0.25
		local x = math.cos(a) * rx
		local depth = math.sin(a)
		local y = depth * ry - x * 0.22 + math.sin(i * 2.3) * 8 -- tilted ring + jitter
		return Vector2.new(x, y), depth
	end
	local conn: RBXScriptConnection
	conn = RunService.RenderStepped:Connect(function(dt)
		if aborted or not parent.Parent then
			conn:Disconnect()
			return
		end
		alpha += (targetAlpha - alpha) * math.clamp(dt * fadeSpeed, 0, 1)
		local t = os.clock()
		local pts: { Vector2 } = {}
		local depths: { number } = {}
		for i = 1, NODES do
			local p, d = point(i, t)
			pts[i], depths[i] = p, d
			local node = nodes[i]
			local s = 4 + (d + 1) * 2.5
			node.Size = UDim2.fromOffset(s, s)
			node.Position = UDim2.new(0.5, p.X, 0.5, p.Y)
			node.ZIndex = if d < 0 then zBack else zFront
			node.BackgroundTransparency = 1 - alpha * (0.55 + (d + 1) * 0.22)
		end
		for i = 1, NODES do
			local j = i % NODES + 1
			local a, b = pts[i], pts[j]
			local mid = (a + b) / 2
			local delta = b - a
			local line = lines[i]
			line.Position = UDim2.new(0.5, mid.X, 0.5, mid.Y)
			line.Size = UDim2.fromOffset(delta.Magnitude, 1)
			line.Rotation = math.deg(math.atan2(delta.Y, delta.X))
			line.ZIndex = if depths[i] + depths[j] < 0 then zBack else zFront
			line.BackgroundTransparency = 1 - alpha * 0.45
		end
	end)
	return {
		fadeTo = function(a: number, seconds: number)
			targetAlpha = a
			fadeSpeed = if seconds > 0 then 3 / seconds else 60
		end,
		destroy = function()
			conn:Disconnect()
			for _, f in nodes do
				f:Destroy()
			end
			for _, f in lines do
				f:Destroy()
			end
		end,
	}
end

-- Living card: tiny stars keep twinkling around the card's edge (Rare+).
local function startTwinkles(parent: Instance, color: Color3, cardSize: Vector2, z: number, interval: number)
	task.spawn(function()
		local rng = Random.new()
		while parent.Parent and not aborted do
			local side = rng:NextInteger(1, 4)
			local u = rng:NextNumber(-0.5, 0.5)
			local margin = 10
			local x = if side <= 2 then u * cardSize.X else (if side == 3 then -1 else 1) * (cardSize.X / 2 + margin)
			local y = if side <= 2 then (if side == 1 then -1 else 1) * (cardSize.Y / 2 + margin) else u * cardSize.Y
			local s = Ornate.star(parent, rng:NextInteger(8, 14), if rng:NextNumber() < 0.5 then color else D.GoldBright, 0, z)
			s.Position = UDim2.new(0.5, x, 0.5, y)
			s.Size = UDim2.fromOffset(1, 1)
			local size = rng:NextInteger(9, 15)
			UIUtil.tween(s, TweenInfo.new(0.35, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
				Size = UDim2.fromOffset(size, size),
				Rotation = 45,
			})
			task.delay(0.45, function()
				if s.Parent then
					UIUtil.tween(s, TweenInfo.new(0.45, Enum.EasingStyle.Sine, Enum.EasingDirection.In), {
						Size = UDim2.fromOffset(1, 1),
						Rotation = 90,
					}).Completed:Once(function()
						s:Destroy()
					end)
				end
			end)
			task.wait(interval * rng:NextNumber(0.7, 1.3))
		end
	end)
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

-- Gold corner filigree (reference cards): an L bracket along both edges,
-- a small inner hook, a diamond and a tiny glint in each corner.
local function cornerFiligree(parent: Instance, cardSize: Vector2, hero: boolean, color: Color3, z: number)
	local inset = if hero then 10 else 8
	local len = math.floor(cardSize.X * (if hero then 0.2 else 0.18))
	for _, c in { Vector2.new(0, 0), Vector2.new(1, 0), Vector2.new(0, 1), Vector2.new(1, 1) } do
		local sx = if c.X == 0 then 1 else -1
		local sy = if c.Y == 0 then 1 else -1
		local ox = if c.X == 0 then inset else -inset
		local oy = if c.Y == 0 then inset else -inset
		-- horizontal + vertical arms
		Ornate.line(parent, {
			AnchorPoint = Vector2.new(if sx > 0 then 0 else 1, 0.5),
			Position = UDim2.new(c.X, ox, c.Y, oy),
			Size = UDim2.fromOffset(len, 1),
			BackgroundColor3 = color,
			ZIndex = z,
		}, sx < 0, sx > 0)
		Ornate.line(parent, {
			AnchorPoint = Vector2.new(0.5, if sy > 0 then 0 else 1),
			Position = UDim2.new(c.X, ox, c.Y, oy),
			Size = UDim2.fromOffset(1, len),
			BackgroundColor3 = color,
			ZIndex = z,
		}, false, false)
		-- inner hook
		create("Frame", {
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(c.X, ox + sx * 9, c.Y, oy + sy * 9),
			Size = UDim2.fromOffset(12, 12),
			ZIndex = z,
			Parent = parent,
		}, {
			UIUtil.corner(UDim.new(1, 0)),
			create("UIStroke", { Color = color, Thickness = 1, Transparency = 0.35 }),
		})
		makeDiamond(parent, if hero then 7 else 5, UDim2.new(c.X, ox, c.Y, oy), color, z + 1, 0)
		local glint = RevealFX.image(parent, RevealFX.Textures.Sparkle, D.GoldLight, UDim2.fromOffset(if hero then 16 else 12, if hero then 16 else 12), UDim2.new(c.X, ox, c.Y, oy), z + 2, 0.15)
		glint.Name = "CornerGlint"
	end
	-- Top arch ornament
	for side = -1, 1, 2 do
		create("Frame", {
			BackgroundColor3 = color,
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, side * 9, 0, 5 + 3),
			Size = UDim2.fromOffset(16, 1),
			Rotation = side * 20,
			ZIndex = z,
			Parent = parent,
		})
	end
	makeDiamond(parent, if hero then 9 else 7, UDim2.new(0.5, 0, 0, 2), color, z + 1, 0)
end

-- Slow spin for decorative images while their card exists (shared loop).
local function spinWhileAlive(owner: GuiObject, items: { { obj: GuiObject, speed: number } })
	if Settings.reducedMotion() then
		return
	end
	RevealFX.run(function(_, t)
		if aborted or not owner.Parent then
			return false
		end
		if owner.Visible then
			for _, it in items do
				it.obj.Rotation = (t * it.speed) % 360
			end
		end
		return true
	end)
end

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

	-- Night nebula texture inside the card
	RevealFX.image(back, RevealFX.Textures.Cloud, Color3.fromRGB(96, 118, 210), UDim2.fromOffset(cardSize.X * 0.95, cardSize.X * 0.95), UDim2.fromScale(0.5, 0.45), z + 1, 0.8, 30)
	cornerFiligree(back, cardSize, hero, D.Gold, z + 3)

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

	-- Core glow + ornate sigil ring (both recoloured by the spotlight "rarity tell")
	local tellGlow = RevealFX.image(emblem, RevealFX.Textures.Glow, D.GoldLight, UDim2.fromScale(1.15, 1.15), UDim2.fromScale(0.5, 0.5), z + 1, 0.72)
	tellGlow.Name = "TellGlow"
	local tellRing = RevealFX.image(emblem, RevealFX.Textures.Ring, D.Gold, UDim2.fromScale(1.02, 1.02), UDim2.fromScale(0.5, 0.5), z + 1, 0.2)
	tellRing.Name = "TellRing"
	spinWhileAlive(back, { { obj = tellRing, speed = 6 } })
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

-- Banner ribbon (reference art): one clean band (no seams) with a gold
-- double border, folded swallow-tail flaps behind both ends, gold serif text,
-- a light "shimmer" that sweeps across, and Sparkle glints on the tips.
-- Children used by makeTarotCard's animation: "Shimmer", "RibbonTip".
local function wavyRibbon(parent: Instance, name: string, text: string, width: number, height: number, top: Color3, bottom: Color3, z: number, hero: boolean): Frame
	local ribbon: Frame = create("Frame", {
		Name = name,
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 1),
		Size = UDim2.fromOffset(width, height),
		Rotation = -3,
		ZIndex = z,
		Parent = parent,
	})
	local dark = bottom:Lerp(Color3.new(0, 0, 0), 0.4)
	-- Swallow-tail flaps (behind), with a V notch drawn by two angled halves
	for side = -1, 1, 2 do
		local flap: Frame = create("Frame", {
			Name = "Flap",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(if side < 0 then 0 else 1, side * height * 0.55, 0.5, height * 0.28),
			Size = UDim2.fromOffset(height * 1.3, height * 0.86),
			ZIndex = z,
			Parent = ribbon,
		})
		for half = -1, 1, 2 do
			create("Frame", {
				BackgroundColor3 = dark,
				BorderSizePixel = 0,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.new(0.5, 0, 0.5, half * height * 0.2),
				Size = UDim2.new(1, 0, 0.5, 0),
				Rotation = half * side * 12, -- the two halves splay -> V notch at the tip
				ZIndex = z,
				Parent = flap,
			}, {
				create("UIGradient", { Color = ColorSequence.new(bottom, dark), Rotation = if side < 0 then 180 else 0 }),
			})
		end
		-- fold shadow where the band meets the flap
		create("Frame", {
			Name = "Fold",
			BackgroundColor3 = dark:Lerp(Color3.new(0, 0, 0), 0.4),
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(if side < 0 then 0 else 1, side * 2, 1, -1),
			Size = UDim2.fromOffset(height * 0.42, height * 0.42),
			Rotation = 45,
			ZIndex = z,
			Parent = ribbon,
		})
	end
	-- Main band (CanvasGroup: clips the shimmer even though the ribbon is rotated)
	local band: CanvasGroup = create("CanvasGroup", {
		Name = "Band",
		BackgroundColor3 = WHITE,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		ZIndex = z + 1,
		Parent = ribbon,
	}, {
		UIUtil.corner(UDim.new(0, 3)),
		create("UIGradient", {
			Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, top:Lerp(WHITE, 0.25)),
				ColorSequenceKeypoint.new(0.45, top),
				ColorSequenceKeypoint.new(1, bottom),
			}),
			Rotation = 90,
		}),
	})
	-- Gold double border drawn on a frame above the band (not clipped)
	local border: Frame = create("Frame", {
		Name = "Border",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		ZIndex = z + 2,
		Parent = ribbon,
	}, { UIUtil.corner(UDim.new(0, 3)) })
	local stroke: UIStroke = create("UIStroke", { Color = WHITE, Thickness = 1.5, ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Parent = border })
	create("UIGradient", { Color = GOLD_RIBBON, Rotation = 0, Parent = stroke })
	create("Frame", {
		Name = "Inner",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(1, -6, 1, -6),
		ZIndex = z + 2,
		Parent = border,
	}, {
		UIUtil.corner(UDim.new(0, 2)),
		create("UIStroke", { Color = D.GoldLight, Thickness = 1, Transparency = 0.55 }),
	})
	-- Shimmer sweep (moved by makeTarotCard)
	create("Frame", {
		Name = "Shimmer",
		BackgroundColor3 = WHITE,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(-0.3, 0.5),
		Size = UDim2.new(0, height * 1.4, 2, 0),
		Rotation = 20,
		ZIndex = z + 2,
		Parent = band,
	}, {
		create("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.5, 0.45),
				NumberSequenceKeypoint.new(1, 1),
			}),
		}),
	})
	UIUtil.label({
		Name = "RibbonText",
		Text = text,
		FontFace = DS.Fonts.TitleBold,
		TextSize = if hero then 17 else 13,
		TextColor3 = Color3.fromRGB(255, 240, 196),
		TextStrokeColor3 = bottom:Lerp(Color3.new(0, 0, 0), 0.6),
		TextStrokeTransparency = 0.25,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		ZIndex = z + 3,
		Parent = ribbon,
	})
	for side = -1, 1, 2 do
		local tip = RevealFX.image(ribbon, RevealFX.Textures.Sparkle, WHITE, UDim2.fromOffset(16, 16), UDim2.new(if side < 0 then 0 else 1, 0, 0, 0), z + 4, 0)
		tip.Name = "RibbonTip"
	end
	return ribbon
end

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

	-- Nebula texture tinted by the rarity + gold filigree corners
	RevealFX.image(front, RevealFX.Textures.Cloud, rarityColor:Lerp(Color3.fromRGB(90, 110, 210), 0.5), UDim2.fromOffset(cardSize.X * 0.95, cardSize.X * 0.95), UDim2.fromScale(0.5, 0.42), z + 1, if order >= 4 then 0.7 else 0.82, -20)
	cornerFiligree(front, cardSize, hero, if order >= 4 then rarityGlow:Lerp(D.Gold, 0.5) else D.Gold, z + 4)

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

	-- Emblem behind the star (reference card): soft glow, slow rays (Epic+),
	-- ornate ring turning slowly, all in the rarity colour.
	local emblemPos = UDim2.new(0.5, 0, 0, vpY)
	RevealFX.image(front, RevealFX.Textures.Glow, rarityGlow, UDim2.fromOffset(vpSize * 1.55, vpSize * 1.55), emblemPos, z + 2, if order >= 4 then 0.3 else 0.5)
	local spinners = {}
	if order >= 4 then
		local rays = RevealFX.image(front, RevealFX.Textures.Rays, rarityColor:Lerp(WHITE, 0.3), UDim2.fromOffset(vpSize * 1.5, vpSize * 1.5), emblemPos, z + 2, 0.55)
		table.insert(spinners, { obj = rays, speed = -9 })
	end
	local ring = RevealFX.image(front, RevealFX.Textures.Ring, rarityColor:Lerp(D.Gold, 0.45), UDim2.fromOffset(vpSize * 1.12, vpSize * 1.12), emblemPos, z + 2, 0.08)
	table.insert(spinners, { obj = ring, speed = 7 })
	spinWhileAlive(front, spinners)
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

	-- Bottom status: wavy "Nouvelle aura !" banner (teal + gold), or a rarity
	-- banner for Rare+ duplicates, plus the duplicate refund line.
	local ribbonW = if hero then 300 else 192
	local ribbonH = if hero then 30 else 22
	if outcome.isNewAura then
		local ribbon = wavyRibbon(front, "NewAuraRibbon", "Nouvelle aura !", ribbonW, ribbonH,
			Color3.fromRGB(70, 214, 206), Color3.fromRGB(18, 110, 120), z + 7, hero)
		ribbon.Position = UDim2.new(0.5, 0, 1, if hero then -10 else -8)
	else
		local refund = outcome.duplicateRefundStardust
		local rarityCfg = Config.RaritiesById[outcome.rarity]
		if rarityCfg and orderOf(outcome) >= 3 then
			local ribbon = wavyRibbon(front, "RarityRibbon", rarityCfg.DisplayName .. " !", ribbonW * 0.86, ribbonH,
				rarityCfg.GlowColor:Lerp(WHITE, 0.15), rarityCfg.Color:Lerp(Color3.new(0, 0, 0), 0.35), z + 7, hero)
			ribbon.Position = UDim2.new(0.5, 0, 1, if hero then -36 else -30)
		end
		UIUtil.label({
			Name = "DuplicateLabel",
			Text = if refund > 0 then "Doublon • +" .. UIUtil.formatNumber(refund) else "Doublon",
			FontFace = DS.Fonts.BodyBold,
			TextSize = if hero then 14 else 12,
			TextColor3 = if refund > 0 then D.Secondary else D.Muted,
			TextXAlignment = Enum.TextXAlignment.Center,
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 1, if hero then -12 else -10),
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
	flip: (instant: boolean?, silent: boolean?, manual: boolean?) -> (),
	celebrate: () -> (),
	spotlight: () -> (),
	setDim: (alpha: number) -> (),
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

	-- Layer over the card for burst sprites, and a veil to dim it while
	-- another card is in the spotlight.
	local frontLayer: Frame = create("Frame", {
		Name = "FrontFX",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		ZIndex = baseZ + 15,
		Parent = root,
	})
	local dimVeil: Frame = create("Frame", {
		Name = "DimVeil",
		BackgroundColor3 = VEIL_BG,
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		ZIndex = baseZ + 30,
		Parent = root,
	}, { UIUtil.corner(UDim.new(0, if hero then 14 else 11)) })
	local miniStage: RevealFX.Stage = { back = behindLayer, front = frontLayer, size = cardSize, destroy = function() end }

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

	local radianceOn = false
	local function activatePersistentHalo()
		-- Rare+ / new aura: soft radiant glow + slow rays behind the card (textures)
		if isSpecial and not radianceOn then
			radianceOn = true
			local haloColor = if order >= 3 then rarityColor else D.Gold
			RevealFX.radiance(behindLayer, haloColor, cardSize.X * 0.62, baseZ - 3, if order >= 5 then 1 elseif order >= 4 then 0.6 else 0.3)
		end
		local _ = persistentHalo
	end

	local function playFlipAudio()
		Audio.PlayUI("GachaCardFlip", 0.92 + order * 0.07)
		-- Magic "boom" / celestial bells on the light flash, longer chord for Epic+
		Audio.PlayUI("GachaFlipImpact", 0.85 + order * 0.06)
		if order >= 4 then
			task.delay(0.08, function()
				Audio.PlayUI("GachaEpicChord", if order >= 6 then 0.9 elseif order >= 5 then 0.95 else 1)
			end)
		end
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

	local beamColorOf = if order >= 3 then rarityColor else D.Gold

	-- Orbiting constellation (created at flip start, kept softly for Rare+)
	local orbit: Orbit? = nil
	local function ensureOrbit(alpha: number)
		-- Grid cards no longer get the small frame orbit (too busy); the
		-- spotlight stage draws the textured orbit instead.
		if true then
			return
		end
		if not orbit then
			orbit = makeConstellationOrbit(root, beamColorOf, cardSize, baseZ - 1, baseZ + 16)
		end
		(orbit :: Orbit).fadeTo(alpha, 0.25)
	end
	local function settleOrbit()
		local o = orbit
		if not o then
			return
		end
		if isSpecial then
			o.fadeTo(0.55, 0.8)
		else
			o.fadeTo(0, 0.6)
			task.delay(1, function()
				if orbit == o then
					o.destroy()
					orbit = nil
				end
			end)
		end
	end

	-- Ribbon gently waves, its tip stars twinkle (Rare+ / new aura)
	local function animateRibbon()
		if reduced then
			return
		end
		local ribbon = cardFront:FindFirstChild("NewAuraRibbon") or cardFront:FindFirstChild("RarityRibbon")
		if not ribbon or not ribbon:IsA("GuiObject") then
			return
		end
		local tips = {}
		for _, child in ribbon:GetChildren() do
			if child.Name == "RibbonTip" and child:IsA("GuiObject") then
				table.insert(tips, child)
			end
		end
		local band = ribbon:FindFirstChild("Band")
		local shimmer = band and band:FindFirstChild("Shimmer") :: GuiObject?
		local base = ribbon.Position
		local baseRot = ribbon.Rotation
		local offset = layoutOrder * 0.37
		-- One shared loop (RevealFX.run) instead of a RenderStepped per card
		RevealFX.run(function(_, now)
			if aborted or not ribbon.Parent then
				return false
			end
			local t = now + offset
			ribbon.Rotation = baseRot + math.sin(t * 1.8) * 1.6
			ribbon.Position = base + UDim2.fromOffset(0, math.sin(t * 2.2) * 1.2)
			if shimmer then
				local k = (t % 2.6) / 2.6 -- sweep, then pause
				shimmer.Position = UDim2.fromScale(-0.3 + math.min(k * 1.6, 1) * 1.6, 0.5)
			end
			for i, tip in tips do
				local pulse = 0.6 + (math.sin(t * 4.5 + i * 2.2) + 1) * 0.35
				local size = (if hero then 20 else 15) * pulse
				tip.Size = UDim2.fromOffset(size, size)
				tip.Rotation = (t * 50 * (if i == 1 then 1 else -1)) % 360
			end
			return true
		end)
	end

	-- Small "impact" jolt on the card when the light bursts
	local function jolt(strength: number)
		if reduced then
			return
		end
		task.spawn(function()
			local rng = Random.new()
			for i = 1, 5 do
				if aborted or not root.Parent then
					return
				end
				local k = strength * (1 - (i - 1) / 5)
				motionHolder.Position = UDim2.new(0.5, rng:NextNumber(-k, k), 0.5, rng:NextNumber(-k, k))
				task.wait(0.025)
			end
			motionHolder.Position = UDim2.fromScale(0.5, 0.5)
		end)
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
		animateRibbon()
		if isSpecial and not reduced then
			RevealFX.twinkles(behindLayer, beamColorOf, cardSize, baseZ - 1, if hero then 0.14 else 0.3, function()
				return not aborted
			end)
		end

		if withEffects then
			if not silent then
				playFlipAudio()
			end
			if not reduced then
				-- Textured light burst on the card itself (flash, rays, gold puff, sparkles)
				RevealFX.burst(miniStage, beamColorOf, if silent then 0.15 elseif order >= 5 then 0.9 elseif isSpecial then 0.55 else 0.25)
				if not silent then
					jolt(if order >= 5 then 7 elseif isSpecial then 5 else 3)
					if order >= 5 then
						cameraShake(0.18, 0.22)
					end
				end
			end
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
		root.ZIndex = baseZ
		settleOrbit()
		onFlippedCallback()
	end

	local function flip(instant: boolean?, silent: boolean?, manual: boolean?)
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
		-- Draw over the neighbouring cards while zoomed
		root.ZIndex = baseZ + 20
		local dramatic = not reduced and (hero or isSpecial or manual == true)

		task.spawn(function()
			-- 0. Freeze + suspense zoom-in (1.15x) on the active card
			ensureOrbit(1)
			if dramatic then
				local zoom = trackTween(
					cardScale,
					TweenInfo.new(0.12, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
					{ Scale = SUSPENSE_ZOOM }
				)
				zoom.Completed:Wait()
				local hold = os.clock() + HITSTOP
				while os.clock() < hold do
					if state ~= "flipping" or aborted or not root.Parent then
						return
					end
					RunService.RenderStepped:Wait()
				end
			end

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
			local peakScale = if dramatic then SUSPENSE_ZOOM + 0.05 elseif isSpecial then 1.08 else 1.05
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
				root.ZIndex = baseZ
				settleOrbit()
				onFlippedCallback()
			end
		end)
	end

	local function setDim(alpha: number)
		UIUtil.tween(dimVeil, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			BackgroundTransparency = 1 - alpha,
		})
	end

	--[[
		Spotlight (reference "IDÉAL"): the card leaves its slot and floats big in
		the centre, tilted in 3D, under aurora curtains and a light pillar, with
		tilted orbital rings + constellation nodes and a golden comet spiral
		around it; suspense glow builds, 1.15x zoom + hit-stop, nervous flip,
		impact burst; it shows its face with radiant rays, then returns.
		Skippable at any time (Tout révéler / Space): finishes instantly.
	]]
	local function spotlight()
		local env = stageEnv
		if state ~= "idle" then
			return
		end
		if reduced or not env or spotlightBusy then
			flip(false, false, true)
			return
		end
		state = "flipping"
		spotlightBusy = true
		local skip = env.skip
		local function stop(): boolean
			return aborted or skip.skip or state ~= "flipping" or not root.Parent
		end

		root.ZIndex = baseZ + 40
		motionHolder.Visible = true
		for _, other in env.cards do
			if other.root ~= root then
				other.setDim(0.62)
			end
		end

		-- Geometry: from this slot to the stage centre (screen), and the scale
		-- that makes the card ~52 % of the screen height.
		local canvas = env.canvas
		local s = math.max(0.05, env.canvasScale.Scale)
		local factor = math.max(0.05, root.AbsoluteSize.X / cardSize.X)
		local cAbs, cSize = canvas.AbsolutePosition, canvas.AbsoluteSize
		local targetAbs = Vector2.new(cAbs.X + cSize.X * 0.5, cAbs.Y + cSize.Y * 0.47)
		local rootCenter = root.AbsolutePosition + root.AbsoluteSize / 2
		local off = (targetAbs - rootCenter) / factor
		local bigScale = math.clamp(cSize.Y * 0.52 / (cardSize.Y * factor), 1, 2.8)
		local onStage = cardSize * factor * bigScale / s
		local stage = RevealFX.stage(canvas, UDim2.fromOffset((targetAbs.X - cAbs.X) / s, (targetAbs.Y - cAbs.Y) / s), onStage, 64, 90)
		local intensity = if order >= 5 then 1.6 elseif order >= 4 then 1.3 elseif isSpecial then 1 else 0.7
		local color = beamColorOf

		local curtains = RevealFX.curtains(canvas, color, 63, order >= 4)
		curtains.fade(1, 0.5)
		local orbit = RevealFX.orbit(stage, color)
		local spiral = RevealFX.spiral(stage, color, intensity)
		local charge: RevealFX.Handle? = nil
		local converge: RevealFX.Handle? = nil
		local rad: RevealFX.Handle? = nil
		local tellGlow = cardBack:FindFirstChild("TellGlow", true) :: ImageLabel?
		local tellRing = cardBack:FindFirstChild("TellRing", true) :: ImageLabel?
		Audio.PlayUI("GachaCardWhoosh", 0.9)

		-- 1. Fly to centre, grow, tilt
		local flyInfo = TweenInfo.new(0.42, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
		trackTween(motionHolder, flyInfo, { Position = UDim2.new(0.5, off.X, 0.5, off.Y), Rotation = -9 })
		trackTween(cardScale, flyInfo, { Scale = bigScale })

		-- 2. Float with a 3D "rotateY" wobble while the glow charges
		local holdTime = if order >= 5 then 1.35 elseif isSpecial then 1.05 else 0.75
		local t0 = os.clock()
		local rng = Random.new()
		while not stop() and os.clock() - t0 < holdTime do
			local e = os.clock() - t0
			if e > 0.42 then
				if not charge then
					charge = RevealFX.charge(stage, color, holdTime - 0.42)
					converge = RevealFX.converge(stage, color, holdTime - 0.42)
					Audio.PlayUI("GachaBuild", 1 + order * 0.03)
				end
				-- Rarity "tell": the back's core + ring heat up in steps
				-- (blue -> violet -> gold for Legendary+)
				local k = math.clamp((e - 0.42) / math.max(0.1, holdTime - 0.42), 0, 1)
				local steps = TELL_STEPS[math.clamp(order, 1, #TELL_STEPS)]
				local stepF = k * #steps
				local si = math.clamp(math.floor(stepF) + 1, 1, #steps)
				local c = steps[si]
				if tellGlow then
					tellGlow.ImageColor3 = tellGlow.ImageColor3:Lerp(c, 0.12)
					tellGlow.ImageTransparency = 0.72 - k * 0.6
					tellGlow.Size = UDim2.fromScale(1.15 + k * 0.5, 1.15 + k * 0.5)
				end
				if tellRing then
					tellRing.ImageColor3 = tellRing.ImageColor3:Lerp(c, 0.12)
					tellRing.ImageTransparency = 0.2 - k * 0.2
				end
				flipHolder.Size = UDim2.fromScale(0.84 + math.sin((e - 0.42) * 3.4) * 0.12, 1)
				motionHolder.Rotation = -9 + math.sin(e * 2.3) * 4
				if e > holdTime - 0.24 then
					local k = if order >= 4 then 3 else 2
					motionHolder.Position = UDim2.new(0.5, off.X + rng:NextNumber(-k, k), 0.5, off.Y + rng:NextNumber(-k, k))
				end
			end
			RunService.RenderStepped:Wait()
		end

		if not stop() then
			-- 3. Freeze + 1.15x suspense zoom (hit-stop)
			motionHolder.Position = UDim2.new(0.5, off.X, 0.5, off.Y)
			local zoom = trackTween(cardScale, TweenInfo.new(0.12, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
				Scale = bigScale * SUSPENSE_ZOOM,
			})
			trackTween(motionHolder, TweenInfo.new(0.12), { Rotation = 0 })
			trackTween(flipHolder, TweenInfo.new(0.12), { Size = UDim2.fromScale(1, 1) })
			zoom.Completed:Wait()
			local hold = os.clock() + HITSTOP * 1.4
			while not stop() and os.clock() < hold do
				RunService.RenderStepped:Wait()
			end
		end

		if not stop() then
			-- 4. Nervous flip
			local fold = trackTween(flipHolder, TweenInfo.new(0.11, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
				Size = UDim2.fromScale(0.02, 1),
			})
			fold.Completed:Wait()
		end

		if not stop() then
			-- 5. Impact: burst on stage, curtains flare, sounds, jolt, shake
			swapToFront(false)
			RevealFX.burst(stage, color, intensity)
			RevealFX.shockwave(stage, color, intensity)
			if converge then
				converge.destroy()
				converge = nil
			end
			if order >= 4 then
				local tint: Frame = create("Frame", {
					Name = "ImpactTint",
					BackgroundColor3 = WHITE:Lerp(color, 0.6),
					BackgroundTransparency = 0.55,
					BorderSizePixel = 0,
					Size = UDim2.fromScale(1, 1),
					ZIndex = 89,
					Parent = canvas,
				})
				UIUtil.tween(tint, TweenInfo.new(0.4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { BackgroundTransparency = 1 })
				task.delay(0.45, function()
					tint:Destroy()
				end)
			end
			if charge then
				charge.fade(0, 0.35)
			end
			playFlipAudio()
			jolt(if order >= 5 then 10 elseif isSpecial then 7 else 4)
			if order >= 4 then
				cameraShake(0.22, 0.28)
			end
			spiral.fade(0.35, 0.8)
			trackTween(cardScale, TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				Scale = bigScale * 1.06,
			})
			local unfold = trackTween(flipHolder, TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				Size = UDim2.fromScale(1.06, 1.03),
			})
			unfold.Completed:Wait()
			if not stop() then
				local settle = TweenInfo.new(0.14, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
				trackTween(flipHolder, settle, { Size = UDim2.fromScale(1, 1) })
				trackTween(cardScale, settle, { Scale = bigScale })
				rad = RevealFX.radiance(stage.back, color, onStage.X * 0.7, stage.back.ZIndex, if order >= 5 then 1 else 0.5)
			end
			-- 6. Admire the face
			local admire = os.clock() + (if order >= 5 then 1.4 elseif isSpecial then 1 else 0.6)
			while not stop() and os.clock() < admire do
				RunService.RenderStepped:Wait()
			end
		end

		-- 7. Return to the slot and clean the stage
		local skipped = stop()
		if converge then
			converge.destroy()
			converge = nil
		end
		curtains.fade(0, if skipped then 0.15 else 0.45)
		orbit.fade(0, 0.3)
		spiral.fade(0, 0.3)
		if charge then
			charge.fade(0, 0.2)
		end
		local radNow = rad
		if radNow then
			radNow.fade(0, 0.35)
		end
		for _, other in env.cards do
			other.setDim(0)
		end
		task.delay(0.6, function()
			curtains.destroy()
			orbit.destroy()
			spiral.destroy()
			if charge then
				charge.destroy()
			end
			if radNow then
				radNow.destroy()
			end
			stage.destroy()
		end)

		if skipped then
			spotlightBusy = false
			if root.Parent and not aborted then
				finishInstant(true)
			end
			return
		end
		local back = TweenInfo.new(0.36, Enum.EasingStyle.Quint, Enum.EasingDirection.InOut)
		trackTween(motionHolder, back, { Position = UDim2.fromScale(0.5, 0.5), Rotation = 0 })
		local home = trackTween(cardScale, back, { Scale = restingScale })
		home.Completed:Wait()
		spotlightBusy = false
		if state == "flipping" then
			state = "flipped"
			root.ZIndex = baseZ
			onFlippedCallback()
		end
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
		if state == "idle" and not spotlightBusy then
			if (isSpecial or hero) and stageEnv and not reduced then
				task.spawn(spotlight)
			else
				flip(false, false, true)
			end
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
			if reduced or delaySec < 0 then
				motionHolder.Position = UDim2.fromScale(0.5, 0.5)
				motionHolder.Rotation = 0
				flipHolder.Size = UDim2.fromScale(1, 1)
				cardScale.Scale = if hovering then 1.04 else 1
				return
			end
			-- Face-down card flies in tilted, squeezed in perspective, then
			-- straightens; two fading ghost frames trail it (motion blur).
			local startPos = UDim2.new(0.5, -46, 0.5, 120)
			motionHolder.Position = startPos
			motionHolder.Rotation = -14
			cardScale.Scale = 0.7
			flipHolder.Size = UDim2.fromScale(0.62, 1)
			for g = 1, 2 do
				local ghost: Frame = create("Frame", {
					Name = "MotionGhost",
					BackgroundColor3 = CARD_TOP,
					BackgroundTransparency = if g == 1 then 0.55 else 0.75,
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = startPos,
					Size = UDim2.fromScale(0.62 * 0.7, 0.7),
					Rotation = -14,
					ZIndex = baseZ - 1,
					Parent = root,
				}, {
					UIUtil.corner(UDim.new(0, 11)),
					create("UIStroke", { Color = D.Gold, Thickness = 1, Transparency = if g == 1 then 0.5 else 0.7 }),
					create("UIGradient", {
						Rotation = 90,
						Transparency = NumberSequence.new(0, 0.6),
					}),
				})
				local lag = ENTRY_DURATION * (0.75 + g * 0.25)
				local ghostInfo = TweenInfo.new(lag, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
				UIUtil.tween(ghost, ghostInfo, {
					Position = UDim2.fromScale(0.5, 0.5),
					Size = UDim2.fromScale(1, 1),
					Rotation = 0,
					BackgroundTransparency = 1,
				})
				local stroke = ghost:FindFirstChildOfClass("UIStroke")
				if stroke then
					UIUtil.tween(stroke, ghostInfo, { Transparency = 1 })
				end
				task.delay(lag + 0.05, function()
					if ghost.Parent then
						ghost:Destroy()
					end
				end)
			end
			local info = TweenInfo.new(ENTRY_DURATION, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
			UIUtil.tween(motionHolder, info, { Position = UDim2.fromScale(0.5, 0.5), Rotation = 0 })
			UIUtil.tween(cardScale, info, { Scale = if hovering then 1.04 else 1 })
			UIUtil.tween(flipHolder, TweenInfo.new(ENTRY_DURATION * 0.9, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				Size = UDim2.fromScale(1, 1),
			})
		end
		if delaySec < 0 then
			runEntry()
		elseif delaySec == 0 then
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
		spotlight = spotlight,
		setDim = setDim,
		-- One big burst on this card (used by "Tout révéler" / skip)
		celebrate = function()
			if reduced then
				return
			end
			RevealFX.burst(miniStage, beamColorOf, 1.4)
			local env = stageEnv
			if env then
				local curtains = RevealFX.curtains(env.canvas, beamColorOf, 63, true)
				curtains.fade(1, 0.15)
				task.delay(0.5, function()
					curtains.fade(0, 0.8)
					task.delay(0.85, curtains.destroy)
				end)
			end
			jolt(8)
		end,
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
		stageEnv = nil
		spotlightBusy = false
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
		-- Warm glow behind the brand (reference art)
		local brandGlow = RevealFX.image(brandRow, RevealFX.Textures.Glow, D.GoldLight, UDim2.fromOffset(420, 120), UDim2.fromScale(0.5, 0.5), 76, 1)
		UIUtil.tween(brandGlow, TweenInfo.new(0.6), { ImageTransparency = 0.72 })
		local brandTitle = UIUtil.label({
			Name = "BrandTitle",
			Text = "ASTREIA",
			FontFace = DS.Fonts.TitleBold,
			TextSize = 40,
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
		local board: GuiObject? = nil
		spotlightBusy = false
		stageEnv = { canvas = canvas, canvasScale = canvasScale, cards = cards, skip = revealAllSkip, multi = multi }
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
			board = heroHolder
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

			board = grid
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
			local bestCard: TarotCard? = nil
			for _, card in cards do
				if not card.isFlipped() then
					if card.order > bestRemaining or bestCard == nil then
						bestRemaining = math.max(bestRemaining, card.order)
						bestCard = card
					end
					card.flip(true, true)
				end
			end
			-- One single burst of light for everything that was still hidden
			if bestRemaining > 0 then
				local flashColor = tierColor(bestRemaining)
				local flash: Frame = create("Frame", {
					Name = "RevealAllFlash",
					BackgroundColor3 = WHITE:Lerp(flashColor, 0.35),
					BackgroundTransparency = if reduced then 0.6 else 0.15,
					BorderSizePixel = 0,
					Size = UDim2.fromScale(1, 1),
					ZIndex = 97,
					Parent = gui,
				})
				UIUtil.tween(flash, TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { BackgroundTransparency = 1 })
				task.delay(0.55, function()
					if flash.Parent then
						flash:Destroy()
					end
				end)
				doBloomFlash(flashColor, if bestRemaining >= 5 then 0.9 else 0.6, 0.6)
				if bestCard then
					bestCard.celebrate()
				end
				local b = board
				if b and not reduced then
					local punch = b:FindFirstChild("RevealPunch") :: UIScale?
					if not punch then
						punch = create("UIScale", { Name = "RevealPunch", Parent = b })
					end
					local p = punch :: UIScale
					p.Scale = 1.06
					UIUtil.tween(p, TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 })
				end
				cameraShake(0.2, 0.25)
				Audio.PlayUI("GachaFlipImpact", 0.9)
				if bestRemaining >= 4 then
					Audio.PlayUI("GachaEpicChord", 1)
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

		-- Entry cascade: cards fly in face-down, tilted, 0.025 s apart (~0.5 s total).
		-- If the intro was skipped, skip the whole cascade: everything lands and
		-- reveals at once in a single burst.
		if introSkip.skip then
			for _, card in cards do
				card.enter(-1)
			end
			triggerRevealAll()
		else
			Audio.PlayUI("GachaCardWhoosh", 1)
			if multi then
				task.delay(0.14, function()
					Audio.PlayUI("GachaCardWhoosh", 1.15)
				end)
			end
			for i, card in cards do
				card.enter((i - 1) * ENTRY_STAGGER)
			end
		end
		local entryTotal = (totalCards - 1) * ENTRY_STAGGER + ENTRY_DURATION + 0.06
		pause(entryTotal, revealAllSkip)

		-- Reveal cascade: common cards flip quickly in place; Rare+ / new auras
		-- (and the single x1 card) get the full centre-stage spotlight.
		if not revealAllSkip.skip then
			for _, card in cards do
				if revealAllSkip.skip then
					break
				end
				while spotlightBusy and not revealAllSkip.skip do
					if aborted then
						error(ABORT, 0)
					end
					RunService.RenderStepped:Wait()
				end
				if not card.isFlippingOrFlipped() then
					if (card.isSpecial or not multi) and not reduced then
						card.spotlight()
						pause(0.12, revealAllSkip)
					else
						card.flip(false)
						pause(FLIP_STAGGER, revealAllSkip)
					end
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

		-- Ornate champagne-gold "Continuer" (reference art): pill + flourishes + glow
		local continueButton: Frame = create("Frame", {
			Name = "ContinueHolder",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 1, -22),
			Size = UDim2.fromOffset(300, 54),
			ZIndex = 83,
			Parent = canvas,
		})
		RevealFX.image(continueButton, RevealFX.Textures.Glow, D.GoldLight, UDim2.fromOffset(420, 150), UDim2.fromScale(0.5, 0.5), 83, 0.6)
		local continueBtn: TextButton = create("TextButton", {
			Name = "Continue",
			AutoButtonColor = false,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(250, 50),
			BackgroundColor3 = WHITE,
			FontFace = DS.Fonts.Title,
			Text = if autoContinue then "Continuer (auto)" else "Continuer",
			TextColor3 = Color3.fromRGB(58, 40, 24),
			TextSize = 22,
			ZIndex = 85,
			Parent = continueButton,
		}, {
			UIUtil.corner(UDim.new(1, 0)),
			create("UIGradient", {
				Color = ColorSequence.new({
					ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 246, 222)),
					ColorSequenceKeypoint.new(0.5, Color3.fromRGB(236, 214, 170)),
					ColorSequenceKeypoint.new(1, Color3.fromRGB(196, 160, 104)),
				}),
				Rotation = 90,
			}),
			create("UIStroke", { Color = D.Gold, Thickness = 2, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }),
		})
		-- Inner hairline + flourishes on both ends
		create("Frame", {
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.new(1, -10, 1, -10),
			ZIndex = 86,
			Parent = continueBtn,
		}, {
			UIUtil.corner(UDim.new(1, 0)),
			create("UIStroke", { Color = Color3.fromRGB(176, 132, 64), Thickness = 1, Transparency = 0.35 }),
		})
		for side = -1, 1, 2 do
			makeDiamond(continueButton, 12, UDim2.new(0.5, side * 132, 0.5, 0), D.Gold, 86)
			makeDiamond(continueButton, 6, UDim2.new(0.5, side * 146, 0.5, 0), D.GoldLight, 86)
			Ornate.line(continueButton, {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.new(0.5, side * 132, 0.5, -10),
				Size = UDim2.fromOffset(22, 1),
				Rotation = side * -25,
				ZIndex = 86,
			}, false, false)
			Ornate.line(continueButton, {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.new(0.5, side * 132, 0.5, 10),
				Size = UDim2.fromOffset(22, 1),
				Rotation = side * 25,
				ZIndex = 86,
			}, false, false)
		end
		local btnScale = create("UIScale", { Scale = 0.85, Parent = continueButton })
		UIUtil.tween(btnScale, Theme.Motion.Pop, { Scale = 1 })
		UIUtil.bindButton(continueBtn, function()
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
