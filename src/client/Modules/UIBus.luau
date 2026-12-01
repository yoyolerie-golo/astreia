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

local Signal = require(script.Parent.Signal)

export type PanelName = "Inventory" | "Index" | "Gacha" | "Settings" | "Shop" | "Photo" | "Quests" | "Leaderboards" | "DailyLogin" | "RobuxShop" | "TradeHistory" | "Forge"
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

return UIBus
