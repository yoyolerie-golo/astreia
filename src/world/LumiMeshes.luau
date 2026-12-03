--!strict
-- MeshIds of the uploaded assets/models/lumi FBXs (assets/models/lumi/ids.json), drawn as MeshParts by LumiSpirit.
-- Paints are also keys of AuraTextures (client) so scripts/aura-paints.luau makes their templates.
return {
	Meshes = {
		LumiBody = "rbxassetid://138359805201957",
		LumiBodyInlay = "rbxassetid://110410223905506",
		LumiHeart = "rbxassetid://116861499030192",
		LumiEyes = "rbxassetid://136517355018516",
		LumiEyeShade = "rbxassetid://120191151495718",
		LumiEyeShine = "rbxassetid://94492994945163",
		LumiCheeks = "rbxassetid://121020909537166",
		LumiEar = "rbxassetid://100788406423726",
		LumiEarInlay = "rbxassetid://86718548937697",
		LumiArm = "rbxassetid://118155725225480",
		LumiJewels = "rbxassetid://109031848636985",
		LumiEarRing = "rbxassetid://120623278355651",
		LumiOrbit = "rbxassetid://70783025452427",
		LumiStarFour = "rbxassetid://128025848410068",
		LumiStarFive = "rbxassetid://96180282618775",
		-- The sculpted eye layers are an optional set. Never mix them with the old shapes.
		LumiEyes2 = "rbxassetid://102068822400874",
		LumiEyeRim2 = "rbxassetid://77602816884370",
		LumiEyeShade3 = "rbxassetid://126530744112023",
		LumiEyeShine2 = "rbxassetid://93792187030805",
		-- Optional (an empty id keeps the older piece): richer then clean inlays, fine orbit wire and true left ears.
		LumiBodyInlay3 = "rbxassetid://134189473587079", -- constellations all around the body
		LumiBodyInlay2 = "rbxassetid://78674592036425",
		LumiOrbitFine = "rbxassetid://110935113061070",
		LumiEarLeft = "rbxassetid://87696185504925",
		LumiEarInlayLeft = "rbxassetid://83558896130441",
	} :: { [string]: string },
	Paints = {
		LumiBodyPaint = "rbxassetid://79243316001195",
		LumiBodyColor = "rbxassetid://83088731504199",
		LumiBodyColor2 = "rbxassetid://92479678093592",
		LumiEarColor = "rbxassetid://70590056370285",
	},
	-- Particle sprites already uploaded for the auras (AuraTextures.StarPoint, .Sparkle and .LibGalaxy).
	Specks = {
		Dust = "rbxassetid://106874164796409",
		Glint = "rbxassetid://117030931093084",
		Cloud = "rbxassetid://126203834853784",
	},
}
