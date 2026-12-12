--!strict
--[[
	ASTREIA - UIBus
	Client-only event bus between HUD buttons, hotkeys and the panels built in
	later phases (Inventory, Constellation Index, Gacha). Panels register
	themselves; the HUD only fires intents, so it never depends on a panel
	existing yet.

		UIBus.TogglePanel:Fire("Inventory")
		UIBus.PanelStateChanged:Connect(function(name, isOpen) ... end)
		UIBus.StardustDenied:Fire()          -- shake the Stardust counter
		UIBus.Toast:Fire("Message", "Info")  -- see Toast.luau
]]

local Lighting = game:GetService("Lighting")
local TweenService = game:GetService("TweenService")

local Signal = require(script.Parent.Signal)
local Settings = require(script.Parent.Settings)

export type PanelName = "Inventory" | "Index" | "Gacha" | "Settings" | "Shop" | "Photo" | "Quests" | "Leaderboards" | "DailyLogin" | "RobuxShop" | "TradeHistory" | "Forge" | "Auras" | "Admin"
export type ToastKind = "Info" | "Success" | "Warning" | "Error" | "Rare"

local UIBus = {}

UIBus.TogglePanel = Signal.new() :: Signal.Signal<PanelName>
UIBus.OpenPanel = Signal.new() :: Signal.Signal<PanelName>
UIBus.CloseAllPanels = Signal.new() :: Signal.Signal<()>
-- Panels fire this so the HUD can highlight the matching button.
UIBus.PanelStateChanged = Signal.new() :: Signal.Signal<PanelName, boolean>

UIBus.StardustDenied = Signal.new() :: Signal.Signal<()>

-- Sparkles fly from a screen point (viewport pixels, as returned by
-- Camera:WorldToViewportPoint) into a HUD widget. kind: "Stardust" | "Index".
UIBus.FlyToHud = Signal.new() :: Signal.Signal<string, Vector2, Color3>

-- Fired by CatchMinigame when a catch ends: true = caught, false = escaped.
-- Drives the net swing (Equipment.client) and the companion's reaction.
UIBus.CatchFinished = Signal.new() :: Signal.Signal<boolean>
UIBus.Toast = Signal.new() :: Signal.Signal<string, ToastKind?>

-- Opens the floating Player Inspection card for the target UserId (Leaderboards,
-- HubPodiums, world click/tap, or proximity prompt).
UIBus.InspectPlayer = Signal.new() :: Signal.Signal<number>

-- True while a full-screen moment (catch minigame, gacha reveal) owns the screen.
-- The HUD fades its secondary widgets out when this is set.
UIBus.FocusModeChanged = Signal.new() :: Signal.Signal<boolean>

local focusOwners: { [string]: boolean } = {}

function UIBus.SetFocus(owner: string, active: boolean)
	local wasFocused = next(focusOwners) ~= nil
	focusOwners[owner] = if active then true else nil
	local isFocused = next(focusOwners) ~= nil
	if wasFocused ~= isFocused then
		UIBus.FocusModeChanged:Fire(isFocused)
	end
end

function UIBus.IsFocused(): boolean
	return next(focusOwners) ~= nil
end

-- ============================================================================
-- Unified modal BlurEffect (single Lighting post-process, zero panel-switch flash)
-- ============================================================================

UIBus.ModalOpenChanged = Signal.new() :: Signal.Signal<boolean>

local MODAL_BLUR_NAME = "AstreiaModalBlur"
local DEFAULT_BLUR_SIZE = 10
local BLUR_TWEEN_INFO = TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

local blurOwners: { [string]: number } = {}
local modalBlur: BlurEffect? = nil
local activeBlurTween: Tween? = nil
local blurGeneration = 0

function UIBus.IsModalOpen(): boolean
	return next(blurOwners) ~= nil
end

local function getExistingModalBlur(): BlurEffect?
	if modalBlur and modalBlur.Parent == Lighting then
		return modalBlur
	end
	local existing = Lighting:FindFirstChild(MODAL_BLUR_NAME)
	if existing and existing:IsA("BlurEffect") then
		modalBlur = existing
		return existing
	end
	return nil
end

local function ensureModalBlur(): BlurEffect
	local existing = getExistingModalBlur()
	if existing then
		return existing
	end
	local created = Instance.new("BlurEffect")
	created.Name = MODAL_BLUR_NAME
	created.Size = 0
	created.Enabled = false
	created.Parent = Lighting
	modalBlur = created
	return created
end

function UIBus.SetModalBlur(owner: string, active: boolean, targetSize: number?)
	local wasOpen = next(blurOwners) ~= nil
	if active then
		local size = if type(targetSize) == "number" and targetSize > 0 then targetSize else DEFAULT_BLUR_SIZE
		blurOwners[owner] = size
	else
		blurOwners[owner] = nil
	end
	local hasOwners = next(blurOwners) ~= nil
	if wasOpen ~= hasOwners then
		UIBus.ModalOpenChanged:Fire(hasOwners)
	end

	local maxSize = 0
	for _, size in blurOwners do
		if size > maxSize then
			maxSize = size
		end
	end

	blurGeneration += 1
	local currentGen = blurGeneration

	if activeBlurTween then
		activeBlurTween:Cancel()
		activeBlurTween = nil
	end

	if maxSize > 0 then
		local blur = ensureModalBlur()
		blur.Enabled = true
		if Settings.reducedMotion() then
			blur.Size = maxSize
		else
			local tween = TweenService:Create(blur, BLUR_TWEEN_INFO, { Size = maxSize })
			activeBlurTween = tween
			tween.Completed:Once(function()
				if activeBlurTween == tween then
					activeBlurTween = nil
				end
			end)
			tween:Play()
		end
	else
		local blur = getExistingModalBlur()
		if not blur then
			return
		end
		if Settings.reducedMotion() then
			blur.Size = 0
			blur.Enabled = false
		else
			local tween = TweenService:Create(blur, BLUR_TWEEN_INFO, { Size = 0 })
			activeBlurTween = tween
			tween.Completed:Once(function()
				if activeBlurTween == tween then
					activeBlurTween = nil
				end
				if currentGen == blurGeneration and next(blurOwners) == nil and blur.Parent then
					blur.Enabled = false
				end
			end)
			tween:Play()
		end
	end
end

return UIBus
