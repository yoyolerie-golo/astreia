--!strict
--[[
	ASTREIA - L'Atelier / Equipment shop (Phase 5)
	Opened by the HUD "Atelier" button or the B key (UIBus "Shop").

	Two tabs (Filets / Lanternes), one card per tier with its stats and the
	difference against what is currently equipped in that slot. Card button:
	  - green price  -> RequestBuyEquipment (2 clicks to confirm; auto-equips)
	  - "Équiper"    -> RequestEquipItem
	  - "Équipé"     -> nothing
	Footer shows the combined loadout (Config.GetCombinedEquipmentStats).
	Server validates ownership, cost and cooldowns.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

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

local CARD = Vector2.new(200, 330)
local CONFIRM_SECONDS = 3
local GREEN = Color3.fromRGB(70, 158, 112)
local TIER_NAMES = { "I", "II", "III", "IV", "V" }

ClientState.Start()

local panel = Panel.new({
	name = "Shop",
	title = "L'Atelier",
	subtitle = "Filets et lanternes pour veilleurs d'étoiles.",
	size = Vector2.new(920, 580),
	accent = Color3.fromRGB(255, 190, 120),
})
local body = panel.body

type Category = "Net" | "Lantern" | "Robux"
local category: Category = "Net"
local busy = false
local confirmId: string? = nil
local confirmUntil = 0
local render: () -> ()

-- ============================================================================
-- Tabs + balance
-- ============================================================================

local tabs: Frame = create("Frame", {
	Name = "Tabs",
	BackgroundTransparency = 1,
	Size = UDim2.new(1, 0, 0, 40),
	ZIndex = 4,
	Parent = body,
}, {
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

local tabButtons: { [string]: TextButton } = {}
local function addTab(key: Category, text: string, order: number)
	local button = Widgets.button({
		text = text,
		size = Vector2.new(if key == "Robux" then 170 else 150, 36),
		textSize = 16,
		layoutOrder = order,
		parent = tabs,
	})
	tabButtons[key] = button
	UIUtil.bindButton(button, function()
		if category ~= key then
			category = key
			confirmId = nil
			render()
		end
	end)
end
addTab("Net", "Filets", 1)
addTab("Lantern", "Lanternes", 2)
addTab("Robux", "Boutique Robux", 3)

local balanceRow: Frame = create("Frame", {
	Name = "Balance",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, 0, 0, 6),
	Size = UDim2.fromOffset(260, 28),
	ZIndex = 4,
	Parent = body,
}, {
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Right,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

-- ============================================================================
-- Cards area + footer
-- ============================================================================

local cardsRow: Frame = create("Frame", {
	Name = "Cards",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(0, 52),
	Size = UDim2.new(1, 0, 0, CARD.Y),
	ZIndex = 4,
	Parent = body,
}, {
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		Padding = UDim.new(0, 14),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

local footer: Frame = create("Frame", {
	Name = "Loadout",
	BackgroundColor3 = Colors.Shadow,
	BackgroundTransparency = 0.6,
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.fromScale(0, 1),
	Size = UDim2.new(1, 0, 0, 52),
	ZIndex = 4,
	Parent = body,
}, { UIUtil.corner(UDim.new(0, 12)) })
local footerLabel: TextLabel = UIUtil.label({
	RichText = true,
	Text = "",
	TextSize = 15,
	TextColor3 = Colors.InkSoft,
	TextXAlignment = Enum.TextXAlignment.Center,
	Size = UDim2.fromScale(1, 1),
	ZIndex = 5,
	Parent = footer,
})

-- ============================================================================
-- Helpers
-- ============================================================================

local function pct(value: number): string
	return string.format("%d %%", math.floor(value * 100 + 0.5))
end

local function mult(value: number): string
	return (string.format("x%.2f", value):gsub("%.?0+$", ""):gsub("%.", ","))
end

local function isOwned(profile: Types.PlayerProfile?, item: Types.EquipmentConfig): boolean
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

-- Drawn icons ---------------------------------------------------------------

local function drawNet(parent: Instance, color: Color3, z: number)
	local holder: Frame = create("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(84, 84),
		ZIndex = z,
		Parent = parent,
	})
	-- Long wooden handle running down-left from the hoop rim
	create("Frame", {
		BackgroundColor3 = Color3.fromRGB(176, 132, 92),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(18, 47),
		Size = UDim2.fromOffset(66, 5),
		Rotation = 112.6,
		ZIndex = z,
		Parent = holder,
	}, { UIUtil.corner(UDim.new(1, 0)) })
	-- Net bag sagging under the hoop: a capsule whose top half (above the rim line) is faded out
	local belowRim = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.31, 1),
		NumberSequenceKeypoint.new(0.32, 0),
		NumberSequenceKeypoint.new(1, 0),
	})
	create("Frame", {
		BackgroundColor3 = color,
		BackgroundTransparency = 0.72,
		Position = UDim2.fromOffset(29, -10),
		Size = UDim2.fromOffset(50, 80),
		ZIndex = z,
		Parent = holder,
	}, {
		UIUtil.corner(UDim.new(1, 0)),
		create("UIGradient", { Rotation = 90, Transparency = belowRim }),
		create("UIStroke", { Color = color, Thickness = 2, Transparency = 0.15 }, {
			create("UIGradient", { Rotation = 90, Transparency = belowRim }),
		}),
	})
	-- Mesh: strands down the bag and rings around it
	for _, strand in { { 54, 50 }, { 41, 46 }, { 67, 46 } } do
		create("Frame", {
			BackgroundColor3 = color,
			BackgroundTransparency = 0.5,
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromOffset(strand[1], 18),
			Size = UDim2.fromOffset(2, strand[2]),
			ZIndex = z + 1,
			Parent = holder,
		})
	end
	for _, ring in { { 34, 46 }, { 53, 38 } } do
		create("Frame", {
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(54, ring[1]),
			Size = UDim2.fromOffset(ring[2], 10),
			ZIndex = z + 1,
			Parent = holder,
		}, { UIUtil.corner(UDim.new(1, 0)), create("UIStroke", { Color = color, Thickness = 1.5, Transparency = 0.45 }) })
	end
	-- Hoop seen from slightly above, so it reads as a rim and not as a lens
	create("Frame", {
		BackgroundColor3 = color,
		BackgroundTransparency = 0.85,
		Position = UDim2.fromOffset(29, 7),
		Size = UDim2.fromOffset(50, 16),
		ZIndex = z + 2,
		Parent = holder,
	}, { UIUtil.corner(UDim.new(1, 0)), create("UIStroke", { Color = color, Thickness = 3.5 }) })
end

local function drawLantern(parent: Instance, color: Color3, z: number)
	local holder: Frame = create("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(60, 84),
		ZIndex = z,
		Parent = parent,
	})
	-- Ring on top
	create("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.fromOffset(20, 16),
		ZIndex = z,
		Parent = holder,
	}, { UIUtil.corner(UDim.new(1, 0)), create("UIStroke", { Color = Colors.InkSoft, Thickness = 3 }) })
	-- Cap
	create("Frame", {
		BackgroundColor3 = Color3.fromRGB(120, 90, 70),
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 14),
		Size = UDim2.fromOffset(44, 10),
		ZIndex = z + 1,
		Parent = holder,
	}, { UIUtil.corner(UDim.new(0, 4)) })
	-- Glass body with a glow
	create("Frame", {
		BackgroundColor3 = color,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 24),
		Size = UDim2.fromOffset(40, 48),
		ZIndex = z,
		Parent = holder,
	}, {
		UIUtil.corner(UDim.new(0, 10)),
		create("UIGradient", {
			Color = ColorSequence.new(Color3.new(1, 1, 1), color),
			Transparency = NumberSequence.new(0, 0.25),
			Rotation = 90,
		}),
		create("UIStroke", { Color = Color3.fromRGB(120, 90, 70), Thickness = 3 }),
	})
	-- Base
	create("Frame", {
		BackgroundColor3 = Color3.fromRGB(120, 90, 70),
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 72),
		Size = UDim2.fromOffset(48, 9),
		ZIndex = z + 1,
		Parent = holder,
	}, { UIUtil.corner(UDim.new(0, 4)) })
end

-- ============================================================================
-- Actions
-- ============================================================================

local function buy(item: Types.EquipmentConfig)
	local profile = ClientState.GetProfile()
	if profile and profile.Stardust < item.Cost then
		UIBus.StardustDenied:Fire()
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
	local response = Net.invoke("RequestBuyEquipment", { equipmentId = item.Id })
	busy = false
	if response.ok and response.data then
		Audio.PlayUI("Gain", 1.15)
		Toast.show(
			item.DisplayName .. (if response.data.autoEquipped then " acheté et équipé !" else " acheté !"),
			"Success"
		)
	else
		Toast.fromError(response)
	end
	render()
end

local function equip(item: Types.EquipmentConfig)
	busy = true
	local response = Net.invoke("RequestEquipItem", { category = item.Category, equipmentId = item.Id })
	busy = false
	if response.ok then
		Audio.PlayUI("Gain", 1.3)
		Toast.show(item.DisplayName .. " équipé.", "Success", 2)
	else
		Toast.fromError(response)
	end
	render()
end

-- ============================================================================
-- Cards
-- ============================================================================

local function statLine(parent: Instance, order: number, name: string, value: string, delta: string?, deltaGood: boolean?)
	local row: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 15),
		LayoutOrder = order,
		ZIndex = 6,
		Parent = parent,
	})
	UIUtil.label({
		Text = name,
		TextSize = 13,
		TextColor3 = Colors.InkMuted,
		Size = UDim2.new(0.5, 0, 1, 0),
		ZIndex = 6,
		Parent = row,
	})
	-- Delta vs the equipped item: small, coloured and in brackets so it never reads as a second value.
	UIUtil.label({
		RichText = true,
		Text = value .. (if delta
			then string.format(
				' <font size="11" color="%s">(%s)</font>',
				if deltaGood then "#8CE6AA" else "#FF788C",
				delta
			)
			else ""),
		FontFace = Theme.Fonts.BodyBold,
		TextSize = 13,
		TextColor3 = Colors.Ink,
		TextXAlignment = Enum.TextXAlignment.Right,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.new(0.5, 0, 1, 0),
		ZIndex = 6,
		Parent = row,
	})
end

local function signed(value: number, formatter: (number) -> string): (string?, boolean)
	if math.abs(value) < 1e-6 then
		return nil, true
	end
	return (if value > 0 then "+" else "-") .. formatter(math.abs(value)), value > 0
end

local function makeCard(item: Types.EquipmentConfig, current: Types.EquipmentConfig, profile: Types.PlayerProfile?)
	local owned = isOwned(profile, item)
	local equipped = equippedId(profile, item.Category :: any) == item.Id
	local affordable = profile ~= nil and profile.Stardust >= item.Cost

	local card: Frame = create("Frame", {
		Name = item.Id,
		BackgroundColor3 = Colors.PanelTop,
		BackgroundTransparency = 0.25,
		Size = UDim2.fromOffset(CARD.X, CARD.Y),
		LayoutOrder = item.Tier,
		ZIndex = 5,
		Parent = cardsRow,
	}, {
		UIUtil.corner(UDim.new(0, 14)),
		create("UIStroke", {
			Color = if equipped then Colors.Stardust else item.Color,
			Thickness = Theme.STROKE,
			Transparency = if equipped then 0 else 0.5,
		}),
		create("UIGradient", {
			Color = ColorSequence.new(item.Color:Lerp(Color3.fromRGB(52, 40, 92), 0.75), Color3.fromRGB(24, 18, 44)),
			Rotation = 90,
		}),
	})

	-- Tier chip
	local tierChip = Widgets.chip(card, "Rang " .. (TIER_NAMES[item.Tier] or tostring(item.Tier)), item.Color, 0, 7)
	tierChip.Position = UDim2.fromOffset(10, 10)

	-- Icon
	local iconBox: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 34),
		Size = UDim2.new(1, 0, 0, 92),
		ZIndex = 6,
		Parent = card,
	})
	if item.Category == "Net" then
		drawNet(iconBox, item.Color, 6)
	else
		drawLantern(iconBox, item.Color, 6)
	end

	UIUtil.label({
		Text = item.DisplayName,
		FontFace = Theme.Fonts.Title,
		TextSize = 17,
		TextColor3 = Colors.Ink,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(8, 128),
		Size = UDim2.new(1, -16, 0, 40),
		ZIndex = 6,
		Parent = card,
	})

	local stats: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(14, 168),
		Size = UDim2.new(1, -28, 0, 104),
		ZIndex = 6,
		Parent = card,
	}, { create("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder }) })

	-- Only show the difference when it adds information: not on the equipped card, and not when the
	-- equipped stat is neutral (then the difference would just repeat the value).
	local function delta(value: number, currentValue: number, neutral: number, formatter: (number) -> string): (string?, boolean)
		if equipped or math.abs(currentValue - neutral) < 1e-6 then
			return nil, true
		end
		return signed(value - currentValue, formatter)
	end
	local function decimal(v: number): string
		return (string.format("%.2f", v):gsub("%.", ","))
	end
	local function whole(v: number): string
		return tostring(math.floor(v))
	end
	statLine(stats, 1, "Capture", "+" .. pct(item.CatchBonus), delta(item.CatchBonus, current.CatchBonus, 0, pct))
	statLine(stats, 2, "Chance", mult(item.LuckMultiplier), delta(item.LuckMultiplier, current.LuckMultiplier, 1, decimal))
	statLine(stats, 3, "Mutations", "+" .. pct(item.MutationBonus), delta(item.MutationBonus, current.MutationBonus, 0, pct))
	statLine(stats, 4, "Portée", "+" .. item.RangeBonus .. " studs", delta(item.RangeBonus, current.RangeBonus, 0, whole))
	-- V2 minigame stats
	local anyItem = item :: any
	local anyCurrent = current :: any
	if anyItem.TimingZoneBonus ~= nil then
		statLine(stats, 5, "Zone", "+" .. pct(anyItem.TimingZoneBonus), delta(anyItem.TimingZoneBonus, anyCurrent.TimingZoneBonus or 0, 0, pct))
	end
	if anyItem.CatchSpeedMultiplier ~= nil then
		statLine(stats, 6, "Vitesse", mult(anyItem.CatchSpeedMultiplier), delta(anyItem.CatchSpeedMultiplier, anyCurrent.CatchSpeedMultiplier or 1, 1, decimal))
	end

	-- Action button
	local button: TextButton
	if equipped then
		button = Widgets.button({
			text = "Équipé",
			color = Color3.fromRGB(150, 110, 40),
			size = Vector2.new(CARD.X - 28, 40),
			position = UDim2.new(0, 14, 1, -52),
			textSize = 16,
			parent = card,
			z = 7,
		})
		Widgets.setEnabled(button, false)
	elseif owned then
		button = Widgets.button({
			text = "Équiper",
			color = Colors.PanelHover,
			size = Vector2.new(CARD.X - 28, 40),
			position = UDim2.new(0, 14, 1, -52),
			textSize = 16,
			parent = card,
			z = 7,
		})
		UIUtil.bindButton(button, function()
			if not busy then
				equip(item)
			end
		end)
	else
		local confirming = confirmId == item.Id and os.clock() <= confirmUntil
		button = Widgets.button({
			text = "",
			color = if confirming then Color3.fromRGB(196, 140, 50) else GREEN,
			size = Vector2.new(CARD.X - 28, 40),
			position = UDim2.new(0, 14, 1, -52),
			parent = card,
			z = 7,
		})
		if confirming then
			button.Text = "Confirmer l'achat ?"
			button.TextSize = 15
		else
			local priceRow: Frame = create("Frame", {
				BackgroundTransparency = 1,
				Size = UDim2.fromScale(1, 1),
				ZIndex = 8,
				Parent = button,
			}, {
				create("UIListLayout", {
					FillDirection = Enum.FillDirection.Horizontal,
					HorizontalAlignment = Enum.HorizontalAlignment.Center,
					VerticalAlignment = Enum.VerticalAlignment.Center,
					SortOrder = Enum.SortOrder.LayoutOrder,
				}),
			})
			Widgets.stardustTag(priceRow, item.Cost, 18, 8)
		end
		if not affordable then
			button.BackgroundTransparency = 0.45
		end
		UIUtil.bindButton(button, function()
			if not busy then
				buy(item)
			end
		end)
	end

	-- Tooltip-ish description on hover: replace the stats with the lore text.
	local description: TextLabel = UIUtil.label({
		Text = item.Description,
		TextSize = 13,
		TextColor3 = Colors.InkSoft,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextYAlignment = Enum.TextYAlignment.Top,
		Position = UDim2.fromOffset(14, 172),
		Size = UDim2.new(1, -28, 0, 84),
		Visible = false,
		ZIndex = 6,
		Parent = card,
	})
	local hover: TextButton = create("TextButton", {
		BackgroundTransparency = 1,
		Text = "",
		Size = UDim2.new(1, 0, 0, 126),
		Position = UDim2.fromOffset(0, 34),
		ZIndex = 9,
		Parent = card,
	})
	hover.MouseEnter:Connect(function()
		description.Visible = true
		stats.Visible = false
	end)
	hover.MouseLeave:Connect(function()
		description.Visible = false
		stats.Visible = true
	end)
	hover.Activated:Connect(function()
		description.Visible = not description.Visible
		stats.Visible = not description.Visible
	end)
end

-- ============================================================================
-- V2: Robux shop (Gamepasses + Developer Products)
-- ============================================================================

local ROBUX_GREEN = Color3.fromRGB(0, 168, 100)

local robuxView: ScrollingFrame = create("ScrollingFrame", {
	Name = "Robux",
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Position = UDim2.fromOffset(0, 52),
	Size = UDim2.new(1, 0, 1, -116),
	CanvasSize = UDim2.fromOffset(0, 0),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
	ScrollBarThickness = 5,
	ScrollBarImageColor3 = Colors.Stroke,
	Visible = false,
	ZIndex = 4,
	Parent = body,
}, {
	UIUtil.padding(4),
	create("UIGridLayout", {
		CellSize = UDim2.fromOffset(200, 172),
		CellPadding = UDim2.fromOffset(12, 12),
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

local purchasing = false

local function promptPurchase(kind: string, key: string)
	if purchasing then
		return
	end
	purchasing = true
	local response = Net.invoke("RequestPromptPurchase", { kind = kind, key = key })
	purchasing = false
	if not response.ok then
		Toast.fromError(response)
	end
end

local function robuxCard(order: number, kind: string, key: string, name: string, description: string, price: number, owned: boolean, note: string?, accent: Color3)
	local card: Frame = create("Frame", {
		Name = key,
		BackgroundColor3 = Colors.PanelTop,
		BackgroundTransparency = 0.25,
		LayoutOrder = order,
		ZIndex = 5,
		Parent = robuxView,
	}, {
		UIUtil.corner(UDim.new(0, 14)),
		UIUtil.stroke(if owned then Colors.Stardust else accent, if owned then 0 else 0.5),
		create("UIGradient", {
			Color = ColorSequence.new(accent:Lerp(Color3.fromRGB(52, 40, 92), 0.7), Color3.fromRGB(24, 18, 44)),
			Rotation = 90,
		}),
	})
	Widgets.chip(card, if kind == "Gamepass" then "Gamepass" else "Produit", accent, 0, 7).Position = UDim2.fromOffset(10, 8)
	UIUtil.label({
		Text = name,
		FontFace = Theme.Fonts.Title,
		TextSize = 16,
		TextColor3 = Colors.Ink,
		TextWrapped = true,
		Position = UDim2.fromOffset(10, 34),
		Size = UDim2.new(1, -20, 0, 22),
		ZIndex = 6,
		Parent = card,
	})
	UIUtil.label({
		Text = description,
		TextSize = 12,
		TextColor3 = Colors.InkSoft,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		Position = UDim2.fromOffset(10, 58),
		Size = UDim2.new(1, -20, 0, 48),
		ZIndex = 6,
		Parent = card,
	})
	if note then
		UIUtil.label({
			Text = note,
			TextSize = 11,
			TextColor3 = Colors.Luck,
			Position = UDim2.fromOffset(10, 106),
			Size = UDim2.new(1, -20, 0, 14),
			ZIndex = 6,
			Parent = card,
		})
	end
	local button = Widgets.button({
		text = if owned then "Possédé" else ("R$ " .. tostring(price)),
		color = if owned then Color3.fromRGB(150, 110, 40) else ROBUX_GREEN,
		size = Vector2.new(176, 36),
		anchor = Vector2.new(0.5, 1),
		position = UDim2.new(0.5, 0, 1, -10),
		textSize = 16,
		parent = card,
		z = 7,
	})
	Widgets.setEnabled(button, not owned)
	if not owned then
		UIUtil.bindButton(button, function()
			promptPurchase(kind, key)
		end)
	end
end

local GAMEPASS_ACCENT = Color3.fromRGB(255, 200, 110)
local PRODUCT_ACCENT = Color3.fromRGB(150, 196, 255)

local function renderRobux()
	for _, child in robuxView:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	local state = ClientState.GetMonetization() or {}
	local owned = state.OwnedGamepasses or {}
	local order = 0
	for _, pass in (Config :: any).Gamepasses or {} do
		order += 1
		local perk = if pass.LuckMultiplier then ("Chance x" .. (string.format("%.2f", pass.LuckMultiplier):gsub("%.?0+$", ""):gsub("%.", ",")))
			elseif pass.ExtraInventorySlots then ("+" .. pass.ExtraInventorySlots .. " places")
			elseif pass.UnlocksAutoRoll then "Débloque l'Auto-Roll"
			else nil
		robuxCard(order, "Gamepass", pass.Key, pass.DisplayName, pass.Description, pass.PriceRobux, owned[pass.Key] == true, perk, GAMEPASS_ACCENT)
	end
	local queue = state.QueuedWeatherCount or 0
	local maxQueue = ((Config :: any).Social and (Config :: any).Social.MaxQueuedWeatherEvents) or 5
	for _, product in (Config :: any).DevProducts or {} do
		order += 1
		local note = if product.TriggerWeatherId then string.format("File météo : %d / %d", queue, maxQueue)
			elseif product.GrantStardust then ("+" .. UIUtil.formatNumber(product.GrantStardust) .. " Stardust")
			else nil
		local accent = PRODUCT_ACCENT
		if product.TriggerWeatherId then
			local weather = Config.WeathersById[product.TriggerWeatherId]
			if weather then
				accent = weather.AtmosphereColor:Lerp(Color3.new(1, 1, 1), 0.35)
			end
		end
		robuxCard(order, "Product", product.Key, product.DisplayName, product.Description, product.PriceRobux, false, note, accent)
	end
end

local function luckSummary(): string
	local state = ClientState.GetMonetization() or {}
	local player = game:GetService("Players").LocalPlayer
	local friends = state.FriendCountOnServer or player:GetAttribute("FriendCountOnServer") or 0
	local friendMult = state.FriendLuckMultiplier or player:GetAttribute("FriendLuckMultiplier") or 1
	local passMult = state.GamepassLuckMultiplier or 1
	local text = string.format(
		'Chance Gamepasses <b>%s</b>   ·   Bonus d\'amis <b>%s</b> (%d ami%s)',
		mult(passMult),
		mult(friendMult),
		friends,
		if friends > 1 then "s" else ""
	)
	if player:GetAttribute("CampfireBuffActive") == true then
		text ..= string.format("   ·   Feu de camp <b>%s</b>", mult(player:GetAttribute("CampfireLuckMultiplier") or 1))
	end
	return text
end

-- ============================================================================
-- Render
-- ============================================================================

render = function()
	if not panel:IsOpen() then
		return
	end
	local profile = ClientState.GetProfile()

	for key, button in tabButtons do
		button.BackgroundColor3 = if key == category then Color3.fromRGB(150, 110, 40) else Colors.PanelHover
	end

	for _, child in balanceRow:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	Widgets.stardustTag(balanceRow, if profile then profile.Stardust else 0, 20, 5)

	for _, child in cardsRow:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	robuxView.Visible = category == "Robux"
	cardsRow.Visible = category ~= "Robux"
	if category == "Robux" then
		renderRobux()
		footerLabel.Text = luckSummary()
		return
	end
	local list = if category == "Net" then Config.Nets else Config.Lanterns
	local current = Config.EquipmentById[equippedId(profile, category) :: any] or list[1]
	for _, item in list do
		makeCard(item, current, profile)
	end

	local stats = Config.GetCombinedEquipmentStats(
		equippedId(profile, "Net") :: any,
		equippedId(profile, "Lantern") :: any
	)
	footerLabel.Text = string.format(
		'Ton équipement :  Capture <b>+%s</b>   ·   Chance <b>%s</b>   ·   Mutations <b>+%s</b>   ·   Portée <b>%d studs</b>',
		pct(stats.CatchBonus),
		mult(stats.LuckMultiplier),
		pct(stats.MutationBonus),
		stats.CatchRange
	)
end

ClientState.ProfileChanged:Connect(function()
	render()
end)
ClientState.MonetizationChanged:Connect(function()
	render()
end)
panel.Opened:Connect(render)
