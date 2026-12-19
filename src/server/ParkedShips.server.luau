-- Где стоят корабли игроков на планете: каждый клиент сам говорит, где поставил свой (в
-- настоящих координатах, client/ParkedShips), сервер запоминает и пересылает остальным, а новичку
-- отдаёт все сразу. Корабль в полёте или в ангаре станции — nil: в полёте его рисует
-- CharacterSync, а в ангаре каждый видит только свой.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Remotes = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Remotes"))

-- Координаты дальше этого — мусор: планета в сотни раз меньше.
local MAX_COORDINATE = 1e8
-- Не чаще этого, секунды.
local REQUEST_INTERVAL = 0.25

local shipPark = Remotes.get("ShipPark")
local shipParked = Remotes.get("ShipParked")

type Parked = { x: number, y: number, z: number, rotation: CFrame }

local parked: { [Player]: Parked } = {}
local lastRequest: { [Player]: number } = {}

local function isCoordinate(value: unknown): boolean
	return typeof(value) == "number" and math.abs(value) < MAX_COORDINATE
end

shipPark.OnServerEvent:Connect(function(player: Player, x: unknown, y: unknown, z: unknown, rotation: unknown)
	local now = os.clock()
	if now - (lastRequest[player] or 0) < REQUEST_INTERVAL then
		return
	end
	lastRequest[player] = now
	if x == nil then
		parked[player] = nil
		player:SetAttribute("ShipPark", nil)
		shipParked:FireAllClients(player, nil)
		return
	end
	if not (isCoordinate(x) and isCoordinate(y) and isCoordinate(z)) then
		return
	end
	if typeof(rotation) ~= "CFrame" or rotation ~= rotation then
		return
	end
	local entry = { x = x :: number, y = y :: number, z = z :: number, rotation = (rotation :: CFrame).Rotation }
	parked[player] = entry
	-- Последняя стоянка: её сохраняет server/Persistence, по ней клиент ставит корабль при возрождении.
	player:SetAttribute("ShipPark", CFrame.new(entry.x, entry.y, entry.z) * entry.rotation)
	for _, other in Players:GetPlayers() do
		if other ~= player then
			shipParked:FireClient(other, player, entry.x, entry.y, entry.z, entry.rotation)
		end
	end
end)

Players.PlayerAdded:Connect(function(newcomer)
	for owner, entry in parked do
		shipParked:FireClient(newcomer, owner, entry.x, entry.y, entry.z, entry.rotation)
	end
end)

Players.PlayerRemoving:Connect(function(player)
	parked[player] = nil
	lastRequest[player] = nil
	shipParked:FireAllClients(player, nil)
end)
