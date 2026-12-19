-- Постоянные миры. Мир — приватный (reserved) сервер со своим кодом доступа: база остаётся в мире,
-- где её построили, и видна другим, даже когда хозяина нет. Сервер выключается, когда из него все
-- ушли; при следующем заходе тот же код поднимает его заново, и server/Persistence ставит базы жителей.
--
-- Публичный сервер — только вход: отправляет игрока в его мир, а новичка — туда, где есть место
-- (или в мир друга, за которым он зашёл). Мест не осталось — создаётся новый мир.
--
-- DataStore "CosmosWorlds_v1": "list" — { next, worlds = { { id, code, psid, count } } }, count — сколько
-- баз (жителей); "world_<id>" — { residents = { UserId } }. MemoryStore "Worlds" — кто сейчас онлайн.

local DataStoreService = game:GetService("DataStoreService")
local MemoryStoreService = game:GetService("MemoryStoreService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TeleportService = game:GetService("TeleportService")

export type World = { id: number, code: string, psid: string, count: number }

local ATTEMPTS = 5
-- Онлайн мира: запись живёт TTL секунд, сервер обновляет её раз в PUBLISH.
local PUBLISH, TTL = 30, 90
local LIST_CACHE = 15

local Worlds = {}
-- Жителей в мире не больше, чем мест на сервере: зайти должны все сразу.
Worlds.MAX_BASES = Players.MaxPlayers
-- Номер мира этого сервера; nil — вход (публичный сервер) или Studio.
Worlds.id = nil :: number?
-- Публичный сервер в опубликованной игре: здесь не играют, отсюда отправляют в мир.
Worlds.isEntry = not RunService:IsStudio() and game.PrivateServerId == ""

local store = if RunService:IsStudio() then nil else DataStoreService:GetDataStore("CosmosWorlds_v1")
local online = if RunService:IsStudio() then nil else MemoryStoreService:GetSortedMap("Worlds")

local function ds(): DataStore
	return store :: DataStore
end

local function map(): MemoryStoreSortedMap
	return online :: MemoryStoreSortedMap
end

local function retry<T>(what: string, operation: () -> T): (boolean, T?)
	local delay = 1
	for attempt = 1, ATTEMPTS do
		local ok, result = pcall(operation)
		if ok then
			return true, result
		end
		warn(`[Worlds] {what}: попытка {attempt}/{ATTEMPTS}: {result}`)
		if attempt < ATTEMPTS then
			task.wait(delay)
			delay = math.min(delay * 2, 16)
		end
	end
	return false, nil
end

local cached, cachedAt = nil, -math.huge

local function readList(): { worlds: { World }, next: number }?
	if not store then
		return nil
	end
	local ok, list = retry("список миров", function()
		return ds():GetAsync("list")
	end)
	if ok then
		cached, cachedAt = list or { next = 1, worlds = {} }, os.clock()
		return cached
	end
	return nil
end

function Worlds.get(id: number): World?
	local list = readList()
	for _, world in if list then list.worlds else {} do
		if world.id == id then
			return world
		end
	end
	return nil
end

-- Кто живёт в мире (их базы ставятся при запуске сервера).
function Worlds.residents(id: number): { number }?
	if not store then
		return {}
	end
	local ok, value = retry("жители мира " .. id, function()
		return ds():GetAsync("world_" .. id)
	end)
	if not ok then
		return nil
	end
	return if value and type(value.residents) == "table" then value.residents else {}
end

-- Записать игрока жителем мира id, если там есть место. true — записан (или уже был).
function Worlds.join(id: number, userId: number): boolean
	if not store then
		return false
	end
	local added = false
	local ok = retry("вход в мир " .. id, function()
		added = false
		ds():UpdateAsync("list", function(list)
			added = false
			for _, world in if list then list.worlds else {} do
				if world.id == id and world.count < Worlds.MAX_BASES then
					world.count += 1
					added = true
					return list
				end
			end
			return nil
		end)
	end)
	if not ok or not added then
		return false
	end
	retry("жители мира " .. id, function()
		ds():UpdateAsync("world_" .. id, function(value)
			value = value or { residents = {} }
			if not table.find(value.residents, userId) then
				table.insert(value.residents, userId)
			end
			return value
		end)
	end)
	return true
end

-- Выписать из мира (переселение без базы).
function Worlds.leave(id: number, userId: number)
	if not store then
		return
	end
	local removed = false
	retry("выход из мира " .. id, function()
		ds():UpdateAsync("world_" .. id, function(value)
			local at = value and table.find(value.residents, userId)
			if not at then
				return nil
			end
			table.remove(value.residents, at)
			removed = true
			return value
		end)
	end)
	if removed then
		retry("список миров", function()
			ds():UpdateAsync("list", function(list)
				for _, world in if list then list.worlds else {} do
					if world.id == id then
						world.count = math.max(0, world.count - 1)
						return list
					end
				end
				return nil
			end)
		end)
	end
end

-- Мир с местом для новичка; если все полны — новый. nil — хранилище недоступно.
function Worlds.assign(userId: number): World?
	local list = readList()
	if not list then
		return nil
	end
	-- Сначала самые населённые с местом: живые миры интереснее пустых.
	local open = {}
	for _, world in list.worlds do
		if world.count < Worlds.MAX_BASES then
			table.insert(open, world)
		end
	end
	table.sort(open, function(a, b) return a.count > b.count end)
	for _, world in open do
		if Worlds.join(world.id, userId) then
			return world
		end
	end
	local ok, code, psid = pcall(function()
		return TeleportService:ReserveServer(game.PlaceId)
	end)
	if not ok then
		warn("[Worlds] не удалось создать мир:", code)
		return nil
	end
	local made: World? = nil
	retry("новый мир", function()
		ds():UpdateAsync("list", function(value)
			value = value or { next = 1, worlds = {} }
			made = { id = value.next, code = code, psid = psid, count = 0 }
			value.next += 1
			table.insert(value.worlds, made)
			return value
		end)
	end)
	if made and Worlds.join(made.id, userId) then
		made.count += 1
		return made
	end
	return nil
end

-- Отправить игроков в мир. Ошибка — false и причина.
function Worlds.send(players: { Player }, world: World): (boolean, string?)
	local options = Instance.new("TeleportOptions")
	options.ReservedServerAccessCode = world.code
	options:SetTeleportData({ world = world.id })
	local ok, err = pcall(function()
		TeleportService:TeleportAsync(game.PlaceId, players, options)
	end)
	return ok, if ok then nil else tostring(err)
end

-- Для меню: все миры с числом баз и игроков онлайн.
function Worlds.overview(): { { id: number, bases: number, players: number } }?
	local list = if os.clock() - cachedAt < LIST_CACHE then cached else readList()
	if not list then
		return nil
	end
	local counts = {}
	if online then
		pcall(function()
			for _, item in map():GetRangeAsync(Enum.SortDirection.Ascending, 200) do
				counts[item.key] = tonumber(item.value) or 0
			end
		end)
	end
	local result = {}
	for _, world in list.worlds do
		table.insert(result, { id = world.id, bases = world.count, players = counts["w" .. world.id] or 0 })
	end
	if Worlds.id and not counts["w" .. Worlds.id] then
		for _, row in result do
			if row.id == Worlds.id then row.players = #Players:GetPlayers() end
		end
	end
	return result
end

-- Сервер мира: узнать свой номер по PrivateServerId и начать сообщать онлайн.
function Worlds.start()
	if not store or game.PrivateServerId == "" then
		return
	end
	local list = readList()
	for _, world in if list then list.worlds else {} do
		if world.psid == game.PrivateServerId then
			Worlds.id = world.id
		end
	end
	if not Worlds.id then
		warn("[Worlds] приватный сервер не найден в списке миров")
		return
	end
	local function publish()
		pcall(function()
			map():SetAsync("w" .. Worlds.id, #Players:GetPlayers(), TTL)
		end)
	end
	Players.PlayerAdded:Connect(publish)
	Players.PlayerRemoving:Connect(function()
		task.defer(publish)
	end)
	task.spawn(function()
		while true do
			publish()
			task.wait(PUBLISH)
		end
	end)
	game:BindToClose(function()
		pcall(function()
			map():RemoveAsync("w" .. Worlds.id)
		end)
	end)
end

return Worlds
