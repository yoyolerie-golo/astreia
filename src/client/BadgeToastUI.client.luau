--!strict
--[[
	ASTREIA - Badge Toast UI (V5 Phase 13)
	Golden ornate banner notifications for Roblox Badges ("BadgeUnlocked"):
	  - Strict FIFO queue so badges display one-by-one with zero overlap
	  - Ornate.frame (420x84), slides smoothly from top to Y = 64
	  - Left golden medallion with Ornate.star, right text stack:
	    "BADGE DEBLOQUE" (Merriweather gold), badge name (bold), description (GothamMedium)
	  - Subtle golden sheen sweep (skipped if Settings.reducedMotion())
	  - Discrete chime via Audio.PlayUI, holds 4.5s, exits smoothly
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local Modules = script.Parent:WaitForChild("Modules")
local Theme = require(Modules:WaitForChild("Theme"))
local UIUtil = require(Modules:WaitForChild("UIUtil"))
local Audio = require(Modules:WaitForChild("Audio"))
local Settings = require(Modules:WaitForChild("Settings"))
local Ornate = require(Modules:WaitForChild("Ornate"))

local create = UIUtil.create
local D = Theme.DS.Colors
local DSF = Theme.DS.Fonts

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui")

local BadgeUnlockedEvent = Remotes.GetEvent("BadgeUnlocked")

-- ============================================================================
-- Constants & Queue State
-- ============================================================================

local BANNER_W = 420
local BANNER_H = 84
local HIDDEN_Y = -108
local VISIBLE_Y = 64
local HOLD_SECONDS = 4.5
local MAX_QUEUE_SIZE = 12

local queue: { Types.BadgeUnlockedPayload } = {}
local isDisplaying = false

-- ============================================================================
-- GUI Shell
-- ============================================================================

local screenGui: ScreenGui = create("ScreenGui", {
	Name = "AstreiaBadgeToast",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	DisplayOrder = 36,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Parent = playerGui,
})

local canvas: Frame = create("Frame", {
	Name = "Canvas",
	BackgroundTransparency = 1,
	Parent = screenGui,
})
UIUtil.attachAutoScale(canvas)

-- ============================================================================
-- Banner Display
-- ============================================================================

local function showSingleBadge(payload: Types.BadgeUnlockedPayload)
	local reduced = Settings.reducedMotion()

	local holder: CanvasGroup = create("CanvasGroup", {
		Name = "BadgeBannerHolder",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, if reduced then VISIBLE_Y else HIDDEN_Y),
		Size = UDim2.fromOffset(BANNER_W, BANNER_H),
		GroupTransparency = if reduced then 1 else 0.15,
		ZIndex = 4,
		Parent = canvas,
	})

	local banner: Frame = Ornate.frame({
		Name = "BadgeBanner",
		BackgroundTransparency = 0.08,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 4,
		Parent = holder,
	}, { corners = false })

	-- Make the outer border shine gold for badge celebration
	local outerStroke = banner:FindFirstChild("OuterStroke") :: UIStroke?
	if outerStroke then
		outerStroke.Thickness = 2.4
		outerStroke.Transparency = 0.05
	end

	-- Inner clipped sheen layer for subtle golden light sweep
	local sheenClip: Frame = create("Frame", {
		Name = "SheenClip",
		BackgroundTransparency = 1,
		ClipsDescendants = true,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 5,
		Parent = banner,
	}, { create("UICorner", { CornerRadius = Theme.DS.WindowCorner }) })

	local sheenBar: Frame = create("Frame", {
		Name = "Sheen",
		BackgroundColor3 = D.GoldLight,
		BackgroundTransparency = 0.72,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(-0.25, 0, 0.5, 0),
		Size = UDim2.fromOffset(88, BANNER_H * 2),
		Rotation = 22,
		Visible = not reduced,
		ZIndex = 5,
		Parent = sheenClip,
	}, {
		create("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.5, 0.25),
				NumberSequenceKeypoint.new(1, 1),
			}),
		}),
	})

	-- Left golden medallion with Ornate.star
	local medallion: Frame = create("Frame", {
		Name = "Medallion",
		BackgroundColor3 = D.WindowBottom,
		BackgroundTransparency = 0.05,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 14, 0.5, 0),
		Size = UDim2.fromOffset(54, 54),
		ZIndex = 7,
		Parent = banner,
	}, {
		create("UICorner", { CornerRadius = UDim.new(1, 0) }),
		create("UIStroke", {
			Color = D.GoldBright,
			Thickness = 2.2,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
		create("UIGradient", {
			Color = ColorSequence.new(Color3.fromRGB(38, 52, 92), D.WindowBottom),
			Rotation = 90,
		}),
	})

	local medallionStar = Ornate.star(medallion, 34, D.GoldBright, 0, 8)
	medallionStar.Position = UDim2.fromScale(0.5, 0.5)

	-- Right text stack
	create("TextLabel", {
		Name = "OverTitle",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(80, 9),
		Size = UDim2.new(1, -94, 0, 15),
		FontFace = DSF.TitleBold,
		Text = "BADGE DÉBLOQUÉ",
		TextColor3 = D.GoldBright,
		TextSize = 11,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 8,
		Parent = banner,
	})

	create("TextLabel", {
		Name = "BadgeName",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(80, 24),
		Size = UDim2.new(1, -94, 0, 22),
		FontFace = DSF.TitleBold,
		Text = tostring(payload.displayName or "Badge d'Astreia"),
		TextColor3 = D.Title,
		TextSize = 17,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 8,
		Parent = banner,
	})

	create("TextLabel", {
		Name = "Description",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(80, 47),
		Size = UDim2.new(1, -94, 0, 30),
		FontFace = DSF.Body,
		Text = tostring(payload.description or ""),
		TextColor3 = D.Secondary,
		TextSize = 11,
		TextWrapped = true,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		ZIndex = 8,
		Parent = banner,
	})

	-- Play discrete chime
	Audio.PlayUI("Gain", 1.18)

	-- Enter animation
	local enterTween = UIUtil.tween(
		holder,
		TweenInfo.new(0.45, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
		{
			Position = UDim2.new(0.5, 0, 0, VISIBLE_Y),
			GroupTransparency = 0,
		}
	)
	enterTween.Completed:Wait()

	-- Subtle golden sheen sweep
	if not reduced and sheenBar.Parent then
		UIUtil.tween(
			sheenBar,
			TweenInfo.new(1.05, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut),
			{ Position = UDim2.new(1.3, 0, 0.5, 0) }
		)
	end

	task.wait(HOLD_SECONDS)

	-- Exit animation
	if holder.Parent then
		local exitTween = UIUtil.tween(
			holder,
			TweenInfo.new(0.4, Enum.EasingStyle.Quint, Enum.EasingDirection.In),
			{
				Position = UDim2.new(0.5, 0, 0, if reduced then VISIBLE_Y else HIDDEN_Y),
				GroupTransparency = 1,
			}
		)
		exitTween.Completed:Wait()
		if holder.Parent then
			holder:Destroy()
		end
	end
end

local function processQueue()
	if isDisplaying then
		return
	end
	isDisplaying = true

	task.spawn(function()
		while #queue > 0 and screenGui.Parent do
			local nextPayload = table.remove(queue, 1)
			if nextPayload then
				showSingleBadge(nextPayload)
				if #queue > 0 then
					task.wait(0.25)
				end
			end
		end
		isDisplaying = false
	end)
end

-- ============================================================================
-- Wiring
-- ============================================================================

BadgeUnlockedEvent.OnClientEvent:Connect(function(payload: Types.BadgeUnlockedPayload)
	if type(payload) ~= "table" then
		return
	end
	if #queue >= MAX_QUEUE_SIZE then
		table.remove(queue, 1)
	end
	table.insert(queue, payload)
	processQueue()
end)
