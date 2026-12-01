--!strict
--[[
	ASTREIA - Secure trading UI (V4 Phase 2)
	Wired to TradeManager (NetworkContract Domain J). The server is the only
	authority: every change goes through a RemoteFunction and the window is
	redrawn from TradeStateChanged snapshots.

	Sending: walk up to another player -> ProximityPrompt "Échanger" [T]
	         -> RequestTradeInvite.
	Receiving: a small ornate card slides in at the top right
	         "<Name> wants to trade with you" + 30 s bar + Accept / Decline
	         -> RequestTradeRespond.
	Window "CELESTIAL TRADE" (Theme.DS via Ornate, like the reference art):
	  - two symmetric columns YOUR OFFER / THEIR OFFER: round gold-rimmed
	    avatar + name, a 3 x 3 grid of dark square cells (the first
	    Config.Trading.MaxItemsPerSide are usable). Items: border in their
	    mutation colour (Astral cyan, Celestial gold...) or rarity colour
	    (Mythic violet...), name at the bottom, gold padlock top-right once
	    that side has accepted. Empty cells show a faint constellation;
	  - a Stardust bar under each grid (yours is editable);
	  - round gold VS badge between the columns;
	  - bottom centre: glowing pill ACCEPT OFFER -> WAITING... ->
	    CONFIRM (2s) -> CONFIRM (1s) -> CONFIRM -> CONFIRMED (anti-scam delay
	    from confirmUnlockAt), discreet Decline next to it (= cancel).
	  Clicking one of your empty cells opens your bag inside your column;
	  clicking an offered star removes it.
	Any change re-sends the whole offer (RequestTradeUpdateOffer); the server
	then resets both "accepted" flags, which the UI shows immediately.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local Remotes = require(Shared:WaitForChild("Remotes"))

local Modules = script.Parent:WaitForChild("Modules")
local ClientState = require(Modules:WaitForChild("ClientState"))
local Theme = require(Modules:WaitForChild("Theme"))
local UIUtil = require(Modules:WaitForChild("UIUtil"))
local UIBus = require(Modules:WaitForChild("UIBus"))
local Audio = require(Modules:WaitForChild("Audio"))
local Toast = require(Modules:WaitForChild("Toast"))
local Net = require(Modules:WaitForChild("Net"))
local Settings = require(Modules:WaitForChild("Settings"))
local Widgets = require(Modules:WaitForChild("Widgets"))
local Ornate = require(Modules:WaitForChild("Ornate"))

local create = UIUtil.create
local O = Ornate.Colors
local F = Ornate.Fonts

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

ClientState.Start()

local TRADING = Config.Trading or {}
local MAX_ITEMS: number = TRADING.MaxItemsPerSide or 6
local MAX_STARDUST: number = TRADING.MaxStardustOffer or 50000
local SLOT = 82 -- grid cell size (same as CELL below), used by the constellation art

-- ============================================================================
-- Helpers
-- ============================================================================

local function starCfg(id: string): any
	return Config.StarsById[id]
end

local function rarityOf(star: any): any
	return star and Config.RaritiesById[star.Rarity]
end

local function headshot(userId: number): string
	if userId <= 0 then
		return ""
	end
	return string.format("rbxthumb://type=AvatarHeadShot&id=%d&w=150&h=150", userId)
end

-- Faint constellation drawn in an empty slot (dots + connecting lines).
local CONSTELLATIONS = {
	{ Vector2.new(0.2, 0.3), Vector2.new(0.4, 0.4), Vector2.new(0.55, 0.35), Vector2.new(0.7, 0.55), Vector2.new(0.6, 0.75), Vector2.new(0.8, 0.8) },
	{ Vector2.new(0.25, 0.7), Vector2.new(0.4, 0.45), Vector2.new(0.55, 0.6), Vector2.new(0.75, 0.3) },
	{ Vector2.new(0.2, 0.5), Vector2.new(0.35, 0.3), Vector2.new(0.55, 0.45), Vector2.new(0.7, 0.3), Vector2.new(0.8, 0.6) },
}

local function constellation(parent: Instance, index: number, z: number)
	local pts = CONSTELLATIONS[(index - 1) % #CONSTELLATIONS + 1]
	local holder: Frame = create("Frame", { Name = "Constellation", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), ZIndex = z, Parent = parent })
	local function abs(p: Vector2): Vector2
		return p * (SLOT - 8)
	end
	for i, p in pts do
		create("Frame", {
			BackgroundColor3 = O.GoldBright,
			BackgroundTransparency = 0.35,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(p.X, p.Y),
			Size = UDim2.fromOffset(5, 5),
			ZIndex = z + 1,
			Parent = holder,
		}, { UIUtil.corner(UDim.new(1, 0)) })
		local nextP = pts[i + 1]
		if nextP then
			local a, b = abs(p), abs(nextP)
			local mid = (a + b) / 2
			local d = b - a
			create("Frame", {
				BackgroundColor3 = O.Gold,
				BackgroundTransparency = 0.6,
				BorderSizePixel = 0,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromOffset(mid.X + 4, mid.Y + 4),
				Size = UDim2.fromOffset(d.Magnitude, 1),
				Rotation = math.deg(math.atan2(d.Y, d.X)),
				ZIndex = z,
				Parent = holder,
			})
		end
	end
end

-- Gold padlock (shackle ring + body).
local function padlock(parent: Instance, z: number): Frame
	local holder: Frame = create("Frame", {
		Name = "Padlock",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -5, 0, 5),
		Size = UDim2.fromOffset(20, 24),
		ZIndex = z,
		Parent = parent,
	})
	create("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.fromOffset(13, 14),
		ZIndex = z,
		Parent = holder,
	}, { UIUtil.corner(UDim.new(1, 0)), create("UIStroke", { Color = O.GoldBright, Thickness = 2.5 }) })
	create("Frame", {
		BackgroundColor3 = O.GoldBright,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.fromScale(0.5, 1),
		Size = UDim2.fromOffset(20, 14),
		ZIndex = z + 1,
		Parent = holder,
	}, {
		UIUtil.corner(UDim.new(0, 3)),
		create("Frame", {
			BackgroundColor3 = Color3.fromRGB(80, 56, 24),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(3, 6),
			ZIndex = z + 2,
		}, { UIUtil.corner(UDim.new(1, 0)) }),
	})
	return holder
end

-- ============================================================================
-- State
-- ============================================================================

local snapshot: any = nil -- Types.TradeSessionSnapshot
local busy = false
local picking = false
local pendingInvite: any = nil

local function mySide(snap: any): (any, any)
	if not snap then
		return nil, nil
	end
	if snap.sideA.userId == player.UserId then
		return snap.sideA, snap.sideB
	end
	return snap.sideB, snap.sideA
end

local function isActive(snap: any): boolean
	return snap ~= nil and (snap.status == "Negotiating" or snap.status == "Confirming")
end

-- ============================================================================
-- Window ("CELESTIAL TRADE", Theme.DS via Ornate)
-- ============================================================================

local D = Theme.DS.Colors
local DSF = Theme.DS.Fonts

local WIN_W, WIN_H = 820, 528
local COL_W, COL_H = 336, 406
local COL_Y = 88
local CELL, CELL_GAP = 82, 6
local GRID_SLOTS = 9 -- 3 x 3 (slots beyond MAX_ITEMS stay empty and inactive)

local screenGui: ScreenGui = create("ScreenGui", {
	Name = "AstreiaTrade",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	DisplayOrder = 33,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Parent = playerGui,
})
local dim: Frame = create("Frame", {
	Name = "Dim",
	BackgroundColor3 = Color3.fromRGB(4, 4, 16),
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	Visible = false,
	ZIndex = 0,
	Parent = screenGui,
})
local canvas: Frame = create("Frame", { Name = "Canvas", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = screenGui })
UIUtil.attachAutoScale(canvas)

local root: Frame = create("Frame", {
	Name = "TradeRoot",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.49),
	Size = UDim2.fromOffset(WIN_W, WIN_H),
	Visible = false,
	Parent = canvas,
})
local rootScale: UIScale = create("UIScale", { Parent = root })

local window = Ornate.frame({ Name = "Window", Size = UDim2.fromScale(1, 1), Parent = root })
Ornate.title(window, "ÉCHANGE CÉLESTE", 30, 14)
local statusLine: TextLabel = create("TextLabel", {
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 65),
	Size = UDim2.new(1, -110, 0, 18),
	FontFace = DSF.Body,
	Text = "",
	TextColor3 = D.Secondary,
	TextSize = 13,
	ZIndex = 5,
	Parent = window,
})
local closeButton = Ornate.closeButton(window)

type Column = {
	frame: Frame,
	avatar: ImageLabel,
	name: TextLabel,
	readyMark: TextLabel,
	slots: { TextButton },
	stardustText: TextLabel?,
	stardustBox: TextBox?,
}

local function makeColumn(isMine: boolean): Column
	local frame = Ornate.card({
		Name = if isMine then "YourOffer" else "TheirOffer",
		AnchorPoint = Vector2.new(if isMine then 0 else 1, 0),
		Position = UDim2.new(if isMine then 0 else 1, if isMine then 24 else -24, 0, COL_Y),
		Size = UDim2.fromOffset(COL_W, COL_H),
		ZIndex = 3,
		Parent = window,
	}, false)

	-- Header: round gold-rimmed avatar + name
	local avatar: ImageLabel = create("ImageLabel", {
		Name = "Avatar",
		BackgroundColor3 = D.WindowBottom,
		AnchorPoint = Vector2.new(if isMine then 0 else 1, 0),
		Position = UDim2.new(if isMine then 0 else 1, if isMine then 12 else -12, 0, 8),
		Size = UDim2.fromOffset(46, 46),
		Image = "",
		ZIndex = 6,
		Parent = frame,
	}, {
		create("UICorner", { CornerRadius = UDim.new(1, 0) }),
		create("UIStroke", { Color = D.Gold, Thickness = 2 }),
	})
	local name: TextLabel = create("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(if isMine then 68 else 12, 8),
		Size = UDim2.new(1, -80, 0, 24),
		FontFace = DSF.Title,
		Text = "",
		TextColor3 = D.Title,
		TextSize = 17,
		TextStrokeTransparency = 0.7,
		TextXAlignment = if isMine then Enum.TextXAlignment.Left else Enum.TextXAlignment.Right,
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 6,
		Parent = frame,
	})
	local readyMark: TextLabel = create("TextLabel", {
		BackgroundColor3 = D.Claimed,
		Position = UDim2.fromOffset(if isMine then 68 else COL_W - 12 - 92, 34),
		Size = UDim2.fromOffset(92, 18),
		FontFace = DSF.BodyBold,
		Text = "ACCEPTÉ",
		TextColor3 = D.WindowBg,
		TextSize = 11,
		Visible = false,
		ZIndex = 6,
		Parent = frame,
	}, { create("UICorner", { CornerRadius = UDim.new(1, 0) }), create("UIStroke", { Color = D.Gold, Thickness = 1 }) })

	create("TextLabel", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 58),
		Size = UDim2.new(1, 0, 0, 20),
		FontFace = DSF.Title,
		Text = if isMine then "TON OFFRE" else "SON OFFRE",
		TextColor3 = D.Title,
		TextSize = 15,
		TextStrokeTransparency = 0.7,
		ZIndex = 5,
		Parent = frame,
	})

	local gridW = 3 * CELL + 2 * CELL_GAP
	local grid: Frame = create("Frame", {
		Name = "Grid",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 82),
		Size = UDim2.fromOffset(gridW, gridW),
		ZIndex = 4,
		Parent = frame,
	}, {
		create("UIGridLayout", {
			CellSize = UDim2.fromOffset(CELL, CELL),
			CellPadding = UDim2.fromOffset(CELL_GAP, CELL_GAP),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	local slots = {}
	for i = 1, GRID_SLOTS do
		local slot = Ornate.card({
			ClassName = "TextButton",
			Name = "Slot" .. i,
			AutoButtonColor = false,
			Text = "",
			BackgroundColor3 = D.WindowBottom,
			BackgroundTransparency = if i <= MAX_ITEMS then 0.2 else 0.55,
			LayoutOrder = i,
			ZIndex = 5,
			Parent = grid,
		}, false) :: TextButton
		local stroke = slot:FindFirstChild("CardStroke") :: UIStroke
		stroke.Name = "Edge"
		stroke.Thickness = 1
		if isMine and i <= MAX_ITEMS then
			Ornate.hover(slot)
		end
		slots[i] = slot
	end

	-- Stardust bar under the grid
	local bar: Frame = create("Frame", {
		Name = "StardustBar",
		BackgroundColor3 = D.WindowBottom,
		BackgroundTransparency = 0.2,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -10),
		Size = UDim2.new(1, -24, 0, 38),
		ZIndex = 4,
		Parent = frame,
	}, {
		create("UICorner", { CornerRadius = UDim.new(1, 0) }),
		create("UIStroke", { Color = D.CardStroke, Thickness = 1.5 }),
	})
	create("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(16, 0),
		Size = UDim2.new(0.5, 0, 1, 0),
		FontFace = DSF.Title,
		Text = "STARDUST",
		TextColor3 = D.Title,
		TextSize = 15,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 5,
		Parent = bar,
	})
	local icon = Ornate.star(bar, 24, Color3.fromRGB(236, 226, 255), 0, 6)
	icon.Position = UDim2.new(1, -112, 0.5, 0)
	local column: Column = { frame = frame, avatar = avatar, name = name, readyMark = readyMark, slots = slots }
	local valueProps = {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -16, 0.5, 0),
		Size = UDim2.fromOffset(86, 28),
		FontFace = DSF.BodyBold,
		Text = "0",
		TextColor3 = D.GoldBright,
		TextSize = 18,
		TextXAlignment = Enum.TextXAlignment.Right,
		ZIndex = 6,
		Parent = bar,
	}
	if isMine then
		valueProps.Text = ""
		valueProps.ClearTextOnFocus = false
		valueProps.PlaceholderText = "0"
		valueProps.PlaceholderColor3 = D.Muted
		column.stardustBox = create("TextBox", valueProps)
	else
		column.stardustText = create("TextLabel", valueProps)
	end
	return column
end

local mine = makeColumn(true)
local theirs = makeColumn(false)

-- Bag picker (inside my column, over the grid)
local picker: ScrollingFrame = create("ScrollingFrame", {
	Name = "Picker",
	BackgroundColor3 = D.WindowBottom,
	BackgroundTransparency = 0.04,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 56),
	Size = UDim2.new(1, -16, 0, 3 * CELL + 2 * CELL_GAP + 30),
	CanvasSize = UDim2.new(),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
	ScrollBarThickness = 5,
	ScrollBarImageColor3 = D.Gold,
	Visible = false,
	ZIndex = 20,
	Parent = mine.frame,
}, {
	create("UICorner", { CornerRadius = Theme.DS.CardCorner }),
	create("UIStroke", { Color = D.Gold, Thickness = 1.5 }),
	UIUtil.padding(8),
	create("UIGridLayout", {
		CellSize = UDim2.fromOffset(68, 84),
		CellPadding = UDim2.fromOffset(6, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

-- Round gold VS badge between the columns
local vs: Frame = create("Frame", {
	Name = "VS",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.new(0.5, 0, 0, COL_Y + COL_H / 2 - 14),
	Size = UDim2.fromOffset(120, 72),
	ZIndex = 8,
	Parent = window,
})
for side = -1, 1, 2 do
	for i = 0, 2 do
		create("Frame", {
			BackgroundColor3 = D.GoldBright,
			AnchorPoint = Vector2.new(if side < 0 then 1 else 0, 0.5),
			Position = UDim2.new(0.5, side * 20, 0.5, -8 + i * 8),
			Size = UDim2.fromOffset(26 - i * 6, 8),
			Rotation = side * (-22 + i * 18),
			ZIndex = 8,
			Parent = vs,
		}, {
			UIUtil.corner(UDim.new(1, 0)),
			create("UIGradient", {
				Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, if side < 0 then 0.7 else 0),
					NumberSequenceKeypoint.new(1, if side < 0 then 0 else 0.7),
				}),
			}),
		})
	end
end
create("TextLabel", {
	BackgroundColor3 = D.CloseBg,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(56, 56),
	FontFace = DSF.TitleBold,
	Text = "VS",
	TextColor3 = D.GoldBright,
	TextSize = 22,
	ZIndex = 9,
	Parent = vs,
}, {
	create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	create("UIStroke", { Color = D.Gold, Thickness = 2.5 }),
})

-- Footer: glowing CONFIRMER pill straddling the bottom edge + discreet Refuser
local confirmGlow: Frame = create("Frame", {
	Name = "ConfirmGlow",
	BackgroundColor3 = D.GoldBright,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.new(0.5, 0, 1, 0),
	Size = UDim2.fromOffset(320, 76),
	ZIndex = 10,
	Parent = root,
}, {
	create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	create("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.5, 0.45),
			NumberSequenceKeypoint.new(1, 1),
		}),
	}),
})
local confirmButton: TextButton = create("TextButton", {
	Name = "Confirm",
	AutoButtonColor = false,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.new(0.5, 0, 1, 0),
	Size = UDim2.fromOffset(280, 54),
	BackgroundColor3 = Color3.new(1, 1, 1),
	FontFace = DSF.TitleBold,
	Text = "ACCEPTER L'OFFRE",
	TextColor3 = D.ButtonText,
	TextSize = 21,
	ZIndex = 11,
	Parent = root,
}, {
	create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	create("UIStroke", { Color = D.GoldLight, Thickness = 2, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }),
})
local confirmGradient: UIGradient = create("UIGradient", {
	Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, D.ButtonTop),
		ColorSequenceKeypoint.new(0.55, Color3.fromRGB(255, 244, 205)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(120, 226, 240)),
	}),
	Parent = confirmButton,
})
Ornate.hover(confirmButton)
local declineButton: TextButton = create("TextButton", {
	Name = "Decline",
	AutoButtonColor = false,
	AnchorPoint = Vector2.new(0, 0.5),
	Position = UDim2.new(0.5, 158, 1, 0),
	Size = UDim2.fromOffset(112, 36),
	BackgroundColor3 = D.CloseBg,
	BackgroundTransparency = 0.1,
	FontFace = DSF.Body,
	Text = "Refuser",
	TextColor3 = D.Secondary,
	TextSize = 15,
	ZIndex = 11,
	Parent = root,
}, {
	create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	create("UIStroke", { Color = D.CardStroke, Thickness = 1.5 }),
})
Ornate.hover(declineButton)

-- ============================================================================
-- Invite popup (small ornate card, top right, clear of SideMenu & Weather)
-- ============================================================================

local INVITE_OPEN_POS = UDim2.new(1, -92, 0, 16)
local INVITE_HIDDEN_POS = UDim2.new(1, -92, 0, -150)

local invite = Ornate.frame({
	Name = "Invite",
	AnchorPoint = Vector2.new(1, 0),
	Position = INVITE_OPEN_POS,
	Size = UDim2.fromOffset(320, 126),
	Visible = false,
	Parent = canvas,
}, { corners = false })
local inviteAvatar: ImageLabel = create("ImageLabel", {
	BackgroundColor3 = D.WindowBottom,
	Position = UDim2.fromOffset(14, 14),
	Size = UDim2.fromOffset(48, 48),
	ZIndex = 5,
	Parent = invite,
}, { create("UICorner", { CornerRadius = UDim.new(1, 0) }), create("UIStroke", { Color = D.Gold, Thickness = 2 }) })
local inviteText: TextLabel = create("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(72, 12),
	Size = UDim2.new(1, -86, 0, 54),
	FontFace = DSF.Body,
	RichText = true,
	Text = "",
	TextColor3 = D.Secondary,
	TextSize = 15,
	TextWrapped = true,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 5,
	Parent = invite,
})
local inviteBar: Frame = create("Frame", {
	BackgroundColor3 = D.Gold,
	BorderSizePixel = 0,
	Position = UDim2.new(0, 16, 0, 72),
	Size = UDim2.new(1, -32, 0, 3),
	ZIndex = 5,
	Parent = invite,
})
local acceptInvite = Ornate.goldButton({ text = "Accepter", size = Vector2.new(136, 34), position = UDim2.fromOffset(16, 82), parent = invite, textSize = 16 })
local refuseInvite: TextButton = create("TextButton", {
	AutoButtonColor = false,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -16, 0, 82),
	Size = UDim2.fromOffset(136, 34),
	BackgroundColor3 = D.CloseBg,
	FontFace = DSF.Body,
	Text = "Refuser",
	TextColor3 = D.Secondary,
	TextSize = 15,
	ZIndex = 5,
	Parent = invite,
}, { create("UICorner", { CornerRadius = UDim.new(0, 12) }), create("UIStroke", { Color = D.CardStroke, Thickness = 1.5 }) })

-- ============================================================================
-- Rendering
-- ============================================================================

local function clearSlot(slot: TextButton)
	for _, child in slot:GetChildren() do
		if not child:IsA("UICorner") and not child:IsA("UIStroke") and not child:IsA("UIScale") then
			child:Destroy()
		end
	end
end

-- Border colour: mutation colour when mutated (Astral cyan, Celestial gold...),
-- else the rarity colour (Mythic violet...).
local function itemColor(entry: any): Color3
	local mutation = entry.MutationId and Config.MutationsById[entry.MutationId]
	if mutation then
		return mutation.Color
	end
	local rarity = rarityOf(starCfg(entry.StarId))
	return if rarity then rarity.Color else D.Gold
end

local function fillSlot(slot: TextButton, entry: any, locked: boolean, active: boolean)
	clearSlot(slot)
	local edge = slot:FindFirstChild("Edge") :: UIStroke?
	if not entry then
		slot.BackgroundColor3 = D.WindowBottom
		if edge then
			edge.Color = D.CardStroke
			edge.Thickness = 1
			edge.Transparency = if active then 0 else 0.5
		end
		if active then
			constellation(slot, slot.LayoutOrder, 6)
		end
		return
	end
	local star = starCfg(entry.StarId)
	local rarity = rarityOf(star)
	local color = itemColor(entry)
	slot.BackgroundColor3 = D.CardBg:Lerp(color, 0.14)
	if edge then
		edge.Color = color
		edge.Thickness = 2
		edge.Transparency = 0
	end
	if star then
		local portrait = Widgets.starPortrait(slot, star, 44, { z = 6, mutationId = entry.MutationId })
		portrait.AnchorPoint = Vector2.new(0.5, 0)
		portrait.Position = UDim2.new(0.5, 0, 0, 3)
	end
	local mutation = entry.MutationId and Config.MutationsById[entry.MutationId]
	create("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.new(0, 2, 1, -32),
		Size = UDim2.new(1, -4, 0, 13),
		FontFace = DSF.BodyBold,
		Text = if mutation then mutation.DisplayName else (if rarity then rarity.DisplayName else ""),
		TextColor3 = color,
		TextSize = 10,
		TextStrokeTransparency = 0.6,
		ZIndex = 7,
		Parent = slot,
	})
	create("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.new(0, 2, 1, -19),
		Size = UDim2.new(1, -4, 0, 16),
		FontFace = DSF.Body,
		Text = if star then star.DisplayName else tostring(entry.StarId),
		TextColor3 = D.Title,
		TextSize = 10,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextStrokeTransparency = 0.6,
		ZIndex = 7,
		Parent = slot,
	})
	if locked then
		padlock(slot, 9)
	end
end

local function sendOffer(entryIds: { string }, stardust: number)
	if not snapshot or busy then
		return
	end
	busy = true
	local response = Net.invoke("RequestTradeUpdateOffer", { tradeId = snapshot.tradeId, entryIds = entryIds, stardustOffer = stardust })
	busy = false
	if not response.ok then
		Toast.fromError(response)
	end
end

local function myOfferIds(): ({ string }, number)
	local me = mySide(snapshot)
	local ids = {}
	if me then
		for _, entry in me.offeredStars do
			table.insert(ids, entry.EntryId)
		end
	end
	return ids, if me then me.stardustOffer else 0
end

local render: () -> ()
local renderConfirm: () -> ()

local function renderPicker()
	for _, child in picker:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	local profile = ClientState.GetProfile()
	if not profile then
		return
	end
	local offered = {}
	for _, id in (myOfferIds()) do
		offered[id] = true
	end
	local list = {}
	for _, entry in profile.StarInventory do
		if not offered[entry.EntryId] then
			table.insert(list, entry)
		end
	end
	table.sort(list, function(a, b)
		local ra, rb = rarityOf(starCfg(a.StarId)), rarityOf(starCfg(b.StarId))
		local oa, ob = if ra then ra.Order else 0, if rb then rb.Order else 0
		if oa ~= ob then
			return oa > ob
		end
		return (a.StardustValue or 0) > (b.StardustValue or 0)
	end)
	local back: TextButton = create("TextButton", {
		Name = "Back",
		AutoButtonColor = false,
		BackgroundColor3 = D.CloseBg,
		FontFace = DSF.TitleBold,
		Text = "Retour",
		TextColor3 = D.Gold,
		TextSize = 14,
		LayoutOrder = 0,
		ZIndex = 21,
		Parent = picker,
	}, { create("UICorner", { CornerRadius = Theme.DS.CardCorner }), create("UIStroke", { Color = D.Gold, Thickness = 1 }) })
	back.Activated:Connect(function()
		picking = false
		render()
	end)
	if #list == 0 then
		create("TextLabel", {
			BackgroundTransparency = 1,
			FontFace = DSF.Body,
			Text = "Sac vide",
			TextColor3 = D.Muted,
			TextSize = 12,
			LayoutOrder = 1,
			ZIndex = 21,
			Parent = picker,
		})
	end
	for i, entry in list do
		local star = starCfg(entry.StarId)
		local cell = Ornate.card({
			ClassName = "TextButton",
			AutoButtonColor = false,
			Text = "",
			LayoutOrder = i + 1,
			ZIndex = 21,
			Parent = picker,
		}, false) :: TextButton
		local stroke = cell:FindFirstChild("CardStroke") :: UIStroke
		stroke.Color = itemColor(entry)
		if star then
			local portrait = Widgets.starOrb(cell, star, 44, { z = 22 })
			portrait.AnchorPoint = Vector2.new(0.5, 0)
			portrait.Position = UDim2.new(0.5, 0, 0, 6)
		end
		create("TextLabel", {
			BackgroundTransparency = 1,
			Position = UDim2.new(0, 2, 1, -36),
			Size = UDim2.new(1, -4, 0, 32),
			FontFace = DSF.Body,
			Text = if star then star.DisplayName else tostring(entry.StarId),
			TextColor3 = D.Title,
			TextSize = 10,
			TextWrapped = true,
			ZIndex = 22,
			Parent = cell,
		})
		if entry.Locked then
			cell.BackgroundTransparency = 0.55
			padlock(cell, 23)
		end
		cell.Activated:Connect(function()
			if entry.Locked then
				Toast.show("Cette étoile est verrouillée dans ton sac.", "Info", 2)
				return
			end
			local ids, dust = myOfferIds()
			if #ids >= MAX_ITEMS then
				Toast.show(string.format("Maximum %d étoiles par offre.", MAX_ITEMS), "Info", 2)
				return
			end
			table.insert(ids, entry.EntryId)
			Audio.PlayUI("Click", 1.1)
			picking = false
			sendOffer(ids, dust)
			render()
		end)
	end
end

local function renderColumn(col: Column, side: any, isMine: boolean)
	col.name.Text = if side then tostring(side.displayName) else ""
	col.avatar.Image = if side then headshot(side.userId) else ""
	col.readyMark.Visible = side ~= nil and side.isReady
	col.readyMark.Text = if side and side.isConfirmed then "CONFIRMÉ" else "ACCEPTÉ"
	local offered = if side then side.offeredStars else {}
	for i, slot in col.slots do
		fillSlot(slot, offered[i], side ~= nil and side.isReady, i <= MAX_ITEMS)
	end
	if isMine then
		local box = col.stardustBox
		if box and not box:IsFocused() then
			box.Text = if side and side.stardustOffer > 0 then UIUtil.formatNumber(side.stardustOffer) else ""
		end
	elseif col.stardustText then
		col.stardustText.Text = UIUtil.formatNumber(if side then side.stardustOffer else 0)
	end
	Ornate.setHighlight(col.frame:FindFirstChild("CardStroke") :: UIStroke, side ~= nil and side.isReady)
end

render = function()
	local snap = snapshot
	if not isActive(snap) then
		return
	end
	local me, other = mySide(snap)
	renderColumn(mine, me, true)
	renderColumn(theirs, other, false)
	picker.Visible = picking and not (me and me.isReady)
	if picker.Visible then
		renderPicker()
	end
	renderConfirm()
end

local function setPill(text: string, enabled: boolean)
	confirmButton.Text = text
	confirmButton.Active = enabled
	confirmButton:SetAttribute("Disabled", not enabled)
	confirmGradient.Enabled = enabled
	confirmButton.BackgroundColor3 = if enabled then Color3.new(1, 1, 1) else D.CloseBg
	confirmButton.TextColor3 = if enabled then D.ButtonText else D.Secondary
	confirmGlow.Visible = enabled
end

-- Primary action pill:
--   Negotiating, not accepted -> "ACCEPTER L'OFFRE" (RequestTradeSetReady true)
--   Negotiating, accepted     -> "EN ATTENTE..."    (click = edit, ready false)
--   Confirming                -> "CONFIRMER (2s)" -> "CONFIRMER (1s)" -> "CONFIRMER"
--   Confirmed by me           -> "CONFIRMÉ"
renderConfirm = function()
	local snap = snapshot
	if not isActive(snap) then
		return
	end
	local me, other = mySide(snap)
	local otherName = tostring(other and other.displayName or "l'autre joueur")
	if snap.status == "Confirming" then
		local remaining = snap.confirmUnlockAt - ClientState.Now()
		if me and me.isConfirmed then
			setPill("CONFIRMÉ", false)
			statusLine.Text = "Confirmé. En attente de " .. otherName .. "..."
		elseif remaining > 0 then
			setPill(string.format("CONFIRMER (%ds)", math.ceil(remaining)), false)
			statusLine.Text = "Les deux offres sont verrouillées. Vérifie-les attentivement."
		else
			setPill("CONFIRMER", not busy)
			statusLine.Text = "Les deux offres sont verrouillées. Tu peux confirmer l'échange."
		end
	elseif me and me.isReady then
		setPill("EN ATTENTE...", not busy)
		statusLine.Text = "Offre acceptée. En attente de " .. otherName .. " (clique sur EN ATTENTE pour modifier)"
	else
		setPill("ACCEPTER L'OFFRE", not busy)
		statusLine.Text = "Ajoute des étoiles ou de la Stardust, puis accepte l'offre."
	end
end

-- ============================================================================
-- Open / close
-- ============================================================================

local windowOpen = false

local function burst(color: Color3)
	if Settings.reducedMotion() then
		return
	end
	for i = 1, 24 do
		local s = Ornate.star(window, math.random(12, 22), color, math.random(0, 45), 30)
		s.Position = UDim2.fromScale(0.5, 0.55)
		local a = (i / 24) * math.pi * 2
		local d = math.random(120, 320)
		UIUtil.tween(s, TweenInfo.new(0.9, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
			Position = UDim2.new(0.5, math.cos(a) * d, 0.55, math.sin(a) * d * 0.6),
			Size = UDim2.fromOffset(3, 3),
		})
		task.delay(0.92, function()
			s:Destroy()
		end)
	end
end

local function openWindow()
	if windowOpen then
		render()
		return
	end
	windowOpen = true
	picking = false
	UIBus.CloseAllPanels:Fire()
	UIBus.SetFocus("Trade", true)
	Audio.PlayUI("Open", 1)
	root.Visible = true
	dim.Visible = true
	dim.BackgroundTransparency = 1
	UIUtil.tween(dim, Theme.Motion.Normal, { BackgroundTransparency = 0.45 })
	if Settings.reducedMotion() then
		rootScale.Scale = 1
	else
		rootScale.Scale = 0.85
		UIUtil.tween(rootScale, Theme.Motion.Pop, { Scale = 1 })
	end
	render()
end

local function clearAllSlots()
	for _, slot in mine.slots do
		clearSlot(slot)
	end
	for _, slot in theirs.slots do
		clearSlot(slot)
	end
	for _, child in picker:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	picker.Visible = false
end

local function closeWindow(delaySeconds: number?)
	if not windowOpen then
		return
	end
	windowOpen = false
	picking = false
	task.delay(delaySeconds or 0, function()
		if windowOpen then
			return
		end
		UIUtil.tween(dim, Theme.Motion.Normal, { BackgroundTransparency = 1 })
		local t = UIUtil.tween(rootScale, Theme.Motion.Normal, { Scale = 0.9 })
		t.Completed:Wait()
		if not windowOpen then
			root.Visible = false
			dim.Visible = false
			clearAllSlots()
		end
		UIBus.SetFocus("Trade", false)
	end)
end

local function cancelTrade()
	if not snapshot or not isActive(snapshot) then
		closeWindow()
		return
	end
	local response = Net.invoke("RequestTradeCancel", { tradeId = snapshot.tradeId })
	if not response.ok then
		Toast.fromError(response)
		closeWindow()
	end
end

-- ============================================================================
-- Server events
-- ============================================================================

-- ============================================================================
-- Trade history (V4 polish). Kept for this play session only: the server has
-- no history remote yet (TradeManager writes audit logs server-side).
-- Opened from the Inventory header ("Échanges") via UIBus "TradeHistory".
-- ============================================================================

type HistoryEntry = { at: number, partnerId: number, partnerName: string, gave: { any }, gaveDust: number, got: { any }, gotDust: number }
local history: { HistoryEntry } = {}
local HISTORY_MAX = 15
local HISTORY_PANEL: UIBus.PanelName = "TradeHistory"

local historyGui: ScreenGui = create("ScreenGui", {
	Name = "AstreiaTradeHistory",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	DisplayOrder = 31,
	Enabled = false,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Parent = playerGui,
})
local historyBackdrop: TextButton = create("TextButton", {
	AutoButtonColor = false,
	Text = "",
	BackgroundColor3 = Color3.fromRGB(4, 4, 16),
	BackgroundTransparency = 0.45,
	Size = UDim2.fromScale(1, 1),
	Parent = historyGui,
})
local historyCanvas: Frame = create("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = historyGui })
UIUtil.attachAutoScale(historyCanvas)
local historyWindow = Ornate.frame({
	Name = "History",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(640, 460),
	Parent = historyCanvas,
})
local historyScale: UIScale = create("UIScale", { Parent = historyWindow })
Ornate.title(historyWindow, "ÉCHANGES RÉCENTS", 30, 16)
local historyClose = Ornate.closeButton(historyWindow)
local historyList: ScrollingFrame = create("ScrollingFrame", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(30, 82),
	Size = UDim2.new(1, -60, 1, -120),
	CanvasSize = UDim2.new(),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
	ScrollBarThickness = 5,
	ScrollBarImageColor3 = O.Gold,
	ZIndex = 5,
	Parent = historyWindow,
}, {
	create("UIListLayout", { Padding = UDim.new(0, 10), SortOrder = Enum.SortOrder.LayoutOrder }),
})
create("TextLabel", {
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 1),
	Position = UDim2.new(0.5, 0, 1, -14),
	Size = UDim2.new(1, -60, 0, 18),
	FontFace = F.Serif,
	Text = "Échanges de cette session de jeu.",
	TextColor3 = O.InkMuted,
	TextSize = 12,
	ZIndex = 5,
	Parent = historyWindow,
})

local function describe(stars: { any }, dust: number): string
	local parts = {}
	for _, entry in stars do
		local star = starCfg(entry.StarId)
		local rarity = rarityOf(star)
		local color = if rarity then rarity.Color else O.Ink
		table.insert(parts, string.format('<font color="#%s">%s</font>', color:ToHex(), if star then star.DisplayName else tostring(entry.StarId)))
	end
	if dust > 0 then
		table.insert(parts, string.format('<font color="#FFE296">%s Stardust</font>', UIUtil.formatNumber(dust)))
	end
	return if #parts > 0 then table.concat(parts, ", ") else "rien"
end

local function ago(t: number): string
	local d = math.max(0, os.time() - t)
	if d < 60 then
		return "à l'instant"
	elseif d < 3600 then
		return string.format("il y a %d min", math.floor(d / 60))
	end
	return string.format("il y a %d h", math.floor(d / 3600))
end

local function renderHistory()
	for _, child in historyList:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	if #history == 0 then
		create("TextLabel", {
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 80),
			FontFace = F.Serif,
			Text = "Aucun échange pour l'instant.\nApproche-toi d'un joueur et maintiens T pour lui proposer un échange.",
			TextColor3 = O.InkSoft,
			TextSize = 15,
			TextWrapped = true,
			ZIndex = 6,
			Parent = historyList,
		})
		return
	end
	for i = #history, 1, -1 do
		local h = history[i]
		local row: Frame = create("Frame", {
			BackgroundColor3 = O.NightSoft,
			BackgroundTransparency = 0.3,
			Size = UDim2.new(1, -8, 0, 84),
			LayoutOrder = #history - i,
			ZIndex = 6,
			Parent = historyList,
		}, { UIUtil.corner(UDim.new(0, 12)), create("UIStroke", { Color = O.GoldDeep, Thickness = 1.2 }) })
		create("ImageLabel", {
			BackgroundColor3 = O.NightDeep,
			Position = UDim2.fromOffset(12, 12),
			Size = UDim2.fromOffset(46, 46),
			Image = headshot(h.partnerId),
			ZIndex = 7,
			Parent = row,
		}, { UIUtil.corner(UDim.new(1, 0)), create("UIStroke", { Color = O.Gold, Thickness = 2 }) })
		create("TextLabel", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(70, 8),
			Size = UDim2.new(1, -82, 0, 20),
			FontFace = F.Title,
			RichText = true,
			Text = string.format('%s  <font size="12" color="#8480A0">%s</font>', h.partnerName, ago(h.at)),
			TextColor3 = O.Ink,
			TextSize = 18,
			TextXAlignment = Enum.TextXAlignment.Left,
			ZIndex = 7,
			Parent = row,
		})
		for line, data in { { "Donné", describe(h.gave, h.gaveDust) }, { "Reçu", describe(h.got, h.gotDust) } } do
			create("TextLabel", {
				BackgroundTransparency = 1,
				Position = UDim2.fromOffset(70, 30 + (line - 1) * 24),
				Size = UDim2.new(1, -82, 0, 22),
				FontFace = F.Serif,
				RichText = true,
				Text = string.format('<font color="#E8C478">%s :</font> %s', data[1], data[2]),
				TextColor3 = O.InkSoft,
				TextSize = 13,
				TextTruncate = Enum.TextTruncate.AtEnd,
				TextXAlignment = Enum.TextXAlignment.Left,
				ZIndex = 7,
				Parent = row,
			})
		end
	end
end

local historyOpen = false
local function closeHistory(silent: boolean?)
	if not historyOpen then
		return
	end
	historyOpen = false
	if not silent then
		Audio.PlayUI("Close")
	end
	historyGui.Enabled = false
	UIBus.PanelStateChanged:Fire(HISTORY_PANEL, false)
end
local function openHistory()
	if historyOpen or UIBus.IsFocused() then
		return
	end
	UIBus.CloseAllPanels:Fire()
	historyOpen = true
	UIBus.PanelStateChanged:Fire(HISTORY_PANEL, true)
	renderHistory()
	historyGui.Enabled = true
	Audio.PlayUI("Open", 1.05)
	if not Settings.reducedMotion() then
		historyScale.Scale = 0.88
		UIUtil.tween(historyScale, Theme.Motion.Pop, { Scale = 1 })
	end
end
UIUtil.bindButton(historyClose, function()
	closeHistory(false)
end)
historyBackdrop.Activated:Connect(function()
	closeHistory(false)
end)
UIBus.OpenPanel:Connect(function(name)
	if name == HISTORY_PANEL then
		openHistory()
	end
end)
UIBus.TogglePanel:Connect(function(name)
	if name == HISTORY_PANEL then
		if historyOpen then
			closeHistory(false)
		else
			openHistory()
		end
	elseif historyOpen and not UIBus.IsFocused() then
		closeHistory(true)
	end
end)
UIBus.PanelStateChanged:Connect(function(name, isOpen)
	if isOpen and name ~= HISTORY_PANEL and historyOpen then
		closeHistory(true)
	end
end)
UIBus.CloseAllPanels:Connect(function()
	closeHistory(true)
end)
UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
	if processed or not historyOpen then
		return
	end
	if input.KeyCode == Enum.KeyCode.Escape or input.KeyCode == Enum.KeyCode.ButtonB then
		closeHistory(false)
	end
end)

local function recordTrade(snap: any)
	local me, other = mySide(snap)
	if not me or not other then
		return
	end
	table.insert(history, {
		at = os.time(),
		partnerId = other.userId,
		partnerName = tostring(other.displayName),
		gave = me.offeredStars,
		gaveDust = me.stardustOffer,
		got = other.offeredStars,
		gotDust = other.stardustOffer,
	})
	while #history > HISTORY_MAX do
		table.remove(history, 1)
	end
end

-- Received stars fly from their slots to the "Sac" button, Stardust to the counter.
local function flyReceived(snap: any)
	local _, other = mySide(snap)
	if not other then
		return
	end
	for i, entry in other.offeredStars do
		local slot = theirs.slots[i]
		if slot then
			local center = slot.AbsolutePosition + slot.AbsoluteSize / 2
			local rarity = rarityOf(starCfg(entry.StarId))
			task.delay(0.25 + i * 0.12, function()
				UIBus.FlyToHud:Fire("Inventory", center, if rarity then rarity.Color else O.GoldBright)
			end)
		end
	end
	local dustText = theirs.stardustText
	if other.stardustOffer > 0 and dustText then
		local center = dustText.AbsolutePosition + dustText.AbsoluteSize / 2
		task.delay(0.3, function()
			UIBus.FlyToHud:Fire("Stardust", center, O.GoldBright)
		end)
	end
end

local function applySnapshot(snap: any)
	if not snap then
		return
	end
	local previous = snapshot
	snapshot = snap
	if snap.status == "Completed" then
		if previous and previous.tradeId == snap.tradeId and previous.status == "Completed" then
			return -- duplicate final snapshot
		end
		local _, other = mySide(snap)
		recordTrade(snap)
		flyReceived(snap)
		Audio.PlayUI("Gain", 1)
		Audio.PlayStinger("RareDiscovery")
		burst(O.GoldBright)
		Toast.show(string.format(
			"Échange réussi avec %s : tu reçois %d étoile(s)%s.",
			tostring(other and other.displayName or "?"),
			other and #other.offeredStars or 0,
			if other and other.stardustOffer > 0 then " et " .. UIUtil.formatNumber(other.stardustOffer) .. " Stardust" else ""
		), "Success", 5)
		closeWindow(1.4)
	elseif snap.status == "Cancelled" then
		Audio.PlayUI("Close")
		Toast.show("Échange annulé" .. (if snap.cancelReason then " : " .. tostring(snap.cancelReason) else "."), "Info", 4)
		closeWindow()
	else
		openWindow()
		-- Sound cue when the other side changes their offer or readies up.
		if previous and previous.tradeId == snap.tradeId then
			local _, otherNow = mySide(snap)
			local _, otherBefore = mySide(previous)
			if otherNow and otherBefore then
				if #otherNow.offeredStars ~= #otherBefore.offeredStars or otherNow.stardustOffer ~= otherBefore.stardustOffer then
					Audio.PlayUI("Click", 0.9)
				elseif otherNow.isReady and not otherBefore.isReady then
					Audio.PlayUI("Gain", 1.4)
				end
			end
		end
		render()
	end
end

Remotes.GetEvent("TradeStateChanged").OnClientEvent:Connect(applySnapshot)

local function hideInvite()
	pendingInvite = nil
	if Settings.reducedMotion() then
		invite.Visible = false
		return
	end
	local t = UIUtil.tween(invite, Theme.Motion.Normal, { Position = INVITE_HIDDEN_POS })
	t.Completed:Wait()
	if not pendingInvite then
		invite.Visible = false
	end
end

Remotes.GetEvent("TradeInviteReceived").OnClientEvent:Connect(function(payload: any)
	pendingInvite = payload
	inviteAvatar.Image = headshot(payload.fromUserId)
	inviteText.Text = string.format('<font color="#FFE296"><b>%s</b></font> souhaite échanger avec toi.', tostring(payload.fromDisplayName))
	invite.Visible = true
	invite.Position = INVITE_HIDDEN_POS
	UIUtil.tween(invite, Theme.Motion.Pop, { Position = INVITE_OPEN_POS })
	Audio.PlayUI("Toast")
	Audio.PlayUI("Gain", 1.6)
end)

local function respond(accept: boolean)
	local inv = pendingInvite
	if not inv then
		return
	end
	task.spawn(hideInvite)
	local response = Net.invoke("RequestTradeRespond", { inviteId = inv.inviteId, accept = accept })
	if not response.ok then
		Toast.fromError(response)
	elseif accept and response.data and response.data.trade then
		applySnapshot(response.data.trade)
	end
end

UIUtil.bindButton(acceptInvite, function()
	respond(true)
end)
UIUtil.bindButton(refuseInvite, function()
	respond(false)
end)

-- ============================================================================
-- Window input
-- ============================================================================

for i, slot in mine.slots do
	slot.Activated:Connect(function()
		local me = mySide(snapshot)
		if not me or not isActive(snapshot) or i > MAX_ITEMS then
			return
		end
		if me.isReady then
			Toast.show("Clique sur « EN ATTENTE... » pour modifier ton offre.", "Info", 2)
			return
		end
		local entry = me.offeredStars[i]
		if entry then
			local ids, dust = myOfferIds()
			table.remove(ids, i)
			Audio.PlayUI("Click", 0.9)
			sendOffer(ids, dust)
		else
			picking = true
			render()
		end
	end)
end

local stardustBox = mine.stardustBox :: TextBox
stardustBox.FocusLost:Connect(function()
	local me = mySide(snapshot)
	if not me then
		return
	end
	local digits = string.gsub(stardustBox.Text, "%D", "")
	local amount = tonumber(digits) or 0
	local profile = ClientState.GetProfile()
	local balance = if profile then profile.Stardust else 0
	amount = math.clamp(math.floor(amount), 0, math.min(MAX_STARDUST, balance))
	if amount ~= me.stardustOffer then
		local ids = myOfferIds()
		sendOffer(ids, amount)
	end
	render()
end)

UIUtil.bindButton(confirmButton, function()
	local snap = snapshot
	local me = mySide(snap)
	if busy or not me or not isActive(snap) or confirmButton:GetAttribute("Disabled") then
		return
	end
	busy = true
	local response
	if snap.status == "Confirming" then
		response = Net.invoke("RequestTradeConfirm", { tradeId = snap.tradeId })
	else
		response = Net.invoke("RequestTradeSetReady", { tradeId = snap.tradeId, ready = not me.isReady })
	end
	busy = false
	if not response.ok then
		if response.errorCode == "ERR_TRADE_SAFETY_DELAY" then
			Toast.show("Patiente encore un instant (sécurité anti-arnaque).", "Info", 2)
		else
			Toast.fromError(response)
		end
	end
	renderConfirm()
end)

UIUtil.bindButton(declineButton, cancelTrade)
UIUtil.bindButton(closeButton, cancelTrade)

-- Countdowns (invite bar + confirm button)
RunService.Heartbeat:Connect(function()
	local inv = pendingInvite
	if inv and invite.Visible then
		local timeout = TRADING.InviteTimeoutSeconds or 30
		local left = inv.expiresAt - ClientState.Now()
		inviteBar.Size = UDim2.new(math.clamp(left / timeout, 0, 1), -32, 0, 3)
		if left <= 0 then
			task.spawn(hideInvite)
		end
	end
	if windowOpen and snapshot and snapshot.status == "Confirming" then
		local remaining = snapshot.confirmUnlockAt - ClientState.Now()
		if remaining > -0.5 then
			renderConfirm()
		end
	end
end)

-- ============================================================================
-- "Échanger" prompts on other players (client-side, local only)
-- ============================================================================

local prompts: { [Player]: ProximityPrompt } = {}
local charConns: { [Player]: RBXScriptConnection } = {}

local function attachPrompt(other: Player)
	if other == player then
		return
	end
	local function onCharacter(character: Model)
		local rootPart = character:WaitForChild("HumanoidRootPart", 10)
		if not rootPart or not other.Parent or other.Character ~= character then
			return
		end
		local old = prompts[other]
		if old then
			old:Destroy()
		end
		local prompt: ProximityPrompt = create("ProximityPrompt", {
			Name = "AstreiaTradePrompt",
			ActionText = "Échanger",
			ObjectText = other.DisplayName,
			KeyboardKeyCode = Enum.KeyCode.T,
			GamepadKeyCode = Enum.KeyCode.ButtonY,
			HoldDuration = 0.35,
			MaxActivationDistance = 12,
			RequiresLineOfSight = false,
			Enabled = not UIBus.IsFocused(),
			Parent = rootPart,
		})
		prompts[other] = prompt
		prompt.Triggered:Connect(function()
			if windowOpen then
				return
			end
			if other:GetAttribute("IsInTrade") == true then
				Toast.show(other.DisplayName .. " est déjà en train d'échanger.", "Info", 2)
				return
			end
			local response = Net.invoke("RequestTradeInvite", { targetUserId = other.UserId })
			if response.ok then
				Toast.show("Invitation envoyée à " .. other.DisplayName .. " (30 s).", "Info", 3)
			else
				Toast.fromError(response)
			end
		end)
	end
	if other.Character then
		task.spawn(onCharacter, other.Character)
	end
	charConns[other] = other.CharacterAdded:Connect(onCharacter)
end

for _, other in Players:GetPlayers() do
	attachPrompt(other)
end
Players.PlayerAdded:Connect(attachPrompt)
Players.PlayerRemoving:Connect(function(other)
	local conn = charConns[other]
	if conn then
		conn:Disconnect()
		charConns[other] = nil
	end
	local prompt = prompts[other]
	if prompt then
		prompt:Destroy()
		prompts[other] = nil
	end
end)

-- Hide trade prompts while we trade or during focus moments.
UIBus.FocusModeChanged:Connect(function(focused)
	for _, prompt in prompts do
		prompt.Enabled = not focused
	end
end)

