-- Содержимое сундуков. Живёт, пока стоит сундук; с базой его сохраняет server/Persistence. Открыть может хозяин
-- и его команда, стоя рядом. Перекладываем стопку целиком: из инвентаря в сундук
-- и обратно, сколько влезет. Пустая ячейка — false, как в InventoryStore.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Items = require(Shared:WaitForChild("Items"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Spec = require(Shared:WaitForChild("BuildingSpec"))
local InventoryStore = require(script.Parent.InventoryStore)

type Stack = { id: string, count: number }
type Piece = { id: number, owner: number, kind: string }

local REQUEST_INTERVAL = 0.08

local Chests = {}
local contents: { [number]: { Stack | false } } = {}
local viewers: { [Player]: number } = {}
local lastRequest: { [Player]: number } = {}
local update = Remotes.get("ChestUpdate")
local pieces: { [number]: Piece }
local canReach: (Player, Piece) -> boolean
local isAlly: (Player, number) -> boolean

local function slots(id: number): { Stack | false }
	local list = contents[id]
	if not list then
		list = table.create(Spec.CHEST_SLOTS, false)
		contents[id] = list
	end
	return list
end

local function send(id: number)
	for player, open in viewers do
		if open == id then
			update:FireClient(player, id, slots(id))
		end
	end
end

local function close(player: Player)
	if viewers[player] then
		viewers[player] = nil
		update:FireClient(player, nil, nil)
	end
end

-- Сколько штук id влезет в сундук.
local function room(list: { Stack | false }, id: string): number
	local size, free = Items.defs[id].stack, 0
	for _, stack in list do
		if not stack then
			free += size
		elseif stack.id == id then
			free += size - stack.count
		end
	end
	return free
end

local function put(list: { Stack | false }, id: string, count: number)
	local size = Items.defs[id].stack
	for _, stack in list do
		if count == 0 then
			return
		end
		if stack and stack.id == id and stack.count < size then
			local add = math.min(count, size - stack.count)
			stack.count += add
			count -= add
		end
	end
	for i, stack in list do
		if count == 0 then
			return
		end
		if not stack then
			local add = math.min(count, size)
			list[i] = { id = id, count = add }
			count -= add
		end
	end
end

local function handle(player: Player, action: unknown, id: unknown, slot: unknown)
	if action == "close" then
		close(player)
		return
	end
	local now = os.clock()
	if now - (lastRequest[player] or -math.huge) < REQUEST_INTERVAL then
		return
	end
	lastRequest[player] = now
	if typeof(id) ~= "number" then
		return
	end
	local piece = pieces[id]
	if not piece or piece.kind ~= "Chest" or not isAlly(player, piece.owner) or not canReach(player, piece) then
		close(player)
		return
	end
	local list = slots(id)
	if action == "open" then
		viewers[player] = id
		update:FireClient(player, id, list)
		return
	end
	if viewers[player] ~= id or typeof(slot) ~= "number" or slot % 1 ~= 0 then
		return
	end
	if action == "put" and slot >= 1 and slot <= Items.SLOTS then
		local item, count = InventoryStore.stackAt(player, slot)
		if not item then
			return
		end
		local amount = math.min(count, room(list, item))
		if amount > 0 and InventoryStore.take(player, item, amount, slot) then
			put(list, item, amount)
			send(id)
		end
	elseif action == "take" and slot >= 1 and slot <= Spec.CHEST_SLOTS then
		local stack = list[slot]
		if not stack then
			return
		end
		local given = InventoryStore.give(player, stack.id, stack.count)
		stack.count -= given
		if stack.count <= 0 then
			list[slot] = false
		end
		if given > 0 then
			send(id)
		end
	end
end

function Chests.empty(id: number): boolean
	for _, stack in contents[id] or {} do
		if stack then
			return false
		end
	end
	return true
end

-- Сундук сломан или обрушился: окно у всех закрывается.
function Chests.forget(id: number)
	contents[id] = nil
	for player, open in viewers do
		if open == id then
			close(player)
		end
	end
end

-- Для сохранения: копия ячеек (пустая — false) или nil, если сундук пуст.
function Chests.export(id: number): { Stack | false }?
	if Chests.empty(id) then
		return nil
	end
	local copy = {}
	for i, stack in contents[id] do
		copy[i] = if stack then { id = stack.id, count = stack.count } else false
	end
	return copy
end

-- Вернуть сохранённое. Незнакомые предметы и лишние ячейки отбрасываем.
function Chests.import(id: number, saved: { any })
	local list = slots(id)
	for i = 1, Spec.CHEST_SLOTS do
		local stack = saved[i]
		local def = type(stack) == "table" and Items.defs[stack.id]
		if def and type(stack.count) == "number" and stack.count >= 1 then
			list[i] = { id = stack.id, count = math.min(math.floor(stack.count), def.stack) }
		end
	end
end

function Chests.start(list: { [number]: Piece }, reach: (Player, Piece) -> boolean, ally: (Player, number) -> boolean)
	pieces, canReach, isAlly = list, reach, ally
	Remotes.get("ChestRequest").OnServerEvent:Connect(handle)
	Players.PlayerRemoving:Connect(function(player)
		viewers[player], lastRequest[player] = nil, nil
	end)
	-- Отошёл от сундука — окно закрывается.
	task.spawn(function()
		while true do
			task.wait(0.5)
			for player, id in viewers do
				local piece = pieces[id]
				if not piece or not canReach(player, piece) then
					close(player)
				end
			end
		end
	end)
end

return Chests
