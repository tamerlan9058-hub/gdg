-- Сервер пересылает доклады о положении персонажей всем остальным (src/client/CharacterSync).
-- По ним же считаем расход кислорода и расстояние до флага: серверные копии стоят в рамках их
-- владельцев, у каждого своих, и между собой несравнимы. Настоящее место есть только в докладах.
--
-- И выключает столкновения персонажей друг с другом. На настоящее место клиент ставит чужих
-- перед каждым кадром, но штатная пересылка вправе вернуть их туда, где они у владельца, — в
-- чужую рамку. Сталкиваться с ними — значит рисковать наткнуться на невидимку.

local Players = game:GetService("Players")
local PhysicsService = game:GetService("PhysicsService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Remotes = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Remotes"))
local OxygenStore = require(script.Parent.OxygenStore)
local PositionStore = require(script.Parent.PositionStore)

local GROUP = "Characters"
-- Сколько докладов в секунду принимаем от игрока (шлют 20) и сколько подряд сверх того.
local RATE = 30
local BURST = 10
-- Координаты дальше этого — мусор: планета в сотни раз меньше.
local MAX_COORDINATE = 1e8
-- Насколько метка времени доклада может разойтись с часами сервера, секунды.
local MAX_CLOCK_SKEW = 10

local reportPose = Remotes.get("ReportPose")
local poseUpdate = Remotes.get("PoseUpdate")

PhysicsService:RegisterCollisionGroup(GROUP)
PhysicsService:CollisionGroupSetCollidable(GROUP, GROUP, false)

local function joinGroup(instance: Instance)
	if instance:IsA("BasePart") then
		instance.CollisionGroup = GROUP
	end
end

local function onCharacter(character: Model)
	for _, descendant in character:GetDescendants() do
		joinGroup(descendant)
	end
	character.DescendantAdded:Connect(joinGroup)
end

local function onPlayer(player: Player)
	player.CharacterAdded:Connect(onCharacter)
	if player.Character then
		onCharacter(player.Character)
	end
end

Players.PlayerAdded:Connect(onPlayer)
for _, player in Players:GetPlayers() do
	onPlayer(player)
end

-- Ведро на игрока: RATE докладов в секунду, не больше BURST подряд.
local buckets: { [Player]: { tokens: number, last: number } } = {}

local function allow(player: Player): boolean
	local now = os.clock()
	local bucket = buckets[player]
	if not bucket then
		bucket = { tokens = BURST, last = now }
		buckets[player] = bucket
	end
	bucket.tokens = math.min(BURST, bucket.tokens + (now - bucket.last) * RATE)
	bucket.last = now
	if bucket.tokens < 1 then
		return false
	end
	bucket.tokens -= 1
	return true
end

-- Сравнения записаны так, чтобы NaN не прошёл.
local function isCoordinate(value: unknown): boolean
	return typeof(value) == "number" and math.abs(value) < MAX_COORDINATE
end

reportPose.OnServerEvent:Connect(
	function(player: Player, character: unknown, t: unknown, x: unknown, y: unknown, z: unknown, rotation: unknown, piloting: unknown, inStation: unknown)
		if not allow(player) then
			return
		end
		-- Только про своё нынешнее тело: чужим и прежним не распоряжаются.
		if character == nil or character ~= player.Character then
			return
		end
		if typeof(t) ~= "number" or not (math.abs(t - Workspace:GetServerTimeNow()) < MAX_CLOCK_SKEW) then
			return
		end
		if not (isCoordinate(x) and isCoordinate(y) and isCoordinate(z)) then
			return
		end
		if typeof(rotation) ~= "CFrame" or rotation ~= rotation then
			return
		end
		if typeof(piloting) ~= "boolean" or typeof(inStation) ~= "boolean" then
			return
		end
		local pose = PositionStore.report(player, character :: Model, t, x :: number, y :: number, z :: number, piloting, inStation)
		if not pose then
			return
		end
		OxygenStore.report(player, pose)
		-- На правдоподобие место не проверяем: персонажа и так двигает владелец, и Roblox
		-- принимает его физику на веру. Проверка скорости — дело будущей защиты от читов.
		for _, other in Players:GetPlayers() do
			if other ~= player then
				poseUpdate:FireClient(other, player, character, t, x, y, z, rotation.Rotation, piloting, inStation)
			end
		end
	end
)

Players.PlayerRemoving:Connect(function(player)
	buckets[player] = nil
	PositionStore.remove(player)
end)
