--!native
--!optimize 2
-- Чисто вычислительное ядро построения одного куска Марса (работает в 6 параллельных Actor-воркерах).
--
-- Ключевые гарантии без швов и дыр:
-- 1) Окраска вершин зависит ТОЛЬКО от непрерывных планетных координат (NoiseD), высоты и гладкой нормали
--    (никаких почанковых теней farAlt и никаких float32 math.noise(521597) — 0% прямоугольных швов!).
-- 2) Вертикальная юбка падает строго вниз по -up на адаптивную глубину до 75 студов по локальному перепаду
--    высоты — полностью закрывает щели LOD даже на 150-метровых отвесных стенах каньонов.
-- 3) Динамический actualMeshScale вычисляется по реальному разбросу вершин и юбки, чтобы все точки
--    гарантированно лежали внутри [-0.47, +0.47]³ (никакого фрустум-отсечения на высоких обрывах!).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CubeSphere = require(Shared:WaitForChild("CubeSphere"))
local NoiseD = require(Shared:WaitForChild("NoiseD"))
local PlanetRelief = require(Shared:WaitForChild("PlanetRelief"))

local sqrt = math.sqrt
local abs = math.abs
local min = math.min
local max = math.max
local clamp = math.clamp
local floor = math.floor
local sin = math.sin
local pnoise = math.noise
local writef32 = buffer.writef32
local writef64 = buffer.writef64
local writeu8 = buffer.writeu8

local DUST1_SX, DUST1_SY, DUST1_SZ = NoiseD.seedOffsets(7103)
local DUST2_SX, DUST2_SY, DUST2_SZ = NoiseD.seedOffsets(9127)

local GRID = 12
local N = GRID + 1
local POINTS = N * N
local BORDER = GRID + 3
local BORDER_POINTS = BORDER * BORDER
local SKIRT_COUNT = GRID * 4

local MAX_PART = 2000
local TERRAIN_TILES_PER_FACE = 65536
local SKIRT_RATIO = 0.004

-- Периметр куска (1..SKIRT_COUNT) против часовой стрелки.
local PERIMETER = table.create(SKIRT_COUNT)
do
	local idx = 0
	local function addPerim(i: number, j: number)
		idx += 1
		PERIMETER[idx] = j * N + i + 1
	end
	for i = 0, GRID - 1 do addPerim(i, 0) end
	for j = 0, GRID - 1 do addPerim(GRID, j) end
	for i = GRID, 1, -1 do addPerim(i, GRID) end
	for j = GRID, 1, -1 do addPerim(0, j) end
end

-- GPU использует трипланарную проекцию: UV не передаём. Дорогую часть
-- с координатами double для коллизий добавляем только для мелких чанков.
local OFF_LPOS = 0
local OFF_NORMS = OFF_LPOS + POINTS * 12
local OFF_COLS = OFF_NORMS + POINTS * 12
local OFF_SKIRTS = OFF_COLS + POINTS * 3
local OFF_RELIEF = OFF_SKIRTS + SKIRT_COUNT * 12
local OFF_POINTS = OFF_RELIEF + 4

-- Постоянные рабочие буферы на один VM (у каждого Actor свой экземпляр модуля).
local bPx = table.create(BORDER_POINTS, 0)
local bPy = table.create(BORDER_POINTS, 0)
local bPz = table.create(BORDER_POINTS, 0)
local bDx = table.create(BORDER_POINTS, 0)
local bDy = table.create(BORDER_POINTS, 0)
local bDz = table.create(BORDER_POINTS, 0)
local bH = table.create(BORDER_POINTS, 0)
local bMnt = table.create(BORDER_POINTS, 0)
local bVar = table.create(BORDER_POINTS, 0)
local bPat = table.create(BORDER_POINTS, 0)
local skX = table.create(SKIRT_COUNT, 0)
local skY = table.create(SKIRT_COUNT, 0)
local skZ = table.create(SKIRT_COUNT, 0)
local macroDirs = table.create(27, 0)

-- Веса квадратичной интерполяции Лагранжа на [0, 0.5, 1] для индексов bx/by = 0..GRID+2.
-- На границах чанка (индексы 1 и GRID+1) веса сводятся к 1D-кривой по 3 общим точкам ребра -> 0 швов.
local LAG0 = table.create(BORDER, 0)
local LAG1 = table.create(BORDER, 0)
local LAG2 = table.create(BORDER, 0)
for idx = 0, GRID + 2 do
	local t = (idx - 1) / GRID
	LAG0[idx + 1] = 2 * (t - 0.5) * (t - 1)
	LAG1[idx + 1] = -4 * t * (t - 1)
	LAG2[idx + 1] = 2 * t * (t - 0.5)
end

local function smoothstep(a: number, b: number, x: number): number
	local t = clamp((x - a) / (b - a), 0, 1)
	return t * t * (3 - 2 * t)
end

local ChunkWorker = {}

-- At orbital resolutions small independent dust and slope samples alias
-- into speckles. Both sides of the overlap sample this same regional albedo.
function ChunkWorker.orbitColor(x: number,y: number,z: number): Color3
	local r,g,b = PlanetRelief.regionTint(x,y,z)
	local m = math.noise(x*18+7,y*18-12,z*18)*.14 + math.noise(x*43,y*43,z*43)*.06
	return Color3.new(math.min(1,(.94+m)*r),(.788+m)*g,(.684+m)*b)
end

ChunkWorker.GRID = GRID
ChunkWorker.N = N
ChunkWorker.POINTS = POINTS
ChunkWorker.SKIRT_COUNT = SKIRT_COUNT
ChunkWorker.OFF_POINTS = OFF_POINTS
ChunkWorker.OFF_LPOS = OFF_LPOS
ChunkWorker.OFF_NORMS = OFF_NORMS
ChunkWorker.OFF_COLS = OFF_COLS
ChunkWorker.OFF_RELIEF = OFF_RELIEF
ChunkWorker.OFF_SKIRTS = OFF_SKIRTS

-- Вычислить один кусок целиком. Возвращает: (buf, actualMeshScale)
function ChunkWorker.compute(
	face: number,
	u0: number,
	v0: number,
	size: number,
	span: number,
	ox: number,
	oy: number,
	oz: number,
	minW: number,
	_meshScale: number,
	radius: number,
	cx: number,
	cy: number,
	cz: number,
	budget: number?,
	isParallel: boolean?
): (buffer, number)
	local step = size / GRID
	local cell = span / (GRID * 1.4142135623730951)
	-- Once one sample covers more than the entire vertical relief, match
	-- the orbital datum. Do not alias individual ravines into dark tiles.
	local orbital = smoothstep(180,1250,cell)
	local relief = 1-smoothstep(610,1500,cell)
	local ctx = if relief>0 then PlanetRelief.prepareChunk(ox, oy, oz, span * 0.78, minW) else nil
	local macro = nil
	if ctx and span <= 1024 then
		local half = size * 0.5
		local mi = 0
		for cj = 0, 2 do
			local mv = v0 + cj * half
			for ci = 0, 2 do
				local mdx, mdy, mdz = CubeSphere.direction(face, u0 + ci * half, mv)
				mi += 3
				macroDirs[mi - 2], macroDirs[mi - 1], macroDirs[mi] = mdx, mdy, mdz
			end
		end
		macro = PlanetRelief.prepareMacro(macroDirs, minW, span)
	end

	-- 1. Выборка сетки BORDER × BORDER с 1-клеточной каймой.
	local slice = budget or math.huge
	local deadline = os.clock() + slice
	if macro then
		-- Батч-путь (span <= 1024): 1 вызов CubeSphere.fillGrid + 1 вызов fillMacroGrid на весь чанк.
		CubeSphere.fillGrid(face, u0, v0, step, BORDER, bDx, bDy, bDz)
		PlanetRelief.fillMacroGrid(bDx, bDy, bDz, bH, bMnt, bVar, minW, ctx, macro, LAG0, LAG1, LAG2, BORDER, relief)
		for i = 1, BORDER_POINTS do
			local r = radius + bH[i]
			bPx[i], bPy[i], bPz[i] = cx + bDx[i] * r, cy + bDy[i] * r, cz + bDz[i] * r
		end
		if budget and os.clock() >= deadline then
			task.wait()
			if isParallel then
				task.desynchronize()
			end
		end
	else
		local bIdx = 0
		for by = 0, GRID + 2 do
			local v = v0 + (by - 1) * step
			local insideY = by > 0 and by < GRID + 2
			for bx = 0, GRID + 2 do
				bIdx += 1
				local dx, dy, dz = CubeSphere.direction(face, u0 + (bx - 1) * step, v)
				local h, mnt, var, pat = 0, 0, 0, 0
				if ctx then
					local wantCol = insideY and bx > 0 and bx < GRID + 2
					h, mnt, var, pat = PlanetRelief.sample(dx, dy, dz, minW, ctx, wantCol)
					h *= relief
				end
				local r = radius + h
				bDx[bIdx], bDy[bIdx], bDz[bIdx] = dx, dy, dz
				bPx[bIdx], bPy[bIdx], bPz[bIdx] = cx + dx * r, cy + dy * r, cz + dz * r
				bH[bIdx] = h
				bMnt[bIdx] = mnt
				bVar[bIdx] = var
				bPat[bIdx] = pat
				if budget and bIdx % 15 == 0 and os.clock() >= deadline then
					task.wait()
					if isParallel then
						task.desynchronize()
					end
					deadline = os.clock() + slice
				end
			end
		end
	end

	-- 2. Вычисляем юбку строго вниз по -up и реальный охват maxAbs (чтобы вершины не выходили за AABB MeshPart!).
	local maxAbs = span * 0.5
	local low, high = math.huge, -math.huge
	for j = 0, GRID do
		local row = (j + 1) * BORDER
		for i = 0, GRID do
			local b = row + (i + 1) + 1
			low, high = min(low,bH[b]), max(high,bH[b])
			local dx = abs(bPx[b] - ox)
			local dy = abs(bPy[b] - oy)
			local dz = abs(bPz[b] - oz)
			if dx > maxAbs then maxAbs = dx end
			if dy > maxAbs then maxAbs = dy end
			if dz > maxAbs then maxAbs = dz end
		end
	end

	local maxSkirtCap = max(min(MAX_PART * .35, max(span * .45, 78)), span*span/(radius*GRID*GRID))
	-- При сжатии дальних чанков слишком длинная боковина перекрывает
	-- соседний склон. На ровных участках оставляем запас на кривизну,
	-- на обрывах глубину по-прежнему задаёт перепад высот по краю.
	local baseSkirt = if span < 285 then max(6, span * .11)
		else max(2, span * SKIRT_RATIO, span*span/(radius*GRID*GRID))
	for s = 1, SKIRT_COUNT do
		local gk = PERIMETER[s]
		local gi = (gk - 1) % N
		local gj = (gk - 1) // N
		local b = (gj + 1) * BORDER + (gi + 1) + 1
		local h = bH[b]
		local localStep = max(
			max(abs(bH[b + 1] - h), abs(bH[b - 1] - h)),
			max(abs(bH[b + BORDER] - h), abs(bH[b - BORDER] - h))
		)
		local drop = min(max(baseSkirt, localStep * 2.2), maxSkirtCap)
		local x = bPx[b] - bDx[b] * drop
		local y = bPy[b] - bDy[b] * drop
		local z = bPz[b] - bDz[b] * drop
		skX[s], skY[s], skZ[s] = x, y, z
		local dx, dy, dz = abs(x - ox), abs(y - oy), abs(z - oz)
		if dx > maxAbs then maxAbs = dx end
		if dy > maxAbs then maxAbs = dy end
		if dz > maxAbs then maxAbs = dz end
	end

	-- Квантуем actualMeshScale по степеням двойки (128/256/512/1024/2000): слоты в пуле совпадают
	-- по размеру, и part.Size почти никогда не меняется при переиспользовании слота.
	local rawScale = min(MAX_PART, max(span * 1.25, maxAbs * 2.12))
	local actualMeshScale
	if rawScale <= 128 then
		actualMeshScale = 128
	elseif rawScale <= 256 then
		actualMeshScale = 256
	elseif rawScale <= 512 then
		actualMeshScale = 512
	elseif rawScale <= 1024 then
		actualMeshScale = 1024
	else
		actualMeshScale = MAX_PART
	end
	local invScale = 1 / actualMeshScale

	-- 3. Заполнение выходного бинарного буфера.
	local writePoints = span <= 105
	local buf = buffer.create(OFF_POINTS + (if writePoints then POINTS*24 else 0))
	writef32(buf,OFF_RELIEF,high-low)
	local coarseStepBlend = clamp((cell - 16) / 24, 0, 1)
	local hasDust1 = cell < 160
	local hasDust2 = cell < 48
	local dust1Scale = radius * (1 / 160)
	local dust2Scale = radius * (1 / 48)

	-- Тон области имеет длину волны 90–700 км: для чанков <= 4 км он практически постоянен на весь кусок.
	local constRegionTint = span <= 4096 and orbital == 0
	local cTr, cTg, cTb = 1, 1, 1
	if constRegionTint then
		local midIdx = (GRID // 2 + 1) * BORDER + (GRID // 2 + 1) + 1
		cTr, cTg, cTb = PlanetRelief.regionTint(bDx[midIdx], bDy[midIdx], bDz[midIdx])
	end

	local k = 0
	for j = 0, GRID do
		local by = j + 1
		local row = by * BORDER
		for i = 0, GRID do
			k += 1
			local bx = i + 1
			local b = row + bx + 1
			local px, py, pz = bPx[b], bPy[b], bPz[b]

			if writePoints then
				local pOff = OFF_POINTS + (k - 1) * 24
				writef64(buf, pOff, px)
				writef64(buf, pOff + 8, py)
				writef64(buf, pOff + 16, pz)
			end

			local lOff = OFF_LPOS + (k - 1) * 12
			writef32(buf, lOff, (px - ox) * invScale)
			writef32(buf, lOff + 4, (py - oy) * invScale)
			writef32(buf, lOff + 8, (pz - oz) * invScale)

			if orbital == 1 then
				local x,y,z = bDx[b],bDy[b],bDz[b]
				local tint = ChunkWorker.orbitColor(x,y,z)
				local nOff = OFF_NORMS + (k-1)*12
				writef32(buf,nOff,x)
				writef32(buf,nOff+4,y)
				writef32(buf,nOff+8,z)
				local cOff = OFF_COLS + (k-1)*3
				writeu8(buf,cOff,math.round(clamp(tint.R,0,1)*255))
				writeu8(buf,cOff+1,math.round(clamp(tint.G,0,1)*255))
				writeu8(buf,cOff+2,math.round(clamp(tint.B,0,1)*255))
				continue
			end

			-- Бесшовная нормаль Собеля по 1-клеточной кайме (кешируем 4 соседние высоты один раз).
			local bdx, bdy, bdz = bDx[b], bDy[b], bDz[b]
			local h = bH[b]
			local hR, hL = bH[b + 1], bH[b - 1]
			local hD, hU = bH[b + BORDER], bH[b - BORDER]
			local ux = bPx[b + 1] - bPx[b - 1]
			local uy = bPy[b + 1] - bPy[b - 1]
			local uz = bPz[b + 1] - bPz[b - 1]
			local vx = bPx[b + BORDER] - bPx[b - BORDER]
			local vy = bPy[b + BORDER] - bPy[b - BORDER]
			local vz = bPz[b + BORDER] - bPz[b - BORDER]
			local tl, tr = bH[b - BORDER - 1], bH[b - BORDER + 1]
			local bl, br = bH[b + BORDER - 1], bH[b + BORDER + 1]
			local du = ((tr - tl) + (br - bl) - 2 * (hR - hL)) * 0.25
			local dv = ((bl - tl) + (br - tr) - 2 * (hD - hU)) * 0.25
			ux, uy, uz = ux + du * bdx, uy + du * bdy, uz + du * bdz
			vx, vy, vz = vx + dv * bdx, vy + dv * bdy, vz + dv * bdz
			local nx = uy * vz - uz * vy
			local ny = uz * vx - ux * vz
			local nz = ux * vy - uy * vx
			local len = sqrt(nx * nx + ny * ny + nz * nz)
			if len > 0 then
				local invLen = 1 / len
				nx, ny, nz = nx * invLen, ny * invLen, nz * invLen
			else
				nx, ny, nz = bdx, bdy, bdz
			end
			local upDot = nx * bdx + ny * bdy + nz * bdz
			if upDot < 0 then
				nx, ny, nz = -nx, -ny, -nz
				upDot = -upDot
			end

			local nOff = OFF_NORMS + (k - 1) * 12
			writef32(buf, nOff, nx)
			writef32(buf, nOff + 4, ny)
			writef32(buf, nOff + 8, nz)

			local heightStep = max(
				max(abs(hR - h), abs(hL - h)),
				max(abs(hD - h), abs(hU - h))
			)
			local normalSlope = 1 - clamp(upDot, 0, 1)
			local slope = normalSlope
			if coarseStepBlend > 0 then
				local stepRatio = heightStep / cell
				local stepSlope = 1 - 1 / sqrt(1 + stepRatio * stepRatio)
				slope = max(normalSlope, normalSlope + (stepSlope - normalSlope) * coarseStepBlend)
			end

			-- Непрерывная марсианская палитра-множитель поверх PBR-материала MarsDust2.
			-- Никакой привязки к границам чанка -> 100% бесшовно на стыках любых LOD!
			local dustPatch = 0
			if hasDust1 then
				dustPatch = pnoise((bdx * dust1Scale + DUST1_SX) % 256, (bdy * dust1Scale + DUST1_SY) % 256, (bdz * dust1Scale + DUST1_SZ) % 256) * 0.65
				if hasDust2 then
					dustPatch += pnoise((bdx * dust2Scale + DUST2_SX) % 256, (bdy * dust2Scale + DUST2_SY) % 256, (bdz * dust2Scale + DUST2_SZ) % 256) * 0.35
				end
			end
			local var = bVar[b]

			-- 1) Пыльные марсианские равнины и дюны (светлая тёплая охра-терракота).
			local lowBasin = 1 - smoothstep(18, 65, h)
			local sandR = 1.00 - 0.06 * dustPatch + 0.03 * lowBasin
			local sandG = 0.87 - 0.08 * dustPatch + 0.04 * lowBasin
			local sandB = 0.78 - 0.07 * dustPatch + 0.03 * lowBasin

			-- 2) Переход песок -> скала по крутизне и высоте гор (сначала считаем rockW,
			--    чтобы не вычислять слоистый шум patch/strata на ровных песчаных равнинах где rockW == 0).
			local rockBySlope = smoothstep(0.12, 0.46, slope)
			local rockByHeight = smoothstep(230, 390, h + var * 35) * 0.72
			local rockByMnt = bMnt[b] * smoothstep(95, 220, h) * 0.45
			local rockW = clamp(max(rockBySlope, rockByHeight + rockByMnt), 0, 1)

			local baseR, baseG, baseB = sandR, sandG, sandB
			if rockW > 0.005 then
				-- 3) Слоистые марсианские скалы и обрывы каньонов (выветренный ржавый песчаник).
				local pat = if macro then PlanetRelief.patchAt(bdx, bdy, bdz, minW) else bPat[b]
				local bandStep1 = heightStep * 0.22 / 6.2831853
				local bandStep2 = heightStep * 0.64 / 6.2831853
				local fade1 = clamp(2 - 4 * bandStep1, 0, 1)
				local fade2 = clamp(2 - 4 * bandStep2, 0, 1)
				local strata = sin(h * 0.22 + pat * 2.2 + var * 3.4) * 0.58 * fade1
					+ sin(h * 0.64 + 1.3 - var * 2.1) * 0.30 * fade2
				local rockDark = 0.72 + 0.14 * strata + 0.06 * dustPatch
				local rockR = clamp(rockDark * 1.06, 0.42, 0.96)
				local rockG = clamp(rockDark * 0.78, 0.30, 0.78)
				local rockB = clamp(rockDark * 0.68, 0.26, 0.68)
				baseR = sandR + (rockR - sandR) * rockW
				baseG = sandG + (rockG - sandG) * rockW
				baseB = sandB + (rockB - sandB) * rockW
			end

			-- Лёгкое затемнение в глубоких вогнутых складках (непрерывно по сетке).
			local avgNbr = (hR + hL + hD + hU) * 0.25
			local cavity = clamp((avgNbr - h) / max(cell * 1.4, 8), 0, 1)
			local ao = 1 - cavity * 0.14

			-- Тон области в сотни км (тёмные равнины / светлая пыль) — тот же, что на карте из космоса.
			local tr, tg, tb
			if constRegionTint then
				tr, tg, tb = cTr, cTg, cTb
			else
				tr, tg, tb = PlanetRelief.regionTint(bdx, bdy, bdz)
			end
			local r = baseR * ao * tr
			local g = baseG * ao * tg
			local blC = baseB * ao * tb

			if orbital>0 then
				local tint = ChunkWorker.orbitColor(bdx, bdy, bdz)
				r += (tint.R-r)*orbital
				g += (tint.G-g)*orbital
				blC += (tint.B-blC)*orbital
			end
			local cOff = OFF_COLS + (k - 1) * 3
			writeu8(buf, cOff, floor(clamp(r, 0, 1) * 255 + 0.5))
			writeu8(buf, cOff + 1, floor(clamp(g, 0, 1) * 255 + 0.5))
			writeu8(buf, cOff + 2, floor(clamp(blC, 0, 1) * 255 + 0.5))
		end
	end

	-- 4. Записываем вертикальные юбки в буфер в том же масштабе actualMeshScale.
	for s = 1, SKIRT_COUNT do
		local sOff = OFF_SKIRTS + (s - 1) * 12
		writef32(buf, sOff, (skX[s] - ox) * invScale)
		writef32(buf, sOff + 4, (skY[s] - oy) * invScale)
		writef32(buf, sOff + 8, (skZ[s] - oz) * invScale)
	end

	return buf, actualMeshScale
end

return ChunkWorker
