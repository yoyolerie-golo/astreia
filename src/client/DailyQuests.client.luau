--!strict
--[[
	ASTREIA - Daily quests panel (V2, Domain F)
	J key, or click the HUD quest tracker (UIBus "Quests").

	Shows profile.DailyQuests (3 quests of the UTC day): title, objective,
	progress bar, reward and a "Réclamer" button (RequestClaimDailyQuest),
	plus the 3/3 completion bonus (claimAllBonus = true). Updates live from
	DailyQuestUpdated (ClientState.DailyQuestsChanged) and ProfileUpdated.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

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
local Panel = require(Modules:WaitForChild("Panel"))
local Widgets = require(Modules:WaitForChild("Widgets"))

local create = UIUtil.create
local Colors = Theme.Colors
local DS = Theme.DS
local D = DS.Colors

local QUEST_TEAL = Color3.fromRGB(110, 230, 210)
local ALL_BONUS = (Config.Gameplay and Config.Gameplay.DailyAllCompletedBonusStardust) or 500

ClientState.Start()

local panel = Panel.new({
	name = "Quests",
	title = "Quêtes du jour",
	subtitle = "",
	size = Vector2.new(660, 540),
	accent = QUEST_TEAL,
})
local body = panel.body

local list: Frame = create("Frame", {
	Name = "List",
	BackgroundTransparency = 1,
	Size = UDim2.new(1, 0, 1, -86),
	ZIndex = 4,
	Parent = body,
}, {
	create("UIListLayout", { Padding = UDim.new(0, 12), SortOrder = Enum.SortOrder.LayoutOrder }),
})

local bonusRow: Frame = create("Frame", {
	Name = "Bonus",
	BackgroundColor3 = D.CardBg,
	BackgroundTransparency = DS.CardTransparency,
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.fromScale(0, 1),
	Size = UDim2.new(1, 0, 0, 72),
	ZIndex = 4,
	Parent = body,
}, {
	create("UICorner", { CornerRadius = DS.CardCorner }),
	create("UIStroke", { Color = D.Gold, Thickness = 1.5, Transparency = 0.25 }),
})

local busy = false
local renderGen = 0
local render: () -> ()

local function dailyState(): any
	local profile = ClientState.GetProfile() :: any
	return profile and profile.DailyQuests
end

-- Time left until the next UTC day (quests rotate on DayKey).
local function untilReset(): string
	local now = os.time()
	local nextDay = (math.floor(now / 86400) + 1) * 86400
	local left = nextDay - now
	return string.format("%02d:%02d:%02d", left // 3600, (left % 3600) // 60, left % 60)
end

local function claim(payload: { [string]: any }, label: string)
	if busy then
		return
	end
	busy = true
	local response = Net.invoke("RequestClaimDailyQuest", payload)
	busy = false
	if response.ok and response.data then
		Audio.PlayUI("Gain", 1.2)
		Toast.show(string.format("%s : +%s Stardust", label, UIUtil.formatNumber(response.data.stardustEarned or 0)), "Success")
		local profile = ClientState.GetProfile() :: any
		if profile and response.data.dailyQuests then
			profile.DailyQuests = response.data.dailyQuests
		end
	else
		Toast.fromError(response)
	end
	render()
end

local function questCard(progress: any, order: number)
	local quest = Config.DailyQuestsById and Config.DailyQuestsById[progress.QuestId]
	local title = if quest then quest.Title else tostring(progress.QuestId)
	local description = if quest then quest.Description else ""
	local reward = if quest then quest.RewardStardust else 0
	local target = math.max(1, progress.Target or (quest and quest.Target) or 1)
	local value = math.min(progress.Progress or 0, target)
	local complete = value >= target
	local claimed = progress.Claimed == true

	local card: Frame = create("Frame", {
		Name = tostring(progress.QuestId),
		BackgroundColor3 = D.CardBg,
		BackgroundTransparency = if claimed then 0.45 else DS.CardTransparency,
		Size = UDim2.new(1, 0, 0, 104),
		LayoutOrder = order,
		ZIndex = 5,
		Parent = list,
	}, {
		create("UICorner", { CornerRadius = DS.CardCorner }),
		create("UIStroke", {
			Color = if claimed then D.CardStroke elseif complete then D.CardStrokeHot else D.CardStroke,
			Thickness = if complete and not claimed then 2 else DS.CardStroke,
			Transparency = if complete and not claimed then 0.05 else 0.3,
		}),
	})

	UIUtil.label({
		Text = title,
		FontFace = Theme.Fonts.Title,
		TextSize = 20,
		TextColor3 = if claimed then Colors.InkMuted else Colors.Ink,
		Position = UDim2.fromOffset(18, 10),
		Size = UDim2.new(1, -200, 0, 24),
		ZIndex = 6,
		Parent = card,
	})
	UIUtil.label({
		Text = description,
		TextSize = 14,
		TextColor3 = Colors.InkSoft,
		TextWrapped = true,
		Position = UDim2.fromOffset(18, 36),
		Size = UDim2.new(1, -200, 0, 34),
		ZIndex = 6,
		Parent = card,
	})
	-- Progress bar
	local track: Frame = create("Frame", {
		BackgroundColor3 = Colors.Shadow,
		BackgroundTransparency = 0.3,
		Position = UDim2.fromOffset(18, 78),
		Size = UDim2.new(1, -260, 0, 10),
		ZIndex = 6,
		Parent = card,
	}, { UIUtil.corner(UDim.new(1, 0)) })
	create("Frame", {
		BackgroundColor3 = if complete then Colors.Stardust else QUEST_TEAL,
		Size = UDim2.fromScale(value / target, 1),
		ZIndex = 7,
		Parent = track,
	}, { UIUtil.corner(UDim.new(1, 0)) })
	UIUtil.label({
		Text = string.format("%d / %d", value, target),
		FontFace = Theme.Fonts.Number,
		TextSize = 14,
		TextColor3 = Colors.Ink,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -184, 0, 72),
		Size = UDim2.fromOffset(60, 20),
		TextXAlignment = Enum.TextXAlignment.Right,
		ZIndex = 6,
		Parent = card,
	})

	-- Reward + button
	local rewardRow: Frame = create("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -16, 0, 12),
		Size = UDim2.fromOffset(160, 24),
		ZIndex = 6,
		Parent = card,
	}, {
		create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Right,
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	Widgets.stardustTag(rewardRow, reward, 18, 6)

	local buttonHost: Frame = create("Frame", {
		Name = "ClaimHost",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(1, -16 - 75, 1, -12 - 21),
		Size = UDim2.fromOffset(150, 42),
		ZIndex = 7,
		Parent = card,
	})
	local button = Widgets.button({
		text = if claimed then "Réclamé" elseif complete then "Réclamer" else "En cours",
		variant = if complete and not claimed then "primary" else "secondary",
		size = Vector2.new(150, 42),
		anchor = Vector2.new(0.5, 0.5),
		position = UDim2.fromScale(0.5, 0.5),
		textSize = 15,
		parent = buttonHost,
		z = 7,
	})
	Widgets.setEnabled(button, complete and not claimed)
	if complete and not claimed then
		UIUtil.bindButton(button, function()
			claim({ questId = progress.QuestId }, title)
		end)
		-- Gentle pulse on the wrapper so UIScale never conflicts with UIUtil.bindButton.
		local s = create("UIScale", { Parent = buttonHost })
		local myGen = renderGen
		task.spawn(function()
			while button:IsDescendantOf(game) and renderGen == myGen and button:GetAttribute("Disabled") ~= true do
				UIUtil.tween(s, TweenInfo.new(0.7, Enum.EasingStyle.Sine), { Scale = 1.05 }).Completed:Wait()
				if not button:IsDescendantOf(game) or renderGen ~= myGen or button:GetAttribute("Disabled") == true then
					break
				end
				UIUtil.tween(s, TweenInfo.new(0.7, Enum.EasingStyle.Sine), { Scale = 1 }).Completed:Wait()
			end
		end)
	end
end

render = function()
	renderGen += 1
	local state = dailyState()
	for _, child in list:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	for _, child in bonusRow:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end

	if not state or type(state.Quests) ~= "table" then
		UIUtil.label({
			Text = "Les quêtes du jour se préparent…",
			TextColor3 = Colors.InkMuted,
			TextXAlignment = Enum.TextXAlignment.Center,
			Size = UDim2.new(1, 0, 0, 60),
			ZIndex = 5,
			Parent = list,
		})
		return
	end

	local done, total = 0, 0
	for i, progress in state.Quests do
		total += 1
		if (progress.Progress or 0) >= (progress.Target or 1) then
			done += 1
		end
		questCard(progress, i)
	end
	panel:SetSubtitle(string.format("%d / %d accomplies · nouvelles quêtes dans %s (UTC)", done, total, untilReset()))

	-- 3/3 bonus
	local allDone = total > 0 and done >= total
	local bonusClaimed = state.AllCompletedBonusClaimed == true
	UIUtil.label({
		Text = "Bonus des 3 quêtes",
		FontFace = Theme.Fonts.Title,
		TextSize = 19,
		TextColor3 = Colors.StardustGlow,
		Position = UDim2.fromOffset(18, 10),
		Size = UDim2.new(1, -220, 0, 24),
		ZIndex = 5,
		Parent = bonusRow,
	})
	local bonusLine: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(18, 38),
		Size = UDim2.new(1, -220, 0, 24),
		ZIndex = 5,
		Parent = bonusRow,
	}, {
		create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 8),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	create("TextLabel", {
		BackgroundTransparency = 1,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 22),
		FontFace = Theme.Fonts.Body,
		Text = string.format("%d / %d", done, total),
		TextColor3 = Colors.InkSoft,
		TextSize = 15,
		LayoutOrder = 1,
		ZIndex = 5,
		Parent = bonusLine,
	})
	local tag = Widgets.stardustTag(bonusLine, ALL_BONUS, 18, 5)
	tag.LayoutOrder = 2

	local bonusButton = Widgets.button({
		text = if bonusClaimed then "Obtenu" elseif allDone then "Réclamer le bonus" else "Verrouillé",
		variant = if allDone and not bonusClaimed then "primary" else "secondary",
		size = Vector2.new(190, 44),
		anchor = Vector2.new(1, 0.5),
		position = UDim2.new(1, -16, 0.5, 0),
		textSize = 15,
		parent = bonusRow,
		z = 6,
	})
	Widgets.setEnabled(bonusButton, allDone and not bonusClaimed)
	if allDone and not bonusClaimed then
		UIUtil.bindButton(bonusButton, function()
			claim({ claimAllBonus = true }, "Bonus des 3 quêtes")
		end)
	end
end

ClientState.DailyQuestsChanged:Connect(function(_state, newlyCompleted: { string })
	for _, questId in newlyCompleted do
		local quest = Config.DailyQuestsById and Config.DailyQuestsById[questId]
		Toast.show(string.format("Quête accomplie : %s ! Réclame ta récompense (J).", if quest then quest.Title else questId), "Rare", 4)
		Audio.PlayUI("Gain", 1.3)
	end
	if panel:IsOpen() then
		render()
	end
end)
ClientState.ProfileChanged:Connect(function()
	if panel:IsOpen() then
		render()
	end
end)
panel.Opened:Connect(render)

-- Live countdown in the subtitle while open.
task.spawn(function()
	while true do
		task.wait(1)
		if panel:IsOpen() then
			local state = dailyState()
			if state and type(state.Quests) == "table" then
				local done = 0
				for _, q in state.Quests do
					if (q.Progress or 0) >= (q.Target or 1) then
						done += 1
					end
				end
				panel:SetSubtitle(string.format("%d / %d accomplies · nouvelles quêtes dans %s (UTC)", done, #state.Quests, untilReset()))
			end
		end
	end
end)

UserInputService.InputBegan:Connect(function(input, processed)
	if processed or UserInputService:GetFocusedTextBox() then
		return
	end
	if input.KeyCode == Enum.KeyCode.J then
		Audio.PlayUI("Click")
		UIBus.TogglePanel:Fire("Quests")
	end
end)
