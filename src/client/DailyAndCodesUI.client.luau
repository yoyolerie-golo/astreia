--!strict
--[[
	ASTREIA - Daily Login (7 days) & Promo Codes (V4 Phase 1)

	One window in the ASTREIA design system (Theme.DS via Modules/Ornate):
	night-blue glass, double gold frame, Merriweather caps title.
	  1. DAILY LOGIN - the 7-day streak from DailyLoginManager
	     (GetDailyLoginState / RequestClaimDailyLogin): 7 cards in a row
	     (UIListLayout, 8 px). Days 1-6: "Day N", glowing star, reward,
	     green/gold "Claimed" badge once collected. Day 7 "Gardien de l'Aube":
	     1.3x card, bright #FFD77A 2.5 px border, radial halo behind the crest.
	     Today's card glows and is clickable. A footer line shows the hovered
	     day's reward, the streak and the countdown.
	  2. PROMO CODES - dark rounded TextBox (75 %) + gold REDEEM (22 %)
	     -> RequestRedeemCode. Success: green flash, sparkles, toast.
	     Error: the box shakes, turns red, toast with the reason.

	Opens: automatically once per session when a reward is ready, from the
	daily chest HUD card (DailyChest.client), or UIBus.OpenPanel("DailyLogin").
	Closes: X, click outside, opening another panel.
	The server stays authoritative; this script only displays and requests.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any

local Modules = script.Parent:WaitForChild("Modules")
local ClientState = require(Modules:WaitForChild("ClientState"))
local Theme = require(Modules:WaitForChild("Theme"))
local UIUtil = require(Modules:WaitForChild("UIUtil"))
local UIBus = require(Modules:WaitForChild("UIBus"))
local Audio = require(Modules:WaitForChild("Audio"))
local Toast = require(Modules:WaitForChild("Toast"))
local Net = require(Modules:WaitForChild("Net"))
local Settings = require(Modules:WaitForChild("Settings"))
local Ornate = require(Modules:WaitForChild("Ornate"))

local create = UIUtil.create
local O = Ornate.Colors
local D = Theme.DS.Colors
local DSF = Theme.DS.Fonts
local F = Ornate.Fonts

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

ClientState.Start()

local PANEL_NAME: UIBus.PanelName = "DailyLogin"
-- Layout (Theme.DS art direction): one window, days block on top, promo block below.
local WIN_W, WIN_H = 800, 486
local CARD_W, CARD_H = 92, 150
local BIG_W, BIG_H = 120, 195 -- Day 7: 1.3x
local CARD_GAP = 8
local ROW_Y = 86
local PROMO_Y = 334
local PROMO_H = 128
local AUTO_OPEN_DELAY = 6

local CODE_ERRORS: { [string]: string } = {
	ERR_INVALID_CODE = "Code inconnu. Vérifie l'orthographe !",
	ERR_CODE_ALREADY_REDEEMED = "Tu as déjà utilisé ce code.",
	ERR_CODE_EXPIRED = "Ce code a expiré.",
	ERR_RATE_LIMITED = "Doucement ! Réessaie dans un instant.",
	ERR_COOLDOWN_ACTIVE = "Doucement ! Réessaie dans un instant.",
}

-- ============================================================================
-- State
-- ============================================================================

type DailyState = {
	CurrentDay: number,
	NextRewardDay: number,
	CanClaim: boolean,
	ClaimedToday: boolean,
	NextClaimAt: number,
	StreakExpiresAt: number,
	TotalClaims: number,
	Rewards: { any },
}

local state: DailyState? = nil
local isOpen = false
local claiming = false
local redeeming = false
local hoveredDay: number? = nil
local autoOpened = false
local lastClaimAt = 0
local lastFetchAt = 0

local function rewards(): { any }
	if state and state.Rewards and #state.Rewards > 0 then
		return state.Rewards
	end
	return Config.DailyLoginRewards or {}
end

local function formatDuration(seconds: number): string
	seconds = math.max(0, math.floor(seconds))
	local h = math.floor(seconds / 3600)
	local m = math.floor((seconds % 3600) / 60)
	if h > 0 then
		return string.format("%d h %02d", h, m)
	elseif m > 0 then
		return string.format("%d min %02d", m, seconds % 60)
	end
	return string.format("%d s", seconds)
end

-- "claimed" | "ready" | "waiting" | "upcoming"
local function dayStatus(day: number): string
	local s = state
	if not s then
		return "upcoming"
	end
	local cycleRestarts = s.NextRewardDay <= s.CurrentDay -- day 7 done, next cycle starts at 1
	if s.CanClaim then
		if day == s.NextRewardDay then
			return "ready"
		end
		if cycleRestarts then
			return "upcoming"
		end
		return if day <= s.CurrentDay then "claimed" else "upcoming"
	end
	if day <= s.CurrentDay then
		return "claimed"
	end
	if day == s.NextRewardDay and not cycleRestarts then
		return "waiting"
	end
	return "upcoming"
end

-- ============================================================================
-- GUI shell
-- ============================================================================

local screenGui: ScreenGui = create("ScreenGui", {
	Name = "AstreiaDailyAndCodes",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	DisplayOrder = 31,
	Enabled = false,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Parent = playerGui,
})

local backdrop: TextButton = create("TextButton", {
	Name = "Backdrop",
	AutoButtonColor = false,
	Text = "",
	BackgroundColor3 = Color3.fromRGB(4, 4, 16),
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	Parent = screenGui,
})

local canvas: Frame = create("Frame", {
	Name = "Canvas",
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	Parent = screenGui,
})
UIUtil.attachAutoScale(canvas)

local modal = Ornate.frame({
	Name = "DailyWindow",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.53),
	Size = UDim2.fromOffset(WIN_W, WIN_H),
	Parent = canvas,
})
local modalScale: UIScale = create("UIScale", { Parent = modal })

-- ============================================================================
-- Days block
-- ============================================================================

local daily = modal
Ornate.title(daily, "CONNEXION QUOTIDIENNE", 30, 18)
local closeButton = Ornate.closeButton(daily)

local row: Frame = create("Frame", {
	Name = "Days",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, ROW_Y),
	Size = UDim2.new(1, -40, 0, BIG_H),
	Parent = daily,
}, {
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		VerticalAlignment = Enum.VerticalAlignment.Bottom,
		Padding = UDim.new(0, CARD_GAP),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

local footer: TextLabel = create("TextLabel", {
	Name = "Footer",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, ROW_Y + BIG_H + 8),
	Size = UDim2.new(1, -80, 0, 36),
	FontFace = DSF.Body,
	RichText = true,
	Text = "",
	TextColor3 = D.Secondary,
	TextSize = 13,
	TextWrapped = true,
	ZIndex = 5,
	Parent = daily,
})

type Card = {
	day: number,
	button: TextButton,
	face: Frame,
	stroke: UIStroke,
	glow: Frame,
	dim: Frame,
	badge: TextLabel,
	check: Frame,
	status: TextLabel,
	scale: UIScale,
	big: boolean,
}
local cards: { Card } = {}

local function checkMark(parent: Instance, z: number): Frame
	local holder: Frame = create("Frame", {
		Name = "Check",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(26, 26),
		ZIndex = z,
		Parent = parent,
	})
	create("Frame", {
		BackgroundColor3 = O.GoldBright,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.32, 0.62),
		Size = UDim2.fromOffset(11, 4),
		Rotation = 45,
		ZIndex = z,
		Parent = holder,
	}, { UIUtil.corner(UDim.new(1, 0)) })
	create("Frame", {
		BackgroundColor3 = O.GoldBright,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.6, 0.48),
		Size = UDim2.fromOffset(22, 4),
		Rotation = -55,
		ZIndex = z,
		Parent = holder,
	}, { UIUtil.corner(UDim.new(1, 0)) })
	return holder
end

-- Star cluster icon (normal days) - more stars for bigger rewards.
local function starIcon(parent: Instance, center: UDim2, amount: number, z: number)
	local main = Ornate.star(parent, 46, Color3.fromRGB(236, 226, 255), 0, z)
	main.Position = center
	local extra = if amount >= 800 then 3 elseif amount >= 400 then 2 else 1
	local offsets = { Vector2.new(-20, -14), Vector2.new(20, 12), Vector2.new(18, -16) }
	for i = 1, extra do
		local s = Ornate.star(parent, 16, Color3.fromRGB(200, 220, 255), 0, z)
		s.Position = center + UDim2.fromOffset(offsets[i].X, offsets[i].Y)
	end
end

-- Day 7: winged crest (halo ring, two wings, crown points, central star).
local function crestIcon(parent: Instance, center: UDim2, z: number)
	local holder: Frame = create("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = center,
		Size = UDim2.fromOffset(96, 72),
		ZIndex = z,
		Parent = parent,
	})
	create("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.42),
		Size = UDim2.fromOffset(50, 50),
		ZIndex = z,
		Parent = holder,
	}, {
		UIUtil.corner(UDim.new(1, 0)),
		create("UIStroke", { Color = O.GoldBright, Thickness = 2, Transparency = 0.2 }),
	})
	for side = -1, 1, 2 do
		for i = 0, 2 do
			create("Frame", {
				BackgroundColor3 = Color3.new(1, 1, 1),
				AnchorPoint = Vector2.new(if side < 0 then 1 else 0, 0.5),
				Position = UDim2.new(0.5, side * 6, 0.5, -4 + i * 9),
				Size = UDim2.fromOffset(40 - i * 8, 13 - i * 2),
				Rotation = side * (-28 + i * 16),
				ZIndex = z,
				Parent = holder,
			}, {
				UIUtil.corner(UDim.new(1, 0)),
				create("UIGradient", {
					Color = ColorSequence.new(Color3.fromRGB(255, 255, 255), Color3.fromRGB(190, 226, 255)),
					Transparency = NumberSequence.new({
						NumberSequenceKeypoint.new(0, if side < 0 then 0.7 else 0.05),
						NumberSequenceKeypoint.new(1, if side < 0 then 0.05 else 0.7),
					}),
				}),
			})
		end
	end
	for i = -1, 1 do
		create("Frame", {
			BackgroundColor3 = O.GoldBright,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, i * 9, 0.08, if i == 0 then -3 else 0),
			Size = UDim2.fromOffset(7, 7),
			Rotation = 45,
			ZIndex = z,
			Parent = holder,
		})
	end
	local star = Ornate.star(holder, 34, Color3.fromRGB(255, 246, 220), 0, z + 1)
	star.Position = UDim2.fromScale(0.5, 0.45)
end

local function makeCard(reward: any, index: number)
	local day = reward.Day or index
	local big = day == 7 or reward.IsSpecial == true
	local w, h = if big then BIG_W else CARD_W, if big then BIG_H else CARD_H

	local button: TextButton = create("TextButton", {
		Name = "Day" .. day,
		AutoButtonColor = false,
		Text = "",
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(w, h),
		LayoutOrder = day,
		ZIndex = 4,
		Parent = row,
	})
	local scale = Ornate.hover(button)

	-- Halo behind the card (today's card, Day 7)
	local glow: Frame = create("Frame", {
		Name = "Glow",
		BackgroundColor3 = D.GoldBright,
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(1, 24, 1, 24),
		ZIndex = 3,
		Parent = button,
	}, {
		create("UICorner", { CornerRadius = UDim.new(0, 18) }),
		create("UIGradient", { Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.5, 0.25), NumberSequenceKeypoint.new(1, 1) }) }),
	})

	local face, stroke = Ornate.card({
		Name = "Face",
		Size = UDim2.fromScale(1, 1),
		ZIndex = 4,
		Parent = button,
	}, big)
	if big then
		face.BackgroundTransparency = 0.12
		create("UIGradient", {
			Color = ColorSequence.new(Color3.fromRGB(255, 236, 196), Color3.new(1, 1, 1)),
			Rotation = 90,
			Parent = face,
		})
	end

	create("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 10),
		Size = UDim2.new(1, 0, 0, if big then 24 else 20),
		FontFace = DSF.Title,
		Text = "Jour " .. day,
		TextColor3 = D.Title,
		TextSize = if big then 20 else 16,
		TextStrokeTransparency = 0.7,
		ZIndex = 6,
		Parent = face,
	})

	if big then
		-- Radial halo behind the crest
		create("ImageLabel", {
			Name = "RadialGlow",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0, 84),
			Size = UDim2.fromOffset(130, 130),
			Image = "rbxasset://textures/particles/sparkles_main.dds",
			ImageColor3 = D.GoldBright,
			ImageTransparency = 0.25,
			ZIndex = 5,
			Parent = face,
		})
		create("Frame", {
			BackgroundColor3 = D.GoldBright,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0, 84),
			Size = UDim2.fromOffset(96, 96),
			ZIndex = 5,
			Parent = face,
		}, {
			create("UICorner", { CornerRadius = UDim.new(1, 0) }),
			create("UIGradient", { Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.5, 0.5), NumberSequenceKeypoint.new(1, 1) }) }),
		})
		crestIcon(face, UDim2.new(0.5, 0, 0, 84), 6)
		create("TextLabel", {
			BackgroundTransparency = 1,
			Position = UDim2.new(0, 6, 0, 132),
			Size = UDim2.new(1, -12, 0, 40),
			FontFace = DSF.TitleBold,
			Text = "Gardien de l'Aube",
			TextColor3 = D.GoldBright,
			TextSize = 15,
			TextWrapped = true,
			TextStrokeTransparency = 0.7,
			ZIndex = 6,
			Parent = face,
		})
	else
		starIcon(face, UDim2.new(0.5, 0, 0, 66), reward.RewardStardust or 0, 6)
		create("TextLabel", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(0, 96),
			Size = UDim2.new(1, 0, 0, 20),
			FontFace = DSF.BodyBold,
			Text = UIUtil.formatNumber(reward.RewardStardust or 0),
			TextColor3 = D.Title,
			TextSize = 17,
			ZIndex = 6,
			Parent = face,
		})
		create("TextLabel", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(0, 115),
			Size = UDim2.new(1, 0, 0, 14),
			FontFace = DSF.Body,
			Text = if reward.RewardBoostLuck then "Stardust + Chance" else "Stardust",
			TextColor3 = D.Secondary,
			TextSize = 11,
			ZIndex = 6,
			Parent = face,
		})
	end

	local status: TextLabel = create("TextLabel", {
		Name = "Status",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 0, 1, -5),
		Size = UDim2.new(1, 0, 0, 14),
		FontFace = DSF.BodyBold,
		Text = "",
		TextColor3 = D.Secondary,
		TextSize = 11,
		ZIndex = 6,
		Parent = face,
	})

	-- Dim veil for claimed days, then the badge + check on top (stay bright)
	local dim: Frame = create("Frame", {
		Name = "Dim",
		BackgroundColor3 = D.WindowBottom,
		BackgroundTransparency = 0.45,
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		ZIndex = 8,
		Parent = face,
	}, { create("UICorner", { CornerRadius = Theme.DS.CardCorner }) })
	local badge: TextLabel = create("TextLabel", {
		Name = "Claimed",
		BackgroundColor3 = D.Claimed,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -8),
		Size = UDim2.fromOffset(72, 20),
		FontFace = DSF.BodyBold,
		Text = "Réclamé",
		TextColor3 = D.WindowBg,
		TextSize = 12,
		Visible = false,
		ZIndex = 9,
		Parent = button,
	}, {
		create("UICorner", { CornerRadius = UDim.new(1, 0) }),
		create("UIStroke", { Color = D.Gold, Thickness = 1.5, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }),
	})
	local check = checkMark(button, 9)
	check.Position = UDim2.new(1, -16, 0, if big then 46 else 40)

	-- Arch ornament on top of each card (reference art)
	create("Frame", {
		BackgroundColor3 = if big then D.GoldBright else D.Gold,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.fromOffset(9, 9),
		Rotation = 45,
		ZIndex = 9,
		Parent = button,
	})

	button.MouseEnter:Connect(function()
		hoveredDay = day
	end)
	button.MouseLeave:Connect(function()
		if hoveredDay == day then
			hoveredDay = nil
		end
	end)

	table.insert(cards, {
		day = day,
		button = button,
		face = face,
		stroke = stroke,
		glow = glow,
		dim = dim,
		badge = badge,
		check = check,
		status = status,
		scale = scale,
		big = big,
	})
end

local function buildCards()
	for _, card in cards do
		card.button:Destroy()
	end
	table.clear(cards)
	for i, reward in rewards() do
		makeCard(reward, i)
	end
end

-- ============================================================================
-- Promo codes block (inner card, thinner, under the days)
-- ============================================================================

local codes = Ornate.card({
	Name = "PromoCodes",
	Position = UDim2.fromOffset(24, PROMO_Y),
	Size = UDim2.new(1, -48, 0, PROMO_H),
	ZIndex = 4,
	Parent = modal,
}, false)
Ornate.heading(codes, "CODES PROMO", 22, 12)

local boxHolder: Frame = create("Frame", {
	Name = "BoxHolder",
	BackgroundColor3 = D.WindowBottom,
	BackgroundTransparency = 0.1,
	Position = UDim2.fromOffset(24, 56),
	Size = UDim2.new(0.75, -18, 0, 48),
	ZIndex = 5,
	Parent = codes,
}, { create("UICorner", { CornerRadius = UDim.new(0, 12) }) })
local boxStroke: UIStroke = create("UIStroke", {
	Color = D.CardStroke,
	Thickness = 1.5,
	ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	Parent = boxHolder,
})
local codeBox: TextBox = create("TextBox", {
	Name = "CodeBox",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(18, 0),
	Size = UDim2.new(1, -36, 1, 0),
	ClearTextOnFocus = false,
	FontFace = DSF.Body,
	PlaceholderText = "Entre un code ici...",
	PlaceholderColor3 = D.Muted,
	Text = "",
	TextColor3 = D.Title,
	TextSize = 19,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 6,
	Parent = boxHolder,
})
local redeemButton = Ornate.goldButton({
	text = "VALIDER",
	size = Vector2.new(150, 48),
	position = UDim2.new(1, -24, 0, 56),
	anchor = Vector2.new(1, 0),
	parent = codes,
	textSize = 21,
	z = 6,
})
redeemButton.Size = UDim2.new(0.22, -6, 0, 48)
Ornate.hover(redeemButton)
-- Soft gold glow behind REDEEM (a sibling, so it stays under the button)
create("Frame", {
	Name = "RedeemGlow",
	BackgroundColor3 = D.GoldBright,
	AnchorPoint = Vector2.new(1, 0.5),
	Position = UDim2.new(1, -16, 0, 80),
	Size = UDim2.new(0.22, 10, 0, 64),
	ZIndex = 5,
	Parent = codes,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 20) }),
	create("UIGradient", { Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.5, 0.55), NumberSequenceKeypoint.new(1, 1) }) }),
})

-- ============================================================================
-- Rendering
-- ============================================================================

local function luckText(value: number): string
	return (string.format("%.2f", value):gsub("0+$", ""):gsub("%.$", ""))
end

local function renderFooter()
	local s = state
	if not s then
		footer.Text = "Lecture des étoiles..."
		return
	end
	local now = ClientState.Now()
	local list = rewards()
	local focus = hoveredDay or s.NextRewardDay
	local reward = list[focus]
	local lines = {}
	if reward then
		local extras = {}
		if reward.RewardTitleId then
			local title = Config.TitlesById and Config.TitlesById[reward.RewardTitleId]
			table.insert(extras, "titre « " .. (if title then title.DisplayName else tostring(reward.RewardTitleId)) .. " »")
		end
		if reward.RewardBoostLuck and reward.RewardBoostLuck > 1 then
			table.insert(extras, "chance x" .. (luckText(reward.RewardBoostLuck):gsub("%.", ",")))
		end
		if reward.RewardBoostMutation and reward.RewardBoostMutation > 0 then
			table.insert(extras, string.format("+%d %% mutations", math.floor(reward.RewardBoostMutation * 100 + 0.5)))
		end
		local boostTime = if reward.RewardBoostDurationSeconds then " pendant " .. formatDuration(reward.RewardBoostDurationSeconds) else ""
		table.insert(lines, string.format(
			'<font color="#FFD77A">Jour %d</font> : %s Stardust%s%s',
			focus,
			UIUtil.formatNumber(reward.RewardStardust or 0),
			if #extras > 0 then ", " .. table.concat(extras, ", ") else "",
			if #extras > 0 then boostTime else ""
		))
	end
	local info
	if s.CanClaim then
		info = string.format('<font color="#FFD77A">Clique sur le Jour %d pour réclamer ta récompense !</font>', s.NextRewardDay)
	else
		info = "Prochaine récompense dans " .. formatDuration(s.NextClaimAt - now)
	end
	if s.CurrentDay > 0 and s.StreakExpiresAt > now then
		info ..= string.format("   ·   Série %d/7 (expire dans %s)", s.CurrentDay, formatDuration(s.StreakExpiresAt - now))
	end
	table.insert(lines, info)
	footer.Text = table.concat(lines, "\n")
end

local function renderCards()
	local now = ClientState.Now()
	for _, card in cards do
		local status = dayStatus(card.day)
		local claimed = status == "claimed"
		local ready = status == "ready"
		card.dim.Visible = claimed
		card.badge.Visible = claimed
		card.check.Visible = claimed
		card.button.Active = ready and not claiming
		if claimed then
			card.status.Text = ""
		elseif ready then
			card.status.Text = if claiming then "..." else "Réclamer !"
			card.status.TextColor3 = D.GoldBright
		elseif status == "waiting" and state then
			card.status.Text = "dans " .. formatDuration(state.NextClaimAt - now)
			card.status.TextColor3 = D.Secondary
		else
			card.status.Text = ""
		end
		Ornate.setHighlight(card.stroke, (ready or card.big) and not claimed)
		card.glow.BackgroundTransparency = if ready then 0.1 elseif card.big and not claimed then 0.4 else 1
	end
end

local function render()
	renderCards()
	renderFooter()
end

-- ============================================================================
-- Data
-- ============================================================================

local function fetchState(force: boolean?): boolean
	local nowClock = os.clock()
	if not force and (nowClock - lastFetchAt) < 1.1 then
		return false
	end
	lastFetchAt = nowClock
	local response = Net.invoke("GetDailyLoginState", nil, 10)
	if response.ok and response.data then
		state = response.data
		if #cards ~= #rewards() then
			buildCards()
		end
		render()
		return true
	end
	return false
end

-- ============================================================================
-- Effects
-- ============================================================================

local function burstAt(parent: GuiObject, color: Color3, count: number)
	if Settings.reducedMotion() then
		return
	end
	for i = 1, count do
		local s = Ornate.star(parent, math.random(10, 18), color, math.random(0, 45), 20)
		s.Position = UDim2.fromScale(0.5, 0.5)
		local a = (i / count) * math.pi * 2 + math.random() * 0.3
		local d = math.random(50, 110)
		UIUtil.tween(s, TweenInfo.new(0.75, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
			Position = UDim2.new(0.5, math.cos(a) * d, 0.5, math.sin(a) * d),
			Size = UDim2.fromOffset(3, 3),
			Rotation = math.random(-120, 120),
		})
		task.delay(0.78, function()
			s:Destroy()
		end)
	end
end

local function shake(target: GuiObject)
	local base = target.Position
	if Settings.reducedMotion() then
		return
	end
	task.spawn(function()
		for _, dx in { -10, 9, -7, 5, -3, 0 } do
			target.Position = base + UDim2.fromOffset(dx, 0)
			task.wait(0.04)
		end
		target.Position = base
	end)
end

local function flashBox(color: Color3)
	boxStroke.Color = color
	boxStroke.Thickness = 2.6
	task.delay(1.4, function()
		UIUtil.tween(boxStroke, Theme.Motion.Slow, { Color = D.CardStroke, Thickness = 1.5 })
	end)
end

local function cardCenter(card: Card): Vector2
	return card.button.AbsolutePosition + card.button.AbsoluteSize / 2
end

-- ============================================================================
-- Day 7 mini-cinematic: wings unfold, golden beam on the player, title banner
-- ============================================================================

local close: (instant: boolean?) -> () -- assigned in Open / close below

local function playDay7Cinematic(boostText: string)
	local reduced = Settings.reducedMotion()
	local gui: ScreenGui = create("ScreenGui", {
		Name = "AstreiaDawnKeeper",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 61,
		Parent = playerGui,
	})
	local veil: Frame = create("Frame", {
		BackgroundColor3 = Color3.fromRGB(8, 6, 20),
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Parent = gui,
	}, {
		create("UIGradient", {
			Rotation = 90,
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.1),
				NumberSequenceKeypoint.new(0.35, 0.85),
				NumberSequenceKeypoint.new(0.65, 0.85),
				NumberSequenceKeypoint.new(1, 0.1),
			}),
		}),
	})
	local stage: Frame = create("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = gui })
	UIUtil.attachAutoScale(stage)

	-- Rotating light rays behind the crest
	local rays: Frame = create("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.36),
		Size = UDim2.fromOffset(520, 520),
		Parent = stage,
	})
	for i = 1, 10 do
		create("Frame", {
			BackgroundColor3 = O.GoldBright,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.new(1, 0, 0, 10),
			Rotation = i * 18,
			BackgroundTransparency = 0.2,
			Parent = rays,
		}, {
			create("UIGradient", {
				Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 1),
					NumberSequenceKeypoint.new(0.5, 0.35),
					NumberSequenceKeypoint.new(1, 1),
				}),
			}),
		})
	end
	local raysScale: UIScale = create("UIScale", { Scale = 0, Parent = rays })

	local crestHolder: Frame = create("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.36),
		Size = UDim2.fromOffset(96, 72),
		Parent = stage,
	})
	local crestScale: UIScale = create("UIScale", { Scale = 0, Parent = crestHolder })
	crestIcon(crestHolder, UDim2.fromScale(0.5, 0.5), 3)
	-- Fold the wings, then unfold them
	local wings = {}
	for _, d in crestHolder:GetDescendants() do
		if d:IsA("Frame") and d.Rotation ~= 0 and math.abs(d.Rotation) ~= 45 then
			table.insert(wings, { frame = d, rotation = d.Rotation, size = d.Size })
			if not reduced then
				d.Rotation = 0
				d.Size = UDim2.fromOffset(4, d.Size.Y.Offset)
			end
		end
	end

	local titleGroup: CanvasGroup = create("CanvasGroup", {
		Name = "TitleGroup",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0.58, 0),
		Size = UDim2.fromOffset(760, 128),
		GroupTransparency = 1,
		ZIndex = 5,
		Parent = stage,
	})
	Ornate.title(titleGroup, "GARDIEN DE L'AUBE", 58, 0, 5)
	create("TextLabel", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 92),
		Size = UDim2.fromOffset(760, 26),
		FontFace = F.Serif,
		Text = "Titre débloqué" .. (if boostText ~= "" then "  ·  " .. boostText else ""),
		TextColor3 = O.Ink,
		TextSize = 20,
		ZIndex = 5,
		Parent = titleGroup,
	})

	-- Golden beam on the player (local only)
	local beam: BasePart? = nil
	local character = player.Character
	local rootPart = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if rootPart then
		local height = 160
		local p: Part = create("Part", {
			Name = "DawnBeam",
			Anchored = true,
			CanCollide = false,
			CanQuery = false,
			CanTouch = false,
			CastShadow = false,
			Material = Enum.Material.Neon,
			Color = Color3.fromRGB(255, 226, 150),
			Transparency = 0.25,
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(height, 0.2, 0.2),
			CFrame = CFrame.new(rootPart.Position + Vector3.new(0, height / 2 - 3, 0)) * CFrame.Angles(0, 0, math.rad(90)),
			Parent = Workspace,
		})
		create("PointLight", { Color = Color3.fromRGB(255, 220, 150), Range = 24, Brightness = 3, Parent = p })
		local attachment = create("Attachment", { Position = Vector3.new(-height / 2 + 3, 0, 0), Parent = p })
		local emitter: ParticleEmitter = create("ParticleEmitter", {
			Texture = "rbxasset://textures/particles/sparkles_main.dds",
			Color = ColorSequence.new(Color3.fromRGB(255, 240, 190), Color3.fromRGB(255, 200, 120)),
			LightEmission = 1,
			Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.6), NumberSequenceKeypoint.new(1, 0) }),
			Lifetime = NumberRange.new(1, 1.8),
			Speed = NumberRange.new(4, 9),
			SpreadAngle = Vector2.new(180, 180),
			Rate = 0,
			Parent = attachment,
		})
		TweenService:Create(p, TweenInfo.new(0.5, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), { Size = Vector3.new(height, 5, 5) }):Play()
		emitter:Emit(if reduced then 20 else 70)
		beam = p
	end

	Audio.PlayStinger("MythicAwaken")
	UIUtil.tween(veil, TweenInfo.new(0.4), { BackgroundTransparency = 0.25 })
	UIUtil.tween(raysScale, TweenInfo.new(0.8, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), { Scale = 1 })
	UIUtil.tween(crestScale, TweenInfo.new(0.7, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 2.8 })
	task.delay(if reduced then 0 else 0.45, function()
		for _, w in wings do
			UIUtil.tween(w.frame, TweenInfo.new(0.7, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Rotation = w.rotation, Size = w.size })
		end
	end)
	task.delay(0.6, function()
		UIUtil.tween(titleGroup, TweenInfo.new(0.6), { GroupTransparency = 0 })
	end)
	local spin = 0
	local alive = true
	task.spawn(function()
		while alive and not reduced do
			spin += 0.6
			rays.Rotation = spin
			task.wait()
		end
	end)

	task.delay(if reduced then 2.5 else 4.2, function()
		local fade = TweenInfo.new(0.6)
		UIUtil.tween(veil, fade, { BackgroundTransparency = 1 })
		UIUtil.tween(crestScale, fade, { Scale = 0 })
		UIUtil.tween(raysScale, fade, { Scale = 0 })
		UIUtil.tween(titleGroup, fade, { GroupTransparency = 1 })
		if beam then
			TweenService:Create(beam, fade, { Transparency = 1, Size = Vector3.new(beam.Size.X, 0.2, 0.2) }):Play()
		end
		task.wait(0.65)
		alive = false
		gui:Destroy()
		if beam then
			beam:Destroy()
		end
	end)
end

-- ============================================================================
-- Actions
-- ============================================================================

local function claim(card: Card)
	if claiming or dayStatus(card.day) ~= "ready" then
		return
	end
	claiming = true
	lastClaimAt = os.clock()
	-- Signal DailyChest.client not to fire a duplicate toast/celebration for this UI claim.
	playerGui:SetAttribute("AstreiaDailyUIClaimAt", lastClaimAt)
	renderCards()
	local response = Net.invoke("RequestClaimDailyLogin", nil, 10)
	claiming = false
	if response.ok and response.data then
		lastClaimAt = os.clock()
		playerGui:SetAttribute("AstreiaDailyUIClaimAt", lastClaimAt)
		local data = response.data
		Audio.PlayUI("Gain", if data.isSpecialDay7 then 0.9 else 1.1)
		if data.isSpecialDay7 then
			Audio.PlayStinger("RareDiscovery")
		end
		-- Card flip: squash, swap to claimed, unsquash
		if not Settings.reducedMotion() then
			local squash = TweenService:Create(card.scale, TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Scale = 0.75 })
			squash:Play()
			squash.Completed:Wait()
		end
		burstAt(card.button, if data.isSpecialDay7 then O.GoldBright else Color3.fromRGB(230, 220, 255), if data.isSpecialDay7 then 26 else 14)
		UIUtil.tween(card.scale, Theme.Motion.Pop, { Scale = 1 })
		UIBus.FlyToHud:Fire("Stardust", cardCenter(card), O.GoldBright)

		local parts = { string.format("Jour %d : +%s Stardust", data.claimedDay, UIUtil.formatNumber(data.stardustEarned)) }
		if data.unlockedTitleId then
			local title = Config.TitlesById and Config.TitlesById[data.unlockedTitleId]
			table.insert(parts, "titre « " .. (if title then title.DisplayName else tostring(data.unlockedTitleId)) .. " » débloqué")
		end
		if data.grantedBoost then
			table.insert(parts, "boost « " .. tostring(data.grantedBoost.Label) .. " » actif")
		end
		Toast.show(table.concat(parts, " · "), if data.isSpecialDay7 then "Rare" else "Success", 5)
		if data.isSpecialDay7 then
			local boostText = ""
			local boost = data.grantedBoost
			if boost then
				local bits = {}
				if boost.LuckMultiplier and boost.LuckMultiplier > 1 then
					table.insert(bits, "Chance ×" .. string.gsub(string.format("%.2f", boost.LuckMultiplier):gsub("0+$", ""):gsub("%.$", ""), "%.", ","))
				end
				if boost.MutationBonus and boost.MutationBonus > 0 then
					table.insert(bits, string.format("+%d %% mutations", math.floor(boost.MutationBonus * 100 + 0.5)))
				end
				local left = boost.ExpiresAt - ClientState.Now()
				if left > 0 then
					table.insert(bits, "pendant " .. formatDuration(left))
				end
				boostText = table.concat(bits, " ")
			end
			task.delay(0.9, function()
				close()
				playDay7Cinematic(boostText)
			end)
		end
		if state then
			state.CanClaim = false
			state.ClaimedToday = true
			state.CurrentDay = data.claimedDay
			state.NextClaimAt = data.nextClaimAt
		end
		render()
		task.delay(1.2, fetchState)
	else
		if response.errorCode == "ERR_DAILY_NOT_READY" then
			Toast.show("Ta récompense n'est pas encore prête.", "Info", 3)
		else
			Toast.fromError(response)
		end
		fetchState()
	end
end

local function redeem()
	if redeeming then
		return
	end
	local code = string.upper((string.gsub(codeBox.Text, "^%s*(.-)%s*$", "%1")))
	if code == "" then
		shake(boxHolder)
		flashBox(O.Danger)
		Audio.PlayUI("Denied")
		return
	end
	redeeming = true
	redeemButton.Text = "..."
	local response = Net.invoke("RequestRedeemCode", { code = code }, 10)
	redeeming = false
	redeemButton.Text = "VALIDER"
	if response.ok and response.data then
		local data = response.data
		codeBox.Text = ""
		flashBox(O.Success)
		burstAt(boxHolder, O.GoldBright, 18)
		Audio.PlayUI("Gain", 1.2)
		UIBus.FlyToHud:Fire("Stardust", boxHolder.AbsolutePosition + boxHolder.AbsoluteSize / 2, O.GoldBright)
		local parts = { string.format("Code %s : +%s Stardust", tostring(data.code), UIUtil.formatNumber(data.stardustEarned or 0)) }
		if data.unlockedTitleId then
			local title = Config.TitlesById and Config.TitlesById[data.unlockedTitleId]
			table.insert(parts, "titre « " .. (if title then title.DisplayName else tostring(data.unlockedTitleId)) .. " »")
		end
		if data.grantedBoost then
			table.insert(parts, "boost « " .. tostring(data.grantedBoost.Label) .. " »")
		end
		Toast.show(table.concat(parts, " · "), "Success", 5)
	else
		shake(boxHolder)
		flashBox(O.Danger)
		Audio.PlayUI("Denied")
		local copy = CODE_ERRORS[response.errorCode or ""]
		if copy then
			Toast.show(copy, "Warning", 3)
		else
			Toast.fromError(response)
		end
	end
end

-- ============================================================================
-- Open / close
-- ============================================================================

local blur: BlurEffect? = nil
local function setBlur(on: boolean, instant: boolean?)
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	if not blur or blur.Parent ~= camera then
		blur = create("BlurEffect", { Name = "AstreiaDailyBlur", Size = 0, Parent = camera })
	end
	local b = blur :: BlurEffect
	if instant then
		b.Size = if on then 10 else 0
	else
		UIUtil.tween(b, Theme.Motion.Normal, { Size = if on then 10 else 0 })
	end
end


local function open()
	if isOpen or UIBus.IsFocused() then
		return
	end
	-- Close the other panels first: our own CloseAllPanels listener ignores it while closed.
	UIBus.CloseAllPanels:Fire()
	isOpen = true
	UIBus.PanelStateChanged:Fire(PANEL_NAME, true)
	Audio.PlayUI("Open", 1.05)
	screenGui.Enabled = true
	if #cards == 0 then
		buildCards()
	end
	render()
	setBlur(true)
	backdrop.BackgroundTransparency = 1
	UIUtil.tween(backdrop, Theme.Motion.Normal, { BackgroundTransparency = 0.45 })
	if Settings.reducedMotion() then
		modalScale.Scale = 1
	else
		modalScale.Scale = 0.86
		modal.Position = UDim2.fromScale(0.5, 0.56)
		UIUtil.tween(modalScale, Theme.Motion.Pop, { Scale = 1 })
		UIUtil.tween(modal, Theme.Motion.Normal, { Position = UDim2.fromScale(0.5, 0.53) })
		-- Cards rise one after another
		for i, card in cards do
			card.scale.Scale = 0.6
			task.delay(0.08 + i * 0.05, function()
				UIUtil.tween(card.scale, Theme.Motion.Pop, { Scale = 1 })
			end)
		end
	end
	task.spawn(fetchState)
end

close = function(instant: boolean?)
	if not isOpen then
		if instant and screenGui.Enabled then
			screenGui.Enabled = false
			setBlur(false, true)
		end
		return
	end
	isOpen = false
	codeBox:ReleaseFocus()
	if instant then
		setBlur(false, true)
		backdrop.BackgroundTransparency = 1
		screenGui.Enabled = false
	else
		Audio.PlayUI("Close")
		setBlur(false)
		UIUtil.tween(backdrop, Theme.Motion.Normal, { BackgroundTransparency = 1 })
		UIUtil.tween(modalScale, Theme.Motion.Normal, { Scale = 0.9 })
		task.delay(0.2, function()
			if not isOpen then
				screenGui.Enabled = false
			end
		end)
	end
	UIBus.PanelStateChanged:Fire(PANEL_NAME, false)
end

-- ============================================================================
-- Wiring
-- ============================================================================

UIUtil.bindButton(closeButton, function()
	close(false)
end)
UIUtil.bindButton(redeemButton, redeem)
backdrop.Activated:Connect(function()
	close(false)
end)
codeBox.FocusLost:Connect(function(enterPressed)
	if enterPressed then
		redeem()
	end
end)
codeBox:GetPropertyChangedSignal("Text"):Connect(function()
	local upper = string.upper(codeBox.Text)
	if #upper > 24 then
		upper = string.sub(upper, 1, 24)
	end
	if upper ~= codeBox.Text then
		codeBox.Text = upper
	end
end)

-- Card clicks are wired once the cards exist (they are rebuilt from server data).
local function wireCards()
	for _, card in cards do
		if not card.button:GetAttribute("Wired") then
			card.button:SetAttribute("Wired", true)
			card.button.Activated:Connect(function()
				local status = dayStatus(card.day)
				if status == "ready" then
					claim(card)
				elseif status == "waiting" and state then
					Toast.show("Reviens dans " .. formatDuration(state.NextClaimAt - ClientState.Now()) .. " pour le Jour " .. card.day .. ".", "Info", 3)
				end
			end)
		end
	end
end
row.ChildAdded:Connect(function()
	task.defer(wireCards)
end)

UIBus.OpenPanel:Connect(function(name)
	if name == PANEL_NAME then
		open()
	end
end)
UIBus.TogglePanel:Connect(function(name)
	if name == PANEL_NAME then
		if isOpen then
			close(false)
		else
			open()
		end
	elseif isOpen and not UIBus.IsFocused() then
		close(true)
	end
end)
UIBus.PanelStateChanged:Connect(function(name, panelOpen)
	if panelOpen and name ~= PANEL_NAME and isOpen then
		close(true)
	end
end)
UIBus.CloseAllPanels:Connect(function()
	close(true)
end)

-- The 3D chest (DailyRewardShrine) claims through the same manager: resync
-- only if it did not just come from our own claim() button (avoids double fetch < 1s).
ClientState.ProfileChanged:Connect(function(_, reason)
	if reason == "ClaimDailyLogin" or reason == "DailyReward" then
		if os.clock() - lastClaimAt < 2.0 then
			return
		end
		task.delay(1.1, fetchState)
	end
end)

UserInputService.InputBegan:Connect(function(input, processed)
	if processed or not isOpen then
		return
	end
	if input.KeyCode == Enum.KeyCode.Escape or input.KeyCode == Enum.KeyCode.ButtonB then
		close()
	end
end)

-- Tick: countdowns + refetch when a reward becomes ready
task.spawn(function()
	while true do
		task.wait(1)
		local s = state
		if s and not s.CanClaim and s.NextClaimAt > 0 and ClientState.Now() >= s.NextClaimAt then
			fetchState()
		elseif isOpen then
			render()
		end
	end
end)

-- Auto-open once per session when a reward is waiting.
task.spawn(function()
	ClientState.WaitForProfile(30)
	task.wait(AUTO_OPEN_DELAY)
	if not fetchState() then
		task.wait(3)
		fetchState()
	end
	local deadline = os.clock() + 60
	while not autoOpened and os.clock() < deadline do
		local s = state
		if s and s.CanClaim and not UIBus.IsFocused() then
			autoOpened = true
			open()
			break
		elseif s and not s.CanClaim then
			break
		end
		task.wait(2)
	end
end)
