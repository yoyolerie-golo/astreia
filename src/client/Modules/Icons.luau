--!strict
--[[
	Icons — the single registry of the game's illustrated icons.

	Art sources live in assets/icons/game/<Key>.svg (rendered to 256x256 PNG and
	uploaded); every icon is square with a transparent background and carries
	its own colours, so ImageColor3 stays white.

	Usage: Icons.new(parent, "Bag", { Size = UDim2.fromOffset(44, 44) })
]]

local Icons = {}

Icons.Ids = {
	-- Ivory glyphs
	Stardust = "rbxassetid://119989908865637",
	Catch = "rbxassetid://108353616298141",
	Wish = "rbxassetid://83044938614583",
	Ranks = "rbxassetid://115235412014857",
	Music = "rbxassetid://83867219079882",
	Settings = "rbxassetid://84458608328156",
	Check = "rbxassetid://107112211695832",
	Lock = "rbxassetid://112973211521298",
	Trade = "rbxassetid://83964477435568",
	Camera = "rbxassetid://74038439947298",
	Luck = "rbxassetid://129859301120219",
	Life = "rbxassetid://133943604300729",
	Quests = "rbxassetid://136433536270813",
	Streak = "rbxassetid://135466578286086",
	WishOrb = "rbxassetid://123647444550966",
	-- Coloured objects
	Bag = "rbxassetid://122509392419966",
	Codex = "rbxassetid://120644644375436",
	Shop = "rbxassetid://129957631337825",
	Workshop = "rbxassetid://86073933671098",
	Chest = "rbxassetid://75517013450557",
	Compass = "rbxassetid://89921441830574",
	Crest = "rbxassetid://103349132391252",
	Crown = "rbxassetid://95481292767100",
	PassDoubleLuck = "rbxassetid://92029409988744",
	PassAutoRoll = "rbxassetid://76115867733176",
	PassStorage = "rbxassetid://139463879351791",
	MeteorShower = "rbxassetid://134428461475538",
	Aurora = "rbxassetid://79038919576568",
	BloodMoon = "rbxassetid://85347642572881",
	Twilight = "rbxassetid://82611070115992",
	PouchSmall = "rbxassetid://115935333690474",
	PouchLarge = "rbxassetid://122322315388774",
	Daily = "rbxassetid://77589108809968",
	Codes = "rbxassetid://108638056017275",
	NetStarter = "rbxassetid://87001245798891",
	NetSilkweave = "rbxassetid://73785101895332",
	NetAurora = "rbxassetid://75463604375317",
	NetAstreia = "rbxassetid://114708121884560",
	LanternStarter = "rbxassetid://133870227037219",
	LanternAmber = "rbxassetid://122479947296001",
	LanternPrism = "rbxassetid://139632861883530",
	LanternCelestial = "rbxassetid://130687845909408",
} :: { [string]: string }

function Icons.new(parent: Instance?, key: string, props: { [string]: any }?): ImageLabel
	local image = Instance.new("ImageLabel")
	image.Name = key
	image.BackgroundTransparency = 1
	image.BorderSizePixel = 0
	image.ScaleType = Enum.ScaleType.Fit
	image.Image = Icons.Ids[key] or ""
	image.Size = UDim2.fromOffset(40, 40)
	if props then
		for name, value in props do
			(image :: any)[name] = value
		end
	end
	image.Parent = parent
	return image
end

-- Fetch all the art up front: a window opened for the first time would otherwise show empty icon slots for seconds.
task.spawn(function()
	local images: { Instance } = {}
	for key in Icons.Ids do
		table.insert(images, Icons.new(nil, key))
	end
	game:GetService("ContentProvider"):PreloadAsync(images)
end)

return Icons
