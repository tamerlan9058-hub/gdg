-- Список миров для меню (client/GameMenu): сколько в каждом баз и кто сейчас онлайн (server/Worlds).
-- Переселение по кнопке «Переселиться» (JoinServer) обрабатывает server/Persistence: уйти можно
-- только без базы.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Remotes = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Remotes"))
local Worlds = require(script.Parent.Worlds)

local REQUEST_INTERVAL = 2

local serverList = Remotes.get("ServerList")
local requests: { [Player]: { time: number, list: any } } = {}

local function rows()
	local overview = Worlds.overview()
	if not overview then
		-- Studio или хранилище недоступно: только этот сервер.
		return { { id = 0, players = #Players:GetPlayers(), max = Players.MaxPlayers, bases = 0,
			maxBases = Worlds.MAX_BASES, current = true } }
	end
	local list = {}
	for _, world in overview do
		table.insert(list, {
			id = world.id, players = world.players, max = Players.MaxPlayers,
			bases = world.bases, maxBases = Worlds.MAX_BASES, current = world.id == Worlds.id,
		})
	end
	return list
end

serverList.OnServerInvoke = function(player: Player)
	local now = os.clock()
	local request = requests[player]
	if request and now - request.time < REQUEST_INTERVAL then
		return request.list
	end
	request = { time = now, list = nil }
	requests[player] = request
	request.list = rows()
	return request.list
end

Players.PlayerRemoving:Connect(function(player)
	requests[player] = nil
end)
