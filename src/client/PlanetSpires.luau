--!optimize 2
-- Иглы и каменные столбы (Spires), как PlanetSpireGeometry в Unity: отдельные модели поверх рельефа
-- (в сетке земли их нет, см. PlanetRelief.spireSite), видные за много километров. Меш на каждую иглу,
-- как у Unity, не влезет в бюджет памяти EditableMesh, поэтому иглы — растянутые копии нескольких
-- шаблонов: профиль SpireHeight из SpireFeature.cs при трёх сужениях (Taper) и двух узорах граней.
-- Положение — в настоящих координатах; в рамку плавающего начала и в уменьшенный мир на высоте
-- (scale > 1, как в PlanetView) их ставит update одним Workspace:BulkMoveTo.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CubeSphere = require(Shared:WaitForChild("CubeSphere"))
local PlanetRelief = require(Shared:WaitForChild("PlanetRelief"))
local PlanetSpec = require(Shared:WaitForChild("PlanetSpec"))
local FloatingOrigin = require(script.Parent.FloatingOrigin)
local NoiseD = require(Shared:WaitForChild("NoiseD"))
local AssetService = game:GetService("AssetService")
local PlanetTextures = require(script.Parent.PlanetTextures)
local PlanetView = require(script.Parent.PlanetView)

type Frame = FloatingOrigin.Frame
type MeshPiece = { template: MeshPart, size: Vector3, center: Vector3 }

local sqrt = math.sqrt
local abs = math.abs
local floor = math.floor
local min = math.min
local max = math.max
local clamp = math.clamp
local cos = math.cos
local sin = math.sin

local SPIRES = PlanetRelief.SPIRES
local TWO_PI = math.pi * 2

-- Иглы видны до этого расстояния, студы. У Unity для этой планеты ~16 км (PlanetSpireGeometry.m_Range),
-- но дальше 12 км игла ниже шести пикселей.
local RANGE = 11200
-- Список игл пересобирается, когда зритель ушёл от прошлой сборки дальше этого.
local REDISCOVER = 1000
-- Время на поиск игл за кадр, сек.
local DISCOVER_BUDGET = 0.001
-- Новых моделей за кадр: пока грузится планета, копия встаёт в Workspace за несколько мс, а 150 игл
-- разом — это кадр в полсекунды. Ушедшие из круга модели возвращаются в пул и остаются в Workspace.
local CLONES_PER_FRAME = 2
-- Твёрдые — только иглы ближе этого к игроку.
local COLLIDE_DIST = 300
-- Выше этого масштаба мира (высота камеры / 2500, PlanetView) игл уже не разглядеть.
local MAX_SCALE = 1.22
-- Землю под иглой берём с подробностью ближних кусков рельефа (PlanetView: ~2 клетки по 10 студов).
local GROUND_MIN_WAVELENGTH = 21

-- Шаблоны: сужений (Taper) и узоров граней.
local TAPER_STEPS = 3
local VARIANTS = 2
-- Осыпь у подножия — до FOOT радиусов; ниже неё стенка на SKIRT высот иглы под землю, чтобы на склоне
-- и на грубом дальнем рельефе игла не висела над землёй (у Unity дно на max(100 м, 2 радиуса) ниже).
local FOOT = 1.65
local SKIRT = 1.2
-- У дальних скал глубокая подземная стенка могла выступать сквозь соседний чанк.
local FAR_SKIRT = .055
-- Уровни детализации используют один профиль. Ближняя сетка гуще у плеча.
local SECTORS = 32
local Settings = require(script.Parent.Settings)
local NEAR_DISTANCE = 1200
local TEMPLATE_COUNT = TAPER_STEPS * VARIANTS
local RING_R = {
	0.018, 0.045, 0.08, 0.125, 0.18, 0.24, 0.31, 0.38, 0.46, 0.54, 0.61, 0.67, 0.72, 0.76,
	0.79, 0.82, 0.85, 0.88, 0.91, 0.94, 0.97, 1, 1.035, 1.075, 1.13, 1.21, 1.32, 1.47, FOOT,
}
local FAR_R = { 0.08, 0.22, 0.4, 0.57, 0.7, 0.8, 0.87, 0.94, 1.02, 1.13, 1.3, FOOT }
local TYPICAL_RADIUS, TYPICAL_HEIGHT, TYPICAL_GROUND = 30, 88, 130
local SPAWN_X, SPAWN_Y, SPAWN_Z = PlanetSpec.spawnX, PlanetSpec.spawnY, PlanetSpec.spawnZ

local function smoothstep(a: number, b: number, x: number): number
	local t = clamp((x - a) / (b - a), 0, 1)
	return t * t * (3 - 2 * t)
end

-- Как SpireHeight, шум берётся в точке кольца, до вычисления сужения.
local function profile(r: number, x: number, z: number, taper: number, variant: number): number
	local facets = NoiseD.fbm(x + variant * 37.7, variant * 13.1, -z, 0.6, 2, SPIRES.facetsSeed, 0)
	local t = r / (1 + SPIRES.fluting * facets)
	local body = if t < 1 then smoothstep(1, 1 - 0.25 * (1 - taper), t) * (1 - taper * t * t * 0.5) else 0
	body = min(body, max(1 - t, 0) ^ taper)
	local foot = clamp(1 - r / 1.6, 0, 1)
	-- Слабые уступы по плоскостям напластования.
	local phase = body * 6 + 0.36 * facets
	body += 0.020 * sin(TWO_PI * phase) * smoothstep(0, 0.22, body) * smoothstep(1, 0.94, body)
	return (body * 0.92 + foot * foot * 0.08) * TYPICAL_HEIGHT
end

-- Снимок статической сетки освобождает изменяемую память до следующего шаблона.
local function bake(mesh: EditableMesh, near: boolean): MeshPiece?
	mesh:RemoveUnused()
	local center, size = mesh:GetCenter(), mesh:GetSize()
	local ok, result, content = pcall(function()
		return AssetService:CreateDataModelContentAsync(Content.fromObject(mesh))
	end)
	mesh:Destroy()
	if not ok or result ~= Enum.CreateContentResult.Success then
		return nil
	end
	local built, part = pcall(function()
		return AssetService:CreateMeshPartAsync(content, {
			CollisionFidelity = if near then Enum.CollisionFidelity.Default else Enum.CollisionFidelity.Box,
			RenderFidelity = Enum.RenderFidelity.Precise,
		})
	end)
	if not built or not part then
		return nil
	end
	part.Name = "Spire"
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.CastShadow = near
	part.Color = Color3.new(1, 1, 1)
	PlanetTextures.applySpire(part)
	part.Size = size
	part.LocalTransparencyModifier = 1
	return { template = part, size = size, center = center }
end

local function buildTemplate(taper: number, variant: number, near: boolean): MeshPiece?
	local sectors = if near then SECTORS else 12
	local rings = if near then RING_R else FAR_R
	local pos = { Vector3.new(0, TYPICAL_HEIGHT, 0) }
	for _, r in rings do
		for s = 0, sectors - 1 do
			local a = s * TWO_PI / sectors
			local x, z = r * cos(a), r * sin(a)
			table.insert(pos, Vector3.new(x * TYPICAL_RADIUS, profile(r, x, z, taper, variant), z * TYPICAL_RADIUS))
		end
	end
	local function ring(k: number, s: number): number
		return 2 + (k - 1) * sectors + s % sectors
	end
	local tris = {}
	local normals = table.create(#pos, Vector3.zero)
	local function tri(a: number, b: number, c: number)
		local n = (pos[b] - pos[a]):Cross(pos[c] - pos[a])
		normals[a] += n
		normals[b] += n
		normals[c] += n
		table.insert(tris, {a, b, c})
	end
	for s = 0, sectors - 1 do
		tri(1, ring(1, s + 1), ring(1, s))
		for k = 1, #rings - 1 do
			local a, b, c, d = ring(k, s), ring(k+1, s), ring(k+1, s+1), ring(k, s+1)
			tri(a, c, b)
			tri(a, d, c)
		end
	end

	-- Замыкающая стенка не меняет нормали осыпи.
	local skirtDepth = (if near then SKIRT else FAR_SKIRT) * TYPICAL_HEIGHT
	local last = #pos
	for layer = 0, 1 do
		for s = 0, sectors - 1 do
			local p = pos[ring(#rings, s)]
			table.insert(pos, p - Vector3.yAxis * (layer * skirtDepth))
			table.insert(normals, p.Unit)
		end
	end
	local bottom = #pos + 1
	pos[bottom] = Vector3.new(0, -skirtDepth, 0)
	normals[bottom] = -Vector3.yAxis
	for s = 1, sectors do
		local a, d = last + s, last + s % sectors + 1
		local b, c = a + sectors, d + sectors
		table.insert(tris, {a, c, b})
		table.insert(tris, {a, d, c})
		table.insert(tris, {bottom, b, c})
	end
	local mesh = AssetService:CreateEditableMesh()
	if not mesh then return nil end
	local vs, ns, cs, uv, wrap = {}, {}, {}, {}, {}
	local repeats = math.round(TWO_PI * TYPICAL_RADIUS / 16)
	for i, p in pos do
		local n = normals[i].Unit
		if near and i > 1 and i <= last then
			-- Сохраняем уклон для палитры. Убираем резкие вертикальные блики на гранях.
			local radial = Vector3.new(p.X,0,p.Z).Unit
			local soft = radial*sqrt(max(0,1-n.Y*n.Y)) + Vector3.yAxis*n.Y
			n = n:Lerp(soft,0.42).Unit
		end
		local y = max(p.Y, 0)
		local slope = if i > last then 0 else 1 - n.Y
		-- Марсианская окраска-множитель под PBR-материал MarsCliffRock1 (светлая пыльная осыпь -> слоистый рыже-красный камень).
		local rockW = smoothstep(0.16, 0.48, slope)
		local strata = sin(y * 0.42 + p.X * 0.05 + p.Z * 0.04) * 0.55 + sin(y * 1.15 - p.X * 0.08) * 0.25
		local footR, footG, footB = 1.00, 0.88, 0.78
		local rkR = clamp(0.90 + strata * 0.11, 0.65, 1.00)
		local rkG = clamp(0.73 + strata * 0.09, 0.50, 0.92)
		local rkB = clamp(0.64 + strata * 0.07, 0.42, 0.84)
		local color = Color3.new(
			footR + (rkR - footR) * rockW,
			footG + (rkG - footG) * rockW,
			footB + (rkB - footB) * rockW
		)
		vs[i], ns[i], cs[i] = mesh:AddVertex(p), mesh:AddNormal(n), mesh:AddColor(color, 1)
		local s = (i - 2) % sectors
		uv[i] = mesh:AddUV(Vector2.new(s / sectors * repeats, p.Y / 16))
		if s == 0 then wrap[i] = mesh:AddUV(Vector2.new(repeats, p.Y / 16)) end
	end
	for i, t in tris do
		local a, b, c = t[1], t[2], t[3]
		local f = mesh:AddTriangle(vs[a], vs[b], vs[c])
		mesh:SetFaceNormals(f, {ns[a], ns[b], ns[c]})
		mesh:SetFaceColors(f, {cs[a], cs[b], cs[c]})
		local seam = (a-2) % sectors == sectors-1 and a ~= 1 or (c-2) % sectors == sectors-1
		local ub, uc = seam and wrap[b] or uv[b], seam and wrap[c] or uv[c]
		local ua = uv[a]
		if a == 1 then
			ua = mesh:AddUV(Vector2.new(((c-2) % sectors + 0.5) * repeats / sectors, TYPICAL_HEIGHT / 16))
		end
		mesh:SetFaceUVs(f, {ua, ub, uc})
		if i % 320 == 0 then task.wait() end
	end
	return bake(mesh, near)
end



local function project(frame: Frame, camera: Vector3, inv: number, x: number, y: number, z: number): Vector3
	x, y, z = x - frame.x, y - frame.y, z - frame.z
	return Vector3.new(
		camera.X + (x * frame.rightX + y * frame.rightY + z * frame.rightZ - camera.X) * inv,
		camera.Y + (x * frame.upX + y * frame.upY + z * frame.upZ - camera.Y) * inv,
		camera.Z + (x * frame.backX + y * frame.backY + z * frame.backZ - camera.Z) * inv
	)
end

local function cellKey(ix: number, iy: number, iz: number): number
	return (ix + 2048) + (iy + 2048) * 4096 + (iz + 2048) * 16777216
end

type Spire = {
	face: number, u: number, v: number,
	chunk: PlanetView.Node?,
	groundX: number, groundY: number, groundZ: number,
	-- Подножие в настоящих координатах.
	x: number,
	y: number,
	z: number,
	-- Поворот в настоящих осях: Y — по вертикали планеты, вокруг неё — свой угол.
	rot: CFrame,
	-- Растяжение шаблона до этой иглы.
	scale: Vector3,
	template: number,
	activeTemplate: number,
	born: number?,
	part: MeshPart?,
	placedFrame: Frame?,
	placedScale: number,
	solid: boolean,
}

export type PlanetSpires = typeof(setmetatable(
	{} :: {
		centerX: number,
		centerY: number,
		centerZ: number,
		radius: number,
		folder: Folder,
		templates: { MeshPiece }?,
		pools: { [number]: { MeshPart } },
		-- Ячейки сетки игл с прошлой сборки: игла или false, если её там нет.
		known: { [number]: Spire | false },
		sites: { Spire },
		search: thread?,
		searchX: number,
		searchY: number,
		searchZ: number,
		hasSearched: boolean,
		frame: number,
		clonesLeft: number,
		count: number,
		baking: boolean,
		settled: boolean?,
		lastSpace: Frame?,
		lastScale: number?,
		lastReach: number?,
		lastCamera: Vector3,
	},
	{} :: any
))

local PlanetSpires = {}
PlanetSpires.__index = PlanetSpires

local function makeSpire(self: PlanetSpires, ix: number, iy: number, iz: number): Spire?
	local site = PlanetRelief.spireSite(ix, iy, iz)
	if not site then
		return nil
	end
	local dx, dy, dz = site.dx, site.dy, site.dz
	local radius = self.radius
	-- Площадка спавна свободна.
	local clear = site.radius * FOOT + 15
	if 2 * radius * radius * (1 - (dx * SPAWN_X + dy * SPAWN_Y + dz * SPAWN_Z)) < clear * clear then
		return nil
	end
	local ground, land = PlanetRelief.spireGround(dx, dy, dz, GROUND_MIN_WAVELENGTH)
	local height = site.height * land
	if height < 1 then
		return nil
	end
	local r = radius + ground
	local taperSpan = SPIRES.taperMax - SPIRES.taperMin
	local step = if taperSpan > 0 then math.round((site.taper - SPIRES.taperMin) / taperSpan * (TAPER_STEPS - 1)) else 0
	local up = Vector3.new(dx, dy, dz)
	local ref = if abs(dy) < 0.92 then Vector3.yAxis else Vector3.xAxis
	local right = ref:Cross(up).Unit
	local back = right:Cross(up).Unit
	local yaw = (site.hash % 65536) / 65536 * TWO_PI
	local face, u, v = CubeSphere.faceUV(dx, dy, dz)
	return {
		face = face, u = u, v = v,
		groundX = 0, groundY = 0, groundZ = 0,
		x = self.centerX + dx * r,
		y = self.centerY + dy * r,
		z = self.centerZ + dz * r,
		rot = CFrame.fromMatrix(Vector3.zero, right, up, back) * CFrame.Angles(0, yaw, 0),
		scale = Vector3.new(site.radius / TYPICAL_RADIUS, height / TYPICAL_HEIGHT, site.radius / TYPICAL_RADIUS),
		activeTemplate = 0,
		template = clamp(step, 0, TAPER_STEPS - 1) * VARIANTS + (site.hash // 65536) % VARIANTS + 1,
		part = nil,
		placedFrame = nil,
		placedScale = 0,
		solid = false,
	}
end

-- Иглы вокруг точки (ux, uy, uz) на поверхности. Иглы стоят в ячейках 3D-сетки, лежащих у сферы:
-- по двум осям, меньше всего смотрящим вдоль вертикали, перебираем столбцы ячеек, а в каждом —
-- несколько ячеек там, где столбец пересекает сферу. Работает в потоке и уступает кадр по бюджету.
local function discover(self: PlanetSpires, ux: number, uy: number, uz: number): ({ Spire }, { [number]: Spire | false })
	local spacing = SPIRES.spacing
	local radius = self.radius
	-- Поиск ячеек в осях Unity (z -> -z), т.к. PlanetRelief.spireSite работает в осях Unity.
	local u = { ux, uy, -uz }
	local k = if abs(ux) >= abs(uy) and abs(ux) >= abs(uz) then 1 elseif abs(uy) >= abs(uz) then 2 else 3
	local i1, i2 = k % 3 + 1, (k + 1) % 3 + 1
	local c1, c2 = u[i1] * radius, u[i2] * radius
	local sign = if u[k] >= 0 then 1 else -1
	local reach = RANGE + 2 * spacing
	local found: { Spire } = {}
	local visited: { [number]: Spire | false } = {}
	local cell = { 0, 0, 0 }
	local deadline = os.clock() + DISCOVER_BUDGET
	for a = floor((c1 - reach) / spacing), floor((c1 + reach) / spacing) do
		for b = floor((c2 - reach) / spacing), floor((c2 + reach) / spacing) do
			local ca, cb = (a + 0.5) * spacing, (b + 0.5) * spacing
			local da, db = ca - c1, cb - c2
			local rest = radius * radius - ca * ca - cb * cb
			if da * da + db * db <= reach * reach and rest > 0 then
				local ck = floor(sign * sqrt(rest) / spacing)
				cell[i1], cell[i2] = a, b
				for kk = ck - 2, ck + 2 do
					cell[k] = kk
					local key = cellKey(cell[1], cell[2], cell[3])
					local spire = self.known[key]
					if spire == nil then
						spire = makeSpire(self, cell[1], cell[2], cell[3]) or false
					end
					visited[key] = spire
					if spire then
						table.insert(found, spire)
					end
					if os.clock() > deadline then
						coroutine.yield()
						deadline = os.clock() + DISCOVER_BUDGET
					end
				end
			end
		end
	end
	-- Ближние первыми: модели для них появятся раньше (CLONES_PER_FRAME).
	local cx, cy, cz = self.centerX + ux * radius, self.centerY + uy * radius, self.centerZ + uz * radius
	local function distSq(spire: Spire): number
		local dx, dy, dz = spire.x - cx, spire.y - cy, spire.z - cz
		return dx * dx + dy * dy + dz * dz
	end
	table.sort(found, function(a, b)
		return distSq(a) < distSq(b)
	end)
	return found, visited
end

local function release(self: PlanetSpires, spire: Spire)
	local part = spire.part
	if not part then
		return
	end
	part.LocalTransparencyModifier = 1
	part.CanCollide = false
	spire.part = nil
	spire.solid = false
	table.insert(self.pools[spire.activeTemplate], part)
end

local function acquire(self: PlanetSpires, template: number): MeshPart?
	local part = table.remove(self.pools[template])
	if part then
		return part
	end
	if self.clonesLeft <= 0 then
		return nil
	end
	self.clonesLeft -= 1
	local templates = self.templates :: { MeshPiece }
	local clone = templates[template].template:Clone()
	clone.LocalTransparencyModifier = 1
	clone.CanCollide = false
	clone.CanQuery = false
	clone.CanTouch = false
	clone.Parent = self.folder
	return clone
end

function PlanetSpires.new(spec): PlanetSpires
	local folder = Instance.new("Folder")
	folder.Name = "PlanetSpires"
	folder.Parent = Workspace

	local self: PlanetSpires = setmetatable({
		centerX = spec.centerX,
		centerY = spec.centerY,
		centerZ = spec.centerZ,
		radius = spec.radius,
		folder = folder,
		templates = nil,
		pools = {},
		known = {},
		sites = {},
		search = nil,
		searchX = 0,
		searchY = 0,
		searchZ = 0,
		hasSearched = false,
		frame = 0,
		clonesLeft = 0,
		count = 0,
		baking = false,
		lastCamera = Vector3.zero,
	}, PlanetSpires)

	if SPIRES.spacing <= 0 or SPIRES.chance <= 0 then
		return self
	end

	-- Шаблоны — когда готов материал рельефа: их цвет под его дальней версией. Заодно иглы
	-- не отнимают кадры у первых кусков планеты.
	self.baking = true
	local started = false
	PlanetTextures.initAsync(function()
		if started then
			return
		end
		started = true
		local built: { MeshPiece } = {}
		for step = 0, TAPER_STEPS - 1 do
			local taper = SPIRES.taperMin + (SPIRES.taperMax - SPIRES.taperMin) * step / max(1, TAPER_STEPS - 1)
			for variant = 1, VARIANTS do
				local piece = buildTemplate(taper, variant, false)
				if not piece then
					self.baking = false
					warn("[PlanetSpires] шаблон иглы не построился")
					return
				end
				table.insert(built, piece)
				self.pools[#built] = {}
				task.wait()
			end
		end
		self.templates = built
		for i = 1, TEMPLATE_COUNT do
			local step = (i - 1) // VARIANTS
			local taper = SPIRES.taperMin + (SPIRES.taperMax - SPIRES.taperMin) * step / (TAPER_STEPS - 1)
			local piece = buildTemplate(taper, (i - 1) % VARIANTS + 1, true)
			if piece then
				built[TEMPLATE_COUNT + i] = piece
				self.pools[TEMPLATE_COUNT + i] = {}
			else
				warn("[PlanetSpires] Near template", i)
			end
			task.wait()
		end
		self.baking = false
	end)
	return self
end

function PlanetSpires.setHidden(self: PlanetSpires, hidden: boolean)
	if hidden then
		for _, spire in self.sites do
			release(self, spire)
		end
		self.count = 0
		self.settled = false
	end
end

local function drainHidden(self: PlanetSpires, budget: number)
	local released = 0
	local remaining = 0
	for _, spire in self.sites do
		if spire.part then
			if released < budget then
				release(self, spire)
				released += 1
			else
				remaining += 1
			end
		end
	end
	self.count = remaining
	self.settled = false
end

function PlanetSpires.update(self: PlanetSpires, camera: Vector3, space: Frame, view: PlanetView.PlanetView, focus: Vector3?)
	local scale = view.scale
	if scale > MAX_SCALE then
		if self.count > 0 then drainHidden(self, 24) end
		return
	end
	local originShifted = self.lastSpace ~= nil and self.lastSpace ~= space
	self.frame += 1
	if self.settled and self.lastSpace == space and scale == 1 and self.lastScale == 1
		and self.lastReach == Settings.terrainReach and (self.lastCamera-camera).Magnitude < .01 and self.frame % 10 ~= 0 then
		return
	end
	self.lastSpace, self.lastScale, self.lastCamera = space, scale, camera
	self.lastReach = Settings.terrainReach
	self.settled = false
	local viewX, viewY, viewZ = space:toReal(camera)
	local rx, ry, rz = viewX - self.centerX, viewY - self.centerY, viewZ - self.centerZ
	local distance = sqrt(rx * rx + ry * ry + rz * rz)
	local ux, uy, uz = rx / distance, ry / distance, rz / distance
	if distance-self.radius>8500 then
		if self.count > 0 then drainHidden(self, 24) end
		return
	end

	-- Поиск игл вокруг — в своём потоке, понемногу каждый кадр.
	if not self.search then
		local mx = (ux - self.searchX) * self.radius
		local my = (uy - self.searchY) * self.radius
		local mz = (uz - self.searchZ) * self.radius
		if not self.hasSearched or mx * mx + my * my + mz * mz > REDISCOVER * REDISCOVER then
			self.search = coroutine.create(discover)
			self.searchX, self.searchY, self.searchZ = ux, uy, uz
			self.hasSearched = true
		end
	end
	local search = self.search
	if search then
		local ok, found, visited = coroutine.resume(search, self, ux, uy, uz)
		if not ok then
			warn("[PlanetSpires] " .. tostring(found))
			self.search = nil
		elseif coroutine.status(search) == "dead" then
			-- Иглы, оставшиеся за кругом поиска, возвращают свои модели в пул.
			local kept: { [Spire]: boolean } = {}
			for _, spire in found do
				kept[spire] = true
			end
			for _, spire in self.sites do
				if not kept[spire] then
					release(self, spire)
				end
			end
			self.sites = found
			self.known = visited
			self.search = nil
		end
	end

	local templates = self.templates
	if not templates then
		return
	end

	self.clonesLeft = if originShifted then 0 else CLONES_PER_FRAME
	local fx, fy, fz = 0, 0, 0
	local hasFocus = focus ~= nil and scale == 1
	if focus and hasFocus then
		fx, fy, fz = space:toReal(focus)
	end
	local rot = space:rotation()
	local moveParts: { BasePart } = {}
	local moveCFrames: { CFrame } = {}
	local shown = 0
	local now, fading = os.clock(), false
	local rangeSq = RANGE * RANGE
	local detailRange = if Settings.ultra then 2100 else NEAR_DISTANCE
	for _, spire in self.sites do
		local dx, dy, dz = spire.x - viewX, spire.y - viewY, spire.z - viewZ
		local distSq = dx * dx + dy * dy + dz * dz
		if distSq <= rangeSq then
			local id = spire.template
			local near = if spire.activeTemplate > TEMPLATE_COUNT then detailRange*1.14 else detailRange
			if distSq < near^2 and templates[id + TEMPLATE_COUNT] then
				id += TEMPLATE_COUNT
			end
			local part = spire.part
			if not part or spire.activeTemplate ~= id then
				local nextPart = acquire(self, id)
				if not nextPart then continue end
				if not part then spire.born = now end
				release(self, spire)
				part = nextPart
				spire.activeTemplate = id
				spire.part = part
				spire.placedFrame = nil
				spire.placedScale = 0
			end
			-- Твёрдая скала рядом с игроком всегда остаётся в физических координатах.
			local ax, ay, az = spire.x - fx, spire.y - fy, spire.z - fz
			local solid = hasFocus and id > TEMPLATE_COUNT and ax*ax + ay*ay + az*az <= COLLIDE_DIST^2
			if solid ~= spire.solid then
				spire.solid = solid
				part.CanCollide = solid
			end
			local d = sqrt(distSq)
			-- Скала и её основание должны оказаться на одной глубине.
			local chunk = spire.chunk
			if not chunk or not view.shown[chunk] then
				chunk = view:shownAt(spire.face, spire.u, spire.v)
				spire.chunk = chunk
				if chunk then
					spire.groundX, spire.groundY, spire.groundZ = view:surfacePoint(chunk, spire.u, spire.v)
				end
				spire.placedFrame = nil
			end
			local useScale = if solid then 1 elseif chunk then chunk.placedScale
				else Settings.terrainScale(view.renderScale, d, spire.placedScale)
			local needResize = spire.placedScale ~= useScale
			if spire.placedFrame ~= space or needResize or useScale ~= 1 then
				local piece = templates[spire.activeTemplate]
				local s = spire.scale / useScale
				if needResize then
					part.Size = piece.size * s
					spire.placedScale = useScale
				end
				local x,y,z = spire.x, spire.y, spire.z
				if chunk and id <= TEMPLATE_COUNT then
					x,y,z = spire.groundX, spire.groundY, spire.groundZ
				end
				local pos = if useScale == 1
					then space:toLocal(x,y,z)
					else project(space, camera, 1 / useScale, x,y,z)
				table.insert(moveParts, part)
				table.insert(moveCFrames, CFrame.new(pos) * rot * spire.rot * CFrame.new(piece.center * s))
				spire.placedFrame = space
			end
			local age = clamp((now-(spire.born or 0))/.45,0,1)
			if age<1 then fading=true end
			local fade = 1-age*(1-smoothstep(RANGE*.72,RANGE,d))*(1-smoothstep(5500,8500,distance-self.radius))
			if abs(part.LocalTransparencyModifier-fade)>.003 or (fade==0 and part.LocalTransparencyModifier>0) then
				part.LocalTransparencyModifier = fade
			end
			shown += 1
		elseif spire.part then
			release(self, spire)
		end
	end
	if #moveParts > 0 then
		Workspace:BulkMoveTo(moveParts, moveCFrames, Enum.BulkMoveMode.FireCFrameChanged)
	end
	self.count = shown
	self.settled = not fading and self.search == nil and self.clonesLeft > 0
end

return PlanetSpires
