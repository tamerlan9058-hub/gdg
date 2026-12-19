-- Солнце Roblox по смене дня и ночи (shared/DayCycle). Lighting ставит солнце только через
-- ClockTime и GeographicLatitude, поэтому нужное направление в локальной рамке переводим в них.
-- Формула подобрана по Lighting:GetSunDirection(): солнце = (−sin θ·s, cos θ·s, −c), где
-- θ = (ClockTime − 12)·15°, а s, c — синус и косинус (широта + 66.5°): небо Roblox с наклоном оси 23.5°.
--
-- Когда солнце в рамке под горизонтом (Y < 0), Roblox светит луной — на поверхности это и есть ночь.

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local DayCycle = require(Shared:WaitForChild("DayCycle"))
local PlanetSpec = require(Shared:WaitForChild("PlanetSpec"))

local FloatingOrigin = require(script.Parent.FloatingOrigin)

local deg, acos, atan2 = math.deg, math.acos, math.atan2

-- Новое солнце ставим, только если оно сдвинулось хотя бы на столько (косинус угла): каждая
-- смена пересчитывает тени.
local MIN_TURN = math.cos(math.rad(0.05))

local DayLight = {}

local lastSun = Vector3.zero

-- Поставить солнце для рамки frame и вернуть дневной свет (0..1) и синус высоты солнца в точке eye.
function DayLight.apply(frame: FloatingOrigin.Frame, eye: Vector3, air: number): (number, number)
	local sx, sy, sz = DayCycle.sun()
	local sun = frame:directionToLocal(sx, sy, sz)
	-- У спавна даже в полночь реальная высота луны всего 10°. Приподнимаем
	-- источник ночного света у поверхности, сохраняя азимут. Расписание,
	-- положение дневного солнца и направление света на орбите неизменны.
	if sun.Y < 0 then
		local k = math.clamp(-sun.Y / DayCycle.TWILIGHT, 0, 1)
		sun = Vector3.new(sun.X, sun.Y * (1 + 1.6 * air * k*k*(3-2*k)), sun.Z).Unit
	end
	if sun:Dot(lastSun) < MIN_TURN then
		lastSun = sun
		-- Широта + 66.5° — угол от −Z; часовой угол — поворот вокруг Z от +Y.
		Lighting.GeographicLatitude = deg(acos(math.clamp(-sun.Z, -1, 1))) - 66.5
		Lighting.ClockTime = (12 + deg(atan2(-sun.X, sun.Y)) / 15) % 24
	end
	local x, y, z = frame:toReal(eye)
	local dx, dy, dz = x - PlanetSpec.centerX, y - PlanetSpec.centerY, z - PlanetSpec.centerZ
	local length = math.sqrt(dx * dx + dy * dy + dz * dz)
	local elevation = (dx * sx + dy * sy + dz * sz) / length
	return DayCycle.daylight(elevation), elevation
end

return DayLight
