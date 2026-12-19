--!optimize 2
-- Нативные PBR-материалы Марса через MaterialVariant из MaterialService (автоматическая GPU трипланарная
-- проекция MaterialPattern.Organic в мировых координатах — без растяжения на вертикальных обрывах,
-- без швов между чанками LOD и без клонирования SurfaceAppearance на каждый кусок).

local MaterialService = game:GetService("MaterialService")

export type BiomeId = "terrain" | "rock" | "snow" | "strata"

local PlanetTextures = {}
PlanetTextures.TERRAIN_TILES_PER_FACE = 65536

local SAND_VARIANT = "MarsDust2"
local ROCK_VARIANT = "MarsCliffRock1"

local function hasVariant(name: string): boolean
	for _, desc in MaterialService:GetDescendants() do
		if desc:IsA("MaterialVariant") and desc.Name == name then
			return true
		end
	end
	return false
end

local hasSandVariant = hasVariant(SAND_VARIANT)
local hasRockVariant = hasVariant(ROCK_VARIANT)

function PlanetTextures.initAsync(onBiomeReady: ((biome: BiomeId) -> ())?)
	if onBiomeReady then
		task.spawn(onBiomeReady, "terrain")
	end
end

function PlanetTextures.isReady(): boolean
	return true
end

function PlanetTextures.chooseBiome(_grassAvg: number, rockAvg: number, _sandAvg: number, snowAvg: number): BiomeId
	if snowAvg >= 0.90 then
		return "snow"
	elseif rockAvg >= 0.88 then
		return "rock"
	end
	return "terrain"
end

function PlanetTextures.withFarOverlay(color: Color3, _biome: BiomeId): Color3
	return color
end

function PlanetTextures.applyTerrain(part: MeshPart, _biome: BiomeId?, _level: any?)
	local sa = part:FindFirstChildOfClass("SurfaceAppearance")
	if sa then
		sa:Destroy()
	end
	if part.Material ~= Enum.Material.Sandstone then
		part.Material = Enum.Material.Sandstone
	end
	if hasSandVariant and part.MaterialVariant ~= SAND_VARIANT then
		part.MaterialVariant = SAND_VARIANT
	end
end

function PlanetTextures.applySpire(part: MeshPart)
	local sa = part:FindFirstChildOfClass("SurfaceAppearance")
	if sa then
		sa:Destroy()
	end
	if part.Material ~= Enum.Material.Sandstone then
		part.Material = Enum.Material.Sandstone
	end
	if hasRockVariant and part.MaterialVariant ~= ROCK_VARIANT then
		part.MaterialVariant = ROCK_VARIANT
	end
end

return PlanetTextures
