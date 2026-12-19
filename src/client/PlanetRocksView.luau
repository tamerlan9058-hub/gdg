--!optimize 2
-- Потоковая подгрузка и пулинг 3D-камней и добываемых рудных жил вокруг игрока.
-- Использует готовые модели из ReplicatedStorage.Assets.MarsRocks (без создания деталей в пике кадра).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local FloatingOrigin = require(script.Parent.FloatingOrigin)
local Shared = ReplicatedStorage:WaitForChild("Shared")
local PlanetRocks = require(Shared:WaitForChild("PlanetRocks"))

type Frame = FloatingOrigin.Frame
type RockSite = PlanetRocks.RockSite

local sqrt = math.sqrt
local abs = math.abs
local floor = math.floor

local DISCOVER_BUDGET = 0.0005
local CLONES_PER_FRAME = 2
local PLACES_PER_FRAME = 5
local RELEASE_PER_FRAME = 20
local COLLIDE_DIST = 165
local LIGHT_DIST = 260
local MAX_SCALE = 1.5
local FAST_FLIGHT_SPEED = 140

type PooledRock = {
	model: Model,
	prefab: string,
	parts: { BasePart },
	baseCollide: { boolean },
	baseQuery: { boolean },
	lights: { PointLight },
	visible: boolean,
	solid: boolean,
	lit: boolean,
	baseCFrame: CFrame,
	born: number,
}

type Layer = {
	name: string,
	spacing: number,
	range: number,
	rediscover: number,
	isOre: boolean,
	getSite: (number, number, number) -> RockSite?,
	known: { [number]: RockSite | false },
	sites: { RockSite },
	active: { [RockSite]: PooledRock },
	placedFrame: { [RockSite]: Frame },
	search: thread?,
	searchX: number,
	searchY: number,
	searchZ: number,
	hasSearched: boolean,
	count: number,
}

export type PlanetRocksView = typeof(setmetatable(
	{} :: {
		centerX: number,
		centerY: number,
		centerZ: number,
		radius: number,
		folder: Folder,
		templates: { [string]: Model },
		pools: { [string]: { PooledRock } },
		modelToEntry: { [Model]: PooledRock },
		depleted: { [string]: boolean },
		decor: Layer,
		ore: Layer,
		frame: number,
		clonesLeft: number,
		placesLeft: number,
		decorCount: number,
		oreCount: number,
		settled: boolean,
		lastSpace: Frame?,
		lastScale: number,
		lastCamera: Vector3,
		pad: {number}?,
		fading: boolean,
	},
	{} :: any
))

local PlanetRocksView = {}
PlanetRocksView.__index = PlanetRocksView

local function wrapModel(model: Model, prefab: string): PooledRock
	local parts: { BasePart } = {}
	local baseCollide: { boolean } = {}
	local baseQuery: { boolean } = {}
	local lights: { PointLight } = {}
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			if d.Name ~= "Root" then
				table.insert(parts, d)
				table.insert(baseCollide, d.CanCollide)
				table.insert(baseQuery, d.CanQuery)
			end
			d.Anchored = true
			d.CanTouch = false
		elseif d:IsA("PointLight") then
			table.insert(lights, d)
		end
	end
	return {
		model = model,
		prefab = prefab,
		parts = parts,
		baseCollide = baseCollide,
		baseQuery = baseQuery,
		lights = lights,
		visible = false,
		solid = false,
		lit = false,
		baseCFrame = CFrame.identity,
		born = 0,
	}
end

local function hideEntry(entry: PooledRock)
	if entry.visible then
		for _, part in entry.parts do
			part.LocalTransparencyModifier = 1
			part.CanCollide = false
			part.CanQuery = false
		end
		entry.visible = false
		entry.solid = false
	end
	if entry.lit then
		for _, light in entry.lights do
			light.Enabled = false
		end
		entry.lit = false
	end
end

local function showEntry(entry: PooledRock, solid: boolean, lit: boolean)
	if not entry.visible then
		for i, part in entry.parts do
			part.LocalTransparencyModifier = 0
			part.CanCollide = if solid then entry.baseCollide[i] else false
			part.CanQuery = if solid then entry.baseQuery[i] else false
		end
		entry.visible = true
		entry.solid = solid
	elseif entry.solid ~= solid then
		for i, part in entry.parts do
			part.CanCollide = if solid then entry.baseCollide[i] else false
			part.CanQuery = if solid then entry.baseQuery[i] else false
		end
		entry.solid = solid
	end
	if entry.lit ~= lit then
		for _, light in entry.lights do
			light.Enabled = lit
		end
		entry.lit = lit
	end
end

-- Спрятанный камень (LocalTransparencyModifier = 1) Roblox не отсекает: пока он в кадре, видеокарта
-- его обрабатывает. На поверхности ~200 таких из пула стоили ~2–3 мс. Уносим их за дальнюю плоскость;
-- при новом показе камень ставится на место заново (placedFrame сброшен).
local PARKED = CFrame.new(0, -5e5, 0)

local function releaseSite(self: PlanetRocksView, layer: Layer, site: RockSite)
	local entry = layer.active[site]
	if not entry then
		return
	end
	hideEntry(entry)
	entry.model:PivotTo(PARKED)
	entry.model:SetAttribute("Mineable", false)
	entry.model:SetAttribute("RockKey", nil)
	layer.active[site] = nil
	layer.placedFrame[site] = nil
	local pool = self.pools[entry.prefab]
	if pool then
		table.insert(pool, entry)
	end
end

local function acquireEntry(self: PlanetRocksView, prefab: string): PooledRock?
	local pool = self.pools[prefab]
	if not pool then
		return nil
	end
	local entry = table.remove(pool)
	if entry then
		return entry
	end
	if self.clonesLeft <= 0 then
		return nil
	end
	local template = self.templates[prefab]
	if not template then
		return nil
	end
	self.clonesLeft -= 1
	local clone = template:Clone()
	local wrapped = wrapModel(clone, prefab)
	for _, part in wrapped.parts do
		part.LocalTransparencyModifier = 1
		part.CanCollide = false
		part.CanQuery = false
	end
	for _, light in wrapped.lights do
		light.Enabled = false
	end
	clone.Parent = self.folder
	self.modelToEntry[clone] = wrapped
	return wrapped
end

local function discoverLayer(self: PlanetRocksView, layer: Layer, ux: number, uy: number, uz: number): ({ RockSite }, { [number]: RockSite | false })
	local spacing = layer.spacing
	local radius = self.radius
	local u = { ux, uy, uz }
	local k = if abs(ux) >= abs(uy) and abs(ux) >= abs(uz) then 1 elseif abs(uy) >= abs(uz) then 2 else 3
	local i1, i2 = k % 3 + 1, (k + 1) % 3 + 1
	local c1, c2 = u[i1] * radius, u[i2] * radius
	local sign = if u[k] >= 0 then 1 else -1
	local reach = layer.range + 2 * spacing
	local found: { RockSite } = {}
	local visited: { [number]: RockSite | false } = {}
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
					local pkey = PlanetRocks.packCell(cell[1], cell[2], cell[3])
					local site = layer.known[pkey]
					if site == nil then
						site = layer.getSite(cell[1], cell[2], cell[3]) or false
					end
					visited[pkey] = site
					if site then
						table.insert(found, site)
					end
					if os.clock() > deadline then
						coroutine.yield()
						deadline = os.clock() + DISCOVER_BUDGET
					end
				end
			end
		end
	end

	local cx, cy, cz = self.centerX + ux * radius, self.centerY + uy * radius, self.centerZ + uz * radius
	table.sort(found, function(a, b)
		local dax, day, daz = a.x - cx, a.y - cy, a.z - cz
		local dbx, dby, dbz = b.x - cx, b.y - cy, b.z - cz
		return (dax * dax + day * day + daz * daz) < (dbx * dbx + dby * dby + dbz * dbz)
	end)
	return found, visited
end

local function makeLayer(name: string, spacing: number, range: number, rediscover: number, isOre: boolean, getSite: (number, number, number) -> RockSite?): Layer
	return {
		name = name,
		spacing = spacing,
		range = range,
		rediscover = rediscover,
		isOre = isOre,
		getSite = getSite,
		known = {},
		sites = {},
		active = {},
		placedFrame = {},
		search = nil,
		searchX = 0,
		searchY = 0,
		searchZ = 0,
		hasSearched = false,
		count = 0,
	}
end

function PlanetRocksView.new(spec): PlanetRocksView
	local folder = Instance.new("Folder")
	folder.Name = "PlanetRocks"
	folder.Parent = Workspace

	local templates: { [string]: Model } = {}
	local pools: { [string]: { PooledRock } } = {}

	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local marsRocks = assets and assets:FindFirstChild("MarsRocks")
	if marsRocks then
		for _, cat in marsRocks:GetChildren() do
			for _, model in cat:GetChildren() do
				if model:IsA("Model") then
					templates[model.Name] = model
					pools[model.Name] = {}
				end
			end
		end
		-- У кристаллов поверх формы лежат отдельные плоские грани: полупрозрачные и белые, они
		-- висят на кристалле листками. Убираем их. Кристалл без светящегося ядра делаем
		-- непрозрачным: двусторонняя сетка сквозь стекло показывала изнанку.
		for _, model in templates do
			local core = false
			for _, d in model:GetDescendants() do
				if d:IsA("BasePart") and d.Name:find("Facet") then
					d:Destroy()
				elseif d:IsA("BasePart") and d.Name:find("Core") then
					core = true
				end
			end
			for _, d in model:GetDescendants() do
				if not core and d:IsA("BasePart") and d.Material == Enum.Material.Glass then
					d.Transparency = 0
				end
			end
		end
		for name, variant in PlanetRocks.VARIANTS do
			local source = templates[variant.from]
			if not source then
				continue
			end
			local model = source:Clone()
			model.Name = name
			for _, d in model:GetDescendants() do
				if d:IsA("BasePart") and d.Name ~= "Root" and d.Material ~= Enum.Material.Sandstone then
					d.Color = if d.Material == Enum.Material.Neon then variant.glow else variant.color
				elseif d:IsA("Light") then
					d.Color = variant.glow
				end
			end
			templates[name] = model
			pools[name] = {}
		end
	else
		warn("[PlanetRocksView] ReplicatedStorage.Assets.MarsRocks не найден")
	end

	local self: PlanetRocksView = setmetatable({
		centerX = spec.centerX,
		centerY = spec.centerY,
		centerZ = spec.centerZ,
		radius = spec.radius,
		folder = folder,
		templates = templates,
		pools = pools,
		modelToEntry = {},
		depleted = {},
		decor = makeLayer("Decor", PlanetRocks.DECOR_SPACING, PlanetRocks.DECOR_RANGE, 55, false, PlanetRocks.getDecorSite),
		ore = makeLayer("Ore", PlanetRocks.ORE_SPACING, PlanetRocks.ORE_RANGE, 70, true, PlanetRocks.getOreSite),
		frame = 0,
		clonesLeft = 0,
		placesLeft = 0,
		decorCount = 0,
		oreCount = 0,
		settled = false,
		fading = false,
		lastSpace = nil,
		lastScale = 1,
		lastCamera = Vector3.zero,
	}, PlanetRocksView)

	return self
end

-- Временная цель обучения. Только уже показанные, доступные для добычи жилы.
function PlanetRocksView.nearestOre(self: PlanetRocksView, position: Vector3): Model?
	local best, nearest = math.huge, nil
	for site, entry in self.ore.active do
		if site.mineable then
			local distance = (entry.baseCFrame.Position - position).Magnitude
			if distance < best then best, nearest = distance, entry.model end
		end
	end
	return nearest
end

function PlanetRocksView.getFolder(self: PlanetRocksView): Folder
	return self.folder
end

function PlanetRocksView.getBaseCFrame(self: PlanetRocksView, model: Model): CFrame?
	local entry = self.modelToEntry[model]
	return if entry then entry.baseCFrame else nil
end

function PlanetRocksView.syncDepleted(self: PlanetRocksView, keys: { string })
	table.clear(self.depleted)
	for _, key in keys do
		self.depleted[key] = true
	end
	for _, site in self.ore.sites do
		if self.depleted[site.key] and self.ore.active[site] then
			releaseSite(self, self.ore, site)
		end
	end
	self.settled = false
end

function PlanetRocksView.markDepleted(self: PlanetRocksView, key: string)
	self.depleted[key] = true
	local position, resource
	for _, site in self.ore.sites do
		if site.key == key and self.ore.active[site] then
			position,resource = self.ore.active[site].model:GetPivot().Position,site.resourceType
			releaseSite(self, self.ore, site)
			break
		end
	end
	self.settled = false
	return position, resource
end

function PlanetRocksView.markRespawned(self: PlanetRocksView, key: string)
	self.depleted[key] = nil
	self.settled = false
end

function PlanetRocksView.setHidden(self: PlanetRocksView, hidden: boolean)
	if not hidden then
		return
	end
	for _, layer in { self.decor, self.ore } do
		for _, site in layer.sites do
			if layer.active[site] then
				releaseSite(self, layer, site)
			end
		end
		layer.count = 0
	end
	self.decorCount = 0
	self.oreCount = 0
	self.settled = false
end

-- Clear the temporary landing footprint locally. No ore is consumed and
-- no shared site or depleted state is modified.
function PlanetRocksView:setPad(pose: CFrame?)
	if pose then
		self.pad = { FloatingOrigin.current:toReal(pose.Position) }
	else
		self.pad = nil
	end
	self.settled = false
end

local function stepLayer(
	self: PlanetRocksView,
	layer: Layer,
	ux: number,
	uy: number,
	uz: number,
	viewX: number,
	viewY: number,
	viewZ: number,
	space: Frame,
	rot: CFrame,
	focusX: number,
	focusY: number,
	focusZ: number,
	hasFocus: boolean
)
	if not layer.search then
		local mx = (ux - layer.searchX) * self.radius
		local my = (uy - layer.searchY) * self.radius
		local mz = (uz - layer.searchZ) * self.radius
		if not layer.hasSearched or mx * mx + my * my + mz * mz > layer.rediscover * layer.rediscover then
			layer.search = coroutine.create(discoverLayer)
			layer.searchX, layer.searchY, layer.searchZ = ux, uy, uz
			layer.hasSearched = true
		end
	end

	local search = layer.search
	if search then
		local ok, found, visited = coroutine.resume(search, self, layer, ux, uy, uz)
		if not ok then
			warn("[PlanetRocksView] " .. tostring(found))
			layer.search = nil
		elseif coroutine.status(search) == "dead" then
			local kept: { [RockSite]: boolean } = {}
			for _, site in found do
				kept[site] = true
			end
			for _, site in layer.sites do
				if not kept[site] then
					releaseSite(self, layer, site)
				end
			end
			layer.sites = found
			layer.known = visited
			layer.search = nil
		end
	end

	local rangeSq = layer.range * layer.range
	local collideSq = COLLIDE_DIST * COLLIDE_DIST
	local lightSq = LIGHT_DIST * LIGHT_DIST
	local shown = 0
	local now,pad = os.clock(),self.pad

	for _, site in layer.sites do
		local hidden = pad and (site.x-pad[1])^2 + (site.y-pad[2])^2 + (site.z-pad[3])^2 < 36^2
		if hidden or (layer.isOre and self.depleted[site.key]) then
			if layer.active[site] then
				releaseSite(self, layer, site)
			end
			continue
		end

		local dx, dy, dz = site.x - viewX, site.y - viewY, site.z - viewZ
		local distSq = dx * dx + dy * dy + dz * dz
		if distSq <= rangeSq then
			local entry = layer.active[site]
			if not entry then
				if self.placesLeft <= 0 then
					continue
				end
				entry = acquireEntry(self, site.prefab)
				if not entry then
					continue
				end
				self.placesLeft -= 1
				entry.born = now
				layer.active[site] = entry
				layer.placedFrame[site] = nil
				if abs(entry.model:GetScale() - site.scale) > 0.005 then
					entry.model:ScaleTo(site.scale)
				end
				if site.mineable then
					entry.model:SetAttribute("Mineable", true)
					entry.model:SetAttribute("RockKey", site.key)
					entry.model:SetAttribute("CellX", site.ix)
					entry.model:SetAttribute("CellY", site.iy)
					entry.model:SetAttribute("CellZ", site.iz)
					entry.model:SetAttribute("ResourceType", site.resourceType)
					entry.model:SetAttribute("DisplayName", site.displayName)
					entry.model:SetAttribute("MaxHP", site.maxHP)
					entry.model:SetAttribute("Yield", site.yield)
				else
					entry.model:SetAttribute("Mineable", false)
					entry.model:SetAttribute("RockKey", nil)
				end
			end

			if layer.placedFrame[site] ~= space then
				local pos = space:toLocal(site.x, site.y, site.z)
				local cf = CFrame.new(pos) * rot * site.rot
				entry.baseCFrame = cf
				entry.model:PivotTo(cf)
				layer.placedFrame[site] = space
			end

			local solid = false
			if hasFocus then
				local fx, fy, fz = site.x - focusX, site.y - focusY, site.z - focusZ
				solid = (fx * fx + fy * fy + fz * fz) <= collideSq
			end
			local lit = distSq <= lightSq
			showEntry(entry, solid, lit)
			local t = math.clamp((sqrt(distSq)/layer.range-.65)/.35,0,1)
			local age = math.min(1,(now-entry.born)/.32)
			if age<1 then self.fading=true end
			local fade = 1-(1-t*t*(3-2*t))*age
			for _,part in entry.parts do
				if abs(part.LocalTransparencyModifier-fade)>.035 or (fade==0 and part.LocalTransparencyModifier>0) then
					part.LocalTransparencyModifier = fade
				end
			end
			shown += 1
		elseif layer.active[site] then
			releaseSite(self, layer, site)
		end
	end
	layer.count = shown
end

local function drainHidden(self: PlanetRocksView, budget: number)
	local left = budget
	local function drainLayer(layer: Layer)
		for site in layer.active do
			releaseSite(self, layer, site)
			left -= 1
			if left <= 0 then
				return
			end
		end
	end
	drainLayer(self.decor)
	if left > 0 then
		drainLayer(self.ore)
	end
	local dc, oc = 0, 0
	for _ in self.decor.active do dc += 1 end
	for _ in self.ore.active do oc += 1 end
	self.decor.count, self.ore.count = dc, oc
	self.decorCount, self.oreCount = dc, oc
	self.settled = false
end

function PlanetRocksView.update(self: PlanetRocksView, camera: Vector3, space: Frame, scale: number, focus: Vector3?, speed: number?, altitude: number?)
	if scale > MAX_SCALE or (altitude and altitude > 420) or (speed or 0) > FAST_FLIGHT_SPEED then
		-- Плавный сброс камней по 20 моделей за кадр: без одномоментного фриза на взлёте/форсаже.
		if self.decorCount + self.oreCount > 0 then
			drainHidden(self, RELEASE_PER_FRAME)
		end
		return
	end
	local originShifted = self.lastSpace ~= nil and self.lastSpace ~= space
	self.frame += 1
	if
		self.settled
		and self.lastSpace == space
		and scale == 1
		and self.lastScale == 1
		and (self.lastCamera - camera).Magnitude < 1.5
		and self.frame % 10 ~= 0
	then
		return
	end
	self.lastSpace, self.lastScale, self.lastCamera = space, scale, camera
	self.settled = false

	local viewX, viewY, viewZ = space:toReal(camera)
	local rx, ry, rz = viewX - self.centerX, viewY - self.centerY, viewZ - self.centerZ
	local distance = sqrt(rx * rx + ry * ry + rz * rz)
	local ux, uy, uz = rx / distance, ry / distance, rz / distance

	local focusX, focusY, focusZ = viewX, viewY, viewZ
	local hasFocus = scale == 1
	if focus and hasFocus then
		focusX, focusY, focusZ = space:toReal(focus)
	end

	self.fading = false
	self.clonesLeft = if originShifted then 0 else CLONES_PER_FRAME
	self.placesLeft = if originShifted then 0 else PLACES_PER_FRAME
	local rot = space:rotation()

	-- Сначала добываемые рудные жилы, чтобы они появлялись первыми при старте.
	stepLayer(self, self.ore, ux, uy, uz, viewX, viewY, viewZ, space, rot, focusX, focusY, focusZ, hasFocus)
	stepLayer(self, self.decor, ux, uy, uz, viewX, viewY, viewZ, space, rot, focusX, focusY, focusZ, hasFocus)

	self.oreCount = self.ore.count
	self.decorCount = self.decor.count
	self.settled = not self.fading and self.ore.search == nil and self.decor.search == nil and self.clonesLeft > 0 and self.placesLeft > 0
end

return PlanetRocksView
