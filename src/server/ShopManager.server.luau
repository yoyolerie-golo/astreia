--!strict
--[[
	ASTREIA - Equipment Shop & Loadout Manager
	Handles RequestBuyEquipment (with automatic equip) and RequestEquipItem
	for Nets and Lanterns, strictly validated server-side via DataStoreManager.
	ServerScriptService.Server.ShopManager
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local ServerFolder = assert(script.Parent, "[ASTREIA.ShopManager] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerUtils = require(ServerFolder:WaitForChild("ServerUtils"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))
local SecurityGuard = require(ServerFolder:WaitForChild("SecurityGuard"))

-- ============================================================================
-- Dependencies & Remotes
-- ============================================================================

local DataStoreManager: ServerTypes.DataStoreManagerApi = Services.WaitFor("DataStoreManager")

local RequestBuyEquipmentRemote = Remotes.GetFunction("RequestBuyEquipment")
local RequestEquipItemRemote = Remotes.GetFunction("RequestEquipItem")

-- ============================================================================
-- Constants & State
-- ============================================================================

local COOLDOWN_BUY_EQUIPMENT = 0.5
local COOLDOWN_EQUIP_ITEM = 0.4

local COOLDOWN_KEY_BUY = "BuyEquipment"
local COOLDOWN_KEY_EQUIP = "EquipItem"

local cooldowns = ServerUtils.CreateCooldownTracker()

-- ============================================================================
-- Helpers
-- ============================================================================

local function getEquipmentConfig(equipmentId: string): Types.EquipmentConfig?
	return (Config.EquipmentById :: { [string]: Types.EquipmentConfig })[equipmentId]
end

-- ============================================================================
-- RemoteFunction: RequestBuyEquipment (NetworkContract D1)
-- ============================================================================

RequestBuyEquipmentRemote.OnServerInvoke = function(
	player: Player,
	rawPayload: any
): Types.ApiResponse<Types.BuyEquipmentResultData>
	if not SecurityGuard.CheckRateLimit(player, "RequestBuyEquipment", 12) then
		return SecurityGuard.RateLimitedError()
	end

	if not cooldowns:CheckAndConsume(player.UserId, COOLDOWN_KEY_BUY, COOLDOWN_BUY_EQUIPMENT) then
		return ServerUtils.Err("ERR_COOLDOWN_ACTIVE", "Merci de patienter un instant avant d'effectuer un autre achat.")
	end

	local payload = SecurityGuard.ValidateTable(rawPayload)
	if not payload then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Requête d'achat d'équipement invalide.")
	end

	local equipmentId = SecurityGuard.ValidateString(payload.equipmentId, 1, 64)
	if not equipmentId then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Identifiant d'équipement invalide.")
	end

	local equipCfg = getEquipmentConfig(equipmentId)
	if not equipCfg then
		return ServerUtils.Err("ERR_INVALID_EQUIPMENT", "Cet équipement n'existe pas dans la boutique.")
	end

	local newStardustTotal = 0

	local ok, errCode, errMessage = DataStoreManager.MutateProfile(
		player,
		"BuyEquipment",
		function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			if profile.Equipment.OwnedEquipment[equipCfg.Id] == true then
				return false, "ERR_ALREADY_OWNED", "Tu possèdes déjà cet équipement."
			end

			if profile.Stardust < equipCfg.Cost then
				return false,
					"ERR_INSUFFICIENT_STARDUST",
					"Tu n'as pas assez de Stardust pour acheter cet équipement."
			end

			profile.Stardust -= equipCfg.Cost
			profile.Equipment.OwnedEquipment[equipCfg.Id] = true

			if equipCfg.Category == "Net" then
				profile.Equipment.EquippedNet = equipCfg.Id
			else
				profile.Equipment.EquippedLantern = equipCfg.Id
			end

			newStardustTotal = profile.Stardust
			return true, nil, nil
		end
	)

	if not ok then
		return ServerUtils.Err(
			errCode or "ERR_INTERNAL",
			errMessage or "Impossible de finaliser l'achat de cet équipement."
		)
	end

	local resultData: Types.BuyEquipmentResultData = {
		equipmentId = equipCfg.Id,
		category = equipCfg.Category,
		stardustSpent = equipCfg.Cost,
		newStardustTotal = newStardustTotal,
		autoEquipped = true,
	}

	return ServerUtils.Ok(resultData)
end

-- ============================================================================
-- RemoteFunction: RequestEquipItem (NetworkContract D2)
-- ============================================================================

RequestEquipItemRemote.OnServerInvoke = function(
	player: Player,
	rawPayload: any
): Types.ApiResponse<Types.EquipItemResultData>
	if not SecurityGuard.CheckRateLimit(player, "RequestEquipItem", 16) then
		return SecurityGuard.RateLimitedError()
	end

	if not cooldowns:CheckAndConsume(player.UserId, COOLDOWN_KEY_EQUIP, COOLDOWN_EQUIP_ITEM) then
		return ServerUtils.Err("ERR_COOLDOWN_ACTIVE", "Merci de patienter un instant avant de changer d'équipement.")
	end

	local payload = SecurityGuard.ValidateTable(rawPayload)
	if not payload then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Requête d'équipement invalide.")
	end

	local rawCategory = payload.category
	local equipmentId = SecurityGuard.ValidateString(payload.equipmentId, 1, 64)

	if (rawCategory ~= "Net" and rawCategory ~= "Lantern") or not equipmentId then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Paramètres d'équipement invalides.")
	end

	local category = rawCategory :: Types.EquipmentCategory
	local equipCfg = getEquipmentConfig(equipmentId)
	if not equipCfg or equipCfg.Category ~= category then
		return ServerUtils.Err("ERR_INVALID_EQUIPMENT", "Équipement introuvable ou catégorie incompatible.")
	end

	local ok, errCode, errMessage = DataStoreManager.MutateProfile(
		player,
		"EquipItem",
		function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			if profile.Equipment.OwnedEquipment[equipCfg.Id] ~= true then
				return false, "ERR_NOT_OWNED", "Tu ne possèdes pas encore cet équipement."
			end

			if category == "Net" then
				profile.Equipment.EquippedNet = equipCfg.Id
			else
				profile.Equipment.EquippedLantern = equipCfg.Id
			end

			return true, nil, nil
		end
	)

	if not ok then
		return ServerUtils.Err(
			errCode or "ERR_INTERNAL",
			errMessage or "Impossible d'équiper cet objet."
		)
	end

	local resultData: Types.EquipItemResultData = {
		category = category,
		equipmentId = equipCfg.Id,
	}

	return ServerUtils.Ok(resultData)
end

-- ============================================================================
-- Cleanup
-- ============================================================================

Players.PlayerRemoving:Connect(function(player: Player)
	cooldowns:ClearPlayer(player.UserId)
end)
