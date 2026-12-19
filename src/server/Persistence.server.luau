-- Сохранение игрока между заходами: инвентарь, флаг с прожитыми днями, вся база (детали, провода,
-- сундуки, генераторы, заряд батарей), где стоит корабль и в каком он мире (server/Worlds).
-- Один ключ на игрока ("player_<UserId>").
--
-- База живёт в своём мире. Сервер мира при запуске ставит базы всех жителей; пока хозяина нет,
-- база видна, но неуязвима: ночью на неё не нападают, сундуки и провода закрыты, сеть стоит.
-- Публичный сервер — только вход: отправляет игрока в его мир.
--
-- Пока игрок здесь, его данными владеет этот сервер: при загрузке пишем в ключ замок (JobId и
-- время), автосохранение его продлевает, выход снимает. Чужой свежий замок — данные ещё пишет
-- прежний сервер: ждём, потом просим зайти заново. Не загрузились — тоже выкидываем: игра с пустым
-- профилем затёрла бы настоящий при первом же сохранении.
--
-- В Studio не сохраняем: всё работает как раньше, база живёт до остановки.

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TeleportService = game:GetService("TeleportService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local DayCycle = require(Shared:WaitForChild("DayCycle"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local BaseStore = require(script.Parent.BaseStore)
local InventoryStore = require(script.Parent.InventoryStore)
local TerritoryStore = require(script.Parent.TerritoryStore)
local Worlds = require(script.Parent.Worlds)

local VERSION = 1
local AUTOSAVE = 60
-- Замок без продления дольше этого — сервер упал, не сняв его.
local LOCK_STALE = AUTOSAVE * 2 + 30
-- Сколько раз ждать чужой замок (через LOCK_WAIT секунд), прежде чем выкинуть.
local LOCK_TRIES, LOCK_WAIT = 6, 4
local ATTEMPTS = 5
local MOVE_INTERVAL = 3

local jobId = game.JobId
local store: DataStore? = if RunService:IsStudio() then nil else DataStoreService:GetDataStore("CosmosPlayers_v1")
local joinWorld = Remotes.get("JoinServer")

-- Загружены и сохраняются: только у них есть право писать в ключ.
local loaded: { [Player]: boolean } = {}
-- Идёт ли запись по UserId: повторный заход на этот же сервер ждёт её конца.
local writing: { [number]: number } = {}
local busy: { [number]: boolean } = {}
-- Чья база уже стоит на этом сервере (жители ставятся при запуске).
local present: { [number]: boolean } = {}
local lastMove: { [Player]: number } = {}

local function key(userId: number): string
	return "player_" .. userId
end

local function retry<T>(what: string, operation: () -> T): (boolean, T?)
	local delay = 1
	for attempt = 1, ATTEMPTS do
		local ok, result = pcall(operation)
		if ok then
			return true, result
		end
		warn(`[Persistence] {what}: попытка {attempt}/{ATTEMPTS} не удалась: {result}`)
		if attempt < ATTEMPTS then
			task.wait(delay)
			delay = math.min(delay * 2, 16)
		end
	end
	return false, nil
end

-- Всё, что сохраняем о игроке, в виде JSON. Вызывать, пока инвентарь и база ещё на сервере.
local function snapshot(player: Player): { [string]: any }
	local data: { [string]: any } = { version = VERSION, world = Worlds.id, inventory = InventoryStore.export(player) }
	local flag = TerritoryStore.get(player)
	if flag then
		data.flag = { x = flag.x, y = flag.y, z = flag.z, age = math.max(0, DayCycle.clock() - (flag.placedAt or DayCycle.clock())) }
	end
	if BaseStore.export then
		data.base = BaseStore.export(player.UserId)
	end
	local ship = player:GetAttribute("ShipPark")
	if typeof(ship) == "CFrame" then
		data.ship = { ship:GetComponents() }
	end
	return data
end

local function migrate(data: { [string]: any }): { [string]: any }
	data.version = data.version or VERSION
	-- Здесь будут шаги со старых версий: while data.version < VERSION do ... end
	return data
end

-- Взять замок и прочитать данные. Возвращает (true, data | nil) — nil у новичка; (false, причина) — не вышло.
local function claim(userId: number): (boolean, any)
	for _ = 1, LOCK_TRIES do
		local held, result = false, nil
		local ok = retry("загрузка " .. userId, function()
			held, result = false, nil
			local players = store :: DataStore
			players:UpdateAsync(key(userId), function(old)
				local lock = old and old.lock
				if lock and lock.job ~= jobId and os.time() - (lock.time or 0) < LOCK_STALE then
					held = true
					return nil
				end
				local data = if old then migrate(old) else { version = VERSION, fresh = true }
				data.lock = { job = jobId, time = os.time() }
				result = data
				return data
			end)
		end)
		if not ok then
			return false, "Не удалось загрузить сохранение. Зайди ещё раз через минуту."
		end
		if not held then
			return true, if result and not result.fresh then result else nil
		end
		task.wait(LOCK_WAIT)
	end
	return false, "Твоя база ещё сохраняется на другом сервере. Зайди ещё раз через минуту."
end

-- Записать данные. release снимает замок (выход, закрытие сервера). Записи одного игрока идут
-- по очереди; keep проверяется уже в очереди — автосохранение после выхода ничего не пишет,
-- иначе старый снимок лёг бы поверх сохранения при выходе и снова занял бы ключ.
local function write(userId: number, data: { [string]: any }, release: boolean, keep: (() -> boolean)?): boolean
	if not store then
		return true
	end
	writing[userId] = (writing[userId] or 0) + 1
	while busy[userId] do
		task.wait(0.2)
	end
	local ok = true
	if not keep or keep() then
		busy[userId] = true
		data.lock = if release then nil else { job = jobId, time = os.time() }
		ok = retry("сохранение " .. userId, function()
			local players = store :: DataStore
			players:UpdateAsync(key(userId), function(old)
				-- Ключ уже у другого сервера: наш снимок устарел, не затираем.
				local lock = old and old.lock
				if lock and lock.job ~= jobId and os.time() - (lock.time or 0) < LOCK_STALE then
					return nil
				end
				return data
			end)
		end)
		busy[userId] = nil
	end
	writing[userId] -= 1
	if writing[userId] <= 0 then
		writing[userId] = nil
	end
	return ok
end

-- Флаг и база из сохранения. Флаг хранит прожитое (age), дни продолжают счёт с него.
local function placeBase(userId: number, data: { [string]: any })
	local saved = data.flag
	if not saved or type(saved.x) ~= "number" then
		return
	end
	local player = Players:GetPlayerByUserId(userId)
	TerritoryStore.restore(userId, {
		owner = userId, squad = player and player:GetAttribute("Squad"),
		x = saved.x, y = saved.y, z = saved.z,
		placedAt = DayCycle.clock() - (saved.age or 0),
	})
	if BaseStore.import and type(data.base) == "table" then
		BaseStore.import(userId, data.base)
	end
	present[userId] = true
end

local function restore(player: Player, data: { [string]: any }?)
	InventoryStore.init(player, data and data.inventory)
	if data and present[player.UserId] then
		-- База уже стоит с запуска мира и с тех пор не менялась: только продолжить счёт дней.
		local flag = TerritoryStore.get(player)
		if flag and data.flag then
			flag.placedAt = DayCycle.clock() - (data.flag.age or 0)
			flag.squad = player:GetAttribute("Squad")
			TerritoryStore.restore(player.UserId, flag)
		end
	elseif data then
		placeBase(player.UserId, data)
	end
	if data and not TerritoryStore.get(player) and InventoryStore.count(player, "Flag") == 0 then
		-- Флага нет ни на планете, ни в рюкзаке: без него не построиться.
		InventoryStore.give(player, "Flag", 1)
	end
	local ship = data and data.ship
	if type(ship) == "table" and #ship == 12 then
		player:SetAttribute("ShipPark", CFrame.new(table.unpack(ship)))
	end
end

-- Отправить в мир. Не вышло — выкинуть с просьбой зайти снова.
local function send(player: Player, world: Worlds.World?)
	if player.Parent ~= Players then
		return
	end
	if not world then
		player:Kick("Не удалось найти мир для тебя. Зайди ещё раз через минуту.")
		return
	end
	player:SetAttribute("Routing", world.id)
	for _ = 1, 3 do
		local ok, err = Worlds.send({ player }, world)
		if ok then
			return
		end
		warn("[Persistence] переход в мир не удался:", err)
		task.wait(3)
		if player.Parent ~= Players then
			return
		end
	end
	player:Kick("Не удалось перенести в мир. Зайди ещё раз.")
end

-- Вход: свой мир, мир друга, за которым зашёл (если своего нет), или любой со свободным местом.
local function route(player: Player)
	player:SetAttribute("Routing", 0)
	local ok, data = retry("мир игрока " .. player.UserId, function()
		return (store :: DataStore):GetAsync(key(player.UserId))
	end)
	if not ok then
		player:Kick("Не удалось загрузить сохранение. Зайди ещё раз через минуту.")
		return
	end
	local world = data and data.world and Worlds.get(data.world)
	if not world and player.FollowUserId ~= 0 then
		local _, friend = retry("мир друга", function()
			return (store :: DataStore):GetAsync(key(player.FollowUserId))
		end)
		if friend and friend.world and Worlds.join(friend.world, player.UserId) then
			world = Worlds.get(friend.world)
		end
	end
	world = world or Worlds.assign(player.UserId)
	if world and not (data and data.world == world.id) then
		local id = world.id
		retry("запись мира " .. player.UserId, function()
			local players = store :: DataStore
			players:UpdateAsync(key(player.UserId), function(old)
				old = old or { version = VERSION }
				old.world = id
				return old
			end)
		end)
	end
	send(player, world)
end

local ready = false

local function onPlayer(player: Player)
	if not store then
		restore(player, nil)
		player:SetAttribute("SaveLoaded", true)
		return
	end
	-- Сервер мира сначала узнаёт свой номер и ставит базы жителей.
	while game.PrivateServerId ~= "" and not ready do
		task.wait(0.2)
	end
	if not Worlds.id then
		if game.PrivateServerId ~= "" then
			-- Номер мира не прочитался: отправлять дальше нельзя, вернуло бы сюда же.
			player:Kick("Мир не загрузился. Зайди ещё раз через минуту.")
		else
			route(player)
		end
		return
	end
	-- Вышел и сразу зашёл на этот же сервер: дождаться, пока допишется выход.
	local started = os.clock()
	while writing[player.UserId] and os.clock() - started < 30 do
		task.wait(0.5)
	end
	local ok, data = claim(player.UserId)
	if player.Parent ~= Players then
		-- Ушёл, пока грузились: отдать замок, ничего не меняя.
		if ok then
			write(player.UserId, data or { version = VERSION }, true)
		end
		return
	end
	if not ok then
		player:Kick(data)
		return
	end
	local home = data and data.world
	if home ~= Worlds.id and not (home == nil and Worlds.join(Worlds.id, player.UserId)) then
		-- Чужой мир или здесь нет мест: отдать замок и отправить домой (или в мир с местом).
		write(player.UserId, data or { version = VERSION }, true)
		if home then
			send(player, Worlds.get(home))
		else
			route(player)
		end
		return
	end
	restore(player, data)
	loaded[player] = true
	player:SetAttribute("SaveLoaded", true)
	player:SetAttribute("World", Worlds.id)
	-- Автосохранение со сдвигом по UserId, чтобы игроки не писали в одну секунду.
	task.delay(player.UserId % AUTOSAVE + 5, function()
		local function still()
			return loaded[player] == true
		end
		while loaded[player] do
			write(player.UserId, snapshot(player), false, still)
			task.wait(AUTOSAVE)
		end
	end)
end

-- Сервер мира: поставить базы всех жителей, кто не зашёл вместе с запуском.
task.spawn(function()
	Worlds.start()
	if store and Worlds.id then
		for _, userId in Worlds.residents(Worlds.id) or {} do
			if Players:GetPlayerByUserId(userId) then
				continue
			end
			local ok, data = retry("база жителя " .. userId, function()
				return (store :: DataStore):GetAsync(key(userId))
			end)
			if ok and data and data.world == Worlds.id and not Players:GetPlayerByUserId(userId) then
				placeBase(userId, data)
			end
		end
	end
	ready = true
end)

Players.PlayerAdded:Connect(onPlayer)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayer, player)
end

Players.PlayerRemoving:Connect(function(player)
	lastMove[player] = nil
	if not loaded[player] then
		InventoryStore.remove(player)
		return
	end
	loaded[player] = nil
	local data = snapshot(player)
	InventoryStore.remove(player)
	-- База и флаг остаются в мире; без хозяина они неуязвимы.
	write(player.UserId, data, true)
end)

-- Переселиться в другой мир можно только без базы: флаг в рюкзаке, построек нет.
joinWorld.OnServerEvent:Connect(function(player: Player, id: unknown)
	if not loaded[player] or typeof(id) ~= "number" or id % 1 ~= 0 or id == Worlds.id then
		return
	end
	local now = os.clock()
	if now - (lastMove[player] or -math.huge) < MOVE_INTERVAL then
		joinWorld:FireClient(player, id, "Подожди пару секунд и повтори попытку.")
		return
	end
	lastMove[player] = now
	if TerritoryStore.get(player) or (BaseStore.export and #BaseStore.export(player.UserId).pieces > 0) then
		joinWorld:FireClient(player, id, "Переселиться можно без базы: разбери постройки и подними флаг.")
		return
	end
	local world = Worlds.get(id)
	if not world or not Worlds.join(id, player.UserId) then
		joinWorld:FireClient(player, id, "В этом мире нет мест.")
		return
	end
	if not loaded[player] then
		return
	end
	Worlds.leave(Worlds.id :: number, player.UserId)
	loaded[player] = nil
	local data = snapshot(player)
	data.world = id
	write(player.UserId, data, true)
	send(player, world)
end)

-- Переход сорвался уже после отправки: данные отданы, играть здесь нельзя.
TeleportService.TeleportInitFailed:Connect(function(player)
	if player:GetAttribute("Routing") and not loaded[player] then
		player:Kick("Не удалось перенести в мир. Зайди ещё раз.")
	end
end)

game:BindToClose(function()
	if not store then
		return
	end
	-- Кто ещё не ушёл: сохранить всех сразу. Потом дождаться и тех, кто уходил в эти секунды.
	for player in loaded do
		loaded[player] = nil
		local data = snapshot(player)
		task.spawn(write, player.UserId, data, true)
	end
	local started = os.clock()
	while next(writing) and os.clock() - started < 25 do
		task.wait(0.2)
	end
end)
