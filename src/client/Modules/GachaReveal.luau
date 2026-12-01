--!strict
--[[
	ASTREIA - Gacha reveal sequence "Pluie de Voeux"

		GachaReveal.play(rollData, options?)   -- yields until the player closes it

	1. Camera tilts up to the sky (Scriptable), screen darkens a little, the
	   world labels and the HUD hide (PlayerGui attribute "AstreiaWorldLabelsHidden")
	   and toasts / server banners wait (PlayerGui attribute "AstreiaRevealActive").
	2. One wish star per result and 4 decoys cross the sky, 150 studs ahead.
	   Their colour climbs tier by tier (white -> green -> blue -> purple ->
	   gold -> pink) and each wish star stops at its own rarity. Epic: decoys
	   sucked into its trail; Legendary: constellation circle + rays; Mythic:
	   pink/cyan spiral + tremble. Epic+ sometimes fake a blue dive first.
	3. The best star plunges into the camera: flash, FOV kick, card.
	4. Cards: one ornate hero card (x1) or 5x2 cards flipping quickly (x10).
	5. Summary + "Continuer". Camera, labels, focus and every 3D object are
	   restored / destroyed on every exit (end, error, respawn, screen taken).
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
local O = Ornate.Colors

local localPlayer = Players.LocalPlayer

local CAMERA_TILT_DEGREES = 28
local RING_SIZE = 64
local HERO_CARD = Vector2.new(300, 400)
local SMALL_CARD = Vector2.new(176, 232)
-- x10 grid: free band between the top edge and the summary + button.
local GRID_TOP_MARGIN = 28
local GRID_BOTTOM_RESERVE = 140
-- The sky already announced every rarity, so x10 cards flip fast.
local FLIP_STAGGER = 0.1

local LABELS_HIDDEN_ATTRIBUTE = "AstreiaWorldLabelsHidden"
-- True for the whole sequence: Toast and HUDEffects hold their messages until it ends.
local REVEAL_ATTRIBUTE = "AstreiaRevealActive"
local SKY_DISTANCE = 150
local FIRST_TIER_DELAY = 0.3
local PLUNGE_TIME = 0.45
local PLUNGE_STAGGER = 0.3
local AUTO_CHARGE_MAX = 1.2
-- Beat after the best colour, by rarity order: short hold (Common..Rare), decoys
-- sucked in (Epic), constellation circle (Legendary), pink spiral (Mythic).
local FINAL_BEAT = { 0.1, 0.1, 0.1, 0.3, 1.0, 1.6 }
-- Decoy paths in half-screen units: start x, start y, end x, end y, seconds, delay.
local DECOY_PATHS = {
	{ -1.15, 0.58, 1.2, 0.46, 2.8, 0.05 },
	{ -1.3, 0.08, 1.2, -0.04, 3.2, 0.15 },
	{ -1.1, 0.74, 1.2, 0.62, 2.6, 0.3 },
	{ -1.35, -0.16, 1.2, -0.26, 3.4, 0.4 },
}
local WHITE = Color3.new(1, 1, 1)
local CYAN = Color3.fromRGB(120, 232, 255)
local DECOY_COLOR = Color3.fromRGB(214, 224, 255)
local SPARKLE_TEXTURE = "rbxasset://textures/particles/sparkles_main.dds"
local GOLD_RIBBON = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 236, 170)),
	ColorSequenceKeypoint.new(0.5, Color3.fromRGB(240, 200, 110)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(200, 150, 70)),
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
	-- A Celestial mutation deserves the big treatment too.
	if outcome.mutationId == "Celestial" then
		order = math.max(order, 5)
	end
	return math.clamp(order, 1, #Config.Rarities)
end

-- Set when the sequence must stop at once (respawn, screen taken over).
local ABORT = {}
local aborted = false

local function pause(seconds: number, skipFlag: { skip: boolean }?)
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

-- Seconds between two colour steps of a wish star.
local function stepTime(tier: number): number
	return if tier <= 3 then 0.25 else 0.4
end

-- The wish star stays white for Common, then takes the rarity colour.
local function tierColor(tier: number): Color3
	return if tier <= 1 then WHITE else Config.Rarities[math.clamp(tier, 1, #Config.Rarities)].Color
end

local function cameraShake(intensity: number, duration: number)
	if Settings.reducedMotion() then
		return
	end
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	local character = localPlayer.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local base = camera.CFrame
	task.spawn(function()
		local elapsed = 0
		while elapsed < duration do
			local dt = RunService.RenderStepped:Wait()
			elapsed += dt
			local falloff = math.max(0, 1 - elapsed / duration)
			local offset = Vector3.new(math.random() - 0.5, math.random() - 0.5, 0) * intensity * falloff
			if camera.CameraType == Enum.CameraType.Scriptable then
				-- Offset from a fixed base so the shake never drifts.
				camera.CFrame = base * CFrame.new(offset * 0.4)
			elseif humanoid then
				humanoid.CameraOffset = offset
			end
		end
		if camera.CameraType == Enum.CameraType.Scriptable then
			camera.CFrame = base
		end
		if humanoid then
			humanoid.CameraOffset = Vector3.zero
		end
	end)
end

-- Frames of an Ornate.star that take its colour (the 45 degree core stays white).
local function paintableFrames(star: Frame): { Frame }
	local frames: { Frame } = {}
	for _, d in star:GetDescendants() do
		if d:IsA("Frame") and d.Rotation ~= 45 then
			table.insert(frames, d)
		end
	end
	return frames
end

-- Light rays (full-length bars through the centre), hollow in the middle so
-- whatever sits there stays visible.
local function makeRays(parent: Instance, color: Color3, bars: number, length: number, transparency: number, z: number): Frame
	local rays: Frame = create("Frame", {
		Name = "Rays",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(10, 10),
		ZIndex = z,
		Parent = parent,
	})
	for i = 0, bars - 1 do
		create("Frame", {
			BackgroundColor3 = color,
			BackgroundTransparency = transparency,
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(if i % 2 == 0 then 22 else 10, length),
			Rotation = i * 180 / bars,
			ZIndex = z,
			Parent = rays,
		}, {
			create("UIGradient", {
				Rotation = 90,
				Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 1),
					NumberSequenceKeypoint.new(0.3, 0.2),
					NumberSequenceKeypoint.new(0.45, 0.85),
					NumberSequenceKeypoint.new(0.55, 0.85),
					NumberSequenceKeypoint.new(0.7, 0.2),
					NumberSequenceKeypoint.new(1, 1),
				}),
			}),
		})
	end
	return rays
end

-- Light streaks behind a card: thin, one-sided, varied lengths, each fading to
-- nothing at both ends (the inner end hides behind the card anyway).
local function makeStreaks(
	parent: Instance,
	color: Color3,
	count: number,
	minLength: number,
	maxLength: number,
	transparency: number,
	z: number
): Frame
	local rays: Frame = create("Frame", {
		Name = "Rays",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(2, 2),
		ZIndex = z,
		Parent = parent,
	})
	local function fade(t: number): NumberSequence
		return NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.5, t),
			NumberSequenceKeypoint.new(1, 1),
		})
	end
	local coreFade = fade(transparency)
	local haloFade = fade(1 - (1 - transparency) * 0.35)
	local rng = Random.new()
	for i = 1, count do
		-- A rotated 2x2 arm: its bars grow outward from the centre.
		local arm: Frame = create("Frame", {
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(2, 2),
			Rotation = (i - 1) * 360 / count + rng:NextNumber(-9, 9),
			ZIndex = z,
			Parent = rays,
		})
		local length = rng:NextNumber(minLength, maxLength)
		for _, width in { 9, 2 } do
			create("Frame", {
				BackgroundColor3 = color,
				BorderSizePixel = 0,
				AnchorPoint = Vector2.new(0.5, 1),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromOffset(width, length),
				ZIndex = z,
				Parent = arm,
			}, {
				UIUtil.corner(UDim.new(1, 0)),
				create("UIGradient", { Rotation = 90, Transparency = if width > 2 then haloFade else coreFade }),
			})
		end
	end
	return rays
end

-- Smooth radial glow: many concentric circles at very low opacity, denser
-- toward the centre, so no circle edge reads as a band. `core` tints the middle.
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
		local t = (i - 1) / math.max(1, steps - 1) -- 0 outer .. 1 inner
		local scale = 1 - t * 0.9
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

-- Largest text size (max down to min, step 2) whose wrapped text fits the box.
local function fitTextSize(text: string, font: Enum.Font, max: number, min: number, width: number, height: number): number
	local size = max
	while size > min and TextService:GetTextSize(text, size, font, Vector2.new(width, 1000)).Y > height do
		size -= 2
	end
	return size
end

-- World sounds do not go through Audio.PlayUI; a local Sound under a ScreenGui plays in 2D.
local function playSkySound(parent: Instance, key: string, volume: number)
	local id = (SoundIds.World :: any)[key]
	if type(id) ~= "string" or id == "" then
		return
	end
	local sound: Sound = create("Sound", { SoundId = id, Volume = volume, Parent = parent })
	sound:Play()
end

-- ============================================================================
-- Sky stars (3D)
-- ============================================================================

type SkyStar = {
	part: Part,
	glow: BillboardGui,
	glowSize: number,
	trail: Trail,
	top: Attachment,
	bottom: Attachment,
	emitter: ParticleEmitter?,
	paint: { Frame },
	order: number,
	tween: Tween?,
}

local function makeSkyStar(
	folder: Folder,
	rotation: CFrame,
	position: Vector3,
	size: number,
	glowSize: number,
	trailLifetime: number,
	order: number,
	sparkleSize: number?
): SkyStar
	local part: Part = create("Part", {
		Name = "WishStar",
		Shape = Enum.PartType.Ball,
		Material = Enum.Material.Neon,
		Color = WHITE,
		Size = Vector3.one * size,
		Anchored = true,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		CastShadow = false,
		-- Local Y = camera up, so the trail width is across the flight path.
		CFrame = rotation + position,
		Parent = folder,
	})
	local top: Attachment = create("Attachment", { Position = Vector3.new(0, size * 0.3, 0), Parent = part })
	local bottom: Attachment = create("Attachment", { Position = Vector3.new(0, -size * 0.3, 0), Parent = part })
	local trail: Trail = create("Trail", {
		Attachment0 = top,
		Attachment1 = bottom,
		Lifetime = trailLifetime,
		FaceCamera = true,
		LightEmission = 1,
		LightInfluence = 0,
		Color = ColorSequence.new(WHITE),
		Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) }),
		WidthScale = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(1, 0.15) }),
		Parent = part,
	})
	-- Four-point sparkle glow, sized in studs so it grows as the star dives in.
	local glow: BillboardGui = create("BillboardGui", {
		Name = "Glow",
		Adornee = part,
		Size = UDim2.fromScale(glowSize, glowSize),
		LightInfluence = 0,
		Brightness = 1.6,
		Parent = part,
	})
	local sparkle = Ornate.star(glow, 10, WHITE)
	sparkle.Position = UDim2.fromScale(0.5, 0.5)
	sparkle.Size = UDim2.fromScale(1, 1)

	local emitter: ParticleEmitter? = nil
	if sparkleSize then
		emitter = create("ParticleEmitter", {
			Texture = SPARKLE_TEXTURE,
			Rate = 0,
			LightEmission = 1,
			LightInfluence = 0,
			Lifetime = NumberRange.new(0.35, 0.55),
			Speed = NumberRange.new(8, 16),
			SpreadAngle = Vector2.new(180, 180),
			Drag = 4,
			Size = NumberSequence.new(sparkleSize, 0),
			Transparency = NumberSequence.new(0, 1),
			Color = ColorSequence.new(WHITE),
			Parent = part,
		})
	end

	return {
		part = part,
		glow = glow,
		glowSize = glowSize,
		trail = trail,
		top = top,
		bottom = bottom,
		emitter = emitter,
		paint = paintableFrames(sparkle),
		order = order,
		tween = nil,
	}
end

local function paintStar(star: SkyStar, color: Color3)
	star.part.Color = color
	star.trail.Color = ColorSequence.new(WHITE:Lerp(color, 0.6), color)
	for _, frame in star.paint do
		frame.BackgroundColor3 = color
	end
	local emitter = star.emitter
	if emitter then
		emitter.Color = ColorSequence.new(color)
	end
end

-- Each tier makes the trail wider and the glow bigger.
local function widenStar(star: SkyStar, tier: number, size: number)
	local half = size * (0.5 + tier * 0.25)
	star.top.Position = Vector3.new(0, half, 0)
	star.bottom.Position = Vector3.new(0, -half, 0)
	local glow = star.glowSize * (1 + tier * 0.12)
	star.glow.Size = UDim2.fromScale(glow, glow)
end

local function stopStar(star: SkyStar)
	local tween = star.tween
	if tween then
		tween:Cancel()
		star.tween = nil
	end
end

local function fadeStar(star: SkyStar, delay: number)
	stopStar(star)
	local info = TweenInfo.new(0.6, Enum.EasingStyle.Sine, Enum.EasingDirection.Out, 0, false, delay)
	UIUtil.tween(star.part, info, { Transparency = 1 })
	UIUtil.tween(star.glow, info, { Size = UDim2.fromScale(0, 0) })
end

-- ============================================================================
-- Card
-- ============================================================================

type Card = {
	frame: Frame,
	flip: (instant: boolean?) -> (),
	flipped: boolean,
	order: number,
}

-- Hero card front, in the ornate style of the Boutique Celeste / Connexion
-- Quotidienne windows: gold filigree, serif title in the rarity colour.
local function buildHeroFront(face: Frame, outcome: Types.GachaRollOutcome)
	local star = Config.StarsById[outcome.starId]
	local rarity = rarityOf(outcome)
	local mutation = outcome.mutationId and Config.MutationsById[outcome.mutationId]
	if not star then
		return
	end
	local color = if rarity then rarity.Color else Colors.Stroke
	local glowColor = if rarity then rarity.GlowColor else Colors.Ink
	local z = 70

	-- Gold filigree: inner hairline and corner stars.
	create("Frame", {
		Name = "InnerBorder",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(1, -16, 1, -16),
		ZIndex = z,
		Parent = face,
	}, {
		UIUtil.corner(UDim.new(0, 11)),
		create("UIStroke", { Color = O.GoldDeep, Thickness = 1, Transparency = 0.2 }),
	})
	for _, p in { Vector2.new(0, 0), Vector2.new(1, 0), Vector2.new(0, 1), Vector2.new(1, 1) } do
		local corner = Ornate.star(face, 20, O.GoldBright, 0, z + 1)
		corner.Position = UDim2.new(p.X, if p.X == 0 then 12 else -12, p.Y, if p.Y == 0 then 12 else -12)
		local s2 = Ornate.star(face, 8, O.Gold, 45, z + 1)
		s2.Position = UDim2.new(p.X, if p.X == 0 then 28 else -28, p.Y, if p.Y == 0 then 8 else -8)
		local s3 = Ornate.star(face, 8, O.Gold, 45, z + 1)
		s3.Position = UDim2.new(p.X, if p.X == 0 then 8 else -8, p.Y, if p.Y == 0 then 28 else -28)
	end

	-- The real 3D star (with its mutation).
	local orb = Widgets.starPortrait(face, star, 124, { z = z, mutationId = outcome.mutationId })
	orb.Position = UDim2.new(0.5, 0, 0, 88)

	-- The aura's name is the hero: largest text, serif, in the rarity colour.
	local titleWidth = HERO_CARD.X - 44
	local title = UIUtil.label({
		Text = star.DisplayName,
		FontFace = Ornate.Fonts.Title,
		TextSize = fitTextSize(star.DisplayName, Enum.Font.Antique, 36, 24, titleWidth, 84),
		TextWrapped = true,
		TextColor3 = WHITE,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 156),
		Size = UDim2.fromOffset(titleWidth, 84),
		ZIndex = z + 4,
		Parent = face,
	})
	create("UIGradient", { Color = ColorSequence.new(glowColor, color), Rotation = 90, Parent = title })
	create("UIStroke", {
		Color = O.NightDeep,
		Thickness = 2,
		Transparency = 0.35,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual,
		Parent = title,
	})

	-- Flourish under the title: gold lines and a gem in the rarity colour.
	local flourishY = 250
	Ornate.line(face, {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(0.5, -12, 0, flourishY),
		Size = UDim2.new(0.32, 0, 0, 1),
		ZIndex = z + 4,
	}, true, false)
	Ornate.line(face, {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0.5, 12, 0, flourishY),
		Size = UDim2.new(0.32, 0, 0, 1),
		ZIndex = z + 4,
	}, false, true)
	local gem = Ornate.star(face, 18, color, 0, z + 5)
	gem.Position = UDim2.new(0.5, 0, 0, flourishY)

	local chips: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 260),
		Size = UDim2.new(1, 0, 0, 30),
		ZIndex = z + 4,
		Parent = face,
	}, {
		create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	if rarity then
		create("TextLabel", {
			Name = "RarityPill",
			BackgroundColor3 = color,
			BackgroundTransparency = 0.72,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 30),
			FontFace = Ornate.Fonts.SerifBold,
			Text = rarity.DisplayName,
			TextColor3 = rarity.GlowColor,
			TextSize = 16,
			LayoutOrder = 1,
			ZIndex = z + 5,
			Parent = chips,
		}, {
			UIUtil.corner(UDim.new(1, 0)),
			UIUtil.padding(0, 16),
			create("UIStroke", { Color = color, Thickness = 1.5, Transparency = 0.1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }),
		})
	end
	if mutation then
		local chip = Widgets.chip(chips, mutation.DisplayName, mutation.Color, 2, z + 5)
		chip.Size = UDim2.fromOffset(0, 26)
		chip.TextSize = 14
	end

	UIUtil.label({
		Text = star.Description,
		TextSize = 16,
		TextColor3 = Colors.InkSoft,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextYAlignment = Enum.TextYAlignment.Top,
		Position = UDim2.fromOffset(22, 300),
		Size = UDim2.new(1, -44, 0, 58),
		ZIndex = z + 4,
		Parent = face,
	})

	-- Bottom row: duplicate refund and/or pity tag.
	local footerRow: Frame = create("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 0, 1, -14),
		Size = UDim2.new(1, 0, 0, 24),
		ZIndex = z + 4,
		Parent = face,
	}, {
		create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	if outcome.triggeredPity or outcome.triggeredHardPity then
		Widgets.chip(footerRow, if outcome.triggeredHardPity then "Garantie légendaire" else "Garantie", Colors.Luck, 1, z + 5)
	end
	if not outcome.isNewAura then
		local refund = outcome.duplicateRefundStardust
		UIUtil.label({
			Text = if refund > 0 then "Doublon • +" .. UIUtil.formatNumber(refund) else "Doublon",
			FontFace = Theme.Fonts.BodyBold,
			TextSize = 15,
			TextColor3 = if refund > 0 then Colors.InkSoft else Colors.InkMuted,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 24),
			LayoutOrder = 2,
			ZIndex = z + 5,
			Parent = footerRow,
		})
	else
		-- "Nouvelle aura !" as a small gold ribbon across the top edge.
		local ribbon: Frame = create("Frame", {
			Name = "NewRibbon",
			BackgroundColor3 = WHITE,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0),
			Size = UDim2.fromOffset(156, 28),
			ZIndex = z + 8,
			Parent = face,
		}, {
			UIUtil.corner(UDim.new(0, 5)),
			create("UIGradient", { Color = GOLD_RIBBON, Rotation = 90 }),
			create("UIStroke", {
				Color = Color3.fromRGB(255, 240, 190),
				Thickness = 1.2,
				Transparency = 0.2,
				ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			}),
		})
		UIUtil.label({
			Text = "Nouvelle aura !",
			FontFace = Ornate.Fonts.SerifBold,
			TextSize = 15,
			TextColor3 = Color3.fromRGB(58, 36, 18),
			TextXAlignment = Enum.TextXAlignment.Center,
			Size = UDim2.fromScale(1, 1),
			ZIndex = z + 9,
			Parent = ribbon,
		})
		-- Folded tails peeking out under both ends.
		for side = -1, 1, 2 do
			create("Frame", {
				BackgroundColor3 = O.GoldDeep,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.new(0.5, side * 76, 0, 7),
				Size = UDim2.fromOffset(16, 16),
				Rotation = 45,
				ZIndex = z + 7,
				Parent = face,
			})
		end
	end
end

local function buildFront(face: Frame, outcome: Types.GachaRollOutcome, hero: boolean)
	if hero then
		buildHeroFront(face, outcome)
		return
	end
	local star = Config.StarsById[outcome.starId]
	local rarity = rarityOf(outcome)
	local mutation = outcome.mutationId and Config.MutationsById[outcome.mutationId]
	if not star then
		return
	end
	local z = 70
	local color = if rarity then rarity.Color else Colors.Stroke
	local glowColor = if rarity then rarity.GlowColor else Colors.Ink

	-- The hero card's ornate language, simplified: gold hairline and corner stars.
	create("Frame", {
		Name = "InnerBorder",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(1, -12, 1, -12),
		ZIndex = z,
		Parent = face,
	}, {
		UIUtil.corner(UDim.new(0, 9)),
		create("UIStroke", { Color = O.GoldDeep, Thickness = 1, Transparency = 0.35 }),
	})
	for _, p in { Vector2.new(0, 0), Vector2.new(1, 0), Vector2.new(0, 1), Vector2.new(1, 1) } do
		local corner = Ornate.star(face, 12, O.GoldBright, 0, z + 1)
		corner.Position = UDim2.new(p.X, if p.X == 0 then 9 else -9, p.Y, if p.Y == 0 then 9 else -9)
	end

	local orb = Widgets.starOrb(face, star, 72, { z = z })
	orb.Position = UDim2.new(0.5, 0, 0, 54)

	local nameWidth = SMALL_CARD.X - 20
	local name = UIUtil.label({
		Text = star.DisplayName,
		FontFace = Ornate.Fonts.Title,
		TextSize = fitTextSize(star.DisplayName, Enum.Font.Antique, 24, 16, nameWidth, 52),
		TextWrapped = true,
		TextColor3 = WHITE,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 96),
		Size = UDim2.fromOffset(nameWidth, 52),
		ZIndex = z + 4,
		Parent = face,
	})
	create("UIGradient", { Color = ColorSequence.new(glowColor, color), Rotation = 90, Parent = name })
	create("UIStroke", {
		Color = O.NightDeep,
		Thickness = 1.5,
		Transparency = 0.35,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual,
		Parent = name,
	})

	Ornate.line(face, {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(0.5, -9, 0, 156),
		Size = UDim2.new(0.26, 0, 0, 1),
		ZIndex = z + 4,
	}, true, false)
	Ornate.line(face, {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0.5, 9, 0, 156),
		Size = UDim2.new(0.26, 0, 0, 1),
		ZIndex = z + 4,
	}, false, true)
	local gem = Ornate.star(face, 11, color, 0, z + 5)
	gem.Position = UDim2.new(0.5, 0, 0, 156)

	local chips: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 164),
		Size = UDim2.new(1, 0, 0, 22),
		ZIndex = z + 4,
		Parent = face,
	}, {
		create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 4),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	if rarity then
		create("TextLabel", {
			Name = "RarityPill",
			BackgroundColor3 = color,
			BackgroundTransparency = 0.72,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 22),
			FontFace = Ornate.Fonts.SerifBold,
			Text = rarity.DisplayName,
			TextColor3 = rarity.GlowColor,
			TextSize = 13,
			LayoutOrder = 1,
			ZIndex = z + 5,
			Parent = chips,
		}, {
			UIUtil.corner(UDim.new(1, 0)),
			UIUtil.padding(0, 8),
			create("UIStroke", { Color = color, Thickness = 1.2, Transparency = 0.1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }),
		})
	end
	if mutation then
		Widgets.chip(chips, mutation.DisplayName, mutation.Color, 2, z + 5)
	end

	if outcome.isNewAura then
		-- Small gold tag: the mini version of the hero card's ribbon.
		local tag: Frame = create("Frame", {
			Name = "NewTag",
			BackgroundColor3 = WHITE,
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 1, -12),
			Size = UDim2.fromOffset(132, 22),
			ZIndex = z + 6,
			Parent = face,
		}, {
			UIUtil.corner(UDim.new(0, 4)),
			create("UIGradient", { Color = GOLD_RIBBON, Rotation = 90 }),
			create("UIStroke", {
				Color = Color3.fromRGB(255, 240, 190),
				Thickness = 1,
				Transparency = 0.25,
				ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			}),
		})
		UIUtil.label({
			Text = "Nouvelle aura !",
			FontFace = Ornate.Fonts.SerifBold,
			TextSize = 13,
			TextColor3 = Color3.fromRGB(58, 36, 18),
			TextXAlignment = Enum.TextXAlignment.Center,
			Size = UDim2.fromScale(1, 1),
			ZIndex = z + 7,
			Parent = tag,
		})
	else
		local refund = outcome.duplicateRefundStardust
		UIUtil.label({
			Text = if refund > 0 then "Doublon • +" .. UIUtil.formatNumber(refund) else "Doublon",
			FontFace = Theme.Fonts.BodyBold,
			TextSize = 14,
			TextColor3 = if refund > 0 then Colors.InkSoft else Colors.InkMuted,
			TextXAlignment = Enum.TextXAlignment.Center,
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.new(0, 0, 1, -12),
			Size = UDim2.new(1, 0, 0, 22),
			ZIndex = z + 4,
			Parent = face,
		})
	end

	if outcome.triggeredPity or outcome.triggeredHardPity then
		-- Straddles the top edge, on opaque night glass so the border does not show through.
		local tag = Widgets.chip(face, if outcome.triggeredHardPity then "Garantie légendaire" else "Garantie", Colors.Luck, 0, z + 8)
		tag.AnchorPoint = Vector2.new(0.5, 0.5)
		tag.Position = UDim2.fromScale(0.5, 0)
		tag.BackgroundColor3 = O.NightDeep
		tag.BackgroundTransparency = 0.05
	end
end

local function makeCard(parent: Instance, outcome: Types.GachaRollOutcome, hero: boolean, position: UDim2, layoutOrder: number): Card
	local size = if hero then HERO_CARD else SMALL_CARD
	local rarity = rarityOf(outcome)
	local order = orderOf(outcome)
	local accent = if rarity then rarity.Color else Colors.Stroke

	local frame: Frame = create("Frame", {
		Name = "Card" .. layoutOrder,
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = position,
		Size = UDim2.fromOffset(size.X, size.Y),
		LayoutOrder = layoutOrder,
		ZIndex = 66,
		Parent = parent,
	})
	-- Inner frame is what flips (Size.X tween), so the layout cell never moves.
	local inner: Frame = create("Frame", {
		Name = "Inner",
		BackgroundColor3 = Color3.new(1, 1, 1),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		ZIndex = 67,
		Parent = frame,
	}, { UIUtil.corner(UDim.new(0, if hero then 18 else 14)) })
	local stroke: UIStroke = create("UIStroke", {
		Color = Colors.StrokeSoft,
		Thickness = Theme.STROKE,
		Transparency = 0.2,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = inner,
	})
	local gradient: UIGradient = create("UIGradient", {
		Color = ColorSequence.new(Color3.fromRGB(46, 34, 86), Color3.fromRGB(20, 14, 40)),
		Rotation = 90,
		Parent = inner,
	})

	-- Back side: a sealed constellation sigil
	local back: Frame = create("Frame", {
		Name = "Back",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 68,
		Parent = inner,
	})
	local sigil = Widgets.sparkle(back, 0.35, Colors.StrokeSoft, 69)
	sigil.SizeConstraint = Enum.SizeConstraint.RelativeXX
	create("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.62, 0.62),
		SizeConstraint = Enum.SizeConstraint.RelativeXX,
		ZIndex = 69,
		Parent = back,
	}, { UIUtil.corner(UDim.new(1, 0)), create("UIStroke", { Color = Colors.StrokeSoft, Thickness = Theme.STROKE, Transparency = 0.4 }) })

	local front: Frame = create("Frame", {
		Name = "Front",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		ZIndex = 68,
		Parent = inner,
	})
	buildFront(front, outcome, hero)

	local card: Card = { frame = frame, flipped = false, order = order, flip = function() end }

	card.flip = function(instant: boolean?)
		if card.flipped then
			return
		end
		card.flipped = true
		local function showFront()
			back.Visible = false
			front.Visible = true
			stroke.Color = accent
			stroke.Transparency = 0
			-- Ornate night glass, tinted by the rarity at the top.
			stroke.Thickness = if hero then 2.5 else 2
			inner.BackgroundTransparency = 0.04
			gradient.Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, O.NightSoft:Lerp(accent, 0.3)),
				ColorSequenceKeypoint.new(0.55, O.Night:Lerp(accent, 0.06)),
				ColorSequenceKeypoint.new(1, O.NightDeep),
			})
		end
		if instant then
			showFront()
			return
		end
		Audio.PlayUI("GachaCardFlip", 0.9 + order * 0.08)
		local half = TweenService:Create(inner, TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
			Size = UDim2.fromScale(0, 1),
		})
		half:Play()
		half.Completed:Wait()
		showFront()
		TweenService:Create(inner, TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
			Size = UDim2.fromScale(1, 1),
		}):Play()
	end

	return card
end

-- Reward staging behind the hero card: smooth rarity glow, thin slow light
-- streaks (Rare and above only), drifting sparkles (some in the mutation colour).
local function decorateHero(holder: Frame, outcome: Types.GachaRollOutcome, spin: (GuiObject, number) -> (), reduced: boolean): Frame
	local rarity = rarityOf(outcome)
	-- The rarity alone decides the rays: a mutation only adds a coloured accent.
	local tier = if rarity then rarity.Order else 1
	local mutation = outcome.mutationId and Config.MutationsById[outcome.mutationId]
	local color = if rarity then rarity.Color else Colors.Stroke
	local glowColor = if rarity then rarity.GlowColor else Colors.Ink

	local aura: Frame = create("Frame", {
		Name = "Aura",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		ZIndex = 61,
		Parent = holder,
	})
	local auraScale: UIScale = create("UIScale", { Scale = 0.5, Parent = aura })
	UIUtil.tween(auraScale, TweenInfo.new(0.7, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), { Scale = 1 })

	if tier >= 3 then
		local big = tier >= 5
		local rays = makeStreaks(aura, color, if big then 12 elseif tier == 4 then 9 else 7, 360, if big then 680 else 560, if big then 0.4 else 0.55, 61)
		spin(rays, if big then 4 else 3)
	end
	softGlow(aura, color, 680, 22, if tier >= 3 then 0.012 else 0.006, if tier >= 3 then 0.04 else 0.02, 62)

	local rng = Random.new()
	for i = 1, (if tier >= 3 then 16 else 10) do
		local x, y = 0, 0
		repeat
			x = rng:NextNumber(-270, 270)
			y = rng:NextNumber(-260, 260)
		until math.abs(x) > 175 or math.abs(y) > 225
		local size = rng:NextInteger(8, 18)
		local tint = if mutation and i % 2 == 0 then mutation.Color elseif i % 3 == 0 then O.GoldBright else glowColor
		local sparkle = Ornate.star(aura, size, tint, rng:NextNumber(0, 45), 63)
		sparkle.Position = UDim2.new(0.5, x, 0.5, y)
		if not reduced then
			local period = rng:NextNumber(2.4, 4)
			UIUtil.tween(sparkle, TweenInfo.new(period, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true, rng:NextNumber(0, 1.5)), {
				Position = UDim2.new(0.5, x + rng:NextNumber(-10, 10), 0.5, y - rng:NextNumber(14, 28)),
				Rotation = sparkle.Rotation + 40,
			})
			UIUtil.tween(sparkle, TweenInfo.new(period * 0.45, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {
				Size = UDim2.fromOffset(size * 0.35, size * 0.35),
			})
		end
	end
	return aura
end

-- ============================================================================
-- Sequence
-- ============================================================================

export type PlayOptions = {
	-- Closes by itself after this many seconds (auto-wish mode).
	autoContinue: number?,
}

-- A second play() while a sequence runs is ignored (it would stack a second one).
local playing = false

function GachaReveal.play(data: Types.GachaRollData, options: PlayOptions?)
	local results = data.results
	if #results == 0 or playing then
		return
	end
	playing = true

	UIBus.CloseAllPanels:Fire()
	UIBus.SetFocus("Gacha", true)
	local playerGui = localPlayer:WaitForChild("PlayerGui")
	playerGui:SetAttribute(LABELS_HIDDEN_ATTRIBUTE, true)
	playerGui:SetAttribute(REVEAL_ATTRIBUTE, true)
	-- Focus mode only dims the Stardust counter and weather card: hide the whole HUD.
	local hud = playerGui:FindFirstChild("AstreiaHUD") :: ScreenGui?
	local hudEnabled = if hud then hud.Enabled else false
	if hud then
		hud.Enabled = false
	end
	aborted = false

	local autoContinue = options and options.autoContinue
	local reduced = Settings.reducedMotion()
	local multi = #results > 1

	local bestOrder, bestIndex = 0, 1
	local extraPlungers = 0
	for i, outcome in results do
		local order = orderOf(outcome)
		if order >= 4 then
			extraPlungers += 1
		end
		if order > bestOrder then
			bestOrder = order
			bestIndex = i
		end
	end
	if bestOrder >= 4 then
		extraPlungers -= 1
	end
	local bestRarity = Config.Rarities[bestOrder]
	-- First Legendary / Mythic: no skipping before its colour shows.
	local guardedSkip = bestOrder >= 5 and results[bestIndex].isNewAura

	-- Auto mode: the whole charge fits in AUTO_CHARGE_MAX seconds.
	local chargeLength = FIRST_TIER_DELAY + FINAL_BEAT[bestOrder] + PLUNGE_TIME + extraPlungers * PLUNGE_STAGGER
	for tier = 2, bestOrder do
		chargeLength += stepTime(tier)
	end
	local tScale = if autoContinue then math.min(1, AUTO_CHARGE_MAX / chargeLength) else 1

	-- Root GUI ------------------------------------------------------------------
	local gui = create("ScreenGui", {
		Name = "AstreiaGachaReveal",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 40,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = playerGui,
	})
	local backdrop: Frame = create("Frame", {
		Name = "Backdrop",
		BackgroundColor3 = Color3.fromRGB(6, 4, 16),
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 60,
		Parent = gui,
	})
	local canvas: Frame = create("Frame", { Name = "Canvas", BackgroundTransparency = 1, ZIndex = 61, Parent = gui })
	local canvasScale = UIUtil.attachAutoScale(canvas)
	-- Everything 3D lives here and is destroyed at the end.
	local folder: Folder = create("Folder", { Name = "AstreiaGachaReveal3D", Parent = Workspace })

	-- A bright pulse centred on the card (or on `at`) that swells and fades out:
	-- a soft radial bloom, never a flat full-screen wash.
	local function doFlash(color: Color3, strength: number, duration: number?, at: GuiObject?)
		if reduced then
			strength *= 0.3
		end
		local position = UDim2.fromScale(0.5, 0.46)
		if at then
			local centre = (at.AbsolutePosition + at.AbsoluteSize / 2 - canvas.AbsolutePosition) / canvasScale.Scale
			position = UDim2.fromOffset(centre.X, centre.Y)
		end
		local bloom: CanvasGroup = create("CanvasGroup", {
			Name = "Flash",
			BackgroundTransparency = 1,
			GroupTransparency = 1 - strength,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = position,
			Size = UDim2.fromOffset(760, 760),
			ZIndex = 95,
			Parent = canvas,
		})
		softGlow(bloom, color, 760, 22, 0.03, 0.16, 96, WHITE)
		local bloomScale: UIScale = create("UIScale", { Scale = 0.35, Parent = bloom })
		local info = TweenInfo.new(duration or 0.8, Enum.EasingStyle.Quad)
		UIUtil.tween(bloomScale, info, { Scale = 1.25 })
		UIUtil.tween(bloom, info, { GroupTransparency = 1 }).Completed:Once(function()
			bloom:Destroy()
		end)
	end

	-- Camera ------------------------------------------------------------------
	-- Reduced motion: leave the camera alone.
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
	local viewCFrame = viewCamera.CFrame
	local fov = viewCamera.FieldOfView
	if camera then
		camera.CameraType = Enum.CameraType.Scriptable
		local look = savedCFrame.LookVector
		local flat = Vector3.new(look.X, 0, look.Z)
		if flat.Magnitude < 1e-3 then
			flat = Vector3.new(0, 0, -1)
		end
		viewCFrame = CFrame.lookAt(savedCFrame.Position, savedCFrame.Position + flat.Unit)
			* CFrame.Angles(math.rad(CAMERA_TILT_DEGREES), 0, 0)
		fov = savedFov - 6 - bestOrder
		tweenCamera(TweenInfo.new(0.9, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), {
			CFrame = viewCFrame,
			FieldOfView = fov,
		})
	end

	-- Input and interruptions -------------------------------------------------
	local connections: { any } = {}
	local phase = "intro" -- intro | charge | cards | result | closing
	local chargeSkip = { skip = false }
	local cardSkip = { skip = false }
	local canSkip = false
	local done = false
	local function press()
		if phase == "charge" then
			if canSkip then
				chargeSkip.skip = true
			end
		elseif phase == "cards" then
			cardSkip.skip = true
		end
	end
	local skipButton: TextButton = create("TextButton", {
		Name = "Skip",
		BackgroundTransparency = 1,
		Text = "",
		Size = UDim2.fromScale(1, 1),
		ZIndex = 65,
		Parent = canvas,
	})
	table.insert(connections, skipButton.Activated:Connect(press))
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
				if phase == "result" then
					done = true
				else
					press()
				end
			end
		end)
	)
	local function abort()
		aborted = true
	end
	-- Respawn, or another full-screen moment / panel taking the screen.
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

	-- One loop turns every ray set and the ring star; no allocation per frame.
	local spinners: { GuiObject } = {}
	local spinSpeeds: { number } = {}
	local function spin(item: GuiObject, speed: number)
		if not reduced then
			table.insert(spinners, item)
			table.insert(spinSpeeds, speed)
		end
	end
	table.insert(
		connections,
		RunService.RenderStepped:Connect(function(dt)
			for i, item in spinners do
				item.Rotation = (item.Rotation + dt * spinSpeeds[i]) % 360
			end
		end)
	)

	local function cleanup()
		for _, connection in connections do
			connection:Disconnect()
		end
		table.clear(connections)
		if cameraTween then
			cameraTween:Cancel()
		end
		if camera then
			camera.CFrame = savedCFrame
			camera.FieldOfView = savedFov
			camera.CameraType = if savedType == Enum.CameraType.Scriptable then Enum.CameraType.Custom else savedType
		end
		folder:Destroy()
		gui:Destroy()
		if hud then
			hud.Enabled = hudEnabled
		end
		playerGui:SetAttribute(LABELS_HIDDEN_ATTRIBUTE, false)
		playerGui:SetAttribute(REVEAL_ATTRIBUTE, false)
		UIBus.SetFocus("Gacha", false)
		aborted = false
		playing = false
	end

	local function run()
		Audio.Duck(30, 0.7)
		Audio.PlayUI("GachaRoll")
		-- Darken only a little: the sky must stay visible during the charge.
		UIUtil.tween(backdrop, TweenInfo.new(0.8), { BackgroundTransparency = 0.65 })

		-- Small 2D ring in the centre, pulsing at each tier.
		local ringHolder: Frame = create("Frame", {
			Name = "Ring",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.46),
			Size = UDim2.fromOffset(RING_SIZE, RING_SIZE),
			Visible = false,
			ZIndex = 62,
			Parent = canvas,
		})
		local ring: Frame = create("Frame", {
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(1, 1),
			ZIndex = 63,
			Parent = ringHolder,
		}, { UIUtil.corner(UDim.new(1, 0)) })
		local ringStroke: UIStroke = create("UIStroke", { Color = WHITE, Thickness = 3, Transparency = 1, Parent = ring })
		create("Frame", {
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(0.7, 0.7),
			ZIndex = 63,
			Parent = ringHolder,
		}, { UIUtil.corner(UDim.new(1, 0)), create("UIStroke", { Color = O.Gold, Thickness = 1.5, Transparency = 0.45 }) })
		local ringStar = Ornate.star(ringHolder, 26, WHITE, 0, 64)
		ringStar.Position = UDim2.fromScale(0.5, 0.5)
		spin(ringStar, 40)
		local ringPaint = paintableFrames(ringStar)

		local function pulseRing(color: Color3, duration: number)
			ringHolder.Visible = true
			ringStroke.Color = color
			ringStroke.Transparency = 0
			ring.Size = UDim2.fromScale(1, 1)
			UIUtil.tween(ring, TweenInfo.new(duration, Enum.EasingStyle.Quad), { Size = UDim2.fromScale(2.4, 2.4) })
			UIUtil.tween(ringStroke, TweenInfo.new(duration, Enum.EasingStyle.Quad), { Transparency = 1 })
			for _, frame in ringPaint do
				frame.BackgroundColor3 = color
			end
		end

		pause(0.5)
		phase = "charge"
		canSkip = not guardedSkip

		-- Sky layout: a plane 150 studs ahead of the (tilted) camera.
		local rotation = viewCFrame.Rotation
		local right, up, look = viewCFrame.RightVector, viewCFrame.UpVector, viewCFrame.LookVector
		local halfH = SKY_DISTANCE * math.tan(math.rad(fov / 2))
		local viewport = viewCamera.ViewportSize
		local halfW = halfH * viewport.X / math.max(1, viewport.Y)
		local center = viewCFrame.Position + look * SKY_DISTANCE
		local function skyPoint(x: number, y: number): Vector3
			return center + right * (x * halfW) + up * (y * halfH)
		end

		local starSize = if multi then 0.9 else 1.2
		local wishes: { SkyStar } = {}
		for i, outcome in results do
			local startX, startY, endX, endY = -1.05, 0.34, 0.62, 0.12
			if multi then
				startY = 0.5 - (i - 1) / (#results - 1) * 0.62
				startX = -1.05 - math.random() * 0.3
				endX = 0.3 + math.random() * 0.45
				endY = startY - 0.12
			end
			local star =
				makeSkyStar(folder, rotation, skyPoint(startX, startY), starSize, if multi then 6 else 9, 0.6, orderOf(outcome), if multi then 1.8 else 2.4)
			local info = TweenInfo.new(3 * tScale, Enum.EasingStyle.Cubic, Enum.EasingDirection.Out, 0, false, if multi then (i - 1) * 0.03 else 0)
			star.tween = UIUtil.tween(star.part, info, { Position = skyPoint(endX, endY) })
			table.insert(wishes, star)
		end
		local best = wishes[bestIndex]

		local decoys: { SkyStar } = {}
		for _, path in DECOY_PATHS do
			local decoy = makeSkyStar(folder, rotation, skyPoint(path[1], path[2]), 0.5, 3.5, 0.4, 1, nil)
			paintStar(decoy, DECOY_COLOR)
			widenStar(decoy, 1, 0.5)
			local info = TweenInfo.new(path[5] * tScale, Enum.EasingStyle.Linear, Enum.EasingDirection.In, 0, false, path[6] * tScale)
			decoy.tween = UIUtil.tween(decoy.part, info, { Position = skyPoint(path[3], path[4]) })
			table.insert(decoys, decoy)
		end
		playSkySound(gui, "StarFall", 0.6)

		local function beat(seconds: number): boolean
			pause(seconds * tScale, chargeSkip)
			return chargeSkip.skip
		end

		local function plunge(star: SkyStar)
			stopStar(star)
			local cameraCFrame = Workspace.CurrentCamera.CFrame
			local info = TweenInfo.new(PLUNGE_TIME * tScale, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
			-- Stops short of the camera at its own size: a Neon ball seen from 6 studs is a flat disc over half the screen.
			star.tween = UIUtil.tween(star.part, info, {
				Position = cameraCFrame.Position + cameraCFrame.LookVector * 16,
			})
			-- Sized in studs: shrink it as the star nears the camera, or the flat sparkle fills the screen.
			UIUtil.tween(star.glow, info, { Size = UDim2.fromScale(2, 2) })
		end

		local fakeOut = bestOrder >= 4 and not autoContinue and math.random() < 0.35
		local spiralConn: RBXScriptConnection? = nil
		local chargeRays: Frame? = nil

		-- Returns early when the player skips; the burst always follows.
		local function charge()
			if beat(FIRST_TIER_DELAY) then
				return
			end
			Audio.PlayUI("GachaBuild")
			local ignited = false
			for tier = 1, bestOrder do
				if tier > 1 and not ignited then
					if beat(stepTime(tier)) then
						return
					end
				end
				ignited = false
				local color = tierColor(tier)
				for _, star in wishes do
					if star.order >= tier then
						paintStar(star, color)
						widenStar(star, tier, starSize)
						local emitter = star.emitter
						if emitter then
							emitter:Emit(if multi then 2 else 8)
						end
						if star.order == tier then
							stopStar(star)
							-- x10: Commons and Uncommons fade out where they stopped.
							if multi and tier <= 2 and star ~= best then
								fadeStar(star, 0.35 * tScale)
							end
						end
					end
				end
				pulseRing(Config.Rarities[tier].GlowColor, stepTime(tier + 1) + 0.2)
				Audio.PlayUI("CatchHit", 0.8 + tier * 0.12)
				if tier == bestOrder then
					canSkip = true
				end

				-- Fake-out: dives blue like a Rare, stops dead, then flares purple.
				if tier == 3 and fakeOut then
					stopStar(best)
					if beat(0.1) then
						return
					end
					local cameraPos = Workspace.CurrentCamera.CFrame.Position
					UIUtil.tween(best.part, TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
						Position = best.part.Position:Lerp(cameraPos, 0.35),
					})
					if beat(0.3) then
						return
					end
					local dim = best.glow.Size.X.Scale * 0.75
					UIUtil.tween(best.glow, TweenInfo.new(0.45, Enum.EasingStyle.Sine), { Size = UDim2.fromScale(dim, dim) })
					if beat(0.45) then
						return
					end
					UIUtil.tween(best.part, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
						Size = best.part.Size * 1.6,
					})
					if beat(0.25) then
						return
					end
					doFlash(WHITE, 0.35, 0.3)
					cameraShake(0.25, 0.25)
					local emitter = best.emitter
					if emitter then
						emitter:Emit(16)
					end
					ignited = true
				end
			end

			stopStar(best)
			if bestOrder >= 5 then
				Audio.PlayUI("GachaLegendary", if bestOrder >= 6 then 0.92 else 1)
			elseif bestOrder == 4 then
				Audio.PlayUI("GachaRare")
			end

			local starPos = best.part.Position
			if bestOrder == 4 then
				-- The decoys are sucked into its trail.
				local info = TweenInfo.new(0.3 * tScale, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
				for _, decoy in decoys do
					stopStar(decoy)
					UIUtil.tween(decoy.part, info, { Position = starPos, Size = Vector3.one * 0.1 })
					UIUtil.tween(decoy.glow, info, { Size = UDim2.fromScale(0, 0) })
				end
			elseif bestOrder >= 5 then
				local mythic = bestOrder >= 6
				-- 12 points of light draw a constellation circle around it.
				for i = 1, 12 do
					local angle = (i - 1) / 12 * math.pi * 2
					local point: Part = create("Part", {
						Name = "ConstellationPoint",
						Shape = Enum.PartType.Ball,
						Material = Enum.Material.Neon,
						Color = if mythic and i % 2 == 0 then CYAN else bestRarity.GlowColor,
						Size = Vector3.one * 0.1,
						Anchored = true,
						CanCollide = false,
						CanQuery = false,
						CanTouch = false,
						CastShadow = false,
						Position = starPos + right * (math.cos(angle) * 13) + up * (math.sin(angle) * 13),
						Parent = folder,
					})
					local info = TweenInfo.new(0.25 * tScale, Enum.EasingStyle.Back, Enum.EasingDirection.Out, 0, false, (i - 1) * 0.075 * tScale)
					UIUtil.tween(point, info, { Size = Vector3.one * 1.1 })
				end
				-- 2D rays behind it, at its screen position.
				local screen = viewCamera:WorldToViewportPoint(starPos)
				local rays = makeRays(canvas, bestRarity.GlowColor, 8, 900, 0.35, 61)
				rays.Position = UDim2.fromOffset(screen.X / canvasScale.Scale, screen.Y / canvasScale.Scale)
				spin(rays, 14)
				chargeRays = rays

				if mythic then
					-- The decoys turn pink and cyan and spiral into it.
					local radii: { number } = {}
					local angles: { number } = {}
					local depths: { number } = {}
					for i, decoy in decoys do
						stopStar(decoy)
						paintStar(decoy, if i % 2 == 0 then CYAN else bestRarity.Color)
						local offset = decoy.part.Position - starPos
						local x, y = offset:Dot(right), offset:Dot(up)
						radii[i] = math.sqrt(x * x + y * y)
						angles[i] = math.atan2(y, x)
						depths[i] = offset:Dot(look)
					end
					local spiralStart = os.clock()
					local spiralTime = 1.4 * tScale
					local conn = RunService.RenderStepped:Connect(function()
						local p = math.min(1, (os.clock() - spiralStart) / spiralTime)
						local shrink = 1 - p * p
						for i, decoy in decoys do
							local a = angles[i] + p * math.pi * 3
							local r = radii[i] * shrink
							decoy.part.Position = starPos + right * (math.cos(a) * r) + up * (math.sin(a) * r) + look * (depths[i] * shrink)
						end
					end)
					spiralConn = conn
					table.insert(connections, conn)
					cameraShake(0.18, spiralTime)
				end
			end
			if beat(FINAL_BEAT[bestOrder]) then
				return
			end

			-- Epic+ plunge one after another, the best one last.
			local plungers: { SkyStar } = {}
			for _, star in wishes do
				if star ~= best and star.order >= 4 then
					table.insert(plungers, star)
				end
			end
			table.sort(plungers, function(a, b)
				return a.order < b.order
			end)
			for _, star in plungers do
				plunge(star)
				Audio.PlayUI("CatchHit", 1.3)
				local color = tierColor(star.order)
				local part = star.part
				task.delay(PLUNGE_TIME * tScale, function()
					part:Destroy()
					doFlash(color, 0.22, 0.35)
				end)
				if beat(PLUNGE_STAGGER) then
					return
				end
			end
			if spiralConn then
				spiralConn:Disconnect()
			end
			plunge(best)
			beat(PLUNGE_TIME)
		end

		charge()

		-- Impact ----------------------------------------------------------------
		phase = "impact"
		if spiralConn then
			spiralConn:Disconnect()
		end
		folder:ClearAllChildren()
		ringHolder.Visible = false
		if chargeRays then
			chargeRays.Visible = false
		end
		Audio.PlayUI("GachaReveal", 0.9 + bestOrder * 0.05)
		Audio.PlayUI("GachaCardFlip")
		doFlash(bestRarity.GlowColor, if bestOrder >= 5 then 0.9 elseif bestOrder >= 4 then 0.6 else 0.35, 0.6)
		tweenCamera(TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 0, true), { FieldOfView = fov + 4 })
		if camera then
			-- An early skip may have cut the tilt short.
			camera.CFrame = viewCFrame
		end
		UIUtil.tween(backdrop, Theme.Motion.Normal, { BackgroundTransparency = 0.08 })

		-- Cards -------------------------------------------------------------------
		phase = "cards"
		local cards: { Card } = {}
		local aura: Frame? = nil
		local gridRays: Frame? = nil
		if not multi then
			local holder: Frame = create("Frame", {
				BackgroundTransparency = 1,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.46),
				Size = UDim2.fromOffset(HERO_CARD.X, HERO_CARD.Y),
				ZIndex = 66,
				Parent = canvas,
			})
			local heroScale: UIScale = create("UIScale", { Scale = math.max(1, canvasScale.Scale), Parent = holder })
			canvasScale:GetPropertyChangedSignal("Scale"):Connect(function()
				heroScale.Scale = math.max(1, canvasScale.Scale)
			end)
			aura = decorateHero(holder, results[1], spin, reduced)
			local card = makeCard(holder, results[1], true, UDim2.fromScale(0.5, 0.5), 1)
			card.flip(true)
			table.insert(cards, card)
			-- The card bursts out of the impact.
			local s = create("UIScale", { Scale = 0.2, Parent = card.frame })
			UIUtil.tween(s, Theme.Motion.Pop, { Scale = 1 })
			pause(0.35)
		else
			-- Rays only for a real Legendary+ (a Celestial mutation alone never earns them).
			local legendaryRolled = false
			for _, outcome in results do
				local rarity = rarityOf(outcome)
				if rarity and rarity.Order >= 5 then
					legendaryRolled = true
				end
			end
			if legendaryRolled then
				local rays = makeStreaks(canvas, bestRarity.Color, 12, 520, 960, 0.5, 62)
				rays.Position = UDim2.new(0.5, 0, 0.5, (GRID_TOP_MARGIN - GRID_BOTTOM_RESERVE) / 2)
				spin(rays, 4)
				gridRays = rays
			end
			local gridSize = Vector2.new(SMALL_CARD.X * 5 + 14 * 4, SMALL_CARD.Y * 2 + 16)
			local grid: Frame = create("Frame", {
				Name = "Grid",
				BackgroundTransparency = 1,
				AnchorPoint = Vector2.new(0.5, 0.5),
				-- Centred in the free band above the summary line and the button.
				Position = UDim2.new(0.5, 0, 0.5, (GRID_TOP_MARGIN - GRID_BOTTOM_RESERVE) / 2),
				Size = UDim2.fromOffset(gridSize.X, gridSize.Y),
				ZIndex = 66,
				Parent = canvas,
			}, {
				create("UIGridLayout", {
					CellSize = UDim2.fromOffset(SMALL_CARD.X, SMALL_CARD.Y),
					CellPadding = UDim2.fromOffset(14, 16),
					SortOrder = Enum.SortOrder.LayoutOrder,
					HorizontalAlignment = Enum.HorizontalAlignment.Center,
				}),
			})
			-- Fill most of the screen: as large as the free band allows, capped for big monitors.
			local gridScale: UIScale = create("UIScale", { Parent = grid })
			local function fitGrid()
				local area = viewCamera.ViewportSize / canvasScale.Scale
				gridScale.Scale = math.min(
					1.5,
					(area.X - 80) / gridSize.X,
					(area.Y - GRID_TOP_MARGIN - GRID_BOTTOM_RESERVE) / gridSize.Y
				)
			end
			fitGrid()
			table.insert(connections, canvasScale:GetPropertyChangedSignal("Scale"):Connect(fitGrid))
			table.insert(connections, viewCamera:GetPropertyChangedSignal("ViewportSize"):Connect(fitGrid))
			for i, outcome in results do
				table.insert(cards, makeCard(grid, outcome, false, UDim2.fromScale(0.5, 0.5), i))
			end

			-- Cards rise in.
			for i, card in cards do
				local s = create("UIScale", { Scale = 0.4, Parent = card.frame })
				task.delay((i - 1) * 0.03, function()
					UIUtil.tween(s, Theme.Motion.Pop, { Scale = 1 })
				end)
			end
			pause(0.35)

			-- Flip quickly; Epic+ still get their own flash.
			for _, card in cards do
				if cardSkip.skip then
					break
				end
				card.flip()
				if card.order >= 4 then
					local rarity = Config.Rarities[card.order]
					doFlash(rarity.GlowColor, if card.order >= 5 then 0.4 else 0.25, 0.5, card.frame)
					Audio.PlayUI(if card.order >= 5 then "GachaLegendary" else "GachaRare")
				end
				pause(FLIP_STAGGER, cardSkip)
			end
			for _, card in cards do
				card.flip(true)
			end
		end
		skipButton:Destroy()

		-- Summary + continue -----------------------------------------------------
		phase = "result"
		local summary = UIUtil.label({
			Name = "Summary",
			RichText = true,
			Text = string.format(
				'Dépensé <font color="#FFD680">%s</font>%s   •   Solde <font color="#FFD680">%s</font>   •   Garantie Épique dans %d',
				UIUtil.formatNumber(data.stardustSpent),
				if data.stardustRefunded > 0
					then string.format('   •   Remboursé <font color="#FFD680">%s</font>', UIUtil.formatNumber(data.stardustRefunded))
					else "",
				UIUtil.formatNumber(data.newStardustTotal),
				math.max(0, Config.Gacha.PityThreshold - data.pityCounter)
			),
			TextSize = 16,
			TextColor3 = Colors.InkSoft,
			TextStrokeColor3 = Colors.Shadow,
			TextStrokeTransparency = 0.5,
			TextXAlignment = Enum.TextXAlignment.Center,
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 1, -96),
			Size = UDim2.fromOffset(900, 22),
			TextTransparency = 1,
			ZIndex = 80,
			Parent = canvas,
		})
		UIUtil.tween(summary, Theme.Motion.Normal, { TextTransparency = 0 })

		local continueButton = Ornate.goldButton({
			text = "Continuer",
			size = Vector2.new(240, 50),
			anchor = Vector2.new(0.5, 1),
			position = UDim2.new(0.5, 0, 1, -32),
			textSize = 22,
			parent = canvas,
			z = 80,
		})
		UIUtil.bindButton(continueButton, function()
			done = true
		end)
		if autoContinue then
			continueButton.Text = "Continuer (auto)"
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

		-- Close ------------------------------------------------------------------
		phase = "closing"
		UIUtil.tween(backdrop, TweenInfo.new(0.4), { BackgroundTransparency = 1 })
		for _, card in cards do
			local s = card.frame:FindFirstChildOfClass("UIScale")
			if s then
				UIUtil.tween(s, TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.In), { Scale = 0 })
			end
		end
		if aura then
			local s = aura:FindFirstChildOfClass("UIScale")
			if s then
				UIUtil.tween(s, TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Scale = 0 })
			end
		end
		if gridRays then
			gridRays.Visible = false
		end
		UIUtil.tween(summary, TweenInfo.new(0.2), { TextTransparency = 1 })
		continueButton.Visible = false

		if camera then
			tweenCamera(TweenInfo.new(0.7, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), {
				CFrame = savedCFrame,
				FieldOfView = savedFov,
			})
			pause(0.7)
		else
			pause(0.3)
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
