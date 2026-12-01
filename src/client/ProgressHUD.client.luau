--!strict
--[[
	ASTREIA - Progression HUD (Phase 6)
	Reads optional Player attributes published by the server (NetworkContract 6.2):
	  - QuestsCompletedCount / QuestsTotalCount -> "Vœux du Sanctuaire" tracker
	    with pips, toasts when a wish is fulfilled or all are done.
	  - PerfectCatchStreak / StreakMutationBonus -> gold streak chip.
	  - ProfileUpdated reason "QuestReward" -> reward toast with the amount.
	Also puts the Sanctuary boards (Workspace.SanctuaryBoards) on the compass.

	Per-quest progress is not replicated by the server yet; the tracker shows the
	completed count only.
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

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui")
local hud = playerGui:WaitForChild("AstreiaHUD")
local canvas = hud:WaitForChild("Canvas") :: Frame
local compassTrack = canvas:WaitForChild("Compass"):WaitForChild("Face"):WaitForChild("Track") :: Frame

ClientState.Start()

local QUEST_TEAL = Color3.fromRGB(110, 230, 210)
local ROW_Y = Theme.EDGE_MARGIN + 60 + 10 -- same row as the settings gear
local TRACKER_X = Theme.EDGE_MARGIN + 44 + 10

-- ============================================================================
-- 1. Quest tracker
-- ============================================================================

local trackerButton: TextButton = create("TextButton", {
	Name = "QuestTracker",
	BackgroundTransparency = 1,
	Text = "",
	AutoButtonColor = false,
	Position = UDim2.fromOffset(TRACKER_X, ROW_Y),
	Size = UDim2.fromOffset(186, 44),
	Visible = false,
	Parent = canvas,
})
local _, trackerFace = UIUtil.glassPanel({ Size = UDim2.fromScale(1, 1), Parent = trackerButton })
local trackerStroke = trackerFace:FindFirstChildOfClass("UIStroke")
local trackerTitle: TextLabel = UIUtil.label({
	Text = "Vœux du Sanctuaire",
	FontFace = Theme.Fonts.BodyBold,
	TextSize = 13,
	TextColor3 = QUEST_TEAL,
	Position = UDim2.fromOffset(12, 5),
	Size = UDim2.new(1, -60, 0, 16),
	ZIndex = 3,
	Parent = trackerFace,
})
local trackerCount: TextLabel = UIUtil.label({
	Name = "QuestCount",
	Text = "",
	FontFace = Theme.Fonts.Number,
	TextSize = 16,
	TextColor3 = Colors.Ink,
	TextXAlignment = Enum.TextXAlignment.Right,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -12, 0, 4),
	Size = UDim2.fromOffset(50, 18),
	ZIndex = 3,
	Parent = trackerFace,
})
local pipRow: Frame = create("Frame", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(12, 25),
	Size = UDim2.new(1, -24, 0, 12),
	ZIndex = 3,
	Parent = trackerFace,
}, {
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 5),
		VerticalAlignment = Enum.VerticalAlignment.Center,
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

local pips: { Frame } = {}
local lastCompleted: number? = nil

local function rebuildPips(total: number)
	for _, pip in pips do
		pip:Destroy()
	end
	table.clear(pips)
	local width = math.floor((186 - 24 - (total - 1) * 5) / math.max(1, total))
	for i = 1, total do
		local pip: Frame = create("Frame", {
			BackgroundColor3 = Colors.InkMuted,
			BackgroundTransparency = 0.6,
			Size = UDim2.fromOffset(width, 7),
			LayoutOrder = i,
			ZIndex = 4,
			Parent = pipRow,
		}, { UIUtil.corner(UDim.new(1, 0)) })
		create("UIScale", { Parent = pip })
		table.insert(pips, pip)
	end
end

-- V2 daily quests take over the tracker when the profile has them.
local claimDot: Frame = create("Frame", {
	Name = "ClaimDot",
	BackgroundColor3 = Colors.Stardust,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.new(1, -2, 0, 2),
	Size = UDim2.fromOffset(14, 14),
	Visible = false,
	ZIndex = 9,
	Parent = trackerButton,
}, { UIUtil.corner(UDim.new(1, 0)), UIUtil.stroke(Colors.Shadow, 0.2) })

local function dailyQuests(): any
	local profile = ClientState.GetProfile() :: any
	local state = profile and profile.DailyQuests
	if state and type(state.Quests) == "table" and #state.Quests > 0 then
		return state
	end
	return nil
end

local function refreshDaily(): boolean
	local state = dailyQuests()
	if not state then
		return false
	end
	local total = #state.Quests
	local done, claimable = 0, 0
	for _, q in state.Quests do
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
	trackerButton.Visible = not UIBus.IsFocused()
	trackerTitle.Text = "Quêtes du jour"
	if #pips ~= total then
		rebuildPips(total)
	end
	trackerCount.Text = string.format("%d/%d", done, total)
	for i, pip in pips do
		local q = state.Quests[i]
		local complete = q and (q.Progress or 0) >= (q.Target or 1)
		pip.BackgroundColor3 = if complete then (if q.Claimed then Colors.Stardust else QUEST_TEAL) else Colors.InkMuted
		pip.BackgroundTransparency = if complete then 0 else 0.6
	end
	claimDot.Visible = claimable > 0
	if trackerStroke then
		trackerStroke.Color = if claimable > 0 then Colors.Stardust else Colors.Stroke
	end
	return true
end

local function refreshQuests()
	if refreshDaily() then
		-- Board (session) quests still toast below, but the tracker shows dailies.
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
		trackerButton.Visible = false
		return
	end
	trackerButton.Visible = not UIBus.IsFocused()
	if #pips ~= total then
		rebuildPips(total)
	end
	trackerCount.Text = string.format("%d/%d", done, total)
	for i, pip in pips do
		local filled = i <= done
		pip.BackgroundColor3 = if filled then QUEST_TEAL else Colors.InkMuted
		pip.BackgroundTransparency = if filled then 0 else 0.6
	end
	if trackerStroke then
		trackerStroke.Color = if done >= total then Colors.Stardust else Colors.Stroke
	end

	if lastCompleted ~= nil and done > lastCompleted then
		local pip = pips[done]
		local pipScale = pip and pip:FindFirstChildOfClass("UIScale")
		if pipScale then
			pipScale.Scale = 1.8
			UIUtil.tween(pipScale, Theme.Motion.Pop, { Scale = 1 })
		end
		Audio.PlayUI("Gain", 1.25)
		if done >= total then
			Toast.show("Tous les vœux du Sanctuaire sont accomplis ! De nouveaux vœux arrivent bientôt.", "Rare", 5)
		else
			Toast.show(string.format("Vœu accompli ! (%d/%d)", done, total), "Success")
		end
	elseif lastCompleted ~= nil and done < lastCompleted then
		Toast.show("De nouveaux vœux sont apparus au Tableau du Sanctuaire.", "Info", 4)
	end
	lastCompleted = done
end

localPlayer:GetAttributeChangedSignal("QuestsCompletedCount"):Connect(refreshQuests)
localPlayer:GetAttributeChangedSignal("QuestsTotalCount"):Connect(refreshQuests)
refreshQuests()

-- ============================================================================
-- 2. Left status stack: Perfect streak chip + Buff bar (never touches Compass or ToastList)
-- ============================================================================

local leftStack: Frame = create("Frame", {
	Name = "LeftStatusStack",
	BackgroundTransparency = 1,
	-- Below the daily chest card (DailyChest.client, 40 px tall), left-aligned under Stardust
	Position = UDim2.fromOffset(Theme.EDGE_MARGIN, ROW_Y + 44 + 10 + 40 + 8),
	Size = UDim2.fromOffset(360, 0),
	AutomaticSize = Enum.AutomaticSize.Y,
	Parent = canvas,
}, {
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Vertical,
		HorizontalAlignment = Enum.HorizontalAlignment.Left,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

local streakChip: TextLabel = create("TextLabel", {
	Name = "StreakChip",
	BackgroundColor3 = Color3.fromRGB(120, 80, 30),
	BackgroundTransparency = 0.15,
	AutomaticSize = Enum.AutomaticSize.X,
	Size = UDim2.fromOffset(0, 28),
	FontFace = Theme.Fonts.BodyBold,
	Text = "",
	TextColor3 = Colors.StardustGlow,
	TextSize = 14,
	LayoutOrder = 1,
	Visible = false,
	Parent = leftStack,
}, { UIUtil.corner(UDim.new(1, 0)), UIUtil.padding(0, 12), UIUtil.stroke(Colors.Stardust, 0.2) })
local streakScale: UIScale = create("UIScale", { Parent = streakChip })
local lastStreak = 0

local function refreshStreak()
	local streak = localPlayer:GetAttribute("PerfectCatchStreak")
	local bonus = localPlayer:GetAttribute("StreakMutationBonus")
	local value = if type(streak) == "number" then streak else 0
	if value >= 2 then
		local bonusText = if type(bonus) == "number" and bonus > 0
			then string.format(" · mutations +%d %%", math.floor(bonus * 100 + 0.5))
			else ""
		streakChip.Text = string.format("Série parfaite ×%d%s", value, bonusText)
		streakChip.Visible = true
		if value > lastStreak then
			streakScale.Scale = 1.3
			UIUtil.tween(streakScale, Theme.Motion.Pop, { Scale = 1 })
		end
	elseif streakChip.Visible then
		if lastStreak >= 2 then
			Toast.show("Série parfaite interrompue.", "Info", 1.8)
		end
		streakChip.Visible = false
	end
	lastStreak = value
end
localPlayer:GetAttributeChangedSignal("PerfectCatchStreak"):Connect(refreshStreak)
localPlayer:GetAttributeChangedSignal("StreakMutationBonus"):Connect(refreshStreak)
refreshStreak()

-- ============================================================================
-- 2b. V2/V3/V5 buff bar: friends bonus, campfire, gamepasses, active temporary boosts
-- ============================================================================

local buffBar: Frame = create("Frame", {
	Name = "BuffBar",
	BackgroundTransparency = 1,
	Size = UDim2.fromOffset(360, 0),
	AutomaticSize = Enum.AutomaticSize.Y,
	LayoutOrder = 2,
	Parent = leftStack,
}, {
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Wraps = true,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

local function buffChip(order: number, text: string, color: Color3, iconKey: string?): TextLabel
	local padding = UIUtil.padding(0, 10)
	if iconKey then
		padding.PaddingLeft = UDim.new(0, 28)
	end
	local chip: TextLabel = create("TextLabel", {
		Name = "Buff" .. order,
		BackgroundColor3 = color:Lerp(Color3.new(0, 0, 0), 0.55),
		BackgroundTransparency = 0.15,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 26),
		FontFace = Theme.Fonts.BodyBold,
		Text = text,
		TextColor3 = color,
		TextSize = 13,
		LayoutOrder = order,
		Parent = buffBar,
	}, { UIUtil.corner(UDim.new(1, 0)), padding, UIUtil.stroke(color, 0.35) })
	if iconKey then
		Icons.new(chip, iconKey, {
			AnchorPoint = Vector2.new(0, 0.5),
			-- Children are laid out inside the chip's UIPadding: step back into the left inset.
			Position = UDim2.new(0, -20, 0.5, 0),
			Size = UDim2.fromOffset(16, 16),
			ZIndex = chip.ZIndex + 1,
		})
	end
	return chip
end

local function multText(value: number): string
	return (string.format("×%.2f", value):gsub("%.?0+$", ""):gsub("%.", ","))
end

type TimedBoostChip = {
	chip: TextLabel,
	baseText: string,
	expiresAt: number,
}

local campfireChip: TextLabel? = nil
local timedBoostChips: { TimedBoostChip } = {}

local function describeActiveBoost(entry: any): (string, Color3)
	local luck = if type(entry.LuckMultiplier) == "number" then entry.LuckMultiplier else 1
	local mut = if type(entry.MutationBonus) == "number" then entry.MutationBonus else 0
	local spd = if type(entry.SpeedMultiplier) == "number" then entry.SpeedMultiplier else 1

	local effects: { string } = {}
	if luck > 1.001 then
		table.insert(effects, "Chance " .. multText(luck))
	end
	if mut > 0.001 then
		table.insert(effects, string.format("Mutation +%d %%", math.floor(mut * 100 + 0.5)))
	end
	if spd > 1.001 then
		table.insert(effects, "Vitesse " .. multText(spd))
	end

	local label = if type(entry.Label) == "string" and entry.Label ~= "" then entry.Label else "Boost"
	local baseText = if #effects > 0 then table.concat(effects, " · ") else label
	-- Include boost label prefix if short and distinct
	if #effects > 0 and #label <= 20 and not string.find(string.lower(label), "chance", 1, true) and not string.find(string.lower(label), "mutation", 1, true) and not string.find(string.lower(label), "vitesse", 1, true) then
		baseText = label .. " · " .. baseText
	end

	local color = Colors.Luck
	if luck > 1.001 and (mut > 0.001 or spd > 1.001) then
		color = Colors.Stardust
	elseif spd > 1.001 then
		color = Color3.fromRGB(110, 232, 240)
	elseif mut > 0.001 then
		color = Color3.fromRGB(204, 148, 255)
	end

	return baseText, color
end

local function refreshBuffs()
	for _, child in buffBar:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	campfireChip = nil
	table.clear(timedBoostChips)

	local state = ClientState.GetMonetization() or {}
	local friends = state.FriendCountOnServer or localPlayer:GetAttribute("FriendCountOnServer") or 0
	local friendMult = state.FriendLuckMultiplier or localPlayer:GetAttribute("FriendLuckMultiplier") or 1
	if type(friends) == "number" and friends > 0 and type(friendMult) == "number" and friendMult > 1.001 then
		buffChip(1, string.format("Amis %s · %d", multText(friendMult), friends), Color3.fromRGB(140, 220, 255))
	end
	if localPlayer:GetAttribute("CampfireBuffActive") == true then
		local luck = localPlayer:GetAttribute("CampfireLuckMultiplier")
		local coop = localPlayer:GetAttribute("CampfireBuffIsCoop") == true
		campfireChip = buffChip(2, string.format("Feu de camp%s %s", if coop then " (coop)" else "", multText(if type(luck) == "number" then luck else 1)), Color3.fromRGB(255, 170, 100))
	end
	local owned = state.OwnedGamepasses or {}
	if owned.DoubleLuck or localPlayer:GetAttribute("HasDoubleLuck") == true then
		buffChip(3, "Chance x2", Colors.Luck, "Luck")
	end
	if owned.VIPGolden or state.IsVIP or localPlayer:GetAttribute("IsVIP") == true then
		buffChip(4, "VIP", Color3.fromRGB(255, 210, 110), "Crown")
	end

	-- Active temporary boosts (promo codes, Daily Login J4/J7, Star Forge elixirs)
	local now = ClientState.Now()
	local boostsState = ClientState.GetActiveBoosts()
	local order = 10
	for _, entry in boostsState.ActiveBoosts do
		if type(entry.ExpiresAt) == "number" and entry.ExpiresAt > now then
			local baseText, color = describeActiveBoost(entry)
			local left = entry.ExpiresAt - now
			local chip = buffChip(order, string.format("%s · %s", baseText, UIUtil.formatClock(left)), color)
			table.insert(timedBoostChips, {
				chip = chip,
				baseText = baseText,
				expiresAt = entry.ExpiresAt,
			})
			order += 1
		end
	end

	leftStack.Visible = not UIBus.IsFocused()
end

for _, attr in { "FriendCountOnServer", "FriendLuckMultiplier", "CampfireBuffActive", "CampfireLuckMultiplier", "CampfireBuffIsCoop", "HasDoubleLuck", "IsVIP" } do
	localPlayer:GetAttributeChangedSignal(attr):Connect(refreshBuffs)
end
ClientState.MonetizationChanged:Connect(refreshBuffs)
ClientState.BoostsChanged:Connect(refreshBuffs)
UIBus.FocusModeChanged:Connect(function(focused)
	if focused then
		trackerButton.Visible = false
		leftStack.Visible = false
	else
		refreshQuests()
		refreshStreak()
		leftStack.Visible = true
	end
end)
refreshBuffs()

-- Live countdown for Campfire + active temporary boosts.
task.spawn(function()
	while buffBar.Parent do
		task.wait(0.5)
		local now = ClientState.Now()
		local chip = campfireChip
		local endsAt = localPlayer:GetAttribute("CampfireBuffEndsAt")
		if chip and chip.Parent and type(endsAt) == "number" then
			local left = endsAt - now
			local base = string.match(chip.Text, "^(.-) · %d+:%d+$") or chip.Text
			chip.Text = if left > 0 then string.format("%s · %s", base, UIUtil.formatClock(left)) else base
		end
		local expiredAny = false
		for _, item in timedBoostChips do
			if item.chip.Parent then
				local left = item.expiresAt - now
				if left > 0 then
					item.chip.Text = string.format("%s · %s", item.baseText, UIUtil.formatClock(left))
				else
					expiredAny = true
				end
			end
		end
		if expiredAny then
			refreshBuffs()
		end
	end
end)

-- ============================================================================
-- 3. Quest reward toast
-- ============================================================================

local lastStardust: number? = nil
ClientState.ProfileChanged:Connect(function(profile, reason)
	if reason == "QuestReward" and lastStardust ~= nil and profile.Stardust > lastStardust then
		Toast.show(string.format("Récompense de vœu : +%s Stardust", UIUtil.formatNumber(profile.Stardust - lastStardust)), "Rare")
	end
	lastStardust = profile.Stardust
end)

-- ============================================================================
-- 4. Sanctuary boards on the compass + tracker click hint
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
	-- Boards are built in several steps server-side; wait for the SurfaceGui.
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
		Position = UDim2.new(0.5, 0, 0.82, -3),
		Size = UDim2.fromOffset(12, 12),
		Visible = false,
		ZIndex = 4,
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
	for _, child in folder:GetChildren() do
		task.spawn(addBoard, child)
	end
end)

local highlightUntil = 0
RunService.RenderStepped:Connect(function()
	if #boards == 0 then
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

	for _, board in boards do
		local d = board.position - origin
		local distance = Vector3.new(d.X, 0, d.Z).Magnitude
		local bearing = math.deg(math.atan2(d.X, -d.Z)) % 360
		local delta = ((bearing - heading + 540) % 360) - 180
		local near = distance < 12
		board.dot.Visible = not near and distance <= 700 and math.abs(delta) <= 90
		board.dot.Position = UDim2.new(0.5 + delta / 180, 0, 0.82, -3)
		local big = pulsing and board.kind == "Quest"
		local iconSize = if big then 16 else 12
		board.dot.Size = UDim2.fromOffset(iconSize, iconSize)
	end
end)

ClientState.DailyQuestsChanged:Connect(refreshQuests)
ClientState.ProfileChanged:Connect(function()
	refreshQuests()
end)

UIUtil.bindButton(trackerButton, function()
	if dailyQuests() then
		UIBus.TogglePanel:Fire("Quests")
		return
	end
	highlightUntil = os.clock() + 6
	Toast.show("Le Tableau des Vœux est au Sanctuaire : suis le parchemin sur la boussole.", "Info", 4)
end)
