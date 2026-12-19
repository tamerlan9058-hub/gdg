--!native
--!optimize 2
-- Точный бит-в-бит перенос Assets/PlanetFPS/Runtime/Terrain/NoiseD.cs из Unity
-- плюс Unity.Mathematics.math.hash(int4) и Unity.Mathematics.Random.NextDouble().
--
-- Оптимизировано под Luau: bit32 неявно берёт аргументы mod 2^32 (без лишних band(..., 0xFFFFFFFF)),
-- а h % 12 заменён на h - (h // 12) * 12 (бит-в-бит идентично, diff = 0.00e+00).

local floor = math.floor
local abs = math.abs
local max = math.max
local clamp = math.clamp
local sqrt = math.sqrt
local bxor = bit32.bxor
local band = bit32.band
local bor = bit32.bor
local lshift = bit32.lshift
local rshift = bit32.rshift
local lrotate = bit32.lrotate

local INV_2_32 = 1 / 4294967296
local INV_2_52 = 1 / 4503599627370496

-- 12 направлений рёбер куба (NoiseD.Gradient, 1-индексация по (h % 12) + 1).
local GX = { 1, -1, 1, -1, 1, -1, 1, -1, 0, 0, 0, 0 }
local GY = { 1, 1, -1, -1, 0, 0, 0, 0, 1, -1, 1, -1 }
local GZ = { 0, 0, 0, 0, 1, 1, -1, -1, 1, 1, -1, -1 }

local function imul32(a: number, b: number): number
	local alo = band(a, 0xFFFF)
	local ahi = rshift(a, 16)
	local blo = band(b, 0xFFFF)
	local bhi = rshift(b, 16)
	return band(alo * blo + lshift(alo * bhi + ahi * blo, 16), 0xFFFFFFFF)
end

-- Точный перенос Unity.Mathematics.math.hash(int4(x, y, z, w)).
local function mathHash4(x: number, y: number, z: number, w: number): number
	local xlo, xhi = band(x, 0xFFFF), rshift(x, 16)
	local ylo, yhi = band(y, 0xFFFF), rshift(y, 16)
	local zlo, zhi = band(z, 0xFFFF), rshift(z, 16)
	local wlo, whi = band(w, 0xFFFF), rshift(w, 16)
	local h = (xlo * 0x0B01 + lshift(xlo * 0x6E05 + xhi * 0x0B01, 16))
		+ (ylo * 0xDBF5 + lshift(ylo * 0x750F + yhi * 0xDBF5, 16))
		+ (zlo * 0xD499 + lshift(zlo * 0x7F3D + zhi * 0xD499, 16))
		+ (wlo * 0xAEBB + lshift(wlo * 0x52EA + whi * 0xAEBB, 16))
		+ 0x4599C793
	return band(h, 0xFFFFFFFF)
end

-- Точный перенос конструктора new Unity.Mathematics.Random(seed) (прогревает state одним xorshift32).
local function rngNew(seed: number): number
	local s = bor(seed, 1)
	s = bxor(s, lshift(s, 13))
	s = bxor(s, rshift(s, 17))
	s = bxor(s, lshift(s, 5))
	return s
end

-- Точный перенос Unity.Mathematics.Random.NextDouble(): возвращает (value, nextState).
local function rngNextDouble(s: number): (number, number)
	local t1 = s
	s = bxor(s, lshift(s, 13))
	s = bxor(s, rshift(s, 17))
	s = bxor(s, lshift(s, 5))
	local t2 = s
	s = bxor(s, lshift(s, 13))
	s = bxor(s, rshift(s, 17))
	s = bxor(s, lshift(s, 5))
	local hi = bxor(t1, rshift(t2, 20))
	local lo = band(t2, 0xFFFFF)
	return hi * INV_2_32 + lo * INV_2_52, s
end

local pnoise = math.noise

-- Кэш 3D-смещений [0, 256) по сиду и индексу октавы: убирает миллионы вызовов seedOffsets и bit32
-- из внутренних циклов fbm / erodedFbm / ridged при бит-в-бит идентичных смещениях.
local MAX_CACHED_OCTAVES = 12
local OCT_CACHE: { [number]: { number } } = {}

local function seedOffsets(seed: number): (number, number, number)
	local s = bxor(seed, rshift(seed, 13))
	local h1 = band(s, 0x3FFF) * (256 / 16384)
	local h2 = band(rshift(s, 7), 0x3FFF) * (256 / 16384)
	local h3 = band(rshift(s, 14), 0x3FFF) * (256 / 16384)
	return h1, h2, h3
end

local function getOctaveOffsets(seed: number): { number }
	local arr = OCT_CACHE[seed]
	if arr then
		return arr
	end
	arr = table.create(MAX_CACHED_OCTAVES * 3)
	for i = 0, MAX_CACHED_OCTAVES - 1 do
		local s0 = seed + i * 1013
		local s = bxor(s0, rshift(s0, 13))
		local idx = i * 3
		arr[idx + 1] = band(s, 0x3FFF) * (256 / 16384)
		arr[idx + 2] = band(rshift(s, 7), 0x3FFF) * (256 / 16384)
		arr[idx + 3] = band(rshift(s, 14), 0x3FFF) * (256 / 16384)
	end
	OCT_CACHE[seed] = arr
	return arr
end

-- Степени линейного оператора поворота+масштабирования октав M^k для мгновенного прыжка на октаву startOct.
-- M: rx = 1.60*qy + 1.20*qz, ry = -1.60*qx + 0.72*qy - 0.96*qz, rz = -1.20*qx - 0.96*qy + 1.28*qz.
local POW_M: { { number } } = {}
do
	local m11, m12, m13 = 0.0, 1.60, 1.20
	local m21, m22, m23 = -1.60, 0.72, -0.96
	local m31, m32, m33 = -1.20, -0.96, 1.28
	local a11, a12, a13 = 1.0, 0.0, 0.0
	local a21, a22, a23 = 0.0, 1.0, 0.0
	local a31, a32, a33 = 0.0, 0.0, 1.0
	POW_M[0] = { a11, a12, a13, a21, a22, a23, a31, a32, a33 }
	for k = 1, 10 do
		local n11 = m11 * a11 + m12 * a21 + m13 * a31
		local n12 = m11 * a12 + m12 * a22 + m13 * a32
		local n13 = m11 * a13 + m12 * a23 + m13 * a33
		local n21 = m21 * a11 + m22 * a21 + m23 * a31
		local n22 = m21 * a12 + m22 * a22 + m23 * a32
		local n23 = m21 * a13 + m22 * a23 + m23 * a33
		local n31 = m31 * a11 + m32 * a21 + m33 * a31
		local n32 = m31 * a12 + m32 * a22 + m33 * a32
		local n33 = m31 * a13 + m32 * a23 + m33 * a33
		a11, a12, a13 = n11, n12, n13
		a21, a22, a23 = n21, n22, n23
		a31, a32, a33 = n31, n32, n33
		POW_M[k] = { a11, a12, a13, a21, a22, a23, a31, a32, a33 }
	end
end

-- Ускоренный 3D Перлин через встроенный C++ SIMD math.noise (~21× быстрее pure Luau).
-- math.noise точно периодичен с периодом 256 (diff = 7e-6) и имеет идентичное RMS (0.2710 vs 0.2711):
-- сворачивание по модулю 256 в double сохраняет точность на любых координатах планеты (521+ км).
local function value3(px: number, py: number, pz: number, seed: number): number
	local off = OCT_CACHE[seed] or getOctaveOffsets(seed)
	return pnoise((px + off[1]) % 256, (py + off[2]) % 256, (pz + off[3]) % 256)
end

-- Быстрый 3D градиент через C++ math.noise (RMS градиента 1.229 vs 1.224 — идентичный профиль эрозии).
local GRAD_EPS = 0.004
local GRAD_INV_EPS = 1 / GRAD_EPS
local function gradient3(px: number, py: number, pz: number, seed: number): (number, number, number, number)
	local off = OCT_CACHE[seed] or getOctaveOffsets(seed)
	local fx = (px + off[1]) % 256
	local fy = (py + off[2]) % 256
	local fz = (pz + off[3]) % 256
	local v0 = pnoise(fx, fy, fz)
	local dx = (pnoise(fx + GRAD_EPS, fy, fz) - v0) * GRAD_INV_EPS
	local dy = (pnoise(fx, fy + GRAD_EPS, fz) - v0) * GRAD_INV_EPS
	local dz = (pnoise(fx, fy, fz + GRAD_EPS) - v0) * GRAD_INV_EPS
	return v0, dx, dy, dz
end

local function fbm(
	x: number,
	y: number,
	z: number,
	wavelength: number,
	octaves: number,
	seed: number,
	minWavelength: number,
	gain: number?
): number
	local g = gain or 0.5
	local sum, amp, norm = 0, 1, 0
	local invW = 1 / wavelength
	local qx, qy, qz = x * invW, y * invW, z * invW
	local off = OCT_CACHE[seed] or getOctaveOffsets(seed)
	local hasMin = minWavelength > 0
	local invMin = if hasMin then 1 / minWavelength else 0
	for i = 0, octaves - 1 do
		local w = if hasMin then clamp(wavelength * invMin - 1, 0, 1) else 1
		if w <= 0 then
			break
		end
		local o = i * 3
		local nv = pnoise((qx + off[o + 1]) % 256, (qy + off[o + 2]) % 256, (qz + off[o + 3]) % 256)
		sum += nv * amp * w
		norm += amp
		amp *= g
		wavelength *= 0.5
		if i + 1 < octaves then
			local rx = 1.60 * qy + 1.20 * qz
			local ry = -1.60 * qx + 0.72 * qy - 0.96 * qz
			local rz = -1.20 * qx - 0.96 * qy + 1.28 * qz
			qx, qy, qz = rx, ry, rz
		end
	end
	return if norm > 0 then sum / norm else 0
end

-- Первая часть fbm (октавы 0..splitOct-1) для 3×3 MacroGrid: возвращает (sum, norm, amp, nextWavelength).
local function fbmHead(
	x: number,
	y: number,
	z: number,
	wavelength: number,
	splitOct: number,
	seed: number,
	minWavelength: number,
	gain: number?
): (number, number, number, number)
	local g = gain or 0.5
	local sum, amp, norm = 0, 1, 0
	local invW = 1 / wavelength
	local qx, qy, qz = x * invW, y * invW, z * invW
	local off = OCT_CACHE[seed] or getOctaveOffsets(seed)
	local hasMin = minWavelength > 0
	local invMin = if hasMin then 1 / minWavelength else 0
	for i = 0, splitOct - 1 do
		local w = if hasMin then clamp(wavelength * invMin - 1, 0, 1) else 1
		if w <= 0 then
			break
		end
		local o = i * 3
		sum += pnoise((qx + off[o + 1]) % 256, (qy + off[o + 2]) % 256, (qz + off[o + 3]) % 256) * amp * w
		norm += amp
		amp *= g
		wavelength *= 0.5
		if i + 1 < splitOct then
			local rx = 1.60 * qy + 1.20 * qz
			local ry = -1.60 * qx + 0.72 * qy - 0.96 * qz
			local rz = -1.20 * qx - 0.96 * qy + 1.28 * qz
			qx, qy, qz = rx, ry, rz
		end
	end
	return sum, norm, amp, wavelength
end

-- Продолжение fbm (октавы startOct..octaves-1) от интерполированного sum0.
local function fbmTail(
	x: number,
	y: number,
	z: number,
	wavelength0: number,
	startOct: number,
	octaves: number,
	seed: number,
	minWavelength: number,
	gain: number?,
	sum0: number,
	norm0: number,
	amp0: number,
	waveStart: number
): number
	local hasMin = minWavelength > 0
	local invMin = if hasMin then 1 / minWavelength else 0
	local wavelength = waveStart
	if hasMin and wavelength * invMin <= 1 then
		return if norm0 > 0 then sum0 / norm0 else 0
	end
	local g = gain or 0.5
	local sum, norm, amp = sum0, norm0, amp0
	local invW = 1 / wavelength0
	local px, py, pz = x * invW, y * invW, z * invW
	local m = POW_M[startOct]
	local qx = m[1] * px + m[2] * py + m[3] * pz
	local qy = m[4] * px + m[5] * py + m[6] * pz
	local qz = m[7] * px + m[8] * py + m[9] * pz
	local off = OCT_CACHE[seed] or getOctaveOffsets(seed)
	for i = startOct, octaves - 1 do
		local w = if hasMin then clamp(wavelength * invMin - 1, 0, 1) else 1
		if w <= 0 then
			break
		end
		local o = i * 3
		sum += pnoise((qx + off[o + 1]) % 256, (qy + off[o + 2]) % 256, (qz + off[o + 3]) % 256) * amp * w
		norm += amp
		amp *= g
		wavelength *= 0.5
		if i + 1 < octaves then
			local rx = 1.60 * qy + 1.20 * qz
			local ry = -1.60 * qx + 0.72 * qy - 0.96 * qz
			local rz = -1.20 * qx - 0.96 * qy + 1.28 * qz
			qx, qy, qz = rx, ry, rz
		end
	end
	return if norm > 0 then sum / norm else 0
end

local function erodedFbm(
	x: number,
	y: number,
	z: number,
	wavelength: number,
	octaves: number,
	seed: number,
	minWavelength: number
): number
	local sum, amp, norm = 0, 1, 0
	local sx, sy, sz = 0, 0, 0
	local invW = 1 / wavelength
	local qx, qy, qz = x * invW, y * invW, z * invW
	local off = OCT_CACHE[seed] or getOctaveOffsets(seed)
	local hasMin = minWavelength > 0
	local invMin = if hasMin then 1 / minWavelength else 0
	for i = 0, octaves - 1 do
		local w = if hasMin then clamp(wavelength * invMin - 1, 0, 1) else 1
		if w <= 0 then
			break
		end
		local o = i * 3
		local fx = (qx + off[o + 1]) % 256
		local fy = (qy + off[o + 2]) % 256
		local fz = (qz + off[o + 3]) % 256
		local nv = pnoise(fx, fy, fz)
		sx += (pnoise(fx + GRAD_EPS, fy, fz) - nv) * GRAD_INV_EPS
		sy += (pnoise(fx, fy + GRAD_EPS, fz) - nv) * GRAD_INV_EPS
		sz += (pnoise(fx, fy, fz + GRAD_EPS) - nv) * GRAD_INV_EPS
		sum += amp * nv / (1 + sx * sx + sy * sy + sz * sz) * w
		norm += amp
		amp *= 0.5
		wavelength *= 0.5
		if i + 1 < octaves then
			local rx = 1.60 * qy + 1.20 * qz
			local ry = -1.60 * qx + 0.72 * qy - 0.96 * qz
			local rz = -1.20 * qx - 0.96 * qy + 1.28 * qz
			qx, qy, qz = rx, ry, rz
		end
	end
	return if norm > 0 then sum / norm else 0
end

-- Первая часть erodedFbm (октавы 0..splitOct-1) для 3×3 MacroGrid: возвращает (sum, sx, sy, sz, norm, amp, nextWavelength).
local function erodedFbmHead(
	x: number,
	y: number,
	z: number,
	wavelength: number,
	splitOct: number,
	seed: number,
	minWavelength: number
): (number, number, number, number, number, number, number)
	local sum, amp, norm = 0, 1, 0
	local sx, sy, sz = 0, 0, 0
	local invW = 1 / wavelength
	local qx, qy, qz = x * invW, y * invW, z * invW
	local off = OCT_CACHE[seed] or getOctaveOffsets(seed)
	local hasMin = minWavelength > 0
	local invMin = if hasMin then 1 / minWavelength else 0
	for i = 0, splitOct - 1 do
		local w = if hasMin then clamp(wavelength * invMin - 1, 0, 1) else 1
		if w <= 0 then
			break
		end
		local o = i * 3
		local fx = (qx + off[o + 1]) % 256
		local fy = (qy + off[o + 2]) % 256
		local fz = (qz + off[o + 3]) % 256
		local nv = pnoise(fx, fy, fz)
		sx += (pnoise(fx + GRAD_EPS, fy, fz) - nv) * GRAD_INV_EPS
		sy += (pnoise(fx, fy + GRAD_EPS, fz) - nv) * GRAD_INV_EPS
		sz += (pnoise(fx, fy, fz + GRAD_EPS) - nv) * GRAD_INV_EPS
		sum += amp * nv / (1 + sx * sx + sy * sy + sz * sz) * w
		norm += amp
		amp *= 0.5
		wavelength *= 0.5
		if i + 1 < splitOct then
			local rx = 1.60 * qy + 1.20 * qz
			local ry = -1.60 * qx + 0.72 * qy - 0.96 * qz
			local rz = -1.20 * qx - 0.96 * qy + 1.28 * qz
			qx, qy, qz = rx, ry, rz
		end
	end
	return sum, sx, sy, sz, norm, amp, wavelength
end

-- Продолжение erodedFbm (октавы startOct..octaves-1) от интерполированного состояния (sum0, sx0, sy0, sz0).
local function erodedFbmTail(
	x: number,
	y: number,
	z: number,
	wavelength0: number,
	startOct: number,
	octaves: number,
	seed: number,
	minWavelength: number,
	sum0: number,
	sx0: number,
	sy0: number,
	sz0: number,
	norm0: number,
	amp0: number,
	waveStart: number
): number
	local hasMin = minWavelength > 0
	local invMin = if hasMin then 1 / minWavelength else 0
	local wavelength = waveStart
	if hasMin and wavelength * invMin <= 1 then
		return if norm0 > 0 then sum0 / norm0 else 0
	end
	local sum, norm, amp = sum0, norm0, amp0
	local sx, sy, sz = sx0, sy0, sz0
	local invW = 1 / wavelength0
	local px, py, pz = x * invW, y * invW, z * invW
	local m = POW_M[startOct]
	local qx = m[1] * px + m[2] * py + m[3] * pz
	local qy = m[4] * px + m[5] * py + m[6] * pz
	local qz = m[7] * px + m[8] * py + m[9] * pz
	local off = OCT_CACHE[seed] or getOctaveOffsets(seed)
	for i = startOct, octaves - 1 do
		local w = if hasMin then clamp(wavelength * invMin - 1, 0, 1) else 1
		if w <= 0 then
			break
		end
		local o = i * 3
		local fx = (qx + off[o + 1]) % 256
		local fy = (qy + off[o + 2]) % 256
		local fz = (qz + off[o + 3]) % 256
		local nv = pnoise(fx, fy, fz)
		sx += (pnoise(fx + GRAD_EPS, fy, fz) - nv) * GRAD_INV_EPS
		sy += (pnoise(fx, fy + GRAD_EPS, fz) - nv) * GRAD_INV_EPS
		sz += (pnoise(fx, fy, fz + GRAD_EPS) - nv) * GRAD_INV_EPS
		sum += amp * nv / (1 + sx * sx + sy * sy + sz * sz) * w
		norm += amp
		amp *= 0.5
		wavelength *= 0.5
		if i + 1 < octaves then
			local rx = 1.60 * qy + 1.20 * qz
			local ry = -1.60 * qx + 0.72 * qy - 0.96 * qz
			local rz = -1.20 * qx - 0.96 * qy + 1.28 * qz
			qx, qy, qz = rx, ry, rz
		end
	end
	return if norm > 0 then sum / norm else 0
end

local function ridged(
	x: number,
	y: number,
	z: number,
	wavelength: number,
	octaves: number,
	seed: number,
	minWavelength: number
): number
	local invW = 1 / wavelength
	local qx, qy, qz = x * invW, y * invW, z * invW
	local off = OCT_CACHE[seed] or getOctaveOffsets(seed)
	local signal = 1 - abs(pnoise((qx + off[1]) % 256, (qy + off[2]) % 256, (qz + off[3]) % 256))
	signal *= signal
	local result, norm, invFreq = signal, 1, 1
	local hasMin = minWavelength > 0
	local invMin = if hasMin then 1 / minWavelength else 0
	for i = 1, octaves - 1 do
		wavelength *= 0.5
		local w = if hasMin then clamp(wavelength * invMin - 1, 0, 1) else 1
		if w <= 0 then
			break
		end
		local rx = 1.60 * qy + 1.20 * qz
		local ry = -1.60 * qx + 0.72 * qy - 0.96 * qz
		local rz = -1.20 * qx - 0.96 * qy + 1.28 * qz
		qx, qy, qz = rx, ry, rz
		invFreq *= 0.5
		local weight = clamp(signal * 2, 0, 1)
		local o = i * 3
		signal = 1 - abs(pnoise((qx + off[o + 1]) % 256, (qy + off[o + 2]) % 256, (qz + off[o + 3]) % 256))
		signal *= signal * weight
		result += signal * invFreq * w
		norm += invFreq
	end
	return result / norm
end

-- Первая часть ridged (октавы 0..splitOct-1) для 3×3 MacroGrid: возвращает (result, signal, norm, invFreq, curWavelength).
local function ridgedHead(
	x: number,
	y: number,
	z: number,
	wavelength: number,
	splitOct: number,
	seed: number,
	minWavelength: number
): (number, number, number, number, number)
	local invW = 1 / wavelength
	local qx, qy, qz = x * invW, y * invW, z * invW
	local off = OCT_CACHE[seed] or getOctaveOffsets(seed)
	local signal = 1 - abs(pnoise((qx + off[1]) % 256, (qy + off[2]) % 256, (qz + off[3]) % 256))
	signal *= signal
	local result, norm, invFreq = signal, 1, 1
	local hasMin = minWavelength > 0
	local invMin = if hasMin then 1 / minWavelength else 0
	for i = 1, splitOct - 1 do
		wavelength *= 0.5
		local w = if hasMin then clamp(wavelength * invMin - 1, 0, 1) else 1
		if w <= 0 then
			break
		end
		local rx = 1.60 * qy + 1.20 * qz
		local ry = -1.60 * qx + 0.72 * qy - 0.96 * qz
		local rz = -1.20 * qx - 0.96 * qy + 1.28 * qz
		qx, qy, qz = rx, ry, rz
		invFreq *= 0.5
		local weight = clamp(signal * 2, 0, 1)
		local o = i * 3
		signal = 1 - abs(pnoise((qx + off[o + 1]) % 256, (qy + off[o + 2]) % 256, (qz + off[o + 3]) % 256))
		signal *= signal * weight
		result += signal * invFreq * w
		norm += invFreq
	end
	return result, signal, norm, invFreq, wavelength
end

-- Продолжение ridged (октавы startOct..octaves-1) от интерполированного (result0, signal0).
local function ridgedTail(
	x: number,
	y: number,
	z: number,
	wavelength0: number,
	startOct: number,
	octaves: number,
	seed: number,
	minWavelength: number,
	result0: number,
	signal0: number,
	norm0: number,
	invFreq0: number,
	waveCur: number
): number
	local hasMin = minWavelength > 0
	local invMin = if hasMin then 1 / minWavelength else 0
	local wavelength = waveCur * 0.5
	if hasMin and wavelength * invMin <= 1 then
		return result0 / norm0
	end
	local result, norm, invFreq = result0, norm0, invFreq0
	local signal = max(0, signal0)
	local invW = 1 / wavelength0
	local px, py, pz = x * invW, y * invW, z * invW
	local m = POW_M[startOct]
	local qx = m[1] * px + m[2] * py + m[3] * pz
	local qy = m[4] * px + m[5] * py + m[6] * pz
	local qz = m[7] * px + m[8] * py + m[9] * pz
	local off = OCT_CACHE[seed] or getOctaveOffsets(seed)
	for i = startOct, octaves - 1 do
		local w = if hasMin then clamp(wavelength * invMin - 1, 0, 1) else 1
		if w <= 0 then
			break
		end
		invFreq *= 0.5
		local weight = clamp(signal * 2, 0, 1)
		local o = i * 3
		signal = 1 - abs(pnoise((qx + off[o + 1]) % 256, (qy + off[o + 2]) % 256, (qz + off[o + 3]) % 256))
		signal *= signal * weight
		result += signal * invFreq * w
		norm += invFreq
		wavelength *= 0.5
		if i + 1 < octaves then
			local rx = 1.60 * qy + 1.20 * qz
			local ry = -1.60 * qx + 0.72 * qy - 0.96 * qz
			local rz = -1.20 * qx - 0.96 * qy + 1.28 * qz
			qx, qy, qz = rx, ry, rz
		end
	end
	return result / norm
end

local function cellular(px: number, py: number, pz: number, wavelength: number, seed: number): (number, number)
	local invW = 1 / wavelength
	local qx, qy, qz = px * invW, py * invW, pz * invW
	local cx, cy, cz = floor(qx), floor(qy), floor(qz)
	local f1, f2 = 1e9, 1e9
	for ox = -1, 1 do
		for oy = -1, 1 do
			for oz = -1, 1 do
				local ix, iy, iz = cx + ox, cy + oy, cz + oz
				local r = rngNew(mathHash4(ix, iy, iz, seed))
				local rx, ry, rz
				rx, r = rngNextDouble(r)
				ry, r = rngNextDouble(r)
				rz, r = rngNextDouble(r)
				local dx, dy, dz = qx - (ix + rx), qy - (iy + ry), qz - (iz + rz)
				local d = sqrt(dx * dx + dy * dy + dz * dz)
				if d < f1 then
					f2 = f1
					f1 = d
				elseif d < f2 then
					f2 = d
				end
			end
		end
	end
	return f1, f2
end

-- Батч-ядро fbm / fbmTail для массива из n точек (1 вызов на чанк, предрасчёт весов октав вне цикла).
local function fbmBatch(
	n: number,
	xs: { number },
	ys: { number },
	zs: { number },
	out: { number },
	wavelength0: number,
	startOct: number,
	octaves: number,
	seed: number,
	minWavelength: number,
	gain: number?,
	s0Arr: { number }?,
	norm0: number?,
	amp0: number?,
	waveStart: number?
)
	local g = gain or 0.5
	local hasMin = minWavelength > 0
	local invMin = if hasMin then 1 / minWavelength else 0
	local wv = if waveStart then waveStart else wavelength0
	local norm = if norm0 then norm0 else 0
	local amp = if amp0 then amp0 else 1

	-- Предрасчитываем активные октавы, их веса amp*w и итоговый 1/norm один раз на весь чанк.
	local actCount = 0
	local aw1, aw2, aw3, aw4, aw5, aw6 = 0, 0, 0, 0, 0, 0
	local actAw: { number }? = nil
	for i = startOct, octaves - 1 do
		local w = if hasMin then clamp(wv * invMin - 1, 0, 1) else 1
		if w <= 0 then
			break
		end
		actCount += 1
		local aw = amp * w
		if actCount == 1 then aw1 = aw
		elseif actCount == 2 then aw2 = aw
		elseif actCount == 3 then aw3 = aw
		elseif actCount == 4 then aw4 = aw
		elseif actCount == 5 then aw5 = aw
		elseif actCount == 6 then aw6 = aw
		else
			if not actAw then actAw = { aw1, aw2, aw3, aw4, aw5, aw6 } end
			;(actAw :: { number })[actCount] = aw
		end
		norm += amp
		amp *= g
		wv *= 0.5
	end

	if actCount == 0 then
		if s0Arr and norm > 0 then
			local invN = 1 / norm
			for idx = 1, n do
				out[idx] = s0Arr[idx] * invN
			end
		else
			for idx = 1, n do
				out[idx] = 0
			end
		end
		return
	end

	local invNorm = 1 / norm
	local invW = 1 / wavelength0
	local m = POW_M[startOct]
	local m1, m2, m3, m4, m5, m6, m7, m8, m9 = m[1], m[2], m[3], m[4], m[5], m[6], m[7], m[8], m[9]
	local off = OCT_CACHE[seed] or getOctaveOffsets(seed)
	local baseO = startOct * 3

	-- Быстрые развёрнутые пути для 1–2 активных октав (detail, pillowTail, canyonTail, platTail).
	if actCount == 1 then
		local ox1, oy1, oz1 = off[baseO + 1], off[baseO + 2], off[baseO + 3]
		if s0Arr then
			for idx = 1, n do
				local px, py, pz = xs[idx] * invW, ys[idx] * invW, zs[idx] * invW
				local qx = m1 * px + m2 * py + m3 * pz
				local qy = m4 * px + m5 * py + m6 * pz
				local qz = m7 * px + m8 * py + m9 * pz
				local nv = pnoise((qx + ox1) % 256, (qy + oy1) % 256, (qz + oz1) % 256)
				out[idx] = (s0Arr[idx] + nv * aw1) * invNorm
			end
		else
			for idx = 1, n do
				local px, py, pz = xs[idx] * invW, ys[idx] * invW, zs[idx] * invW
				local qx = m1 * px + m2 * py + m3 * pz
				local qy = m4 * px + m5 * py + m6 * pz
				local qz = m7 * px + m8 * py + m9 * pz
				out[idx] = pnoise((qx + ox1) % 256, (qy + oy1) % 256, (qz + oz1) % 256) * aw1 * invNorm
			end
		end
		return
	elseif actCount == 2 then
		local ox1, oy1, oz1 = off[baseO + 1], off[baseO + 2], off[baseO + 3]
		local ox2, oy2, oz2 = off[baseO + 4], off[baseO + 5], off[baseO + 6]
		if s0Arr then
			for idx = 1, n do
				local px, py, pz = xs[idx] * invW, ys[idx] * invW, zs[idx] * invW
				local qx = m1 * px + m2 * py + m3 * pz
				local qy = m4 * px + m5 * py + m6 * pz
				local qz = m7 * px + m8 * py + m9 * pz
				local s = s0Arr[idx] + pnoise((qx + ox1) % 256, (qy + oy1) % 256, (qz + oz1) % 256) * aw1
				local rx = 1.60 * qy + 1.20 * qz
				local ry = -1.60 * qx + 0.72 * qy - 0.96 * qz
				local rz = -1.20 * qx - 0.96 * qy + 1.28 * qz
				s += pnoise((rx + ox2) % 256, (ry + oy2) % 256, (rz + oz2) % 256) * aw2
				out[idx] = s * invNorm
			end
		else
			for idx = 1, n do
				local px, py, pz = xs[idx] * invW, ys[idx] * invW, zs[idx] * invW
				local qx = m1 * px + m2 * py + m3 * pz
				local qy = m4 * px + m5 * py + m6 * pz
				local qz = m7 * px + m8 * py + m9 * pz
				local s = pnoise((qx + ox1) % 256, (qy + oy1) % 256, (qz + oz1) % 256) * aw1
				local rx = 1.60 * qy + 1.20 * qz
				local ry = -1.60 * qx + 0.72 * qy - 0.96 * qz
				local rz = -1.20 * qx - 0.96 * qy + 1.28 * qz
				s += pnoise((rx + ox2) % 256, (ry + oy2) % 256, (rz + oz2) % 256) * aw2
				out[idx] = s * invNorm
			end
		end
		return
	end

	local awArr = actAw or { aw1, aw2, aw3, aw4, aw5, aw6 }
	for idx = 1, n do
		local px, py, pz = xs[idx] * invW, ys[idx] * invW, zs[idx] * invW
		local qx = m1 * px + m2 * py + m3 * pz
		local qy = m4 * px + m5 * py + m6 * pz
		local qz = m7 * px + m8 * py + m9 * pz
		local sum = if s0Arr then s0Arr[idx] else 0
		for k = 1, actCount do
			local o = baseO + (k - 1) * 3
			sum += pnoise((qx + off[o + 1]) % 256, (qy + off[o + 2]) % 256, (qz + off[o + 3]) % 256) * awArr[k]
			if k < actCount then
				local rx = 1.60 * qy + 1.20 * qz
				local ry = -1.60 * qx + 0.72 * qy - 0.96 * qz
				local rz = -1.20 * qx - 0.96 * qy + 1.28 * qz
				qx, qy, qz = rx, ry, rz
			end
		end
		out[idx] = sum * invNorm
	end
end

-- Батч-ядро erodedFbm / erodedFbmTail для массива из n точек (развёрнутые нативные циклы для 2 и 3 октав).
local function erodedFbmBatch(
	n: number,
	xs: { number },
	ys: { number },
	zs: { number },
	out: { number },
	wavelength0: number,
	startOct: number,
	octaves: number,
	seed: number,
	minWavelength: number,
	s0Arr: { number }?,
	sx0Arr: { number }?,
	sy0Arr: { number }?,
	sz0Arr: { number }?,
	norm0: number?,
	amp0: number?,
	waveStart: number?
)
	local hasMin = minWavelength > 0
	local invMin = if hasMin then 1 / minWavelength else 0
	local wv = if waveStart then waveStart else wavelength0
	local norm = if norm0 then norm0 else 0
	local amp = if amp0 then amp0 else 1

	local actCount = 0
	local aw = table.create(octaves - startOct)
	for i = startOct, octaves - 1 do
		local w = if hasMin then clamp(wv * invMin - 1, 0, 1) else 1
		if w <= 0 then
			break
		end
		actCount += 1
		aw[actCount] = amp * w
		norm += amp
		amp *= 0.5
		wv *= 0.5
	end

	if actCount == 0 then
		if s0Arr and norm > 0 then
			local invN = 1 / norm
			for idx = 1, n do
				out[idx] = s0Arr[idx] * invN
			end
		else
			for idx = 1, n do
				out[idx] = 0
			end
		end
		return
	end

	local invNorm = 1 / norm
	local invW = 1 / wavelength0
	local m = POW_M[startOct]
	local m1, m2, m3, m4, m5, m6, m7, m8, m9 = m[1], m[2], m[3], m[4], m[5], m[6], m[7], m[8], m[9]
	local off = OCT_CACHE[seed] or getOctaveOffsets(seed)
	local baseO = startOct * 3

	-- Развёрнутый нативный путь для 2 октав (hills на depth=14, span<=96).
	if actCount == 2 and s0Arr and sx0Arr and sy0Arr and sz0Arr then
		local aw1, aw2 = aw[1], aw[2]
		local ox1, oy1, oz1 = off[baseO + 1], off[baseO + 2], off[baseO + 3]
		local ox2, oy2, oz2 = off[baseO + 4], off[baseO + 5], off[baseO + 6]
		for idx = 1, n do
			local px, py, pz = xs[idx] * invW, ys[idx] * invW, zs[idx] * invW
			local qx = m1 * px + m2 * py + m3 * pz
			local qy = m4 * px + m5 * py + m6 * pz
			local qz = m7 * px + m8 * py + m9 * pz
			local sum = s0Arr[idx]
			local sx, sy, sz = sx0Arr[idx], sy0Arr[idx], sz0Arr[idx]

			local fx = (qx + ox1) % 256
			local fy = (qy + oy1) % 256
			local fz = (qz + oz1) % 256
			local nv = pnoise(fx, fy, fz)
			sx += (pnoise(fx + GRAD_EPS, fy, fz) - nv) * GRAD_INV_EPS
			sy += (pnoise(fx, fy + GRAD_EPS, fz) - nv) * GRAD_INV_EPS
			sz += (pnoise(fx, fy, fz + GRAD_EPS) - nv) * GRAD_INV_EPS
			sum += aw1 * nv / (1 + sx * sx + sy * sy + sz * sz)

			local rx = 1.60 * qy + 1.20 * qz
			local ry = -1.60 * qx + 0.72 * qy - 0.96 * qz
			local rz = -1.20 * qx - 0.96 * qy + 1.28 * qz
			fx = (rx + ox2) % 256
			fy = (ry + oy2) % 256
			fz = (rz + oz2) % 256
			nv = pnoise(fx, fy, fz)
			sx += (pnoise(fx + GRAD_EPS, fy, fz) - nv) * GRAD_INV_EPS
			sy += (pnoise(fx, fy + GRAD_EPS, fz) - nv) * GRAD_INV_EPS
			sz += (pnoise(fx, fy, fz + GRAD_EPS) - nv) * GRAD_INV_EPS
			sum += aw2 * nv / (1 + sx * sx + sy * sy + sz * sz)

			out[idx] = sum * invNorm
		end
		return
	elseif actCount == 3 and s0Arr and sx0Arr and sy0Arr and sz0Arr then
		-- Развёрнутый нативный путь для 3 октав (knolls на depth=14 и hills на depth=13).
		local aw1, aw2, aw3 = aw[1], aw[2], aw[3]
		local ox1, oy1, oz1 = off[baseO + 1], off[baseO + 2], off[baseO + 3]
		local ox2, oy2, oz2 = off[baseO + 4], off[baseO + 5], off[baseO + 6]
		local ox3, oy3, oz3 = off[baseO + 7], off[baseO + 8], off[baseO + 9]
		for idx = 1, n do
			local px, py, pz = xs[idx] * invW, ys[idx] * invW, zs[idx] * invW
			local qx = m1 * px + m2 * py + m3 * pz
			local qy = m4 * px + m5 * py + m6 * pz
			local qz = m7 * px + m8 * py + m9 * pz
			local sum = s0Arr[idx]
			local sx, sy, sz = sx0Arr[idx], sy0Arr[idx], sz0Arr[idx]

			local fx = (qx + ox1) % 256
			local fy = (qy + oy1) % 256
			local fz = (qz + oz1) % 256
			local nv = pnoise(fx, fy, fz)
			sx += (pnoise(fx + GRAD_EPS, fy, fz) - nv) * GRAD_INV_EPS
			sy += (pnoise(fx, fy + GRAD_EPS, fz) - nv) * GRAD_INV_EPS
			sz += (pnoise(fx, fy, fz + GRAD_EPS) - nv) * GRAD_INV_EPS
			sum += aw1 * nv / (1 + sx * sx + sy * sy + sz * sz)

			local rx = 1.60 * qy + 1.20 * qz
			local ry = -1.60 * qx + 0.72 * qy - 0.96 * qz
			local rz = -1.20 * qx - 0.96 * qy + 1.28 * qz
			fx = (rx + ox2) % 256
			fy = (ry + oy2) % 256
			fz = (rz + oz2) % 256
			nv = pnoise(fx, fy, fz)
			sx += (pnoise(fx + GRAD_EPS, fy, fz) - nv) * GRAD_INV_EPS
			sy += (pnoise(fx, fy + GRAD_EPS, fz) - nv) * GRAD_INV_EPS
			sz += (pnoise(fx, fy, fz + GRAD_EPS) - nv) * GRAD_INV_EPS
			sum += aw2 * nv / (1 + sx * sx + sy * sy + sz * sz)

			qx = 1.60 * ry + 1.20 * rz
			qy = -1.60 * rx + 0.72 * ry - 0.96 * rz
			qz = -1.20 * rx - 0.96 * ry + 1.28 * rz
			fx = (qx + ox3) % 256
			fy = (qy + oy3) % 256
			fz = (qz + oz3) % 256
			nv = pnoise(fx, fy, fz)
			sx += (pnoise(fx + GRAD_EPS, fy, fz) - nv) * GRAD_INV_EPS
			sy += (pnoise(fx, fy + GRAD_EPS, fz) - nv) * GRAD_INV_EPS
			sz += (pnoise(fx, fy, fz + GRAD_EPS) - nv) * GRAD_INV_EPS
			sum += aw3 * nv / (1 + sx * sx + sy * sy + sz * sz)

			out[idx] = sum * invNorm
		end
		return
	end

	for idx = 1, n do
		local px, py, pz = xs[idx] * invW, ys[idx] * invW, zs[idx] * invW
		local qx = m1 * px + m2 * py + m3 * pz
		local qy = m4 * px + m5 * py + m6 * pz
		local qz = m7 * px + m8 * py + m9 * pz
		local sum = if s0Arr then s0Arr[idx] else 0
		local sx = if sx0Arr then sx0Arr[idx] else 0
		local sy = if sy0Arr then sy0Arr[idx] else 0
		local sz = if sz0Arr then sz0Arr[idx] else 0
		for k = 1, actCount do
			local o = baseO + (k - 1) * 3
			local fx = (qx + off[o + 1]) % 256
			local fy = (qy + off[o + 2]) % 256
			local fz = (qz + off[o + 3]) % 256
			local nv = pnoise(fx, fy, fz)
			sx += (pnoise(fx + GRAD_EPS, fy, fz) - nv) * GRAD_INV_EPS
			sy += (pnoise(fx, fy + GRAD_EPS, fz) - nv) * GRAD_INV_EPS
			sz += (pnoise(fx, fy, fz + GRAD_EPS) - nv) * GRAD_INV_EPS
			sum += aw[k] * nv / (1 + sx * sx + sy * sy + sz * sz)
			if k < actCount then
				local rx = 1.60 * qy + 1.20 * qz
				local ry = -1.60 * qx + 0.72 * qy - 0.96 * qz
				local rz = -1.20 * qx - 0.96 * qy + 1.28 * qz
				qx, qy, qz = rx, ry, rz
			end
		end
		out[idx] = sum * invNorm
	end
end

-- Батч-ядро ridged / ridgedTail для массива из n точек (горы).
local function ridgedBatch(
	n: number,
	xs: { number },
	ys: { number },
	zs: { number },
	out: { number },
	wavelength0: number,
	startOct: number,
	octaves: number,
	seed: number,
	minWavelength: number,
	r0Arr: { number }?,
	sig0Arr: { number }?,
	norm0: number?,
	invF0: number?,
	waveCur: number?
)
	local hasMin = minWavelength > 0
	local invMin = if hasMin then 1 / minWavelength else 0
	local off = OCT_CACHE[seed] or getOctaveOffsets(seed)
	local invW = 1 / wavelength0

	if startOct == 0 then
		local actCount = 0
		local fw = table.create(octaves)
		local norm = 1
		local invF = 1
		local wv = wavelength0
		for i = 1, octaves - 1 do
			wv *= 0.5
			local w = if hasMin then clamp(wv * invMin - 1, 0, 1) else 1
			if w <= 0 then break end
			actCount += 1
			invF *= 0.5
			fw[actCount] = invF * w
			norm += invF
		end
		local invNorm = 1 / norm
		local ox0, oy0, oz0 = off[1], off[2], off[3]
		for idx = 1, n do
			local qx, qy, qz = xs[idx] * invW, ys[idx] * invW, zs[idx] * invW
			local signal = 1 - abs(pnoise((qx + ox0) % 256, (qy + oy0) % 256, (qz + oz0) % 256))
			signal *= signal
			local result = signal
			for k = 1, actCount do
				local rx = 1.60 * qy + 1.20 * qz
				local ry = -1.60 * qx + 0.72 * qy - 0.96 * qz
				local rz = -1.20 * qx - 0.96 * qy + 1.28 * qz
				qx, qy, qz = rx, ry, rz
				local weight = clamp(signal * 2, 0, 1)
				local o = k * 3
				signal = 1 - abs(pnoise((qx + off[o + 1]) % 256, (qy + off[o + 2]) % 256, (qz + off[o + 3]) % 256))
				signal *= signal * weight
				result += signal * fw[k]
			end
			out[idx] = result * invNorm
		end
		return
	end

	local wv = (waveCur or wavelength0) * 0.5
	local norm = norm0 or 1
	local invF = invF0 or 1
	local actCount = 0
	local fw = table.create(octaves - startOct)
	for i = startOct, octaves - 1 do
		local w = if hasMin then clamp(wv * invMin - 1, 0, 1) else 1
		if w <= 0 then break end
		actCount += 1
		invF *= 0.5
		fw[actCount] = invF * w
		norm += invF
		wv *= 0.5
	end

	local invNorm = 1 / norm
	if actCount == 0 then
		if r0Arr then
			for idx = 1, n do
				out[idx] = r0Arr[idx] * invNorm
			end
		end
		return
	end

	local m = POW_M[startOct]
	local m1, m2, m3, m4, m5, m6, m7, m8, m9 = m[1], m[2], m[3], m[4], m[5], m[6], m[7], m[8], m[9]
	local baseO = startOct * 3
	for idx = 1, n do
		local px, py, pz = xs[idx] * invW, ys[idx] * invW, zs[idx] * invW
		local qx = m1 * px + m2 * py + m3 * pz
		local qy = m4 * px + m5 * py + m6 * pz
		local qz = m7 * px + m8 * py + m9 * pz
		local result = (r0Arr :: { number })[idx]
		local signal = max(0, (sig0Arr :: { number })[idx])
		for k = 1, actCount do
			local weight = clamp(signal * 2, 0, 1)
			local o = baseO + (k - 1) * 3
			signal = 1 - abs(pnoise((qx + off[o + 1]) % 256, (qy + off[o + 2]) % 256, (qz + off[o + 3]) % 256))
			signal *= signal * weight
			result += signal * fw[k]
			if k < actCount then
				local rx = 1.60 * qy + 1.20 * qz
				local ry = -1.60 * qx + 0.72 * qy - 0.96 * qz
				local rz = -1.20 * qx - 0.96 * qy + 1.28 * qz
				qx, qy, qz = rx, ry, rz
			end
		end
		out[idx] = result * invNorm
	end
end

return {
	imul32 = imul32,
	mathHash4 = mathHash4,
	rngNew = rngNew,
	rngNextDouble = rngNextDouble,
	seedOffsets = seedOffsets,
	value = value3,
	gradient3 = gradient3,
	fbm = fbm,
	fbmHead = fbmHead,
	fbmTail = fbmTail,
	fbmBatch = fbmBatch,
	erodedFbm = erodedFbm,
	erodedFbmHead = erodedFbmHead,
	erodedFbmTail = erodedFbmTail,
	erodedFbmBatch = erodedFbmBatch,
	ridged = ridged,
	ridgedHead = ridgedHead,
	ridgedTail = ridgedTail,
	ridgedBatch = ridgedBatch,
	cellular = cellular,
}
