--!strict
--[[
	ASTREIA - Shared Celestial Aura Emblems & Palettes
	Provides per-aura twilight palettes and heraldic emblem builders shared
	across CelestialAurasUI (wardrobe + unlock banners) and PlayerInspectUI.
	StarterPlayerScripts.Client.Modules.AuraEmblems
]]

local Theme = require(script.Parent.Theme)
local UIUtil = require(script.Parent.UIUtil)
local Ornate = require(script.Parent.Ornate)
local Icons = require(script.Parent.Icons)

local create = UIUtil.create
local D = Theme.DS.Colors

local NIGHT_BG = D.WindowBg
local GOLD_BORDER = D.Gold
local GOLD_LIGHT = D.GoldLight
local MUTED_BG = Color3.fromHex("#1B2644")

export type AuraPalette = {
	primary: Color3,
	secondary: Color3,
	glow: Color3,
	icon: string,
}

type AuraArtSpec = {
	palette: AuraPalette,
	coreBg: Color3,
	motif: string,
}

local function makeArt(
	primary: Color3,
	secondary: Color3,
	glow: Color3,
	coreBg: Color3,
	icon: string,
	motif: string
): AuraArtSpec
	return table.freeze({
		palette = table.freeze({
			primary = primary,
			secondary = secondary,
			glow = glow,
			icon = icon,
		}),
		coreBg = coreBg,
		motif = motif,
	})
end

local DEFAULT_ART: AuraArtSpec = makeArt(
	GOLD_BORDER,
	Color3.fromRGB(120, 160, 240),
	GOLD_LIGHT,
	NIGHT_BG,
	"Aurora",
	"Starburst"
)

local AURA_ART: { [string]: AuraArtSpec } = table.freeze({
	SilverMoth = makeArt(
		Color3.fromRGB(166, 194, 240),
		Color3.fromRGB(128, 104, 243),
		Color3.fromRGB(226, 160, 66),
		Color3.fromRGB(16, 24, 52),
		"Twilight",
		"Moth"
	),
	BloodPetals = makeArt(
		Color3.fromRGB(255, 62, 104),
		Color3.fromRGB(255, 116, 158),
		Color3.fromRGB(226, 160, 66),
		Color3.fromRGB(36, 14, 30),
		"BloodMoon",
		"Petals"
	),
	AuroraWhale = makeArt(
		Color3.fromRGB(112, 239, 230),
		Color3.fromRGB(162, 124, 249),
		Color3.fromRGB(109, 244, 164),
		Color3.fromRGB(14, 32, 52),
		"Aurora",
		"Aurora"
	),
	GreatCometWake = makeArt(
		Color3.fromRGB(150, 215, 255),
		Color3.fromRGB(60, 220, 255),
		Color3.fromRGB(130, 110, 255),
		Color3.fromRGB(14, 28, 56),
		"MeteorShower",
		"Comet"
	),
	MidnightMantle = makeArt(
		Color3.fromRGB(146, 166, 255),
		Color3.fromRGB(103, 91, 214),
		Color3.fromRGB(226, 160, 66),
		Color3.fromRGB(16, 19, 48),
		"Crown",
		"Mantle"
	),
	AstralClock = makeArt(
		Color3.fromRGB(255, 214, 130),
		Color3.fromRGB(120, 240, 225),
		Color3.fromRGB(255, 170, 205),
		Color3.fromRGB(29, 23, 55),
		"Compass",
		"Clock"
	),
	FirmamentWolf = makeArt(
		Color3.fromRGB(103, 226, 234),
		Color3.fromRGB(148, 127, 232),
		Color3.fromRGB(255, 202, 121),
		Color3.fromRGB(15, 26, 54),
		"Crest",
		"Wolf"
	),
})

local function getAuraArt(auraId: string): AuraArtSpec
	return AURA_ART[auraId] or DEFAULT_ART
end

local function dimColor(color: Color3, locked: boolean): Color3
	if not locked then
		return color
	end
	return color:Lerp(MUTED_BG, 0.56)
end

local AuraEmblems = {}

function AuraEmblems.getPalette(auraId: string): AuraPalette
	return getAuraArt(auraId).palette
end

-- Builds a unique twilight heraldic emblem for each of the 7 Celestial Auras.
-- Returns (crestContainer, outerAnimatedRing) so callers can optionally rotate the ring.
function AuraEmblems.build(
	parent: Instance,
	auraId: string,
	size: number,
	locked: boolean,
	z: number
): (Frame, Frame?)
	local art = getAuraArt(auraId)
	local palette = art.palette
	local primary = dimColor(palette.primary, locked)
	local secondary = dimColor(palette.secondary, locked)
	local accent = dimColor(palette.glow, locked)
	local coreBg = if locked then NIGHT_BG else art.coreBg

	local container: Frame = create("Frame", {
		Name = "AuraCrest_" .. auraId,
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(size, size),
		ZIndex = z,
		Parent = parent,
	})

	-- Soft atmospheric halo
	create("Frame", {
		Name = "Halo",
		BackgroundColor3 = primary,
		BackgroundTransparency = if locked then 0.88 else 0.74,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1.06, 1.06),
		ZIndex = z,
		Parent = container,
	}, {
		create("UICorner", { CornerRadius = UDim.new(1, 0) }),
		create("UIGradient", {
			Color = ColorSequence.new(primary, secondary),
			Rotation = 135,
		}),
	})

	-- Rotatable outer celestial ring + motif ornaments
	local outerRing: Frame = create("Frame", {
		Name = "OuterRing",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.96, 0.96),
		ZIndex = z + 1,
		Parent = container,
	}, {
		create("UICorner", { CornerRadius = UDim.new(1, 0) }),
		create("UIStroke", {
			Color = primary,
			Thickness = if size >= 80 then 1.6 else 1.2,
			Transparency = if locked then 0.62 else 0.2,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
	})

	local nodeSize = math.max(4, math.round(size * 0.09))
	local function addRingDiamond(xScale: number, yScale: number, color: Color3, dSize: number?)
		local s = dSize or nodeSize
		create("Frame", {
			BackgroundColor3 = color,
			BackgroundTransparency = if locked then 0.45 else 0.05,
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(xScale, yScale),
			Size = UDim2.fromOffset(s, s),
			Rotation = 45,
			ZIndex = z + 3,
			Parent = outerRing,
		})
	end

	-- Motif-specific geometry on the outer ring
	if art.motif == "Moth" then
		-- Symmetrical moonlit wing rays + north/south silver diamonds
		for _, angle in { -24, 24 } do
			create("Frame", {
				BackgroundColor3 = primary,
				BackgroundTransparency = if locked then 0.72 else 0.42,
				BorderSizePixel = 0,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromScale(1.02, 0.12),
				Rotation = angle,
				ZIndex = z + 1,
				Parent = outerRing,
			}, {
				create("UICorner", { CornerRadius = UDim.new(1, 0) }),
				create("UIGradient", {
					Transparency = NumberSequence.new({
						NumberSequenceKeypoint.new(0, 0.15),
						NumberSequenceKeypoint.new(0.5, 0.95),
						NumberSequenceKeypoint.new(1, 0.15),
					}),
				}),
			})
		end
		addRingDiamond(0.5, 0.0, accent, nodeSize + 1)
		addRingDiamond(0.5, 1.0, primary, nodeSize)
	elseif art.motif == "Petals" then
		-- Four orbiting crimson & gold lotus petals at 45-degree diagonals
		local diag = 0.355
		addRingDiamond(0.5 - diag, 0.5 - diag, primary, nodeSize + 1)
		addRingDiamond(0.5 + diag, 0.5 - diag, accent, nodeSize + 1)
		addRingDiamond(0.5 - diag, 0.5 + diag, secondary, nodeSize + 1)
		addRingDiamond(0.5 + diag, 0.5 + diag, primary, nodeSize + 1)
	elseif art.motif == "Aurora" then
		-- Luminous turquoise-violet veil bands sweeping gently across the ring
		for i, yOff in { 0.32, 0.68 } do
			create("Frame", {
				BackgroundColor3 = if i == 1 then primary else secondary,
				BackgroundTransparency = if locked then 0.78 else 0.45,
				BorderSizePixel = 0,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, yOff),
				Size = UDim2.fromScale(0.92, 0.09),
				Rotation = if i == 1 then -12 else 12,
				ZIndex = z + 1,
				Parent = outerRing,
			}, {
				create("UICorner", { CornerRadius = UDim.new(1, 0) }),
				create("UIGradient", {
					Color = ColorSequence.new(primary, accent),
					Transparency = NumberSequence.new({
						NumberSequenceKeypoint.new(0, 1),
						NumberSequenceKeypoint.new(0.5, 0.1),
						NumberSequenceKeypoint.new(1, 1),
					}),
				}),
			})
		end
		addRingDiamond(0.02, 0.5, accent, nodeSize)
		addRingDiamond(0.98, 0.5, primary, nodeSize)
	elseif art.motif == "Comet" then
		-- Diagonal comet wake streak + bright star head
		create("Frame", {
			BackgroundColor3 = primary,
			BackgroundTransparency = if locked then 0.72 else 0.25,
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(1.06, 0.11),
			Rotation = -35,
			ZIndex = z + 1,
			Parent = outerRing,
		}, {
			create("UICorner", { CornerRadius = UDim.new(1, 0) }),
			create("UIGradient", {
				Color = ColorSequence.new(secondary, primary),
				Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 1),
					NumberSequenceKeypoint.new(0.6, 0.25),
					NumberSequenceKeypoint.new(1, 0),
				}),
			}),
		})
		local cometStar = Ornate.star(outerRing, math.max(10, math.round(size * 0.22)), primary, 0, z + 4)
		cometStar.Position = UDim2.fromScale(0.86, 0.24)
		addRingDiamond(0.14, 0.76, accent, math.max(3, nodeSize - 1))
	elseif art.motif == "Mantle" then
		-- Starry night mantle inner constellation diamonds + golden zenith pin
		addRingDiamond(0.5, 0.0, accent, nodeSize + 2)
		addRingDiamond(0.12, 0.72, primary, nodeSize)
		addRingDiamond(0.88, 0.72, primary, nodeSize)
		create("Frame", {
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(0.84, 0.84),
			ZIndex = z + 1,
			Parent = outerRing,
		}, {
			create("UICorner", { CornerRadius = UDim.new(1, 0) }),
			create("UIStroke", {
				Color = accent,
				Thickness = 1,
				Transparency = if locked then 0.7 else 0.35,
				ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			}),
		})
	elseif art.motif == "Clock" then
		-- Four cardinal gold hour ticks + crossed slender clock hands behind the icon
		local tickLen = math.max(5, math.round(size * 0.11))
		local tickW = math.max(2, math.round(size * 0.03))
		local cardinals = {
			{ x = 0.5, y = 0.06, w = tickW, h = tickLen },
			{ x = 0.5, y = 0.94, w = tickW, h = tickLen },
			{ x = 0.06, y = 0.5, w = tickLen, h = tickW },
			{ x = 0.94, y = 0.5, w = tickLen, h = tickW },
		}
		for _, c in ipairs(cardinals) do
			create("Frame", {
				BackgroundColor3 = primary,
				BackgroundTransparency = if locked then 0.55 else 0.1,
				BorderSizePixel = 0,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(c.x, c.y),
				Size = UDim2.fromOffset(c.w, c.h),
				ZIndex = z + 3,
				Parent = outerRing,
			})
		end
		addRingDiamond(0.84, 0.16, secondary, nodeSize)
		addRingDiamond(0.16, 0.84, accent, nodeSize)
	else
		-- FirmamentWolf (Mythic) & default: 8-point rotated heraldic frame + constellation stars
		create("Frame", {
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(0.76, 0.76),
			Rotation = 45,
			ZIndex = z + 1,
			Parent = outerRing,
		}, {
			create("UIStroke", {
				Color = accent,
				Thickness = if size >= 80 then 1.4 else 1.0,
				Transparency = if locked then 0.65 else 0.25,
				ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			}),
		})
		local topStar = Ornate.star(outerRing, math.max(10, math.round(size * 0.2)), accent, 0, z + 4)
		topStar.Position = UDim2.fromScale(0.5, 0.02)
		addRingDiamond(0.5, 0.98, primary, nodeSize + 1)
		addRingDiamond(0.02, 0.5, secondary, nodeSize)
		addRingDiamond(0.98, 0.5, secondary, nodeSize)
	end

	-- Inner celestial medallion disc
	local core: Frame = create("Frame", {
		Name = "Core",
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = if locked then 0.12 else 0.04,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.74, 0.74),
		ZIndex = z + 2,
		Parent = container,
	}, {
		create("UICorner", { CornerRadius = UDim.new(1, 0) }),
		create("UIGradient", {
			Color = ColorSequence.new(
				coreBg:Lerp(primary, if locked then 0.08 else 0.26),
				coreBg:Lerp(secondary, if locked then 0.04 else 0.12)
			),
			Rotation = 135,
		}),
		create("UIStroke", {
			Color = if locked then D.CardStroke else accent,
			Thickness = 1.25,
			Transparency = if locked then 0.5 else 0.22,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
	})

	-- Illustrated ASTREIA icon inside the medallion
	local iconPx = math.max(22, math.round(size * 0.48))
	Icons.new(core, palette.icon, {
		Name = "EmblemIcon",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(iconPx, iconPx),
		ImageColor3 = if locked then Color3.fromRGB(130, 145, 178) else Color3.new(1, 1, 1),
		ImageTransparency = if locked then 0.42 else 0.02,
		ZIndex = z + 3,
	})

	-- Subtle center sparkle on unlocked large crests
	if not locked and size >= 72 then
		local glint = Ornate.star(core, math.round(size * 0.2), GOLD_LIGHT, 0, z + 4)
		glint.Position = UDim2.fromScale(0.82, 0.18)
	end

	-- Discreet geometric lock seal on locked auras
	if locked then
		local badgePx = math.max(18, math.round(size * 0.3))
		local lockSeal: Frame = create("Frame", {
			Name = "LockSeal",
			BackgroundColor3 = NIGHT_BG,
			BackgroundTransparency = 0.06,
			AnchorPoint = Vector2.new(1, 1),
			Position = UDim2.fromScale(1.0, 1.0),
			Size = UDim2.fromOffset(badgePx, badgePx),
			ZIndex = z + 6,
			Parent = container,
		}, {
			create("UICorner", { CornerRadius = UDim.new(1, 0) }),
			create("UIStroke", {
				Color = D.CardStroke,
				Thickness = 1.2,
				Transparency = 0.2,
				ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			}),
		})
		local lockIconPx = math.max(11, math.round(badgePx * 0.62))
		Icons.new(lockSeal, "Lock", {
			Name = "LockIcon",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(lockIconPx, lockIconPx),
			ImageColor3 = D.Secondary,
			ImageTransparency = 0.15,
			ZIndex = z + 7,
		})
	end

	return container, outerRing
end

return table.freeze(AuraEmblems)
