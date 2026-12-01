-- bones
	{ name = "Chest", parent = 0, offset = V(0, -0.015, -0.13) },
	{ name = "Head", parent = 1, offset = V(0, 0.015, -0.1) },
	{ name = "Jaw", parent = 2, offset = V(0, -0.0266, -0.03) },
	{ name = "Loin", parent = 1, offset = V(0, 0.015, 0.03) },
	{ name = "Loin2", parent = 4, offset = V(0, 0.003, 0.12) },
	{ name = "Peduncle", parent = 5, offset = V(0, 0.003, 0.12) },
	{ name = "Stock", parent = 6, offset = V(0, 0, 0.12) },
	{ name = "Stock2", parent = 7, offset = V(0, 0, 0.11) },
	{ name = "Fluke", parent = 8, offset = V(0, -0.004, 0.085) },
	{ name = "FlukeRight", parent = 9, offset = V(0.02, 0, 0.015) },
	{ name = "FlukeLeft", parent = 9, offset = V(-0.02, 0, 0.015) },
	{ name = "FinRight", parent = 1, offset = V(0.086, -0.0705, -0.07) },
	{ name = "FinRightTip", parent = 12, offset = V(0.1019, -0.0562, 0.0955) },
	{ name = "FinLeft", parent = 1, offset = V(-0.086, -0.0705, -0.07) },
	{ name = "FinLeftTip", parent = 14, offset = V(-0.1019, -0.0562, 0.0955) },
-- figure
	{ joint = 2, at = V(0, -0.002, -0.258), tier = 2 }, -- 1 snout
	{ joint = 2, at = V(0, 0.0355, -0.17), tier = 1 }, -- 2 rostrum
	{ joint = 2, at = V(0, 0.0656, -0.07), tier = 3 }, -- 3 blowhole
	{ joint = 2, at = V(0, -0.012, -0.02), tier = 2 }, -- 4 eye
	{ joint = 2, at = V(0, -0.0266, -0.03), tier = 0 }, -- 5 mouth corner
	{ joint = 3, at = V(0, -0.0291, -0.19), tier = 2 }, -- 6 chin
	{ joint = 3, at = V(0, -0.0776, -0.07), tier = 1 }, -- 7 throat
	{ joint = 1, at = V(0, 0.09, -0.04), tier = 3 }, -- 8 shoulder
	{ joint = 1, at = V(0, -0.0001, -0.01), tier = 4 }, -- 9 heart
	{ joint = 1, at = V(0, -0.0909, 0), tier = 3 }, -- 10 belly
	{ joint = 5, at = V(0, 0.0726, 0), tier = 1 }, -- 11 back
	{ joint = 5, at = V(0, -0.0716, 0.03), tier = 1 }, -- 12 navel
	{ joint = 6, at = V(0, 0.0974, 0.0471), tier = 3 }, -- 13 dorsal fin
	{ joint = 6, at = V(0, -0.0517, 0.06), tier = 1 }, -- 14 keel
	{ joint = 8, at = V(0, -0.0007, 0), tier = 2 }, -- 15 tail stock
	{ joint = 9, at = V(0, 0, 0.0172), tier = 3 }, -- 16 notch
	{ joint = 12, at = V(0, 0, 0), tier = 0 }, -- 17 right shoulder
	{ joint = 12, at = V(0.0529, -0.0281, 0.0453), tier = 1 }, -- 18 
	{ joint = 13, at = V(0, 0, 0), tier = 1 }, -- 19 
	{ joint = 13, at = V(0.0818, -0.0528, 0.1077), tier = 3 }, -- 20 right fin tip
	{ joint = 14, at = V(0, 0, 0), tier = 0 }, -- 21 left shoulder
	{ joint = 14, at = V(-0.0529, -0.0281, 0.0453), tier = 1 }, -- 22 
	{ joint = 15, at = V(0, 0, 0), tier = 1 }, -- 23 
	{ joint = 15, at = V(-0.0818, -0.0528, 0.1077), tier = 3 }, -- 24 left fin tip
	{ joint = 10, at = V(0.0625, 0.003, 0.0441), tier = 1 }, -- 25 
	{ joint = 10, at = V(0.1401, 0.0113, 0.0586), tier = 3 }, -- 26 right fluke tip
	{ joint = 11, at = V(-0.0625, 0.003, 0.0441), tier = 1 }, -- 27 
	{ joint = 11, at = V(-0.1401, 0.0113, 0.0586), tier = 3 }, -- 28 left fluke tip
-- extras: blowhole V(0, 0.08, -0.07), song V(0, -0.0084, -0.27), slap V(0, 0, 0.042)
