--!strict
--[[
	ASTREIA - Toasts
	Soft notifications stacked under the weather card. Also maps the server's
	ERR_* codes to cozy French copy (NetworkContract §5).

		Toast.show("Approche-toi davantage de l'étoile", "Warning")
		Toast.fromError(response)   -- uses response.message, or the table below
]]

local Players = game:GetService("Players")

local Theme = require(script.Parent.Theme)
local UIUtil = require(script.Parent.UIUtil)
local Audio = require(script.Parent.Audio)
local UIBus = require(script.Parent.UIBus)

local create = UIUtil.create

local MAX_VISIBLE = 4
local DEFAULT_DURATION = 3.2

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

local KIND_COLORS: { [string]: Color3 } = {
	Info = Theme.Colors.Info,
	Success = Theme.Colors.Success,
	Warning = Theme.Colors.Warning,
	Error = Theme.Colors.Danger,
	Rare = Theme.Colors.Stardust,
}

local Toast = {}

local container: Frame? = nil

local function ensureContainer(): Frame
	if container and container.Parent then
		return container
	end

	local gui = create("ScreenGui", {
		Name = "AstreiaToasts",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		DisplayOrder = 50,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = Players.LocalPlayer:WaitForChild("PlayerGui"),
	})

	local canvas = create("Frame", {
		Name = "Canvas",
		BackgroundTransparency = 1,
		Parent = gui,
	})
	UIUtil.attachAutoScale(canvas)

	local list = create("Frame", {
		Name = "ToastList",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 1),
		-- Bottom centre, stacking upward: never over a panel/modal title nor
		-- the top-centre HUD stack (event bar, weather, compass, tutorial).
		Position = UDim2.new(0.5, 0, 1, -24),
		Size = UDim2.fromOffset(420, 300),
		Parent = canvas,
	}, {
		create("UIListLayout", {
			SortOrder = Enum.SortOrder.LayoutOrder,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			VerticalAlignment = Enum.VerticalAlignment.Bottom,
			Padding = UDim.new(0, 8),
		}),
	})

	container = list
	return list
end

local order = 0

function Toast.show(message: string, kind: UIBus.ToastKind?, duration: number?)
	local list = ensureContainer()
	local accent = KIND_COLORS[kind or "Info"] or Theme.Colors.Info
	order += 1

	-- Drop the oldest when too many stack up.
	local existing = {}
	for _, child in list:GetChildren() do
		if child:IsA("Frame") then
			table.insert(existing, child)
		end
	end
	if #existing >= MAX_VISIBLE then
		table.sort(existing, function(a, b)
			return a.LayoutOrder < b.LayoutOrder
		end)
		existing[1]:Destroy()
	end

	local holder = create("Frame", {
		Name = "Toast",
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(420, 44),
		LayoutOrder = order,
		Parent = list,
	})

	local wrapper, face = UIUtil.glassPanel({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		Parent = holder,
	})
	local stroke = face:FindFirstChildOfClass("UIStroke")
	if stroke then
		stroke.Color = accent
	end

	create("Frame", {
		Name = "Accent",
		BackgroundColor3 = accent,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 12, 0.5, 0),
		Size = UDim2.fromOffset(8, 8),
		ZIndex = 2,
		Parent = face,
	}, { UIUtil.corner(UDim.new(1, 0)) })

	local text = UIUtil.label({
		Name = "Message",
		Text = message,
		TextColor3 = Theme.Colors.Ink,
		TextSize = 17,
		TextWrapped = true,
		Position = UDim2.fromOffset(30, 0),
		Size = UDim2.new(1, -42, 1, 0),
		ZIndex = 2,
		Parent = face,
	})

	-- Pop in from slightly above.
	local scale = create("UIScale", { Scale = 0.85, Parent = wrapper })
	wrapper.Position = UDim2.new(0.5, 0, 0.5, -10)
	face.BackgroundTransparency = 1
	text.TextTransparency = 1
	UIUtil.tween(scale, Theme.Motion.Pop, { Scale = 1 })
	UIUtil.tween(wrapper, Theme.Motion.Normal, { Position = UDim2.fromScale(0.5, 0.5) })
	UIUtil.tween(face, Theme.Motion.Normal, { BackgroundTransparency = Theme.PANEL_TRANSPARENCY })
	UIUtil.tween(text, Theme.Motion.Normal, { TextTransparency = 0 })

	Audio.PlayUI(if kind == "Error" or kind == "Warning" then "Denied" else "Toast")

	task.delay(duration or DEFAULT_DURATION, function()
		if not holder.Parent then
			return
		end
		UIUtil.tween(text, Theme.Motion.Normal, { TextTransparency = 1 })
		UIUtil.tween(face, Theme.Motion.Normal, { BackgroundTransparency = 1 })
		local shadow = wrapper:FindFirstChild("Shadow") :: Frame?
		if shadow then
			UIUtil.tween(shadow, Theme.Motion.Normal, { BackgroundTransparency = 1 })
		end
		if stroke then
			UIUtil.tween(stroke, Theme.Motion.Normal, { Transparency = 1 })
		end
		local shrink = UIUtil.tween(holder, Theme.Motion.Normal, { Size = UDim2.fromOffset(420, 0) })
		shrink.Completed:Once(function()
			holder:Destroy()
		end)
	end)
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

return Toast
