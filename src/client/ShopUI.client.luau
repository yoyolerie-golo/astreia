--!strict
--[[
	ASTREIA - Échoppe Céleste UI (V3 Phase 3)
	Opened by the ProximityPrompt "CelestialShopPrompt" on the stall built by
	src/world/SocialHubBuilder (Sanctuary island, west of the plaza).

	Opening:
	  - the character is frozen, the camera glides to the floating display of
	    the selected item (it sits on the left of the screen, in the world);
	  - a glass panel slides in from the right: tabs Filets / Lanternes, one row
	    per tier, a detail card (description, stats vs. what you have
	    equipped) and one action button:
	        price      -> RequestBuyEquipment (2 clicks to confirm, auto-equips)
	        "Équiper"  -> RequestEquipItem
	        "Équipé"   -> nothing
	  - picking another row moves the camera to that pedestal and lights its halo.
	In the world, each pedestal also shows a small floating label (name +
	price / Possédé / Équipé) for everyone walking by.

	Closing: X button, Q / gamepad B, opening another panel, walking out, death.
	"Réduire les animations": no camera move, no stagger.
	The server stays authoritative (cost, ownership, cooldowns).
]]

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local Types = require(Shared:WaitForChild("Types"))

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
local Icons = require(Modules:WaitForChild("Icons"))

local create = UIUtil.create
local Colors = Theme.Colors
local DS = Theme.DS
local D = DS.Colors
local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

ClientState.Start()

local PROMPT_NAME = "CelestialShopPrompt"
local CONFIRM_SECONDS = 3
local MAX_DISTANCE_FROM_SHOP = 28
local PANEL_W = 440
local LIST_Y = 126
local ROW_H = 44
local ROW_GAP = 5
local DETAIL_Y = LIST_Y + 4 * (ROW_H + ROW_GAP) + 6
local GOLD = D.Gold
local HOLO = Color3.fromRGB(110, 190, 255)
local TIERS = { "I", "II", "III", "IV", "V" }
local FREEZE_ACTION = "AstreiaCelestialShopFreeze"
local CLOSE_ACTION = "AstreiaCelestialShopClose"

type Category = "Net" | "Lantern"
type Item = Types.EquipmentConfig

local CATEGORY_ITEMS: { [Category]: { Item } } = { Net = {}, Lantern = {} }
for _, item in Config.Nets do
	table.insert(CATEGORY_ITEMS.Net, item)
end
for _, item in Config.Lanterns do
	table.insert(CATEGORY_ITEMS.Lantern, item)
end
for _, list in CATEGORY_ITEMS do
	table.sort(list, function(a, b)
		return a.Tier < b.Tier
	end)
end

-- ============================================================================
-- Formatting / ownership
-- ============================================================================

local function pct(value: number): string
	return string.format("%d %%", math.floor(value * 100 + 0.5))
end

local function mult(value: number): string
	return (string.format("×%.2f", value):gsub("%.?0+$", ""):gsub("%.", ","))
end

local STATS = {
	{ label = "Chance", field = "LuckMultiplier", fmt = mult, delta = function(d: number) return string.format("%+.2f", d):gsub("%.", ",") end },
	{ label = "Capture", field = "CatchBonus", fmt = pct, delta = function(d: number) return string.format("%+d %%", math.floor(d * 100 + 0.5)) end },
	{ label = "Zone parfaite", field = "TimingZoneBonus", fmt = pct, delta = function(d: number) return string.format("%+d %%", math.floor(d * 100 + 0.5)) end },
	{ label = "Vitesse", field = "CatchSpeedMultiplier", fmt = mult, delta = function(d: number) return string.format("%+.2f", d):gsub("%.", ",") end },
	{ label = "Portée", field = "RangeBonus", fmt = function(v: number) return string.format("+%d studs", v) end, delta = function(d: number) return string.format("%+d", d) end },
	{ label = "Mutations", field = "MutationBonus", fmt = pct, delta = function(d: number) return string.format("%+d %%", math.floor(d * 100 + 0.5)) end },
}

local function isOwned(profile: Types.PlayerProfile?, item: Item): boolean
	if item.Cost <= 0 then
		return true
	end
	return profile ~= nil and profile.Equipment.OwnedEquipment[item.Id] == true
end

local function equippedId(profile: Types.PlayerProfile?, cat: Category): string
	if not profile then
		return if cat == "Net" then "StarterNet" else "StarterLantern"
	end
	return if cat == "Net" then profile.Equipment.EquippedNet else profile.Equipment.EquippedLantern
end

local function statusOf(profile: Types.PlayerProfile?, item: Item): "Equipped" | "Owned" | "Buy"
	if equippedId(profile, item.Category :: Category) == item.Id then
		return "Equipped"
	end
	return if isOwned(profile, item) then "Owned" else "Buy"
end

-- ============================================================================
-- World: pedestal labels + halo highlight
-- ============================================================================

type Display = { model: Model, column: BasePart?, halo: BasePart?, haloBaseSize: Vector3?, label: BillboardGui?, status: TextLabel? }
local displays: { [string]: Display } = {}
local shopModel: Model? = nil

local function columnTop(d: Display): Vector3?
	local column = d.column
	if not column then
		return nil
	end
	-- Cylinder axis is X (rotated upright): its height is Size.X.
	return column.Position + Vector3.new(0, column.Size.X / 2, 0)
end

local function refreshLabel(d: Display, item: Item)
	local status = d.status
	if not status then
		return
	end
	local s = statusOf(ClientState.GetProfile(), item)
	if s == "Equipped" then
		status.Text = "Équipé"
		status.TextColor3 = Colors.Success
	elseif s == "Owned" then
		status.Text = "Possédé"
		status.TextColor3 = Colors.InkSoft
	else
		status.Text = UIUtil.formatNumber(item.Cost) .. " Stardust"
		status.TextColor3 = Colors.Stardust
	end
end

local function trackDisplay(model: Instance)
	if not model:IsA("Model") then
		return
	end
	local id = model:GetAttribute("EquipmentId")
	local item = if type(id) == "string" then Config.EquipmentById[id] else nil
	if not item or displays[id] then
		return
	end
	-- Streamed models can arrive before their parts.
	local column = (model:FindFirstChild("Column") or model:WaitForChild("Column", 5)) :: BasePart?
	local halo = model:FindFirstChild("Halo") :: BasePart?
	local d: Display = {
		model = model,
		column = column,
		halo = halo,
		haloBaseSize = if halo then halo.Size else nil,
	}
	displays[id] = d
	shopModel = model:FindFirstAncestor("CelestialShop") :: Model?

	if column then
		local gui: BillboardGui = create("BillboardGui", {
			Name = "ShopLabel_" .. id,
			Adornee = column,
			Size = UDim2.fromOffset(170, 58),
			StudsOffsetWorldSpace = Vector3.new(0, column.Size.X / 2 + 5.4, 0),
			MaxDistance = 45,
			LightInfluence = 0,
			ResetOnSpawn = false,
			Parent = playerGui,
		})
		create("TextLabel", {
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 36),
			FontFace = Theme.Fonts.BodyBold,
			Text = item.DisplayName,
			TextColor3 = item.Color:Lerp(Color3.new(1, 1, 1), 0.45),
			TextSize = 15,
			TextStrokeTransparency = 0.45,
			TextStrokeColor3 = Colors.Shadow,
			TextWrapped = true,
			Parent = gui,
		})
		d.status = create("TextLabel", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(0, 36),
			Size = UDim2.new(1, 0, 0, 20),
			FontFace = Theme.Fonts.Number,
			Text = "",
			TextSize = 15,
			TextStrokeTransparency = 0.45,
			TextStrokeColor3 = Colors.Shadow,
			Parent = gui,
		})
		d.label = gui
		refreshLabel(d, item)
	end

	model.AncestryChanged:Connect(function(_, parent)
		if parent == nil then
			if d.label then
				d.label:Destroy()
			end
			displays[id] = nil
		end
	end)
end

task.spawn(function()
	local islands = Workspace:WaitForChild("FloatingIslands")
	for _, desc in islands:GetDescendants() do
		trackDisplay(desc)
	end
	islands.DescendantAdded:Connect(function(desc)
		task.defer(trackDisplay, desc)
	end)
end)

local function highlightDisplay(selectedId: string?)
	for id, d in displays do
		local halo = d.halo
		if halo then
			local on = id == selectedId
			UIUtil.tween(halo, Theme.Motion.Normal, { Transparency = if on then 0.2 else 0.75 })
		end
	end
end

-- ============================================================================
-- UI
-- ============================================================================

local screenGui: ScreenGui = create("ScreenGui", {
	Name = "CelestialShopUI",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	DisplayOrder = 32,
	Enabled = false,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Parent = playerGui,
})

local dim: Frame = create("Frame", {
	Name = "Dim",
	BackgroundColor3 = Colors.Shadow,
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	Parent = screenGui,
}, {
	create("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.5, 0.75),
			NumberSequenceKeypoint.new(1, 0.1),
		}),
	}),
})

local canvas: Frame = create("Frame", {
	Name = "Canvas",
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	Parent = screenGui,
})
UIUtil.attachAutoScale(canvas)

local panel: Frame = create("Frame", {
	Name = "Panel",
	AnchorPoint = Vector2.new(1, 0.5),
	Position = UDim2.new(1, -24, 0.5, 0),
	Size = UDim2.new(0, PANEL_W, 1, -60),
	BackgroundColor3 = Color3.new(1, 1, 1),
	BackgroundTransparency = DS.WindowTransparency,
	Parent = canvas,
}, {
	create("UICorner", { CornerRadius = DS.WindowCorner }),
	create("UIStroke", {
		Color = D.Gold,
		Thickness = DS.OuterStroke,
		Transparency = DS.OuterStrokeTransparency,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
	create("UIGradient", {
		Color = ColorSequence.new(D.WindowTop, D.WindowBottom),
		Rotation = 90,
	}),
	create("UISizeConstraint", { MaxSize = Vector2.new(PANEL_W, 720) }),
})
create("Frame", {
	Name = "InnerBorder",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.new(1, -DS.InnerInset * 2, 1, -DS.InnerInset * 2),
	ZIndex = 2,
	Parent = panel,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, math.max(2, DS.WindowCorner.Offset - DS.InnerInset)) }),
	create("UIStroke", {
		Color = D.Gold,
		Thickness = DS.InnerStroke,
		Transparency = DS.InnerStrokeTransparency,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
})

-- Header ------------------------------------------------------------------

local header: Frame = create("Frame", {
	Name = "Header",
	BackgroundTransparency = 1,
	Size = UDim2.new(1, 0, 0, 86),
	Parent = panel,
})
create("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(24, 16),
	Size = UDim2.new(1, -90, 0, 36),
	FontFace = DS.Fonts.Title,
	Text = "ÉCHOPPE CÉLESTE",
	TextColor3 = D.Title,
	TextSize = 26,
	TextXAlignment = Enum.TextXAlignment.Left,
	Parent = header,
})
create("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(24, 52),
	Size = UDim2.new(1, -90, 0, 20),
	FontFace = DS.Fonts.Body,
	Text = "Filets et lanternes tissés de lumière.",
	TextColor3 = D.Secondary,
	TextSize = 14,
	TextXAlignment = Enum.TextXAlignment.Left,
	Parent = header,
})
local closeButton: TextButton = create("TextButton", {
	Name = "Close",
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -18, 0, 18),
	Size = UDim2.fromOffset(40, 40),
	BackgroundColor3 = D.SecondaryBg,
	BackgroundTransparency = DS.SecondaryTransparency,
	AutoButtonColor = false,
	FontFace = DS.Fonts.BodyBold,
	Text = "X",
	TextColor3 = D.Gold,
	TextSize = 18,
	Parent = header,
}, {
	create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	create("UIStroke", {
		Color = D.Gold,
		Thickness = DS.OuterStroke,
		Transparency = DS.OuterStrokeTransparency,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
})

local balanceHolder: Frame = create("Frame", {
	Name = "Balance",
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -66, 0, 24),
	Size = UDim2.fromOffset(10, 28),
	AutomaticSize = Enum.AutomaticSize.X,
	BackgroundTransparency = 1,
	Parent = header,
})
local balanceTag: Frame? = nil
local function renderBalance()
	if balanceTag then
		balanceTag:Destroy()
	end
	local profile = ClientState.GetProfile()
	balanceTag = Widgets.stardustTag(balanceHolder, if profile then profile.Stardust else 0, 16)
end

-- Tabs ----------------------------------------------------------------------

local tabsRow: Frame = create("Frame", {
	Name = "Tabs",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(24, 84),
	Size = UDim2.new(1, -48, 0, 36),
	Parent = panel,
}, {
	create("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 10) }),
})

local category: Category = "Net"
local selectedId: string = "StarterNet"
local tabButtons: { [Category]: TextButton } = {}

-- Rows ----------------------------------------------------------------------

local list: Frame = create("Frame", {
	Name = "List",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(24, LIST_Y),
	Size = UDim2.new(1, -48, 0, 4 * (ROW_H + ROW_GAP)),
	Parent = panel,
}, {
	create("UIListLayout", { Padding = UDim.new(0, ROW_GAP), SortOrder = Enum.SortOrder.LayoutOrder }),
})

-- Detail card -------------------------------------------------------------

local detail: CanvasGroup = create("CanvasGroup", {
	Name = "Detail",
	Position = UDim2.fromOffset(24, DETAIL_Y),
	Size = UDim2.new(1, -48, 1, -DETAIL_Y - 16),
	BackgroundColor3 = D.CardBg,
	BackgroundTransparency = DS.CardTransparency,
	Parent = panel,
}, {
	create("UICorner", { CornerRadius = DS.CardCorner }),
	create("UIStroke", { Color = D.CardStroke, Thickness = 1, Transparency = 0.35 }),
	UIUtil.padding(14),
})
local detailScroll: ScrollingFrame = create("ScrollingFrame", {
	Name = "DetailScroll",
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Size = UDim2.new(1, 0, 1, -56),
	CanvasSize = UDim2.new(),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
	ScrollBarThickness = 4,
	ScrollBarImageColor3 = GOLD,
	Parent = detail,
}, {
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Vertical,
		Padding = UDim.new(0, 4),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
	create("UIPadding", { PaddingRight = UDim.new(0, 4), PaddingBottom = UDim.new(0, 4) }),
})
local detailName: TextLabel = create("TextLabel", {
	BackgroundTransparency = 1,
	Size = UDim2.new(1, 0, 0, 26),
	FontFace = Theme.Fonts.Title,
	Text = "",
	TextColor3 = Colors.Ink,
	TextSize = 23,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextTruncate = Enum.TextTruncate.AtEnd,
	LayoutOrder = 1,
	Parent = detailScroll,
})
local detailSub: TextLabel = create("TextLabel", {
	BackgroundTransparency = 1,
	Size = UDim2.new(1, 0, 0, 16),
	FontFace = Theme.Fonts.BodyBold,
	Text = "",
	TextColor3 = GOLD,
	TextSize = 13,
	TextXAlignment = Enum.TextXAlignment.Left,
	LayoutOrder = 2,
	Parent = detailScroll,
})
local detailDesc: TextLabel = create("TextLabel", {
	BackgroundTransparency = 1,
	Size = UDim2.new(1, 0, 0, 0),
	AutomaticSize = Enum.AutomaticSize.Y,
	FontFace = Theme.Fonts.Body,
	Text = "",
	TextColor3 = Colors.InkSoft,
	TextSize = 13,
	TextWrapped = true,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextYAlignment = Enum.TextYAlignment.Top,
	LayoutOrder = 3,
	Parent = detailScroll,
})
local statsGrid: Frame = create("Frame", {
	BackgroundTransparency = 1,
	Size = UDim2.new(1, 0, 0, 3 * 30 + 2 * 6),
	LayoutOrder = 4,
	Parent = detailScroll,
}, {
	create("UIGridLayout", {
		CellSize = UDim2.new(0.5, -5, 0, 28),
		CellPadding = UDim2.fromOffset(10, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

local actionStroke: UIStroke = create("UIStroke", {
	Color = D.GoldLight,
	Thickness = 1,
	Transparency = 0.35,
	ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
})
local actionButton: TextButton = create("TextButton", {
	Name = "Action",
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.fromScale(0, 1),
	Size = UDim2.new(1, 0, 0, 48),
	BackgroundColor3 = Color3.new(1, 1, 1),
	BackgroundTransparency = 0,
	AutoButtonColor = false,
	FontFace = DS.Fonts.BodyBold,
	Text = "",
	TextColor3 = D.ButtonText,
	TextSize = 18,
	Parent = detail,
}, {
	create("UICorner", { CornerRadius = DS.ButtonCorner }),
	actionStroke,
})
local shimmer: UIGradient = create("UIGradient", {
	Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, D.ButtonTop),
		ColorSequenceKeypoint.new(0.45, D.ButtonTop),
		ColorSequenceKeypoint.new(0.5, D.GoldLight),
		ColorSequenceKeypoint.new(0.55, D.ButtonBottom),
		ColorSequenceKeypoint.new(1, D.ButtonBottom),
	}),
	Rotation = 25,
	Offset = Vector2.new(-1, 0),
	Parent = actionButton,
})

-- ============================================================================
-- State + rendering
-- ============================================================================

local isOpen = false
local busy = false
local confirmId: string? = nil
local confirmUntil = 0
local rowRefs: { [string]: { frame: TextButton, status: TextLabel, stroke: UIStroke } } = {}

local render: () -> ()

local function selectedItem(): Item
	return Config.EquipmentById[selectedId] or CATEGORY_ITEMS[category][1]
end

local function renderStats(item: Item)
	for _, child in statsGrid:GetChildren() do
		if child:IsA("Frame") then
			child:Destroy()
		end
	end
	local profile = ClientState.GetProfile()
	local current = Config.EquipmentById[equippedId(profile, item.Category :: Category)]
	for order, stat in STATS do
		local value = (item :: any)[stat.field] :: number
		local diff = if current and current.Id ~= item.Id then value - ((current :: any)[stat.field] :: number) else 0
		local cell: Frame = create("Frame", {
			BackgroundColor3 = Colors.PanelHover,
			BackgroundTransparency = 0.55,
			LayoutOrder = order,
			Parent = statsGrid,
		}, { UIUtil.corner(UDim.new(0, 8)), UIUtil.padding(0, 10) })
		create("TextLabel", {
			BackgroundTransparency = 1,
			Size = UDim2.fromScale(0.5, 1),
			FontFace = Theme.Fonts.Body,
			Text = stat.label,
			TextColor3 = Colors.InkMuted,
			TextSize = 13,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = cell,
		})
		local deltaText = ""
		if math.abs(diff) > 1e-4 then
			local color = if diff > 0 then "#8CE6AA" else "#FF788C"
			deltaText = string.format(' <font color="%s" size="11">%s</font>', color, (stat.delta(diff)))
		end
		create("TextLabel", {
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.fromScale(1, 0),
			Size = UDim2.fromScale(0.6, 1),
			FontFace = Theme.Fonts.BodyBold,
			RichText = true,
			Text = stat.fmt(value) .. deltaText,
			TextColor3 = Colors.Ink,
			TextSize = 14,
			TextXAlignment = Enum.TextXAlignment.Right,
			Parent = cell,
		})
	end
end

local function renderAction(item: Item)
	local profile = ClientState.GetProfile()
	local s = statusOf(profile, item)
	local enabled = not busy
	if s == "Equipped" then
		actionButton.Text = "Équipé"
		shimmer.Enabled = false
		actionButton.BackgroundColor3 = D.SecondaryBg
		actionButton:SetAttribute("BaseBgTransparency", DS.SecondaryTransparency)
		actionButton.TextColor3 = D.Gold
		actionButton.FontFace = DS.Fonts.Body
		actionStroke.Color = D.SecondaryStroke
		actionStroke.Transparency = DS.SecondaryStrokeTransparency
		enabled = false
	elseif s == "Owned" then
		actionButton.Text = "Équiper"
		shimmer.Enabled = false
		actionButton.BackgroundColor3 = D.SecondaryBg
		actionButton:SetAttribute("BaseBgTransparency", DS.SecondaryTransparency)
		actionButton.TextColor3 = D.SecondaryText
		actionButton.FontFace = DS.Fonts.Body
		actionStroke.Color = D.SecondaryStroke
		actionStroke.Transparency = DS.SecondaryStrokeTransparency
	elseif confirmId == item.Id and os.clock() <= confirmUntil then
		actionButton.Text = "Confirmer l'achat ?"
		shimmer.Enabled = true
		actionButton.BackgroundColor3 = Color3.new(1, 1, 1)
		actionButton:SetAttribute("BaseBgTransparency", 0)
		actionButton.TextColor3 = D.ButtonText
		actionButton.FontFace = DS.Fonts.BodyBold
		actionStroke.Color = D.GoldLight
		actionStroke.Transparency = 0.2
	else
		local affordable = profile ~= nil and profile.Stardust >= item.Cost
		actionButton.Text = "Acheter · " .. UIUtil.formatNumber(item.Cost) .. " Stardust"
		shimmer.Enabled = true
		actionButton.BackgroundColor3 = Color3.new(1, 1, 1)
		actionButton:SetAttribute("BaseBgTransparency", if affordable then 0 else 0.45)
		actionButton.TextColor3 = D.ButtonText
		actionButton.FontFace = DS.Fonts.BodyBold
		actionStroke.Color = D.GoldLight
		actionStroke.Transparency = if affordable then 0.35 else 0.65
	end
	Widgets.setEnabled(actionButton, enabled)
end

local function renderDetail(item: Item)
	detailName.Text = item.DisplayName
	detailName.TextColor3 = item.Color:Lerp(Color3.new(1, 1, 1), 0.35)
	detailSub.Text = string.format("RANG %s  ·  %s", TIERS[item.Tier] or tostring(item.Tier), if item.Category == "Net" then "FILET" else "LANTERNE")
	detailDesc.Text = item.Description or ""
	renderStats(item)
	renderAction(item)
end

local function makeRow(item: Item, order: number)
	local row: TextButton = create("TextButton", {
		Name = item.Id,
		AutoButtonColor = false,
		Text = "",
		Size = UDim2.new(1, 0, 0, ROW_H),
		BackgroundColor3 = D.CardBg,
		BackgroundTransparency = DS.CardTransparency,
		LayoutOrder = order,
		Parent = list,
	}, { create("UICorner", { CornerRadius = DS.CardCorner }) })
	local stroke: UIStroke = create("UIStroke", {
		Color = D.CardStroke,
		Thickness = DS.CardStroke,
		Transparency = 0.35,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = row,
	})

	Icons.new(row, item.Category .. string.sub(item.Id, 1, -#item.Category - 1), {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 10, 0.5, 0),
		Size = UDim2.fromOffset(40, 40),
		ZIndex = 6,
	})
	create("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(54, 4),
		Size = UDim2.new(1, -170, 0, 22),
		FontFace = Theme.Fonts.BodyBold,
		Text = item.DisplayName,
		TextColor3 = Colors.Ink,
		TextSize = 16,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = row,
	})
	create("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(54, 25),
		Size = UDim2.new(1, -170, 0, 16),
		FontFace = Theme.Fonts.Body,
		Text = "Rang " .. (TIERS[item.Tier] or tostring(item.Tier)) .. "  ·  Chance " .. mult(item.LuckMultiplier),
		TextColor3 = Colors.InkMuted,
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = row,
	})
	local status: TextLabel = create("TextLabel", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -14, 0.5, 0),
		Size = UDim2.fromOffset(110, 22),
		FontFace = Theme.Fonts.Number,
		Text = "",
		TextSize = 15,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = row,
	})
	UIUtil.bindButton(row, function()
		if selectedId ~= item.Id then
			selectedId = item.Id
			confirmId = nil
			render()
		end
	end)
	rowRefs[item.Id] = { frame = row, status = status, stroke = stroke }
end

local function rebuildRows(animate: boolean)
	for _, child in list:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	table.clear(rowRefs)
	for order, item in CATEGORY_ITEMS[category] do
		makeRow(item, order)
		local row = rowRefs[item.Id].frame
		if animate then
			local scale = row:FindFirstChildOfClass("UIScale") or create("UIScale", { Parent = row })
			scale.Scale = 0.6
			row.BackgroundTransparency = 1
			task.delay(order * 0.05, function()
				UIUtil.tween(scale, Theme.Motion.Pop, { Scale = 1 })
				UIUtil.tween(row, Theme.Motion.Normal, { BackgroundTransparency = DS.CardTransparency })
			end)
		end
	end
end

local function renderRows()
	local profile = ClientState.GetProfile()
	for id, ref in rowRefs do
		local item = Config.EquipmentById[id]
		local s = statusOf(profile, item)
		if s == "Equipped" then
			ref.status.Text = "Équipé"
			ref.status.TextColor3 = Colors.Success
		elseif s == "Owned" then
			ref.status.Text = "Possédé"
			ref.status.TextColor3 = Colors.InkSoft
		else
			ref.status.Text = UIUtil.formatNumber(item.Cost)
			ref.status.TextColor3 = if profile and profile.Stardust >= item.Cost then Colors.Stardust else Colors.Danger
		end
		local selected = id == selectedId
		ref.stroke.Color = if selected then D.CardStrokeHot else D.CardStroke
		ref.stroke.Transparency = if selected then 0.05 else 0.35
		ref.stroke.Thickness = if selected then 2 else DS.CardStroke
		ref.frame.BackgroundColor3 = if selected then Color3.fromHex("#1F3058") else D.CardBg
	end
end

local function renderTabs()
	for cat, button in tabButtons do
		Widgets.setTabActive(button, cat == category)
	end
end

-- ============================================================================
-- Camera
-- ============================================================================

local savedCameraCFrame: CFrame? = nil
local savedCameraType: Enum.CameraType? = nil
local cameraTween: Tween? = nil
local openGen = 0

local function cameraPoseFor(itemId: string): CFrame?
	local d = displays[itemId]
	local top = d and columnTop(d)
	if not d or not top then
		return nil
	end
	local focus = top + Vector3.new(0, 2.6, 0)
	-- The builder stores where each display is best seen from (ViewDir);
	-- otherwise look from the stall centre outward.
	local outward: Vector3
	local viewDir = d.model:GetAttribute("ViewDir")
	if typeof(viewDir) == "Vector3" and viewDir.Magnitude > 0.01 then
		outward = Vector3.new(viewDir.X, 0, viewDir.Z).Unit
	else
		local shop = shopModel
		local platform = shop and shop:FindFirstChild("Platform") :: BasePart?
		local origin = if platform then platform.Position else focus - Vector3.new(0, 0, 10)
		outward = Vector3.new(focus.X - origin.X, 0, focus.Z - origin.Z)
		outward = if outward.Magnitude > 0.01 then outward.Unit else Vector3.new(0, 0, -1)
	end
	local eye = focus + outward * 8 + Vector3.new(0, 1.2, 0)
	local look = CFrame.lookAt(eye, focus)
	-- Offset the aim to the right so the item sits left of the panel.
	return CFrame.lookAt(eye, focus + look.RightVector * 2.8)
end

local function moveCamera(cf: CFrame, seconds: number)
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	if cameraTween then
		cameraTween:Cancel()
	end
	camera.CameraType = Enum.CameraType.Scriptable
	local tween = TweenService:Create(camera, TweenInfo.new(seconds, Enum.EasingStyle.Quint, Enum.EasingDirection.InOut), { CFrame = cf })
	cameraTween = tween
	tween:Play()
end

local function focusSelected(seconds: number)
	highlightDisplay(selectedId)
	if Settings.reducedMotion() then
		return
	end
	local pose = cameraPoseFor(selectedId)
	if pose then
		moveCamera(pose, seconds)
	end
end

local function restoreCamera(gen: number)
	local camera = Workspace.CurrentCamera
	if cameraTween then
		cameraTween:Cancel()
		cameraTween = nil
	end
	if not camera or not savedCameraType then
		return
	end
	local targetType = if savedCameraType == Enum.CameraType.Scriptable then Enum.CameraType.Custom else savedCameraType
	if camera.CameraType == Enum.CameraType.Scriptable and savedCameraCFrame then
		local tween = TweenService:Create(camera, TweenInfo.new(0.45, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), { CFrame = savedCameraCFrame })
		cameraTween = tween
		tween:Play()
		tween.Completed:Wait()
		if openGen ~= gen then
			return
		end
	end
	if openGen ~= gen then
		return
	end
	camera.CameraType = targetType
	savedCameraType = nil
	savedCameraCFrame = nil
	cameraTween = nil
end

-- ============================================================================
-- Open / close
-- ============================================================================

local function freeze(on: boolean)
	if on then
		ContextActionService:BindActionAtPriority(FREEZE_ACTION, function()
			return Enum.ContextActionResult.Sink
		end, false, Enum.ContextActionPriority.High.Value + 50,
			Enum.PlayerActions.CharacterForward,
			Enum.PlayerActions.CharacterBackward,
			Enum.PlayerActions.CharacterLeft,
			Enum.PlayerActions.CharacterRight,
			Enum.PlayerActions.CharacterJump)
	else
		ContextActionService:UnbindAction(FREEZE_ACTION)
	end
end

local close: () -> ()
local emittingOwnState = false

local function open()
	if isOpen or UIBus.IsFocused() then
		return
	end
	UIBus.CloseAllPanels:Fire()
	openGen += 1
	isOpen = true
	emittingOwnState = true
	UIBus.PanelStateChanged:Fire("Shop", true)
	emittingOwnState = false
	UIBus.SetFocus("CelestialShop", true)
	Audio.PlayUI("Open", 1.1)

	-- Default selection: equipped net, or the cheapest net you do not own yet.
	local profile = ClientState.GetProfile()
	category = "Net"
	selectedId = equippedId(profile, "Net")
	for _, item in CATEGORY_ITEMS.Net do
		if not isOwned(profile, item) then
			selectedId = item.Id
			break
		end
	end

	freeze(true)
	ContextActionService:BindAction(CLOSE_ACTION, function(_, state)
		if state == Enum.UserInputState.Begin then
			close()
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.KeyCode.Q, Enum.KeyCode.ButtonB)

	if cameraTween then
		cameraTween:Cancel()
		cameraTween = nil
	end
	local camera = Workspace.CurrentCamera
	if camera and not Settings.reducedMotion() and savedCameraType == nil then
		savedCameraType = camera.CameraType
		savedCameraCFrame = camera.CFrame
	end

	screenGui.Enabled = true
	rebuildRows(not Settings.reducedMotion())
	render()
	focusSelected(1.1)

	local reduced = Settings.reducedMotion()
	dim.BackgroundTransparency = 1
	UIUtil.tween(dim, Theme.Motion.Slow, { BackgroundTransparency = 0.25 })
	if reduced then
		panel.Position = UDim2.new(1, -24, 0.5, 0)
	else
		panel.Position = UDim2.new(1, PANEL_W + 40, 0.5, 0)
		UIUtil.tween(panel, TweenInfo.new(0.55, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), { Position = UDim2.new(1, -24, 0.5, 0) })
	end
end

close = function()
	if not isOpen then
		return
	end
	openGen += 1
	local closeGen = openGen
	isOpen = false
	confirmId = nil
	freeze(false)
	ContextActionService:UnbindAction(CLOSE_ACTION)
	Audio.PlayUI("Close")
	highlightDisplay(nil)

	local reduced = Settings.reducedMotion()
	UIUtil.tween(dim, Theme.Motion.Normal, { BackgroundTransparency = 1 })
	if not reduced then
		UIUtil.tween(panel, TweenInfo.new(0.35, Enum.EasingStyle.Quint, Enum.EasingDirection.In), { Position = UDim2.new(1, PANEL_W + 40, 0.5, 0) })
	end
	task.spawn(restoreCamera, closeGen)
	task.delay(if reduced then 0 else 0.36, function()
		if not isOpen then
			screenGui.Enabled = false
		end
	end)
	UIBus.SetFocus("CelestialShop", false)
	emittingOwnState = true
	UIBus.PanelStateChanged:Fire("Shop", false)
	emittingOwnState = false
end

-- ============================================================================
-- Actions
-- ============================================================================

local function burst(color: Color3)
	if Settings.reducedMotion() then
		return
	end
	for i = 1, 14 do
		local s = Widgets.sparkle(panel, 0, color, 20)
		s.Size = UDim2.fromOffset(18, 18)
		s.Position = UDim2.new(0.5, 0, 1, -50)
		local angle = (i / 14) * math.pi * 2
		local dist = math.random(90, 190)
		UIUtil.tween(s, TweenInfo.new(0.7, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
			Position = UDim2.new(0.5, math.cos(angle) * dist, 1, -50 + math.sin(angle) * dist * 0.6),
			Size = UDim2.fromOffset(4, 4),
			Rotation = math.random(-90, 90),
		})
		task.delay(0.72, function()
			s:Destroy()
		end)
	end
	-- Flash the selected pedestal in the world (using memorized base size to avoid drift)
	local d = displays[selectedId]
	local halo = d and d.halo
	if d and halo then
		if not d.haloBaseSize then
			d.haloBaseSize = halo.Size
		end
		local original = d.haloBaseSize :: Vector3
		halo.Transparency = 0
		halo.Size = original * Vector3.new(1, 1.8, 1.8)
		UIUtil.tween(halo, TweenInfo.new(0.8, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), { Size = original, Transparency = 0.05 })
	end
end

local function buy(item: Item)
	local profile = ClientState.GetProfile()
	if profile and profile.Stardust < item.Cost then
		UIBus.StardustDenied:Fire()
		Audio.PlayUI("Denied")
		Toast.show(string.format("Il te manque %s Stardust.", UIUtil.formatNumber(item.Cost - profile.Stardust)), "Warning")
		return
	end
	if confirmId ~= item.Id or os.clock() > confirmUntil then
		confirmId = item.Id
		confirmUntil = os.clock() + CONFIRM_SECONDS
		render()
		task.delay(CONFIRM_SECONDS + 0.05, function()
			if confirmId == item.Id and os.clock() > confirmUntil then
				confirmId = nil
				render()
			end
		end)
		return
	end
	confirmId = nil
	busy = true
	render()
	local response = Net.invoke("RequestBuyEquipment", { equipmentId = item.Id })
	busy = false
	if response.ok and response.data then
		Audio.PlayUI("Gain", 1.15)
		burst(GOLD)
		Toast.show(item.DisplayName .. (if response.data.autoEquipped then " acheté et équipé !" else " acheté !"), "Success")
	else
		Toast.fromError(response)
	end
	render()
end

local function equip(item: Item)
	busy = true
	render()
	local response = Net.invoke("RequestEquipItem", { category = item.Category, equipmentId = item.Id })
	busy = false
	if response.ok then
		Audio.PlayUI("Gain", 1.3)
		burst(HOLO)
		Toast.show(item.DisplayName .. " équipé.", "Success", 2)
	else
		Toast.fromError(response)
	end
	render()
end

UIUtil.bindButton(actionButton, function()
	if busy or actionButton:GetAttribute("Disabled") then
		return
	end
	local item = selectedItem()
	local s = statusOf(ClientState.GetProfile(), item)
	if s == "Buy" then
		buy(item)
	elseif s == "Owned" then
		equip(item)
	end
end)

UIUtil.bindButton(closeButton, close)

local function addTab(cat: Category, text: string, order: number)
	local button = Widgets.button({
		text = text,
		variant = "secondary",
		size = Vector2.new(150, 36),
		textSize = 16,
		layoutOrder = order,
		parent = tabsRow,
	})
	button.Name = cat
	tabButtons[cat] = button
	UIUtil.bindButton(button, function()
		if category == cat then
			return
		end
		category = cat
		local profile = ClientState.GetProfile()
		selectedId = equippedId(profile, cat)
		confirmId = nil
		rebuildRows(not Settings.reducedMotion())
		render()
	end)
end
addTab("Net", "Filets", 1)
addTab("Lantern", "Lanternes", 2)

-- ============================================================================
-- Render
-- ============================================================================

local lastFocused: string? = nil

render = function()
	for id, d in displays do
		local item = Config.EquipmentById[id]
		if item then
			refreshLabel(d, item)
		end
	end
	if not isOpen then
		return
	end
	renderBalance()
	renderTabs()
	renderRows()
	local item = selectedItem()
	if lastFocused ~= selectedId then
		local first = lastFocused == nil
		lastFocused = selectedId
		if not first then
			focusSelected(0.8)
		end
		-- Cross-fade the detail card
		if Settings.reducedMotion() then
			renderDetail(item)
		else
			detail.GroupTransparency = 0.6
			detail.Position = UDim2.fromOffset(40, DETAIL_Y)
			renderDetail(item)
			UIUtil.tween(detail, Theme.Motion.Normal, { GroupTransparency = 0, Position = UDim2.fromOffset(24, DETAIL_Y) })
		end
	else
		renderDetail(item)
	end
end

-- Reset the focus tracker every time the shop closes.
screenGui:GetPropertyChangedSignal("Enabled"):Connect(function()
	if not screenGui.Enabled then
		lastFocused = nil
	end
end)

-- ============================================================================
-- Wiring
-- ============================================================================

ProximityPromptService.PromptTriggered:Connect(function(prompt, who)
	if who ~= player or prompt.Name ~= PROMPT_NAME then
		return
	end
	local shop = prompt:FindFirstAncestor("CelestialShop")
	if shop and shop:IsA("Model") then
		shopModel = shop
	end
	if isOpen then
		close()
	else
		open()
	end
end)

ClientState.ProfileChanged:Connect(function()
	render()
end)

UIBus.PanelStateChanged:Connect(function(_otherName: UIBus.PanelName, panelOpen: boolean)
	if panelOpen and isOpen and not emittingOwnState then
		close()
	end
end)

UIBus.CloseAllPanels:Connect(function()
	if isOpen then
		close()
	end
end)

UIBus.TogglePanel:Connect(function(name: UIBus.PanelName)
	if isOpen and name == "Shop" then
		close()
	end
end)

-- Walked away / died / respawned
task.spawn(function()
	while true do
		task.wait(0.5)
		if isOpen then
			local character = player.Character
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
			local platform = shopModel and shopModel:FindFirstChild("Platform") :: BasePart?
			if not humanoid or humanoid.Health <= 0 or not root then
				close()
			elseif platform and (root.Position - platform.Position).Magnitude > MAX_DISTANCE_FROM_SHOP then
				close()
			end
		end
	end
end)

-- Shimmer sweep on the action button while open
task.spawn(function()
	while true do
		if isOpen and not Settings.reducedMotion() then
			shimmer.Offset = Vector2.new(-1, 0)
			local tween = TweenService:Create(shimmer, TweenInfo.new(1.1, Enum.EasingStyle.Sine), { Offset = Vector2.new(1, 0) })
			tween:Play()
			task.wait(2.6)
		else
			task.wait(0.5)
		end
	end
end)

player.CharacterAdded:Connect(function()
	if isOpen then
		close()
	end
end)
