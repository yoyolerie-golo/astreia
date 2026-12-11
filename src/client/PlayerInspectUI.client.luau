--!strict
--[[
	ASTREIA - Player Inspection UI (V6.5 Phase 3 + Celestial Auras)
	Floating ornate player profile card displaying avatar, equipped title,
	3D companion & rarest star showcases (via StarViewport), live equipped
	Celestial Aura banner (via AuraEmblems), total catches, Codex progress,
	and quick Trade invite action.

	Triggers:
	  1. UIBus.InspectPlayer:Fire(userId) (Leaderboards, HubPodiums)
	  2. Direct click / tap on another player's character in the 3D world
	  3. Local ProximityPrompt "AstreiaInspectPrompt" [R / ButtonL2] on other
	     players (offset above AstreiaTradePrompt for zero overlap)
]]

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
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
local Widgets = require(Modules:WaitForChild("Widgets"))
local CelestialAuraClient = require(Modules:WaitForChild("CelestialAuraClient"))
local AuraEmblems = require(Modules:WaitForChild("AuraEmblems"))
local StarViewport = require(script.Parent:WaitForChild("StarViewport"))

local create = UIUtil.create
local DS = Theme.DS
local D = DS.Colors
local DSF = DS.Fonts

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui")

ClientState.Start()
CelestialAuraClient.Start()

-- ============================================================================
-- Constants & types
-- ============================================================================

local CARD_W = 420
local CARD_H = 524
local FIT_MARGIN = 16
local RAYCAST_MAX_DISTANCE = 65
local CLICK_DEBOUNCE_SECONDS = 0.25
local PROMPT_NAME = "AstreiaInspectPrompt"
local INSPECT_BLUR_OWNER = "PlayerInspect"
local INSPECT_BLUR_SIZE = 6
local EQUIPPED_AURA_ATTR = "EquippedAuraId"

local OPEN_TWEEN = TweenInfo.new(0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local CLOSE_TWEEN = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
local BACKDROP_TWEEN = TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

local ONLINE_COLOR = Theme.Colors.Luck
local OFFLINE_COLOR = D.Muted
local LUMI_TINT = Color3.fromRGB(116, 226, 214)

type InspectData = {
	userId: number,
	displayName: string,
	username: string,
	titleId: string?,
	titleName: string?,
	auraStarId: string?,
	companionStarId: string?,
	rarestStarId: string?,
	rarestStarName: string?,
	rarestRarity: string?,
	rarestMutationId: string?,
	discoveredCount: number,
	totalCaught: number,
	totalStardustEarned: number,
	isOnline: boolean,
	canTrade: boolean,
}

-- ============================================================================
-- Helpers
-- ============================================================================

local function getTotalStarsCount(): number
	if type(Config.Stars) == "table" and #Config.Stars > 0 then
		return #Config.Stars
	end
	return 10
end

local function fallbackHeadshotUrl(userId: number): string
	if userId <= 0 then
		return ""
	end
	return string.format("rbxthumb://type=AvatarHeadShot&id=%d&w=150&h=150", userId)
end

local function clearContainer(container: Instance)
	for _, child in container:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
end

local function makeCompactChip(parent: Instance, text: string, color: Color3, order: number, z: number): TextLabel
	local readable = color:Lerp(Color3.new(1, 1, 1), 0.22)
	return create("TextLabel", {
		Name = "Chip",
		BackgroundColor3 = color,
		BackgroundTransparency = 0.8,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 20),
		FontFace = DSF.BodyBold,
		Text = text,
		TextColor3 = readable,
		TextSize = 10,
		LayoutOrder = order,
		ZIndex = z,
		Parent = parent,
	}, {
		UIUtil.corner(UDim.new(0, 5)),
		UIUtil.padding(0, 7),
		create("UIStroke", {
			Color = color,
			Thickness = 1,
			Transparency = 0.35,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
	})
end

local function makeEmptyOrb(parent: Instance, tint: Color3, z: number)
	local ring: Frame = create("Frame", {
		Name = "EmptyOrb",
		BackgroundColor3 = D.WindowBottom,
		BackgroundTransparency = 0.35,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(62, 62),
		ZIndex = z,
		Parent = parent,
	}, {
		UIUtil.corner(UDim.new(1, 0)),
		create("UIStroke", {
			Color = tint,
			Thickness = 1.5,
			Transparency = 0.45,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
	})
	local s = Ornate.star(ring, 28, tint, 0, z + 1)
	s.Position = UDim2.fromScale(0.5, 0.5)
end

local function makeEmptyAuraOrb(parent: Instance, z: number)
	local ring: Frame = create("Frame", {
		Name = "EmptyAuraOrb",
		BackgroundColor3 = D.WindowBottom,
		BackgroundTransparency = 0.35,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(40, 40),
		ZIndex = z,
		Parent = parent,
	}, {
		UIUtil.corner(UDim.new(1, 0)),
		create("UIStroke", {
			Color = D.CardStroke,
			Thickness = 1.2,
			Transparency = 0.45,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
	})
	local s = Ornate.star(ring, 18, D.Muted, 0, z + 1)
	s.Position = UDim2.fromScale(0.5, 0.5)
end

local function makeAuraRarityChip(parent: Instance, text: string, color: Color3, z: number): TextLabel
	local readable = color:Lerp(Color3.new(1, 1, 1), 0.22)
	return create("TextLabel", {
		Name = "AuraRarityChip",
		BackgroundColor3 = color,
		BackgroundTransparency = 0.8,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 18),
		FontFace = DSF.BodyBold,
		Text = text,
		TextColor3 = readable,
		TextSize = 10,
		LayoutOrder = 1,
		ZIndex = z,
		Parent = parent,
	}, {
		UIUtil.corner(UDim.new(0, 5)),
		UIUtil.padding(0, 7),
		create("UIStroke", {
			Color = color,
			Thickness = 1,
			Transparency = 0.32,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
	})
end

local function resolveTradeErrorMessage(response: Net.Response): (string, UIBus.ToastKind)
	if type(response.message) == "string" and response.message ~= "" then
		local kind: UIBus.ToastKind = if response.errorCode == "ERR_INTERNAL" then "Error" else "Warning"
		return response.message, kind
	end
	local code = response.errorCode
	if code == "ERR_TRADE_BUSY" then
		return "Ce veilleur est déjà en échange ou occupé.", "Warning"
	elseif code == "ERR_TARGET_NOT_FOUND" then
		return "Ce veilleur n'est plus sur ce serveur.", "Warning"
	elseif code == "ERR_TRADE_SELF" then
		return "Tu ne peux pas échanger avec toi-même.", "Warning"
	elseif code == "ERR_RATE_LIMITED" or code == "ERR_COOLDOWN_ACTIVE" then
		return "Patiente un instant avant de renvoyer une invitation.", "Warning"
	end
	return "Impossible d'envoyer l'invitation d'échange pour le moment.", "Error"
end

-- ============================================================================
-- UI hierarchy (ASTREIA strict DA: Ornate double gold frame, night-blue glass)
-- ============================================================================

local screenGui: ScreenGui = create("ScreenGui", {
	Name = "AstreiaPlayerInspect",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	DisplayOrder = 36,
	Enabled = false,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Parent = playerGui,
})

local backdrop: TextButton = create("TextButton", {
	Name = "Backdrop",
	AutoButtonColor = false,
	Text = "",
	BackgroundColor3 = Color3.fromRGB(4, 6, 18),
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	ZIndex = 0,
	Parent = screenGui,
})

local canvas: Frame = create("Frame", {
	Name = "Canvas",
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	ZIndex = 1,
	Parent = screenGui,
})
local canvasScale = UIUtil.attachAutoScale(canvas)

local cardRoot: Frame = create("Frame", {
	Name = "InspectCard",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(CARD_W, CARD_H),
	ZIndex = 2,
	Parent = canvas,
})
local cardScale: UIScale = create("UIScale", { Scale = 1, Parent = cardRoot })

local window = Ornate.frame({
	Name = "Window",
	Size = UDim2.fromScale(1, 1),
	ZIndex = 2,
	Parent = cardRoot,
}, { corners = true })

local closeButton = Ornate.closeButton(window, 12)
closeButton.Size = UDim2.fromOffset(36, 36)
closeButton.Position = UDim2.new(1, -20, 0, 20)
closeButton.TextSize = 16

-- Header ---------------------------------------------------------------------

local header: Frame = create("Frame", {
	Name = "Header",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(20, 18),
	Size = UDim2.new(1, -40, 0, 78),
	ZIndex = 5,
	Parent = window,
})

local avatarHolder: Frame = create("Frame", {
	Name = "AvatarHolder",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(0, 6),
	Size = UDim2.fromOffset(66, 66),
	ZIndex = 6,
	Parent = header,
})

local avatarImage: ImageLabel = create("ImageLabel", {
	Name = "Avatar",
	BackgroundColor3 = D.WindowBottom,
	Size = UDim2.fromScale(1, 1),
	Image = "",
	ZIndex = 6,
	Parent = avatarHolder,
}, {
	UIUtil.corner(UDim.new(1, 0)),
	create("UIStroke", {
		Color = D.Gold,
		Thickness = 2,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
})

local statusDot: Frame = create("Frame", {
	Name = "StatusDot",
	BackgroundColor3 = OFFLINE_COLOR,
	AnchorPoint = Vector2.new(1, 1),
	Position = UDim2.new(1, -1, 1, -1),
	Size = UDim2.fromOffset(14, 14),
	ZIndex = 8,
	Parent = avatarHolder,
}, {
	UIUtil.corner(UDim.new(1, 0)),
	create("UIStroke", {
		Color = D.WindowBg,
		Thickness = 2,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
})

local identityBlock: Frame = create("Frame", {
	Name = "Identity",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(78, 4),
	Size = UDim2.new(1, -114, 1, -4),
	ZIndex = 6,
	Parent = header,
})

local displayNameLabel: TextLabel = create("TextLabel", {
	Name = "DisplayName",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(0, 0),
	Size = UDim2.new(1, 0, 0, 24),
	FontFace = DSF.TitleBold,
	Text = "Veilleur",
	TextColor3 = D.Title,
	TextSize = 20,
	TextTruncate = Enum.TextTruncate.AtEnd,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextStrokeColor3 = D.WindowBottom,
	TextStrokeTransparency = 0.7,
	ZIndex = 6,
	Parent = identityBlock,
})

local sublineLabel: TextLabel = create("TextLabel", {
	Name = "Username",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(0, 26),
	Size = UDim2.new(1, 0, 0, 16),
	FontFace = DSF.Body,
	Text = "",
	TextColor3 = D.Muted,
	TextSize = 12,
	TextTruncate = Enum.TextTruncate.AtEnd,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 6,
	Parent = identityBlock,
})

local titleBadge: Frame = create("Frame", {
	Name = "TitleBadge",
	BackgroundColor3 = D.SecondaryBg,
	BackgroundTransparency = 0.16,
	Position = UDim2.fromOffset(0, 47),
	AutomaticSize = Enum.AutomaticSize.X,
	Size = UDim2.fromOffset(0, 22),
	ClipsDescendants = true,
	ZIndex = 6,
	Parent = identityBlock,
}, {
	UIUtil.corner(UDim.new(0, 6)),
	UIUtil.padding(0, 9),
	create("UISizeConstraint", { MaxSize = Vector2.new(256, 22) }),
})
local titleBadgeStroke: UIStroke = create("UIStroke", {
	Color = D.Gold,
	Thickness = 1,
	Transparency = 0.4,
	ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	Parent = titleBadge,
})
local titleLabel: TextLabel = create("TextLabel", {
	Name = "TitleText",
	BackgroundTransparency = 1,
	AutomaticSize = Enum.AutomaticSize.X,
	Size = UDim2.fromOffset(0, 22),
	FontFace = DSF.BodyBold,
	Text = "Veilleur d'Astreia",
	TextColor3 = D.Gold,
	TextSize = 12,
	TextTruncate = Enum.TextTruncate.AtEnd,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 7,
	Parent = titleBadge,
})

-- Gold divider rule ----------------------------------------------------------

Ornate.line(window, {
	AnchorPoint = Vector2.new(1, 0.5),
	Position = UDim2.new(0.5, -12, 0, 104),
	Size = UDim2.new(0.4, 0, 0, 1),
	ZIndex = 5,
}, true, false)
Ornate.line(window, {
	AnchorPoint = Vector2.new(0, 0.5),
	Position = UDim2.new(0.5, 12, 0, 104),
	Size = UDim2.new(0.4, 0, 0, 1),
	ZIndex = 5,
}, false, true)
Ornate.star(window, 12, D.GoldBright, 0, 5).Position = UDim2.new(0.5, 0, 0, 104)

-- Double 3D Showcase ---------------------------------------------------------

local showcaseRow: Frame = create("Frame", {
	Name = "ShowcaseRow",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(20, 116),
	Size = UDim2.new(1, -40, 0, 178),
	ZIndex = 5,
	Parent = window,
})

local function buildShowcaseCard(name: string, heading: string, xPos: UDim2, anchorX: number): (Frame, UIStroke, Frame, TextLabel, Frame)
	local card, stroke = Ornate.card({
		Name = name,
		AnchorPoint = Vector2.new(anchorX, 0),
		Position = xPos,
		Size = UDim2.fromOffset(184, 178),
		ZIndex = 5,
		Parent = showcaseRow,
	}, false)

	create("TextLabel", {
		Name = "Caption",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(8, 8),
		Size = UDim2.new(1, -16, 0, 14),
		FontFace = DSF.BodyBold,
		Text = heading,
		TextColor3 = D.Gold,
		TextSize = 10,
		TextXAlignment = Enum.TextXAlignment.Center,
		ZIndex = 6,
		Parent = card,
	})

	local viewportHost: Frame = create("Frame", {
		Name = "ViewportHost",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 24),
		Size = UDim2.fromOffset(96, 96),
		ZIndex = 6,
		Parent = card,
	})

	local itemName: TextLabel = create("TextLabel", {
		Name = "ItemName",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(8, 122),
		Size = UDim2.new(1, -16, 0, 18),
		FontFace = DSF.BodyBold,
		Text = "",
		TextColor3 = D.Title,
		TextSize = 13,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextXAlignment = Enum.TextXAlignment.Center,
		ZIndex = 6,
		Parent = card,
	})

	local chipsRow: Frame = create("Frame", {
		Name = "Chips",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(6, 145),
		Size = UDim2.new(1, -12, 0, 22),
		ClipsDescendants = true,
		ZIndex = 6,
		Parent = card,
	}, {
		create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 4),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})

	return card, stroke, viewportHost, itemName, chipsRow
end

local _, companionStroke, companionViewportHost, companionNameLabel, companionChipsRow =
	buildShowcaseCard("CompanionCard", "COMPAGNON", UDim2.fromOffset(0, 0), 0)
local _, rarestStroke, rarestViewportHost, rarestNameLabel, rarestChipsRow =
	buildShowcaseCard("RarestStarCard", "ÉTOILE LA PLUS RARE", UDim2.fromScale(1, 0), 1)

-- Celestial Aura banner (compact 68 px band between showcases and stats) -----

local auraBanner, auraBannerStroke = Ornate.card({
	Name = "AuraBanner",
	Position = UDim2.fromOffset(20, 304),
	Size = UDim2.new(1, -40, 0, 68),
	ZIndex = 5,
	Parent = window,
}, false)

local auraInnerHairline: Frame = create("Frame", {
	Name = "InnerHairline",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.new(1, -6, 1, -6),
	Visible = false,
	ZIndex = 6,
	Parent = auraBanner,
}, {
	UIUtil.corner(UDim.new(0, 6)),
	create("UIStroke", {
		Color = D.Gold,
		Thickness = 1,
		Transparency = 0.55,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
})

local auraTintClip: Frame = create("Frame", {
	Name = "TintClip",
	BackgroundTransparency = 1,
	ClipsDescendants = true,
	Size = UDim2.fromScale(1, 1),
	ZIndex = 5,
	Parent = auraBanner,
}, {
	UIUtil.corner(DS.CardCorner),
})

local auraTint: Frame = create("Frame", {
	Name = "AuraTint",
	BackgroundColor3 = D.Gold,
	BackgroundTransparency = 0.88,
	BorderSizePixel = 0,
	Size = UDim2.fromScale(1, 1),
	Visible = false,
	ZIndex = 5,
	Parent = auraTintClip,
}, {
	create("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.2),
			NumberSequenceKeypoint.new(0.55, 0.82),
			NumberSequenceKeypoint.new(1, 1),
		}),
	}),
})

local auraSlot: Frame = create("Frame", {
	Name = "AuraSlot",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0, 0.5),
	Position = UDim2.new(0, 12, 0.5, 0),
	Size = UDim2.fromOffset(46, 46),
	ZIndex = 7,
	Parent = auraBanner,
})

local auraInfoBlock: Frame = create("Frame", {
	Name = "AuraInfo",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(68, 7),
	Size = UDim2.new(1, -80, 1, -14),
	ZIndex = 7,
	Parent = auraBanner,
})

local auraTopRow: Frame = create("Frame", {
	Name = "TopRow",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(0, 0),
	Size = UDim2.new(1, 0, 0, 18),
	ZIndex = 7,
	Parent = auraInfoBlock,
})

local auraCaptionLabel: TextLabel = create("TextLabel", {
	Name = "Caption",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(0, 0),
	Size = UDim2.new(1, -108, 1, 0),
	FontFace = DSF.BodyBold,
	Text = "AURA CÉLESTE",
	TextColor3 = D.Gold,
	TextSize = 10,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 8,
	Parent = auraTopRow,
})

local auraRarityHost: Frame = create("Frame", {
	Name = "RarityHost",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(1, 0.5),
	Position = UDim2.new(1, 0, 0.5, 0),
	Size = UDim2.fromOffset(108, 18),
	ZIndex = 8,
	Parent = auraTopRow,
}, {
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Right,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

local auraNameLabel: TextLabel = create("TextLabel", {
	Name = "AuraName",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(0, 18),
	Size = UDim2.new(1, 0, 0, 18),
	FontFace = DSF.BodyBold,
	Text = "",
	TextColor3 = Theme.Colors.Ink,
	TextSize = 14,
	TextTruncate = Enum.TextTruncate.AtEnd,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 8,
	Parent = auraInfoBlock,
})

local auraDescLabel: TextLabel = create("TextLabel", {
	Name = "AuraDescription",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(0, 37),
	Size = UDim2.new(1, 0, 0, 16),
	FontFace = DSF.Body,
	Text = "",
	TextColor3 = D.Secondary,
	TextSize = 11,
	TextTruncate = Enum.TextTruncate.AtEnd,
	TextXAlignment = Enum.TextXAlignment.Left,
	Visible = false,
	ZIndex = 8,
	Parent = auraInfoBlock,
})

-- Twilight stats bar (2 compact tiles) ---------------------------------------

local statsRow: Frame = create("Frame", {
	Name = "StatsRow",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(20, 382),
	Size = UDim2.new(1, -40, 0, 60),
	ZIndex = 5,
	Parent = window,
})

local function buildStatTile(name: string, labelText: string, valueColor: Color3, xPos: UDim2, anchorX: number): TextLabel
	local tile = Ornate.card({
		Name = name,
		AnchorPoint = Vector2.new(anchorX, 0),
		Position = xPos,
		Size = UDim2.fromOffset(184, 60),
		ZIndex = 5,
		Parent = statsRow,
	}, false)

	create("TextLabel", {
		Name = "Label",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 9),
		Size = UDim2.new(1, -20, 0, 14),
		FontFace = DSF.Body,
		Text = labelText,
		TextColor3 = D.Muted,
		TextSize = 10,
		TextXAlignment = Enum.TextXAlignment.Center,
		ZIndex = 6,
		Parent = tile,
	})

	return create("TextLabel", {
		Name = "Value",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 26),
		Size = UDim2.new(1, -20, 0, 26),
		FontFace = DSF.BodyBold,
		Text = "-",
		TextColor3 = valueColor,
		TextSize = 19,
		TextXAlignment = Enum.TextXAlignment.Center,
		ZIndex = 6,
		Parent = tile,
	})
end

local caughtValueLabel = buildStatTile("CaughtTile", "CAPTURES TOTALES", D.GoldBright, UDim2.fromOffset(0, 0), 0)
local indexValueLabel = buildStatTile("IndexTile", "INDEX STELLAIRE", D.Title, UDim2.fromScale(1, 0), 1)

-- Footer quick actions -------------------------------------------------------

local footer: Frame = create("Frame", {
	Name = "Footer",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(20, 456),
	Size = UDim2.new(1, -40, 0, 46),
	ZIndex = 6,
	Parent = window,
})

local tradeButton = Widgets.button({
	text = "Échanger",
	variant = "primary",
	size = Vector2.new(236, 44),
	position = UDim2.fromOffset(0, 1),
	textSize = 16,
	z = 8,
	parent = footer,
})
tradeButton.Name = "TradeButton"
local tradeButtonGradient = tradeButton:FindFirstChild("Fill") :: UIGradient?

local closeActionButton = Widgets.button({
	text = "Fermer",
	variant = "secondary",
	size = Vector2.new(132, 44),
	anchor = Vector2.new(1, 0),
	position = UDim2.new(1, 0, 0, 1),
	textSize = 15,
	z = 8,
	parent = footer,
})
closeActionButton.Name = "CloseButton"

-- ============================================================================
-- State & responsive fitting
-- ============================================================================

local isOpen = false
local openGen = 0
local currentData: InspectData? = nil
local tradeBusy = false
local lastClickInspectAt = 0

local watchedAuraPlayer: Player? = nil
local equippedAuraConn: RBXScriptConnection? = nil
local activeAuraRing: Frame? = nil
local auraSpinConn: RBXScriptConnection? = nil

local inspectPrompts: { [Player]: ProximityPrompt } = {}

local function syncAuraSpinLoop()
	local shouldSpin = isOpen and activeAuraRing ~= nil and not Settings.reducedMotion()
	if shouldSpin then
		if auraSpinConn == nil then
			auraSpinConn = RunService.RenderStepped:Connect(function(dt: number)
				local ring = activeAuraRing
				if not isOpen or ring == nil or ring.Parent == nil or Settings.reducedMotion() then
					if auraSpinConn then
						auraSpinConn:Disconnect()
						auraSpinConn = nil
					end
					return
				end
				ring.Rotation = (ring.Rotation + dt * 11) % 360
			end)
		end
	elseif auraSpinConn ~= nil then
		auraSpinConn:Disconnect()
		auraSpinConn = nil
	end
end

local function clearAuraSlot()
	activeAuraRing = nil
	syncAuraSpinLoop()
	clearContainer(auraSlot)
	clearContainer(auraRarityHost)
end

local function unbindAuraWatcher()
	if equippedAuraConn then
		equippedAuraConn:Disconnect()
		equippedAuraConn = nil
	end
	watchedAuraPlayer = nil
end

local function renderAuraSection(onlinePlayer: Player?)
	clearAuraSlot()

	if onlinePlayer == nil then
		auraBannerStroke.Color = D.CardStroke
		auraBannerStroke.Thickness = DS.CardStroke
		auraBannerStroke.Transparency = 0.3
		auraInnerHairline.Visible = false
		auraTint.Visible = false
		auraCaptionLabel.TextTransparency = 0.3
		makeEmptyAuraOrb(auraSlot, 7)

		auraNameLabel.FontFace = DSF.Body
		auraNameLabel.TextSize = 11
		auraNameLabel.TextColor3 = Theme.Colors.InkMuted
		auraNameLabel.TextWrapped = true
		auraNameLabel.Position = UDim2.fromOffset(0, 20)
		auraNameLabel.Size = UDim2.new(1, 0, 0, 30)
		auraNameLabel.TextYAlignment = Enum.TextYAlignment.Top
		auraNameLabel.Text = "Aura céleste visible en jeu (joueur hors-ligne)"
		auraDescLabel.Visible = false
		return
	end

	local auraId = CelestialAuraClient.GetPlayerEquippedId(onlinePlayer)
	local aura = if auraId then CelestialAuraClient.GetById(auraId) else nil
	if aura then
		local rarityCfg = if Config.RaritiesById then Config.RaritiesById[aura.Rarity] else nil
		local rarityColor = if rarityCfg and typeof(rarityCfg.Color) == "Color3"
			then rarityCfg.Color :: Color3
			else D.Gold
		local rarityName = if rarityCfg and type(rarityCfg.DisplayName) == "string"
			then rarityCfg.DisplayName :: string
			else aura.Rarity
		local palette = AuraEmblems.getPalette(aura.Id)

		local _, ring = AuraEmblems.build(auraSlot, aura.Id, 46, false, 7)
		activeAuraRing = ring
		syncAuraSpinLoop()

		auraBannerStroke.Color = rarityColor
		auraBannerStroke.Thickness = 1.6
		auraBannerStroke.Transparency = 0.12
		auraInnerHairline.Visible = true
		auraTint.BackgroundColor3 = palette.primary
		auraTint.Visible = true
		auraCaptionLabel.TextTransparency = 0

		makeAuraRarityChip(auraRarityHost, rarityName, rarityColor, 8)

		auraNameLabel.FontFace = DSF.BodyBold
		auraNameLabel.TextSize = 14
		auraNameLabel.TextColor3 = Theme.Colors.Ink
		auraNameLabel.TextWrapped = false
		auraNameLabel.Position = UDim2.fromOffset(0, 18)
		auraNameLabel.Size = UDim2.new(1, 0, 0, 18)
		auraNameLabel.TextYAlignment = Enum.TextYAlignment.Center
		auraNameLabel.Text = aura.DisplayName

		auraDescLabel.Text = aura.Description
		auraDescLabel.Visible = true
	else
		auraBannerStroke.Color = D.CardStroke
		auraBannerStroke.Thickness = DS.CardStroke
		auraBannerStroke.Transparency = 0.25
		auraInnerHairline.Visible = false
		auraTint.Visible = false
		auraCaptionLabel.TextTransparency = 0.25
		makeEmptyAuraOrb(auraSlot, 7)

		auraNameLabel.FontFace = DSF.Body
		auraNameLabel.TextSize = 12
		auraNameLabel.TextColor3 = Theme.Colors.InkMuted
		auraNameLabel.TextWrapped = false
		auraNameLabel.Position = UDim2.fromOffset(0, 22)
		auraNameLabel.Size = UDim2.new(1, 0, 0, 22)
		auraNameLabel.TextYAlignment = Enum.TextYAlignment.Center
		auraNameLabel.Text = "Aucune aura céleste équipée"
		auraDescLabel.Visible = false
	end
end

local function bindAuraWatcher(targetUserId: number)
	unbindAuraWatcher()
	local onlinePlayer = Players:GetPlayerByUserId(targetUserId)
	renderAuraSection(onlinePlayer)

	if onlinePlayer then
		watchedAuraPlayer = onlinePlayer
		equippedAuraConn = onlinePlayer:GetAttributeChangedSignal(EQUIPPED_AURA_ATTR):Connect(function()
			if not isOpen or currentData == nil or currentData.userId ~= targetUserId then
				return
			end
			renderAuraSection(onlinePlayer)
		end)
	end
end

local function syncPromptsEnabled()
	local enabled = not UIBus.IsFocused() and not isOpen
	for _, prompt in inspectPrompts do
		if prompt.Parent then
			prompt.Enabled = enabled
		end
	end
end

local function computeFitScale(): number
	local scale = if canvasScale.Scale > 0.01 then canvasScale.Scale else 1
	local available = screenGui.AbsoluteSize / scale
	if available.X <= 0 or available.Y <= 0 then
		return 1
	end
	local topInsetVirtual = GuiService:GetGuiInset().Y / scale
	local safeHeight = math.max(120, available.Y - topInsetVirtual - 2 * FIT_MARGIN)
	local fitX = (available.X - 2 * FIT_MARGIN) / CARD_W
	local fitY = safeHeight / CARD_H
	cardRoot.Position = UDim2.new(0.5, 0, 0.5, math.round(topInsetVirtual * 0.5))
	return math.clamp(math.min(1, fitX, fitY), 0.48, 1)
end

local function setTradeButtonState(enabled: boolean, label: string)
	tradeButton.Text = label
	Widgets.setEnabled(tradeButton, enabled)
	if tradeButtonGradient then
		tradeButtonGradient.Enabled = enabled
	end
	tradeButton.BackgroundColor3 = if enabled then Color3.new(1, 1, 1) else D.CloseBg
	tradeButton.TextColor3 = if enabled then D.ButtonText else D.Secondary
end

local function loadAvatarAsync(userId: number, requestGen: number)
	avatarImage.Image = fallbackHeadshotUrl(userId)
	if userId <= 0 then
		return
	end
	task.spawn(function()
		local ok, content, isReady = pcall(
			Players.GetUserThumbnailAsync,
			Players,
			userId,
			Enum.ThumbnailType.HeadShot,
			Enum.ThumbnailSize.Size150x150
		)
		if requestGen ~= openGen or not isOpen then
			return
		end
		if ok and type(content) == "string" and content ~= "" and isReady then
			avatarImage.Image = content
		end
	end)
end

local function renderLoadingState(targetUserId: number, requestGen: number)
	currentData = nil
	unbindAuraWatcher()
	clearAuraSlot()
	clearContainer(companionViewportHost)
	clearContainer(companionChipsRow)
	clearContainer(rarestViewportHost)
	clearContainer(rarestChipsRow)

	local onlinePlayer = Players:GetPlayerByUserId(targetUserId)
	displayNameLabel.Text = if onlinePlayer then onlinePlayer.DisplayName else "Veilleur"
	sublineLabel.Text = if onlinePlayer then ("@" .. onlinePlayer.Name .. " • Lecture des étoiles...") else "Lecture des étoiles..."
	statusDot.BackgroundColor3 = if onlinePlayer then ONLINE_COLOR else OFFLINE_COLOR
	titleLabel.Text = "Veilleur d'Astreia"
	titleLabel.TextColor3 = D.Gold
	titleBadgeStroke.Color = D.Gold

	companionStroke.Color = D.CardStroke
	companionStroke.Thickness = DS.CardStroke
	rarestStroke.Color = D.CardStroke
	rarestStroke.Thickness = DS.CardStroke

	makeEmptyOrb(companionViewportHost, D.Gold, 7)
	companionNameLabel.Text = "..."
	makeEmptyOrb(rarestViewportHost, D.Gold, 7)
	rarestNameLabel.Text = "..."

	auraBannerStroke.Color = D.CardStroke
	auraBannerStroke.Thickness = DS.CardStroke
	auraBannerStroke.Transparency = 0.25
	auraInnerHairline.Visible = false
	auraTint.Visible = false
	auraCaptionLabel.TextTransparency = 0.25
	makeEmptyAuraOrb(auraSlot, 7)
	auraNameLabel.FontFace = DSF.Body
	auraNameLabel.TextSize = 12
	auraNameLabel.TextColor3 = Theme.Colors.InkMuted
	auraNameLabel.TextWrapped = false
	auraNameLabel.Position = UDim2.fromOffset(0, 22)
	auraNameLabel.Size = UDim2.new(1, 0, 0, 22)
	auraNameLabel.TextYAlignment = Enum.TextYAlignment.Center
	auraNameLabel.Text = "..."
	auraDescLabel.Visible = false

	caughtValueLabel.Text = "-"
	indexValueLabel.Text = string.format("- / %d", getTotalStarsCount())
	setTradeButtonState(false, "Chargement...")
	loadAvatarAsync(targetUserId, requestGen)
end

local function renderInspectData(data: InspectData, requestGen: number)
	currentData = data
	clearContainer(companionViewportHost)
	clearContainer(companionChipsRow)
	clearContainer(rarestViewportHost)
	clearContainer(rarestChipsRow)

	local displayName = if type(data.displayName) == "string" and data.displayName ~= "" then data.displayName else "Veilleur"
	local username = if type(data.username) == "string" and data.username ~= "" then data.username else displayName
	local statusLabel = if data.isOnline then "En ligne" else "Hors-ligne"

	displayNameLabel.Text = displayName
	sublineLabel.Text = string.format("@%s • %s", username, statusLabel)
	statusDot.BackgroundColor3 = if data.isOnline then ONLINE_COLOR else OFFLINE_COLOR

	-- Equipped title
	local titleCfg = if type(data.titleId) == "string" and Config.TitlesById then Config.TitlesById[data.titleId] else nil
	local resolvedTitle = if type(data.titleName) == "string" and data.titleName ~= ""
		then data.titleName
		elseif titleCfg and type(titleCfg.DisplayName) == "string" then titleCfg.DisplayName
		else "Veilleur d'Astreia"
	local titleColor = if titleCfg and typeof(titleCfg.Color) == "Color3" then titleCfg.Color :: Color3 else D.Gold
	titleLabel.Text = resolvedTitle
	titleLabel.TextColor3 = titleColor:Lerp(Color3.new(1, 1, 1), 0.12)
	titleBadgeStroke.Color = titleColor

	loadAvatarAsync(data.userId, requestGen)

	-- Left showcase: Companion
	local companionStar = if type(data.companionStarId) == "string" and Config.StarsById then Config.StarsById[data.companionStarId] else nil
	if companionStar then
		local compRarity = Config.RaritiesById and Config.RaritiesById[companionStar.Rarity]
		local compColor = if compRarity and typeof(compRarity.Color) == "Color3" then compRarity.Color :: Color3 else D.Gold
		companionStroke.Color = compColor
		companionStroke.Thickness = 1.6
		StarViewport.create(companionViewportHost, companionStar.Id, 92, {
			z = 7,
			anchor = Vector2.new(0.5, 0.5),
			position = UDim2.fromScale(0.5, 0.5),
			showHalo = true,
			showSparkle = true,
		})
		companionNameLabel.Text = tostring(companionStar.DisplayName)
		if compRarity then
			makeCompactChip(companionChipsRow, tostring(compRarity.DisplayName), compColor, 1, 7)
		end
	else
		companionStroke.Color = D.CardStroke
		companionStroke.Thickness = DS.CardStroke
		makeEmptyOrb(companionViewportHost, LUMI_TINT, 7)
		companionNameLabel.Text = "Lumi Céleste"
		create("TextLabel", {
			Name = "EmptyHint",
			BackgroundTransparency = 1,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 20),
			FontFace = DSF.Body,
			Text = "Aucun compagnon",
			TextColor3 = D.Muted,
			TextSize = 11,
			LayoutOrder = 1,
			ZIndex = 7,
			Parent = companionChipsRow,
		})
	end

	-- Right showcase: Rarest star
	local rarestStar = if type(data.rarestStarId) == "string" and Config.StarsById then Config.StarsById[data.rarestStarId] else nil
	if rarestStar or (type(data.rarestStarId) == "string" and data.rarestStarId ~= "") then
		local rarestId = if rarestStar then rarestStar.Id else data.rarestStarId :: string
		local rarityId = if type(data.rarestRarity) == "string" and data.rarestRarity ~= ""
			then data.rarestRarity
			elseif rarestStar then rarestStar.Rarity
			else nil
		local rarityCfg = if rarityId and Config.RaritiesById then Config.RaritiesById[rarityId] else nil
		local mutationCfg = if type(data.rarestMutationId) == "string" and Config.MutationsById
			then Config.MutationsById[data.rarestMutationId]
			else nil
		local rarityColor = if rarityCfg and typeof(rarityCfg.Color) == "Color3" then rarityCfg.Color :: Color3 else D.Gold
		local frameAccent = if mutationCfg and typeof(mutationCfg.Color) == "Color3" then mutationCfg.Color :: Color3 else rarityColor

		rarestStroke.Color = frameAccent
		rarestStroke.Thickness = 1.8
		StarViewport.create(rarestViewportHost, rarestId, 92, {
			z = 7,
			anchor = Vector2.new(0.5, 0.5),
			position = UDim2.fromScale(0.5, 0.5),
			mutationId = data.rarestMutationId,
			showHalo = true,
			showSparkle = true,
		})
		local rarestDisplay = if type(data.rarestStarName) == "string" and data.rarestStarName ~= ""
			then data.rarestStarName
			elseif rarestStar then tostring(rarestStar.DisplayName)
			else rarestId
		rarestNameLabel.Text = rarestDisplay

		if rarityCfg then
			makeCompactChip(rarestChipsRow, tostring(rarityCfg.DisplayName), rarityColor, 1, 7)
		end
		if mutationCfg then
			local mutColor = if typeof(mutationCfg.Color) == "Color3" then mutationCfg.Color :: Color3 else D.GoldBright
			makeCompactChip(rarestChipsRow, tostring(mutationCfg.DisplayName), mutColor, 2, 7)
		end
	else
		rarestStroke.Color = D.CardStroke
		rarestStroke.Thickness = DS.CardStroke
		makeEmptyOrb(rarestViewportHost, D.Muted, 7)
		rarestNameLabel.Text = "Aucune étoile"
		create("TextLabel", {
			Name = "EmptyHint",
			BackgroundTransparency = 1,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 20),
			FontFace = DSF.Body,
			Text = "Carnet vierge",
			TextColor3 = D.Muted,
			TextSize = 11,
			LayoutOrder = 1,
			ZIndex = 7,
			Parent = rarestChipsRow,
		})
	end

	-- Live Celestial Aura band (authoritative replicated EquippedAuraId attribute)
	bindAuraWatcher(data.userId)

	-- Stats tiles
	local totalCaught = if type(data.totalCaught) == "number" then math.max(0, math.floor(data.totalCaught)) else 0
	local discovered = if type(data.discoveredCount) == "number" then math.max(0, math.floor(data.discoveredCount)) else 0
	local totalStars = getTotalStarsCount()
	caughtValueLabel.Text = UIUtil.formatNumber(totalCaught)
	indexValueLabel.Text = string.format("%d / %d", discovered, totalStars)

	-- Trade action button
	local isSelf = data.userId == localPlayer.UserId
	if isSelf then
		setTradeButtonState(false, "Ton profil")
	elseif not data.isOnline then
		setTradeButtonState(false, "Hors-ligne")
	elseif data.canTrade == true then
		setTradeButtonState(true, "Échanger")
	else
		setTradeButtonState(false, "En échange")
	end
end

-- ============================================================================
-- Open / close lifecycle
-- ============================================================================

local function closeInspect(silent: boolean?)
	if not isOpen then
		return
	end
	isOpen = false
	openGen += 1
	currentData = nil
	tradeBusy = false
	unbindAuraWatcher()
	activeAuraRing = nil
	syncAuraSpinLoop()
	UIBus.SetModalBlur(INSPECT_BLUR_OWNER, false)
	syncPromptsEnabled()

	if not silent then
		Audio.PlayUI("Close")
	end

	local closeGen = openGen
	if silent or Settings.reducedMotion() then
		screenGui.Enabled = false
		backdrop.BackgroundTransparency = 1
		clearAuraSlot()
		clearContainer(companionViewportHost)
		clearContainer(rarestViewportHost)
		return
	end

	local fit = computeFitScale()
	UIUtil.tween(backdrop, BACKDROP_TWEEN, { BackgroundTransparency = 1 })
	local tween = UIUtil.tween(cardScale, CLOSE_TWEEN, { Scale = 0.94 * fit })
	tween.Completed:Once(function()
		if closeGen == openGen and not isOpen then
			screenGui.Enabled = false
			clearAuraSlot()
			clearContainer(companionViewportHost)
			clearContainer(rarestViewportHost)
		end
	end)
end

local function openInspect(targetUserId: number)
	if type(targetUserId) ~= "number" or targetUserId == 0 or (targetUserId < 0 and not RunService:IsStudio()) then
		return
	end
	if UIBus.IsFocused() then
		return
	end

	openGen += 1
	local requestGen = openGen
	local wasOpen = isOpen
	isOpen = true
	tradeBusy = false

	renderLoadingState(targetUserId, requestGen)
	screenGui.Enabled = true
	UIBus.SetModalBlur(INSPECT_BLUR_OWNER, true, INSPECT_BLUR_SIZE)
	syncPromptsEnabled()

	local fit = computeFitScale()
	if not wasOpen then
		Audio.PlayUI("Open", 1.05)
		if Settings.reducedMotion() then
			backdrop.BackgroundTransparency = 0.52
			cardScale.Scale = fit
		else
			backdrop.BackgroundTransparency = 1
			cardScale.Scale = 0.92 * fit
			UIUtil.tween(backdrop, BACKDROP_TWEEN, { BackgroundTransparency = 0.52 })
			UIUtil.tween(cardScale, OPEN_TWEEN, { Scale = fit })
		end
	else
		Audio.PlayUI("Click", 1.05)
		cardScale.Scale = fit
	end

	task.spawn(function()
		local response = Net.invoke("GetPlayerInspect" :: any, { targetUserId = targetUserId }, 8)
		if requestGen ~= openGen or not isOpen then
			return
		end
		if response.ok and type(response.data) == "table" then
			renderInspectData(response.data :: InspectData, requestGen)
		else
			local errMsg = if type(response.message) == "string" and response.message ~= ""
				then response.message
				else "Impossible d'inspecter ce veilleur pour l'instant."
			Toast.show(errMsg, "Error", 3)
			closeInspect(true)
		end
	end)
end

-- Refit dynamically if viewport resizes / rotates while open
local function refitIfOpen()
	if isOpen then
		cardScale.Scale = computeFitScale()
	end
end
screenGui:GetPropertyChangedSignal("AbsoluteSize"):Connect(refitIfOpen)
canvasScale:GetPropertyChangedSignal("Scale"):Connect(refitIfOpen)
local topbarConn = GuiService:GetPropertyChangedSignal("TopbarInset"):Connect(refitIfOpen)

-- ============================================================================
-- Button & modal event bindings
-- ============================================================================

UIUtil.bindButton(closeButton, function()
	closeInspect(false)
end, { silent = true })

UIUtil.bindButton(closeActionButton, function()
	closeInspect(false)
end, { silent = true })

backdrop.Activated:Connect(function()
	closeInspect(false)
end)

UIUtil.bindButton(tradeButton, function()
	if tradeBusy or tradeButton:GetAttribute("Disabled") then
		return
	end
	local data = currentData
	if not data or data.userId == localPlayer.UserId or data.canTrade ~= true then
		return
	end
	Audio.PlayUI("Click")
	tradeBusy = true
	setTradeButtonState(false, "Envoi...")
	task.spawn(function()
		local response = Net.invoke("RequestTradeInvite", { targetUserId = data.userId }, 8)
		tradeBusy = false
		if response.ok then
			Toast.show("Invitation d'échange envoyée à " .. tostring(data.displayName or "ce veilleur") .. " (30 s).", "Success", 3)
			if currentData == data then
				closeInspect(true)
			end
		else
			local msg, kind = resolveTradeErrorMessage(response)
			Toast.show(msg, kind, 3)
			if currentData == data then
				closeInspect(true)
			end
		end
	end)
end, { silent = true })

-- Trigger 1: UIBus signal (Leaderboards, HubPodiums, etc.)
UIBus.InspectPlayer:Connect(function(targetUserId: number)
	openInspect(targetUserId)
end)

-- Close on CloseAllPanels, other modal opening, or focus mode starting
UIBus.CloseAllPanels:Connect(function()
	closeInspect(true)
end)

UIBus.PanelStateChanged:Connect(function(_name: UIBus.PanelName, opened: boolean)
	if opened and isOpen then
		closeInspect(true)
	end
end)

UIBus.FocusModeChanged:Connect(function(focused: boolean)
	if focused and isOpen then
		closeInspect(true)
	end
	syncPromptsEnabled()
end)

-- ============================================================================
-- Trigger 2: Direct world click / tap on another player + Escape close
-- ============================================================================

local function isHoldingActiveToolOrCatching(): boolean
	if localPlayer:GetAttribute("IsCatching") == true then
		return true
	end
	local character = localPlayer.Character
	if character and character:FindFirstChildOfClass("Tool") ~= nil then
		return true
	end
	return false
end

local function findOtherPlayerFromHit(instance: Instance?): Player?
	local current = instance
	while current and current ~= Workspace do
		if current:IsA("Model") then
			local owner = Players:GetPlayerFromCharacter(current)
			if owner then
				if owner ~= localPlayer then
					return owner
				end
				return nil
			end
		end
		current = current.Parent
	end
	return nil
end

local function tryWorldInspectAtViewportPoint(viewportX: number, viewportY: number)
	if isOpen or UIBus.IsFocused() or UIBus.IsModalOpen() or isHoldingActiveToolOrCatching() then
		return
	end

	local now = os.clock()
	if now - lastClickInspectAt < CLICK_DEBOUNCE_SECONDS then
		return
	end

	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end

	local ray = camera:ViewportPointToRay(viewportX, viewportY)

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	local localChar = localPlayer.Character
	if localChar then
		rayParams.FilterDescendantsInstances = { localChar }
	end

	local hit = Workspace:Raycast(ray.Origin, ray.Direction * RAYCAST_MAX_DISTANCE, rayParams)
	if not hit or not hit.Instance then
		return
	end

	-- Never hijack clicks/taps directed at catchable stars in Workspace.SpawnedStars
	local spawnedStars = Workspace:FindFirstChild("SpawnedStars")
	if spawnedStars and hit.Instance:IsDescendantOf(spawnedStars) then
		return
	end

	local targetPlayer = findOtherPlayerFromHit(hit.Instance)
	if targetPlayer then
		lastClickInspectAt = now
		openInspect(targetPlayer.UserId)
	end
end

UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	if isOpen and (input.KeyCode == Enum.KeyCode.Escape or input.KeyCode == Enum.KeyCode.ButtonB) then
		if not gameProcessed then
			closeInspect(false)
		end
		return
	end

	if gameProcessed then
		return
	end
	-- Touch taps are handled exclusively by TouchTapInWorld below so camera drags
	-- and mobile star-catch interactions are never intercepted.
	if input.UserInputType ~= Enum.UserInputType.MouseButton1 then
		return
	end

	local inset = GuiService:GetGuiInset()
	local pos = input.Position
	tryWorldInspectAtViewportPoint(pos.X + inset.X, pos.Y + inset.Y)
end)

UserInputService.TouchTapInWorld:Connect(function(touchPos: Vector2, processedByUI: boolean)
	if processedByUI then
		return
	end
	local inset = GuiService:GetGuiInset()
	tryWorldInspectAtViewportPoint(touchPos.X + inset.X, touchPos.Y + inset.Y)
end)

-- ============================================================================
-- Trigger 3: Local ProximityPrompt "AstreiaInspectPrompt" on other players
-- ============================================================================

local charAddedConns: { [Player]: RBXScriptConnection } = {}
local charRemovingConns: { [Player]: RBXScriptConnection } = {}

local function destroyPromptFor(other: Player)
	local old = inspectPrompts[other]
	if old then
		inspectPrompts[other] = nil
		old:Destroy()
	end
end

local function attachInspectPrompt(other: Player)
	if other == localPlayer then
		return
	end

	local function onCharacter(character: Model)
		local rootPart = character:WaitForChild("HumanoidRootPart", 10)
		if not rootPart or not other.Parent or other.Character ~= character then
			return
		end
		destroyPromptFor(other)

		local prompt: ProximityPrompt = create("ProximityPrompt", {
			Name = PROMPT_NAME,
			ActionText = "Inspecter",
			ObjectText = other.DisplayName,
			KeyboardKeyCode = Enum.KeyCode.R,
			GamepadKeyCode = Enum.KeyCode.ButtonL2,
			UIOffset = Vector2.new(0, 62),
			HoldDuration = 0,
			MaxActivationDistance = 11,
			RequiresLineOfSight = false,
			Enabled = not UIBus.IsFocused() and not isOpen,
			Parent = rootPart,
		})
		inspectPrompts[other] = prompt

		prompt.Triggered:Connect(function()
			if UIBus.IsFocused() or isOpen then
				return
			end
			openInspect(other.UserId)
		end)
	end

	if other.Character then
		task.spawn(onCharacter, other.Character)
	end
	charAddedConns[other] = other.CharacterAdded:Connect(onCharacter)
	charRemovingConns[other] = other.CharacterRemoving:Connect(function()
		destroyPromptFor(other)
	end)
end

for _, other in Players:GetPlayers() do
	attachInspectPrompt(other)
end
Players.PlayerAdded:Connect(attachInspectPrompt)
Players.PlayerRemoving:Connect(function(other: Player)
	if watchedAuraPlayer == other then
		unbindAuraWatcher()
		if isOpen and currentData and currentData.userId == other.UserId then
			renderAuraSection(nil)
		end
	end
	local addConn = charAddedConns[other]
	if addConn then
		addConn:Disconnect()
		charAddedConns[other] = nil
	end
	local remConn = charRemovingConns[other]
	if remConn then
		remConn:Disconnect()
		charRemovingConns[other] = nil
	end
	destroyPromptFor(other)
end)

-- React immediately if the player toggles ReducedMotion while inspecting an aura
local settingsConn = Settings.Changed:Connect(function(key)
	if key == "ReducedMotion" then
		syncAuraSpinLoop()
	end
end)

script.Destroying:Connect(function()
	unbindAuraWatcher()
	clearAuraSlot()
	topbarConn:Disconnect()
	settingsConn:Disconnect()
	for other, conn in charAddedConns do
		conn:Disconnect()
		charAddedConns[other] = nil
	end
	for other, conn in charRemovingConns do
		conn:Disconnect()
		charRemovingConns[other] = nil
	end
	for other in inspectPrompts do
		destroyPromptFor(other)
	end
end)
