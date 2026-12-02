--!strict
--[[
	ASTREIA - Constellation Index (Phase 3)
	Opened by the HUD "Index" button or the C key (UIBus "Index").

	All 10 stars are drawn as one constellation on a night-sky map, in
	Config.Stars order (Common -> Mythic). Discovered stars glow in their
	colours; undiscovered ones are black silhouettes with "???".
	Rarity, odds and where/when to look are always shown as hints.
	The detail pane also equips / unequips the aura (RequestEquipAura).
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
local Widgets = require(Modules:WaitForChild("Widgets"))

local create = UIUtil.create
local Colors = Theme.Colors
local DS = Theme.DS
local D = DS.Colors

local MAP_SIZE = Vector2.new(560, 412)
local PANE_WIDTH = 300

-- Constellation layout, normalised in the map, one point per Config.Stars entry.
local NODE_POSITIONS: { Vector2 } = {
	Vector2.new(0.09, 0.80),
	Vector2.new(0.21, 0.60),
	Vector2.new(0.35, 0.74),
	Vector2.new(0.45, 0.50),
	Vector2.new(0.59, 0.64),
	Vector2.new(0.66, 0.38),
	Vector2.new(0.81, 0.52),
	Vector2.new(0.79, 0.24),
	Vector2.new(0.63, 0.13),
	Vector2.new(0.91, 0.11),
}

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

-- Lines between consecutive stars (Lit when both ends are discovered).
local lines: { Frame } = {}
for i = 1, #NODE_POSITIONS - 1 do
	local a = NODE_POSITIONS[i] * MAP_SIZE
	local b = NODE_POSITIONS[i + 1] * MAP_SIZE
	local delta = b - a
	local mid = (a + b) / 2
	table.insert(
		lines,
		create("Frame", {
			Name = "Line" .. i,
			BackgroundColor3 = Colors.InkMuted,
			BackgroundTransparency = 0.8,
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(mid.X, mid.Y),
			-- Shortened so lines stop at the orb rims.
			Size = UDim2.fromOffset(math.max(0, delta.Magnitude - 46), 2),
			Rotation = math.deg(math.atan2(delta.Y, delta.X)),
			ZIndex = 5,
			Parent = map,
		}, { UIUtil.corner(UDim.new(1, 0)) })
	)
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
-- V2: "Paliers & Titres" view (Index milestones + title selector)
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

local viewMode = "Map"
local tabButtons: { [string]: TextButton } = {}
local tabRow: Frame = create("Frame", {
	Name = "Tabs",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -64, 0, 14),
	Size = UDim2.fromOffset(320, 34),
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
local milestoneBadge: Frame? = nil

local renderProgress: () -> ()

local function setView(mode: string)
	viewMode = mode
	progressView.Visible = mode == "Progress"
	for key, button in tabButtons do
		Widgets.setTabActive(button, key == mode)
	end
	if mode == "Progress" then
		if milestoneBadge then
			milestoneBadge.Visible = false
		end
		renderProgress()
	end
end

for i, spec in { { "Map", "Constellation" }, { "Progress", "Paliers & Titres" } } do
	local button = Widgets.button({
		text = spec[2],
		variant = "secondary",
		size = Vector2.new(if i == 1 then 130 else 160, 32),
		textSize = 14,
		layoutOrder = i,
		parent = tabRow,
		z = 6,
	})
	tabButtons[spec[1]] = button
	UIUtil.bindButton(button, function()
		setView(spec[1])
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
	local rarity = Config.RaritiesById[star.Rarity]
	local count = if profile then profile.UnlockedAuras[star.Id] or 0 else 0
	local equipped = profile ~= nil and profile.EquippedAura == star.Id

	local orb = Widgets.starPortrait(paneContent, star, 104, { silhouette = not discovered, z = 6 })
	orb.Position = UDim2.new(0.5, 0, 0, 74)

	UIUtil.label({
		Text = if discovered then star.DisplayName else "Étoile inconnue",
		FontFace = Theme.Fonts.Title,
		TextSize = 24,
		TextColor3 = if discovered and rarity then rarity.GlowColor else Colors.InkSoft,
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
	if rarity then
		Widgets.chip(chips, rarity.DisplayName, rarity.Color, 1, 7)
	end
	Widgets.chip(chips, star.DisplayOdds, Colors.InkSoft, 2, 7)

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
local buildGen = 0

local function buildNodes()
	buildGen += 1
	local myGen = buildGen
	for _, node in nodes do
		node.holder:Destroy()
	end
	table.clear(nodes)

	local profile = ClientState.GetProfile()
	for i, star in Config.Stars do
		local pos = (NODE_POSITIONS[i] or Vector2.new(0.5, 0.5)) * MAP_SIZE
		local rarity = Config.RaritiesById[star.Rarity]
		local order = if rarity then rarity.Order else 1
		local orbSize = 34 + order * 5
		local discovered = isDiscovered(profile, star.Id)

		local holder: Frame = create("Frame", {
			Name = star.Id,
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(pos.X, pos.Y),
			Size = UDim2.fromOffset(110, orbSize + 34),
			ZIndex = 6,
			Parent = map,
		})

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

		local orb = Widgets.starOrb(holder, star, orbSize, { silhouette = not discovered, z = 7 })
		orb.Position = UDim2.new(0.5, 0, 0, orbSize / 2)

		UIUtil.label({
			Text = if discovered then star.DisplayName else "???",
			FontFace = Theme.Fonts.BodyBold,
			TextSize = 12,
			TextColor3 = if discovered then Colors.Ink else Colors.InkMuted,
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
			Text = star.DisplayOdds,
			TextSize = 11,
			TextColor3 = if rarity then rarity.Color else Colors.InkMuted,
			TextTransparency = if discovered then 0.2 else 0.45,
			TextXAlignment = Enum.TextXAlignment.Center,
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

		-- Gentle idle bob on discovered stars.
		if discovered then
			task.spawn(function()
				local base = orb.Position
				local phase = (i * 0.37) % 1
				task.wait(phase)
				while orb:IsDescendantOf(game) and buildGen == myGen do
					UIUtil.tween(orb, TweenInfo.new(1.8, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), {
						Position = base - UDim2.fromOffset(0, 3),
					}).Completed:Wait()
					if not orb:IsDescendantOf(game) or buildGen ~= myGen then
						break
					end
					UIUtil.tween(orb, TweenInfo.new(1.8, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), {
						Position = base,
					}).Completed:Wait()
				end
			end)
		end

		table.insert(nodes, { button = button, holder = holder, ring = ring, newBadge = newBadge })
	end

	-- Lines
	for i, lineFrame in lines do
		local a = Config.Stars[i]
		local b = Config.Stars[i + 1]
		local lit = a and b and isDiscovered(profile, a.Id) and isDiscovered(profile, b.Id)
		lineFrame.BackgroundColor3 = if lit then Colors.StardustGlow else Colors.InkMuted
		lineFrame.BackgroundTransparency = if lit then 0.35 else 0.82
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

-- Plays once per session the first time the Index is opened at 10/10.
local celebrated = false
local function celebrateCompletion()
	celebrated = true
	for i, lineFrame in lines do
		lineFrame.BackgroundTransparency = 1
		task.delay(0.25 + i * 0.14, function()
			lineFrame.BackgroundColor3 = Colors.StardustGlow
			UIUtil.tween(lineFrame, TweenInfo.new(0.3), { BackgroundTransparency = 0.1 })
			Audio.PlayUI("CatchHit", 0.9 + i * 0.07)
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
		for _, lineFrame in lines do
			UIUtil.tween(lineFrame, TweenInfo.new(0.6), { BackgroundTransparency = 0.35 })
		end
	end)
end

-- Progress view content ------------------------------------------------------

local progressBusy = false

local function discoveredCount(): number
	local profile = ClientState.GetProfile()
	local n = 0
	if profile then
		for _ in profile.UnlockedAuras do
			n += 1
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
					Toast.show(string.format("%s obtenu ! +%s Stardust · titre débloqué", ms.DisplayName or ms.Id, UIUtil.formatNumber(response.data.stardustEarned or 0)), "Rare", 4)
				else
					Toast.fromError(response)
				end
				renderProgress()
			end)
		end
	end

	-- Title selector
	UIUtil.label({
		Text = "Titres",
		FontFace = Theme.Fonts.Title,
		TextSize = 20,
		TextColor3 = Colors.StardustGlow,
		Position = UDim2.fromOffset(18, 244),
		Size = UDim2.new(1, -36, 0, 24),
		ZIndex = 31,
		Parent = progressView,
	})
	local grid: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(18, 274),
		Size = UDim2.new(1, -36, 1, -284),
		ZIndex = 31,
		Parent = progressView,
	}, {
		create("UIGridLayout", {
			CellSize = UDim2.new(0.5, -6, 0, 52),
			CellPadding = UDim2.fromOffset(12, 10),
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
	local discovered, mutations = 0, 0
	if profile then
		for _ in profile.UnlockedAuras do
			discovered += 1
		end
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

-- Track newly discovered stars so they get a "NOUVEAU" badge.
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

	if panel:IsOpen() then
		renderAll()
		if viewMode == "Progress" then
			renderProgress()
		end
	end
end)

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
	renderAll()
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
