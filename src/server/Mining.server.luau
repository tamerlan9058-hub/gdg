-- Серверная логика добычи рудных жил: проверка существования жилы по общему детерминированному
-- алгоритму PlanetRocks, защита от повторной добычи, начисление ресурсов и восстановление жил.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PlanetRocks = require(Shared:WaitForChild("PlanetRocks"))
local Remotes = require(Shared:WaitForChild("Remotes"))
-- Добытое — в инвентарь игрока (там же бур, без него не добыть).
local InventoryStore = require(script.Parent.InventoryStore)

local mineRockRemote = Remotes.get("MineRock") :: RemoteEvent
local rockStateRemote = Remotes.get("RockState") :: RemoteEvent
local resourceUpdateRemote = Remotes.get("ResourceUpdate") :: RemoteEvent

local RESPAWN_SECONDS = 90
local MIN_MINE_INTERVAL = 0.65

local depleted: { [string]: boolean } = {}
local lastMineAt: { [Player]: number } = {}

local function getDepletedList(): { string }
	local list = {}
	for key in depleted do
		table.insert(list, key)
	end
	return list
end

local function totals(player: Player)
	local list = {}
	for id in PlanetRocks.RESOURCES do
		list[id] = InventoryStore.count(player, id)
	end
	return list
end

local function setupPlayer(player: Player)
	rockStateRemote:FireClient(player, "sync", getDepletedList())
	resourceUpdateRemote:FireClient(player, totals(player), nil, 0)
end

for _, player in Players:GetPlayers() do
	setupPlayer(player)
end
Players.PlayerAdded:Connect(setupPlayer)

Players.PlayerRemoving:Connect(function(player: Player)
	lastMineAt[player] = nil
end)

mineRockRemote.OnServerEvent:Connect(function(player: Player, ix: any, iy: any, iz: any)
	local step = player:GetAttribute("TutorialStep")
	if step and step ~= "Drill" then return end
	if type(ix) ~= "number" or type(iy) ~= "number" or type(iz) ~= "number" then
		return
	end
	if ix ~= ix or iy ~= iy or iz ~= iz then
		return
	end
	if math.floor(ix) ~= ix or math.floor(iy) ~= iy or math.floor(iz) ~= iz then
		return
	end
	if math.abs(ix) > 20000 or math.abs(iy) > 20000 or math.abs(iz) > 20000 then
		return
	end

	local now = os.clock()
	local prev = lastMineAt[player]
	if prev and (now - prev) < MIN_MINE_INTERVAL then
		return
	end

	local site = PlanetRocks.getOreSite(ix, iy, iz)
	if not site or not site.mineable or not site.resourceType or not site.yield then
		return
	end
	if depleted[site.key] then
		-- Повторно синхронизируем, если клиент не успел получить удаление.
		rockStateRemote:FireClient(player, "depleted", site.key)
		return
	end

	local resType = site.resourceType
	-- Без бура не добыть; в полный инвентарь — тоже (жила остаётся).
	if InventoryStore.count(player, "Drill") == 0 then return end
	if InventoryStore.room(player, resType) < 1 then
		rockStateRemote:FireClient(player, "full", site.key)
		return
	end

	lastMineAt[player] = now
	depleted[site.key] = true

	local amount = InventoryStore.give(player, resType, site.yield)
	player:SetAttribute(resType, InventoryStore.count(player, resType))

	rockStateRemote:FireAllClients("depleted", site.key)
	resourceUpdateRemote:FireClient(player, totals(player), resType, amount)
	if step == "Drill" and amount > 0 then player:SetAttribute("TutorialStep", nil) end

	local key = site.key
	task.delay(RESPAWN_SECONDS, function()
		if depleted[key] then
			depleted[key] = nil
			rockStateRemote:FireAllClients("respawned", key)
		end
	end)
end)
