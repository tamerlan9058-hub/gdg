-- Смена дня и ночи. Солнце — направление в настоящих осях планеты; ось вращения — Y, как у рельефа
-- (полюса на ±Y). Время общее: сервер пишет начало суток в атрибут workspace.DayCycleEpoch
-- (DayClock.server), а клиенты и сервер считают от него по GetServerTimeNow — каждый кадр ничего не
-- пересылается.
--
-- Длительности — на широте спавна: день 20 мин, закат 2, ночь 6, рассвет 2. На сфере сутки равные,
-- поэтому долгий день получается наклоном солнца к югу (склонение, как южным летом; у Марса наклон
-- оси 25°): севернее день короче, южнее — длиннее.

local Workspace = game:GetService("Workspace")

local PlanetSpec = require(script.Parent.PlanetSpec)

local sin, cos, atan2 = math.sin, math.cos, math.atan2
local TWO_PI = 2 * math.pi

local DayCycle = {}

DayCycle.DAY = 20 * 60
DayCycle.DUSK = 2 * 60
DayCycle.NIGHT = 6 * 60
DayCycle.DAWN = 2 * 60
DayCycle.LENGTH = DayCycle.DAY + DayCycle.DUSK + DayCycle.NIGHT + DayCycle.DAWN
-- Местное время на спавне в начале суток (когда запустился сервер), часы.
local START_HOUR = 9

local OMEGA = TWO_PI / DayCycle.LENGTH
local SPAWN_LAT = math.asin(PlanetSpec.spawnY)
local SPAWN_LON = atan2(PlanetSpec.spawnZ, PlanetSpec.spawnX)
-- Солнце над горизонтом — день и по половине заката и рассвета; H0 — часовой угол заката.
local H0 = math.pi * (DayCycle.DAY + (DayCycle.DUSK + DayCycle.DAWN) / 2) / DayCycle.LENGTH
-- cos H0 = −tg φ · tg δ: склонение, при котором на широте спавна день как раз такой.
local DECLINATION = math.atan(-cos(H0) / math.tan(SPAWN_LAT))
-- Сумерки — пока синус высоты солнца в ±TWILIGHT: за половину заката он меняется на столько.
DayCycle.TWILIGHT = cos(SPAWN_LAT) * cos(DECLINATION) * sin(H0) * OMEGA * DayCycle.DUSK / 2
-- Долгота солнца в начале суток: на спавне тогда START_HOUR.
local SUN_LON0 = SPAWN_LON - (START_HOUR - 12) / 24 * TWO_PI

-- Секунды от начала суток сервера.
function DayCycle.clock(): number
	local epoch = Workspace:GetAttribute("DayCycleEpoch")
	return Workspace:GetServerTimeNow() - (if typeof(epoch) == "number" then epoch else 0)
end

local function sunLongitude(t: number): number
	return SUN_LON0 - OMEGA * t
end
-- Долгота солнца (atan2(z, x) в настоящих осях) в момент t.
DayCycle.sunLongitude = sunLongitude
DayCycle.SPAWN_LATITUDE = SPAWN_LAT

-- Направление на солнце в настоящих осях.
function DayCycle.sun(t: number?): (number, number, number)
	local lon = sunLongitude(t or DayCycle.clock())
	local c = cos(DECLINATION)
	return c * cos(lon), sin(DECLINATION), c * sin(lon)
end

-- Синус высоты солнца над горизонтом в точке поверхности с направлением (dx, dy, dz) от центра.
function DayCycle.elevation(dx: number, dy: number, dz: number, t: number?): number
	local sx, sy, sz = DayCycle.sun(t)
	return dx * sx + dy * sy + dz * sz
end

-- Сколько дневного света при такой высоте солнца: 1 — день, 0 — ночь, между — сумерки.
function DayCycle.daylight(elevation: number): number
	local x = math.clamp((elevation + DayCycle.TWILIGHT) / (2 * DayCycle.TWILIGHT), 0, 1)
	return x * x * (3 - 2 * x)
end

-- Местное время, часы 0..24, в точке с направлением (dx, dy, dz).
function DayCycle.hour(dx: number, dy: number, dz: number, t: number?): number
	local angle = (atan2(dz, dx) - sunLongitude(t or DayCycle.clock())) % TWO_PI
	return (12 + angle / TWO_PI * 24) % 24
end

return DayCycle
