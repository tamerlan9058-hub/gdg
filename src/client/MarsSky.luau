--!optimize 2
-- Гибридное марсианское небо:
-- 1) У поверхности и в нижнем полёте (0..4,5 км) работает бесконечный скайбокс MarsSky5 + Atmosphere,
--    без ближней сферы MarsDustSky — все дальние горы, каньоны и иглы видны на десятки километров.
-- 2) На 4,5..6,5 км (когда даже самые высокие вулканы планеты уже ниже горизонта) плавно проявляется
--    верхний купол MarsDustSky в тон MarsSky5, а за ним незаметно включается звёздный скайбокс.
-- 3) Выше 6,5 км купол и Atmosphere плавно растворяются в звёздный космос, а вокруг диска
--    планеты проступает мягкий марсианский ободок FarHalo.

local ContentProvider = game:GetService("ContentProvider")
local Lighting = game:GetService("Lighting")
local Assets = game:GetService("AssetService")
local Spec = require(game:GetService("ReplicatedStorage").Shared.PlanetSpec)
local DayLight = require(script.Parent.DayLight)

local updateHorizon = require(script.Parent.MarsHorizon)
local Settings = require(script.Parent.Settings)
local Sky = {}
local rgb = Color3.fromRGB

local DAY_FACES = {
	Bk = 13550711399,
	Dn = 13550712305,
	Ft = 13550713311,
	Lf = 13550715935,
	Rt = 13550717149,
	Up = 13550717752,
}

local SPACE_FACES = {
	Bk = 90388467202147,
	Dn = 86903685775821,
	Ft = 73531691435666,
	Lf = 96816405251354,
	Rt = 72725858465816,
	Up = 131775446348743,
}

local HANDOFF_START = 4500
local HANDOFF_SWAP = 6500
-- Дневной свет (DayLight), при котором дневное небо сменяется звёздным, и ночной рассеянный свет.
local NIGHT_SWAP = 0.3
local NIGHT_AMBIENT = rgb(38, 48, 76)
local NIGHT_OUTDOOR = rgb(66, 93, 140)

local function smooth(lo: number, hi: number, h: number): number
	local t = math.clamp((h - lo) / (hi - lo), 0, 1)
	return t * t * (3 - 2 * t)
end

local function shell(name: string, rows, segments: number, dome: boolean)
	local mesh = assert(Assets:CreateEditableMesh(), "No mesh budget for " .. name)
	local previous, lastColors
	for _, row in rows do
		local ring, colors = {}, {}
		for i = 1, segments do
			local a = 2 * math.pi * (i - 1) / segments
			local x, y = math.cos(a), math.sin(a)
			local p = if dome
				then Vector3.new(x * math.cos(row[1]), math.sin(row[1]), y * math.cos(row[1]))
				else Vector3.new(x * row[1], y * row[1], 0)
			ring[i] = mesh:AddVertex(p)
			colors[i] = mesh:AddColor(row[2], row[3] * (if dome then 1 else 0.55 + 0.44 * y))
		end
		if previous then
			local function tri(a, b, c, u, v, w)
				local f = mesh:AddTriangle(a, b, c)
				mesh:SetFaceColors(f, { u, v, w })
			end
			for i = 1, segments do
				local j = i % segments + 1
				tri(previous[i], previous[j], ring[i], lastColors[i], lastColors[j], colors[i])
				tri(previous[j], ring[j], ring[i], lastColors[j], colors[j], colors[i])
			end
		end
		previous, lastColors = ring, colors
	end
	local part = Assets:CreateMeshPartAsync(Content.fromObject(mesh), { CollisionFidelity = Enum.CollisionFidelity.Box })
	part.Name = name
	part.Anchored, part.CanCollide, part.CanQuery, part.CanTouch, part.CastShadow = true, false, false, false, false
	part.Material = Enum.Material.Neon
	part.Color = Color3.new(1, 1, 1)
	part.DoubleSided = true
	part.Transparency = if dome then 0.005 else 0.72
	if dome then
		part.Size = Vector3.one * 1600
	end
	return part
end

local function initShells()
	-- Палитра подобрана под MarsSky5 (тёплый пыльно-песчаный градиент от горизонта к зениту),
	-- нижний край гаснет строго выше опущенного горизонта рельефа на высоте >= 2,6 км.
	Sky.dome = shell("MarsDustSky", {
		{ -math.pi / 2, rgb(92, 56, 38), 0 },
		{ -0.055, rgb(112, 72, 48), 0 },
		{ -0.015, rgb(134, 92, 66), 0.35 },
		{ 0.02, rgb(154, 112, 82), 0.92 },
		{ 0.08, rgb(148, 106, 78), 1 },
		{ 0.28, rgb(130, 88, 62), 1 },
		{ 0.68, rgb(114, 74, 50), 1 },
		{ math.pi / 2, rgb(104, 65, 43), 1 },
	}, 64, true)
	Sky.halo = shell("FarHalo", {
		{ 0.932, rgb(32, 13, 9), 0 },
		{ 0.982, rgb(94, 48, 29), 0.23 },
		{ 0.998, rgb(178, 117, 81), 0.63 },
		{ 1.002, rgb(184, 116, 73), 0.76 },
		{ 1.009, rgb(147, 81, 48), 0.41 },
		{ 1.024, rgb(79, 40, 22), 0.13 },
		{ 1.056, rgb(27, 11, 6), 0 },
	}, 192, false)
end

local function applySkyMode(mode: "day" | "space")
	if Sky.mode == mode or not Sky.skybox then
		return
	end
	Sky.mode = mode
	local faces = if mode == "day" then DAY_FACES else SPACE_FACES
	for face, id in faces do
		(Sky.skybox :: any)["Skybox" .. face] = "rbxassetid://" .. id
	end
end

function Sky.start(sunRays: SunRaysEffect)
	Sky.sunRays = sunRays
	local sky = Lighting:FindFirstChildOfClass("Sky") or Instance.new("Sky")
	sky.CelestialBodiesShown = true
	sky.SunAngularSize, sky.MoonAngularSize, sky.StarCount = 10, 0, 0
	sky.Parent = Lighting
	Sky.skybox = sky
	Sky.mode = nil
	applySkyMode("day")

	Sky.atmo = Lighting:FindFirstChildOfClass("Atmosphere") or Instance.new("Atmosphere", Lighting)
	Sky.cc = Lighting:FindFirstChildOfClass("ColorCorrectionEffect") or Instance.new("ColorCorrectionEffect", Lighting)

	task.spawn(function()
		local ids = {}
		for _, id in DAY_FACES do
			table.insert(ids, "rbxassetid://" .. id)
		end
		for _, id in SPACE_FACES do
			table.insert(ids, "rbxassetid://" .. id)
		end
		pcall(function()
			ContentProvider:PreloadAsync(ids)
		end)
	end)
	task.spawn(function()
		local ok, err = pcall(initShells)
		if not ok then
			warn("[MarsSky]", err)
		end
	end)
end

function Sky.update(camera, frame, h)
	h = math.max(0, h)
	local air = math.exp(-h / 10500) * (1 - smooth(3500, 16500, h))
	local dust = 1 - smooth(1200, 44000, h)
	local day = 0.6 * air + 0.4 * dust
	-- Смена дня и ночи (DayLight): солнце для этой рамки и дневной свет у камеры. Пыльное небо
	-- светится только днём; ночью у поверхности — тёмная дымка со звёздами.
	local light = DayLight.apply(frame, camera.CFrame.Position, air)
	local lit = day * light
	local night = air * (1 - light)
	-- Звёзды вместо дневного скайбокса — посреди сумерек; смену прячет загустевшая пыль.
	local dusk = math.exp(-((light - NIGHT_SWAP) / 0.18) ^ 2) * air

	-- В космосе нет нарисованных гор. Окклюзия там определяется самой планетой.
	applySkyMode(if h >= HANDOFF_SWAP or light < NIGHT_SWAP then "space" else "day")

	local visible = updateHorizon(Sky.skybox, camera.CFrame.Position, Sky.mode == "day", h)
	local direct = visible * (1-night)
	local ultra = Settings.ultra
	local golden = if ultra then (1-smooth(.05,.48,Lighting:GetSunDirection().Y))*lit else 0
	local stars = if ultra and Sky.mode=="space" then 2200 else 0
	if Sky.skybox.StarCount ~= stars then Sky.skybox.StarCount = stars end
	Sky.sunRays.Intensity = (if ultra then .046 + .024 * golden else .035) * direct
	-- Во время заката гаснет прямой свет, но остаётся подсветка неба.
	-- Добавляем лунный свет только когда источник уже под горизонтом.
	local moon = math.max(0, 1 - 2*light) * air
	local brightness = 2.35 * (1 - (1-visible*math.min(1, light*2))*air) + 9 * moon
	Lighting.ExposureCompensation = 0.05 + 0.64 * night

	local atmo = Sky.atmo
	local density = 0.25 * air + 0.35 * dusk - 0.015 * night
	local haze = 1.85 * air + 3 * dusk - 0.47 * night
	atmo.Glare = 0.35 * air * light * visible
	atmo.Offset = 0.22 * air
	local color = rgb(64, 43, 39):Lerp(rgb(218, 160, 122), lit):Lerp(rgb(58, 48, 58), night)
	local decay = rgb(74, 41, 34):Lerp(rgb(138, 84, 66), lit):Lerp(rgb(40, 34, 46), night)

	-- Ночью у поверхности рассеянный свет не гаснет совсем: в темноте надо видеть монстров.
	local ambient = rgb(16, 12, 12):Lerp(rgb(74, 48, 42), lit):Lerp(NIGHT_AMBIENT, night)
	local outdoor = rgb(23, 17, 17):Lerp(rgb(132, 92, 76), lit):Lerp(NIGHT_OUTDOOR, night)
	Lighting.ColorShift_Bottom = rgb(0, 0, 0):Lerp(rgb(152, 86, 66), lit)
	local top = rgb(250, 237, 223):Lerp(rgb(255, 212, 178), day):Lerp(rgb(75, 155, 255), night)
	local diffuse = 0.25 * lit

	local cc = Sky.cc
	cc.Brightness = 0.02 * (day + night)
	local contrast, saturation = 0.115 - 0.035 * day - 0.127 * night, -0.14 - 0.08 * day
	local tint = rgb(255, 251, 248):Lerp(rgb(255, 240, 230), day):Lerp(rgb(187, 228, 255), night)

	if ultra then
		-- Прозрачный воздух в полдень, тёплая пыль в контровом свете,
		-- холодный отражённый свет в тенях. Переход на орбиту остаётся плавным.
		density -= .045*lit + .045*night
		haze -= .44*lit + .55*night
		color = color:Lerp(rgb(230,194,159),lit*.7):Lerp(rgb(70,88,126),night)
		decay = decay:Lerp(rgb(158,95,75),golden)
		ambient = ambient:Lerp(rgb(52,48,60),lit)
		outdoor = outdoor:Lerp(rgb(106,93,99),lit)
		top = top:Lerp(rgb(255,231,205),lit*(1-golden))
		brightness *= 1 + .16*lit
		diffuse = .32*lit + .08*night
		contrast += .044*lit
		saturation += .055*lit
		tint = tint:Lerp(rgb(255,248,243),lit)
	end

	Lighting.Brightness = brightness
	atmo.Density = density
	atmo.Haze = haze
	atmo.Color = color
	atmo.Decay = decay
	Lighting.Ambient = ambient
	Lighting.OutdoorAmbient = outdoor
	Lighting.ColorShift_Top = top
	Lighting.EnvironmentDiffuseScale = diffuse
	cc.Contrast = contrast
	cc.Saturation = saturation
	cc.TintColor = tint

	local eye = camera.CFrame.Position
	local x, y, z = frame:toReal(eye)
	local dx, dy, dz = x - Spec.centerX, y - Spec.centerY, z - Spec.centerZ
	local up = frame:directionToLocal(dx, dy, dz).Unit

	if Sky.dome then
		local dome = Sky.dome
		local domeOpacity: number
		if h <= HANDOFF_START then
			domeOpacity = 0
		elseif h < HANDOFF_SWAP then
			domeOpacity = smooth(HANDOFF_START, HANDOFF_SWAP, h)
		else
			domeOpacity = (1 - smooth(HANDOFF_SWAP, 44000, h)) * math.exp(-(h - HANDOFF_SWAP) / 14500)
		end

		if domeOpacity > 0.002 then
			local right = Vector3.zAxis:Cross(up)
			if right.Magnitude < 0.01 then
				right = Vector3.xAxis:Cross(up)
			end
			local dip = math.sqrt(h * (2 * Spec.radius + h)) / Spec.radius
			dome.CFrame = CFrame.fromMatrix(eye - up * (dip * 800), right.Unit, up)
			dome.LocalTransparencyModifier = 1 - domeOpacity
			-- Купол в тонах дневного неба; ночью он тёмный.
			dome.Color = Color3.new(1, 1, 1):Lerp(rgb(30, 26, 34), 1 - light)
			dome.Parent = workspace
		else
			dome.Parent = nil
		end
	end

	if Sky.halo then
		local halo = Sky.halo
		local weight = smooth(5500, 37000, h)
		if weight > 0 then
			local k = math.sqrt(dx * dx + dy * dy + dz * dz) / Spec.radius
			local tangent = math.sqrt(math.max(0.001, k * k - 1))
			-- Place the ring just in front of the nearer representation,
			-- along the actual sightline to Mars, at its exact angular radius.
			local radius = math.min(810, math.min(1000, Settings.horizonReach / tangent) * (k - 1) * 0.88 / tangent)
			local sun = Lighting:GetSunDirection()
			local side = sun:Cross(up)
			if side.Magnitude < 0.001 then
				side = camera.CFrame.RightVector
			end
			halo.Size = Vector3.new(radius * 2.112, radius * 2.112, 0.05)
			halo.CFrame = CFrame.fromMatrix(eye - up * (radius * tangent), side.Unit, up:Cross(side.Unit), up)
			halo.LocalTransparencyModifier = 1 - weight
			halo.Parent = workspace
		else
			halo.Parent = nil
		end
	end
end

return Sky
