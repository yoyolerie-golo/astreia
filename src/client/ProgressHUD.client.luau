--!strict
--[[
	ASTREIA - Progression HUD (Top-Left Compact Zone)
	  - Row 2 (Y = 72): Compact collapsible Quests pill (122x34, "Quêtes 2/3") with
	    fine gold progress bar + optional inline mini-drawer for daily quest progress
	  - Row 3 (Y = 112): Single horizontal row of compact buff mini-badges (Height = 26 px)
	    for Série parfaite, Comète, Feu de camp, Amis, Chance x2, VIP, and temporary Boosts,
	    with one shared hover/tap tooltip
	  - Compass markers for Sanctuary boards (Quest & Leaderboard)
	  - Respects Focus mode & Modal Respiration (UIBus.ModalOpenChanged)
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Modules = script.Parent:WaitForChild("Modules")
local ClientState = require(Modules:WaitForChild("ClientState"))
local Theme = require(Modules:WaitForChild("Theme"))
local UIUtil = require(Modules:WaitForChild("UIUtil"))
local UIBus = require(Modules:WaitForChild("UIBus"))
local Audio = require(Modules:WaitForChild("Audio"))
local Toast = require(Modules:WaitForChild("Toast"))
local Icons = require(Modules:WaitForChild("Icons"))

local create = UIUtil.create
local Colors = Theme.Colors
local D = Theme.DS.Colors
local DSF = Theme.DS.Fonts

local NIGHT_BG = Color3.fromHex("#0D152B")
local GOLD_BORDER = Color3.fromHex("#E6C27A")
local IVORY_TEXT = Color3.fromHex("#F5F0E6")

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui")
local hud = playerGui:WaitForChild("AstreiaHUD")
local canvas = hud:WaitForChild("Canvas") :: Frame
local compassTrack = canvas:WaitForChild("Compass"):WaitForChild("Face"):WaitForChild("Track") :: Frame

ClientState.Start()

local ROW2_Y = Theme.EDGE_MARGIN + 48 + 8 -- 72 (directly under 188x48 Stardust block)
local QUEST_W = 122
local QUEST_H = 34
local BUFF_ROW_BASE_Y = ROW2_Y + QUEST_H + 6 -- 112
local BUFF_H = 26

local focusActive = UIBus.IsFocused()
local modalOpen = false
local drawerExpanded = false
local hasQuestData = false

-- ============================================================================
-- 1. Compact Collapsible Quests Pill (122x34) + Mini-Drawer
-- ============================================================================

local trackerButton: TextButton = create("TextButton", {
	Name = "QuestTracker",
	BackgroundColor3 = NIGHT_BG,
	BackgroundTransparency = 0.16,
	Text = "",
	AutoButtonColor = false,
	Position = UDim2.fromOffset(Theme.EDGE_MARGIN, ROW2_Y),
	Size = UDim2.fromOffset(QUEST_W, QUEST_H),
	Visible = false,
	ZIndex = 6,
	Parent = canvas,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 8) }),
})

local trackerStroke: UIStroke = create("UIStroke", {
	Name = "OuterStroke",
	Color = GOLD_BORDER,
	Thickness = 1.5,
	Transparency = 0.16,
	ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	Parent = trackerButton,
})

Icons.new(trackerButton, "Quests", {
	Name = "QuestIcon",
	AnchorPoint = Vector2.new(0, 0.5),
	Position = UDim2.new(0, 7, 0.5, -1),
	Size = UDim2.fromOffset(18, 18),
	ZIndex = 7,
})

local trackerTitle: TextLabel = UIUtil.label({
	Name = "QuestLabel",
	Text = "Quêtes",
	FontFace = DSF.BodyBold,
	TextSize = 11,
	TextColor3 = IVORY_TEXT,
	Position = UDim2.fromOffset(28, 4),
	Size = UDim2.fromOffset(44, 18),
	ZIndex = 7,
	Parent = trackerButton,
})

local trackerCount: TextLabel = UIUtil.label({
	Name = "QuestCount",
	Text = "0/3",
	FontFace = DSF.BodyBold,
	TextSize = 11,
	TextColor3 = D.GoldBright,
	TextXAlignment = Enum.TextXAlignment.Right,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -22, 0, 4),
	Size = UDim2.fromOffset(30, 18),
	ZIndex = 7,
	Parent = trackerButton,
})

-- Collapse/expand chevron on the right edge
local chevronBtn: TextButton = create("TextButton", {
	Name = "CollapseToggle",
	BackgroundTransparency = 1,
	AutoButtonColor = false,
	AnchorPoint = Vector2.new(1, 0.5),
	Position = UDim2.new(1, -2, 0.5, -1),
	Size = UDim2.fromOffset(20, 24),
	FontFace = DSF.BodyBold,
	Text = "v",
	TextColor3 = GOLD_BORDER,
	TextSize = 10,
	ZIndex = 9,
	Parent = trackerButton,
})

-- Fine gold progress bar along the bottom edge
local progressTrack: Frame = create("Frame", {
	Name = "ProgressTrack",
	BackgroundColor3 = Color3.fromRGB(22, 32, 62),
	BackgroundTransparency = 0.25,
	AnchorPoint = Vector2.new(0.5, 1),
	Position = UDim2.new(0.5, 0, 1, -4),
	Size = UDim2.new(1, -14, 0, 3),
	ClipsDescendants = true,
	ZIndex = 7,
	Parent = trackerButton,
}, { create("UICorner", { CornerRadius = UDim.new(1, 0) }) })

local progressFill: Frame = create("Frame", {
	Name = "ProgressFill",
	BackgroundColor3 = Color3.new(1, 1, 1),
	Size = UDim2.fromScale(0, 1),
	ZIndex = 8,
	Parent = progressTrack,
}, {
	create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	create("UIGradient", {
		Color = ColorSequence.new(GOLD_BORDER, D.GoldBright),
		Rotation = 0,
	}),
})

local claimDot: Frame = create("Frame", {
	Name = "ClaimDot",
	BackgroundColor3 = D.GoldBright,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.new(1, -2, 0, 2),
	Size = UDim2.fromOffset(10, 10),
	Visible = false,
	ZIndex = 10,
	Parent = trackerButton,
}, {
	create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	create("UIStroke", { Color = NIGHT_BG, Thickness = 1.5 }),
})

-- Optional collapsible mini-drawer showing individual quest progress
local questDrawer: Frame = create("Frame", {
	Name = "QuestMiniDrawer",
	BackgroundColor3 = NIGHT_BG,
	BackgroundTransparency = 0.12,
	Position = UDim2.fromOffset(Theme.EDGE_MARGIN, ROW2_Y + QUEST_H + 5),
	Size = UDim2.fromOffset(228, 0),
	AutomaticSize = Enum.AutomaticSize.Y,
	Visible = false,
	ZIndex = 15,
	Parent = canvas,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 8) }),
	create("UIStroke", {
		Color = GOLD_BORDER,
		Thickness = 1.2,
		Transparency = 0.25,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
	create("UIPadding", {
		PaddingLeft = UDim.new(0, 10),
		PaddingRight = UDim.new(0, 10),
		PaddingTop = UDim.new(0, 7),
		PaddingBottom = UDim.new(0, 7),
	}),
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Vertical,
		Padding = UDim.new(0, 5),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

-- ============================================================================
-- 2. Single Horizontal Row of Mini-Buff Badges (Height = 26 px) + Hover Tooltip
-- ============================================================================

local buffBar: Frame = create("Frame", {
	Name = "BuffBar",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(Theme.EDGE_MARGIN, BUFF_ROW_BASE_Y),
	Size = UDim2.fromOffset(420, BUFF_H),
	ZIndex = 6,
	Parent = canvas,
}, {
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		HorizontalAlignment = Enum.HorizontalAlignment.Left,
		Wraps = false,
		Padding = UDim.new(0, 5),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

-- Shared floating tooltip for mini-buff badges
local buffTooltip: Frame = create("Frame", {
	Name = "BuffTooltip",
	BackgroundColor3 = NIGHT_BG,
	BackgroundTransparency = 0.08,
	Position = UDim2.fromOffset(Theme.EDGE_MARGIN, BUFF_ROW_BASE_Y + BUFF_H + 6),
	Size = UDim2.fromOffset(230, 0),
	AutomaticSize = Enum.AutomaticSize.Y,
	Visible = false,
	ZIndex = 30,
	Parent = canvas,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 8) }),
	create("UIStroke", {
		Color = GOLD_BORDER,
		Thickness = 1.5,
		Transparency = 0.18,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
	create("UIPadding", {
		PaddingLeft = UDim.new(0, 10),
		PaddingRight = UDim.new(0, 10),
		PaddingTop = UDim.new(0, 7),
		PaddingBottom = UDim.new(0, 7),
	}),
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Vertical,
		Padding = UDim.new(0, 2),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

local buffTipTitle: TextLabel = create("TextLabel", {
	Name = "TipTitle",
	BackgroundTransparency = 1,
	Size = UDim2.new(1, 0, 0, 15),
	FontFace = DSF.BodyBold,
	Text = "",
	TextColor3 = D.GoldBright,
	TextSize = 12,
	TextXAlignment = Enum.TextXAlignment.Left,
	LayoutOrder = 1,
	ZIndex = 31,
	Parent = buffTooltip,
})

local buffTipBody: TextLabel = create("TextLabel", {
	Name = "TipBody",
	BackgroundTransparency = 1,
	Size = UDim2.new(1, 0, 0, 0),
	AutomaticSize = Enum.AutomaticSize.Y,
	FontFace = DSF.Body,
	Text = "",
	TextColor3 = IVORY_TEXT,
	TextSize = 11,
	TextWrapped = true,
	TextXAlignment = Enum.TextXAlignment.Left,
	LayoutOrder = 2,
	ZIndex = 31,
	Parent = buffTooltip,
})

type BuffBadgeEntry = {
	id: string,
	button: TextButton,
	valueLabel: TextLabel,
	getTooltip: () -> (string, string),
}

local buffEntries: { BuffBadgeEntry } = {}
local hoveredBuffId: string? = nil

local function updateBuffRowPosition()
	local extraY = 0
	if questDrawer.Visible then
		local drawerH = math.max(questDrawer.AbsoluteSize.Y, 0)
		local uiScale = canvas:FindFirstChildOfClass("UIScale")
		local scale = if uiScale and uiScale.Scale > 0.01 then uiScale.Scale else 1
		extraY = math.round(drawerH / scale) + 8
	end
	local rowY = BUFF_ROW_BASE_Y + extraY
	buffBar.Position = UDim2.fromOffset(Theme.EDGE_MARGIN, rowY)
	buffTooltip.Position = UDim2.fromOffset(Theme.EDGE_MARGIN, rowY + BUFF_H + 6)
end

questDrawer:GetPropertyChangedSignal("AbsoluteSize"):Connect(updateBuffRowPosition)

local function refreshTooltip()
	if not hoveredBuffId or focusActive or modalOpen then
		buffTooltip.Visible = false
		return
	end
	for _, entry in ipairs(buffEntries) do
		if entry.id == hoveredBuffId and entry.button.Parent then
			local title, body = entry.getTooltip()
			buffTipTitle.Text = title
			buffTipBody.Text = body
			buffTooltip.Visible = true
			return
		end
	end
	hoveredBuffId = nil
	buffTooltip.Visible = false
end

local function makeBuffBadge(
	id: string,
	order: number,
	iconKey: string,
	shortText: string,
	borderColor: Color3,
	getTooltip: () -> (string, string)
): BuffBadgeEntry
	local btn: TextButton = create("TextButton", {
		Name = "Buff_" .. id,
		BackgroundColor3 = NIGHT_BG,
		BackgroundTransparency = 0.18,
		Text = "",
		AutoButtonColor = false,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, BUFF_H),
		LayoutOrder = order,
		ZIndex = 7,
		Parent = buffBar,
	}, {
		create("UICorner", { CornerRadius = UDim.new(0, 7) }),
		create("UIStroke", {
			Color = borderColor,
			Thickness = 1.25,
			Transparency = 0.25,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
		create("UIPadding", {
			PaddingLeft = UDim.new(0, 6),
			PaddingRight = UDim.new(0, 7),
		}),
		create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 4),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})

	Icons.new(btn, iconKey, {
		Name = "Icon",
		Size = UDim2.fromOffset(15, 15),
		LayoutOrder = 1,
		ZIndex = 8,
	})

	local valLabel: TextLabel = create("TextLabel", {
		Name = "Value",
		BackgroundTransparency = 1,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, BUFF_H),
		FontFace = DSF.BodyBold,
		Text = shortText,
		TextColor3 = IVORY_TEXT,
		TextSize = 11,
		LayoutOrder = 2,
		ZIndex = 8,
		Parent = btn,
	})

	btn.MouseEnter:Connect(function()
		hoveredBuffId = id
		refreshTooltip()
	end)
	btn.MouseLeave:Connect(function()
		if hoveredBuffId == id then
			hoveredBuffId = nil
			buffTooltip.Visible = false
		end
	end)
	btn.Activated:Connect(function()
		Audio.PlayUI("Hover")
		if hoveredBuffId == id then
			hoveredBuffId = nil
			buffTooltip.Visible = false
		else
			hoveredBuffId = id
			refreshTooltip()
		end
	end)

	local entry: BuffBadgeEntry = {
		id = id,
		button = btn,
		valueLabel = valLabel,
		getTooltip = getTooltip,
	}
	table.insert(buffEntries, entry)
	return entry
end

local function multText(value: number): string
	return (string.format("x%.2f", value):gsub("%.?0+$", ""):gsub("%.", ","))
end

-- ============================================================================
-- 3. Quests State & Refresh
-- ============================================================================

local lastCompleted: number? = nil

local function dailyQuests(): any
	local profile = ClientState.GetProfile() :: any
	local state = profile and profile.DailyQuests
	if state and type(state.Quests) == "table" and #state.Quests > 0 then
		return state
	end
	return nil
end

local function rebuildQuestDrawer(state: any?)
	for _, child in ipairs(questDrawer:GetChildren()) do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	if not state or type(state.Quests) ~= "table" then
		return
	end
	for i, q in ipairs(state.Quests) do
		local prog = math.floor(q.Progress or 0)
		local target = math.max(1, math.floor(q.Target or 1))
		local complete = prog >= target
		local rowFrame: Frame = create("Frame", {
			Name = "QuestRow" .. i,
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 18),
			LayoutOrder = i,
			ZIndex = 16,
			Parent = questDrawer,
		})
		create("TextLabel", {
			BackgroundTransparency = 1,
			Size = UDim2.new(1, -46, 1, 0),
			FontFace = DSF.Body,
			Text = tostring(q.Title or q.Description or ("Quête " .. i)),
			TextColor3 = if complete then D.GoldBright else IVORY_TEXT,
			TextSize = 11,
			TextTruncate = Enum.TextTruncate.AtEnd,
			TextXAlignment = Enum.TextXAlignment.Left,
			ZIndex = 16,
			Parent = rowFrame,
		})
		create("TextLabel", {
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.fromScale(1, 0),
			Size = UDim2.fromOffset(44, 18),
			FontFace = DSF.BodyBold,
			Text = if q.Claimed then "OK" else string.format("%d/%d", math.min(prog, target), target),
			TextColor3 = if complete then D.GoldBright else D.Secondary,
			TextSize = 11,
			TextXAlignment = Enum.TextXAlignment.Right,
			ZIndex = 16,
			Parent = rowFrame,
		})
	end
end

local function updateVisibility()
	local allow = (not focusActive) and (not modalOpen)
	local showQuests = allow and hasQuestData
	trackerButton.Visible = showQuests
	playerGui:SetAttribute("AstreiaQuestPillVisible", showQuests)

	local showDrawer = showQuests and drawerExpanded and (dailyQuests() ~= nil)
	questDrawer.Visible = showDrawer
	chevronBtn.Text = if showDrawer then "^" else "v"

	buffBar.Visible = allow
	if not allow then
		hoveredBuffId = nil
		buffTooltip.Visible = false
	end
	updateBuffRowPosition()
end

local function refreshDaily(): boolean
	local state = dailyQuests()
	if not state then
		return false
	end
	local total = #state.Quests
	local done, claimable = 0, 0
	for _, q in ipairs(state.Quests) do
		local complete = (q.Progress or 0) >= (q.Target or 1)
		if complete then
			done += 1
			if not q.Claimed then
				claimable += 1
			end
		end
	end
	if done >= total and not state.AllCompletedBonusClaimed then
		claimable += 1
	end

	hasQuestData = true
	trackerTitle.Text = "Quêtes"
	trackerCount.Text = string.format("%d/%d", done, total)
	chevronBtn.Visible = true
	UIUtil.tween(progressFill, Theme.Motion.Normal, {
		Size = UDim2.fromScale(math.clamp(done / math.max(1, total), 0, 1), 1),
	})
	claimDot.Visible = claimable > 0
	trackerStroke.Color = if claimable > 0 then D.GoldBright else GOLD_BORDER
	trackerStroke.Transparency = if claimable > 0 then 0 else 0.16

	rebuildQuestDrawer(state)
	updateVisibility()
	return true
end

local function refreshQuests()
	if refreshDaily() then
		local doneAttr = localPlayer:GetAttribute("QuestsCompletedCount")
		if type(doneAttr) == "number" then
			if lastCompleted ~= nil and doneAttr > lastCompleted then
				Toast.show("Vœu du Sanctuaire accompli !", "Success")
			end
			lastCompleted = doneAttr
		end
		return
	end

	local done = localPlayer:GetAttribute("QuestsCompletedCount")
	local total = localPlayer:GetAttribute("QuestsTotalCount")
	if type(done) ~= "number" or type(total) ~= "number" or total <= 0 then
		hasQuestData = false
		updateVisibility()
		return
	end

	hasQuestData = true
	trackerTitle.Text = "Vœux"
	trackerCount.Text = string.format("%d/%d", done, total)
	chevronBtn.Visible = false
	drawerExpanded = false
	UIUtil.tween(progressFill, Theme.Motion.Normal, {
		Size = UDim2.fromScale(math.clamp(done / math.max(1, total), 0, 1), 1),
	})
	claimDot.Visible = false
	trackerStroke.Color = if done >= total then D.GoldBright else GOLD_BORDER
	updateVisibility()

	if lastCompleted ~= nil and done > lastCompleted then
		Audio.PlayUI("Gain", 1.25)
		if done >= total then
			Toast.show("Tous les vœux du Sanctuaire sont accomplis !", "Rare", 4.5)
		else
			Toast.show(string.format("Vœu accompli ! (%d/%d)", done, total), "Success")
		end
	elseif lastCompleted ~= nil and done < lastCompleted then
		Toast.show("De nouveaux vœux sont apparus au Tableau du Sanctuaire.", "Info", 3.5)
	end
	lastCompleted = done
end

chevronBtn.Activated:Connect(function()
	Audio.PlayUI("Click")
	if dailyQuests() then
		drawerExpanded = not drawerExpanded
		updateVisibility()
	end
end)

-- ============================================================================
-- 4. Buffs Refresh (Single Horizontal Row)
-- ============================================================================

type TimedBoostRef = {
	entry: BuffBadgeEntry,
	expiresAt: number,
}

local cometEntry: BuffBadgeEntry? = nil
local campfireEntry: BuffBadgeEntry? = nil
local timedBoostRefs: { TimedBoostRef } = {}
local lastStreak = 0

local function describeActiveBoost(entry: any): (string, string, Color3, string)
	local luck = if type(entry.LuckMultiplier) == "number" then entry.LuckMultiplier else 1
	local mut = if type(entry.MutationBonus) == "number" then entry.MutationBonus else 0
	local spd = if type(entry.SpeedMultiplier) == "number" then entry.SpeedMultiplier else 1

	local effects: { string } = {}
	if luck > 1.001 then
		table.insert(effects, "Chance " .. multText(luck))
	end
	if mut > 0.001 then
		table.insert(effects, string.format("Mutation +%d%%", math.floor(mut * 100 + 0.5)))
	end
	if spd > 1.001 then
		table.insert(effects, "Vitesse " .. multText(spd))
	end

	local label = if type(entry.Label) == "string" and entry.Label ~= "" then entry.Label else "Boost actif"
	local detail = if #effects > 0 then table.concat(effects, " • ") else label

	local color = Colors.Luck
	local iconKey = "Luck"
	if luck > 1.001 and (mut > 0.001 or spd > 1.001) then
		color = D.GoldBright
		iconKey = "WishOrb"
	elseif spd > 1.001 then
		color = Color3.fromRGB(110, 232, 240)
		iconKey = "Streak"
	elseif mut > 0.001 then
		color = Color3.fromRGB(204, 148, 255)
		iconKey = "WishOrb"
	end

	return label, detail, color, iconKey
end

local function refreshBuffs()
	for _, child in ipairs(buffBar:GetChildren()) do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	table.clear(buffEntries)
	table.clear(timedBoostRefs)
	cometEntry = nil
	campfireEntry = nil

	-- 1. Perfect Catch Streak
	local streakAttr = localPlayer:GetAttribute("PerfectCatchStreak")
	local streakBonusAttr = localPlayer:GetAttribute("StreakMutationBonus")
	local streakVal = if type(streakAttr) == "number" then streakAttr else 0
	if streakVal >= 2 then
		local bonusPct = if type(streakBonusAttr) == "number" and streakBonusAttr > 0
			then math.floor(streakBonusAttr * 100 + 0.5)
			else 0
		makeBuffBadge(
			"Streak",
			1,
			"Streak",
			string.format("x%d", streakVal),
			D.GoldBright,
			function()
				local extra = if bonusPct > 0 then string.format(" • Mutations +%d%%", bonusPct) else ""
				return "Série Parfaite", string.format("Série actuelle : x%d%s", streakVal, extra)
			end
		)
	elseif lastStreak >= 2 and streakVal < 2 then
		Toast.show("Série parfaite interrompue.", "Info", 1.8)
	end
	lastStreak = streakVal

	-- 2. Active Comet (published by WorldEvents.client.luau)
	if playerGui:GetAttribute("AstreiaCometActive") == true then
		local endsAt = playerGui:GetAttribute("AstreiaCometEndsAt")
		local left = if type(endsAt) == "number" then math.max(0, endsAt - ClientState.Now()) else 0
		cometEntry = makeBuffBadge(
			"Comet",
			2,
			"MeteorShower",
			if left > 0 then UIUtil.formatClock(left) else "Active",
			D.GoldBright,
			function()
				local isl = tostring(playerGui:GetAttribute("AstreiaCometIsland") or "l'archipel")
				local dist = playerGui:GetAttribute("AstreiaCometDistance")
				local eAt = playerGui:GetAttribute("AstreiaCometEndsAt")
				local rem = if type(eAt) == "number" then math.max(0, eAt - ClientState.Now()) else 0
				local distStr = if type(dist) == "number" then string.format(" • %d m", math.floor(dist)) else ""
				return "Comète d'Astreia", string.format("Sur %s • %s%s", isl, UIUtil.formatClock(rem), distStr)
			end
		)
	end

	-- 3. Campfire Buff
	if localPlayer:GetAttribute("CampfireBuffActive") == true then
		local luck = localPlayer:GetAttribute("CampfireLuckMultiplier")
		local luckNum = if type(luck) == "number" then luck else 1
		local coop = localPlayer:GetAttribute("CampfireBuffIsCoop") == true
		campfireEntry = makeBuffBadge(
			"Campfire",
			3,
			"WishOrb",
			multText(luckNum),
			Color3.fromRGB(255, 170, 100),
			function()
				local endsAt = localPlayer:GetAttribute("CampfireBuffEndsAt")
				local remStr = ""
				if type(endsAt) == "number" then
					local rem = math.max(0, endsAt - ClientState.Now())
					if rem > 0 then
						remStr = " • " .. UIUtil.formatClock(rem)
					end
				end
				return "Feu de camp" .. (if coop then " (Coop)" else ""),
					string.format("Chance %s%s", multText(luckNum), remStr)
			end
		)
	end

	-- 4. Friends Bonus
	local state = ClientState.GetMonetization() or {}
	local friends = state.FriendCountOnServer or localPlayer:GetAttribute("FriendCountOnServer") or 0
	local friendMult = state.FriendLuckMultiplier or localPlayer:GetAttribute("FriendLuckMultiplier") or 1
	if type(friends) == "number" and friends > 0 and type(friendMult) == "number" and friendMult > 1.001 then
		makeBuffBadge(
			"Friends",
			4,
			"Crest",
			multText(friendMult),
			Color3.fromRGB(140, 220, 255),
			function()
				return "Bonus Amis",
					string.format("%d ami%s sur le serveur • Chance %s", friends, if friends > 1 then "s" else "", multText(friendMult))
			end
		)
	end

	-- 5. Permanent Gamepasses (Double Luck & VIP)
	local owned = state.OwnedGamepasses or {}
	if owned.DoubleLuck or localPlayer:GetAttribute("HasDoubleLuck") == true then
		makeBuffBadge("DoubleLuck", 5, "Luck", "x2", Colors.Luck, function()
			return "Passe Chance x2", "Multiplicateur permanent de chance x2 actif."
		end)
	end
	if owned.VIPGolden or state.IsVIP or localPlayer:GetAttribute("IsVIP") == true then
		makeBuffBadge("VIP", 6, "Crown", "VIP", D.GoldBright, function()
			return "VIP Doré", "Bonus VIP exclusifs actifs sur tout l'archipel."
		end)
	end

	-- 6. Active Temporary Boosts
	local now = ClientState.Now()
	local boostsState = ClientState.GetActiveBoosts()
	local order = 10
	for idx, entry in ipairs(boostsState.ActiveBoosts) do
		if type(entry.ExpiresAt) == "number" and entry.ExpiresAt > now then
			local label, detail, color, iconKey = describeActiveBoost(entry)
			local expiresAt = entry.ExpiresAt
			local left = math.max(0, expiresAt - now)
			local badgeEntry = makeBuffBadge(
				"Boost" .. idx,
				order,
				iconKey,
				UIUtil.formatClock(left),
				color,
				function()
					local rem = math.max(0, expiresAt - ClientState.Now())
					return label, string.format("%s • %s", detail, UIUtil.formatClock(rem))
				end
			)
			table.insert(timedBoostRefs, { entry = badgeEntry, expiresAt = expiresAt })
			order += 1
		end
	end

	refreshTooltip()
	updateVisibility()
end

-- Live countdown loop for Comet, Campfire, timed boosts & open tooltip
task.spawn(function()
	while buffBar.Parent do
		task.wait(0.5)
		local now = ClientState.Now()
		if cometEntry and cometEntry.button.Parent then
			local endsAt = playerGui:GetAttribute("AstreiaCometEndsAt")
			if type(endsAt) == "number" then
				local left = math.max(0, endsAt - now)
				cometEntry.valueLabel.Text = UIUtil.formatClock(left)
			end
		end
		local expiredAny = false
		for _, item in ipairs(timedBoostRefs) do
			if item.entry.button.Parent then
				local left = item.expiresAt - now
				if left > 0 then
					item.entry.valueLabel.Text = UIUtil.formatClock(left)
				else
					expiredAny = true
				end
			end
		end
		if expiredAny then
			refreshBuffs()
		elseif hoveredBuffId then
			refreshTooltip()
		end
	end
end)

-- ============================================================================
-- 5. Quest reward toast & attribute wiring
-- ============================================================================

local lastStardust: number? = nil
ClientState.ProfileChanged:Connect(function(profile, reason)
	if reason == "QuestReward" and lastStardust ~= nil and profile.Stardust > lastStardust then
		Toast.show(string.format("Récompense de vœu : +%s Stardust", UIUtil.formatNumber(profile.Stardust - lastStardust)), "Rare")
	end
	lastStardust = profile.Stardust
	refreshQuests()
end)

ClientState.DailyQuestsChanged:Connect(refreshQuests)
ClientState.MonetizationChanged:Connect(refreshBuffs)
ClientState.BoostsChanged:Connect(refreshBuffs)

for _, attr in {
	"QuestsCompletedCount",
	"QuestsTotalCount",
} do
	localPlayer:GetAttributeChangedSignal(attr):Connect(refreshQuests)
end

for _, attr in {
	"PerfectCatchStreak",
	"StreakMutationBonus",
	"FriendCountOnServer",
	"FriendLuckMultiplier",
	"CampfireBuffActive",
	"CampfireLuckMultiplier",
	"CampfireBuffIsCoop",
	"HasDoubleLuck",
	"IsVIP",
} do
	localPlayer:GetAttributeChangedSignal(attr):Connect(refreshBuffs)
end

playerGui:GetAttributeChangedSignal("AstreiaCometActive"):Connect(refreshBuffs)
playerGui:GetAttributeChangedSignal("AstreiaCometIsland"):Connect(refreshBuffs)

UIBus.FocusModeChanged:Connect(function(focused: boolean)
	focusActive = focused
	updateVisibility()
end)

do
	local busAny: any = UIBus
	if type(busAny.IsModalOpen) == "function" then
		modalOpen = busAny.IsModalOpen() == true
	end
	if busAny.ModalOpenChanged ~= nil then
		busAny.ModalOpenChanged:Connect(function(isOpen: boolean)
			modalOpen = isOpen == true
			updateVisibility()
		end)
	else
		local openPanels: { [string]: boolean } = {}
		UIBus.PanelStateChanged:Connect(function(panelName: UIBus.PanelName, isOpen: boolean)
			openPanels[panelName] = if isOpen then true else nil
			modalOpen = next(openPanels) ~= nil
			updateVisibility()
		end)
	end
end

-- ============================================================================
-- 6. Sanctuary boards on the minimalist compass + tracker click
-- ============================================================================

type BoardMarker = { model: Instance, position: Vector3, dot: ImageLabel, kind: string }
local boards: { BoardMarker } = {}

local function boardKind(model: Instance): string?
	if model:FindFirstChild("QuestBoardSurfaceGui", true) then
		return "Quest"
	elseif model:FindFirstChild("LeaderboardSurfaceGui", true) then
		return "Leaderboard"
	end
	return nil
end

local function pivotOf(model: Instance): Vector3?
	if model:IsA("Model") then
		return model:GetPivot().Position
	elseif model:IsA("BasePart") then
		return model.Position
	end
	return nil
end

local function addBoard(model: Instance)
	local kind: string? = nil
	for _ = 1, 20 do
		kind = boardKind(model)
		if kind then
			break
		end
		task.wait(0.5)
	end
	local position = pivotOf(model)
	if not kind or not position then
		return
	end
	local dot = Icons.new(compassTrack, if kind == "Quest" then "Quests" else "Ranks", {
		Name = kind .. "BoardMarker",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(11, 11),
		Visible = false,
		ZIndex = 7,
	})
	table.insert(boards, { model = model, position = position, dot = dot, kind = kind })
end

task.spawn(function()
	local folder = Workspace:WaitForChild("SanctuaryBoards", 60)
	if not folder then
		return
	end
	folder.ChildAdded:Connect(function(child)
		task.spawn(addBoard, child)
	end)
	for _, child in ipairs(folder:GetChildren()) do
		task.spawn(addBoard, child)
	end
end)

local highlightUntil = 0
RunService.RenderStepped:Connect(function()
	if #boards == 0 or not compassTrack.Parent then
		return
	end
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	local look = camera.CFrame.LookVector
	local heading = math.deg(math.atan2(look.X, -look.Z)) % 360
	local character = localPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local origin = if root then root.Position else camera.CFrame.Position
	local pulsing = os.clock() < highlightUntil

	for _, board in ipairs(boards) do
		local d = board.position - origin
		local distance = Vector3.new(d.X, 0, d.Z).Magnitude
		local bearing = math.deg(math.atan2(d.X, -d.Z)) % 360
		local delta = ((bearing - heading + 540) % 360) - 180
		local absDelta = math.abs(delta)
		local near = distance < 12
		local visible = (not near) and distance <= 700 and absDelta <= 90
		board.dot.Visible = visible
		if visible then
			board.dot.Position = UDim2.fromScale(0.5 + delta / 180, 0.5)
			board.dot.ImageTransparency = math.clamp((absDelta - 60) / 30, 0, 1)
			local big = pulsing and board.kind == "Quest"
			local iconSize = if big then 15 else 11
			board.dot.Size = UDim2.fromOffset(iconSize, iconSize)
		end
	end
end)

UIUtil.bindButton(trackerButton, function()
	if dailyQuests() then
		UIBus.TogglePanel:Fire("Quests")
		return
	end
	highlightUntil = os.clock() + 6
	Toast.show("Le Tableau des Vœux est au Sanctuaire : suis le parchemin sur la boussole.", "Info", 3.5)
end)

refreshQuests()
refreshBuffs()
