-- Run in Roblox Studio's command bar (Edit mode) after adding a texture to src/client/Modules/AuraTextures.luau.
--
-- Painted aura pieces glow through a SurfaceAppearance whose emissive mask is their texture. A script in a live game
-- may tint and dim such a surface but may not give it its textures, so one template per texture is kept in the place,
-- in ReplicatedStorage.AstreiaAuraPaints (outside the Rojo tree: a sync leaves it alone), and AuraKit.sculpt clones it.
-- Without this folder the pieces fall back to a plain glow: nothing breaks, the painting is lost.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
-- A fresh copy: the command bar keeps the result of an earlier require.
local textures = require(game.StarterPlayer.StarterPlayerScripts.Client.Modules.AuraTextures:Clone()) :: { [string]: string }
-- The legacy LumiBodyPaint contains only light, not albedo. LumiBodyColor and LumiEarColor
-- are full-colour maps and use both channels, like the default templates below.
local GLOW_ONLY: { [string]: boolean } = { LumiBodyPaint = true }

local old = ReplicatedStorage:FindFirstChild("AstreiaAuraPaints")
if old then
	old:Destroy()
end
local folder = Instance.new("Folder")
folder.Name = "AstreiaAuraPaints"
local count = 0
for key, id in textures do
	if id ~= "" then
		local paint = Instance.new("SurfaceAppearance")
		paint.Name = key
		if not GLOW_ONLY[key] then
			paint.ColorMap = id
		end
		paint.EmissiveMaskContent = Content.fromUri(id)
		paint.AlphaMode = Enum.AlphaMode.Transparency
		paint:SetAttribute("Map", id)
		paint.Parent = folder
		count += 1
	end
end
folder.Parent = ReplicatedStorage
print(`AstreiaAuraPaints: {count} paints`)
return count
