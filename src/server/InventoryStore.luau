-- Инвентарь игроков на сервере: Items.SLOTS ячеек, первые Items.HOTBAR — хотбар. Хранит и меняет
-- только сервер; клиенту после каждого изменения уходит весь список (InventoryUpdate). Пустая
-- ячейка в списке — false: в сетевых таблицах дыры nil обрезают массив.
-- Между заходами инвентарь хранит server/Persistence: init получает сохранённые ячейки, export их отдаёт.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Items = require(Shared:WaitForChild("Items"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local TerritoryStore = require(script.Parent.TerritoryStore)

type Stack = { id: string, count: number }
type Slots = { Stack | false }

local updateRemote = Remotes.get("InventoryUpdate")

local InventoryStore = {}

local inventories: { [Player]: Slots } = {}
-- Мир и постройки живут до закрытия сервера. Перезаход на тот же сервер
-- не должен пополнять уже потраченный набор.
local starterLeft: { [number]: { [string]: number } } = {}

function InventoryStore.sync(player: Player)
	local slots = inventories[player]
	if slots then
		updateRemote:FireClient(player, slots)
	end
end

-- Инвентарь из сохранения или, если его нет, новый со стартовым набором.
function InventoryStore.init(player: Player, saved: { any }?)
	if inventories[player] then return end
	local slots: Slots = table.create(Items.SLOTS, false)
	if saved then
		for i = 1, Items.SLOTS do
			local stack = saved[i]
			local def = type(stack) == "table" and Items.defs[stack.id]
			if def and type(stack.count) == "number" and stack.count >= 1 then
				slots[i] = { id = stack.id, count = math.min(math.floor(stack.count), def.stack) }
			end
		end
	else
		local remaining = starterLeft[player.UserId]
		for i, stack in Items.STARTER do
			-- Если вернулся на тот же сервер, первый флаг всё ещё стоит на планете.
			if stack.id == "Flag" and TerritoryStore.get(player) then
				continue
			end
			local count = if remaining then remaining[stack.id] or stack.count else stack.count
			if count > 0 then slots[i] = { id = stack.id, count = count } end
		end
	end
	inventories[player] = slots
	-- Атрибуты с количеством ресурсов (их читают HUD и стройка).
	for id, def in Items.defs do
		if def.stack > 1 then player:SetAttribute(id, InventoryStore.count(player, id)) end
	end
	InventoryStore.sync(player)
end

-- Копия ячеек для сохранения или nil, если инвентарь ещё не загружен.
function InventoryStore.export(player: Player): { any }?
	local slots = inventories[player]
	if not slots then return nil end
	local copy = table.create(Items.SLOTS, false)
	for i, stack in slots do
		if stack then copy[i] = { id = stack.id, count = stack.count } end
	end
	return copy
end

function InventoryStore.remove(player: Player)
	if not inventories[player] then return end
	local remaining = {}
	for _, stack in Items.STARTER do
		if Items.defs[stack.id].stack > 1 then
			remaining[stack.id] = math.min(stack.count, InventoryStore.count(player, stack.id))
		end
	end
	starterLeft[player.UserId] = remaining
	inventories[player] = nil
end

-- Сколько штук id ещё влезет.
function InventoryStore.room(player: Player, id: string): number
	local slots = inventories[player]
	local def = Items.defs[id]
	if not slots or not def then
		return 0
	end
	local room = 0
	for _, stack in slots do
		if not stack then
			room += def.stack
		elseif stack.id == id then
			room += def.stack - stack.count
		end
	end
	return room
end

-- Положить count штук id: сначала в начатые стопки, потом в пустые ячейки. Сколько положили.
function InventoryStore.give(player: Player, id: string, count: number): number
	local slots = inventories[player]
	local def = Items.defs[id]
	if not slots or not def or count <= 0 then
		return 0
	end
	local left = count
	for _, stack in slots do
		if left == 0 then
			break
		end
		if stack and stack.id == id and stack.count < def.stack then
			local add = math.min(left, def.stack - stack.count)
			stack.count += add
			left -= add
		end
	end
	for i, stack in slots do
		if left == 0 then
			break
		end
		if not stack then
			local add = math.min(left, def.stack)
			slots[i] = { id = id, count = add }
			left -= add
		end
	end
	if left ~= count then
		InventoryStore.sync(player)
	end
	return count - left
end

-- Что лежит в ячейке и сколько (id, count) или nil.
function InventoryStore.stackAt(player: Player, slot: number): (string?, number)
	local stack = (inventories[player] or {})[slot]
	if stack then
		return stack.id, stack.count
	end
	return nil, 0
end

-- Что лежит в ячейке (id) или nil.
function InventoryStore.at(player: Player, slot: number): string?
	local stack = (inventories[player] or {})[slot]
	return if stack then stack.id else nil
end

function InventoryStore.count(player: Player, id: string): number
	local total = 0
	for _, stack in inventories[player] or {} do
		if stack and stack.id == id then
			total += stack.count
		end
	end
	return total
end

-- Списываем всё разом или ничего. Для предмета в руке берём только из указанной ячейки,
-- для рецепта без номера ячейки можно собрать нужное из нескольких стопок.
function InventoryStore.take(player: Player, id: string, count: number, slot: number?): boolean
	local slots = inventories[player]
	if not slots or not Items.defs[id] or not (count > 0 and count % 1 == 0) then
		return false
	end
	if slot then
		local stack = slots[slot]
		if not stack or stack.id ~= id or stack.count < count then
			return false
		end
	elseif InventoryStore.count(player, id) < count then
		return false
	end
	for i = slot or 1, slot or Items.SLOTS do
		local stack = slots[i]
		if stack and stack.id == id then
			local used = math.min(stack.count, count)
			stack.count -= used
			count -= used
			if stack.count == 0 then
				slots[i] = false
			end
			if count == 0 then
				break
			end
		end
	end
	InventoryStore.sync(player)
	return true
end

-- Цена из нескольких предметов, пары { id, штук }: списываем всё или ничего.
function InventoryStore.pay(player: Player, cost: { { any } }): boolean
	for _, pair in cost do
		if InventoryStore.count(player, pair[1]) < pair[2] then
			return false
		end
	end
	for _, pair in cost do
		InventoryStore.take(player, pair[1], pair[2])
	end
	return true
end

-- Влезет ли всё разом. Каждый предмет считаем отдельно: пустую ячейку могут посчитать дважды.
function InventoryStore.fits(player: Player, cost: { { any } }): boolean
	for _, pair in cost do
		if InventoryStore.room(player, pair[1]) < pair[2] then
			return false
		end
	end
	return true
end

function InventoryStore.giveAll(player: Player, cost: { { any } })
	for _, pair in cost do
		InventoryStore.give(player, pair[1], pair[2])
	end
end

-- Переложить ячейку from в to: одинаковые предметы складываются в стопку, иначе меняются местами.
function InventoryStore.move(player: Player, from: number, to: number)
	local slots = inventories[player]
	if not slots or from == to then
		return
	end
	local a, b = slots[from], slots[to]
	if not a then
		return
	end
	if b and b.id == a.id then
		local def = Items.defs[a.id]
		local add = math.min(a.count, def.stack - b.count)
		b.count += add
		a.count -= add
		if a.count == 0 then
			slots[from] = false
		end
	else
		slots[from], slots[to] = b, a
	end
	InventoryStore.sync(player)
end

-- Если до полёта инструмент убрали в рюкзак, возвращаем его в свободную
-- ячейку панели. Содержимое занятой ячейки уходит в рюкзак без потерь.
function InventoryStore.prepareTutorial(player: Player)
	local slots = inventories[player]
	if not slots then return end
	local needed = {Flag = true, Blueprint = true, Drill = true}
	for i = Items.HOTBAR+1, Items.SLOTS do
		local stack = slots[i]
		if stack and needed[stack.id] then
			local target
			for j = 1, Items.HOTBAR do
				local other = slots[j]
				if not other then target = j break end
				if not needed[other.id] and not target then target = j end
			end
			if target then slots[i], slots[target] = slots[target], stack end
		end
	end
	InventoryStore.sync(player)
end

return InventoryStore
