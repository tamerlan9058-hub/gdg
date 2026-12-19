-- У каждого нового тела свой баллон. Считаем в секундах, клиентам отдаём только процент.
-- Где дышит игрок, берём из уже проверенных докладов CharacterSync: сервер видит самого
-- персонажа в локальной рамке владельца и по его Position станцию от планеты не отличит.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Spec = require(Shared:WaitForChild("OxygenSpec"))
local StationOrbit = require(Shared:WaitForChild("StationOrbit"))
local InventoryStore = require(script.Parent.InventoryStore)
local PositionStore = require(script.Parent.PositionStore)

local CHANGE_INTERVAL = 2
local POSE_TIMEOUT = 5
-- У станции CharacterSync докладывает в общей рамке начала суток (client/Station).
-- В радиус помещается вся станция с ангаром, но не поверхность в 30 км под ней.
local SX, SY, SZ = StationOrbit.frame(0)
local STATION_RADIUS = 250
-- Штатная регенерация возвращает ещё 1% здоровья в секунду.
local DAMAGE_PER_SECOND = 1 / 20 + 0.01

type Tank = {
	character: Model,
	seconds: number,
	nextRefill: number,
	surface: boolean,
	changedAt: number,
}

local OxygenStore = {}
local tanks: { [Player]: Tank } = {}
-- Купола работающих генераторов (server/PowerGrid): внутри баллон не тратится, а пополняется.
type Dome = { x: number, y: number, z: number, radius: number }
local domes: { Dome } = {}
local DOME_REFILL = require(Shared:WaitForChild("PowerSpec")).DOME_REFILL

function OxygenStore.setDomes(list: { Dome })
	domes = list
end

local function sheltered(pose: PositionStore.Pose): boolean
	for _, dome in domes do
		local dx, dy, dz = pose.x - dome.x, pose.y - dome.y, pose.z - dome.z
		if dx * dx + dy * dy + dz * dz <= dome.radius ^ 2 then
			return true
		end
	end
	return false
end

function OxygenStore.spawn(player: Player, character: Model)
	tanks[player] = {
		character = character,
		seconds = Spec.CAPACITY,
		nextRefill = 0,
		surface = false,
		changedAt = -math.huge,
	}
	player:SetAttribute("Oxygen", 100)
end

function OxygenStore.remove(player: Player)
	tanks[player] = nil
end

function OxygenStore.report(player: Player, pose: PositionStore.Pose)
	local tank = tanks[player]
	if not tank or tank.character ~= pose.character then
		return
	end
	local now = os.clock()
	local dx, dy, dz = pose.x - SX, pose.y - SY, pose.z - SZ
	local atStation = pose.inStation and dx * dx + dy * dy + dz * dz <= STATION_RADIUS ^ 2
	local surface = not pose.piloting and not atStation
	-- Со станции в кабину можно сразу: в обоих случаях баллон закрыт.
	if surface ~= tank.surface and now - tank.changedAt >= CHANGE_INTERVAL then
		tank.surface, tank.changedAt = surface, now
	end
end

local function setSeconds(player: Player, tank: Tank, seconds: number)
	tank.seconds = math.clamp(seconds, 0, Spec.CAPACITY)
	player:SetAttribute("Oxygen", tank.seconds * 100 / Spec.CAPACITY)
end

local function living(player: Player, tank: Tank): Humanoid?
	if player.Character ~= tank.character then
		return nil
	end
	local humanoid = tank.character:FindFirstChildOfClass("Humanoid")
	return if humanoid and humanoid.Health > 0 then humanoid else nil
end

function OxygenStore.step(dt: number)
	for player, tank in tanks do
		-- Пока клиент грузится, игрок на станции. После вылета нельзя навсегда остаться
		-- в кабине, просто перестав слать доклады.
		local pose = PositionStore.get(player)
		if player.Presence ~= Enum.PlayerPresence.Connected or not pose then
			continue
		end
		if not tank.surface and os.clock() - pose.receivedAt <= POSE_TIMEOUT then
			continue
		end
		local humanoid = living(player, tank)
		local inside = humanoid ~= nil and sheltered(pose)
		if player:GetAttribute("Sheltered") ~= inside then
			player:SetAttribute("Sheltered", inside)
		end
		if inside then
			setSeconds(player, tank, tank.seconds + DOME_REFILL * dt)
		-- Пока урок не разрешает выбрать лёд, игрок может спокойно читать подсказки.
		elseif humanoid and not player:GetAttribute("TutorialStep") then
			if tank.seconds > 0 then
				setSeconds(player, tank, tank.seconds - dt)
			else
				humanoid:TakeDamage(humanoid.MaxHealth * DAMAGE_PER_SECOND * dt)
			end
		end
	end
end

function OxygenStore.useIce(player: Player, character: Model, slot: number)
	local tank = tanks[player]
	if not tank or tank.character ~= character or tank.seconds >= Spec.CAPACITY then
		return
	end
	local now = os.clock()
	-- Небольшой разброс задержки не должен съедать каждый второй щелчок при удержании.
	-- Ранний пакет не приближает срок следующего.
	if now < tank.nextRefill - 0.05 or not living(player, tank) then
		return
	end
	tank.nextRefill = math.max(now, tank.nextRefill) + Spec.REFILL_INTERVAL
	if InventoryStore.take(player, "Ice", 1, slot) then
		player:SetAttribute("Ice", InventoryStore.count(player, "Ice"))
		setSeconds(player, tank, tank.seconds + Spec.ICE_SECONDS)
	end
end

-- Для работающего генератора: вызывать на каждом его шаге для игроков своей базы.
-- Точка в настоящих координатах, radius в метрах, rate — секунд дыхания за секунду.
function OxygenStore.refillNear(player: Player, x: number, y: number, z: number, radius: number, rate: number, dt: number)
	local tank = tanks[player]
	local pose = PositionStore.get(player)
	if not tank or not tank.surface or not pose or os.clock() - pose.receivedAt > POSE_TIMEOUT then
		return
	end
	local dx, dy, dz = pose.x - x, pose.y - y, pose.z - z
	if dx * dx + dy * dy + dz * dz <= radius * radius and living(player, tank) then
		setSeconds(player, tank, tank.seconds + rate * dt)
	end
end

return OxygenStore
