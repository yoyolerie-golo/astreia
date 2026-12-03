--!strict
--[[
	ASTREIA - RevealFX: texture-based UI glows for the gacha "spotlight" reveal.

	Uses the soft PNG sprites already uploaded for the auras (AuraTextures):
	StarPoint (radial glow + cross), Sparkle (4-point star), NebulaCloud (gold
	dust puff), AuroraWhaleCurtain (aurora curtain), CometStreak (comet tail),
	SigilRing / SigilStar (ornate ring / star rays) and AuroraSoftStrip (soft
	vertical light pillar). Everything is UI (the reveal's modal blur would
	smear world ParticleEmitters) and is driven by ONE RenderStepped loop.

	A "stage" is a pair of frames centred on the spotlighted card:
	  stage.back  (ZIndex under the card grid)  - curtains, pillar, rings, glow
	  stage.front (ZIndex over the card grid)   - motes / nodes in front
	Every builder returns a handle { fade(alpha, seconds), destroy() }.
]]

local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local AuraTextures = require(script.Parent.AuraTextures) :: any

local RevealFX = {}

local TEX = {
	Glow = AuraTextures.StarPoint,
	Sparkle = AuraTextures.Sparkle,
	Cloud = AuraTextures.NebulaCloud,
	Curtain = AuraTextures.AuroraWhaleCurtain,
	Streak = AuraTextures.CometStreak,
	Ring = AuraTextures.SigilRing,
	Rays = AuraTextures.SigilStar,
	Wisp = AuraTextures.NebulaWisp,
	Pillar = "rbxassetid://110621375704212", -- AuroraSoftStrip.png (soft vertical bell)
}
RevealFX.Textures = TEX

local WHITE = Color3.new(1, 1, 1)
local GOLD = Color3.fromRGB(255, 214, 140)
local TEAL = Color3.fromRGB(76, 224, 214)
local VIOLET = Color3.fromRGB(150, 110, 250)

export type Handle = { fade: (alpha: number, seconds: number) -> (), destroy: () -> () }
export type Stage = { back: Frame, front: Frame, size: Vector2, destroy: () -> () }

-- ============================================================================
-- Shared loop
-- ============================================================================

type Updater = (dt: number, t: number) -> boolean -- return false to stop
local updaters: { Updater } = {}
local loop: RBXScriptConnection? = nil

local function run(fn: Updater)
	table.insert(updaters, fn)
	if not loop then
		loop = RunService.RenderStepped:Connect(function(dt)
			local t = os.clock()
			local i = 1
			while i <= #updaters do
				local ok, keep = pcall(updaters[i], dt, t)
				if ok and keep then
					i += 1
				else
					table.remove(updaters, i)
				end
			end
			if #updaters == 0 and loop then
				loop:Disconnect()
				loop = nil
			end
		end)
	end
end
RevealFX.run = run

local function img(parent: Instance, image: string, color: Color3, size: UDim2, pos: UDim2, z: number, transparency: number?, rotation: number?): ImageLabel
	local label = Instance.new("ImageLabel")
	label.BackgroundTransparency = 1
	label.Image = image
	label.ImageColor3 = color
	label.ImageTransparency = transparency or 0
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Position = pos
	label.Size = size
	label.Rotation = rotation or 0
	label.ZIndex = z
	label.Parent = parent
	return label
end
RevealFX.image = img

local function tween(inst: Instance, seconds: number, goals: { [string]: any }, style: Enum.EasingStyle?, dir: Enum.EasingDirection?): Tween
	local t = TweenService:Create(inst, TweenInfo.new(seconds, style or Enum.EasingStyle.Quad, dir or Enum.EasingDirection.Out), goals)
	t:Play()
	return t
end

-- Fade helper: each image keeps its own "full" transparency; alpha scales it.
local function fader(images: { { obj: ImageLabel, base: number } }): (number, number) -> ()
	return function(alpha: number, seconds: number)
		for _, e in images do
			if e.obj.Parent then
				local target = 1 - (1 - e.base) * alpha
				if seconds <= 0 then
					e.obj.ImageTransparency = target
				else
					tween(e.obj, seconds, { ImageTransparency = target })
				end
			end
		end
	end
end

-- ============================================================================
-- Stage
-- ============================================================================

-- Two frames centred at `center` (canvas units), `size` = card size on stage.
function RevealFX.stage(canvas: Instance, center: UDim2, size: Vector2, zBack: number, zFront: number): Stage
	local function frame(name: string, z: number): Frame
		local f = Instance.new("Frame")
		f.Name = name
		f.BackgroundTransparency = 1
		f.AnchorPoint = Vector2.new(0.5, 0.5)
		f.Position = center
		f.Size = UDim2.fromOffset(size.X, size.Y)
		f.ZIndex = z
		f.Parent = canvas
		return f
	end
	local back = frame("RevealStageBack", zBack)
	local front = frame("RevealStageFront", zFront)
	return {
		back = back,
		front = front,
		size = size,
		destroy = function()
			back:Destroy()
			front:Destroy()
		end,
	}
end

-- ============================================================================
-- Aurora borealis behind the stage
-- ============================================================================
--[[
	Two luminous bands that flow across the top of the screen like a real
	aurora: each band is a row of narrow slices cut from the AuroraWhaleCurtain
	texture (ImageRect), flipped so the bright edge is at the bottom and the
	rays rise upward. Each slice follows a travelling sine wave (the band bends
	and folds), its height and brightness shimmer, and its colour drifts along
	the band (green/teal for the main band, violet/pink for the high fringe),
	lightly tinted by the rarity. A wide soft glow sits under the bands.
]]
function RevealFX.curtains(canvas: Instance, tint: Color3, z: number, intense: boolean): Handle
	local holder = Instance.new("Frame")
	holder.Name = "RevealAurora"
	holder.BackgroundTransparency = 1
	holder.Size = UDim2.fromScale(1, 1)
	holder.ZIndex = z
	holder.Parent = canvas

	local TEX_W, TEX_H = 512, 256
	type Band = {
		n: number, y: number, h: number, amp: number, freq: number, speed: number,
		colors: { Color3 }, base: number, phase: number, slices: { ImageLabel },
	}
	local function mix(c: Color3): Color3
		return c:Lerp(tint, 0.22)
	end
	local bands: { Band } = {
		{ -- high violet / pink fringe (behind)
			n = 20, y = 0.0, h = 0.36, amp = 0.045, freq = 1.6, speed = -0.22,
			colors = { mix(Color3.fromRGB(150, 100, 255)), mix(Color3.fromRGB(255, 120, 200)), mix(Color3.fromRGB(110, 140, 255)) },
			base = if intense then 0.45 else 0.55, phase = 2.1, slices = {},
		},
		{ -- main green / teal curtain
			n = 26, y = 0.04, h = 0.46, amp = 0.06, freq = 1.15, speed = 0.3,
			colors = { mix(Color3.fromRGB(70, 245, 170)), mix(Color3.fromRGB(50, 225, 230)), mix(Color3.fromRGB(140, 255, 190)) },
			base = if intense then 0.12 else 0.25, phase = 0, slices = {},
		},
	}
	-- Soft ambient glow under the bands
	local ambient = img(holder, TEX.Glow, mix(Color3.fromRGB(60, 220, 190)), UDim2.fromScale(1.5, 0.75), UDim2.fromScale(0.5, 0.22), z, 1)
	for _, band in bands do
		local rectW = TEX_W / band.n
		for i = 1, band.n do
			local s = Instance.new("ImageLabel")
			s.Name = "AuroraSlice"
			s.BackgroundTransparency = 1
			s.Image = TEX.Curtain
			s.ImageRectOffset = Vector2.new((i - 1) * rectW, 0)
			s.ImageRectSize = Vector2.new(rectW, TEX_H)
			s.ImageTransparency = 1
			s.Rotation = 180 -- bright edge at the bottom, rays rising
			s.AnchorPoint = Vector2.new(0.5, 0)
			s.Size = UDim2.fromScale(1.18 / band.n, band.h)
			s.Position = UDim2.fromScale((i - 0.5) / band.n, band.y)
			s.ZIndex = z
			s.Parent = holder
			table.insert(band.slices, s)
		end
	end

	-- Occasional shooting stars crossing the aurora (game theme)
	type Shoot = { obj: ImageLabel, born: number, from: Vector2, to: Vector2 }
	local shooters: { Shoot } = {}
	for _ = 1, 2 do
		local o = img(holder, TEX.Streak, WHITE, UDim2.fromScale(0.012, 0.16), UDim2.fromScale(0, 0), z, 1)
		o.AnchorPoint = Vector2.new(0.5, 0.08)
		o.Visible = false
		table.insert(shooters, { obj = o, born = -10, from = Vector2.zero, to = Vector2.zero })
	end
	local nextShoot = os.clock() + 0.6

	local alpha = 0
	local target = 0
	local fadeSpeed = 3
	local alive = true
	run(function(dt, t)
		if not alive or not holder.Parent then
			return false
		end
		alpha += (target - alpha) * math.clamp(dt * fadeSpeed, 0, 1)
		ambient.ImageTransparency = 1 - alpha * 0.28
		if t >= nextShoot and alpha > 0.5 then
			nextShoot = t + 0.9 + math.random() * 1.2
			for _, sh in shooters do
				if not sh.obj.Visible then
					local x0 = 0.15 + math.random() * 0.7
					sh.from = Vector2.new(x0, 0.02 + math.random() * 0.12)
					sh.to = sh.from + Vector2.new(if math.random() < 0.5 then -0.22 else 0.22, 0.2)
					sh.born = t
					sh.obj.Visible = true
					local d = sh.to - sh.from
					sh.obj.Rotation = math.deg(math.atan2(d.X * 1.77, -d.Y)) -- head leads (16:9 screen)
					break
				end
			end
		end
		for _, sh in shooters do
			if sh.obj.Visible then
				local p = (t - sh.born) / 0.7
				if p >= 1 then
					sh.obj.Visible = false
				else
					local pos = sh.from:Lerp(sh.to, p)
					sh.obj.Position = UDim2.fromScale(pos.X, pos.Y)
					sh.obj.ImageTransparency = 1 - math.sin(p * math.pi) * 0.9 * alpha
				end
			end
		end
		for _, band in bands do
			local n = band.n
			local tt = t * band.speed + band.phase
			for i, s in band.slices do
				local x = (i - 0.5) / n
				-- folding curtain: two travelling waves
				local wave = math.sin(x * math.pi * 2 * band.freq + tt) * band.amp
					+ math.sin(x * 11 - tt * 1.7) * band.amp * 0.25
				local stretch = 1 + math.sin(x * 7 + tt * 1.3) * 0.18
				s.Position = UDim2.fromScale(x, band.y + wave)
				s.Size = UDim2.fromScale(1.18 / n, band.h * stretch)
				-- colour drifts along the band
				local cpos = (x + tt * 0.08) % 1
				local seg = cpos * (#band.colors)
				local k = math.floor(seg)
				local c1 = band.colors[k % #band.colors + 1]
				local c2 = band.colors[(k + 1) % #band.colors + 1]
				s.ImageColor3 = c1:Lerp(c2, seg - k)
				-- shimmer + soft fade at the screen sides
				local edge = math.clamp(math.min(x, 1 - x) * 5, 0, 1)
				local shimmer = 0.5 + 0.5 * math.sin(x * 23 + t * 2.1 + band.phase)
				local opacity = (1 - band.base) * (0.7 + 0.3 * shimmer) * edge * alpha
				s.ImageTransparency = 1 - opacity
			end
		end
		return true
	end)
	return {
		fade = function(a: number, seconds: number)
			target = a
			fadeSpeed = if seconds > 0 then 3 / seconds else 60
		end,
		destroy = function()
			alive = false
			holder:Destroy()
		end,
	}
end
RevealFX.aurora = RevealFX.curtains

-- ============================================================================
-- Tilted orbital rings + constellation nodes (front/back depth)
-- ============================================================================

function RevealFX.orbit(stage: Stage, color: Color3): Handle
	local W = stage.size.X
	local zB, zF = stage.back.ZIndex, stage.front.ZIndex
	local list: { { obj: ImageLabel, base: number } } = {}
	local rings = {
		{ rx = W * 1.25, ry = W * 0.34, tilt = -18, speed = 0.55, base = 0.35 },
		{ rx = W * 1.05, ry = W * 0.26, tilt = 14, speed = -0.4, base = 0.5 },
	}
	local ringImgs: { ImageLabel } = {}
	for _, r in rings do
		local ring = img(stage.back, TEX.Ring, GOLD, UDim2.fromOffset(r.rx * 2, r.ry * 2), UDim2.fromScale(0.5, 0.5), zB, 1, r.tilt)
		table.insert(list, { obj = ring, base = r.base })
		table.insert(ringImgs, ring)
	end
	-- Nodes ride ring 1; lines join consecutive nodes (constellation)
	local NODES = 7
	local nodes: { ImageLabel } = {}
	local lines: { Frame } = {}
	for i = 1, NODES do
		local n = img(stage.front, TEX.Glow, if i % 3 == 0 then color else GOLD, UDim2.fromOffset(18, 18), UDim2.fromScale(0.5, 0.5), zF, 1)
		table.insert(nodes, n)
		table.insert(list, { obj = n, base = 0 })
		local l = Instance.new("Frame")
		l.BorderSizePixel = 0
		l.BackgroundColor3 = Color3.fromRGB(255, 236, 190)
		l.BackgroundTransparency = 1
		l.AnchorPoint = Vector2.new(0.5, 0.5)
		l.ZIndex = zF
		l.Parent = stage.front
		table.insert(lines, l)
	end
	local alpha = 0
	local target = 1
	local speed = 3
	local alive = true
	local phase = math.random() * math.pi * 2
	local r1 = rings[1]
	local tilt = math.rad(r1.tilt)
	local cosT, sinT = math.cos(tilt), math.sin(tilt)
	run(function(dt, t)
		if not alive or not stage.back.Parent then
			return false
		end
		alpha += (target - alpha) * math.clamp(dt * speed, 0, 1)
		local pts = {}
		local depth = {}
		for i = 1, NODES do
			local a = phase + t * r1.speed + (i / NODES) * math.pi * 2 + math.sin(i * 1.9) * 0.2
			local x, y = math.cos(a) * r1.rx, math.sin(a) * r1.ry
			local px, py = x * cosT - y * sinT, x * sinT + y * cosT
			pts[i] = Vector2.new(px, py)
			depth[i] = math.sin(a) -- lower half of the ring = in front
			local n = nodes[i]
			local parent = if depth[i] > 0 then stage.front else stage.back
			if n.Parent ~= parent then
				n.Parent = parent
				n.ZIndex = parent.ZIndex
			end
			local s = 14 + (depth[i] + 1) * 7
			n.Size = UDim2.fromOffset(s, s)
			n.Position = UDim2.new(0.5, px, 0.5, py)
			n.ImageTransparency = 1 - alpha * (0.55 + (depth[i] + 1) * 0.2)
		end
		for i = 1, NODES do
			local j = i % NODES + 1
			local a, b = pts[i], pts[j]
			local d = b - a
			local l = lines[i]
			local parent = if depth[i] + depth[j] > 0 then stage.front else stage.back
			if l.Parent ~= parent then
				l.Parent = parent
				l.ZIndex = parent.ZIndex
			end
			l.Position = UDim2.new(0.5, (a.X + b.X) / 2, 0.5, (a.Y + b.Y) / 2)
			l.Size = UDim2.fromOffset(d.Magnitude, 1)
			l.Rotation = math.deg(math.atan2(d.Y, d.X))
			l.BackgroundTransparency = 1 - alpha * 0.55
		end
		for i, ring in ringImgs do
			ring.Rotation = rings[i].tilt + math.sin(t * 0.6 + i) * 3
			ring.ImageTransparency = 1 - (1 - rings[i].base) * alpha
		end
		return true
	end)
	return {
		fade = function(a: number, seconds: number)
			target = a
			speed = if seconds > 0 then 3 / seconds else 60
		end,
		destroy = function()
			alive = false
			for _, n in nodes do
				n:Destroy()
			end
			for _, l in lines do
				l:Destroy()
			end
			for _, r in ringImgs do
				r:Destroy()
			end
		end,
	}
end

-- ============================================================================
-- Golden spiral: comets with streak tails + glitter dust, on a tilted ellipse
-- ============================================================================

function RevealFX.spiral(stage: Stage, color: Color3, intensity: number): Handle
	local W = stage.size.X
	local COMETS = math.clamp(math.floor(3 + intensity * 2), 3, 7)
	type Comet = { head: ImageLabel, tail: ImageLabel, a: number, w: number, r: number, wobble: number }
	local comets: { Comet } = {}
	local tilt = math.rad(-20)
	local cosT, sinT = math.cos(tilt), math.sin(tilt)
	for i = 1, COMETS do
		local tint = if i % 2 == 0 then GOLD else Color3.fromRGB(255, 246, 220):Lerp(color, 0.25)
		local tail = img(stage.front, TEX.Streak, tint, UDim2.fromOffset(W * 0.16, W * 0.75), UDim2.fromScale(0.5, 0.5), stage.front.ZIndex, 0.1)
		tail.AnchorPoint = Vector2.new(0.5, 0.08)
		local head = img(stage.front, TEX.Glow, WHITE:Lerp(tint, 0.4), UDim2.fromOffset(W * 0.26, W * 0.26), UDim2.fromScale(0.5, 0.5), stage.front.ZIndex, 0)
		table.insert(comets, {
			head = head,
			tail = tail,
			a = (i / COMETS) * math.pi * 2,
			w = 2.2 + math.random() * 0.8,
			r = 0.95 + math.random() * 0.3,
			wobble = math.random() * 6,
		})
	end
	-- Glitter dust: a fixed pool of sprites recycled (no create/destroy churn).
	type Dust = { obj: ImageLabel, born: number, life: number, vel: Vector2, size: number, live: boolean }
	local POOL = 40
	local dust: { Dust } = {}
	for i = 1, POOL do
		local o = img(stage.front, if i % 3 == 0 then TEX.Sparkle else TEX.Glow, if i % 4 == 0 then WHITE else GOLD, UDim2.fromOffset(6, 6), UDim2.fromScale(0.5, 0.5), stage.front.ZIndex, 1)
		o.Visible = false
		table.insert(dust, { obj = o, born = 0, life = 1, vel = Vector2.zero, size = 6, live = false })
	end
	local nextDust = 1
	local alpha = 1
	local target = 1
	local speed = 3
	local alive = true
	local emitAcc = 0
	local EMIT_PER_SECOND = 26 * intensity
	run(function(dt, t)
		if not alive or not stage.front.Parent then
			return false
		end
		alpha += (target - alpha) * math.clamp(dt * speed, 0, 1)
		for _, c in comets do
			c.a += c.w * dt
			local rr = W * c.r * (1 + math.sin(t * 1.3 + c.wobble) * 0.12)
			local x, y = math.cos(c.a) * rr, math.sin(c.a) * rr * 0.34
			local px, py = x * cosT - y * sinT, x * sinT + y * cosT
			local vx, vy = -math.sin(c.a) * rr, math.cos(c.a) * rr * 0.34
			local tvx, tvy = vx * cosT - vy * sinT, vx * sinT + vy * cosT
			local depthFront = math.sin(c.a) > 0
			local parent = if depthFront then stage.front else stage.back
			if c.head.Parent ~= parent then
				c.head.Parent = parent
				c.tail.Parent = parent
				c.head.ZIndex = parent.ZIndex
				c.tail.ZIndex = parent.ZIndex
			end
			c.head.Position = UDim2.new(0.5, px, 0.5, py)
			c.tail.Position = c.head.Position
			c.tail.Rotation = math.deg(math.atan2(tvx, -tvy)) + 180
			local depthAlpha = if depthFront then 1 else 0.55
			c.head.ImageTransparency = 1 - alpha * depthAlpha
			c.tail.ImageTransparency = 1 - alpha * 0.8 * depthAlpha
		end
		emitAcc = math.min(emitAcc + dt * EMIT_PER_SECOND * alpha, 3)
		while emitAcc >= 1 do
			emitAcc -= 1
			local d = dust[nextDust]
			nextDust = nextDust % POOL + 1
			local c = comets[math.random(1, #comets)]
			local parent = c.head.Parent :: Frame
			if d.obj.Parent ~= parent then
				d.obj.Parent = parent
				d.obj.ZIndex = parent.ZIndex
			end
			d.obj.Position = c.head.Position + UDim2.fromOffset(math.random(-10, 10), math.random(-6, 6))
			d.size = math.random(5, 12)
			d.born = t
			d.life = 0.5 + math.random() * 0.5
			d.vel = Vector2.new(math.random(-16, 16), math.random(-28, 4))
			d.live = true
			d.obj.Visible = true
		end
		for _, d in dust do
			if d.live then
				local p = (t - d.born) / d.life
				if p >= 1 then
					d.live = false
					d.obj.Visible = false
				else
					d.obj.Position += UDim2.fromOffset(d.vel.X * dt, d.vel.Y * dt)
					d.obj.ImageTransparency = 0.1 + p * 0.9
					local sz = d.size * (1 - p * 0.6)
					d.obj.Size = UDim2.fromOffset(sz, sz)
				end
			end
		end
		return true
	end)
	return {
		fade = function(a: number, seconds: number)
			target = a
			speed = if seconds > 0 then 3 / seconds else 60
		end,
		destroy = function()
			alive = false
			for _, c in comets do
				c.head:Destroy()
				c.tail:Destroy()
			end
			for _, d in dust do
				d.obj:Destroy()
			end
		end,
	}
end

-- ============================================================================
-- Build-up glow behind the card (suspense)
-- ============================================================================

function RevealFX.charge(stage: Stage, color: Color3, seconds: number): Handle
	local W = stage.size.X
	local glow = img(stage.back, TEX.Glow, WHITE:Lerp(color, 0.55), UDim2.fromOffset(W * 0.8, W * 0.8), UDim2.fromScale(0.5, 0.5), stage.back.ZIndex, 0.7)
	local cloud = img(stage.back, TEX.Cloud, GOLD:Lerp(color, 0.4), UDim2.fromOffset(W * 1.2, W * 1.2), UDim2.fromScale(0.5, 0.5), stage.back.ZIndex, 0.85)
	tween(glow, seconds, { Size = UDim2.fromOffset(W * 2.4, W * 2.4), ImageTransparency = 0.15 }, Enum.EasingStyle.Sine, Enum.EasingDirection.In)
	tween(cloud, seconds, { Size = UDim2.fromOffset(W * 2, W * 2), ImageTransparency = 0.5, Rotation = 40 }, Enum.EasingStyle.Sine, Enum.EasingDirection.In)
	local fade = fader({ { obj = glow, base = 0.15 }, { obj = cloud, base = 0.5 } })
	return {
		fade = fade,
		destroy = function()
			glow:Destroy()
			cloud:Destroy()
		end,
	}
end

-- ============================================================================
-- Impact burst at the flip: flash, rotating rays, gold puff, sparkle spiral
-- ============================================================================

function RevealFX.burst(stage: Stage, color: Color3, strength: number)
	local W = stage.size.X
	local zB, zF = stage.back.ZIndex, stage.front.ZIndex
	local flash = img(stage.front, TEX.Glow, WHITE, UDim2.fromOffset(W * 0.5, W * 0.5), UDim2.fromScale(0.5, 0.5), zF, 0)
	tween(flash, 0.45, { Size = UDim2.fromOffset(W * (2.6 + strength), W * (2.6 + strength)), ImageTransparency = 1 })
	local rays = img(stage.back, TEX.Rays, WHITE:Lerp(color, 0.5), UDim2.fromOffset(W * 1.1, W * 1.1), UDim2.fromScale(0.5, 0.5), zB, 0)
	tween(rays, 0.9, { Size = UDim2.fromOffset(W * (2.4 + strength * 0.6), W * (2.4 + strength * 0.6)), ImageTransparency = 1, Rotation = 35 })
	local glow = img(stage.back, TEX.Glow, color, UDim2.fromOffset(W * 1.5, W * 1.5), UDim2.fromScale(0.5, 0.5), zB, 0)
	tween(glow, 0.8, { Size = UDim2.fromOffset(W * 3.4, W * 3.4), ImageTransparency = 1 })
	local puff = img(stage.back, TEX.Cloud, GOLD, UDim2.fromOffset(W * 1.3, W * 1.3), UDim2.fromScale(0.5, 0.5), zB, 0.2)
	tween(puff, 1.1, { Size = UDim2.fromOffset(W * 2.8, W * 2.8), ImageTransparency = 1, Rotation = -50 })
	-- Sparkles spiralling outward
	local n = if strength < 0.3 then 0 else math.floor(10 + strength * 10)
	type P = { obj: ImageLabel, a: number, w: number, r1: number, life: number }
	local parts: { P } = {}
	for i = 1, n do
		local s = math.random(10, 26)
		local tint = if i % 3 == 0 then color elseif i % 3 == 1 then GOLD else WHITE
		local o = img(if i % 2 == 0 then stage.front else stage.back, if i % 2 == 0 then TEX.Sparkle else TEX.Glow, tint, UDim2.fromOffset(s, s), UDim2.fromScale(0.5, 0.5), if i % 2 == 0 then zF else zB, 0)
		table.insert(parts, { obj = o, a = math.random() * math.pi * 2, w = 3 + math.random() * 3, r1 = W * (1 + math.random() * 1.4), life = 0.8 + math.random() * 0.6 })
	end
	local t0 = os.clock()
	local tilt = math.rad(-20)
	run(function(_, t)
		local p = (t - t0)
		local any = p < 1.15 -- keep the flash / rays / puff alive until their tweens end
		for _, q in parts do
			local k = p / q.life
			if k < 1 and q.obj.Parent then
				any = true
				local e = 1 - (1 - k) ^ 3
				local a = q.a + q.w * e
				local r = 10 + (q.r1 - 10) * e
				local x, y = math.cos(a) * r, math.sin(a) * r * 0.45
				local px = x * math.cos(tilt) - y * math.sin(tilt)
				local py = x * math.sin(tilt) + y * math.cos(tilt) - k * 30
				q.obj.Position = UDim2.new(0.5, px, 0.5, py)
				q.obj.ImageTransparency = k * k
				q.obj.Rotation = a * 30
			elseif q.obj.Parent then
				q.obj:Destroy()
			end
		end
		if not any then
			flash:Destroy()
			rays:Destroy()
			glow:Destroy()
			puff:Destroy()
		end
		return any
	end)
end

-- ============================================================================
-- Converging light streaks (charge): comet streaks slide in toward the card
-- ============================================================================

function RevealFX.converge(stage: Stage, color: Color3, seconds: number): Handle
	local W = stage.size.X
	local N = 10
	type S = { obj: ImageLabel, a: number, born: number, life: number }
	local pool: { S } = {}
	for i = 1, N do
		local o = img(stage.back, TEX.Streak, if i % 2 == 0 then GOLD else WHITE:Lerp(color, 0.4), UDim2.fromOffset(W * 0.1, W * 0.7), UDim2.fromScale(0.5, 0.5), stage.back.ZIndex, 1)
		o.AnchorPoint = Vector2.new(0.5, 0.08) -- bright head leads
		o.Visible = false
		table.insert(pool, { obj = o, a = 0, born = -10, life = 0.55 })
	end
	local t0 = os.clock()
	local nextAt = t0
	local idx = 1
	local alive = true
	local alpha = 1
	run(function(_, t)
		if not alive or not stage.back.Parent then
			return false
		end
		-- spawn faster as the charge builds
		local k = math.clamp((t - t0) / math.max(0.1, seconds), 0, 1)
		if t >= nextAt and t - t0 < seconds then
			nextAt = t + 0.14 - k * 0.09
			local s = pool[idx]
			idx = idx % N + 1
			s.a = math.random() * math.pi * 2
			s.born = t
			s.life = 0.5 - k * 0.2
			s.obj.Visible = true
		end
		for _, s in pool do
			if s.obj.Visible then
				local p = (t - s.born) / s.life
				if p >= 1 then
					s.obj.Visible = false
				else
					local e = p * p
					local r = W * (2.4 - e * 2)
					local x, y = math.cos(s.a) * r, math.sin(s.a) * r * 0.75
					s.obj.Position = UDim2.new(0.5, x, 0.5, y)
					-- head points to the centre
					s.obj.Rotation = math.deg(math.atan2(-x, y))
					s.obj.ImageTransparency = 1 - math.sin(p * math.pi) * 0.85 * alpha
				end
			end
		end
		return true
	end)
	return {
		fade = function(a: number, _seconds: number)
			alpha = a
		end,
		destroy = function()
			alive = false
			for _, s in pool do
				s.obj:Destroy()
			end
		end,
	}
end

-- ============================================================================
-- Shockwave rings at the impact
-- ============================================================================

function RevealFX.shockwave(stage: Stage, color: Color3, strength: number)
	local W = stage.size.X
	for i = 1, 2 do
		task.delay((i - 1) * 0.09, function()
			if not stage.front.Parent then
				return
			end
			local ring = img(stage.front, TEX.Ring, if i == 1 then WHITE:Lerp(color, 0.3) else GOLD, UDim2.fromOffset(W * 0.5, W * 0.5 * 0.55), UDim2.fromScale(0.5, 0.5), stage.front.ZIndex, 0.05, -10)
			local size = W * (2.6 + strength * 0.8) * (if i == 1 then 1 else 0.8)
			local t = tween(ring, 0.6, { Size = UDim2.fromOffset(size, size * 0.55), ImageTransparency = 1 }, Enum.EasingStyle.Quart)
			t.Completed:Once(function()
				ring:Destroy()
			end)
		end)
	end
end

-- ============================================================================
-- Persistent radiance behind a revealed Rare+ card (slow rays + breathing glow)
-- ============================================================================

function RevealFX.radiance(parent: GuiObject, color: Color3, W: number, z: number, strength: number): Handle
	local glow = img(parent, TEX.Glow, WHITE:Lerp(color, 0.45), UDim2.fromOffset(W * 2.2, W * 2.2), UDim2.fromScale(0.5, 0.5), z, 1)
	local rays = img(parent, TEX.Rays, color, UDim2.fromOffset(W * 2, W * 2), UDim2.fromScale(0.5, 0.5), z, 1)
	local list = {
		{ obj = glow, base = 0.35 - strength * 0.1 },
		{ obj = rays, base = 0.45 - strength * 0.1 },
	}
	local fade = fader(list)
	fade(1, 0.4)
	local alive = true
	run(function(_, t)
		if not alive or not parent.Parent then
			return false
		end
		rays.Rotation = (t * 8) % 360
		local b = 1 + math.sin(t * 2.2) * 0.06
		glow.Size = UDim2.fromOffset(W * 2.2 * b, W * 2.2 * b)
		return true
	end)
	return {
		fade = fade,
		destroy = function()
			alive = false
			glow:Destroy()
			rays:Destroy()
		end,
	}
end

-- Twinkling Sparkle sprites popping around a card edge until the parent dies.
-- Uses 3 recycled sprites in the shared loop (no tasks / tweens per twinkle).
function RevealFX.twinkles(parent: GuiObject, color: Color3, size: Vector2, z: number, interval: number, alive: () -> boolean)
	type Tw = { obj: ImageLabel, born: number, life: number, peak: number }
	local pool: { Tw } = {}
	for i = 1, 3 do
		local o = img(parent, TEX.Sparkle, if i == 2 then GOLD else color, UDim2.fromOffset(1, 1), UDim2.fromScale(0.5, 0.5), z, 0)
		o.Visible = false
		table.insert(pool, { obj = o, born = -10, life = 0.8, peak = 20 })
	end
	local nextAt = os.clock() + math.random() * interval
	local idx = 1
	run(function(_, t)
		if not parent.Parent or not alive() then
			for _, p in pool do
				p.obj:Destroy()
			end
			return false
		end
		if t >= nextAt then
			nextAt = t + interval * (0.6 + math.random() * 0.8)
			local p = pool[idx]
			idx = idx % #pool + 1
			local side = math.random(1, 4)
			local u = math.random() - 0.5
			local m = 8
			local x = if side <= 2 then u * size.X else (if side == 3 then -1 else 1) * (size.X / 2 + m)
			local y = if side <= 2 then (if side == 1 then -1 else 1) * (size.Y / 2 + m) else u * size.Y
			p.obj.Position = UDim2.new(0.5, x, 0.5, y)
			p.born = t
			p.peak = math.random(14, 26)
			p.obj.Visible = true
		end
		for _, p in pool do
			if p.obj.Visible then
				local k = (t - p.born) / p.life
				if k >= 1 then
					p.obj.Visible = false
				else
					local sz = p.peak * math.sin(k * math.pi)
					p.obj.Size = UDim2.fromOffset(sz, sz)
					p.obj.Rotation = k * 70
				end
			end
		end
		return true
	end)
end

return RevealFX
