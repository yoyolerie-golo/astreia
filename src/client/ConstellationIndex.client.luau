--!strict
--[[
	ASTREIA - Constellation Index (Phase 3 / V7)
	Opened by the HUD "Index" button or the C key (UIBus "Index").

	All stars in Config.Stars (classic constellation + peripheral Secret Stars
	arc) are drawn on a night-sky map. Discovered stars glow in their colours;
	undiscovered classic stars are silhouettes with "???"; undiscovered Secret
	Stars show their poetic "Lieu & Météo" clue without spoiling name or stats.
	The detail pane also equips / unequips the aura and companion.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local Modules = script.Parent:WaitForChild("Modules")
local ClientState = require(Modules:WaitForChild("ClientState"))
local Theme = require(Modules:WaitForChild("Theme"))
local UIUtil = require(Modules:WaitForChild("UIUtil"))
local Audio = require(Modules:WaitForChild("Audio"))
local Toast = require(Modules:WaitForChild("Toast"))
local Net = require(Modules:WaitForChild("Net"))
local Panel = require(Modules:WaitForChild("Panel"))
local Ornate = require(Modules:WaitForChild("Ornate"))
local Widgets = require(Modules:WaitForChild("Widgets"))
local StarViewport = require(script.Parent:WaitForChild("StarViewport"))

local create = UIUtil.create
local Colors = Theme.Colors
local DS = Theme.DS
local D = DS.Colors

local MAP_SIZE = Vector2.new(560, 412)
local PANE_WIDTH = 300

local function getSecretCondition(star: Types.StarConfig): Types.SecretStarCondition?
	return star.SecretCondition
end

local function formatClue(clue: string): string
	if string.sub(clue, 1, 2) == "«" then
		return clue
	end
	return "« " .. clue .. " »"
end

local function resolveSecretProvenance(cond: Types.SecretStarCondition): string
	local island = Config.IslandsById[cond.RequiredIsland]
	local weather = Config.WeathersById[cond.RequiredWeather]
	local islandLabel = if island then island.DisplayName else tostring(cond.RequiredIsland)
	local weatherLabel = if weather then weather.DisplayName else tostring(cond.RequiredWeather)
	return string.format("%s • %s", islandLabel, weatherLabel)
end

local function resolveIslandFullName(islandId: Types.IslandId): string
	local island = Config.IslandsById[islandId]
	return if island then island.DisplayName else tostring(islandId)
end

local function resolveIslandShortName(islandId: Types.IslandId): string
	if islandId == "SanctuaryIsle" then
		return "Sanctuaire"
	end
	return resolveIslandFullName(islandId)
end

-- Constellation layout, normalised in the map:
-- 1..10: main diagonal constellation (Common -> Mythic)
-- 11..14: peripheral upper-left arc of Secret Stars (Lieu & Météo)
local NODE_POSITIONS: { Vector2 } = {
	Vector2.new(0.10, 0.84),
	Vector2.new(0.21, 0.62),
	Vector2.new(0.37, 0.82),
	Vector2.new(0.45, 0.56),
	Vector2.new(0.63, 0.77),
	Vector2.new(0.68, 0.49),
	Vector2.new(0.86, 0.67),
	Vector2.new(0.87, 0.39),
	Vector2.new(0.70, 0.16),
	Vector2.new(0.90, 0.14),
	-- Secret Stars peripheral arc (11..14)
	Vector2.new(0.10, 0.41),
	Vector2.new(0.17, 0.15),
	Vector2.new(0.35, 0.14),
	Vector2.new(0.52, 0.26),
}

local function getNodePosition(index: number): Vector2
	local preset = NODE_POSITIONS[index]
	if preset then
		return preset
	end
	-- Data-driven fallback if future stars are added beyond preset coordinates.
	local extra = index - #NODE_POSITIONS
	local angle = math.rad(195 + (extra - 1) * 32)
	return Vector2.new(
		math.clamp(0.5 + math.cos(angle) * 0.38, 0.10, 0.90),
		math.clamp(0.5 + math.sin(angle) * 0.36, 0.14, 0.84)
	)
end

ClientState.Start()

local panel = Panel.new({
	name = "Index",
	title = "Index des Constellations",
	subtitle = "",
	size = Vector2.new(920, 580),
	accent = Color3.fromRGB(178, 160, 255),
})
local body = panel.body

-- ============================================================================
-- Sky map
-- ============================================================================

local map: Frame = create("Frame", {
	Name = "SkyMap",
	BackgroundColor3 = Color3.new(1, 1, 1),
	Size = UDim2.fromOffset(MAP_SIZE.X, MAP_SIZE.Y),
	ClipsDescendants = true,
	ZIndex = 4,
	Parent = body,
}, {
	create("UICorner", { CornerRadius = DS.CardCorner }),
	create("UIStroke", { Color = D.CardStroke, Thickness = 1, Transparency = 0.35 }),
	create("UIGradient", {
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, D.WindowBg),
			ColorSequenceKeypoint.new(0.6, D.CardBg),
			ColorSequenceKeypoint.new(1, D.WindowBottom),
		}),
		Rotation = 90,
	}),
})

-- Background starfield that twinkles slowly.
local twinklers: { Frame } = {}
for _ = 1, 48 do
	local size = if math.random() < 0.15 then 3 else 2
	local dotFrame: Frame = create("Frame", {
		BackgroundColor3 = Colors.Ink,
		BackgroundTransparency = 0.4 + math.random() * 0.5,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(math.random(), math.random()),
		Size = UDim2.fromOffset(size, size),
		ZIndex = 4,
		Parent = map,
	}, { UIUtil.corner(UDim.new(1, 0)) })
	table.insert(twinklers, dotFrame)
end

-- Lines between consecutive stars within each constellation (classic chain + secret golden arc).
type ConstellationLine = {
	frame: Frame,
	aIndex: number,
	bIndex: number,
	isSecret: boolean,
}

local lines: { ConstellationLine } = {}
do
	local classicIndices: { number } = {}
	local secretIndices: { number } = {}
	for i, star in Config.Stars do
		if getSecretCondition(star) ~= nil then
			table.insert(secretIndices, i)
		else
			table.insert(classicIndices, i)
		end
	end

	local function addLineChain(indices: { number }, isSecret: boolean)
		for k = 1, #indices - 1 do
			local aIdx = indices[k]
			local bIdx = indices[k + 1]
			local a = getNodePosition(aIdx) * MAP_SIZE
			local b = getNodePosition(bIdx) * MAP_SIZE
			local delta = b - a
			local mid = (a + b) / 2
			local shorten = if isSecret then 52 else 46
			local lineFrame: Frame = create("Frame", {
				Name = (if isSecret then "SecretLine" else "Line") .. k,
				BackgroundColor3 = if isSecret then D.Gold else Colors.InkMuted,
				BackgroundTransparency = if isSecret then 0.72 else 0.8,
				BorderSizePixel = 0,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromOffset(mid.X, mid.Y),
				-- Shortened so lines stop at the orb rims.
				Size = UDim2.fromOffset(math.max(0, delta.Magnitude - shorten), if isSecret then 1 else 2),
				Rotation = math.deg(math.atan2(delta.Y, delta.X)),
				ZIndex = 5,
				Parent = map,
			}, { UIUtil.corner(UDim.new(1, 0)) })
			table.insert(lines, {
				frame = lineFrame,
				aIndex = aIdx,
				bIndex = bIdx,
				isSecret = isSecret,
			})
		end
	end

	addLineChain(classicIndices, false)
	addLineChain(secretIndices, true)

	-- Subtle golden legend pill in the open bottom-right corner when Secret Stars exist.
	if #secretIndices > 0 then
		local legend: Frame = create("Frame", {
			Name = "SecretLegend",
			BackgroundColor3 = D.WindowBg,
			BackgroundTransparency = 0.24,
			AnchorPoint = Vector2.new(1, 1),
			Position = UDim2.new(1, -10, 1, -10),
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 22),
			ZIndex = 9,
			Parent = map,
		}, {
			create("UICorner", { CornerRadius = UDim.new(0, 6) }),
			create("UIStroke", { Color = D.Gold, Thickness = 1, Transparency = 0.55 }),
			UIUtil.padding(0, 8),
			create("UIListLayout", {
				FillDirection = Enum.FillDirection.Horizontal,
				VerticalAlignment = Enum.VerticalAlignment.Center,
				Padding = UDim.new(0, 6),
				SortOrder = Enum.SortOrder.LayoutOrder,
			}),
		})
		create("Frame", {
			Name = "Dot",
			BackgroundTransparency = 1,
			Size = UDim2.fromOffset(9, 9),
			LayoutOrder = 1,
			ZIndex = 10,
			Parent = legend,
		}, {
			UIUtil.corner(UDim.new(1, 0)),
			create("UIStroke", { Color = D.Gold, Thickness = 1.5, Transparency = 0.1 }),
		})
		create("TextLabel", {
			Name = "Text",
			BackgroundTransparency = 1,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 16),
			FontFace = DS.Fonts.BodyBold,
			Text = "Astres Secrets",
			TextColor3 = D.GoldLight,
			TextSize = 11,
			LayoutOrder = 2,
			ZIndex = 10,
			Parent = legend,
		})
	end
end

-- Mutations row under the map
local mutationRow: Frame = create("Frame", {
	Name = "Mutations",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(0, MAP_SIZE.Y + 12),
	Size = UDim2.fromOffset(MAP_SIZE.X, 30),
	ZIndex = 4,
	Parent = body,
}, {
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

-- ============================================================================
-- Detail pane
-- ============================================================================

local pane: Frame = create("Frame", {
	Name = "Detail",
	BackgroundColor3 = D.CardBg,
	BackgroundTransparency = 0.35,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.fromScale(1, 0),
	Size = UDim2.new(0, PANE_WIDTH, 1, 0),
	ZIndex = 4,
	Parent = body,
}, {
	create("UICorner", { CornerRadius = DS.CardCorner }),
	create("UIStroke", { Color = D.CardStroke, Thickness = 1, Transparency = 0.45 }),
})

local paneContent: Frame = create("Frame", {
	Name = "Content",
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	ZIndex = 5,
	Parent = pane,
})

-- ============================================================================
-- V2 / V7: "Paliers & Titres" and "Carnet" (Lore Fragments) views
-- ============================================================================

local progressView: Frame = create("Frame", {
	Name = "ProgressView",
	BackgroundColor3 = D.WindowBg,
	BackgroundTransparency = 0.04,
	Size = UDim2.fromScale(1, 1),
	Visible = false,
	ZIndex = 30,
	Parent = body,
}, { create("UICorner", { CornerRadius = DS.CardCorner }) })

local loreView: Frame = create("Frame", {
	Name = "LoreView",
	BackgroundColor3 = D.WindowBg,
	BackgroundTransparency = 0.04,
	Size = UDim2.fromScale(1, 1),
	Visible = false,
	ZIndex = 30,
	Parent = body,
}, { create("UICorner", { CornerRadius = DS.CardCorner }) })

local viewMode = "Map"
local tabButtons: { [string]: TextButton } = {}
local tabRow: Frame = create("Frame", {
	Name = "Tabs",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -56, 0, 12),
	Size = UDim2.fromOffset(396, 34),
	ZIndex = 5,
	Parent = panel.header,
}, {
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Right,
		Padding = UDim.new(0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})
-- Keep header Title & Subtitle cleanly clear of the 3-tab row on all viewports
do
	local headerTitle = panel.header:FindFirstChild("Title")
	if headerTitle and headerTitle:IsA("TextLabel") then
		headerTitle.Size = UDim2.new(0, 416, 0, 32)
	end
	local headerSubtitle = panel.header:FindFirstChild("Subtitle")
	if headerSubtitle and headerSubtitle:IsA("TextLabel") then
		headerSubtitle.Size = UDim2.new(0, 416, 0, 16)
		headerSubtitle.TextTruncate = Enum.TextTruncate.AtEnd
	end
end
local milestoneBadge: Frame? = nil
local loreBadge: Frame? = nil

local renderProgress: () -> ()
local renderLore: () -> ()

local function setView(mode: string)
	viewMode = mode
	local showMap = mode == "Map"
	map.Visible = showMap
	mutationRow.Visible = showMap
	pane.Visible = showMap
	progressView.Visible = mode == "Progress"
	loreView.Visible = mode == "Lore"
	for key, button in tabButtons do
		Widgets.setTabActive(button, key == mode)
	end
	if mode == "Progress" then
		if milestoneBadge then
			milestoneBadge.Visible = false
		end
		renderProgress()
	elseif mode == "Lore" then
		if loreBadge then
			loreBadge.Visible = false
		end
		renderLore()
	end
end

local tabSpecs: { { key: string, label: string, width: number } } = {
	{ key = "Map", label = "Constellation", width = 114 },
	{ key = "Progress", label = "Paliers & Titres", width = 132 },
	{ key = "Lore", label = string.format("Carnet (0/%d)", #Config.LoreFragments), width = 122 },
}
for i, spec in tabSpecs do
	local button = Widgets.button({
		text = spec.label,
		variant = "secondary",
		size = Vector2.new(spec.width, 32),
		textSize = 14,
		layoutOrder = i,
		parent = tabRow,
		z = 6,
	})
	tabButtons[spec.key] = button
	UIUtil.bindButton(button, function()
		setView(spec.key)
	end)
end
do
	local progressTab = tabButtons.Progress
	milestoneBadge = create("Frame", {
		Name = "Badge",
		BackgroundColor3 = Colors.Stardust,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(1, -2, 0, 2),
		Size = UDim2.fromOffset(12, 12),
		Visible = false,
		ZIndex = 8,
		Parent = progressTab,
	}, { UIUtil.corner(UDim.new(1, 0)) })

	local loreTab = tabButtons.Lore
	loreBadge = create("Frame", {
		Name = "Badge",
		BackgroundColor3 = D.Gold,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(1, -2, 0, 2),
		Size = UDim2.fromOffset(12, 12),
		Visible = false,
		ZIndex = 8,
		Parent = loreTab,
	}, { UIUtil.corner(UDim.new(1, 0)) })
end
setView("Map")

-- ============================================================================
-- State
-- ============================================================================

local selectedIndex = 1
local seenNew: { [string]: boolean } = {} -- discoveries made this session, not yet viewed
local knownDiscovered: { [string]: boolean }? = nil
local busy = false

local function isDiscovered(profile: Types.PlayerProfile?, starId: string): boolean
	return profile ~= nil and profile.UnlockedAuras[starId :: any] ~= nil
end

local function islandNames(star: Types.StarConfig): string
	local names = {}
	for _, islandId in star.Biomes do
		local island = Config.IslandsById[islandId]
		table.insert(names, if island then island.DisplayName else islandId)
	end
	return table.concat(names, ", ")
end

local renderAll: () -> ()

local function renderDetail()
	paneContent:ClearAllChildren()
	local profile = ClientState.GetProfile()
	local star = Config.Stars[selectedIndex]
	if not star then
		return
	end
	local discovered = isDiscovered(profile, star.Id)
	local secretCond = getSecretCondition(star)
	local isSecret = secretCond ~= nil
	local rarity = Config.RaritiesById[star.Rarity]
	local count = if profile then profile.UnlockedAuras[star.Id] or 0 else 0
	local equipped = profile ~= nil and profile.EquippedAura == star.Id

	if isSecret and not discovered and secretCond then
		-- Undiscovered Secret Star: silhouette + mystery title + golden chip + twilight poetic clue card.
		-- Never spoil the real name, rarity, odds, or direct island/weather.
		create("Frame", {
			Name = "SecretOrbRing",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0, 72),
			Size = UDim2.fromOffset(118, 118),
			ZIndex = 5,
			Parent = paneContent,
		}, {
			UIUtil.corner(UDim.new(1, 0)),
			create("UIStroke", { Color = D.Gold, Thickness = 1.5, Transparency = 0.42 }),
		})

		local orb = StarViewport.create(paneContent, star, 122, {
			silhouette = true,
			z = 6,
			anchor = Vector2.new(0.5, 0.5),
			position = UDim2.new(0.5, 0, 0, 72),
			showHalo = true,
			showSparkle = false,
		})
		orb.AnchorPoint = Vector2.new(0.5, 0.5)
		orb.Position = UDim2.new(0.5, 0, 0, 72)

		UIUtil.label({
			Text = "Astre Secret",
			FontFace = DS.Fonts.Title,
			TextSize = 23,
			TextColor3 = D.GoldLight,
			TextXAlignment = Enum.TextXAlignment.Center,
			TextWrapped = true,
			Position = UDim2.fromOffset(10, 140),
			Size = UDim2.new(1, -20, 0, 30),
			ZIndex = 6,
			Parent = paneContent,
		})

		local chips: Frame = create("Frame", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(0, 176),
			Size = UDim2.new(1, 0, 0, 22),
			ZIndex = 6,
			Parent = paneContent,
		}, {
			create("UIListLayout", {
				FillDirection = Enum.FillDirection.Horizontal,
				HorizontalAlignment = Enum.HorizontalAlignment.Center,
				Padding = UDim.new(0, 6),
				SortOrder = Enum.SortOrder.LayoutOrder,
			}),
		})
		Widgets.chip(chips, "Secret • Lieu & Météo", D.Gold, 1, 7)

		-- Twilight poetic clue box with ASTREIA double gold frame.
		local clueCard: Frame = create("Frame", {
			Name = "SecretClueCard",
			BackgroundColor3 = Color3.new(1, 1, 1),
			BackgroundTransparency = 0.08,
			Position = UDim2.fromOffset(14, 212),
			Size = UDim2.new(1, -28, 0, 158),
			ZIndex = 6,
			Parent = paneContent,
		}, {
			create("UICorner", { CornerRadius = DS.CardCorner }),
			create("UIGradient", {
				Color = ColorSequence.new(D.WindowTop, D.WindowBottom),
				Rotation = 90,
			}),
			create("UIStroke", {
				Color = D.Gold,
				Thickness = DS.OuterStroke,
				Transparency = 0.32,
				ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			}),
		})
		create("Frame", {
			Name = "InnerBorder",
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(DS.InnerInset, DS.InnerInset),
			Size = UDim2.new(1, -DS.InnerInset * 2, 1, -DS.InnerInset * 2),
			ZIndex = 6,
			Parent = clueCard,
		}, {
			create("UICorner", { CornerRadius = UDim.new(0, 6) }),
			create("UIStroke", {
				Color = D.Gold,
				Thickness = DS.InnerStroke,
				Transparency = DS.InnerStrokeTransparency,
				ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			}),
		})
		UIUtil.label({
			Name = "ClueHeader",
			Text = "INDICE DU FIRMAMENT",
			FontFace = DS.Fonts.BodyBold,
			TextSize = 11,
			TextColor3 = D.Gold,
			TextXAlignment = Enum.TextXAlignment.Center,
			Position = UDim2.fromOffset(12, 12),
			Size = UDim2.new(1, -24, 0, 16),
			ZIndex = 7,
			Parent = clueCard,
		})
		create("Frame", {
			Name = "Rule",
			BackgroundColor3 = D.Gold,
			BackgroundTransparency = 0.55,
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 32),
			Size = UDim2.new(0.45, 0, 0, 1),
			ZIndex = 7,
			Parent = clueCard,
		})
		UIUtil.label({
			Name = "ClueText",
			Text = formatClue(secretCond.Clue),
			FontFace = DS.Fonts.Body,
			TextSize = 14,
			TextColor3 = D.Title,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Center,
			TextYAlignment = Enum.TextYAlignment.Center,
			Position = UDim2.fromOffset(16, 40),
			Size = UDim2.new(1, -32, 1, -52),
			ZIndex = 7,
			Parent = clueCard,
		})

		UIUtil.label({
			Name = "MysteryNote",
			Text = "N'apparaît pas à l'Observatoire des Vœux. Explore l'archipel au bon endroit, sous le bon ciel.",
			FontFace = DS.Fonts.Body,
			TextSize = 12,
			TextColor3 = D.Muted,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Center,
			TextYAlignment = Enum.TextYAlignment.Top,
			Position = UDim2.fromOffset(18, 384),
			Size = UDim2.new(1, -36, 0, 56),
			ZIndex = 6,
			Parent = paneContent,
		})
		return
	end

	local orbSize = if isSecret then 114 else 122
	local orbCenterY = if isSecret then 62 else 72

	local orb = StarViewport.create(paneContent, star, orbSize, {
		silhouette = not discovered,
		z = 6,
		anchor = Vector2.new(0.5, 0.5),
		position = UDim2.new(0.5, 0, 0, orbCenterY),
		showHalo = true,
		showSparkle = discovered,
	})
	orb.AnchorPoint = Vector2.new(0.5, 0.5)
	orb.Position = UDim2.new(0.5, 0, 0, orbCenterY)

	UIUtil.label({
		Text = if discovered then star.DisplayName else "Étoile inconnue",
		FontFace = if isSecret then DS.Fonts.Title else Theme.Fonts.Title,
		TextSize = if isSecret then 22 else 24,
		TextColor3 = if discovered and rarity then rarity.GlowColor else Colors.InkSoft,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextWrapped = true,
		Position = UDim2.fromOffset(10, if isSecret then 124 else 140),
		Size = UDim2.new(1, -20, 0, if isSecret then 28 else 30),
		ZIndex = 6,
		Parent = paneContent,
	})

	local chips: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, if isSecret then 156 else 176),
		Size = UDim2.new(1, 0, 0, 22),
		ZIndex = 6,
		Parent = paneContent,
	}, {
		create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			Padding = UDim.new(0, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	if rarity then
		Widgets.chip(chips, rarity.DisplayName, rarity.Color, 1, 7)
	end
	if isSecret then
		Widgets.chip(chips, "Astre Secret", D.Gold, 2, 7)
	else
		Widgets.chip(chips, star.DisplayOdds, Colors.InkSoft, 2, 7)
	end

	if isSecret and secretCond then
		-- Discovered Secret Star: description + revealed provenance box + poetic clue legend.
		UIUtil.label({
			Text = star.Description,
			FontFace = DS.Fonts.Body,
			TextSize = 13,
			TextColor3 = D.Secondary,
			TextWrapped = true,
			TextYAlignment = Enum.TextYAlignment.Top,
			TextXAlignment = Enum.TextXAlignment.Center,
			Position = UDim2.fromOffset(16, 186),
			Size = UDim2.new(1, -32, 0, 54),
			ZIndex = 6,
			Parent = paneContent,
		})

		local originCard: Frame = create("Frame", {
			Name = "SecretOriginCard",
			BackgroundColor3 = Color3.new(1, 1, 1),
			BackgroundTransparency = 0.14,
			Position = UDim2.fromOffset(14, 246),
			Size = UDim2.new(1, -28, 0, 146),
			ZIndex = 6,
			Parent = paneContent,
		}, {
			create("UICorner", { CornerRadius = DS.CardCorner }),
			create("UIGradient", {
				Color = ColorSequence.new(D.WindowTop, D.WindowBottom),
				Rotation = 90,
			}),
			create("UIStroke", {
				Color = D.Gold,
				Thickness = 1,
				Transparency = 0.42,
				ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			}),
		})
		UIUtil.label({
			Name = "Provenance",
			RichText = true,
			Text = string.format('<font color="#E6C27A">Découverte :</font> %s', resolveSecretProvenance(secretCond)),
			FontFace = DS.Fonts.BodyBold,
			TextSize = 12,
			TextColor3 = D.Title,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Center,
			TextYAlignment = Enum.TextYAlignment.Center,
			Position = UDim2.fromOffset(12, 8),
			Size = UDim2.new(1, -24, 0, 38),
			ZIndex = 7,
			Parent = originCard,
		})
		create("Frame", {
			Name = "Rule",
			BackgroundColor3 = D.Gold,
			BackgroundTransparency = 0.6,
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 50),
			Size = UDim2.new(0.5, 0, 0, 1),
			ZIndex = 7,
			Parent = originCard,
		})
		UIUtil.label({
			Name = "ClueLegend",
			Text = formatClue(secretCond.Clue),
			FontFace = DS.Fonts.Body,
			TextSize = 12,
			TextColor3 = D.Secondary,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Center,
			TextYAlignment = Enum.TextYAlignment.Center,
			Position = UDim2.fromOffset(14, 56),
			Size = UDim2.new(1, -28, 1, -64),
			ZIndex = 7,
			Parent = originCard,
		})
	else
		UIUtil.label({
			Text = if discovered then star.Description else "Capture-la ou invoque-la à l'Observatoire pour révéler son histoire.",
			TextSize = 14,
			TextColor3 = if discovered then Colors.InkSoft else Colors.InkMuted,
			TextWrapped = true,
			TextYAlignment = Enum.TextYAlignment.Top,
			TextXAlignment = Enum.TextXAlignment.Center,
			Position = UDim2.fromOffset(16, 208),
			Size = UDim2.new(1, -32, 0, 70),
			ZIndex = 6,
			Parent = paneContent,
		})

		-- Hints: where & when
		local weather = star.PreferredWeather and Config.WeathersById[star.PreferredWeather]
		UIUtil.label({
			RichText = true,
			Text = string.format(
				'<font color="#8C80B6">Aperçue sur</font>  %s%s',
				islandNames(star),
				if weather then string.format('\n<font color="#8C80B6">Favorisée par</font>  %s', weather.DisplayName) else ""
			),
			TextSize = 13,
			TextColor3 = Colors.Ink,
			TextWrapped = true,
			TextYAlignment = Enum.TextYAlignment.Top,
			TextXAlignment = Enum.TextXAlignment.Center,
			Position = UDim2.fromOffset(16, 284),
			Size = UDim2.new(1, -32, 0, 52),
			ZIndex = 6,
			Parent = paneContent,
		})
	end

	if discovered then
		UIUtil.label({
			Text = string.format("Obtenue %d fois", count),
			TextSize = 13,
			TextColor3 = Colors.InkMuted,
			TextXAlignment = Enum.TextXAlignment.Center,
			Position = UDim2.new(0, 0, 1, -82),
			Size = UDim2.new(1, 0, 0, 16),
			ZIndex = 6,
			Parent = paneContent,
		})

		local halfWidth = (PANE_WIDTH - 32 - 8) / 2
		local equipButton = Widgets.button({
			text = if equipped then "Retirer aura" else "Aura",
			variant = "secondary",
			size = Vector2.new(halfWidth, 42),
			position = UDim2.new(0, 16, 1, -58),
			textSize = 14,
			parent = paneContent,
			z = 7,
		})
		if equipped then
			Widgets.setTabActive(equipButton, true)
		end
		UIUtil.bindButton(equipButton, function()
			if busy then
				return
			end
			busy = true
			local response = Net.invoke("RequestEquipAura", { starId = if equipped then nil else star.Id })
			busy = false
			if response.ok then
				Audio.PlayUI("Gain", 1.2)
				Toast.show(if equipped then "Aura retirée." else ("Aura équipée : " .. star.DisplayName), "Success", 2)
			else
				Toast.fromError(response)
			end
		end)

		-- V2: orbital companion star (RequestEquipCompanion)
		local companionOn = (profile :: any).EquippedCompanion == star.Id
		local companionButton = Widgets.button({
			text = if companionOn then "Retirer compagnon" else "Compagnon",
			variant = "secondary",
			size = Vector2.new(halfWidth, 42),
			position = UDim2.new(0, 16 + halfWidth + 8, 1, -58),
			textSize = 14,
			parent = paneContent,
			z = 7,
		})
		if companionOn then
			Widgets.setTabActive(companionButton, true)
		end
		UIUtil.bindButton(companionButton, function()
			if busy then
				return
			end
			busy = true
			local response = Net.invoke("RequestEquipCompanion", { starId = if companionOn then nil else star.Id })
			busy = false
			if response.ok then
				Audio.PlayUI("Gain", 1.3)
				Toast.show(if companionOn then "Compagnon retiré." else (star.DisplayName .. " t'accompagne désormais."), "Success", 2)
			else
				Toast.fromError(response)
			end
		end)
	end
end

-- Nodes ----------------------------------------------------------------------

type Node = {
	button: TextButton,
	holder: Frame,
	ring: Frame,
	newBadge: TextLabel,
}
local nodes: { Node } = {}

local function buildNodes()
	for _, node in nodes do
		node.holder:Destroy()
	end
	table.clear(nodes)

	local profile = ClientState.GetProfile()
	for i, star in Config.Stars do
		local pos = getNodePosition(i) * MAP_SIZE
		local rarity = Config.RaritiesById[star.Rarity]
		local order = if rarity then rarity.Order else 1
		local isSecret = getSecretCondition(star) ~= nil
		local orbSize = if isSecret then 50 else (34 + order * 5)
		local discovered = isDiscovered(profile, star.Id)

		local holder: Frame = create("Frame", {
			Name = star.Id,
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(pos.X, pos.Y),
			Size = UDim2.fromOffset(94, orbSize + 34),
			ZIndex = 6,
			Parent = map,
		})

		-- Subtle golden halo ring distinguishing Secret Stars on the sky map
		if isSecret then
			local secretRing: Frame = create("Frame", {
				Name = "SecretRing",
				BackgroundTransparency = 1,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.new(0.5, 0, 0, orbSize / 2),
				Size = UDim2.fromOffset(orbSize + 6, orbSize + 6),
				ZIndex = 6,
				Parent = holder,
			}, {
				UIUtil.corner(UDim.new(1, 0)),
				create("UIStroke", {
					Color = D.Gold,
					Thickness = 1.5,
					Transparency = if discovered then 0.14 else 0.4,
				}),
			})
			create("Frame", {
				Name = "SecretCrownDiamond",
				BackgroundColor3 = D.GoldLight,
				BackgroundTransparency = if discovered then 0.05 else 0.25,
				BorderSizePixel = 0,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.new(0.5, 0, 0, 0),
				Size = UDim2.fromOffset(5, 5),
				Rotation = 45,
				ZIndex = 8,
				Parent = secretRing,
			})
		end

		-- Selection ring
		local ring: Frame = create("Frame", {
			Name = "Ring",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0, orbSize / 2),
			Size = UDim2.fromOffset(orbSize + 14, orbSize + 14),
			Visible = i == selectedIndex,
			ZIndex = 6,
			Parent = holder,
		}, {
			UIUtil.corner(UDim.new(1, 0)),
			create("UIStroke", { Color = Colors.Stardust, Thickness = Theme.STROKE, Transparency = 0.1 }),
		})

		local orb = StarViewport.create(holder, star, orbSize + 10, {
			silhouette = not discovered,
			z = 7,
			anchor = Vector2.new(0.5, 0.5),
			position = UDim2.new(0.5, 0, 0, orbSize / 2),
			showHalo = false,
			showSparkle = false,
		})
		orb.AnchorPoint = Vector2.new(0.5, 0.5)
		orb.Position = UDim2.new(0.5, 0, 0, orbSize / 2)

		UIUtil.label({
			Text = if discovered then star.DisplayName elseif isSecret then "Astre Secret" else "???",
			FontFace = if isSecret then DS.Fonts.BodyBold else Theme.Fonts.BodyBold,
			TextSize = 12,
			TextColor3 = if discovered then Colors.Ink elseif isSecret then D.GoldLight else Colors.InkMuted,
			TextTransparency = if discovered then 0 elseif isSecret then 0.12 else 0,
			TextStrokeColor3 = Colors.Shadow,
			TextStrokeTransparency = 0.5,
			TextXAlignment = Enum.TextXAlignment.Center,
			TextTruncate = Enum.TextTruncate.AtEnd,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, orbSize + 6),
			Size = UDim2.new(1, 0, 0, 14),
			ZIndex = 8,
			Parent = holder,
		})
		UIUtil.label({
			Text = if isSecret then (if discovered then "Astre Secret" else "Lieu & Météo") else star.DisplayOdds,
			FontFace = if isSecret then DS.Fonts.Body else Theme.Fonts.Body,
			TextSize = 11,
			TextColor3 = if isSecret then D.Gold elseif rarity then rarity.Color else Colors.InkMuted,
			TextTransparency = if discovered then 0.15 elseif isSecret then 0.25 else 0.45,
			TextXAlignment = Enum.TextXAlignment.Center,
			TextTruncate = Enum.TextTruncate.AtEnd,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, orbSize + 20),
			Size = UDim2.new(1, 0, 0, 12),
			ZIndex = 8,
			Parent = holder,
		})

		local newBadge: TextLabel = create("TextLabel", {
			Name = "New",
			BackgroundColor3 = Colors.Stardust,
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(0.5, orbSize / 2 - 6, 0, 4),
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 16),
			FontFace = Theme.Fonts.BodyBold,
			Text = "NOUVEAU",
			TextColor3 = Colors.InkOnLight,
			TextSize = 10,
			Visible = seenNew[star.Id] == true,
			ZIndex = 10,
			Parent = holder,
		}, { UIUtil.corner(UDim.new(1, 0)), UIUtil.padding(0, 5) })

		local button: TextButton = create("TextButton", {
			Name = "Hit",
			BackgroundTransparency = 1,
			Text = "",
			Size = UDim2.fromScale(1, 1),
			ZIndex = 11,
			Parent = holder,
		})
		UIUtil.bindButton(button, function()
			selectedIndex = i
			if seenNew[star.Id] then
				seenNew[star.Id] = nil
			end
			renderAll()
		end)

		table.insert(nodes, { button = button, holder = holder, ring = ring, newBadge = newBadge })
	end

	-- Lines
	for _, line in lines do
		local a = Config.Stars[line.aIndex]
		local b = Config.Stars[line.bIndex]
		local lit = a ~= nil and b ~= nil and isDiscovered(profile, a.Id) and isDiscovered(profile, b.Id)
		if line.isSecret then
			line.frame.BackgroundColor3 = if lit then D.GoldLight else D.Gold
			line.frame.BackgroundTransparency = if lit then 0.25 else 0.72
			local curSize = line.frame.Size
			line.frame.Size = UDim2.fromOffset(curSize.X.Offset, if lit then 2 else 1)
		else
			line.frame.BackgroundColor3 = if lit then Colors.StardustGlow else Colors.InkMuted
			line.frame.BackgroundTransparency = if lit then 0.35 else 0.82
		end
	end
end

local function buildMutations()
	for _, child in mutationRow:GetChildren() do
		if child:IsA("TextLabel") then
			child:Destroy()
		end
	end
	local profile = ClientState.GetProfile()
	create("TextLabel", {
		Name = "Caption",
		BackgroundTransparency = 1,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 22),
		FontFace = Theme.Fonts.BodyBold,
		Text = "Mutations",
		TextColor3 = Colors.InkMuted,
		TextSize = 13,
		LayoutOrder = 0,
		ZIndex = 5,
		Parent = mutationRow,
	})
	for i, mutation in Config.Mutations do
		local found = profile ~= nil and profile.DiscoveredMutations[mutation.Id] ~= nil
		Widgets.chip(
			mutationRow,
			if found then mutation.DisplayName else "???",
			if found then mutation.Color else Colors.InkMuted,
			i,
			5
		)
	end
end

-- Plays once per session the first time the Index is opened at 100% completion.
local celebrated = false
local function celebrateCompletion()
	celebrated = true
	for i, line in lines do
		line.frame.BackgroundTransparency = 1
		task.delay(0.25 + i * 0.14, function()
			line.frame.BackgroundColor3 = if line.isSecret then D.GoldLight else Colors.StardustGlow
			UIUtil.tween(line.frame, TweenInfo.new(0.3), { BackgroundTransparency = 0.1 })
			Audio.PlayUI("CatchHit", 0.9 + math.min(i, 12) * 0.06)
		end)
	end
	local banner: TextLabel = UIUtil.label({
		Name = "Completion",
		Text = "Constellation complète — Gardien d'Astreia",
		FontFace = Theme.Fonts.Title,
		TextSize = 24,
		TextColor3 = Colors.StardustGlow,
		TextStrokeColor3 = Colors.Shadow,
		TextStrokeTransparency = 0.4,
		TextTransparency = 1,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -12),
		Size = UDim2.new(1, -20, 0, 30),
		ZIndex = 20,
		Parent = map,
	})
	local delayAll = 0.25 + #lines * 0.14
	task.delay(delayAll, function()
		Audio.PlayUI("GachaReveal")
		UIUtil.tween(banner, TweenInfo.new(0.6), { TextTransparency = 0 })
		task.wait(4)
		UIUtil.tween(banner, TweenInfo.new(0.8), { TextTransparency = 1, TextStrokeTransparency = 1 })
		task.wait(0.9)
		banner:Destroy()
		-- Lines settle back to their normal lit look.
		for _, line in lines do
			UIUtil.tween(line.frame, TweenInfo.new(0.6), { BackgroundTransparency = if line.isSecret then 0.25 else 0.35 })
		end
	end)
end

-- Progress view content ------------------------------------------------------

local progressBusy = false

local function discoveredCount(): number
	local profile = ClientState.GetProfile()
	local n = 0
	if profile then
		for starId in profile.UnlockedAuras do
			if Config.StarsById[starId] ~= nil then
				n += 1
			end
		end
	end
	return n
end

renderProgress = function()
	for _, child in progressView:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	local profile = ClientState.GetProfile() :: any
	local discovered = discoveredCount()
	local claimed = (profile and profile.ClaimedIndexMilestones) or {}
	local unlockedTitles = (profile and profile.UnlockedTitles) or {}
	local equippedTitle = profile and profile.EquippedTitle

	UIUtil.label({
		Text = "Paliers du Codex",
		FontFace = Theme.Fonts.Title,
		TextSize = 20,
		TextColor3 = Colors.StardustGlow,
		Position = UDim2.fromOffset(18, 10),
		Size = UDim2.new(1, -36, 0, 24),
		ZIndex = 31,
		Parent = progressView,
	})

	-- Milestone cards
	local cards: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(18, 40),
		Size = UDim2.new(1, -36, 0, 190),
		ZIndex = 31,
		Parent = progressView,
	}, {
		create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			Padding = UDim.new(0, 12),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	local milestones = (Config :: any).IndexMilestones or {}
	for i, ms in milestones do
		local isClaimed = claimed[ms.Id] == true
		local reachable = discovered >= ms.RequiredStars
		local title = (Config :: any).TitlesById and (Config :: any).TitlesById[ms.RewardTitleId]
		local accent = if title then title.Color else Colors.Stardust
		local card: Frame = create("Frame", {
			BackgroundColor3 = D.CardBg,
			BackgroundTransparency = if isClaimed then 0.45 else DS.CardTransparency,
			Size = UDim2.new(1 / math.max(1, #milestones), -8, 1, 0),
			LayoutOrder = i,
			ZIndex = 32,
			Parent = cards,
		}, {
			create("UICorner", { CornerRadius = DS.CardCorner }),
			create("UIStroke", {
				Color = if reachable and not isClaimed then D.CardStrokeHot else D.CardStroke,
				Thickness = if reachable and not isClaimed then 2 else DS.CardStroke,
				Transparency = if reachable and not isClaimed then 0.05 else 0.3,
			}),
		})
		UIUtil.label({
			Text = string.format("%d %%", ms.ThresholdPercent or 0),
			FontFace = Theme.Fonts.Title,
			TextSize = 30,
			TextColor3 = accent,
			TextXAlignment = Enum.TextXAlignment.Center,
			Position = UDim2.fromOffset(0, 8),
			Size = UDim2.new(1, 0, 0, 34),
			ZIndex = 33,
			Parent = card,
		})
		UIUtil.label({
			Text = string.format("%d / %d étoiles", math.min(discovered, ms.RequiredStars), ms.RequiredStars),
			TextSize = 13,
			TextColor3 = Colors.InkSoft,
			TextXAlignment = Enum.TextXAlignment.Center,
			Position = UDim2.fromOffset(0, 42),
			Size = UDim2.new(1, 0, 0, 16),
			ZIndex = 33,
			Parent = card,
		})
		UIUtil.label({
			RichText = true,
			Text = string.format(
				'Titre <b>%s</b>\nChance ×%s%s',
				if title then title.DisplayName else tostring(ms.RewardTitleId),
				(string.format("%.2f", ms.LuckMultiplier or 1):gsub("%.?0+$", ""):gsub("%.", ",")),
				if (ms.MutationBonus or 0) > 0 then string.format(" · mutations +%d %%", math.floor(ms.MutationBonus * 100 + 0.5)) else ""
			),
			TextSize = 13,
			TextColor3 = Colors.Ink,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Center,
			Position = UDim2.fromOffset(8, 62),
			Size = UDim2.new(1, -16, 0, 40),
			ZIndex = 33,
			Parent = card,
		})
		local rewardRow: Frame = create("Frame", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(0, 104),
			Size = UDim2.new(1, 0, 0, 22),
			ZIndex = 33,
			Parent = card,
		}, {
			create("UIListLayout", {
				FillDirection = Enum.FillDirection.Horizontal,
				HorizontalAlignment = Enum.HorizontalAlignment.Center,
				SortOrder = Enum.SortOrder.LayoutOrder,
			}),
		})
		Widgets.stardustTag(rewardRow, ms.RewardStardust or 0, 16, 33)
		local button = Widgets.button({
			text = if isClaimed then "Obtenu" elseif reachable then "Réclamer" else "Verrouillé",
			variant = if reachable and not isClaimed then "primary" else "secondary",
			size = Vector2.new(150, 38),
			anchor = Vector2.new(0.5, 1),
			position = UDim2.new(0.5, 0, 1, -10),
			textSize = 15,
			parent = card,
			z = 34,
		})
		Widgets.setEnabled(button, reachable and not isClaimed)
		if reachable and not isClaimed then
			UIUtil.bindButton(button, function()
				if progressBusy then
					return
				end
				progressBusy = true
				local response = Net.invoke("RequestClaimIndexMilestone", { milestoneId = ms.Id })
				progressBusy = false
				if response.ok and response.data then
					Audio.PlayStinger("RareDiscovery")
					Toast.show(string.format("%s obtenu ! +%s Stardust · titre débloqué", ms.DisplayName or ms.Id, UIUtil.formatNumber(response.data.stardustEarned or 0)), "Success", 4)
				else
					Toast.fromError(response)
				end
				renderProgress()
			end)
		end
	end

	-- Title selector (ScrollingFrame so all 8+ titles remain 100% visible & clickable)
	UIUtil.label({
		Text = "Titres",
		FontFace = Theme.Fonts.Title,
		TextSize = 20,
		TextColor3 = Colors.StardustGlow,
		Position = UDim2.fromOffset(18, 242),
		Size = UDim2.new(1, -36, 0, 24),
		ZIndex = 31,
		Parent = progressView,
	})
	local grid: ScrollingFrame = create("ScrollingFrame", {
		Name = "TitlesScroll",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(18, 270),
		Size = UDim2.new(1, -36, 1, -278),
		ClipsDescendants = true,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.fromOffset(0, 0),
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = D.Gold,
		ScrollBarImageTransparency = 0.35,
		ZIndex = 31,
		Parent = progressView,
	}, {
		create("UIPadding", {
			PaddingTop = UDim.new(0, 2),
			PaddingBottom = UDim.new(0, 8),
			PaddingLeft = UDim.new(0, 2),
			PaddingRight = UDim.new(0, 10),
		}),
		create("UIGridLayout", {
			CellSize = UDim2.new(0.5, -7, 0, 52),
			CellPadding = UDim2.fromOffset(12, 8),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	for i, title in (Config :: any).Titles or {} do
		local owned = unlockedTitles[title.Id] == true
		local isEquipped = equippedTitle == title.Id
		local cell: TextButton = create("TextButton", {
			BackgroundColor3 = D.CardBg,
			BackgroundTransparency = if owned then DS.CardTransparency else 0.6,
			AutoButtonColor = false,
			Text = "",
			LayoutOrder = i,
			ZIndex = 32,
			Parent = grid,
		}, {
			create("UICorner", { CornerRadius = DS.CardCorner }),
			create("UIStroke", {
				Color = if isEquipped then D.CardStrokeHot else D.CardStroke,
				Thickness = if isEquipped then 2 else DS.CardStroke,
				Transparency = if isEquipped then 0 else 0.4,
			}),
		})
		UIUtil.label({
			Text = if owned then title.DisplayName else (title.DisplayName .. " · verrouillé"),
			FontFace = Theme.Fonts.BodyBold,
			TextSize = 15,
			TextColor3 = if owned then title.Color else Colors.InkMuted,
			Position = UDim2.fromOffset(12, 6),
			Size = UDim2.new(1, -24, 0, 20),
			TextTruncate = Enum.TextTruncate.AtEnd,
			ZIndex = 33,
			Parent = cell,
		})
		UIUtil.label({
			Text = if isEquipped then "Équipé · clique pour retirer" elseif owned then "Clique pour équiper" else title.Description,
			TextSize = 12,
			TextColor3 = Colors.InkSoft,
			Position = UDim2.fromOffset(12, 27),
			Size = UDim2.new(1, -24, 0, 18),
			TextTruncate = Enum.TextTruncate.AtEnd,
			ZIndex = 33,
			Parent = cell,
		})
		if owned then
			UIUtil.bindButton(cell, function()
				if progressBusy then
					return
				end
				progressBusy = true
				local response = Net.invoke("RequestEquipTitle", { titleId = if isEquipped then nil else title.Id })
				progressBusy = false
				if response.ok then
					Audio.PlayUI("Gain", 1.25)
					Toast.show(if isEquipped then "Titre retiré." else ("Titre équipé : " .. title.DisplayName), "Success", 2)
				else
					Toast.fromError(response)
				end
				local p = ClientState.GetProfile() :: any
				if p and response.ok then
					p.EquippedTitle = if isEquipped then nil else title.Id
				end
				renderProgress()
			end)
		end
	end
end

-- ============================================================================
-- V7 Phase 4: "Carnet" (Lore Fragments journal view)
-- ============================================================================

local selectedLoreIndex = 1
local loreListScrollY = 0
local knownFoundLore: { [string]: boolean }? = nil

local function isLoreFound(profile: Types.PlayerProfile?, fragmentId: Types.LoreFragmentId): boolean
	if not profile or not profile.FoundLoreFragments then
		return false
	end
	return profile.FoundLoreFragments[fragmentId] == true
end

local function loreFoundCount(profile: Types.PlayerProfile?): number
	local found = 0
	for _, frag in Config.LoreFragments do
		if isLoreFound(profile, frag.Id) then
			found += 1
		end
	end
	return found
end

local function updateLoreTabLabel()
	local loreTab = tabButtons.Lore
	if not loreTab then
		return
	end
	local profile = ClientState.GetProfile()
	local found = loreFoundCount(profile)
	local total = #Config.LoreFragments
	loreTab.Text = string.format("Carnet (%d/%d)", found, total)
end

renderLore = function()
	for _, child in loreView:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end

	local profile = ClientState.GetProfile()
	local fragments = Config.LoreFragments
	local total = #fragments
	local found = loreFoundCount(profile)
	local ratio = if total > 0 then math.clamp(found / total, 0, 1) else 0

	if total > 0 then
		selectedLoreIndex = math.clamp(selectedLoreIndex, 1, total)
	end

	local completionReward = Config.LoreCompletionReward
	local completionTitleCfg = Config.TitlesById[completionReward.TitleId]
	local completionTitleName = if completionTitleCfg then completionTitleCfg.DisplayName else "Archiviste des Étoiles"
	local completionStardust = completionReward.Stardust or 1000
	local isComplete = total > 0 and found >= total

	-- Top progression banner
	local banner: Frame = create("Frame", {
		Name = "LoreProgressBanner",
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 0.08,
		Position = UDim2.fromOffset(14, 8),
		Size = UDim2.new(1, -28, 0, 72),
		ZIndex = 31,
		Parent = loreView,
	}, {
		create("UICorner", { CornerRadius = DS.CardCorner }),
		create("UIGradient", {
			Color = ColorSequence.new(D.WindowTop, D.WindowBottom),
			Rotation = 90,
		}),
		create("UIStroke", {
			Color = D.Gold,
			Thickness = 1,
			Transparency = if isComplete then 0.15 else 0.48,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
	})

	UIUtil.label({
		Name = "Counter",
		Text = string.format("Fragments d'Histoire : %d / %d", found, total),
		FontFace = DS.Fonts.Title,
		TextSize = 18,
		TextColor3 = D.Title,
		Position = UDim2.fromOffset(16, 10),
		Size = UDim2.new(0.48, -16, 0, 24),
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 32,
		Parent = banner,
	})

	local barTrack: Frame = create("Frame", {
		Name = "ProgressTrack",
		BackgroundColor3 = Color3.fromHex("#090F20"),
		BackgroundTransparency = 0.1,
		Position = UDim2.fromOffset(16, 44),
		Size = UDim2.new(0.42, 0, 0, 12),
		ClipsDescendants = true,
		ZIndex = 32,
		Parent = banner,
	}, {
		UIUtil.corner(UDim.new(1, 0)),
		create("UIStroke", {
			Color = D.CardStroke,
			Thickness = 1,
			Transparency = 0.35,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
	})

	if ratio > 0 then
		create("Frame", {
			Name = "ProgressFill",
			BackgroundColor3 = Color3.new(1, 1, 1),
			BorderSizePixel = 0,
			Size = UDim2.fromScale(ratio, 1),
			ZIndex = 33,
			Parent = barTrack,
		}, {
			UIUtil.corner(UDim.new(1, 0)),
			create("UIGradient", {
				Color = ColorSequence.new(D.GoldDark, D.GoldLight),
				Rotation = 0,
			}),
		})
	end

	if isComplete then
		local completeBadge: Frame = create("Frame", {
			Name = "CompleteBadge",
			BackgroundColor3 = D.Gold,
			BackgroundTransparency = 0.82,
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -16, 0.5, 0),
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 36),
			ZIndex = 32,
			Parent = banner,
		}, {
			create("UICorner", { CornerRadius = DS.ButtonCorner }),
			create("UIStroke", {
				Color = D.Gold,
				Thickness = 1.5,
				Transparency = 0.12,
				ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			}),
			UIUtil.padding(0, 14),
		})
		UIUtil.label({
			Name = "BadgeText",
			Text = string.format("%s débloqué !", completionTitleName),
			FontFace = DS.Fonts.BodyBold,
			TextSize = 14,
			TextColor3 = D.GoldLight,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 36),
			TextXAlignment = Enum.TextXAlignment.Center,
			ZIndex = 33,
			Parent = completeBadge,
		})
	else
		local rewardBox: Frame = create("Frame", {
			Name = "CompletionReward",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -16, 0.5, 0),
			Size = UDim2.new(0.52, -16, 0, 50),
			ZIndex = 32,
			Parent = banner,
		})
		UIUtil.label({
			Name = "Kicker",
			Text = "RÉCOMPENSE DE COMPLÉTION",
			FontFace = DS.Fonts.BodyBold,
			TextSize = 11,
			TextColor3 = D.Gold,
			TextXAlignment = Enum.TextXAlignment.Right,
			Position = UDim2.fromOffset(0, 2),
			Size = UDim2.new(1, 0, 0, 16),
			ZIndex = 33,
			Parent = rewardBox,
		})
		UIUtil.label({
			Name = "Details",
			RichText = true,
			Text = string.format(
				'%d/%d : Titre <font color="#E6C27A">« %s »</font> + <font color="#E6C27A">%s Stardust</font>',
				total,
				total,
				completionTitleName,
				UIUtil.formatNumber(completionStardust)
			),
			FontFace = DS.Fonts.Body,
			TextSize = 13,
			TextColor3 = D.Title,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Right,
			TextYAlignment = Enum.TextYAlignment.Top,
			Position = UDim2.fromOffset(0, 20),
			Size = UDim2.new(1, 0, 0, 30),
			ZIndex = 33,
			Parent = rewardBox,
		})
	end

	-- Left column: scrollable list of the 10 fragments
	local listFrame: ScrollingFrame = create("ScrollingFrame", {
		Name = "FragmentList",
		BackgroundColor3 = D.CardBg,
		BackgroundTransparency = 0.35,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(14, 92),
		Size = UDim2.new(0, 316, 1, -104),
		ClipsDescendants = true,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.fromOffset(0, 0),
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = D.Gold,
		ScrollBarImageTransparency = 0.35,
		ZIndex = 31,
		Parent = loreView,
	}, {
		create("UICorner", { CornerRadius = DS.CardCorner }),
		create("UIStroke", {
			Color = D.CardStroke,
			Thickness = 1,
			Transparency = 0.45,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
		create("UIPadding", {
			PaddingTop = UDim.new(0, 8),
			PaddingBottom = UDim.new(0, 8),
			PaddingLeft = UDim.new(0, 8),
			PaddingRight = UDim.new(0, 12),
		}),
		create("UIListLayout", {
			FillDirection = Enum.FillDirection.Vertical,
			Padding = UDim.new(0, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	listFrame:GetPropertyChangedSignal("CanvasPosition"):Connect(function()
		loreListScrollY = listFrame.CanvasPosition.Y
	end)

	for i, frag in fragments do
		local isFound = isLoreFound(profile, frag.Id)
		local isSelected = i == selectedLoreIndex
		local baseBg = if isSelected then Color3.fromHex("#1B2B50") elseif isFound then D.CardBg else D.WindowBg
		local baseTrans = if isSelected then 0.06 elseif isFound then 0.16 else 0.32
		local strokeColor = if isSelected or isFound then D.Gold else D.CardStroke
		local strokeTrans = if isSelected then 0.06 elseif isFound then 0.6 else 0.52

		local rowStroke: UIStroke = create("UIStroke", {
			Name = "RowStroke",
			Color = strokeColor,
			Thickness = if isSelected then 1.5 else 1,
			Transparency = strokeTrans,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		})

		local row: TextButton = create("TextButton", {
			Name = frag.Id,
			BackgroundColor3 = baseBg,
			BackgroundTransparency = baseTrans,
			AutoButtonColor = false,
			Text = "",
			Size = UDim2.new(1, 0, 0, 50),
			LayoutOrder = frag.Index,
			ZIndex = 32,
			Parent = listFrame,
		}, {
			create("UICorner", { CornerRadius = DS.CardCorner }),
			rowStroke,
		})

		-- Status emblem (filled gold dot when found, discreet grey diamond when sealed)
		if isFound then
			create("Frame", {
				Name = "FoundDot",
				BackgroundColor3 = D.Gold,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.new(0, 17, 0.5, 0),
				Size = UDim2.fromOffset(10, 10),
				ZIndex = 33,
				Parent = row,
			}, {
				UIUtil.corner(UDim.new(1, 0)),
				create("UIStroke", {
					Color = D.GoldLight,
					Thickness = 1,
					Transparency = 0.25,
					ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
				}),
			})
		else
			create("Frame", {
				Name = "SealedDiamond",
				BackgroundColor3 = D.Muted,
				BackgroundTransparency = 0.48,
				BorderSizePixel = 0,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.new(0, 17, 0.5, 0),
				Size = UDim2.fromOffset(8, 8),
				Rotation = 45,
				ZIndex = 33,
				Parent = row,
			}, {
				create("UIStroke", {
					Color = D.CardStroke,
					Thickness = 1,
					Transparency = 0.35,
					ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
				}),
			})
		end

		UIUtil.label({
			Name = "Index",
			Text = string.format("#%d", frag.Index),
			FontFace = DS.Fonts.BodyBold,
			TextSize = 12,
			TextColor3 = if isFound then D.Gold else D.Muted,
			Position = UDim2.fromOffset(30, 7),
			Size = UDim2.fromOffset(28, 18),
			ZIndex = 33,
			Parent = row,
		})

		UIUtil.label({
			Name = "Title",
			Text = if isFound then frag.Title else string.format("Fragment #%d — Scellé", frag.Index),
			FontFace = if isFound then DS.Fonts.BodyBold else DS.Fonts.Body,
			TextSize = 13,
			TextColor3 = if isFound then D.Title else D.Muted,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Position = UDim2.fromOffset(60, 6),
			Size = UDim2.new(1, -68, 0, 20),
			ZIndex = 33,
			Parent = row,
		})

		UIUtil.label({
			Name = "Island",
			Text = resolveIslandShortName(frag.IslandId),
			FontFace = DS.Fonts.Body,
			TextSize = 11,
			TextColor3 = if isFound then D.Secondary else D.Muted,
			TextTransparency = if isFound then 0.1 else 0.28,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Position = UDim2.fromOffset(60, 26),
			Size = UDim2.new(1, -68, 0, 16),
			ZIndex = 33,
			Parent = row,
		})

		row.MouseEnter:Connect(function()
			Audio.PlayUI("Hover")
			if not isSelected then
				row.BackgroundColor3 = Color3.fromHex("#182648")
				row.BackgroundTransparency = 0.12
				rowStroke.Color = D.Gold
				rowStroke.Transparency = 0.32
			end
		end)
		row.MouseLeave:Connect(function()
			if not isSelected then
				row.BackgroundColor3 = baseBg
				row.BackgroundTransparency = baseTrans
				rowStroke.Color = strokeColor
				rowStroke.Transparency = strokeTrans
			end
		end)
		row.Activated:Connect(function()
			Audio.PlayUI("Click")
			loreListScrollY = listFrame.CanvasPosition.Y
			selectedLoreIndex = i
			renderLore()
		end)
	end

	-- Restore vertical scroll position smoothly after rebuilding the list
	local targetScrollY = loreListScrollY
	if targetScrollY > 0 then
		task.defer(function()
			if listFrame.Parent then
				listFrame.CanvasPosition = Vector2.new(0, targetScrollY)
			end
		end)
	end

	-- Right column: Reading page with ASTREIA twilight double gold frame
	local pageFrame: Frame = create("Frame", {
		Name = "ReadingPage",
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 0.06,
		Position = UDim2.fromOffset(342, 92),
		Size = UDim2.new(1, -356, 1, -104),
		ZIndex = 31,
		Parent = loreView,
	}, {
		create("UICorner", { CornerRadius = DS.WindowCorner }),
		create("UIGradient", {
			Color = ColorSequence.new(D.WindowTop, D.WindowBottom),
			Rotation = 90,
		}),
		create("UIStroke", {
			Color = D.Gold,
			Thickness = DS.OuterStroke,
			Transparency = DS.OuterStrokeTransparency,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
	})

	create("Frame", {
		Name = "InnerBorder",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(DS.InnerInset, DS.InnerInset),
		Size = UDim2.new(1, -DS.InnerInset * 2, 1, -DS.InnerInset * 2),
		ZIndex = 32,
		Parent = pageFrame,
	}, {
		create("UICorner", { CornerRadius = UDim.new(0, 6) }),
		create("UIStroke", {
			Color = D.Gold,
			Thickness = DS.InnerStroke,
			Transparency = DS.InnerStrokeTransparency,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
	})

	local selectedFrag = fragments[selectedLoreIndex]
	if not selectedFrag then
		UIUtil.label({
			Text = "Aucun fragment d'histoire disponible.",
			FontFace = DS.Fonts.Body,
			TextSize = 15,
			TextColor3 = D.Muted,
			TextXAlignment = Enum.TextXAlignment.Center,
			Size = UDim2.fromScale(1, 1),
			ZIndex = 33,
			Parent = pageFrame,
		})
		return
	end

	local selectedFound = isLoreFound(profile, selectedFrag.Id)
	local islandFull = resolveIslandFullName(selectedFrag.IslandId)

	if selectedFound then
		-- Found fragment: chronicle reading page
		UIUtil.label({
			Name = "FragmentMeta",
			Text = string.format("Fragment #%02d • %s", selectedFrag.Index, islandFull),
			FontFace = DS.Fonts.BodyBold,
			TextSize = 12,
			TextColor3 = D.Secondary,
			TextXAlignment = Enum.TextXAlignment.Center,
			Position = UDim2.fromOffset(24, 20),
			Size = UDim2.new(1, -48, 0, 18),
			ZIndex = 33,
			Parent = pageFrame,
		})

		UIUtil.label({
			Name = "FragmentTitle",
			Text = selectedFrag.Title,
			FontFace = DS.Fonts.Title,
			TextSize = 24,
			TextColor3 = D.Gold,
			TextXAlignment = Enum.TextXAlignment.Center,
			TextWrapped = true,
			Position = UDim2.fromOffset(24, 42),
			Size = UDim2.new(1, -48, 0, 34),
			ZIndex = 33,
			Parent = pageFrame,
		})

		Ornate.line(pageFrame, {
			Name = "TitleDivider",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0, 86),
			Size = UDim2.new(0.68, 0, 0, 1),
			ZIndex = 33,
		}, true, true)
		create("Frame", {
			Name = "DividerDiamond",
			BackgroundColor3 = D.GoldLight,
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0, 86),
			Size = UDim2.fromOffset(5, 5),
			Rotation = 45,
			ZIndex = 34,
			Parent = pageFrame,
		})

		local textScroll: ScrollingFrame = create("ScrollingFrame", {
			Name = "LoreTextScroll",
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Position = UDim2.fromOffset(24, 102),
			Size = UDim2.new(1, -48, 1, -138),
			ClipsDescendants = true,
			ScrollingDirection = Enum.ScrollingDirection.Y,
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
			CanvasSize = UDim2.fromOffset(0, 0),
			ScrollBarThickness = 3,
			ScrollBarImageColor3 = D.Gold,
			ScrollBarImageTransparency = 0.45,
			ZIndex = 33,
			Parent = pageFrame,
		}, {
			create("UIPadding", {
				PaddingTop = UDim.new(0, 4),
				PaddingBottom = UDim.new(0, 12),
				PaddingLeft = UDim.new(0, 6),
				PaddingRight = UDim.new(0, 10),
			}),
		})

		UIUtil.label({
			Name = "LoreBody",
			Text = selectedFrag.LoreText,
			FontFace = DS.Fonts.Body,
			TextSize = 16,
			TextColor3 = D.Title,
			TextWrapped = true,
			AutomaticSize = Enum.AutomaticSize.Y,
			Size = UDim2.new(1, 0, 0, 0),
			LineHeight = 1.25,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
			ZIndex = 34,
			Parent = textScroll,
		})

		UIUtil.label({
			Name = "Footer",
			Text = "Fragment recueilli • Archives d'Astreia",
			FontFace = DS.Fonts.Body,
			TextSize = 11,
			TextColor3 = D.Muted,
			TextXAlignment = Enum.TextXAlignment.Center,
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 1, -14),
			Size = UDim2.new(1, -48, 0, 16),
			ZIndex = 33,
			Parent = pageFrame,
		})
	else
		-- Sealed fragment: geometric emblem + exploration hint card + discovery reward
		local sealFrame: Frame = create("Frame", {
			Name = "SealedEmblem",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0, 46),
			Size = UDim2.fromOffset(30, 30),
			Rotation = 45,
			ZIndex = 33,
			Parent = pageFrame,
		}, {
			create("UIStroke", {
				Color = D.Gold,
				Thickness = 1.5,
				Transparency = 0.45,
				ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			}),
		})
		create("Frame", {
			Name = "SealCore",
			BackgroundColor3 = D.CardBg,
			BackgroundTransparency = 0.15,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(14, 14),
			ZIndex = 34,
			Parent = sealFrame,
		}, {
			create("UIStroke", {
				Color = D.CardStroke,
				Thickness = 1,
				Transparency = 0.25,
				ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			}),
		})

		UIUtil.label({
			Name = "FragmentMeta",
			Text = string.format("Fragment #%02d • %s", selectedFrag.Index, islandFull),
			FontFace = DS.Fonts.BodyBold,
			TextSize = 12,
			TextColor3 = D.Muted,
			TextXAlignment = Enum.TextXAlignment.Center,
			Position = UDim2.fromOffset(24, 76),
			Size = UDim2.new(1, -48, 0, 18),
			ZIndex = 33,
			Parent = pageFrame,
		})

		UIUtil.label({
			Name = "SealedTitle",
			Text = string.format("Fragment #%d — Non recueilli", selectedFrag.Index),
			FontFace = DS.Fonts.Title,
			TextSize = 22,
			TextColor3 = D.GoldLight,
			TextXAlignment = Enum.TextXAlignment.Center,
			TextWrapped = true,
			Position = UDim2.fromOffset(24, 98),
			Size = UDim2.new(1, -48, 0, 30),
			ZIndex = 33,
			Parent = pageFrame,
		})

		Ornate.line(pageFrame, {
			Name = "SealedDivider",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0, 138),
			Size = UDim2.new(0.56, 0, 0, 1),
			ZIndex = 33,
		}, true, true)

		local hintCard: Frame = create("Frame", {
			Name = "ExplorationHintCard",
			BackgroundColor3 = D.CardBg,
			BackgroundTransparency = 0.16,
			Position = UDim2.fromOffset(28, 156),
			Size = UDim2.new(1, -56, 0, 142),
			ZIndex = 33,
			Parent = pageFrame,
		}, {
			create("UICorner", { CornerRadius = DS.CardCorner }),
			create("UIStroke", {
				Color = D.Gold,
				Thickness = 1,
				Transparency = 0.45,
				ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			}),
		})

		UIUtil.label({
			Name = "HintHeader",
			Text = "PISTE D'EXPLORATION",
			FontFace = DS.Fonts.BodyBold,
			TextSize = 11,
			TextColor3 = D.Gold,
			TextXAlignment = Enum.TextXAlignment.Center,
			Position = UDim2.fromOffset(14, 14),
			Size = UDim2.new(1, -28, 0, 16),
			ZIndex = 34,
			Parent = hintCard,
		})

		Ornate.line(hintCard, {
			Name = "HintRule",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0, 36),
			Size = UDim2.new(0.42, 0, 0, 1),
			ZIndex = 34,
		}, true, true)

		UIUtil.label({
			Name = "HintText",
			Text = selectedFrag.LocationHint,
			FontFace = DS.Fonts.Body,
			TextSize = 15,
			TextColor3 = D.Title,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Center,
			TextYAlignment = Enum.TextYAlignment.Center,
			Position = UDim2.fromOffset(18, 44),
			Size = UDim2.new(1, -36, 1, -56),
			ZIndex = 34,
			Parent = hintCard,
		})

		local rewardPill: Frame = create("Frame", {
			Name = "DiscoveryReward",
			BackgroundColor3 = D.SecondaryBg,
			BackgroundTransparency = 0.16,
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 1, -24),
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 32),
			ZIndex = 33,
			Parent = pageFrame,
		}, {
			create("UICorner", { CornerRadius = UDim.new(1, 0) }),
			create("UIStroke", {
				Color = D.Gold,
				Thickness = 1,
				Transparency = 0.42,
				ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			}),
			UIUtil.padding(0, 16),
		})

		UIUtil.label({
			Name = "RewardText",
			Text = string.format("+%s Stardust à la découverte", UIUtil.formatNumber(selectedFrag.StardustReward or 50)),
			FontFace = DS.Fonts.BodyBold,
			TextSize = 13,
			TextColor3 = D.GoldLight,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 32),
			TextXAlignment = Enum.TextXAlignment.Center,
			ZIndex = 34,
			Parent = rewardPill,
		})
	end
end

-- Server says a milestone just became claimable.
Remotes.GetEvent("IndexMilestoneUnlocked").OnClientEvent:Connect(function(payload: any)
	if type(payload) ~= "table" then
		return
	end
	local ms = (Config :: any).IndexMilestonesById and (Config :: any).IndexMilestonesById[payload.milestoneId]
	Audio.PlayStinger("RareDiscovery")
	Toast.show(string.format("Palier du Codex atteint : %s ! Réclame-le dans l'Index (C).", if ms then ms.DisplayName else tostring(payload.milestoneId)), "Rare", 5)
	if milestoneBadge then
		milestoneBadge.Visible = true
	end
	if panel:IsOpen() and viewMode == "Progress" then
		renderProgress()
	end
end)

renderAll = function()
	local profile = ClientState.GetProfile()
	local discovered = discoveredCount()
	local mutations = 0
	if profile then
		for _ in profile.DiscoveredMutations do
			mutations += 1
		end
	end
	-- Codex rank comes from the server (CodexRewards) as Player attributes.
	local tierName = Players.LocalPlayer:GetAttribute("CodexTierName")
	local codexLuck = Players.LocalPlayer:GetAttribute("CodexLuckMultiplier")
	local rankText = ""
	if type(tierName) == "string" and tierName ~= "" then
		rankText = " · Rang : " .. tierName
		if type(codexLuck) == "number" and codexLuck > 1.001 then
			rankText ..= string.format(" (chance ×%s)", (string.format("%.2f", codexLuck):gsub("%.?0+$", ""):gsub("%.", ",")))
		end
	end
	panel:SetSubtitle(
		string.format("%d / %d étoiles · %d / %d mutations%s", discovered, #Config.Stars, mutations, #Config.Mutations, rankText)
	)
	buildNodes()
	buildMutations()
	renderDetail()
	if discovered >= #Config.Stars and not celebrated then
		celebrateCompletion()
	end
end

-- Track newly discovered stars so they get a "NOUVEAU" badge, and sync Carnet (Lore) state.
ClientState.ProfileChanged:Connect(function(profile: Types.PlayerProfile)
	if knownDiscovered then
		for starId in profile.UnlockedAuras do
			if not knownDiscovered[starId] then
				seenNew[starId] = true
			end
		end
	end
	local snapshot: { [string]: boolean } = {}
	for starId in profile.UnlockedAuras do
		snapshot[starId] = true
	end
	knownDiscovered = snapshot

	local loreSnapshot: { [string]: boolean } = {}
	local newlyFoundLoreIndex: number? = nil
	if profile.FoundLoreFragments then
		for i, frag in Config.LoreFragments do
			if profile.FoundLoreFragments[frag.Id] == true then
				loreSnapshot[frag.Id] = true
				if knownFoundLore and not knownFoundLore[frag.Id] then
					newlyFoundLoreIndex = i
				end
			end
		end
	end
	knownFoundLore = loreSnapshot

	if newlyFoundLoreIndex then
		selectedLoreIndex = newlyFoundLoreIndex
		loreListScrollY = math.max(0, (newlyFoundLoreIndex - 1) * 56 - 90)
		if loreBadge and viewMode ~= "Lore" then
			loreBadge.Visible = true
		end
	end

	updateLoreTabLabel()

	if panel:IsOpen() then
		renderAll()
		if viewMode == "Progress" then
			renderProgress()
		elseif viewMode == "Lore" then
			renderLore()
		end
	end
end)

updateLoreTabLabel()

-- Equipped aura can also change from elsewhere (attribute replicated by server).
Players.LocalPlayer:GetAttributeChangedSignal("CodexTierName"):Connect(function()
	if panel:IsOpen() then
		renderAll()
	end
end)

Players.LocalPlayer:GetAttributeChangedSignal("EquippedAura"):Connect(function()
	if panel:IsOpen() then
		renderDetail()
	end
end)

panel.Opened:Connect(function()
	-- Jump to the first unseen discovery, if any.
	for i, star in Config.Stars do
		if seenNew[star.Id] then
			selectedIndex = i
			seenNew[star.Id] = nil
			break
		end
	end
	updateLoreTabLabel()
	renderAll()
	if viewMode == "Progress" then
		renderProgress()
	elseif viewMode == "Lore" then
		renderLore()
	end
end)

-- Background twinkle loop (only while open).
task.spawn(function()
	while true do
		if panel:IsOpen() then
			local dotFrame = twinklers[math.random(1, #twinklers)]
			local base = dotFrame.BackgroundTransparency
			UIUtil.tween(dotFrame, TweenInfo.new(0.6, Enum.EasingStyle.Sine), { BackgroundTransparency = 0 })
			task.delay(0.6, function()
				UIUtil.tween(dotFrame, TweenInfo.new(0.9, Enum.EasingStyle.Sine), { BackgroundTransparency = math.max(base, 0.4) })
			end)
		end
		task.wait(0.15)
	end
end)
