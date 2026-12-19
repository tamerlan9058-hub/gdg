-- Участок живёт до снятия флага или выхода владельца (тогда его сохраняет server/Persistence). Ключ — UserId: после выхода
-- владельца сам Player исчезнет, а при возвращении он должен узнать свой флаг.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
local Spec = require(Shared:WaitForChild("TerritorySpec"))

local update = Remotes.get("FlagsUpdate")
local DayCycle = require(Shared.DayCycle)
local flags: { [number]: Spec.Flag } = {}

local TerritoryStore = {}

function TerritoryStore.get(player: Player): Spec.Flag?
	return flags[player.UserId]
end

-- Для сетки стройки и проверки, не задела ли деталь чужую мачту.
function TerritoryStore.all(): { [number]: Spec.Flag }
	return flags
end

function TerritoryStore.canBuild(player: Player, x: number, y: number, z: number): boolean
	return Spec.contains(flags, player, x, y, z)
end

function TerritoryStore.canPlace(player: Player, x: number, y: number, z: number): boolean
	-- Хорда между основаниями мачт. Касаться границами на 600 м можно.
	for _, flag in flags do
		if Spec.distanceSquared(flag, x, y, z) < (2 * Spec.RADIUS) ^ 2 and not Spec.friendly(flag, player) then
			return false
		end
	end
	return true
end

function TerritoryStore.sync(newcomer: Player?)
	-- В сеть отправляем плотный массив: UserId в роли индекса оставил бы в нём дыры.
	local list = {}
	for _, flag in flags do
		table.insert(list, flag)
	end
	if newcomer then
		update:FireClient(newcomer, list)
	else
		update:FireAllClients(list)
	end
end

function TerritoryStore.set(player: Player, flag: Spec.Flag?)
	if flag then flag.placedAt = DayCycle.clock() end
	flags[player.UserId] = flag
	TerritoryStore.sync()
end

-- Флаг из сохранения: placedAt сдвинут назад на прожитое, счёт дней продолжается.
function TerritoryStore.restore(userId: number, flag: Spec.Flag?)
	flags[userId] = flag
	TerritoryStore.sync()
end

-- При распаде команды участки остаются на месте. Право строить на соседнем
-- участке исчезает сразу, даже если флаги стоят ближе двух радиусов.
function TerritoryStore.setSquad(player: Player, squad: string?)
	local flag = flags[player.UserId]
	if flag and flag.squad ~= squad then
		flag.squad = squad
		TerritoryStore.sync()
	end
end

return TerritoryStore
