--!strict
--[[
	ASTREIA - In-Game Admin Panel (Creator & Authorized Admins Only)
	Creates ZERO UI for normal players. Only activates when the server sets the
	replicated attribute Player.AstreiaIsAdmin == true (Studio, place creator, or
	Config.AdminUserIds). Every action is still strictly re-verified on the server
	inside AdminCommands.server.luau (RequestAdminAction).

	Access (admins only):
	  - Compact "ADMIN" gold-bordered pill right of the top-left Emotes button (X=290, Y=23)
	  - Keyboard shortcut F8 on desktop
	StarterPlayer.StarterPlayerScripts.Client.AdminPanelUI
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
local Types = require(Shared:WaitForChild("Types"))

local Modules = script.Parent:WaitForChild("Modules")
local Theme = require(Modules:WaitForChild("Theme"))
local UIUtil = require(Modules:WaitForChild("UIUtil"))
local UIBus = require(Modules:WaitForChild("UIBus"))
local Panel = require(Modules:WaitForChild("Panel"))
local Toast = require(Modules:WaitForChild("Toast"))
local Audio = require(Modules:WaitForChild("Audio"))

local create = UIUtil.create
local DS = Theme.DS
local D = DS.Colors
local DSF = DS.Fonts

local ADMIN_ATTRIBUTE = "AstreiaIsAdmin"
local NIGHT_BG = Color3.fromRGB(13, 21, 43)
local NIGHT_CARD = Color3.fromRGB(19, 30, 58)
local GOLD_BORDER = Color3.fromRGB(230, 194, 122)
local GOLD_DARK = Color3.fromRGB(198, 157, 82)
local GOLD_TEXT = Color3.fromRGB(255, 232, 178)
local DARK_TEXT = Color3.fromRGB(16, 22, 42)
local TEXT_MAIN = Color3.fromRGB(242, 246, 255)
local TEXT_MUTED = Color3.fromRGB(166, 184, 218)

local localPlayer = Players.LocalPlayer
local isTouchOnly = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

local initialized = false

type ButtonDef = {
	label: string,
	action: string,
	args: { [string]: any }?,
	primary: boolean?,
	accent: Color3?,
}

type SectionDef = {
	title: string,
	subtitle: string,
	buttons: { ButtonDef },
}

local SECTIONS: { SectionDef } = {
	{
		title = "Boosts & Ressources",
		subtitle = "Applique instantanément tes boosts de Chance, Stardust et événements",
		buttons = {
			{ label = "Luck x5 (10 min)", action = "boost_luck", args = { mult = 5, duration = 600 }, primary = true },
			{ label = "Luck x20 (30 min)", action = "boost_luck", args = { mult = 20, duration = 1800 }, primary = true },
			{ label = "+100 000 Stardust", action = "add_stardust", args = { amount = 100000 }, primary = true },
			{ label = "+1 000 000 Stardust", action = "add_stardust", args = { amount = 1000000 } },
			{ label = "Heure Dorée (x2)", action = "golden_hour", args = { duration = 900 } },
			{ label = "Rituel Coop (x4 Luck)", action = "trigger_ritual" },
			{ label = "Streak Perfect x10", action = "set_streak", args = { streak = 10 } },
		},
	},
	{
		title = "Auras Célestes (Modèles 3D)",
		subtitle = "Débloque définitivement ou équipe en 1 clic n'importe laquelle des 7 auras",
		buttons = {
			{ label = "Débloquer les 7 Auras", action = "unlock_all_auras", primary = true },
			{ label = "Phalène d'Argent", action = "equip_aura", args = { auraId = "SilverMoth" }, accent = Color3.fromRGB(145, 205, 255) },
			{ label = "Pétales Lune de Sang", action = "equip_aura", args = { auraId = "BloodPetals" }, accent = Color3.fromRGB(238, 108, 146) },
			{ label = "Baleine d'Aurore", action = "equip_aura", args = { auraId = "AuroraWhale" }, accent = Color3.fromRGB(92, 232, 214) },
			{ label = "Sillage Grande Comète", action = "equip_aura", args = { auraId = "GreatCometWake" }, accent = Color3.fromRGB(246, 206, 118) },
			{ label = "Manteau de Minuit", action = "equip_aura", args = { auraId = "MidnightMantle" }, accent = Color3.fromRGB(162, 134, 255) },
			{ label = "Horloge Astrale", action = "equip_aura", args = { auraId = "AstralClock" }, accent = Color3.fromRGB(244, 198, 114) },
			{ label = "Loup du Firmament", action = "equip_aura", args = { auraId = "FirmamentWolf" }, accent = Color3.fromRGB(255, 168, 224) },
			{ label = "Retirer l'Aura", action = "equip_aura", args = { auraId = "" } },
		},
	},
	{
		title = "Étoiles Légendaires, Mythiques & Codex",
		subtitle = "Obtiens les étoiles les plus rares, allume toutes les constellations ou invoque une pluie",
		buttons = {
			{ label = "Cœur d'Astreia (Mythique)", action = "drop_star", args = { starId = "AstreiaHeart", mutationId = "Celestial" }, primary = true },
			{ label = "Souveraine Astrale (Lég.)", action = "drop_star", args = { starId = "AstralSovereign", mutationId = "Celestial" }, accent = Color3.fromRGB(246, 202, 112) },
			{ label = "Couronne d'Éclipse (Lég.)", action = "drop_star", args = { starId = "EclipseCrown", mutationId = "Prismatic" }, accent = Color3.fromRGB(246, 202, 112) },
			{ label = "Zénith Écarlate (Secrète)", action = "drop_star", args = { starId = "CrimsonZenith", mutationId = "Celestial" }, accent = Color3.fromRGB(242, 108, 140) },
			{ label = "Tout le Codex (14/14)", action = "unlock_all_codex", primary = true },
			{ label = "Carnet Lore (10/10)", action = "unlock_all_lore" },
			{ label = "Pluie de 10 Étoiles", action = "star_burst", args = { count = 10 } },
		},
	},
	{
		title = "Météo, Comète & Téléportations",
		subtitle = "Contrôle la météo du serveur ou téléporte-toi sur les points d'intérêt",
		buttons = {
			{ label = "Aurore Boréale", action = "set_weather", args = { weatherId = "AuroraBorealis", duration = 300 }, accent = Color3.fromRGB(92, 232, 214) },
			{ label = "Pluie de Météores", action = "set_weather", args = { weatherId = "MeteorShower", duration = 300 }, accent = Color3.fromRGB(244, 206, 120) },
			{ label = "Lune de Sang", action = "set_weather", args = { weatherId = "BloodMoon", duration = 300 }, accent = Color3.fromRGB(238, 108, 146) },
			{ label = "Crépuscule Paisible", action = "set_weather", args = { weatherId = "TwilightCalm", duration = 300 } },
			{ label = "Invoquer Comète", action = "spawn_comet", primary = true },
			{ label = "TP Sanctuaire", action = "teleport", args = { target = "SanctuaryIsle" } },
			{ label = "TP Atoll", action = "teleport", args = { target = "WhisperingAtoll" } },
			{ label = "TP Flèche Céleste", action = "teleport", args = { target = "CelestialSpire" } },
			{ label = "TP Télescope", action = "teleport", args = { target = "Telescope" } },
			{ label = "TP Portail", action = "teleport", args = { target = "Portal" } },
			{ label = "Maj Podiums", action = "refresh_podiums" },
		},
	},
}

local function initAdminPanel()
	if initialized then
		return
	end
	initialized = true

	local requestAdminAction = Remotes.GetFunction("RequestAdminAction")
	local playerGui = localPlayer:WaitForChild("PlayerGui")

	-- Discreet top-left HUD trigger button aligned right next to EmotesHudButton (X=290, Y=23).
	local hudGui: ScreenGui = create("ScreenGui", {
		Name = "AstreiaAdminHud",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		DisplayOrder = 19,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = playerGui,
	})

	local canvas: Frame = create("Frame", {
		Name = "Canvas",
		BackgroundTransparency = 1,
		Parent = hudGui,
	})
	UIUtil.attachAutoScale(canvas)

	local triggerButton: TextButton = create("TextButton", {
		Name = "AdminHudButton",
		AutoButtonColor = false,
		BackgroundColor3 = NIGHT_BG,
		BackgroundTransparency = 0.14,
		Position = UDim2.fromOffset(290, 23),
		Size = UDim2.fromOffset(68, 34),
		Text = "ADMIN",
		FontFace = DSF.BodyBold,
		TextSize = 12,
		TextColor3 = GOLD_TEXT,
		ZIndex = 6,
		Parent = canvas,
	}, {
		create("UICorner", { CornerRadius = UDim.new(0, 8) }),
		create("UIStroke", {
			Name = "OuterStroke",
			Color = GOLD_BORDER,
			Thickness = 1.6,
			Transparency = 0.1,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
	})

	if not isTouchOnly then
		create("TextLabel", {
			Name = "KeyChip",
			BackgroundColor3 = NIGHT_BG,
			BackgroundTransparency = 0.1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(1, -2, 1, -1),
			Size = UDim2.fromOffset(20, 14),
			FontFace = DSF.BodyBold,
			Text = "F8",
			TextColor3 = D.Secondary,
			TextSize = 9,
			ZIndex = 9,
			Parent = triggerButton,
		}, {
			create("UICorner", { CornerRadius = UDim.new(0, 4) }),
			create("UIStroke", { Color = GOLD_BORDER, Thickness = 1, Transparency = 0.45 }),
		})
	end

	local panel = Panel.new({
		name = "Admin",
		title = "Console Admin",
		subtitle = "Boosts, Auras, Étoiles & Météo • Créateur uniquement",
		size = Vector2.new(760, 520),
	})

	local scroll: ScrollingFrame = create("ScrollingFrame", {
		Name = "AdminScroll",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		CanvasSize = UDim2.fromOffset(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollBarThickness = 5,
		ScrollBarImageColor3 = GOLD_BORDER,
		ScrollBarImageTransparency = 0.35,
		Parent = panel.body,
	}, {
		create("UIPadding", {
			PaddingTop = UDim.new(0, 6),
			PaddingBottom = UDim.new(0, 14),
			PaddingLeft = UDim.new(0, 6),
			PaddingRight = UDim.new(0, 12),
		}),
		create("UIListLayout", {
			FillDirection = Enum.FillDirection.Vertical,
			SortOrder = Enum.SortOrder.LayoutOrder,
			Padding = UDim.new(0, 14),
		}),
	})

	local statusLabel: TextLabel = create("TextLabel", {
		Name = "StatusBanner",
		LayoutOrder = 0,
		BackgroundColor3 = NIGHT_CARD,
		BackgroundTransparency = 0.18,
		Size = UDim2.new(1, 0, 0, 32),
		FontFace = DSF.Body,
		TextSize = 13,
		TextColor3 = GOLD_TEXT,
		Text = "Prêt — clique sur n'importe quel bouton pour l'appliquer instantanément.",
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = scroll,
	}, {
		create("UICorner", { CornerRadius = UDim.new(0, 8) }),
		create("UIStroke", {
			Color = GOLD_BORDER,
			Thickness = 1,
			Transparency = 0.45,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
		create("UIPadding", { PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 12) }),
	})

	local busy = false

	local function executeAdminAction(def: ButtonDef)
		if busy then
			return
		end
		busy = true
		Audio.PlayUI("Click")
		statusLabel.TextColor3 = TEXT_MUTED
		statusLabel.Text = "Exécution : " .. def.label .. "..."

		task.spawn(function()
			local payload: Types.AdminActionPayload = {
				action = def.action,
				args = def.args,
			}
			local okCall, response = pcall(function()
				return requestAdminAction:InvokeServer(payload)
			end)

			busy = false
			if not okCall then
				local errText = "Erreur réseau : " .. tostring(response)
				statusLabel.TextColor3 = Color3.fromRGB(255, 130, 145)
				statusLabel.Text = errText
				Toast.show(errText, "Error", 4)
				Audio.PlayUI("Denied")
				return
			end

			local res = response :: Types.ApiResponse<Types.AdminActionResultData>?
			if res and res.ok and res.data then
				statusLabel.TextColor3 = GOLD_TEXT
				statusLabel.Text = res.data.message
				Toast.show(res.data.message, "Success", 3.5)
				Audio.PlayUI("Gain")
			else
				local msg = if res and res.errorMessage then res.errorMessage else "Action refusée par le serveur."
				statusLabel.TextColor3 = Color3.fromRGB(255, 130, 145)
				statusLabel.Text = msg
				Toast.show(msg, "Error", 4)
				Audio.PlayUI("Denied")
			end
		end)
	end

	for sectionIdx, sectionDef in ipairs(SECTIONS) do
		local card: Frame = create("Frame", {
			Name = "Section_" .. tostring(sectionIdx),
			LayoutOrder = sectionIdx,
			BackgroundColor3 = NIGHT_CARD,
			BackgroundTransparency = 0.22,
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			Parent = scroll,
		}, {
			create("UICorner", { CornerRadius = UDim.new(0, 10) }),
			create("UIStroke", {
				Color = GOLD_BORDER,
				Thickness = 1.2,
				Transparency = 0.45,
				ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			}),
			create("UIPadding", {
				PaddingTop = UDim.new(0, 10),
				PaddingBottom = UDim.new(0, 12),
				PaddingLeft = UDim.new(0, 12),
				PaddingRight = UDim.new(0, 12),
			}),
			create("UIListLayout", {
				FillDirection = Enum.FillDirection.Vertical,
				SortOrder = Enum.SortOrder.LayoutOrder,
				Padding = UDim.new(0, 8),
			}),
		})

		local header: Frame = create("Frame", {
			Name = "Header",
			LayoutOrder = 1,
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			Parent = card,
		}, {
			create("UIListLayout", {
				FillDirection = Enum.FillDirection.Vertical,
				SortOrder = Enum.SortOrder.LayoutOrder,
				Padding = UDim.new(0, 2),
			}),
			create("TextLabel", {
				Name = "Title",
				LayoutOrder = 1,
				BackgroundTransparency = 1,
				Size = UDim2.new(1, 0, 0, 20),
				FontFace = DSF.Title,
				TextSize = 16,
				TextColor3 = GOLD_TEXT,
				TextXAlignment = Enum.TextXAlignment.Left,
				Text = sectionDef.title,
			}),
			create("TextLabel", {
				Name = "Subtitle",
				LayoutOrder = 2,
				BackgroundTransparency = 1,
				Size = UDim2.new(1, 0, 0, 16),
				FontFace = DSF.Body,
				TextSize = 11,
				TextColor3 = TEXT_MUTED,
				TextXAlignment = Enum.TextXAlignment.Left,
				Text = sectionDef.subtitle,
				TextTruncate = Enum.TextTruncate.AtEnd,
			}),
		})
		local _ = header

		local grid: Frame = create("Frame", {
			Name = "Grid",
			LayoutOrder = 2,
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			Parent = card,
		}, {
			create("UIGridLayout", {
				CellSize = UDim2.new(1 / 3, -6, 0, 38),
				CellPadding = UDim2.fromOffset(8, 8),
				SortOrder = Enum.SortOrder.LayoutOrder,
				FillDirectionMaxCells = 3,
			}),
		})

		for btnIdx, btnDef in ipairs(sectionDef.buttons) do
			local isPrimary = btnDef.primary == true
			local strokeColor = btnDef.accent or GOLD_BORDER

			local btn: TextButton = create("TextButton", {
				Name = "Btn_" .. tostring(btnIdx),
				LayoutOrder = btnIdx,
				AutoButtonColor = false,
				BackgroundColor3 = if isPrimary then GOLD_BORDER else NIGHT_BG,
				BackgroundTransparency = if isPrimary then 0 else 0.12,
				FontFace = DSF.BodyBold,
				TextSize = 12,
				TextColor3 = if isPrimary then DARK_TEXT else TEXT_MAIN,
				Text = btnDef.label,
				TextWrapped = true,
				Parent = grid,
			}, {
				create("UICorner", { CornerRadius = UDim.new(0, 8) }),
				create("UIStroke", {
					Color = strokeColor,
					Thickness = if isPrimary then 1.4 else 1.2,
					Transparency = if isPrimary then 0.1 else 0.25,
					ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
				}),
				create("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6) }),
			})

			if isPrimary then
				create("UIGradient", {
					Color = ColorSequence.new(GOLD_BORDER, GOLD_DARK),
					Rotation = 90,
					Parent = btn,
				})
			end

			UIUtil.bindButton(btn, function()
				executeAdminAction(btnDef)
			end)
		end
	end

	local function refreshTriggerVisibility()
		triggerButton.Visible = (not UIBus.IsFocused()) and (not UIBus.IsModalOpen())
	end

	refreshTriggerVisibility()
	UIBus.FocusModeChanged:Connect(refreshTriggerVisibility)
	UIBus.ModalOpenChanged:Connect(refreshTriggerVisibility)

	UIUtil.bindButton(triggerButton, function()
		Audio.PlayUI("Click")
		UIBus.TogglePanel:Fire("Admin")
	end)

	UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		if gameProcessed then
			return
		end
		if input.KeyCode == Enum.KeyCode.F8 then
			UIBus.TogglePanel:Fire("Admin")
		end
	end)
end

if localPlayer:GetAttribute(ADMIN_ATTRIBUTE) == true then
	initAdminPanel()
else
	local conn: RBXScriptConnection? = nil
	conn = localPlayer:GetAttributeChangedSignal(ADMIN_ATTRIBUTE):Connect(function()
		if localPlayer:GetAttribute(ADMIN_ATTRIBUTE) == true then
			if conn then
				conn:Disconnect()
				conn = nil
			end
			initAdminPanel()
		end
	end)
end
