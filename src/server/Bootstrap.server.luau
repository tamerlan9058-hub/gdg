-- Сервер пока только ставит площадку спавна. Планету рисует и двигает клиент
-- (src/client/Main.client), сервер о ней не знает.
--
-- Площадка лежит в workspace.World: всё, что там, клиент двигает вместе с миром при сдвиге
-- начала координат. Стоит она над локальным нулём, а клиент начинает с рамкой над точкой спавна
-- (PlanetSpec.spawnX..Z) — у него она там и окажется, на высоте рельефа (src/shared/PlanetRelief).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PlanetRelief = require(Shared:WaitForChild("PlanetRelief"))
local PlanetSpec = require(Shared:WaitForChild("PlanetSpec"))

-- Площадка толстая: земля у клиента — плоские треугольники между точками рельефа и чуть
-- расходится с рельефом в самой точке полюса, а щели под площадкой быть не должно.
local THICKNESS = 4

local world = Instance.new("Folder")
world.Name = "World"

local spawn = Instance.new("SpawnLocation")
spawn.Name = "PlanetSpawn"
spawn.Anchored = true
spawn.Size = Vector3.new(12, THICKNESS, 12)
local spawnHeight = math.max(0, PlanetRelief.height(PlanetSpec.spawnX, PlanetSpec.spawnY, PlanetSpec.spawnZ, 0))
-- Азимут игрока в PlanetDemo, в локальном базисе спавна.
local origin = Vector3.new(0, spawnHeight + 0.05 - THICKNESS / 2, 0)
spawn.CFrame = CFrame.lookAt(origin, origin + Vector3.new(-0.92346, 0, 0.38370))
-- Площадка нужна только чтобы появляться на ней: в пустыне её не видно.
spawn.Transparency = 1
spawn.Neutral = true
spawn.Duration = 0
spawn.Parent = world

world.Parent = Workspace
