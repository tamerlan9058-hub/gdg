-- Карта планеты для вида из космоса (PlanetView, дальняя сфера): цвет и нормали в равнопромежуточной
-- проекции, снятые с самого рельефа, — из космоса видна та же планета, на которую садишься (так же
-- делает PlanetAlbedoMap в Unity). Запускать в Studio (Edit) через execute_luau: считает ~1 мин и
-- публикует две картинки (AssetService:CreatePlatformContentAsync), их rbxassetid — в
-- default.project.json, ReplicatedStorage.Assets.FarPlanet.
--
-- Раскладка: u = долгота (0..1 на восток от оси +X к +Z), v = от северного полюса (+Y) к южному;
-- направление (cos φ cos λ, sin φ, cos φ sin λ). PlanetView строит сферу с теми же UV.
--
-- Цвет — формула ChunkWorker (множитель палитры под материал MarsDust2), умноженная на средний
-- цвет текстуры MarsDust2; мелкие пятна и пласты на масштабе пикселя (3 км) усредняются, их нет.
-- Нормали — из перепадов высот между соседними пикселями, с усилением RELIEF: иначе рельеф в сотни
-- метров на пиксель в 3 км с орбиты не виден. Карта нормалей в касательных осях (восток, север, верх).

local AssetService = game:GetService("AssetService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
-- Свежая копия модуля: Studio кэширует require, и правки рельефа иначе не попадут в карту.
local PlanetRelief = require(Shared:WaitForChild("PlanetRelief"):Clone())
local PlanetSpec = require(Shared:WaitForChild("PlanetSpec"))

local W, H = 1024, 512
local RELIEF = 4
-- Средний цвет текстуры MarsDust2 (rbxassetid://77471461032677), sRGB.
local DUST = Color3.fromRGB(179, 116, 72)

local R = PlanetSpec.radius
local PI = math.pi
local clamp, max, abs, sqrt, floor = math.clamp, math.max, math.abs, math.sqrt, math.floor

local function smoothstep(a: number, b: number, x: number): number
	local t = clamp((x - a) / (b - a), 0, 1)
	return t * t * (3 - 2 * t)
end
local function lin(c: number): number
	return if c <= 0.04045 then c / 12.92 else ((c + 0.055) / 1.055) ^ 2.4
end
local function srgb(c: number): number
	c = clamp(c, 0, 1)
	return if c <= 0.0031308 then c * 12.92 else 1.055 * c ^ (1 / 2.4) - 0.055
end

-- 1. Рельеф в каждом пикселе: высота, горность, изменчивость.
local hBuf = buffer.create(W * H * 4)
local mBuf = buffer.create(W * H * 4)
local vBuf = buffer.create(W * H * 4)
local minW = 2 * (2 * PI * R / W)
local started = os.clock()
for j = 0, H - 1 do
	local lat = PI / 2 - (j + 0.5) / H * PI
	local cl, sl = math.cos(lat), math.sin(lat)
	for i = 0, W - 1 do
		local lon = (i + 0.5) / W * 2 * PI
		local h, mnt, var = PlanetRelief.sample(cl * math.cos(lon), sl, cl * math.sin(lon), minW, nil)
		local o = (j * W + i) * 4
		buffer.writef32(hBuf, o, h)
		buffer.writef32(mBuf, o, mnt)
		buffer.writef32(vBuf, o, var)
		if i % 256 == 255 then
			task.wait()
		end
	end
end
local sampled = os.clock() - started

local function height(i: number, j: number): number
	i %= W
	j = clamp(j, 0, H - 1)
	return buffer.readf32(hBuf, (j * W + i) * 4)
end

-- 2. Цвет и нормаль.
local dustR, dustG, dustB = lin(DUST.R), lin(DUST.G), lin(DUST.B)
local cBuf = buffer.create(W * H * 4)
local nBuf = buffer.create(W * H * 4)
local dy = PI * R / H
for j = 0, H - 1 do
	local lat = PI / 2 - (j + 0.5) / H * PI
	local dx = max(math.cos(lat), 0.05) * 2 * PI * R / W
	for i = 0, W - 1 do
		local o = (j * W + i) * 4
		local h = buffer.readf32(hBuf, o)
		local mnt = buffer.readf32(mBuf, o)
		local var = buffer.readf32(vBuf, o)
		local hE, hW, hN, hS = height(i + 1, j), height(i - 1, j), height(i, j - 1), height(i, j + 1)
		local gx = (hE - hW) / (2 * dx)
		local gy = (hN - hS) / (2 * dy)
		local slope = 1 - 1 / sqrt(1 + gx * gx + gy * gy)

		-- Палитра ChunkWorker (марсианский множитель под MarsDust2) без мелких пятен и пластов.
		local lowBasin = 1 - smoothstep(18, 65, h)
		local sandR, sandG, sandB = 1.00 + 0.03 * lowBasin, 0.87 + 0.04 * lowBasin, 0.78 + 0.03 * lowBasin
		local rockR, rockG, rockB = 0.72 * 1.06, 0.72 * 0.78, 0.72 * 0.68
		local rockBySlope = smoothstep(0.12, 0.46, slope)
		local rockByHeight = smoothstep(230, 390, h + var * 35) * 0.72
		local rockByMnt = mnt * smoothstep(95, 220, h) * 0.45
		local rockW = clamp(max(rockBySlope, rockByHeight + rockByMnt), 0, 1)
		local avgNbr = (hE + hW + hN + hS) * 0.25
		local ao = 1 - clamp((avgNbr - h) / max(dy * 1.4, 8), 0, 1) * 0.14
		-- Тон области в сотни км — тот же множитель, что у кусков рельефа.
		local lon = (i + 0.5) / W * 2 * PI
		local tr, tg, tb = PlanetRelief.regionTint(math.cos(lat) * math.cos(lon), math.sin(lat), math.cos(lat) * math.sin(lon))
		local r = (sandR + (rockR - sandR) * rockW) * ao * tr
		local g = (sandG + (rockG - sandG) * rockW) * ao * tg
		local b = (sandB + (rockB - sandB) * rockW) * ao * tb
		buffer.writeu8(cBuf, o, floor(srgb(lin(clamp(r, 0, 1)) * dustR) * 255 + 0.5))
		buffer.writeu8(cBuf, o + 1, floor(srgb(lin(clamp(g, 0, 1)) * dustG) * 255 + 0.5))
		buffer.writeu8(cBuf, o + 2, floor(srgb(lin(clamp(b, 0, 1)) * dustB) * 255 + 0.5))
		buffer.writeu8(cBuf, o + 3, 255)

		local nx, ny, nz = -RELIEF * gx, -RELIEF * gy, 1
		local inv = 1 / sqrt(nx * nx + ny * ny + nz * nz)
		buffer.writeu8(nBuf, o, floor((nx * inv * 0.5 + 0.5) * 255 + 0.5))
		buffer.writeu8(nBuf, o + 1, floor((ny * inv * 0.5 + 0.5) * 255 + 0.5))
		buffer.writeu8(nBuf, o + 2, floor((nz * inv * 0.5 + 0.5) * 255 + 0.5))
		buffer.writeu8(nBuf, o + 3, 255)
	end
	if j % 16 == 15 then
		task.wait()
	end
end

-- 3. Публикация.
local function publish(buf: buffer, name: string): string
	local img = AssetService:CreateEditableImage({ Size = Vector2.new(W, H) })
	img:WritePixelsBuffer(Vector2.zero, Vector2.new(W, H), buf)
	local ok, result = pcall(AssetService.CreatePlatformContentAsync, AssetService, img, Enum.AssetType.Image, { Name = name })
	img:Destroy()
	if not ok then
		return "ERR " .. (if typeof(result) == "table" then tostring(result.Code) .. ": " .. tostring(result.Message) else tostring(result))
	end
	return tostring(result.Uri)
end

return string.format(
	"sampled %d px in %.1f s\ncolor %s\nnormal %s",
	W * H,
	sampled,
	publish(cBuf, "Cosmos far planet color"),
	publish(nBuf, "Cosmos far planet normal")
)
