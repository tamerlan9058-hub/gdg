--!native
--!optimize 2
-- Куб в сферу: квадродерево лежит на гранях куба, а точки разносятся на единичную сферу.
-- Перенос CubeSphere.cs из Unity-проекта. Там всё в double3; в Luau числа и так double, а вот
-- Vector3 — float32, поэтому векторы здесь тройками чисел.

local sqrt = math.sqrt

local CubeSphere = {}

CubeSphere.FACE_COUNT = 6

-- По грани: нормаль, первая ось (n.y, n.z, n.x) и вторая — cross(нормаль, первая), как в
-- оригинале. Тройка (первая, вторая, нормаль) правая: от этого зависит обход треугольников
-- в src/client/PlanetView.
local FACES = {}
for face, n in { { 1, 0, 0 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 }, { 0, 0, 1 }, { 0, 0, -1 } } do
	local nx, ny, nz = n[1], n[2], n[3]
	local ax, ay, az = ny, nz, nx
	FACES[face] = { nx, ny, nz, ax, ay, az, ny * az - nz * ay, nz * ax - nx * az, nx * ay - ny * ax }
end

-- Точку на поверхности куба [-1, 1]³ — на единичную сферу. Искажает площади куда меньше, чем
-- простая нормализация («Mapping a Cube to a Sphere», Phil Nowell).
function CubeSphere.map(x: number, y: number, z: number): (number, number, number)
	local x2, y2, z2 = x * x, y * y, z * z
	return x * sqrt(1 - y2 * 0.5 - z2 * 0.5 + y2 * z2 * (1 / 3)),
		y * sqrt(1 - z2 * 0.5 - x2 * 0.5 + z2 * x2 * (1 / 3)),
		z * sqrt(1 - x2 * 0.5 - y2 * 0.5 + x2 * y2 * (1 / 3))
end

-- Единичное направление для координат (u, v) на грани face, обе от -1 до 1.
function CubeSphere.direction(face: number, u: number, v: number): (number, number, number)
	local f = FACES[face]
	local x = f[1] + f[4] * u + f[7] * v
	local y = f[2] + f[5] * u + f[8] * v
	local z = f[3] + f[6] * u + f[9] * v
	local x2, y2, z2 = x * x, y * y, z * z
	return x * sqrt(1 - y2 * 0.5 - z2 * 0.5 + y2 * z2 * (1 / 3)),
		y * sqrt(1 - z2 * 0.5 - x2 * 0.5 + z2 * x2 * (1 / 3)),
		z * sqrt(1 - x2 * 0.5 - y2 * 0.5 + x2 * y2 * (1 / 3))
end

-- Нативное батч-заполнение сетки направлений border×border для одного чанка (1 вызов вместо 225).
function CubeSphere.fillGrid(
	face: number,
	u0: number,
	v0: number,
	step: number,
	border: number,
	outX: { number },
	outY: { number },
	outZ: { number }
)
	local f = FACES[face]
	local f1, f2, f3 = f[1], f[2], f[3]
	local f4, f5, f6 = f[4], f[5], f[6]
	local f7, f8, f9 = f[7], f[8], f[9]
	local idx = 0
	for by = 0, border - 1 do
		local v = v0 + (by - 1) * step
		local vx = f1 + f7 * v
		local vy = f2 + f8 * v
		local vz = f3 + f9 * v
		for bx = 0, border - 1 do
			idx += 1
			local u = u0 + (bx - 1) * step
			local x = vx + f4 * u
			local y = vy + f5 * u
			local z = vz + f6 * u
			local x2, y2, z2 = x * x, y * y, z * z
			outX[idx] = x * sqrt(1 - y2 * 0.5 - z2 * 0.5 + y2 * z2 * (1 / 3))
			outY[idx] = y * sqrt(1 - z2 * 0.5 - x2 * 0.5 + z2 * x2 * (1 / 3))
			outZ[idx] = z * sqrt(1 - x2 * 0.5 - y2 * 0.5 + x2 * y2 * (1 / 3))
		end
	end
end

-- Обратное отображение единичного направления. На выбранной грани
-- 6a² = u²(3-v²), 6b² = v²(3-u²). Меньший корень лежит в пределах грани.
function CubeSphere.faceUV(x: number, y: number, z: number): (number, number, number)
	local ax, ay, az = math.abs(x), math.abs(y), math.abs(z)
	local face = if ax >= ay and ax >= az then (if x > 0 then 1 else 2)
		elseif ay >= az then (if y > 0 then 3 else 4) else (if z > 0 then 5 else 6)
	local f = FACES[face]
	local a = f[4]*x + f[5]*y + f[6]*z
	local b = f[7]*x + f[8]*y + f[9]*z
	local delta = 2*(a*a - b*b)
	local root = sqrt(math.max(0, (3 + delta)^2 - 24*a*a))
	local u = math.sign(a)*sqrt(math.max(0, (3 + delta - root)*.5))
	local v = math.sign(b)*sqrt(math.max(0, (3 - delta - root)*.5))
	return face, u, v
end

return CubeSphere
