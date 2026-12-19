-- Деталь живёт до сноса или выхода владельца: тогда базу сохраняет и убирает server/Persistence. Клиенты получают настоящие координаты,
-- а не привязку к мачте: снятие флага не уносит с собой уже построенную базу.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
local Spec = require(Shared:WaitForChild("BuildingSpec"))
local Territory = require(Shared:WaitForChild("TerritorySpec"))
local Power = require(Shared:WaitForChild("PowerSpec"))
local InventoryStore = require(script.Parent.InventoryStore)
local OxygenStore = require(script.Parent.OxygenStore)
local PositionStore = require(script.Parent.PositionStore)
local PowerGrid = require(script.Parent.PowerGrid)
local Raids = require(script.Parent.NightRaids)
local Chests = require(script.Parent.Chests)
local BaseStore = require(script.Parent.BaseStore)
local TerritoryStore = require(script.Parent.TerritoryStore)

local REQUEST_INTERVAL = 0.2
local POSE_TIMEOUT = 1
-- Створка в рост и выше: открываем заранее, чтобы на бегу не упереться в неё.
local DOOR_OPEN, DOOR_CLOSE = 11, 13
-- До генератора, чтобы заложить лёд или улучшить его.
local GENERATOR_REACH = 14
local POWER_STEP = 1

local update = Remotes.get("BuildingsUpdate")
local buildError = Remotes.get("BuildError")
local powerState = Remotes.get("PowerState")
local pieces: { [number]: Spec.Piece } = {}
local doors: { [number]: Spec.Piece } = {}
local wires: { [number]: PowerGrid.Wire } = {}
local lastRequest: { [Player]: number } = {}
local lastId, lastWire = 0, 0

local function onFoot(player: Player): PositionStore.Pose?
	local pose = PositionStore.get(player)
	if not pose or pose.piloting or pose.inStation or os.clock() - pose.receivedAt > POSE_TIMEOUT then
		return nil
	end
	local humanoid = pose.character:FindFirstChildOfClass("Humanoid")
	return if humanoid and humanoid.Health > 0 then pose else nil
end

local function nearby(player: Player, piece: Spec.Piece): boolean
	local pose = onFoot(player)
	-- Два студа на шаг между докладом и щелчком.
	return pose ~= nil and Spec.distanceSquared(piece, pose.x, pose.y, pose.z) <= (Spec.RANGE + 2) ^ 2
end

-- Свои детали и детали команды: провода между ними тянут и союзники.
local function ally(player: Player, owner: number): boolean
	if owner == player.UserId then
		return true
	end
	local other = Players:GetPlayerByUserId(owner)
	local squad = player:GetAttribute("Squad")
	return other ~= nil and squad ~= nil and other:GetAttribute("Squad") == squad
end

-- Атрибуты с количеством ресурсов у игрока.
local function refresh(player: Player, cost: Spec.Cost)
	for _, pair in cost do
		player:SetAttribute(pair[1], InventoryStore.count(player, pair[1]))
	end
end

local function giveBack(owner: number, cost: Spec.Cost)
	local player = Players:GetPlayerByUserId(owner)
	if player then
		InventoryStore.giveAll(player, cost)
		refresh(player, cost)
	end
end

local nextLesson = { Floor = "Window", Window = "Roof", Roof = "Drill" }

local function place(player: Player, kind: string, owner: number, ix: number, iz: number, turn: number, host: number?): string?
	local step = player:GetAttribute("TutorialStep")
	if step then
		if owner ~= player.UserId then return "Строй рядом со своим флагом" end
		if step ~= "Floor" and player:GetAttribute("TutorialCell") ~= Vector2.new(ix, iz) then
			return "Наведи прицел на свой пол"
		end
	end
	local flags = TerritoryStore.all()
	local flag = flags[owner]
	if not flag or not Territory.friendly(flag, player) then
		return "Нужна своя или союзная территория"
	end
	local piece
	if Spec.mounted[kind] then
		local base = host and pieces[host]
		if not base or not ally(player,base.owner) then return "Выбери свою постройку" end
		piece = Spec.mount(kind,base,turn)
		if not piece then return Spec.need[kind] end
	else
		piece = Spec.piece(flag,ix,iz,kind,turn)
	end
	if not nearby(player, piece) then
		return "Подойди ближе"
	end
	if not TerritoryStore.canBuild(player, piece.x, piece.y, piece.z) then
		return "За границей территории"
	end
	if Spec.occupied(piece, pieces) or Spec.blocksFlag(piece, flags) then
		return "Место занято"
	end
	if not Spec.supported(piece, pieces) then
		return if Spec.roofs[kind] then "Крыше нужна стена рядом" else "Поставь на пол"
	end
	-- Плита пола ниже колена: игрок просто окажется на ней.
	for _, other in if kind == "Floor" then {} else Players:GetPlayers() do
		local pose = onFoot(other)
		if pose and Spec.touches(piece, pose.x, pose.y, pose.z, 1, 5) then
			return "Здесь стоит игрок"
		end
	end

	-- От проверки пересечений до записи не уступаем ход другому строителю.
	if not InventoryStore.pay(player, Spec.defs[kind].cost) then
		return "Не хватает ресурсов"
	end
	refresh(player, Spec.defs[kind].cost)
	lastId += 1
	piece.id, piece.owner = lastId, player.UserId
	pieces[lastId] = piece
	-- Переход в том же запросе, что и списание. Повторный клик по
	-- предыдущей детали не потратит материалы следующего шага.
	if step then
		if step == "Floor" then player:SetAttribute("TutorialCell", Vector2.new(ix, iz)) end
		if step == "Roof" then player:SetAttribute("TutorialCell", nil) end
		player:SetAttribute("TutorialStep", nextLesson[step])
	end
	if kind == "Door" then
		doors[lastId] = piece
		piece.open = false
	elseif kind == "Generator" then
		piece.ice, piece.level = 0, 1
	end
	update:FireAllClients("add", piece)
	return nil
end

-- Провода детали уходят вместе с ней, медь возвращается тому, кто их тянул.
local function cutWires(id: number)
	for wireId, cable in wires do
		if cable.a == id or cable.b == id then
			wires[wireId] = nil
			giveBack(cable.owner, Spec.WIRE.cost)
			update:FireAllClients("unwire", wireId)
		end
	end
end

local function drop(id: number)
	Chests.forget(id)
	pieces[id], doors[id] = nil, nil
	PowerGrid.forget(id)
	cutWires(id)
end

local function remove(player: Player, id: number): string?
	local piece = pieces[id]
	if not piece or piece.owner ~= player.UserId then
		return "Можно разобрать только свою постройку"
	end
	if not nearby(player, piece) then
		return "Подойди ближе"
	end
	if piece.kind == "Chest" and not Chests.empty(id) then
		return "Сначала забери всё из сундука"
	end
	-- Своё можно сломать и после снятия флага. В полный рюкзак не выдаём по частям.
	local refund = Spec.refund(piece.kind)
	if not InventoryStore.fits(player, refund) then
		return "Освободи место в рюкзаке"
	end
	-- Лёд из бака генератора тоже возвращается.
	local ice = if piece.kind == "Generator" then piece.ice or 0 else 0
	drop(id)
	InventoryStore.giveAll(player, refund)
	if ice > 0 then
		InventoryStore.give(player, "Ice", ice)
	end
	refresh(player, refund)
	update:FireAllClients("remove", id)
	-- Что держалось на сломанной детали, обрушивается. Ресурсы уходят владельцу, сколько влезет.
	local fallen = Spec.unsupported(pieces)
	if #fallen > 0 then
		for _, other in fallen do
			giveBack(pieces[other].owner, Spec.refund(pieces[other].kind))
			drop(other)
		end
		update:FireAllClients("collapse", fallen)
	end
	return nil
end

local function wire(player: Player, a: number, b: number): string?
	local from, to = pieces[a], pieces[b]
	if not from or not to or a == b or not Spec.wired[from.kind] or not Spec.wired[to.kind] then
		return "Соедини проводом приборы, лампы или крыши"
	end
	if not ally(player, from.owner) or not ally(player, to.owner) then
		return "Это чужая постройка"
	end
	if not nearby(player, from) and not nearby(player, to) then
		return "Подойди ближе"
	end
	if (Spec.socket(from) - Spec.socket(to)).Magnitude > Spec.WIRE.length then
		return "Слишком далеко: провод до " .. Spec.WIRE.length .. " м"
	end
	for _, other in wires do
		if (other.a == a and other.b == b) or (other.a == b and other.b == a) then
			return "Уже соединены"
		end
	end
	if not InventoryStore.pay(player, Spec.WIRE.cost) then
		return "Нужна медь"
	end
	refresh(player, Spec.WIRE.cost)
	lastWire += 1
	local made = { id = lastWire, a = a, b = b, owner = player.UserId }
	wires[lastWire] = made
	update:FireAllClients("wire", made)
	return nil
end

local function unwire(player: Player, id: number): string?
	local cut = wires[id]
	if not cut or not ally(player, cut.owner) then
		return "Это чужой провод"
	end
	if not nearby(player, pieces[cut.a]) and not nearby(player, pieces[cut.b]) then
		return "Подойди ближе"
	end
	wires[id] = nil
	giveBack(cut.owner, Spec.WIRE.cost)
	update:FireAllClients("unwire", id)
	return nil
end

local function generator(player: Player, id: number): (Spec.Piece?, string?)
	local piece = pieces[id]
	if not piece or piece.kind ~= "Generator" then
		return nil, nil
	end
	local pose = onFoot(player)
	if not pose or Spec.distanceSquared(piece, pose.x, pose.y, pose.z) > GENERATOR_REACH ^ 2 then
		return nil, "Подойди ближе"
	end
	if not ally(player, piece.owner) then
		return nil, "Это чужой генератор"
	end
	return piece, nil
end

local function loadIce(player: Player, id: number): string?
	local piece, problem = generator(player, id)
	if not piece then
		return problem
	end
	local ice = piece.ice or 0
	local amount = math.min(Power.ICE_LOAD, Power.ICE_TANK - ice, InventoryStore.count(player, "Ice"))
	if amount <= 0 then
		return if ice >= Power.ICE_TANK then "Бак полон" else "Нужен лёд"
	end
	InventoryStore.take(player, "Ice", amount)
	player:SetAttribute("Ice", InventoryStore.count(player, "Ice"))
	piece.ice = ice + amount
	return nil
end

local function upgrade(player: Player, id: number): string?
	local piece, problem = generator(player, id)
	if not piece then
		return problem
	end
	local level = Power.LEVELS[(piece.level or 1) + 1]
	if not level then
		return "Купол уже максимальный"
	end
	if not InventoryStore.take(player, "Rare", level.upgrade) then
		return "Нужно " .. level.upgrade .. " ксено"
	end
	player:SetAttribute("Rare", InventoryStore.count(player, "Rare"))
	piece.level = (piece.level or 1) + 1
	return nil
end

local function integer(value: unknown, limit: number): boolean
	return typeof(value) == "number" and math.abs(value) <= limit and value % 1 == 0
end

-- Чем делается действие: строят и тянут провод с чертежом, ломают киянкой.
-- Лёд и улучшение генератора — без инструмента.
local TOOLS = { remove = "Hammer", unwire = "Hammer", wire = "Blueprint" }

Remotes.get("BuildRequest").OnServerEvent:Connect(function(player: Player, character: unknown, action: unknown,
	id: unknown, ix: unknown, iz: unknown, turn: unknown, host: unknown)
	local now = os.clock()
	if not character or character ~= player.Character or now - (lastRequest[player] or -math.huge) < REQUEST_INTERVAL then
		return
	end
	lastRequest[player] = now
	if typeof(action) ~= "string" then
		return
	end
	local lesson = player:GetAttribute("TutorialStep")
	if lesson and (not nextLesson[lesson] or lesson ~= action) then return end
	local tool = TOOLS[action] or (if Spec.defs[action] then "Blueprint" else nil)
	if tool and InventoryStore.count(player, tool) == 0 then
		return
	end
	local problem: string?
	if action == "remove" and integer(id, lastId) then
		problem = remove(player, id :: number)
	elseif action == "wire" and integer(id, lastId) and integer(ix, lastId) then
		problem = wire(player, id :: number, ix :: number)
	elseif action == "unwire" and integer(id, lastWire) then
		problem = unwire(player, id :: number)
	elseif action == "ice" and integer(id, lastId) then
		problem = loadIce(player, id :: number)
	elseif action == "upgrade" and integer(id, lastId) then
		problem = upgrade(player, id :: number)
	elseif Spec.defs[action] and integer(id, 2 ^ 53 - 1)
		and integer(ix, Spec.MAX_CELL) and integer(iz, Spec.MAX_CELL)
		and (not Spec.mounted[action] or integer(host,lastId))
		and typeof(turn) == "number" and turn >= 0 and turn <= 3 and turn % 1 == 0 then
		problem = place(player, action, id :: number, ix :: number, iz :: number, turn, host :: number?)
	else
		return
	end
	if problem then
		buildError:FireClient(player, problem)
	end
end)

-- Состояния сети: всем при входе, дальше только изменившиеся. Округляем, чтобы заряд
-- в сотых долях не слал пакет каждую секунду. Шлём списком с номером внутри: таблица
-- с разреженными числовыми ключами по сети не доходит.
local sent: { [number]: string } = {}
local states: { [number]: PowerGrid.State } = {}

local function sync(player: Player)
	local list = {}
	for _, piece in pieces do
		table.insert(list, piece)
	end
	local cables = {}
	for _, cable in wires do
		table.insert(cables, cable)
	end
	update:FireClient(player, "sync", list, cables)
	local all = {}
	for id, state in states do
		state.id = id
		table.insert(all, state)
	end
	powerState:FireClient(player, all)
end

Players.PlayerAdded:Connect(sync)
for _, player in Players:GetPlayers() do
	sync(player)
end
Players.PlayerRemoving:Connect(function(player)
	lastRequest[player] = nil
end)

local function signature(state: PowerGrid.State): string
	return string.format("%s|%.1f|%.3f|%.2f|%s|%s|%d|%.2f|%s|%s|%s", tostring(state.on), state.output or -1, state.charge or -1,
		state.net or 0, tostring(state.ice), tostring(state.level), state.capacity or 0, state.nightDraw or 0,
		tostring(state.linked), tostring(state.dark), tostring(state.reserve))
end

task.spawn(function()
	while true do
		local dt = task.wait(POWER_STEP)
		local domes
		-- Базы без хозяина стоят: батареи не садятся, лёд не горит.
		local live, liveWires = {}, {}
		for id, piece in pieces do
			if Players:GetPlayerByUserId(piece.owner) then
				live[id] = piece
			end
		end
		for id, cable in wires do
			if live[cable.a] and live[cable.b] then
				liveWires[id] = cable
			end
		end
		states, domes = PowerGrid.step(live, liveWires, dt)
		OxygenStore.setDomes(domes)
		local changed = {}
		for id, state in states do
			local now = signature(state)
			if sent[id] ~= now then
				sent[id] = now
				state.id = id
				table.insert(changed, state)
			end
		end
		for id in sent do
			if not pieces[id] then
				sent[id] = nil
			end
		end
		if #changed > 0 then
			powerState:FireAllClients(changed)
		end
	end
end)

-- Сохранение базы. Детали — по порядку номеров: опора всегда старше того, что на ней висит,
-- поэтому host записываем номером в списке. Провода — только между своими деталями.
BaseStore.export = function(owner: number)
	local ids = {}
	for id, piece in pieces do
		if piece.owner == owner then
			table.insert(ids, id)
		end
	end
	table.sort(ids)
	local index, list = {}, {}
	for i, id in ids do
		local piece = pieces[id]
		index[id] = i
		list[i] = {
			kind = piece.kind, x = piece.x, y = piece.y, z = piece.z,
			r = { piece.rotation:GetComponents() },
			host = if piece.host then index[piece.host] else nil,
			ice = piece.ice, level = piece.level,
			chest = if piece.kind == "Chest" then Chests.export(id) else nil,
			charge = if piece.kind == "Battery" then PowerGrid.charge(id) else nil,
		}
	end
	local cables = {}
	for _, cable in wires do
		if cable.owner == owner and index[cable.a] and index[cable.b] then
			table.insert(cables, { index[cable.a], index[cable.b] })
		end
	end
	return { pieces = list, wires = cables }
end

BaseStore.import = function(owner: number, data)
	local ids, list, cables = {}, {}, {}
	for i, saved in if type(data.pieces) == "table" then data.pieces else {} do
		local kind = saved.kind
		local host = saved.host and ids[saved.host]
		if not Spec.defs[kind] or (Spec.mounted[kind] and not host) or type(saved.r) ~= "table" then
			continue
		end
		local piece: Spec.Piece = {
			id = 0, owner = owner, kind = kind, x = saved.x, y = saved.y, z = saved.z,
			rotation = CFrame.new(table.unpack(saved.r)), host = host,
		}
		-- Пока игрока не было, на этом месте мог построиться кто-то другой.
		if Spec.occupied(piece, pieces) then
			continue
		end
		lastId += 1
		piece.id = lastId
		pieces[lastId] = piece
		ids[i] = lastId
		if kind == "Door" then
			piece.open = false
			doors[lastId] = piece
		elseif kind == "Generator" then
			piece.ice, piece.level = saved.ice or 0, saved.level or 1
		elseif kind == "Chest" and type(saved.chest) == "table" then
			Chests.import(lastId, saved.chest)
		elseif kind == "Battery" and type(saved.charge) == "number" then
			PowerGrid.setCharge(lastId, saved.charge)
		end
		table.insert(list, piece)
	end
	for _, pair in if type(data.wires) == "table" then data.wires else {} do
		local a, b = ids[pair[1]], ids[pair[2]]
		if a and b then
			lastWire += 1
			local made = { id = lastWire, a = a, b = b, owner = owner }
			wires[lastWire] = made
			table.insert(cables, made)
		end
	end
	update:FireAllClients("load", list, cables)
end

BaseStore.unload = function(owner: number)
	local gone = {}
	for id, piece in pieces do
		if piece.owner == owner then
			table.insert(gone, id)
		end
	end
	if #gone == 0 then
		return
	end
	local leaving = {}
	for _, id in gone do
		leaving[id] = true
	end
	-- Свои провода сохранены, их медь не возвращаем. Чужие, что шли к этой базе, рвутся с возвратом.
	for wireId, cable in wires do
		if leaving[cable.a] or leaving[cable.b] then
			wires[wireId] = nil
			if cable.owner ~= owner then
				giveBack(cable.owner, Spec.WIRE.cost)
			end
			update:FireAllClients("unwire", wireId)
		end
	end
	for _, id in gone do
		Chests.forget(id)
		pieces[id], doors[id] = nil, nil
		PowerGrid.forget(id)
	end
	update:FireAllClients("unload", gone)
	-- Чужие детали, стоявшие на этой базе, обрушиваются как при сносе.
	local fallen = Spec.unsupported(pieces)
	if #fallen > 0 then
		for _, other in fallen do
			giveBack(pieces[other].owner, Spec.refund(pieces[other].kind))
			drop(other)
		end
		update:FireAllClients("collapse", fallen)
	end
end

Raids.start(pieces, function() return states end)
Chests.start(pieces, nearby, ally)

-- Двери открываются сами, без ещё одного действия на E. Изменение видят и наблюдатели.
-- Закрываем чуть дальше порога, чтобы створки не дёргались от шага на границе.
while true do
	task.wait(0.2)
	if not next(doors) then
		continue
	end
	local poses = {}
	for _, player in Players:GetPlayers() do
		local pose = onFoot(player)
		if pose then
			table.insert(poses, pose)
		end
	end
	for id, door in doors do
		local open = false
		for _, pose in poses do
			if Spec.distanceSquared(door, pose.x, pose.y, pose.z) < (if door.open then DOOR_CLOSE else DOOR_OPEN) ^ 2 then
				open = true
				break
			end
		end
		if door.open ~= open then
			door.open = open
			update:FireAllClients("door", id, open)
		end
	end
end
