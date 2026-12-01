--!strict
--[[
	ASTREIA - Star bag / Inventory panel (Phase 3)
	Opened by the HUD "Sac" button or the I key (UIBus "Inventory").

	- Grid of caught stars (profile.StarInventory), filter by rarity, 3 sort modes.
	- Detail pane: description, mutation, value, catch date, lock / sell.
	- "Tout vendre" sells every unlocked star after a confirm click.
	Mutations go through RequestToggleStarLock / RequestSellStars; the grid
	refreshes from ProfileUpdated (server = source of truth).
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))

local Modules = script.Parent:WaitForChild("Modules")
local ClientState = require(Modules:WaitForChild("ClientState"))
local Theme = require(Modules:WaitForChild("Theme"))
local UIUtil = require(Modules:WaitForChild("UIUtil"))
local UIBus = require(Modules:WaitForChild("UIBus"))
local Audio = require(Modules:WaitForChild("Audio"))
local Toast = require(Modules:WaitForChild("Toast"))
local Net = require(Modules:WaitForChild("Net"))
local Panel = require(Modules:WaitForChild("Panel"))
local Widgets = require(Modules:WaitForChild("Widgets"))

local create = UIUtil.create
local Colors = Theme.Colors

local GRID_WIDTH = 590
local PANE_WIDTH = 270
local CELL = Vector2.new(104, 128)
local CONFIRM_SECONDS = 3

ClientState.Start()

local panel = Panel.new({
	name = "Inventory",
	title = "Sac d'étoiles",
	subtitle = "",
	size = Vector2.new(920, 580),
	accent = Colors.Stardust,
})
local body = panel.body

-- V4: "Échanges" opens the trade history (TradeUI.client)
do
	local historyButton: TextButton = create("TextButton", {
		Name = "TradeHistory",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -64, 0, 16),
		Size = UDim2.fromOffset(120, 32),
		BackgroundColor3 = Colors.PanelHover,
		AutoButtonColor = false,
		FontFace = Theme.Fonts.BodyBold,
		Text = "Échanges",
		TextColor3 = Colors.Stardust,
		TextSize = 15,
		ZIndex = 5,
		Parent = panel.header,
	}, { UIUtil.corner(UDim.new(1, 0)), UIUtil.stroke(Colors.Stardust, 0.4) })
	UIUtil.bindButton(historyButton, function()
		UIBus.OpenPanel:Fire("TradeHistory")
	end)
end

-- ============================================================================
-- Toolbar
-- ============================================================================

local toolbar: Frame = create("Frame", {
	Name = "Toolbar",
	BackgroundTransparency = 1,
	Size = UDim2.new(1, 0, 0, 40),
	ZIndex = 4,
	Parent = body,
})

local filterRow: Frame = create("Frame", {
	Name = "Filters",
	BackgroundTransparency = 1,
	Size = UDim2.fromOffset(GRID_WIDTH - 130, 40),
	ZIndex = 4,
	Parent = toolbar,
}, {
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

local currentFilter: string? = nil
local filterButtons: { [string]: TextButton } = {}
local rebuild: () -> ()

local function styleFilters()
	for key, button in filterButtons do
		local active = (key == "All" and currentFilter == nil) or key == currentFilter
		local stroke = button:FindFirstChildOfClass("UIStroke")
		button.BackgroundTransparency = if active then 0.1 else 0.6
		if stroke then
			stroke.Transparency = if active then 0 else 0.6
		end
	end
end

local function addFilter(key: string, text: string, color: Color3, order: number)
	local isAll = key == "All"
	local button: TextButton = create("TextButton", {
		Name = "Filter" .. key,
		BackgroundColor3 = if isAll then Colors.PanelHover else color:Lerp(Colors.Panel, 0.55),
		AutoButtonColor = false,
		Size = UDim2.fromOffset(if isAll then 56 else 32, 32),
		FontFace = Theme.Fonts.BodyBold,
		Text = text,
		TextColor3 = if isAll then Colors.Ink else color,
		TextSize = 14,
		LayoutOrder = order,
		ZIndex = 5,
		Parent = filterRow,
	}, { UIUtil.corner(UDim.new(1, 0)), UIUtil.stroke(color, 0.6) })
	filterButtons[key] = button
	UIUtil.bindButton(button, function()
		currentFilter = if isAll then nil else key
		styleFilters()
		rebuild()
	end)
end

addFilter("All", "Tous", Colors.Stroke, 0)
for _, rarity in Config.Rarities do
	-- First letter of the rarity as a compact label; full name is in the tooltip-free detail pane.
	addFilter(rarity.Id, string.sub(rarity.DisplayName, 1, (utf8.offset(rarity.DisplayName, 2) or 2) - 1), rarity.Color, rarity.Order)
end
styleFilters()

type SortMode = "Rarity" | "Value" | "Recent"
local SORT_LABELS: { [SortMode]: string } = { Rarity = "Tri : Rareté", Value = "Tri : Valeur", Recent = "Tri : Récent" }
local SORT_ORDER: { SortMode } = { "Rarity", "Value", "Recent" }
local sortMode: SortMode = "Rarity"

-- Multi-select: toggle mode, or Shift/Ctrl + click. Locked stars can't be picked.
local multiMode = false
local multiSet: { [string]: boolean } = {}

local multiButton = Widgets.button({
	text = "Sélection",
	size = Vector2.new(112, 32),
	position = UDim2.fromOffset(GRID_WIDTH - 124 - 10 - 112, 4),
	textSize = 14,
	parent = toolbar,
})
UIUtil.bindButton(multiButton, function()
	multiMode = not multiMode
	if not multiMode then
		table.clear(multiSet)
	end
	multiButton.BackgroundColor3 = if multiMode then Color3.fromRGB(150, 110, 40) else Colors.PanelHover
	multiButton.Text = if multiMode then "Sélection : ON" else "Sélection"
	rebuild()
end)

local sortButton = Widgets.button({
	text = SORT_LABELS[sortMode],
	size = Vector2.new(124, 32),
	position = UDim2.fromOffset(GRID_WIDTH - 124, 4),
	textSize = 14,
	parent = toolbar,
})
UIUtil.bindButton(sortButton, function()
	local index = table.find(SORT_ORDER, sortMode) or 1
	sortMode = SORT_ORDER[(index % #SORT_ORDER) + 1]
	sortButton.Text = SORT_LABELS[sortMode]
	rebuild()
end)

local sellAllButton = Widgets.button({
	text = "Tout vendre",
	color = Color3.fromRGB(70, 150, 110),
	size = Vector2.new(PANE_WIDTH, 32),
	anchor = Vector2.new(1, 0),
	position = UDim2.new(1, 0, 0, 4),
	textSize = 15,
	parent = toolbar,
})

-- ============================================================================
-- Grid
-- ============================================================================

local grid: ScrollingFrame = create("ScrollingFrame", {
	Name = "Grid",
	BackgroundColor3 = Colors.Shadow,
	BackgroundTransparency = 0.6,
	BorderSizePixel = 0,
	Position = UDim2.fromOffset(0, 50),
	Size = UDim2.new(0, GRID_WIDTH, 1, -50),
	CanvasSize = UDim2.fromOffset(0, 0),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
	ScrollBarThickness = 6,
	ScrollBarImageColor3 = Colors.Stroke,
	ScrollingDirection = Enum.ScrollingDirection.Y,
	ZIndex = 4,
	Parent = body,
}, {
	UIUtil.corner(UDim.new(0, 12)),
	UIUtil.padding(10),
	create("UIGridLayout", {
		CellSize = UDim2.fromOffset(CELL.X, CELL.Y),
		CellPadding = UDim2.fromOffset(9, 10),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

local emptyLabel: TextLabel = UIUtil.label({
	Name = "Empty",
	Text = "Ton sac est vide.\nApproche-toi d'une étoile filante et appuie sur E pour la capturer.",
	TextColor3 = Colors.InkMuted,
	TextSize = 16,
	TextWrapped = true,
	TextXAlignment = Enum.TextXAlignment.Center,
	Position = UDim2.fromOffset(20, 50),
	Size = UDim2.fromOffset(GRID_WIDTH - 40, 200),
	Visible = false,
	ZIndex = 5,
	Parent = body,
})

-- ============================================================================
-- Detail pane
-- ============================================================================

local pane: Frame = create("Frame", {
	Name = "Detail",
	BackgroundColor3 = Colors.Shadow,
	BackgroundTransparency = 0.6,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, 0, 0, 50),
	Size = UDim2.new(0, PANE_WIDTH, 1, -50),
	ZIndex = 4,
	Parent = body,
}, { UIUtil.corner(UDim.new(0, 12)) })

local paneContent: Frame = create("Frame", {
	Name = "Content",
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	ZIndex = 5,
	Parent = pane,
})

local paneHint = UIUtil.label({
	Text = "Choisis une étoile pour voir ses détails.",
	TextColor3 = Colors.InkMuted,
	TextSize = 15,
	TextWrapped = true,
	TextXAlignment = Enum.TextXAlignment.Center,
	Size = UDim2.fromScale(1, 1),
	ZIndex = 5,
	Parent = pane,
})

local selectedEntryId: string? = nil

local function entryById(profile: Types.PlayerProfile, entryId: string): Types.CaughtStarEntry?
	for _, entry in profile.StarInventory do
		if entry.EntryId == entryId then
			return entry
		end
	end
	return nil
end

local busy = false

local function renderDetail()
	paneContent:ClearAllChildren()
	local profile = ClientState.GetProfile()
	local entry = if profile and selectedEntryId then entryById(profile, selectedEntryId) else nil
	paneHint.Visible = entry == nil
	if not entry then
		return
	end

	local star = Config.StarsById[entry.StarId]
	if not star then
		return
	end
	local rarity = Config.RaritiesById[star.Rarity]
	local mutation = entry.MutationId and Config.MutationsById[entry.MutationId]

	local orb = Widgets.starPortrait(paneContent, star, 92, { z = 6, mutationId = entry.MutationId })
	orb.Position = UDim2.new(0.5, 0, 0, 70)

	UIUtil.label({
		Text = star.DisplayName,
		FontFace = Theme.Fonts.Title,
		TextSize = 22,
		TextColor3 = if rarity then rarity.GlowColor else Colors.Ink,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextWrapped = true,
		Position = UDim2.fromOffset(10, 128),
		Size = UDim2.new(1, -20, 0, 28),
		ZIndex = 6,
		Parent = paneContent,
	})

	local chips: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 160),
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
	if mutation then
		Widgets.chip(chips, mutation.DisplayName, mutation.Color, 2, 7)
	end

	UIUtil.label({
		Text = if mutation then mutation.Description else star.Description,
		TextSize = 14,
		TextColor3 = Colors.InkSoft,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(14, 192),
		Size = UDim2.new(1, -28, 0, 72),
		ZIndex = 6,
		Parent = paneContent,
	})

	UIUtil.label({
		Text = "Capturée le " .. os.date("%d/%m à %H:%M", entry.CaughtAt),
		TextSize = 13,
		TextColor3 = Colors.InkMuted,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(0, 266),
		Size = UDim2.new(1, 0, 0, 16),
		ZIndex = 6,
		Parent = paneContent,
	})

	local valueRow: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 288),
		Size = UDim2.new(1, 0, 0, 24),
		ZIndex = 6,
		Parent = paneContent,
	}, {
		create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	Widgets.stardustTag(valueRow, entry.StardustValue, 20, 7)

	-- Actions
	local lockButton = Widgets.button({
		text = if entry.Locked then "Déverrouiller" else "Verrouiller",
		size = Vector2.new(PANE_WIDTH - 28, 38),
		position = UDim2.new(0, 14, 1, -92),
		textSize = 15,
		parent = paneContent,
		z = 7,
	})
	local sellButton = Widgets.button({
		text = if entry.Locked then "Verrouillée" else "Vendre",
		color = Color3.fromRGB(70, 150, 110),
		size = Vector2.new(PANE_WIDTH - 28, 38),
		position = UDim2.new(0, 14, 1, -48),
		textSize = 15,
		parent = paneContent,
		z = 7,
	})
	Widgets.setEnabled(sellButton, not entry.Locked)

	local entryId = entry.EntryId
	UIUtil.bindButton(lockButton, function()
		if busy then
			return
		end
		busy = true
		local response = Net.invoke("RequestToggleStarLock", { entryId = entryId, locked = not entry.Locked })
		busy = false
		if not response.ok then
			Toast.fromError(response)
		end
	end)
	UIUtil.bindButton(sellButton, function()
		if busy or entry.Locked then
			return
		end
		busy = true
		local response = Net.invoke("RequestSellStars", { entryIds = { entryId } })
		busy = false
		if response.ok and response.data then
			selectedEntryId = nil
			Audio.PlayUI("Gain")
			Toast.show(string.format("%s vendue (+%s Stardust)", star.DisplayName, UIUtil.formatNumber(response.data.stardustEarned)), "Success")
		else
			Toast.fromError(response)
		end
	end)
end

-- ============================================================================
-- Cells
-- ============================================================================

local function drawLock(parent: Instance, z: number)
	local holder: Frame = create("Frame", {
		Name = "Lock",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -6, 0, 6),
		Size = UDim2.fromOffset(16, 18),
		ZIndex = z,
		Parent = parent,
	})
	create("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.fromOffset(10, 10),
		ZIndex = z,
		Parent = holder,
	}, { UIUtil.corner(UDim.new(0.5, 0)), create("UIStroke", { Color = Colors.StardustGlow, Thickness = 2 }) })
	create("Frame", {
		BackgroundColor3 = Colors.StardustGlow,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.fromScale(0.5, 1),
		Size = UDim2.fromOffset(16, 11),
		ZIndex = z + 1,
		Parent = holder,
	}, { UIUtil.corner(UDim.new(0, 3)) })
end

local function makeCell(entry: Types.CaughtStarEntry, order: number)
	local star = Config.StarsById[entry.StarId]
	if not star then
		return
	end
	local rarity = Config.RaritiesById[star.Rarity]
	local mutation = entry.MutationId and Config.MutationsById[entry.MutationId]
	local selected = entry.EntryId == selectedEntryId or multiSet[entry.EntryId] == true

	local cell: TextButton = create("TextButton", {
		Name = entry.EntryId,
		BackgroundColor3 = Colors.PanelTop,
		BackgroundTransparency = 0.25,
		AutoButtonColor = false,
		Text = "",
		LayoutOrder = order,
		ZIndex = 5,
		Parent = grid,
	}, {
		UIUtil.corner(UDim.new(0, 12)),
		create("UIStroke", {
			Name = "Border",
			Color = if selected then Colors.Stardust elseif rarity then rarity.Color else Colors.Stroke,
			Thickness = Theme.STROKE,
			Transparency = if selected then 0 else 0.45,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
		create("UIGradient", {
			Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(150, 140, 190)),
			Rotation = 90,
		}),
	})

	local orb = Widgets.starOrb(cell, star, 54, { z = 6 })
	orb.Position = UDim2.new(0.5, 0, 0, 40)

	if mutation then
		create("Frame", {
			Name = "MutationDot",
			BackgroundColor3 = mutation.Color,
			Position = UDim2.fromOffset(8, 8),
			Size = UDim2.fromOffset(12, 12),
			ZIndex = 9,
			Parent = cell,
		}, { UIUtil.corner(UDim.new(1, 0)), UIUtil.stroke(Colors.Shadow, 0.3) })
	end
	if entry.Locked then
		drawLock(cell, 9)
	end

	UIUtil.label({
		Text = star.DisplayName,
		TextSize = 13,
		FontFace = Theme.Fonts.BodyBold,
		TextColor3 = Colors.Ink,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(4, 76),
		Size = UDim2.new(1, -8, 0, 16),
		ZIndex = 7,
		Parent = cell,
	})
	local valueRow: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 96),
		Size = UDim2.new(1, 0, 0, 20),
		ZIndex = 7,
		Parent = cell,
	}, {
		create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	Widgets.stardustTag(valueRow, entry.StardustValue, 14, 7)

	if multiSet[entry.EntryId] then
		create("Frame", {
			Name = "Check",
			BackgroundColor3 = Colors.Stardust,
			AnchorPoint = Vector2.new(1, 1),
			Position = UDim2.new(1, -6, 1, -6),
			Size = UDim2.fromOffset(16, 16),
			ZIndex = 9,
			Parent = cell,
		}, { UIUtil.corner(UDim.new(1, 0)), UIUtil.stroke(Colors.Shadow, 0.3) })
	end

	UIUtil.bindButton(cell, function()
		local modifier = UserInputService:IsKeyDown(Enum.KeyCode.LeftShift)
			or UserInputService:IsKeyDown(Enum.KeyCode.RightShift)
			or UserInputService:IsKeyDown(Enum.KeyCode.LeftControl)
		if multiMode or modifier then
			if entry.Locked then
				Toast.show("Déverrouille cette étoile pour la sélectionner.", "Info", 1.6)
				return
			end
			multiSet[entry.EntryId] = if multiSet[entry.EntryId] then nil else true
			selectedEntryId = entry.EntryId
		else
			selectedEntryId = if selectedEntryId == entry.EntryId then nil else entry.EntryId
		end
		rebuild()
	end)
end

-- ============================================================================
-- Rebuild
-- ============================================================================

local function rarityOrder(entry: Types.CaughtStarEntry): number
	local star = Config.StarsById[entry.StarId]
	local rarity = star and Config.RaritiesById[star.Rarity]
	return if rarity then rarity.Order else 0
end

local dirty = true
local confirmUntil = 0
local unlockedValue = 0
local unlockedCount = 0

local selectionValue = 0
local selectionCount = 0

local function refreshSellAll()
	if selectionCount > 0 then
		sellAllButton.Text = if os.clock() < confirmUntil
			then string.format("Confirmer ? (%d · +%s)", selectionCount, UIUtil.formatCompact(selectionValue))
			else string.format("Vendre la sélection (%d · +%s)", selectionCount, UIUtil.formatCompact(selectionValue))
		Widgets.setEnabled(sellAllButton, true)
		return
	end
	if os.clock() < confirmUntil then
		sellAllButton.Text = string.format("Confirmer ? (+%s)", UIUtil.formatCompact(unlockedValue))
	else
		sellAllButton.Text = if unlockedCount > 0
			then string.format("Tout vendre (+%s)", UIUtil.formatCompact(unlockedValue))
			else "Tout vendre"
	end
	Widgets.setEnabled(sellAllButton, unlockedCount > 0)
end

rebuild = function()
	if not panel:IsOpen() then
		dirty = true
		return
	end
	dirty = false

	for _, child in grid:GetChildren() do
		if child:IsA("GuiButton") then
			child:Destroy()
		end
	end

	local profile = ClientState.GetProfile()
	local inventory = if profile then profile.StarInventory else {}
	local max = ClientState.GetMaxInventory()

	unlockedValue, unlockedCount = 0, 0
	local visible: { Types.CaughtStarEntry } = {}
	for _, entry in inventory do
		if not entry.Locked then
			unlockedValue += entry.StardustValue
			unlockedCount += 1
		end
		local star = Config.StarsById[entry.StarId]
		if star and (currentFilter == nil or star.Rarity == currentFilter) then
			table.insert(visible, entry)
		end
	end

	table.sort(visible, function(a, b)
		if sortMode == "Value" then
			if a.StardustValue ~= b.StardustValue then
				return a.StardustValue > b.StardustValue
			end
		elseif sortMode == "Recent" then
			if a.CaughtAt ~= b.CaughtAt then
				return a.CaughtAt > b.CaughtAt
			end
		else
			local ra, rb = rarityOrder(a), rarityOrder(b)
			if ra ~= rb then
				return ra > rb
			end
			if a.StardustValue ~= b.StardustValue then
				return a.StardustValue > b.StardustValue
			end
		end
		return a.EntryId < b.EntryId
	end)

	for i, entry in visible do
		makeCell(entry, i)
	end

	emptyLabel.Visible = #inventory == 0
	emptyLabel.Text = if #inventory == 0
		then "Ton sac est vide.\nApproche-toi d'une étoile filante et appuie sur E pour la capturer."
		else ""

	local full = #inventory >= max
	panel:SetSubtitle(string.format("%d / %d étoiles%s", #inventory, max, if full then " · sac plein !" else ""))

	if selectedEntryId and profile and not entryById(profile, selectedEntryId) then
		selectedEntryId = nil
	end
	-- Drop selected entries that were sold or locked meanwhile.
	selectionValue, selectionCount = 0, 0
	for entryId in multiSet do
		local entry = if profile then entryById(profile, entryId) else nil
		if entry and not entry.Locked then
			selectionValue += entry.StardustValue
			selectionCount += 1
		else
			multiSet[entryId] = nil
		end
	end
	refreshSellAll()
	renderDetail()
end

UIUtil.bindButton(sellAllButton, function()
	if busy or (unlockedCount == 0 and selectionCount == 0) then
		return
	end
	if os.clock() >= confirmUntil then
		-- First click: arm the confirmation.
		confirmUntil = os.clock() + CONFIRM_SECONDS
		refreshSellAll()
		task.delay(CONFIRM_SECONDS, refreshSellAll)
		return
	end
	confirmUntil = 0
	busy = true
	local payload: { [string]: any }
	if selectionCount > 0 then
		local ids = {}
		for entryId in multiSet do
			table.insert(ids, entryId)
		end
		payload = { entryIds = ids }
	else
		payload = { sellAllUnlocked = true }
	end
	local response = Net.invoke("RequestSellStars", payload)
	if response.ok then
		table.clear(multiSet)
	end
	busy = false
	if response.ok and response.data then
		Audio.PlayUI("Gain")
		Toast.show(
			string.format(
				"%d étoile%s vendue%s (+%s Stardust)",
				response.data.soldCount,
				if response.data.soldCount > 1 then "s" else "",
				if response.data.soldCount > 1 then "s" else "",
				UIUtil.formatNumber(response.data.stardustEarned)
			),
			"Success"
		)
	else
		Toast.fromError(response)
	end
	refreshSellAll()
end)

ClientState.ProfileChanged:Connect(function()
	rebuild()
end)

panel.Opened:Connect(function()
	if dirty then
		rebuild()
	end
end)
