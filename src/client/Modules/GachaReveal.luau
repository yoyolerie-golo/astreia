--!strict
--[[
	ASTREIA - Gacha reveal sequence (Phase 3)

		GachaReveal.play(rollData)   -- yields until the player closes it

	1. Camera tilts up to the sky (Scriptable), screen darkens.
	2. A central orb charges through the rarity tiers up to the BEST result
	   (white -> green -> blue -> purple -> gold -> pink). Every tier above Rare
	   adds time, a ring pulse and a stronger tremble; Legendary+ adds a
	   dramatic pause and rotating light rays.
	3. Burst: flash in the rarity glow colour + camera shake for Epic+.
	4. Cards: one hero card (x1) or 5x2 cards flipping one by one (x10).
	   Epic+ cards get their own flash; click anywhere to flip the rest.
	5. Summary + "Continuer". Camera and focus are restored afterwards.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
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

local create = UIUtil.create
local Colors = Theme.Colors

local localPlayer = Players.LocalPlayer

local CAMERA_TILT_DEGREES = 28
local ORB_SIZE = 120
local HERO_CARD = Vector2.new(280, 360)
local SMALL_CARD = Vector2.new(150, 196)
local FLIP_STAGGER = 0.16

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
	return order
end

local function pause(seconds: number, skipFlag: { skip: boolean }?)
	local deadline = os.clock() + seconds
	while os.clock() < deadline do
		if skipFlag and skipFlag.skip then
			return
		end
		RunService.RenderStepped:Wait()
	end
end

local function cameraShake(intensity: number, duration: number)
	if Settings.reducedMotion() then
		return
	end
	local character = localPlayer.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	task.spawn(function()
		local elapsed = 0
		while elapsed < duration do
			local dt = RunService.RenderStepped:Wait()
			elapsed += dt
			local falloff = 1 - elapsed / duration
			local offset = Vector3.new(math.random() - 0.5, math.random() - 0.5, 0) * intensity * falloff
			if camera.CameraType == Enum.CameraType.Scriptable then
				camera.CFrame *= CFrame.new(offset * 0.4)
			elseif humanoid then
				humanoid.CameraOffset = offset
			end
		end
		if humanoid then
			humanoid.CameraOffset = Vector3.zero
		end
	end)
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

local function buildFront(face: Frame, outcome: Types.GachaRollOutcome, hero: boolean)
	local star = Config.StarsById[outcome.starId]
	local rarity = rarityOf(outcome)
	local mutation = outcome.mutationId and Config.MutationsById[outcome.mutationId]
	if not star then
		return
	end
	local orbSize = if hero then 130 else 70
	local z = 70

	-- Hero card: the real 3D star (with its mutation); small cards stay 2D.
	local orb = if hero
		then Widgets.starPortrait(face, star, orbSize, { z = z, mutationId = outcome.mutationId })
		else Widgets.starOrb(face, star, orbSize, { z = z })
	orb.Position = UDim2.new(0.5, 0, 0, if hero then 100 else 54)

	UIUtil.label({
		Text = star.DisplayName,
		FontFace = Theme.Fonts.Title,
		TextSize = if hero then 28 else 16,
		TextColor3 = if rarity then rarity.GlowColor else Colors.Ink,
		TextStrokeColor3 = Colors.Shadow,
		TextStrokeTransparency = 0.6,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.new(0, 8, 0, if hero then 178 else 98),
		Size = UDim2.new(1, -16, 0, if hero then 36 else 36),
		ZIndex = z + 4,
		Parent = face,
	})

	local chips: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, if hero then 222 else 138),
		Size = UDim2.new(1, 0, 0, 22),
		ZIndex = z + 4,
		Parent = face,
	}, {
		create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			Padding = UDim.new(0, 5),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	if rarity then
		Widgets.chip(chips, rarity.DisplayName, rarity.Color, 1, z + 5)
	end
	if mutation then
		Widgets.chip(chips, mutation.DisplayName, mutation.Color, 2, z + 5)
	end

	local footer: string
	local footerColor: Color3
	if outcome.isNewAura then
		footer = "Nouvelle aura !"
		footerColor = Colors.StardustGlow
	elseif outcome.duplicateRefundStardust > 0 then
		footer = "Doublon · +" .. UIUtil.formatNumber(outcome.duplicateRefundStardust)
		footerColor = Colors.InkSoft
	else
		footer = "Doublon"
		footerColor = Colors.InkMuted
	end
	UIUtil.label({
		Text = footer,
		FontFace = Theme.Fonts.BodyBold,
		TextSize = if hero then 17 else 13,
		TextColor3 = footerColor,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 0, 1, if hero then -40 else -12),
		Size = UDim2.new(1, 0, 0, 18),
		ZIndex = z + 4,
		Parent = face,
	})

	if outcome.triggeredPity or outcome.triggeredHardPity then
		local tag = Widgets.chip(face, if outcome.triggeredHardPity then "Garantie légendaire" else "Garantie", Colors.Luck, 0, z + 6)
		tag.AnchorPoint = Vector2.new(0.5, 0)
		tag.Position = UDim2.new(0.5, 0, 0, 8)
	end

	if hero and star then
		UIUtil.label({
			Text = star.Description,
			TextSize = 13,
			TextColor3 = Colors.InkSoft,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Center,
			TextYAlignment = Enum.TextYAlignment.Top,
			Position = UDim2.fromOffset(18, 252),
			Size = UDim2.new(1, -36, 0, 54),
			ZIndex = z + 4,
			Parent = face,
		})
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
	}, { UIUtil.corner(UDim.new(0, 16)) })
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
			if rarity then
				gradient.Color = ColorSequence.new(rarity.Color:Lerp(Color3.fromRGB(46, 34, 86), 0.7), Color3.fromRGB(20, 14, 40))
			end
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

-- ============================================================================
-- Sequence
-- ============================================================================

export type PlayOptions = {
	-- Closes by itself after this many seconds (auto-wish mode).
	autoContinue: number?,
}

function GachaReveal.play(data: Types.GachaRollData, options: PlayOptions?)
	local results = data.results
	if #results == 0 then
		return
	end

	UIBus.CloseAllPanels:Fire()
	UIBus.SetFocus("Gacha", true)

	local bestOrder = 1
	for _, outcome in results do
		bestOrder = math.max(bestOrder, orderOf(outcome))
	end
	local bestRarity = Config.Rarities[math.clamp(bestOrder, 1, #Config.Rarities)]

	-- Root GUI ------------------------------------------------------------------
	local gui = create("ScreenGui", {
		Name = "AstreiaGachaReveal",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 40,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = localPlayer:WaitForChild("PlayerGui"),
	})
	local backdrop: Frame = create("Frame", {
		Name = "Backdrop",
		BackgroundColor3 = Color3.fromRGB(6, 4, 16),
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 60,
		Parent = gui,
	})
	local flash: Frame = create("Frame", {
		Name = "Flash",
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 95,
		Parent = gui,
	})
	local canvas: Frame = create("Frame", { Name = "Canvas", BackgroundTransparency = 1, ZIndex = 61, Parent = gui })
	UIUtil.attachAutoScale(canvas)

	local function doFlash(color: Color3, strength: number, duration: number?)
		if Settings.reducedMotion() then
			strength *= 0.3
		end
		flash.BackgroundColor3 = color
		flash.BackgroundTransparency = 1 - strength
		UIUtil.tween(flash, TweenInfo.new(duration or 0.8, Enum.EasingStyle.Quad), { BackgroundTransparency = 1 })
	end

	-- Camera ------------------------------------------------------------------
	-- Reduced motion: leave the camera alone.
	local camera = if Settings.reducedMotion() then nil else Workspace.CurrentCamera
	local savedType = if camera then camera.CameraType else Enum.CameraType.Custom
	local savedCFrame = if camera then camera.CFrame else CFrame.identity
	local savedFov = if camera then camera.FieldOfView else 70
	if camera then
		camera.CameraType = Enum.CameraType.Scriptable
		local look = savedCFrame.LookVector
		local flat = Vector3.new(look.X, 0, look.Z)
		if flat.Magnitude < 1e-3 then
			flat = Vector3.new(0, 0, -1)
		end
		local skyward = CFrame.lookAt(savedCFrame.Position, savedCFrame.Position + flat.Unit)
			* CFrame.Angles(math.rad(CAMERA_TILT_DEGREES), 0, 0)
		TweenService:Create(camera, TweenInfo.new(1.1, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), {
			CFrame = skyward,
			FieldOfView = savedFov - 6 - bestOrder,
		}):Play()
	end

	Audio.Duck(30, 0.7)
	Audio.PlayUI("GachaRoll")
	UIUtil.tween(backdrop, TweenInfo.new(0.8), { BackgroundTransparency = 0.45 })

	-- Orb ---------------------------------------------------------------------
	local orbHolder: Frame = create("Frame", {
		Name = "OrbHolder",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.46),
		Size = UDim2.fromOffset(ORB_SIZE, ORB_SIZE),
		ZIndex = 62,
		Parent = canvas,
	})
	local orbScale = create("UIScale", { Scale = 0.2, Parent = orbHolder })

	-- Rays (only shown for Legendary+)
	local rays: Frame = create("Frame", {
		Name = "Rays",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(10, 10),
		Visible = false,
		ZIndex = 62,
		Parent = orbHolder,
	})
	for i = 0, 7 do
		create("Frame", {
			BackgroundColor3 = bestRarity.GlowColor,
			BackgroundTransparency = 0.2,
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(if i % 2 == 0 then 14 else 8, 900),
			Rotation = i * 22.5,
			ZIndex = 62,
			Parent = rays,
		}, {
			create("UIGradient", {
				Rotation = 90,
				Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 1),
					NumberSequenceKeypoint.new(0.5, 0.15),
					NumberSequenceKeypoint.new(1, 1),
				}),
			}),
		})
	end

	local ring: Frame = create("Frame", {
		Name = "Ring",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		ZIndex = 63,
		Parent = orbHolder,
	}, { UIUtil.corner(UDim.new(1, 0)) })
	local ringStroke: UIStroke = create("UIStroke", { Color = Color3.new(1, 1, 1), Thickness = 3, Transparency = 1, Parent = ring })

	local orb: Frame = create("Frame", {
		Name = "Orb",
		BackgroundColor3 = Color3.new(1, 1, 1),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		ZIndex = 64,
		Parent = orbHolder,
	}, { UIUtil.corner(UDim.new(1, 0)) })
	local orbGradient: UIGradient = create("UIGradient", {
		Color = ColorSequence.new(Color3.new(1, 1, 1), Config.Rarities[1].Color),
		Rotation = 45,
		Parent = orb,
	})
	local orbSparkle = Widgets.sparkle(orb, 0.6, Color3.new(1, 1, 1), 65)

	local spinConn = RunService.RenderStepped:Connect(function(dt)
		rays.Rotation = (rays.Rotation + dt * 14) % 360
		orbSparkle.Rotation = (orbSparkle.Rotation + dt * 40) % 360
		orbGradient.Rotation = (orbGradient.Rotation + dt * 60) % 360
	end)

	-- Charge through the tiers ------------------------------------------------
	UIUtil.tween(orbScale, TweenInfo.new(0.6, Enum.EasingStyle.Back), { Scale = 0.55 })
	pause(0.6)
	Audio.PlayUI("GachaBuild")

	local tremble = 0
	local trembleConn = RunService.RenderStepped:Connect(function()
		if tremble > 0 then
			orbHolder.Position = UDim2.new(0.5, (math.random() - 0.5) * tremble, 0.46, (math.random() - 0.5) * tremble)
		end
	end)

	local fakeOut = math.random() < 0.35 and not (options and options.autoContinue)
	for tier = 1, bestOrder do
		local rarity = Config.Rarities[tier]
		local stageTime = if tier <= 3 then 0.32 else 0.32 + (tier - 3) * 0.22
		orbGradient.Color = ColorSequence.new(rarity.GlowColor, rarity.Color)
		ringStroke.Color = rarity.GlowColor
		ringStroke.Transparency = 0
		ring.Size = UDim2.fromScale(1, 1)
		UIUtil.tween(ring, TweenInfo.new(stageTime + 0.2, Enum.EasingStyle.Quad), { Size = UDim2.fromScale(2.6, 2.6) })
		UIUtil.tween(ringStroke, TweenInfo.new(stageTime + 0.2, Enum.EasingStyle.Quad), { Transparency = 1 })
		UIUtil.tween(orbScale, TweenInfo.new(stageTime, Enum.EasingStyle.Back), { Scale = 0.55 + tier * 0.09 })
		Audio.PlayUI("CatchHit", 0.8 + tier * 0.12)
		tremble = math.max(0, tier - 2) * 2.5
		if tier >= 4 then
			doFlash(rarity.GlowColor, 0.12 + (tier - 4) * 0.08, 0.4)
		end
		pause(stageTime)

		-- Fake-out: sometimes the orb seems to settle on Rare... then surges on.
		if tier == 3 and bestOrder >= 4 and fakeOut then
			tremble = 0
			UIUtil.tween(orbScale, TweenInfo.new(0.5, Enum.EasingStyle.Sine), { Scale = 0.7 })
			UIUtil.tween(orb, TweenInfo.new(0.5), { BackgroundTransparency = 0.35 })
			pause(0.95)
			UIUtil.tween(orb, TweenInfo.new(0.15), { BackgroundTransparency = 0 })
			doFlash(Color3.new(1, 1, 1), 0.35, 0.3)
			cameraShake(0.25, 0.25)
		end
	end

	-- Dramatic pause for Legendary / Mythic.
	if bestOrder >= 5 then
		rays.Visible = true
		Audio.PlayUI("GachaLegendary")
		tremble = 9
		pause(0.9)
	elseif bestOrder >= 4 then
		Audio.PlayUI("GachaRare")
		pause(0.3)
	end

	-- Burst -------------------------------------------------------------------
	tremble = 0
	trembleConn:Disconnect()
	Audio.PlayUI("GachaReveal", 0.9 + bestOrder * 0.05)
	doFlash(bestRarity.GlowColor, if bestOrder >= 5 then 0.9 elseif bestOrder >= 4 then 0.6 else 0.35, 1.0)
	if bestOrder >= 4 then
		cameraShake(if bestOrder >= 5 then 0.8 else 0.4, if bestOrder >= 5 then 0.8 else 0.45)
	end
	UIUtil.tween(orbScale, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Scale = 2.4 })
	UIUtil.tween(orb, TweenInfo.new(0.3), { BackgroundTransparency = 1 })
	for _, child in orbSparkle:GetDescendants() do
		if child:IsA("Frame") then
			UIUtil.tween(child, TweenInfo.new(0.3), { BackgroundTransparency = 1 })
		end
	end
	pause(0.3)
	orb.Visible = false
	-- Rays stay behind the cards for Legendary+, dimmed.
	if rays.Visible then
		for _, ray in rays:GetChildren() do
			if ray:IsA("Frame") then
				UIUtil.tween(ray, TweenInfo.new(0.6), { BackgroundTransparency = 0.7 })
			end
		end
	end

	-- Cards -------------------------------------------------------------------
	local skip = { skip = false }
	local skipButton: TextButton = create("TextButton", {
		Name = "Skip",
		BackgroundTransparency = 1,
		Text = "",
		Size = UDim2.fromScale(1, 1),
		ZIndex = 65,
		Parent = canvas,
	})
	skipButton.Activated:Connect(function()
		skip.skip = true
	end)

	local cards: { Card } = {}
	local hero = #results == 1
	if hero then
		table.insert(cards, makeCard(canvas, results[1], true, UDim2.fromScale(0.5, 0.47), 1))
	else
		local grid: Frame = create("Frame", {
			Name = "Grid",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.46),
			Size = UDim2.fromOffset(SMALL_CARD.X * 5 + 14 * 4, SMALL_CARD.Y * 2 + 16),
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
		for i, outcome in results do
			table.insert(cards, makeCard(grid, outcome, false, UDim2.fromScale(0.5, 0.5), i))
		end
	end

	-- Cards rise in.
	for i, card in cards do
		local s = create("UIScale", { Scale = 0.4, Parent = card.frame })
		task.delay((i - 1) * 0.03, function()
			UIUtil.tween(s, Theme.Motion.Pop, { Scale = 1 })
		end)
	end
	pause(0.35)

	-- Flip: commons first, rare ones get a beat and their own flash.
	for _, card in cards do
		if skip.skip then
			break
		end
		if card.order >= 4 then
			pause(0.35, skip)
			if skip.skip then
				break
			end
			local rarity = Config.Rarities[math.clamp(card.order, 1, #Config.Rarities)]
			card.flip()
			doFlash(rarity.GlowColor, if card.order >= 5 then 0.55 else 0.3, 0.6)
			Audio.PlayUI(if card.order >= 5 then "GachaLegendary" else "GachaRare")
			if card.order >= 5 and not hero then
				cameraShake(0.35, 0.35)
			end
			pause(0.3, skip)
		else
			card.flip()
			pause(FLIP_STAGGER, skip)
		end
	end
	for _, card in cards do
		card.flip(true)
	end
	skipButton:Destroy()

	-- Summary + continue ---------------------------------------------------------
	local summary = UIUtil.label({
		Name = "Summary",
		RichText = true,
		Text = string.format(
			'Dépensé <font color="#FFD680">%s</font>%s   ·   Solde <font color="#FFD680">%s</font>   ·   Garantie Épique dans %d',
			UIUtil.formatNumber(data.stardustSpent),
			if data.stardustRefunded > 0
				then string.format('   ·   Remboursé <font color="#FFD680">%s</font>', UIUtil.formatNumber(data.stardustRefunded))
				else "",
			UIUtil.formatNumber(data.newStardustTotal),
			math.max(0, Config.Gacha.PityThreshold - data.pityCounter)
		),
		TextSize = 16,
		TextColor3 = Colors.InkSoft,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -96),
		Size = UDim2.fromOffset(900, 22),
		TextTransparency = 1,
		ZIndex = 80,
		Parent = canvas,
	})
	UIUtil.tween(summary, Theme.Motion.Normal, { TextTransparency = 0 })

	local continueButton = Widgets.button({
		text = "Continuer",
		color = bestRarity.Color:Lerp(Colors.Panel, 0.4),
		size = Vector2.new(220, 50),
		anchor = Vector2.new(0.5, 1),
		position = UDim2.new(0.5, 0, 1, -32),
		textSize = 19,
		parent = canvas,
		z = 80,
	})
	local done = false
	local thread = coroutine.running()
	local function finish()
		if done then
			return
		end
		done = true
		task.spawn(thread)
	end
	UIUtil.bindButton(continueButton, finish)
	if options and options.autoContinue then
		continueButton.Text = "Continuer (auto)"
		task.delay(options.autoContinue, finish)
	end
	local keyConn = UserInputService.InputBegan:Connect(function(input, processed)
		if processed then
			return
		end
		if
			input.KeyCode == Enum.KeyCode.Space
			or input.KeyCode == Enum.KeyCode.Return
			or input.KeyCode == Enum.KeyCode.ButtonA
		then
			finish()
		end
	end)
	coroutine.yield()
	keyConn:Disconnect()

	-- Teardown ------------------------------------------------------------------
	spinConn:Disconnect()
	UIUtil.tween(backdrop, TweenInfo.new(0.4), { BackgroundTransparency = 1 })
	for _, card in cards do
		local s = card.frame:FindFirstChildOfClass("UIScale")
		if s then
			UIUtil.tween(s, TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.In), { Scale = 0 })
		end
	end
	UIUtil.tween(summary, TweenInfo.new(0.2), { TextTransparency = 1 })
	continueButton.Visible = false
	rays.Visible = false

	if camera then
		local back = TweenService:Create(camera, TweenInfo.new(0.7, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), {
			CFrame = savedCFrame,
			FieldOfView = savedFov,
		})
		back:Play()
		back.Completed:Wait()
		camera.CameraType = if savedType == Enum.CameraType.Scriptable then Enum.CameraType.Custom else savedType
	end
	gui:Destroy()
	UIBus.SetFocus("Gacha", false)
end

return GachaReveal
