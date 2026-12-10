--!strict
--[[
	ASTREIA - Leaderboards & social roster (V2, Domain G)
	L key or the HUD "Classements" button (UIBus "Leaderboards").

	Tabs:
	  Stardust / Rareté / Index -> GetLeaderboards (server cache, 2 s cooldown)
	  Présents                  -> GetSocialRoster (players on this server:
	                               title, aura, companion, Codex progress)
	The local player's row is highlighted.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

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

local MEDALS = { Color3.fromRGB(255, 214, 110), Color3.fromRGB(210, 220, 240), Color3.fromRGB(226, 150, 96) }
local REFRESH_COOLDOWN = 2.2

ClientState.Start()

local panel = Panel.new({
	name = "Leaderboards",
	title = "Tableau des Veilleurs",
	subtitle = "",
	size = Vector2.new(700, 560),
	accent = Colors.Stardust,
})
local body = panel.body

type Tab = "Stardust" | "Rarity" | "Index" | "Roster"
local TAB_LABELS: { { any } } = {
	{ "Stardust", "Stardust" },
	{ "Rarity", "Rareté" },
	{ "Index", "Codex" },
	{ "Roster", "Présents" },
}
local currentTab: Tab = "Stardust"
local snapshot: any = nil
local roster: any = nil
local lastFetch = -math.huge
local loading = false

local tabRow: Frame = create("Frame", {
	BackgroundTransparency = 1,
	Size = UDim2.new(1, -150, 0, 36),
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

local refreshButton = Widgets.button({
	text = "Actualiser",
	size = Vector2.new(130, 34),
	anchor = Vector2.new(1, 0),
	position = UDim2.new(1, 0, 0, 1),
	textSize = 14,
	parent = body,
})

local list: ScrollingFrame = create("ScrollingFrame", {
	Name = "List",
	BackgroundColor3 = Colors.Shadow,
	BackgroundTransparency = 0.6,
	BorderSizePixel = 0,
	Position = UDim2.fromOffset(0, 46),
	Size = UDim2.new(1, 0, 1, -46),
	CanvasSize = UDim2.fromOffset(0, 0),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
	ScrollBarThickness = 5,
	ScrollBarImageColor3 = Colors.Stroke,
	ZIndex = 4,
	Parent = body,
}, {
	UIUtil.corner(UDim.new(0, 12)),
	UIUtil.padding(10),
	create("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }),
})

local render: () -> ()

local function clearList()
	for _, child in list:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
end

local function message(text: string)
	UIUtil.label({
		Text = text,
		TextColor3 = Colors.InkMuted,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextWrapped = true,
		Size = UDim2.new(1, 0, 0, 60),
		ZIndex = 5,
		Parent = list,
	})
end

local function row(order: number, rank: number?, name: string, detail: string?, score: string, isMe: boolean, accent: Color3?, userId: number?)
	local clickable = type(userId) == "number" and userId > 0
	local baseBg = if isMe then Color3.fromRGB(120, 90, 40) else Colors.PanelTop
	local baseBgTrans = if isMe then 0.35 else 0.45
	local hoverBg = if isMe then Color3.fromRGB(142, 108, 48) else Colors.PanelHover
	local baseStrokeColor = if isMe then Colors.Stardust else Colors.StrokeSoft
	local baseStrokeTrans = if isMe then 0.1 else 0.7

	local stroke = UIUtil.stroke(baseStrokeColor, baseStrokeTrans)
	local frame: TextButton = create("TextButton", {
		AutoButtonColor = false,
		Active = clickable,
		Text = "",
		BackgroundColor3 = baseBg,
		BackgroundTransparency = baseBgTrans,
		Size = UDim2.new(1, 0, 0, 46),
		LayoutOrder = order,
		ZIndex = 5,
		Parent = list,
	}, { UIUtil.corner(UDim.new(0, 10)), stroke })

	if rank then
		local medal = MEDALS[rank]
		create("TextLabel", {
			BackgroundColor3 = medal or Colors.Panel,
			BackgroundTransparency = if medal then 0 else 0.3,
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(0, 10, 0.5, 0),
			Size = UDim2.fromOffset(32, 32),
			FontFace = Theme.Fonts.Number,
			Text = tostring(rank),
			TextColor3 = if medal then Colors.InkOnLight else Colors.Ink,
			TextSize = 16,
			ZIndex = 6,
			Parent = frame,
		}, { UIUtil.corner(UDim.new(1, 0)) })
	end
	UIUtil.label({
		Text = name,
		FontFace = Theme.Fonts.BodyBold,
		TextSize = 16,
		TextColor3 = accent or Colors.Ink,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(52, if detail then 4 else 0),
		Size = UDim2.new(1, -230, 0, if detail then 22 else 46),
		ZIndex = 6,
		Parent = frame,
	})
	if detail then
		UIUtil.label({
			Text = detail,
			TextSize = 12,
			TextColor3 = Colors.InkSoft,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Position = UDim2.fromOffset(52, 25),
			Size = UDim2.new(1, -230, 0, 16),
			ZIndex = 6,
			Parent = frame,
		})
	end
	local scoreLabel = UIUtil.label({
		Text = score,
		FontFace = Theme.Fonts.Number,
		TextSize = 17,
		TextColor3 = Colors.Stardust,
		TextXAlignment = Enum.TextXAlignment.Right,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -14, 0, 0),
		Size = UDim2.new(0, 170, 1, 0),
		ZIndex = 6,
		Parent = frame,
	})

	if clickable then
		local inspectHint: TextLabel = create("TextLabel", {
			Name = "InspectHint",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(1, 1),
			Position = UDim2.new(1, -14, 1, -3),
			Size = UDim2.fromOffset(110, 13),
			FontFace = Theme.DS.Fonts.Body,
			Text = "Inspecter",
			TextColor3 = Theme.DS.Colors.Gold,
			TextSize = 10,
			TextXAlignment = Enum.TextXAlignment.Right,
			Visible = false,
			ZIndex = 7,
			Parent = frame,
		})
		frame.MouseEnter:Connect(function()
			frame.BackgroundColor3 = hoverBg
			frame.BackgroundTransparency = math.max(0.18, baseBgTrans - 0.16)
			stroke.Color = Theme.DS.Colors.Gold
			stroke.Transparency = 0.1
			scoreLabel.Position = UDim2.new(1, -14, 0, -5)
			inspectHint.Visible = true
			Audio.PlayUI("Hover")
		end)
		frame.MouseLeave:Connect(function()
			frame.BackgroundColor3 = baseBg
			frame.BackgroundTransparency = baseBgTrans
			stroke.Color = baseStrokeColor
			stroke.Transparency = baseStrokeTrans
			scoreLabel.Position = UDim2.new(1, -14, 0, 0)
			inspectHint.Visible = false
		end)
		frame.Activated:Connect(function()
			Audio.PlayUI("Click")
			UIBus.InspectPlayer:Fire(userId :: number)
		end)
	end
end

local function fetch(force: boolean)
	if loading then
		return
	end
	if not force and os.clock() - lastFetch < 30 and snapshot then
		return
	end
	if os.clock() - lastFetch < REFRESH_COOLDOWN then
		return
	end
	loading = true
	lastFetch = os.clock()
	render()
	local boards = Net.invoke("GetLeaderboards", nil, 10)
	if boards.ok and boards.data then
		snapshot = boards.data
	elseif not boards.ok then
		Toast.fromError(boards)
	end
	local social = Net.invoke("GetSocialRoster", nil, 10)
	if social.ok and social.data then
		roster = social.data
	end
	loading = false
	render()
end

render = function()
	for key, button in tabButtons do
		button.BackgroundColor3 = if key == currentTab then Color3.fromRGB(150, 110, 40) else Colors.PanelHover
	end
	clearList()
	local me = Players.LocalPlayer.UserId

	if currentTab == "Roster" then
		local count = #Players:GetPlayers()
		panel:SetSubtitle(string.format("%d veilleur%s sur ce serveur • Cliquer pour inspecter", count, if count > 1 then "s" else ""))
		if not roster or type(roster.players) ~= "table" then
			message(if loading then "Lecture des étoiles…" else "Aucune donnée pour l'instant.")
			return
		end
		local players = table.clone(roster.players)
		table.sort(players, function(a, b)
			return (a.discoveredCount or 0) > (b.discoveredCount or 0)
		end)
		for i, entry in players do
			local title = entry.titleId and Config.TitlesById and Config.TitlesById[entry.titleId]
			local aura = entry.auraStarId and Config.StarsById[entry.auraStarId]
			local companion = entry.companionStarId and Config.StarsById[entry.companionStarId]
			local rarity = Config.Rarities[math.clamp(entry.bestRarityOrder or 1, 1, #Config.Rarities)]
			local parts = {}
			if title then
				table.insert(parts, title.DisplayName)
			end
			if aura then
				table.insert(parts, "Aura " .. aura.DisplayName)
			end
			if companion then
				table.insert(parts, "Compagnon " .. companion.DisplayName)
			end
			row(
				i,
				nil,
				tostring(entry.displayName),
				if #parts > 0 then table.concat(parts, " • ") else "Veilleur",
				string.format("%d/%d • %s", entry.discoveredCount or 0, #Config.Stars, if rarity then rarity.DisplayName else "-"),
				entry.userId == me,
				if title then title.Color else nil,
				entry.userId
			)
		end
		return
	end

	if not snapshot then
		panel:SetSubtitle("Cliquer pour inspecter")
		message(if loading then "Lecture des constellations…" else "Classements indisponibles pour l'instant.")
		return
	end
	local age = math.max(0, math.floor(ClientState.Now() - (snapshot.updatedAt or ClientState.Now())))
	local ageText = if age < 60 then string.format("Mis à jour il y a %d s", age) else string.format("Mis à jour il y a %d min", age // 60)
	panel:SetSubtitle(ageText .. " • Cliquer pour inspecter")
	local entries = if currentTab == "Stardust" then snapshot.stardust elseif currentTab == "Rarity" then snapshot.rarity else snapshot.index
	if type(entries) ~= "table" or #entries == 0 then
		message("Personne n'a encore brillé ici… sois le premier !")
		return
	end
	for i, entry in entries do
		row(i, entry.rank or i, tostring(entry.displayName), nil, tostring(entry.label or entry.score), entry.userId == me, nil, entry.userId)
	end
end

for i, spec in TAB_LABELS do
	local key = spec[1] :: Tab
	local button = Widgets.button({
		text = spec[2],
		size = Vector2.new(118, 34),
		textSize = 14,
		layoutOrder = i,
		parent = tabRow,
	})
	tabButtons[key] = button
	UIUtil.bindButton(button, function()
		currentTab = key
		render()
	end)
end

UIUtil.bindButton(refreshButton, function()
	if os.clock() - lastFetch < REFRESH_COOLDOWN then
		Toast.show("Patiente un instant avant d'actualiser.", "Info", 1.5)
		return
	end
	task.spawn(fetch, true)
end)

panel.Opened:Connect(function()
	render()
	task.spawn(fetch, false)
end)

-- Note: le raccourci clavier L est géré centralement par HUD.client.luau (toggleMenuPanel("Leaderboards"))
-- pour garantir la fermeture mutuelle avec les autres panneaux sans double déclenchement.
