--!optimize 2
-- Планета Марс: квадродерево на гранях куба (CubeSphere), параллельная генерация чанков на 6 Actor-воркерах
-- (Parallel Luau), нативные трипланарные PBR-материалы (MaterialVariant MarsDust2 / MarsCliffRock1 без швов LOD
-- и без растяжения на обрывах), адаптивные вертикальные юбки, динамический AABB actualMeshScale и твёрдая опора.

local AssetService = game:GetService("AssetService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CubeSphere = require(Shared:WaitForChild("CubeSphere"))
local PlanetRelief = require(Shared:WaitForChild("PlanetRelief"))
local ChunkWorker = require(script.Parent.ChunkWorker)
local FloatingOrigin = require(script.Parent.FloatingOrigin)
local PlanetTextures = require(script.Parent.PlanetTextures)
local Settings = require(script.Parent.Settings)
local surfaceDetail = require(script.Parent.SurfaceDetail)
local terrainShadow = require(script.Parent.TerrainShadow)

type Frame = FloatingOrigin.Frame

local sqrt = math.sqrt
local abs = math.abs
local min = math.min
local max = math.max
local clamp = math.clamp
local acos = math.acos
local asin = math.asin
local round = math.round
local vec3 = Vector3.new
local rgb = Color3.fromRGB
local readf32 = buffer.readf32
local readf64 = buffer.readf64
local readu8 = buffer.readu8

-- Сетка куска из ChunkWorker (12×12 = 288 треугольников рельефа + 96 треугольников юбки = 384).
local GRID = ChunkWorker.GRID
local N = ChunkWorker.N
local POINTS = ChunkWorker.POINTS
local SKIRT_COUNT = ChunkWorker.SKIRT_COUNT
local TRIS_PER_CHUNK = GRID * GRID * 2 + SKIRT_COUNT * 2

local OFF_POINTS = ChunkWorker.OFF_POINTS
local OFF_LPOS = ChunkWorker.OFF_LPOS
local OFF_NORMS = ChunkWorker.OFF_NORMS
local OFF_COLS = ChunkWorker.OFF_COLS
local OFF_RELIEF = ChunkWorker.OFF_RELIEF
local OFF_SKIRTS = ChunkWorker.OFF_SKIRTS

-- Поперечник самых мелких кусков у ног (~3.8 студа на клетку — резкие обрывы каньонов и столовых гор).
local LEAF_SPAN = 64
local SPLIT = 1.065
local MAX_PART = 2000
local MIN_WAVELENGTH_CELLS = 2
local TRUE_SCALE_ALTITUDE = 9000
local VIEW_DISTANCE = 122000
local UPLOAD_BUDGET = 0.0018
local KEEP_FRAMES = 360

-- Пул FixedSize EditableMesh + MeshPart (CliffSkin удалён — весь бюджет на рельеф!).
-- Полный прогрев 290/290 один раз при старте полностью исключает рантаймовые CreateMeshPartAsync-спайки на взлёте.
local POOL_INITIAL = 290
local POOL_BATCH_INIT = 4
local POOL_BATCH_RUNTIME = 1
local POOL_MAX = 290
local BUFFER_LIMIT = 768 -- кэш неизменяемых буферов, отдельно от памяти EditableMesh

-- Параллельные воркеры генерации чанков (6 потоков при ~1.1 мс/чанк оставляют ядра рендеру и физике).
local WORKER_COUNT = 6

-- Твёрдая опора под ногами: клетки самых мелких кусков в горизонтальном радиусе GROUND_REACH.
local GROUND_REACH = 26
local GROUND_THICKNESS = 4
local GROUND_KEEP = 20
local GROUND_POOL_KEEP = 256
local GROUND_TRIM_PER_FRAME = 16
local GROUND_RELEASE_CELLS_PER_FRAME = 18

-- The near orbital proxy is in front of the projected quadtree. Fade
-- only that foreground layer: two translucent layers would leak stars.
local FAR_START, FAR_END, FAR_PRELOAD = 110000,175000,225000
local FAR_RADIUS = 1000
-- Видимое полушарие держим в пределах Settings.horizonReach: дальше ~700 стюдов Roblox освещает
-- упрощённо, ночная сторона светится, а у терминатора ложится тёмная полоса. Дальний видимый край —
-- на sqrt(k² − 1) радиусах сферы, k — расстояние до центра в радиусах планеты.
local FAR_LON, FAR_LAT = 140,70

local function smooth(lo,hi,x)
	local t = clamp((x-lo)/(hi-lo),0,1)
	return t*t*(3-2*t)
end

local PERIMETER = table.create(SKIRT_COUNT)
local PERIMETER_INDEX: { [number]: number } = {}
do
	local idx = 0
	local function addPerim(i: number, j: number)
		idx += 1
		local k = j * N + i + 1
		PERIMETER[idx] = k
		PERIMETER_INDEX[k] = idx
	end
	for i = 0, GRID - 1 do addPerim(i, 0) end
	for j = 0, GRID - 1 do addPerim(GRID, j) end
	for i = GRID, 1, -1 do addPerim(i, GRID) end
	for j = GRID, 1, -1 do addPerim(0, j) end
end

type MeshSlot = {
	mesh: EditableMesh,
	part: MeshPart,
	verts: { number },
	skirts: { number },
	norms: { number },
	cols: { number },
	source: buffer?,
	shadow: buffer?,
	curSize: number,
}

type GroundCell = {
	wedges: { WedgePart },
	frame: Frame?,
	used: number,
}

type WorkerSlot = {
	actor: Actor,
	busy: boolean,
}

type CompletedJob = {
	jobId: number,
	buf: buffer,
	actualMeshScale: number,
}

export type Node = {
	face: number,
	depth: number,
	u0: number,
	v0: number,
	size: number,
	dx: number,
	dy: number,
	dz: number,
	ox: number,
	oy: number,
	oz: number,
	span: number,
	angle: number,
	minWavelength: number,
	meshScale: number,
	buffer: buffer?,
	children: { Node }?,
	split: boolean?,
	requested: number?,
	priority: number?,
	points: { number }?,
	slot: MeshSlot?,
	building: boolean,
	placedScale: number,
	placedFrame: Frame?,
	usedFrame: number,
	groundCells: { [number]: GroundCell }?,
}

local PlanetView = {}
PlanetView.__index = PlanetView

local function chord(ax: number, ay: number, az: number, bx: number, by: number, bz: number): number
	local x, y, z = ax - bx, ay - by, az - bz
	return sqrt(x * x + y * y + z * z)
end

local function newNode(self, face: number, depth: number, u0: number, v0: number, size: number): Node
	local radius = self.radius
	local dx, dy, dz = CubeSphere.direction(face, u0 + size * 0.5, v0 + size * 0.5)

	local x1, y1, z1 = CubeSphere.direction(face, u0, v0)
	local x2, y2, z2 = CubeSphere.direction(face, u0 + size, v0)
	local x3, y3, z3 = CubeSphere.direction(face, u0 + size, v0 + size)
	local x4, y4, z4 = CubeSphere.direction(face, u0, v0 + size)
	local span = max(
		chord(x1 * radius, y1 * radius, z1 * radius, x3 * radius, y3 * radius, z3 * radius),
		chord(x2 * radius, y2 * radius, z2 * radius, x4 * radius, y4 * radius, z4 * radius)
	)
	local minWavelength = MIN_WAVELENGTH_CELLS * span / (GRID * 1.4142135623730951)
	local r = radius
	if minWavelength < 3000 then
		-- Якорная точка ox/oy/oz не требует мелких октав: minW >= 220 в 5× быстрее на главном потоке.
		r += max(0, PlanetRelief.height(dx, dy, dz, max(minWavelength, 220)))
	end

	return {
		face = face,
		depth = depth,
		u0 = u0,
		v0 = v0,
		size = size,
		dx = dx,
		dy = dy,
		dz = dz,
		ox = self.centerX + dx * r,
		oy = self.centerY + dy * r,
		oz = self.centerZ + dz * r,
		span = span,
		angle = asin(min(1, span / (2 * radius))),
		minWavelength = minWavelength,
		meshScale = min(MAX_PART, span * 1.25),
		children = nil,
		points = nil,
		slot = nil,
		building = false,
		placedScale = 0,
		placedFrame = nil,
		usedFrame = 0,
		groundCells = nil,
	}
end

local function childrenOf(self, node: Node): { Node }
	local children = node.children
	if not children then
		local half = node.size * 0.5
		local face, depth, u0, v0 = node.face, node.depth + 1, node.u0, node.v0
		children = {
			newNode(self, face, depth, u0, v0, half),
			newNode(self, face, depth, u0 + half, v0, half),
			newNode(self, face, depth, u0, v0 + half, half),
			newNode(self, face, depth, u0 + half, v0 + half, half),
		}
		node.children = children
	end
	return children
end

-- Построить только внутреннюю сетку N × N (если updateGround зашёл в лист раньше воркера).
local function readPoints(node, buf)
	local points = table.create(POINTS * 3)
	for k = 1, POINTS do
		local off = OFF_POINTS + (k - 1) * 24
		local i = k * 3
		points[i-2] = readf64(buf, off)
		points[i-1] = readf64(buf, off+8)
		points[i] = readf64(buf, off+16)
	end
	node.points = points
end

local function ensurePoints(self, node: Node)
	if node.points then return end
	local source = node.buffer or (node.slot and node.slot.source)
	if source and buffer.len(source) > OFF_POINTS then
		readPoints(node, source)
		return
	end
	local radius = self.radius
	local cx, cy, cz = self.centerX, self.centerY, self.centerZ
	local step = node.size / GRID
	local face, u0, v0, minW = node.face, node.u0, node.v0, node.minWavelength
	local ctx = PlanetRelief.prepareChunk(node.ox, node.oy, node.oz, node.span * 0.72, minW)

	local points = table.create(POINTS * 3)
	local k = 0
	for j = 0, GRID do
		local v = v0 + j * step
		for i = 0, GRID do
			k += 1
			local x, y, z = CubeSphere.direction(face, u0 + i * step, v)
			local h = PlanetRelief.sample(x, y, z, minW, ctx, false)
			local r = radius + h
			local k3 = k * 3
			points[k3 - 2], points[k3 - 1], points[k3] = cx + x * r, cy + y * r, cz + z * r
		end
	end
	node.points = points
end

local function releasePoints(node: Node)
	if not node.groundCells then
		node.points = nil
	end
end

-- Шаблон куска рельефа GRID × GRID + замкнутая юбка по периметру, вписанный в [-0.5, +0.5]³.
local function createChunkTemplate(): EditableMesh?
	local ok, tmp = pcall(function()
		return AssetService:CreateEditableMesh()
	end)
	if not ok or not tmp then
		return nil
	end

	local verts = table.create(POINTS)
	local norms = table.create(POINTS)
	local cols = table.create(POINTS)
	local uvs = table.create(POINTS)
	for j = 0, GRID do
		for i = 0, GRID do
			local k = j * N + i + 1
			local y = if (i == 0 and j == 0) then -0.5 elseif (i == GRID and j == GRID) then 0.5 else 0
			verts[k] = tmp:AddVertex(Vector3.new(i / GRID - 0.5, y, j / GRID - 0.5))
			norms[k] = tmp:AddNormal(Vector3.new(0, 1, 0))
			cols[k] = tmp:AddColor(Color3.new(0.95, 0.85, 0.75), 1)
			uvs[k] = tmp:AddUV(Vector2.new(i / GRID, j / GRID))
		end
	end

	local skirts = table.create(SKIRT_COUNT)
	for s = 1, SKIRT_COUNT do
		local p = tmp:GetPosition(verts[PERIMETER[s]])
		skirts[s] = tmp:AddVertex(Vector3.new(p.X, -0.25, p.Z))
	end

	for j = 0, GRID - 1 do
		for i = 0, GRID - 1 do
			local a = j * N + i + 1
			local b = a + 1
			local d = a + N
			local c = d + 1
			local f1 = tmp:AddTriangle(verts[a], verts[b], verts[c])
			tmp:SetFaceNormals(f1, { norms[a], norms[b], norms[c] })
			tmp:SetFaceColors(f1, { cols[a], cols[b], cols[c] })
			tmp:SetFaceUVs(f1, { uvs[a], uvs[b], uvs[c] })
			local f2 = tmp:AddTriangle(verts[a], verts[c], verts[d])
			tmp:SetFaceNormals(f2, { norms[a], norms[c], norms[d] })
			tmp:SetFaceColors(f2, { cols[a], cols[c], cols[d] })
			tmp:SetFaceUVs(f2, { uvs[a], uvs[c], uvs[d] })
		end
	end

	for s = 1, SKIRT_COUNT do
		local sNext = if s == SKIRT_COUNT then 1 else s + 1
		local t0, t1 = PERIMETER[s], PERIMETER[sNext]
		local b0, b1 = skirts[s], skirts[sNext]
		local f1 = tmp:AddTriangle(verts[t0], b0, b1)
		tmp:SetFaceNormals(f1, { norms[t0], norms[t0], norms[t1] })
		tmp:SetFaceColors(f1, { cols[t0], cols[t0], cols[t1] })
		tmp:SetFaceUVs(f1, { uvs[t0], uvs[t0], uvs[t1] })
		local f2 = tmp:AddTriangle(verts[t0], b1, verts[t1])
		tmp:SetFaceNormals(f2, { norms[t0], norms[t1], norms[t1] })
		tmp:SetFaceColors(f2, { cols[t0], cols[t1], cols[t1] })
		tmp:SetFaceUVs(f2, { uvs[t0], uvs[t1], uvs[t1] })
	end

	tmp:RemoveUnused()
	local okFixed, fixedTemplate = pcall(function()
		return AssetService:CreateEditableMeshAsync(Content.fromObject(tmp), { FixedSize = true })
	end)
	tmp:Destroy()
	if not okFixed or not fixedTemplate then
		return nil
	end
	return fixedTemplate
end

-- Спрятанный кусок (LocalTransparencyModifier = 1) Roblox не отсекает: пока тот в кадре, он идёт
-- через прозрачный проход. После посадки в пуле ~300 кусков, и с орбиты они лежат под камерой —
-- это 13 мс видеокарты на кадр. Спрятанный кусок уносим далеко за дальнюю плоскость камеры.
local PARKED = CFrame.new(0, -5e5, 0)

local function park(part: BasePart)
	part.LocalTransparencyModifier = 1
	part.CastShadow = false
	part.CFrame = PARKED
end

local function createSlot(self): MeshSlot?
	local templateContent = self.templateContent
	if not templateContent then
		return nil
	end
	local okMesh, mesh = pcall(function()
		return AssetService:CreateEditableMeshAsync(templateContent, { FixedSize = true })
	end)
	if not okMesh or not mesh then
		return nil
	end

	local okPart, part = pcall(function()
		return AssetService:CreateMeshPartAsync(Content.fromObject(mesh), {
			CollisionFidelity = Enum.CollisionFidelity.Box,
			RenderFidelity = Enum.RenderFidelity.Precise,
		})
	end)
	if not okPart or not part then
		mesh:Destroy()
		return nil
	end

	local slotVerts = table.create(POINTS)
	local slotSkirts = table.create(SKIRT_COUNT)
	local vidToGrid: { [number]: number } = {}
	for _, vid in mesh:GetVertices() do
		local p = mesh:GetPosition(vid)
		local i = round((p.X + 0.5) * GRID)
		local j = round((p.Z + 0.5) * GRID)
		local k = j * N + i + 1
		if abs(p.Y + 0.25) < 0.05 then
			slotSkirts[PERIMETER_INDEX[k]] = vid
		else
			slotVerts[k] = vid
			vidToGrid[vid] = k
		end
	end

	local slotNorms = table.create(POINTS)
	local slotCols = table.create(POINTS)
	local mapped = 0
	for _, fid in mesh:GetFaces() do
		local fv = mesh:GetFaceVertices(fid)
		local fn = mesh:GetFaceNormals(fid)
		local fc = mesh:GetFaceColors(fid)
		for corner = 1, 3 do
			local k = vidToGrid[fv[corner]]
			if k and not slotNorms[k] then
				slotNorms[k] = fn[corner]
				slotCols[k] = fc[corner]
				mapped += 1
			end
		end
		if mapped == POINTS then
			break
		end
	end

	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Color = Color3.new(1, 1, 1)
	PlanetTextures.applyTerrain(part)
	park(part)
	part.Parent = self.folder

	return {
		mesh = mesh,
		part = part,
		verts = slotVerts,
		skirts = slotSkirts,
		norms = slotNorms,
		cols = slotCols,
		curSize = 0,
	}
end

local function growPoolAsync(self, targetCount: number, batchSize: number)
	if self.poolGrowing or self.poolExhausted then
		return
	end
	self.poolGrowing = true
	task.spawn(function()
		-- Ждём, пока PlanetSpires допечёт шаблоны, чтобы не конкурировать за память EditableMesh.
		while self.spires and self.spires.baking do
			task.wait()
		end
		if not self.templateMesh then
			local tmpl = createChunkTemplate()
			if not tmpl then
				self.poolExhausted = true
				self.poolGrowing = false
				warn("[PlanetView] не удалось создать шаблон EditableMesh (проверьте Allow Mesh / Image APIs)")
				return
			end
			self.templateMesh = tmpl
			self.templateContent = Content.fromObject(tmpl)
		end

		local batch = 0
		while self.poolTotal < targetCount and self.poolTotal < POOL_MAX do
			local slot = createSlot(self)
			if not slot then
				self.poolExhausted = true
				break
			end
			self.poolTotal += 1
			table.insert(self.pool, slot)
			batch += 1
			if batch >= batchSize then
				batch = 0
				task.wait()
			end
		end

		if self.poolTotal >= POOL_MAX or self.poolExhausted then
			if self.templateMesh then
				self.templateMesh:Destroy()
				self.templateMesh = nil
				self.templateContent = nil
			end
		end
		self.poolGrowing = false
	end)
end

local function project(frame: Frame, camera: Vector3, inv: number, x: number, y: number, z: number): Vector3
	x, y, z = x - frame.x, y - frame.y, z - frame.z
	return Vector3.new(
		camera.X + (x * frame.rightX + y * frame.rightY + z * frame.rightZ - camera.X) * inv,
		camera.Y + (x * frame.upX + y * frame.upY + z * frame.upZ - camera.Y) * inv,
		camera.Z + (x * frame.backX + y * frame.backY + z * frame.backZ - camera.Z) * inv
	)
end

local function acquireSlot(self, currentFrame: number, desiredSize: number?): MeshSlot?
	local pool = self.pool
	local poolLen = #pool
	if poolLen > 0 then
		local slot: MeshSlot
		if desiredSize then
			local matchIdx: number? = nil
			for i = poolLen, 1, -1 do
				if pool[i].curSize == desiredSize then
					matchIdx = i
					break
				end
			end
			if matchIdx then
				slot = pool[matchIdx]
				pool[matchIdx] = pool[poolLen]
				pool[poolLen] = nil
			else
				slot = table.remove(pool) :: MeshSlot
			end
		else
			slot = table.remove(pool) :: MeshSlot
		end
		if #pool < 24 and self.poolTotal < POOL_MAX and not self.poolGrowing and not self.poolExhausted then
			growPoolAsync(self, min(POOL_MAX, self.poolTotal + 32), POOL_BATCH_RUNTIME)
		end
		return slot
	end
	if self.poolTotal < POOL_MAX and not self.poolExhausted then
		growPoolAsync(self, min(POOL_MAX, self.poolTotal + 32), POOL_BATCH_RUNTIME)
	end

	local oldest: Node? = nil
	local oldestFrame = math.huge
	local oldestMatch: Node? = nil
	local oldestMatchFrame = math.huge
	local fallback: Node? = nil
	local fallbackFrame = math.huge
	for node in self.withSlot do
		if not self.shown[node] and node.usedFrame < currentFrame then
			local recent = node.usedFrame >= currentFrame - 4 or (node.requested ~= nil and node.requested >= currentFrame - 4)
			local age = node.usedFrame + (if node.split and node.usedFrame >= currentFrame - 2 then 3 else 0)
			if not recent then
				if desiredSize and node.slot and node.slot.curSize == desiredSize and age < oldestMatchFrame then
					oldestMatch = node
					oldestMatchFrame = age
				end
				if age < oldestFrame then
					oldest = node
					oldestFrame = age
				end
			elseif age < fallbackFrame then
				fallback = node
				fallbackFrame = age
			end
		end
	end
	oldest = oldestMatch or oldest or fallback
	if oldest then
		local slot = oldest.slot
		if slot then
			park(slot.part)
		end
		oldest.slot = nil
		oldest.placedFrame = nil
		oldest.placedScale = 0
		self.withSlot[oldest] = nil
		self.activeSlots -= 1
		releasePoints(oldest)
		return slot
	end
	return nil
end

local function releaseSlot(self, node: Node)
	local slot = node.slot
	if slot then
		park(slot.part)
		table.insert(self.pool, slot)
		node.slot = nil
		self.activeSlots -= 1
	end
	node.placedFrame = nil
	node.placedScale = 0
	self.withSlot[node] = nil
	releasePoints(node)
end

-- Записать вычисленный в ChunkWorker буфер в EditableMesh (~0.25 мс на основном потоке).
local function applyChunkBuffer(self, node: Node, slot: MeshSlot, buf: buffer, actualMeshScale: number, frame: number)
	-- Slots are scarce. Retain a bounded FIFO of the immutable results so
	-- the descent can restore recently evicted geometry without resampling.
	if not node.buffer then
		local index = self.cacheHead
		local old = self.cache[index]
		if old then old.buffer = nil end
		self.cache[index] = node
		self.cacheHead = index % BUFFER_LIMIT + 1
		node.buffer = buf
	end
	local mesh = slot.mesh
	local verts = slot.verts
	local skirts = slot.skirts
	local norms = slot.norms
	local cols = slot.cols

	-- MarsDust2 использует GPU-трипланарную проекцию (MaterialPattern.Organic), UV вершин не нужны.
	-- Двойные координаты читаем лениво в updateGround, только для опоры под игроком.
	for k = 1, POINTS do
		local km1 = k - 1
		local lOff = OFF_LPOS + km1 * 12
		mesh:SetPosition(verts[k], vec3(readf32(buf, lOff), readf32(buf, lOff + 4), readf32(buf, lOff + 8)))

		local nOff = OFF_NORMS + km1 * 12
		mesh:SetNormal(norms[k], vec3(readf32(buf, nOff), readf32(buf, nOff + 4), readf32(buf, nOff + 8)))

		local cOff = OFF_COLS + km1 * 3
		mesh:SetColor(cols[k], rgb(readu8(buf, cOff), readu8(buf, cOff + 1), readu8(buf, cOff + 2)))
	end

	for s = 1, SKIRT_COUNT do
		local sOff = OFF_SKIRTS + (s - 1) * 12
		mesh:SetPosition(skirts[s], vec3(readf32(buf, sOff), readf32(buf, sOff + 4), readf32(buf, sOff + 8)))
	end

	slot.source = buf
	slot.shadow = nil
	node.meshScale = actualMeshScale
	node.slot = slot
	node.placedScale = 0
	node.placedFrame = nil
	node.usedFrame = frame
	self.withSlot[node] = true
	self.activeSlots += 1
end

local function buildChunkSync(self, node: Node, frame: number): boolean
	local slot = acquireSlot(self, frame)
	if not slot then
		return false
	end
	local buf, actualMeshScale = ChunkWorker.compute(
		node.face,
		node.u0,
		node.v0,
		node.size,
		node.span,
		node.ox,
		node.oy,
		node.oz,
		node.minWavelength,
		node.meshScale,
		self.radius,
		self.centerX,
		self.centerY,
		self.centerZ
	)
	applyChunkBuffer(self, node, slot, buf, actualMeshScale, frame)
	return true
end

-- Инициализация пула Parallel Luau Actor-воркеров.
local function initWorkers(self)
	local templateActor = script.Parent:FindFirstChild("ChunkWorkerActor")
	if not templateActor or not templateActor:IsA("Actor") then
		return
	end
	local player = Players.LocalPlayer
	local playerScripts = player and player:FindFirstChild("PlayerScripts")
	if not playerScripts then
		return
	end
	local workerFolder = Instance.new("Folder")
	workerFolder.Name = "PlanetWorkers"
	workerFolder.Parent = playerScripts
	self.workerFolder = workerFolder

	for i = 1, WORKER_COUNT do
		local actor = templateActor:Clone()
		actor.Name = "ChunkWorker_" .. i
		local resultEvent = Instance.new("BindableEvent")
		resultEvent.Name = "Result"
		resultEvent.Parent = actor
		local workerSlot: WorkerSlot = { actor = actor, busy = false }
		resultEvent.Event:Connect(function(jobId: number, buf: buffer, actualMeshScale: number)
			workerSlot.busy = false
			table.insert(self.completedQueue, {
				jobId = jobId,
				buf = buf,
				actualMeshScale = actualMeshScale,
			})
		end)
		actor.Parent = workerFolder
		local workerScript = actor:FindFirstChildOfClass("LocalScript")
		if workerScript then
			workerScript.Enabled = true
		end
		table.insert(self.workers, workerSlot)
	end
end

-- Твёрдый невидимый клин для updateGround.
local function acquireGroundWedge(self): WedgePart
	local wedge = table.remove(self.groundPool)
	if wedge then
		wedge.CanCollide = true
		wedge.CanQuery = true
		return wedge
	end
	wedge = Instance.new("WedgePart")
	wedge.Anchored = true
	wedge.CanTouch = false
	wedge.CastShadow = false
	wedge.Transparency = 1
	wedge.Parent = self.groundFolder
	return wedge
end

local function releaseGroundWedge(self, wedge: WedgePart)
	wedge.CanCollide = false
	wedge.CanQuery = false
	table.insert(self.groundPool, wedge)
end

local function trimGroundPool(pool: { WedgePart }, keep: number)
	for _ = 1, min(#pool - keep, GROUND_TRIM_PER_FRAME) do
		(table.remove(pool) :: WedgePart):Destroy()
	end
end

local function triangle(
	a: Vector3,
	b: Vector3,
	c: Vector3,
	thickness: number,
	down: Vector3,
	w1: WedgePart,
	w2: WedgePart,
	parts: { BasePart },
	cframes: { CFrame }
)
	local ab, ac, bc = b - a, c - a, c - b
	local abd, acd, bcd = ab:Dot(ab), ac:Dot(ac), bc:Dot(bc)
	if abd > acd and abd > bcd then
		c, a = a, c
	elseif acd > bcd and acd > abd then
		a, b = b, a
	end
	ab, ac, bc = b - a, c - a, c - b
	local right = ac:Cross(ab).Unit
	local up = bc:Cross(right).Unit
	local back = bc.Unit
	local height = abs(ab:Dot(up))
	w1.Size = Vector3.new(thickness, height, abs(ab:Dot(back)))
	w2.Size = Vector3.new(thickness, height, abs(ac:Dot(back)))
	local sink = right * (thickness * 0.5)
	if right:Dot(down) < 0 then
		sink = -sink
	end
	table.insert(parts, w1)
	table.insert(cframes, CFrame.fromMatrix((a + b) * 0.5 + sink, right, up, back))
	table.insert(parts, w2)
	table.insert(cframes, CFrame.fromMatrix((a + c) * 0.5 + sink, -right, up, -back))
end

local function placeGroundCell(
	node: Node,
	i: number,
	j: number,
	wedges: { WedgePart },
	space: Frame,
	down: Vector3,
	parts: { BasePart },
	cframes: { CFrame }
)
	local points = node.points :: { number }
	local a = j * N + i + 1
	local b = a + 1
	local d = a + N
	local c = d + 1
	local a3, b3, c3, d3 = a * 3, b * 3, c * 3, d * 3
	local pa = space:toLocal(points[a3 - 2], points[a3 - 1], points[a3])
	local pb = space:toLocal(points[b3 - 2], points[b3 - 1], points[b3])
	local pc = space:toLocal(points[c3 - 2], points[c3 - 1], points[c3])
	local pd = space:toLocal(points[d3 - 2], points[d3 - 1], points[d3])
	triangle(pa, pb, pc, GROUND_THICKNESS, down, wedges[1], wedges[2], parts, cframes)
	triangle(pa, pc, pd, GROUND_THICKNESS, down, wedges[3], wedges[4], parts, cframes)
end

local function buildFarSphere(self)
	local ok, result = pcall(function()
		local mesh = AssetService:CreateEditableMesh()
		assert(mesh, "нет бюджета на EditableMesh")
		local n = FAR_LON + 1
		local vertices = table.create(n * (FAR_LAT + 1))
		local normals = table.create(n * (FAR_LAT + 1))
		local uvs = table.create(n * (FAR_LAT + 1))
		local colors = table.create(n * (FAR_LAT+1))
		for j = 0, FAR_LAT do
			local lat = math.pi / 2 - j / FAR_LAT * math.pi
			for i = 0, FAR_LON do
				local lon = i / FAR_LON * 2 * math.pi
				local dir = Vector3.new(math.cos(lat) * math.cos(lon), math.sin(lat), math.cos(lat) * math.sin(lon))
				local k = j * n + i + 1
				vertices[k] = mesh:AddVertex(dir * FAR_RADIUS)
				colors[k] = mesh:AddColor(ChunkWorker.orbitColor(dir.X,dir.Y,dir.Z),1)
				normals[k] = mesh:AddNormal(dir)
				uvs[k] = mesh:AddUV(Vector2.new(i / FAR_LON, j / FAR_LAT))
			end
			if j%4==3 then task.wait() end
		end
		-- Обход (восток, юг) даёт нормаль грани наружу.
		local function tri(a: number, b: number, c: number)
			local faceId = mesh:AddTriangle(vertices[a], vertices[b], vertices[c])
			mesh:SetFaceNormals(faceId, { normals[a], normals[b], normals[c] })
			mesh:SetFaceUVs(faceId, { uvs[a], uvs[b], uvs[c] })
			mesh:SetFaceColors(faceId, { colors[a], colors[b], colors[c] })
		end
		for j = 0, FAR_LAT - 1 do
			for i = 0, FAR_LON - 1 do
				local a = j * n + i + 1
				local east, south = a + 1, a + n
				tri(a, east, south)
				tri(east, south + 1, south)
			end
			if j % 3 == 2 then
				task.wait()
			end
		end
		mesh:RemoveUnused()
		local content: Content = Content.fromObject(mesh)
		local okDmc, dmcRes, opaque = pcall(function()
			return AssetService:CreateDataModelContentAsync(content)
		end)
		if okDmc and dmcRes == Enum.CreateContentResult.Success then
			content = opaque
			mesh:Destroy()
		end
		return AssetService:CreateMeshPartAsync(content, {
			CollisionFidelity = Enum.CollisionFidelity.Box,
			RenderFidelity = Enum.RenderFidelity.Precise,
		})
	end)

	local part: BasePart
	if ok then
		part = result
		part.Color = Color3.new(1, 1, 1)
	else
		warn(`[PlanetView] сфера для вида издалека — простым шаром: {result}`)
		local ball = Instance.new("Part")
		ball.Shape = Enum.PartType.Ball
		ball.Size = Vector3.one * (2 * FAR_RADIUS)
		ball.Color = Color3.fromRGB(185, 92, 58)
		part = ball
	end
	part.Name = "FarSphere"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Material = Enum.Material.Sandstone
	if part:IsA("MeshPart") then PlanetTextures.applyTerrain(part) end
	part.LocalTransparencyModifier = 1
	self.far = part
end

export type PlanetView = typeof(setmetatable(
	{} :: {
		spires: any,
		centerX: number,
		centerY: number,
		centerZ: number,
		radius: number,
		color: Color3,
		roots: { Node },
		maxDepth: number,
		folder: Folder,
		groundFolder: Folder,
		workerFolder: Folder?,
		workers: { WorkerSlot },
		pendingJobs: { [number]: Node },
		completedQueue: { CompletedJob },
		cache: { Node },
		cacheHead: number,
		nextJobId: number,
		shown: { [Node]: boolean },
		withSlot: { [Node]: boolean },
		grounded: { [Node]: boolean },
		templateMesh: EditableMesh?,
		templateContent: Content?,
		pool: { MeshSlot },
		poolTotal: number,
		poolGrowing: boolean,
		poolExhausted: boolean,
		activeSlots: number,
		groundPool: { WedgePart },
		far: BasePart?,
		-- Дымка атмосферы у дальней сферы.
		farBlend: number,
		complete: boolean,
		shownCount: number,
		triangleCount: number,
		groundCount: number,
		frame: number,
		lastUploadFrame: number,
		groundTick: number,
		stable: boolean?,
		streaming: boolean?,
		lastEye: Vector3,
		lastFrame: Frame?,
		lastTerrainReach: number?,
		lastLanding: Vector3?,
		groundFrame: Frame?,
		groundIncomplete: boolean?,
		lastReach: number?,
		lastGround: Vector3,
		scale: number,
		renderScale: number,
		-- Ближе скольких стюдов под камерой можно рисовать поверхность (задаёт client/Main).
		nearLimit: number?,
		altitude: number,
	},
	PlanetView
))

function PlanetView.new(spec, spires): PlanetView
	local self = setmetatable({
		spires = spires,
		centerX = spec.centerX,
		centerY = spec.centerY,
		centerZ = spec.centerZ,
		radius = spec.radius,
		color = spec.color,
		roots = {},
		maxDepth = 0,
		folder = Instance.new("Folder"),
		groundFolder = Instance.new("Folder"),
		workerFolder = nil,
		workers = {},
		pendingJobs = {},
		completedQueue = {},
		cache = {},
		cacheHead = 1,
		nextJobId = 0,
		shown = {},
		withSlot = {},
		grounded = {},
		templateMesh = nil,
		templateContent = nil,
		pool = {},
		poolTotal = 0,
		poolGrowing = false,
		poolExhausted = false,
		activeSlots = 0,
		groundPool = {},
		far = nil,
		farBlend = 0,
		complete = false,
		shownCount = 0,
		triangleCount = 0,
		groundCount = 0,
		frame = 0,
		lastUploadFrame = 0,
		groundTick = 0,
		lastEye = Vector3.zero,
		lastGround = Vector3.zero,
		scale = 1,
		renderScale = 1,
		altitude = 0,
	}, PlanetView)

	for face = 1, CubeSphere.FACE_COUNT do
		self.roots[face] = newNode(self, face, 0, -1, -1, 2)
	end
	self.maxDepth = max(0, math.ceil(math.log(self.roots[1].span / LEAF_SPAN, 2)))

	self.folder.Name = "Planet"
	self.folder.Parent = Workspace
	self.groundFolder.Name = "PlanetGround"
	self.groundFolder.Parent = Workspace

	PlanetTextures.initAsync()
	initWorkers(self)
	growPoolAsync(self, POOL_INITIAL, POOL_BATCH_INIT)
	task.spawn(buildFarSphere, self)
	local heartbeat = game:GetService("RunService").Heartbeat
	heartbeat:Connect(terrainShadow(self))
	local detail = surfaceDetail(self)
	if detail then heartbeat:Connect(detail) end
	Settings.graphicsChanged.Event:Connect(function()
		self.stable = false
	end)
	return self
end

-- Ищем именно показанный чанк. Пока дочерние меши готовятся, на
-- экране может быть родитель с другим масштабом.
function PlanetView.shownAt(self: PlanetView, face: number, u: number, v: number): Node?
	local node = self.roots[face]
	while node do
		if self.shown[node] then return node end
		if not node.children then break end
		local half = node.size * .5
		local index = 1 + (if u >= node.u0 + half then 1 else 0) + (if v >= node.v0 + half then 2 else 0)
		node = node.children[index]
	end
	return nil
end

-- Положение на отрисованном треугольнике для дальнего декора.
-- Высота грубого LOD может отличаться от высоты детального рельефа.
local function meshPoint(buf: buffer, index: number): Vector3
	local offset = OFF_LPOS + 12*index
	return vec3(readf32(buf, offset), readf32(buf, offset+4), readf32(buf, offset+8))
end

function PlanetView.surfacePoint(self: PlanetView, node: Node, u: number, v: number): (number, number, number)
	local buf = (node.slot :: MeshSlot).source :: buffer
	local x = clamp((u-node.u0)*GRID/node.size, 0, GRID)
	local y = clamp((v-node.v0)*GRID/node.size, 0, GRID)
	local i, j = min(math.floor(x), GRID-1), min(math.floor(y), GRID-1)
	local a = j*N + i
	local tx, ty = x-i, y-j
	local p = (meshPoint(buf, a)*(1-max(tx,ty)) + meshPoint(buf, a+N+1)*min(tx,ty)
		+ meshPoint(buf, if tx>ty then a+1 else a+N)*abs(tx-ty)) * node.meshScale
	return node.ox+p.X, node.oy+p.Y, node.oz+p.Z
end

function PlanetView.update(self: PlanetView, camera: Vector3, space: Frame, _dt: number?, motion: Vector3?, lookDir: Vector3?, landingFocus: Vector3?)
	self.frame += 1
	local frame = self.frame
	local radius = self.radius
	local sameFocus = self.lastLanding == landingFocus
		or (landingFocus and self.lastLanding and (self.lastLanding-landingFocus).Magnitude < .65)
	if self.stable and sameFocus and self.lastFrame == space and self.lastTerrainReach == Settings.terrainReach
		and (self.lastEye-camera).Magnitude < .01
		and (self.farBlend==0 or self.farBlend==1 or self.altitude>FAR_START)
		and frame % 120 ~= 0 then
		return
	end
	-- Рамка станции (client/Station) меняется каждый кадр плавно, это не скачок начала координат.
	local originShifted = self.lastFrame ~= nil and self.lastFrame ~= space and not (space :: any).continuous
	self.lastEye, self.lastFrame, self.lastLanding = camera, space, landingFocus
	self.lastTerrainReach = Settings.terrainReach

	-- При снижении не ставим готовые ближние меши за дальними в FIFO.
	-- Бюджет в секундах остаётся общим для кэша и результатов воркеров.
	local velocity = motion or Vector3.zero
	local speed = velocity.Magnitude
	local queue = self.completedQueue
	local prevDt = _dt or 0.016
	local approaching = landingFocus ~= nil or self.altitude < 1250
	local maxUploads = if originShifted then 0
		elseif not self.streaming then 4
		elseif approaching and prevDt < 0.042 then (if landingFocus or self.altitude < 450 then 3 else 2)
		elseif prevDt > 0.034 and self.lastUploadFrame == frame - 1 and not approaching then 0
		elseif #queue > 6 and prevDt < 0.024 then 2
		else 1
	local uploadsDone = 0
	local remaining = UPLOAD_BUDGET * (if not self.streaming then 1.8 else 1)
	if #queue > 0 and maxUploads > 0 then
		if #queue > 1 then
			local pending = self.pendingJobs
			table.sort(queue,function(a,b)
				local x,y = pending[a.jobId],pending[b.jobId]
				return (x.priority or math.huge) < (y.priority or math.huge)
			end)
		end
		local started = os.clock()
		local processed = 0
		while processed < #queue and uploadsDone < maxUploads do
			processed += 1
			local job = queue[processed]
			local node = self.pendingJobs[job.jobId]
			if node and not node.slot and frame - (node.requested or frame) <= 3 then
				local slot = acquireSlot(self, frame, job.actualMeshScale)
				if not slot then
					processed -= 1
					break
				end
				self.pendingJobs[job.jobId] = nil
				node.building = false
				applyChunkBuffer(self, node, slot, job.buf, job.actualMeshScale, frame)
				uploadsDone += 1
			else
				self.pendingJobs[job.jobId] = nil
				if node then
					node.building = false
				end
			end
			if os.clock() - started >= remaining then
				break
			end
		end
		remaining -= os.clock() - started
		if processed == #queue then
			table.clear(queue)
		elseif processed > 0 then
			local rem = #queue - processed
			table.move(queue, processed + 1, #queue, 1)
			for i = rem + 1, #queue do
				queue[i] = nil
			end
		end
	end

	local viewX, viewY, viewZ = space:toReal(camera)
	local rx, ry, rz = viewX - self.centerX, viewY - self.centerY, viewZ - self.centerZ
	local distance = sqrt(rx * rx + ry * ry + rz * rz)
	local ux, uy, uz = rx / distance, ry / distance, rz / distance
	local groundUnderCam = 0
	if distance-radius < 18000 then
		groundUnderCam = max(0, PlanetRelief.height(ux, uy, uz, LEAF_SPAN))*(1-smooth(9500,18000,distance-radius))
	end
	local altitude = distance - radius - groundUnderCam
	-- C1 blend into camera-relative compression. Physical positions never
	-- use this scale; the immutable meshScale is shared by both branches.
	local ratio = altitude/TRUE_SCALE_ALTITUDE
	local scale = if ratio<.85 then 1 elseif ratio>1.15 then ratio else 1+(ratio-.85)^2/.6
	scale += max(0,altitude-TRUE_SCALE_ALTITUDE)*smooth(9000,30000,altitude)/3500
	-- Для поверхности под кораблём сохраняем общий масштаб и место под
	-- корпус и камеру. На горизонте каждый чанк дополнительно ограничен
	-- дальностью Roblox. Коллизии и выбор LOD используют исходный scale.
	local near = self.nearLimit or Settings.terrainReach * .38
	local target = max(scale, altitude / near)
	local renderScale = target
	if target > 1 and self.renderScale > 1 and abs(self.renderScale/target - 1) < .035 then
		renderScale = self.renderScale
	end
	self.renderScale = renderScale
	local inv = 1 / scale
	local completeCut = true
	local useFar = self.far ~= nil and altitude >= FAR_PRELOAD

	local rot = space:rotation()
	local moveParts: { BasePart } = {}
	local moveCFrames: { CFrame } = {}
	local show: { Node } = {}
	local buildCandidates: { Node } = {}

	if not useFar then
		local horizon = min(
			acos(radius / max(distance, radius + 1)) + acos(radius / (radius + PlanetRelief.MAX_HEIGHT)),
			VIEW_DISTANCE * scale / radius
		)
		local maxDepth = self.maxDepth
		local ultra = Settings.ultra and not self.poolExhausted and self.poolTotal >= POOL_MAX
		local hasReadyWorker = false
		for _, w in self.workers do
			if w.actor:GetAttribute("Ready") == true then
				hasReadyWorker = true
				break
			end
		end
		local syncBudget = os.clock() + (if #self.workers==0 or frame>300 then .001 else 0)

		local rim = acos(radius/max(radius+1,distance))
		-- Reserve the fringe outside the physical horizon for prefetch.
		-- Keep a conservative envelope for peaks above the datum.
		local guard = min(horizon, rim + .049)
		local function angleTo(node)
			return acos(clamp(node.dx*ux + node.dy*uy + node.dz*uz,-1,1))-node.angle
		end
		local function visible(node: Node): boolean
			return angleTo(node)<guard
		end

		-- Predict the next footprint in double precision. The velocity is
		-- inertial, so a floating-origin shift cannot look like acceleration.
		local vx,vy,vz = velocity.X,velocity.Y,velocity.Z
		local radial = vx*ux+vy*uy+vz*uz
		local lead = clamp(.85+altitude/60000,.85,1.5)
		-- Не уводим точку прогноза под поверхность при быстром снижении.
		if radial < -30 then lead = min(lead, max(0,altitude)/-radial) end
		local predicted = acos(radius/max(radius+1,distance+max(0,radial)*lead))+.088 + min(.14,velocity.Magnitude/100000)
		local function distanceFrom(n,seconds)
			local x,y,z = n.ox-viewX-vx*seconds,n.oy-viewY-vy*seconds,n.oz-viewZ-vz*seconds
			return sqrt(x*x+y*y+z*z)
		end

		local hasLook = lookDir ~= nil
		local lookX, lookY, lookZ = 0, 0, 0
		if lookDir then
			lookX = space.rightX * lookDir.X + space.upX * lookDir.Y + space.backX * lookDir.Z
			lookY = space.rightY * lookDir.X + space.upY * lookDir.Y + space.backY * lookDir.Z
			lookZ = space.rightZ * lookDir.X + space.upZ * lookDir.Y + space.backZ * lookDir.Z
		end

		local tx,ty,tz
		if landingFocus then
			tx,ty,tz = space:toReal(landingFocus)
		end
		local function targetDistance(node)
			local x,y,z = node.ox-tx,node.oy-ty,node.oz-tz
			-- Якорь чанка на стене может быть на сотни метров выше дна.
			-- Для точки посадки важна проекция на касательную плоскость.
			local rise = x*ux+y*uy+z*uz
			return sqrt(max(0,x*x+y*y+z*z-rise*rise))
		end

		local function queueBuild(node: Node, priority: number)
			if node.slot then return end
			if not node.building and not hasReadyWorker and os.clock()<syncBudget and self.poolTotal>0 then
				if buildChunkSync(self,node,frame) then return end
			end
			local toExit = if landingFocus and node.span < 650 then targetDistance(node) else math.huge
			if toExit < node.span + 160 then
				priority = min(priority, toExit*.18 + node.span*.04)
			elseif priority >= 0 and hasLook then
				local ddx, ddy, ddz = node.ox - viewX, node.oy - viewY, node.oz - viewZ
				local dLen = sqrt(ddx * ddx + ddy * ddy + ddz * ddz)
				if dLen > node.span * 0.5 then
					local dot = (ddx * lookX + ddy * lookY + ddz * lookZ) / dLen
					if dot > 0.25 then
						priority *= 0.42
					elseif dot < -0.15 then
						priority *= 2.8
					end
				end
			end
			if node.requested ~= frame then
				node.requested = frame
				node.priority = priority
				if not node.building then table.insert(buildCandidates,node) end
			else
				node.priority = min(node.priority,priority)
			end
		end

		local function draw(n)
			n.usedFrame = frame
			table.insert(show,n)
		end

		-- A fringe node can be larger than the projection limit. Prime
		-- its visible descendants before their parent crosses the limb.
		local function prime(n)
			if angleTo(n)>=predicted then return end
			if n.span*inv>108000 and n.depth<maxDepth then
				for _,child in childrenOf(self,n) do prime(child) end
			elseif n.slot then
				-- Не закрепляем закадровые куски в usedFrame: видимый рельеф всегда имеет приоритет на слоты.
				return
			elseif self.activeSlots < POOL_MAX - 60 and (self.shownCount < 185 or speed > 80) then
				queueBuild(n,n.span*1.75)
			end
		end

		-- Coverage is a transaction. A partial subtree can never satisfy a
		-- sibling's readiness check. Keep the previous cut when merging.
		local function cached(n): boolean
			if n.slot then draw(n) return true end
			if not n.children then return false end
			local ready = true
			for _,child in n.children do
				if visible(child) and not cached(child) then ready=false end
			end
			return ready
		end

		local function cover(node: Node): boolean
			local d = distanceFrom(node,0)
			local ahead = distanceFrom(node,lead)
			local span = node.span
			local split = if span>3200 then .94 elseif span<285 then 1.245 else SPLIT
			if ultra and span>=285 and span<2600 then split += .105 end
			local threshold = split + (if node.split then .085 else 0)
			if landingFocus and span < 1200 then
				d = min(d,targetDistance(node))
			end
			local refine = node.depth<maxDepth and
				(d<span*threshold or span*inv>(if node.split then 108000 else 122000))
			node.split = refine
			local cost = min(d,ahead*.91)
			local mark = #show
			if refine then
				local children = childrenOf(self,node)
				-- Если камера перескочила сразу через несколько уровней, собираем
				-- сначала четвёрку прямых детей. Иначе скрытые листья занимают
				-- весь пул, а заменить их общего предка так и не удаётся.
				if self.shown[node] and span > 285 and d < span*.82 then
					local waiting = false
					for _,child in children do
						if visible(child) then
							if child.slot then
								child.usedFrame = frame
							else
								waiting = true
								queueBuild(child,-span)
							end
						end
					end
					if waiting then
						draw(node)
						return true
					end
				end
				local ready = true
				-- Request the next merge before reaching its boundary (only retain ancestor slots while climbing).
				if node.slot then
					if radial > 20 then
						node.usedFrame = frame
					end
				elseif radial>0 and distanceFrom(node,.85)>span*split then
					queueBuild(node,cost*.24)
				end
				for _,child in children do
					if visible(child) then
						local complete = cover(child)
						if not complete then
							ready = false
							if self.shown[node] and not child.slot then
								queueBuild(child,distanceFrom(child,lead)*.50)
							end
						end
					else
						prime(child)
					end
				end
				if ready then return true end
				if not node.slot then
					if span*inv<125000 and (span<d*1.7 or d<1200 and span<1800) then queueBuild(node,cost*.42) end
					if not node.slot then return false end
				end
				for k=#show,mark+1,-1 do show[k]=nil end
				draw(node)
				return true
			end

			if not node.slot then
				-- После перелёта приоритет у обратной склейки старого участка.
				-- Его видимые дети удерживают слоты до готовности родителя.
				local merging = false
				if node.children then
					for _,child in node.children do
						if self.shown[child] then merging=true break end
					end
				end
				queueBuild(node,if merging then -span*2 else cost*(if node.children then .42 else 1))
			end
			if node.depth<maxDepth and ahead<span*(split+.25) and ahead<d then
				for _,child in childrenOf(self,node) do
					if child.slot then child.usedFrame = frame
					else queueBuild(child,0.92*distanceFrom(child,lead)) end
				end
			end
			return cached(node)
		end

		for _,root in self.roots do
			if visible(root) then
				if not cover(root) then completeCut=false end
			else
				prime(root)
			end
		end

		if #buildCandidates > 0 and #queue < 10 then
			if #buildCandidates > 1 then
				table.sort(buildCandidates, function(a, b)
					local aBand = a.span>14000 and a.span*inv<105000
					local bBand = b.span>14000 and b.span*inv<105000
					if a.priority >= 0 and b.priority >= 0 and not approaching and aBand~=bBand then return aBand end
					return a.priority < b.priority
				end)
			end
			-- RAM-кэш использует тот же единый лимит maxUploads за кадр, чтобы не перегружать GPU.
			local cacheBudget = os.clock() + remaining
			local ci = 1
			local workerSlice = if speed > 60 then 0.0085 elseif self.streaming then 0.007 else 0.009
			local maxDispatch = if not self.streaming then WORKER_COUNT elseif approaching or speed > 80 then 4 else 3
			local dispatched = 0
			for _, w in self.workers do
				while ci <= #buildCandidates and buildCandidates[ci].buffer do
					local node = buildCandidates[ci]
					ci += 1
					if uploadsDone < maxUploads and os.clock() < cacheBudget then
						local slot = acquireSlot(self, frame, node.meshScale)
						if slot then
							applyChunkBuffer(self, node, slot, node.buffer, node.meshScale, frame)
							uploadsDone += 1
							continue
						end
					end
					if #queue < 10 then
						node.building = true
						self.nextJobId += 1
						self.pendingJobs[self.nextJobId] = node
						table.insert(queue,{jobId=self.nextJobId,buf=node.buffer,actualMeshScale=node.meshScale})
					end
				end
				if ci > #buildCandidates or dispatched >= maxDispatch or #queue >= 10 then
					break
				end
				if not w.busy and w.actor:GetAttribute("Ready") == true then
					local node = buildCandidates[ci]
					ci += 1
					dispatched += 1
					self.nextJobId += 1
					local jobId = self.nextJobId
					w.busy = true
					node.building = true
					self.pendingJobs[jobId] = node
					w.actor:SendMessage(
						"build",
						jobId,
						node.face,
						node.u0,
						node.v0,
						node.size,
						node.span,
						node.ox,
						node.oy,
						node.oz,
						node.minWavelength,
						node.meshScale,
						radius,
						self.centerX,
						self.centerY,
						self.centerZ,
						workerSlice
					)
				end
			end
		end
	end

	self.complete = completeCut and not useFar
	if altitude>=FAR_END and self.far then table.clear(show) end
	local shown: { [Node]: boolean } = {}
	for _, node in show do
		shown[node] = true
		local slot = node.slot :: MeshSlot
		local part = slot.part

		local d = chord(viewX, viewY, viewZ, node.ox, node.oy, node.oz)
		local displayScale = Settings.terrainScale(renderScale, d, node.placedScale)
		if node.placedFrame ~= space or node.placedScale ~= displayScale or displayScale ~= 1 then
			local renderInv = 1 / displayScale
			if node.placedScale ~= displayScale then
				local targetSize = node.meshScale * renderInv
				if slot.curSize ~= targetSize then
					part.Size = vec3(targetSize, targetSize, targetSize)
					slot.curSize = targetSize
				end
				node.placedScale = displayScale
			end
			local cf = CFrame.new(project(space, camera, renderInv, node.ox, node.oy, node.oz)) * rot
			table.insert(moveParts, part)
			table.insert(moveCFrames, cf)
			node.placedFrame = space
		end

		if not self.shown[node] then
			-- Тени от стен и дюн только для активных уровней вблизи поверхности.
			part.CastShadow = node.span < 1100 and readf32(slot.source, OFF_RELIEF) > max(3, node.span*.08)
			part.LocalTransparencyModifier = 0
		end
	end

	for node in self.shown do
		if not shown[node] then
			if node.slot then
				park(node.slot.part)
				-- Кусок со слотом снова покажут: тогда его надо поставить на место заново.
				node.placedFrame = nil
			end
		end
	end
	self.shown = shown

	if #moveParts > 0 then
		Workspace:BulkMoveTo(moveParts, moveCFrames, Enum.BulkMoveMode.FireCFrameChanged)
	end

	local far = self.far
	if far then
		local blend = smooth(FAR_START,FAR_END,altitude)
		if not completeCut and self.farBlend>.99 and altitude>FAR_START then blend=1 end
		local maxChange = (_dt or .016)*2.8
		self.farBlend = if altitude>=FAR_END then 1 elseif altitude<FAR_START*.5 then 0 else max(blend,self.farBlend-maxChange)
		if self.farBlend>0 then
			local k = distance/radius
			local farRadius = min(FAR_RADIUS,Settings.horizonReach/sqrt(max(k*k-1,.01)))
			local center = project(space,camera,farRadius/radius,self.centerX,self.centerY,self.centerZ)
			far.Size = Vector3.one*(2*farRadius*.9998)
			far.CFrame = CFrame.new(center)*rot
			far.LocalTransparencyModifier = 1-self.farBlend
			far.Parent = self.folder
		elseif far.Parent then
			far.Parent = nil
		end
	end

	if not useFar and frame % 30 == 0 then
		for node in self.withSlot do
			if frame - node.usedFrame > (if node.split then KEEP_FRAMES*2 else KEEP_FRAMES) and not shown[node] then
				releaseSlot(self, node)
			end
		end
	end

	if uploadsDone > 0 then
		self.lastUploadFrame = frame
	end
	self.stable = #buildCandidates == 0 and not next(self.pendingJobs) and not self.poolGrowing and not (self.spires and self.spires.baking)
	if self.stable then
		self.streaming = true
	end
	self.shownCount = #show
	self.triangleCount = #show * TRIS_PER_CHUNK
	self.scale = scale
	self.altitude = altitude
end

-- При переходе на станцию старая рамка исчезает за один кадр.
-- На взлёте можно возвращать клинья в пул постепенно.
function PlanetView.releaseGround(self: PlanetView, limit: number)
	if self.groundFrame or next(self.grounded) ~= nil then
		self.groundIncomplete = true
		local releasedCells = 0
		for node in self.grounded do
			local cells = node.groundCells
			if cells then
				for cellIdx, cell in cells do
					for _, w in cell.wedges do
						releaseGroundWedge(self, w)
					end
					self.groundCount -= 4
					cells[cellIdx] = nil
					releasedCells += 1
					if releasedCells >= limit then
						break
					end
				end
				if next(cells) == nil then
					node.groundCells = nil
					self.grounded[node] = nil
					releasePoints(node)
				end
			else
				self.grounded[node] = nil
			end
			if releasedCells >= limit then
				break
			end
		end
		if next(self.grounded) == nil then
			self.groundCount = 0
			self.groundFrame = nil
			trimGroundPool(self.groundPool, GROUND_POOL_KEEP)
		end
	elseif #self.groundPool > GROUND_POOL_KEEP then
		trimGroundPool(self.groundPool, GROUND_POOL_KEEP)
	end
end

function PlanetView.updateGround(self: PlanetView, focus: Vector3, space: Frame, agl: number?, speed: number?, preparing: boolean?)
	-- A fast ship uses analytical clearance. Drain existing ground wedges gradually across frames
	-- (instead of toggling 750+ CanCollide flags in one frame) to prevent physics broadphase spikes.
	if agl and (agl > 180 or (speed or 0) > 75) then
		self:releaseGround(GROUND_RELEASE_CELLS_PER_FRAME)
		return
	end
	local reach = if agl then GROUND_REACH*(1-.65*smooth(10,150,agl)) else GROUND_REACH
	local delta = focus-self.lastGround
	local close = if agl then delta.X^2+delta.Z^2<3 and abs(delta.Y)<14 else delta.Magnitude<.65
	if self.groundFrame == space and close and not self.groundIncomplete
		and reach <= (self.lastReach or 0) + (if agl then 1 else 0) and #self.groundPool <= GROUND_POOL_KEEP then
		return
	end
	local previous = self.groundFrame
	local jumped = previous ~= space or (focus - self.lastGround).Magnitude > 2 * GROUND_REACH
	local transform = if previous and previous ~= space then previous:transformTo(space) else nil
	self.groundFrame, self.lastGround = space, focus
	self.lastReach, self.groundIncomplete = reach, false
	self.groundTick += 1
	local tick = self.groundTick

	local fx, fy, fz = space:toReal(focus)
	local rx, ry, rz = fx - self.centerX, fy - self.centerY, fz - self.centerZ
	local distance = sqrt(rx * rx + ry * ry + rz * rz)
	local ux, uy, uz = rx / distance, ry / distance, rz / distance
	local nodeReach = (GROUND_REACH + 20) / self.radius
	local maxDepth = self.maxDepth

	local near: { Node } = {}
	local function visit(node: Node)
		local angle = acos(clamp(node.dx * ux + node.dy * uy + node.dz * uz, -1, 1))
		if node.depth == maxDepth then
			if angle < node.angle + nodeReach then
				table.insert(near, node)
			end
		elseif angle < node.angle + nodeReach then
			for _, child in childrenOf(self, node) do
				visit(child)
			end
		end
	end
	for _, root in self.roots do
		visit(root)
	end

	local parts: { BasePart } = {}
	local cframes: { CFrame } = {}

	-- Пока пилот в корабле, готовим опору порциями из уже рассчитанных
	-- вершин. В кадре выхода лимит снимается: под ногами не будет дыр.
	local created = 0
	for _, node in near do
		if preparing and not node.points and not node.buffer and not node.slot then
			self.groundIncomplete = true
			continue
		end
		ensurePoints(self, node)
		local points = node.points :: { number }
		local down: Vector3? = nil

		for j = 0, GRID - 1 do
			local row = j * N
			for i = 0, GRID - 1 do
				local a = row + i + 1
				local c = a + N + 1
				local a3, c3 = a * 3, c * 3
				local vx = (points[a3 - 2] + points[c3 - 2]) * 0.5 - fx
				local vy = (points[a3 - 1] + points[c3 - 1]) * 0.5 - fy
				local vz = (points[a3] + points[c3]) * 0.5 - fz
				local vUp = vx * ux + vy * uy + vz * uz
				local horizSq = vx * vx + vy * vy + vz * vz - vUp * vUp
				if horizSq <= reach*reach then
					local cells = node.groundCells
					if not cells then
						cells = {}
						node.groundCells = cells
						self.grounded[node] = true
					end
					local cellIdx = j * GRID + i + 1
					local cell = cells[cellIdx]
					if not cell then
						if preparing and created >= 12 then
							self.groundIncomplete = true
							continue
						end
						created += 1
						cell = {
							wedges = {
								acquireGroundWedge(self),
								acquireGroundWedge(self),
								acquireGroundWedge(self),
								acquireGroundWedge(self),
							},
							frame = nil,
							used = tick,
						}
						cells[cellIdx] = cell
						self.groundCount += 4
					else
						cell.used = tick
					end

					if cell.frame ~= space then
						if not down then
							down = space:directionToLocal(-node.dx, -node.dy, -node.dz)
						end
						if transform and cell.frame == previous then
							for _, wedge in cell.wedges do
								table.insert(parts, wedge)
								table.insert(cframes, transform * wedge.CFrame)
							end
						else
							placeGroundCell(node, i, j, cell.wedges, space, down, parts, cframes)
						end
						cell.frame = space
					end
				end
			end
		end
		if not node.slot and not node.groundCells then releasePoints(node) end
	end

	if #parts > 0 then
		Workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
	end

	for node in self.grounded do
		local cells = node.groundCells :: { [number]: GroundCell }
		for cellIdx, cell in cells do
			if (jumped and tick ~= cell.used) or tick - cell.used > GROUND_KEEP then
				for _, wedge in cell.wedges do
					releaseGroundWedge(self, wedge)
				end
				self.groundCount -= 4
				cells[cellIdx] = nil
			end
		end
		if next(cells) == nil then
			node.groundCells = nil
			self.grounded[node] = nil
			releasePoints(node)
		end
	end
	trimGroundPool(self.groundPool, GROUND_POOL_KEEP)
end

return PlanetView
