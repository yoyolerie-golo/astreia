--!strict
--[[
	ASTREIA - Unified Top-Center Toast Queue
	Single-slot sequential notification queue positioned cleanly beneath the
	compass / RitualHUD stack via PlayerGui attribute `AstreiaTopStackBottom`.
	Guarantees zero overlap between zone names, Comets, Ritual milestones,
	weather transitions, errors, and reward notifications.

		Toast.show("Approche-toi davantage de l'étoile", "Warning")
		Toast.fromError(response)
]]

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")

local Theme = require(script.Parent.Theme)
local UIUtil = require(script.Parent.UIUtil)
local Audio = require(script.Parent.Audio)
local UIBus = require(script.Parent.UIBus)
local Settings = require(script.Parent.Settings)

local create = UIUtil.create
local D = Theme.DS.Colors
local DSF = Theme.DS.Fonts

local NIGHT_BG = Color3.fromHex("#0D152B")
local GOLD_BORDER = Color3.fromHex("#E6C27A")
local IVORY_TEXT = Color3.fromHex("#F5F0E6")

local DEFAULT_DURATION = 3.0
local BURST_MAX_DURATION = 1.85
local MAX_QUEUE = 8
local TOAST_WIDTH = 368
local TOAST_MIN_HEIGHT = 34
local FALLBACK_TOP_OFFSET = 76
local MODAL_TOP_PADDING = 10
local DISPLAY_ORDER_CRITICAL = 55
local DISPLAY_ORDER_WORLD = 24
local REVEAL_ATTRIBUTE = "AstreiaRevealActive"
local TOP_STACK_ATTRIBUTE = "AstreiaTopStackBottom"

local ERROR_COPY: { [string]: string } = {
	ERR_PROFILE_NOT_LOADED = "Ton carnet d'étoiles se charge encore…",
	ERR_STAR_NOT_FOUND = "Cette étoile s'est déjà dissipée.",
	ERR_STAR_UNAVAILABLE = "Un autre veilleur capture cette étoile.",
	ERR_OUT_OF_RANGE = "Approche-toi davantage de l'étoile.",
	ERR_ALREADY_CATCHING = "Tu captures déjà une étoile.",
	ERR_SESSION_EXPIRED = "L'étoile s'est envolée…",
	ERR_INSUFFICIENT_STARDUST = "Pas assez de Stardust.",
	ERR_INVENTORY_FULL = "Ton sac d'étoiles est plein. Vends-en quelques-unes !",
	ERR_ALREADY_OWNED = "Tu possèdes déjà cet objet.",
	ERR_NOT_OWNED = "Tu n'as pas encore débloqué cela.",
	ERR_STAR_LOCKED = "Déverrouille cette étoile avant de la vendre.",
	ERR_NO_STARS_TO_SELL = "Aucune étoile vendable dans ton sac.",
	ERR_INTERNAL = "Une perturbation stellaire est survenue.",
	-- V2
	ERR_QUEST_NOT_FOUND = "Cette quête n'est plus active aujourd'hui.",
	ERR_QUEST_INCOMPLETE = "Termine d'abord l'objectif de la quête.",
	ERR_QUEST_ALREADY_CLAIMED = "Récompense déjà réclamée.",
	ERR_MILESTONE_LOCKED = "Découvre encore quelques étoiles pour ce palier.",
	ERR_MILESTONE_ALREADY_CLAIMED = "Palier déjà obtenu.",
	ERR_PRODUCT_NOT_CONFIGURED = "Produit bientôt disponible !",
	ERR_RATE_LIMITED = "Doucement, veilleur… réessaie dans un instant.",
	ERR_AUTO_ROLL_LOCKED = "L'Auto-Roll nécessite le Gamepass dédié.",
	-- V7
	ERR_FRAGMENT_NOT_FOUND = "Ce fragment d'histoire est introuvable.",
	ERR_FRAGMENT_ALREADY_FOUND = "Tu as déjà recueilli ce fragment d'histoire.",
}

-- Codes the contract says to ignore silently or only log.
local SILENT_CODES: { [string]: boolean } = {
	ERR_COOLDOWN_ACTIVE = true,
	ERR_INVALID_PAYLOAD = true,
	ERR_INVALID_EQUIPMENT = true,
	ERR_INVALID_AURA = true,
	ERR_INVALID_COUNT = true,
	ERR_MILESTONE_NOT_FOUND = true,
	ERR_INVALID_TITLE = true,
	ERR_INVALID_PRODUCT = true,
}

local KIND_ACCENTS: { [string]: Color3 } = {
	Info = GOLD_BORDER,
	Success = D.Claimed,
	Warning = Theme.Colors.Warning,
	Error = D.Danger,
	Rare = D.GoldBright,
}

type QueueItem = {
	message: string,
	kind: UIBus.ToastKind?,
	duration: number?,
}

local Toast = {}

local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
local hostGui: ScreenGui? = nil
local hostFrame: Frame? = nil
local hostScale: UIScale? = nil
local queue: { QueueItem } = {}
local activeItem: QueueItem? = nil
local activeCard: CanvasGroup? = nil
local pumping = false

local function isCriticalKind(kind: UIBus.ToastKind?): boolean
	return kind == "Error" or kind == "Warning" or kind == "Success"
end

local function revealActive(): boolean
	return playerGui:GetAttribute(REVEAL_ATTRIBUTE) == true
end

local function hasDisplayableQueued(): boolean
	if #queue == 0 or revealActive() then
		return false
	end
	if not UIBus.IsModalOpen() then
		return true
	end
	for _, queued in ipairs(queue) do
		if isCriticalKind(queued.kind) then
			return true
		end
	end
	return false
end

local function popNextDisplayableItem(): QueueItem?
	if #queue == 0 or revealActive() then
		return nil
	end
	if not UIBus.IsModalOpen() then
		return table.remove(queue, 1)
	end
	for i, queued in ipairs(queue) do
		if isCriticalKind(queued.kind) then
			return table.remove(queue, i)
		end
	end
	return nil
end

local function computeTopY(): number
	local scale = if hostScale and hostScale.Scale > 0.01 then hostScale.Scale else 1
	if UIBus.IsModalOpen() then
		local insetY = GuiService:GetGuiInset().Y
		return math.round(insetY / scale) + MODAL_TOP_PADDING
	end
	local stackBottom = playerGui:GetAttribute(TOP_STACK_ATTRIBUTE)
	if type(stackBottom) == "number" and stackBottom > 0 then
		return math.round(stackBottom / scale) + 8
	end
	local insetY = GuiService:GetGuiInset().Y
	return math.round(insetY / scale) + FALLBACK_TOP_OFFSET
end

local function updateHostPosition(animate: boolean)
	local host = hostFrame
	if not host or not host.Parent then
		return
	end
	local target = UDim2.new(0.5, 0, 0, computeTopY())
	if animate and not Settings.reducedMotion() then
		UIUtil.tween(host, Theme.Motion.Normal, { Position = target })
	else
		host.Position = target
	end
end

local function ensureHost(): Frame
	if hostFrame and hostFrame.Parent then
		return hostFrame
	end

	local gui: ScreenGui = create("ScreenGui", {
		Name = "AstreiaToasts",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = DISPLAY_ORDER_CRITICAL,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = playerGui,
	})
	hostGui = gui

	local canvas: Frame = create("Frame", {
		Name = "Canvas",
		BackgroundTransparency = 1,
		Parent = gui,
	})
	local scale = UIUtil.attachAutoScale(canvas)
	hostScale = scale

	local host: Frame = create("Frame", {
		Name = "ToastHost",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, computeTopY()),
		Size = UDim2.fromOffset(TOAST_WIDTH, 76),
		Parent = canvas,
	})

	scale:GetPropertyChangedSignal("Scale"):Connect(function()
		updateHostPosition(false)
	end)

	hostFrame = host
	updateHostPosition(false)
	return host
end

playerGui:GetAttributeChangedSignal(TOP_STACK_ATTRIBUTE):Connect(function()
	updateHostPosition(true)
end)

GuiService:GetPropertyChangedSignal("TopbarInset"):Connect(function()
	updateHostPosition(false)
end)

-- Plays a single toast inside the unified top-center slot.
-- Returns false if interrupted before being read (caller re-queues it).
local function displayOne(item: QueueItem): boolean
	local host = ensureHost()
	local kind = item.kind or "Info"
	local critical = isCriticalKind(item.kind)
	if hostGui then
		hostGui.DisplayOrder = if critical then DISPLAY_ORDER_CRITICAL else DISPLAY_ORDER_WORLD
	end
	updateHostPosition(false)

	local accent = KIND_ACCENTS[kind] or GOLD_BORDER
	local reduced = Settings.reducedMotion()

	local card: CanvasGroup = create("CanvasGroup", {
		Name = "ToastCard",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, if reduced then 0 else -8),
		Size = UDim2.fromOffset(TOAST_WIDTH, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		GroupTransparency = 1,
		ZIndex = 5,
		Parent = host,
	})
	activeCard = card

	local face: Frame = create("Frame", {
		Name = "Face",
		BackgroundColor3 = NIGHT_BG,
		BackgroundTransparency = 0.14,
		Size = UDim2.fromOffset(TOAST_WIDTH, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		ZIndex = 5,
		Parent = card,
	}, {
		create("UISizeConstraint", { MinSize = Vector2.new(TOAST_WIDTH, TOAST_MIN_HEIGHT) }),
		create("UICorner", { CornerRadius = UDim.new(0, 8) }),
		create("UIStroke", {
			Color = accent,
			Thickness = 1.5,
			Transparency = 0.15,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
		create("UIPadding", {
			PaddingLeft = UDim.new(0, 12),
			PaddingRight = UDim.new(0, 12),
			PaddingTop = UDim.new(0, 7),
			PaddingBottom = UDim.new(0, 7),
		}),
	})

	create("Frame", {
		Name = "Diamond",
		BackgroundColor3 = accent,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 2, 0.5, 0),
		Size = UDim2.fromOffset(7, 7),
		Rotation = 45,
		ZIndex = 6,
		Parent = face,
	})

	create("TextLabel", {
		Name = "Message",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(18, 0),
		Size = UDim2.new(1, -18, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		FontFace = DSF.BodyBold,
		Text = item.message,
		TextColor3 = IVORY_TEXT,
		TextSize = 13,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Center,
		ZIndex = 6,
		Parent = face,
	})

	Audio.PlayUI(if kind == "Error" or kind == "Warning" then "Denied" else "Toast")

	if reduced then
		card.Position = UDim2.new(0.5, 0, 0, 0)
		card.GroupTransparency = 0
	else
		UIUtil.tween(card, Theme.Motion.Normal, {
			Position = UDim2.new(0.5, 0, 0, 0),
			GroupTransparency = 0,
		})
	end

	local fullDuration = math.clamp(item.duration or DEFAULT_DURATION, 1.0, 6.0)
	local startedAt = os.clock()
	while true do
		if revealActive() then
			if card.Parent then
				card:Destroy()
			end
			if activeCard == card then
				activeCard = nil
			end
			return false
		end
		if not critical and UIBus.IsModalOpen() then
			if card.Parent then
				card:Destroy()
			end
			if activeCard == card then
				activeCard = nil
			end
			-- Re-queue only if the modal opened before the player had time to read it.
			return (os.clock() - startedAt) >= 1.2
		end
		local elapsed = os.clock() - startedAt
		-- Drain briskly if another displayable notification is waiting in the queue.
		local targetDuration = if hasDisplayableQueued() then math.min(fullDuration, BURST_MAX_DURATION) else fullDuration
		if elapsed >= targetDuration then
			break
		end
		task.wait(0.08)
	end

	if not card.Parent then
		if activeCard == card then
			activeCard = nil
		end
		return true
	end

	if not reduced then
		local outTween = UIUtil.tween(card, TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
			Position = UDim2.new(0.5, 0, 0, -6),
			GroupTransparency = 1,
		})
		outTween.Completed:Wait()
	end

	if card.Parent then
		card:Destroy()
	end
	if activeCard == card then
		activeCard = nil
	end
	return true
end

local function pumpQueue()
	if pumping then
		return
	end
	if not hasDisplayableQueued() then
		return
	end
	pumping = true
	task.spawn(function()
		while #queue > 0 do
			if revealActive() then
				while revealActive() do
					playerGui:GetAttributeChangedSignal(REVEAL_ATTRIBUTE):Wait()
				end
				task.wait(0.15)
			end
			local nextItem = popNextDisplayableItem()
			if not nextItem then
				break
			end
			activeItem = nextItem
			local completed = displayOne(nextItem)
			activeItem = nil
			if not completed then
				-- Put back at the front so nothing is dropped during a reveal or modal open.
				table.insert(queue, 1, nextItem)
			elseif hasDisplayableQueued() then
				task.wait(0.06)
			end
		end
		pumping = false
		if hasDisplayableQueued() then
			pumpQueue()
		end
	end)
end

function Toast.show(message: string, kind: UIBus.ToastKind?, duration: number?)
	if type(message) ~= "string" or message == "" then
		return
	end
	-- Avoid back-to-back duplicate spam.
	if activeItem and activeItem.message == message then
		return
	end
	local tail = queue[#queue]
	if tail and tail.message == message then
		return
	end

	-- Keep queue bounded: drop oldest non-critical toast first if full.
	if #queue >= MAX_QUEUE then
		local dropped = false
		for i, queued in ipairs(queue) do
			if (queued.kind or "Info") == "Info" then
				table.remove(queue, i)
				dropped = true
				break
			end
		end
		if not dropped then
			for i, queued in ipairs(queue) do
				if not isCriticalKind(queued.kind) then
					table.remove(queue, i)
					dropped = true
					break
				end
			end
		end
		if not dropped then
			table.remove(queue, 1)
		end
	end

	table.insert(queue, {
		message = message,
		kind = kind,
		duration = duration,
	})
	pumpQueue()
end

-- Shows the right toast for a failed ApiResponse. Returns true if one was shown.
function Toast.fromError(response: { ok: boolean, errorCode: string?, message: string? }): boolean
	if response.ok then
		return false
	end
	local code = response.errorCode or "ERR_INTERNAL"
	if SILENT_CODES[code] then
		if code ~= "ERR_COOLDOWN_ACTIVE" then
			warn("[ASTREIA] " .. code .. " " .. tostring(response.message))
		end
		return false
	end
	if code == "ERR_INSUFFICIENT_STARDUST" then
		UIBus.StardustDenied:Fire()
	end
	Toast.show(response.message or ERROR_COPY[code] or ERROR_COPY.ERR_INTERNAL, "Warning")
	return true
end

-- Anything in the client can also toast through the bus.
UIBus.Toast:Connect(function(message: string, kind: UIBus.ToastKind?)
	Toast.show(message, kind)
end)

UIBus.ModalOpenChanged:Connect(function(modalOpen: boolean)
	if modalOpen then
		if activeItem and not isCriticalKind(activeItem.kind) then
			if hostGui then
				hostGui.DisplayOrder = DISPLAY_ORDER_WORLD
			end
			if activeCard and activeCard.Parent then
				activeCard.Visible = false
			end
		else
			updateHostPosition(true)
		end
	else
		updateHostPosition(true)
		if #queue > 0 and not revealActive() then
			task.delay(0.15, function()
				if hasDisplayableQueued() then
					pumpQueue()
				end
			end)
		end
	end
end)

playerGui:GetAttributeChangedSignal(REVEAL_ATTRIBUTE):Connect(function()
	if not revealActive() and hasDisplayableQueued() then
		pumpQueue()
	end
end)

return Toast
