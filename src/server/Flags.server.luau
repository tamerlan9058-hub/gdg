-- Клиент целится в местную сетку земли. Здесь сверяем точку с рельефом и последним
-- докладом персонажа. Флаг и предмет в хотбаре меняем вместе, без ожиданий между ними.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Items = require(Shared:WaitForChild("Items"))
local Planet = require(Shared:WaitForChild("PlanetSpec"))
local Relief = require(Shared:WaitForChild("PlanetRelief"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Spec = require(Shared:WaitForChild("TerritorySpec"))
local InventoryStore = require(script.Parent.InventoryStore)
local PositionStore = require(script.Parent.PositionStore)
local TerritoryStore = require(script.Parent.TerritoryStore)

local REQUEST_INTERVAL = 0.2
local POSE_TIMEOUT = 1
-- Плоский треугольник между вершинами сетки чуть расходится с высотой в точке.
local GROUND_TOLERANCE = 4

local flagError = Remotes.get("FlagError")
local nextRequest: { [Player]: number } = {}
local holding: { [Player]: number } = {}

local function nearby(player: Player, x: number, y: number, z: number, range: number): boolean
	local pose = PositionStore.get(player)
	if not pose or pose.piloting or pose.inStation or os.clock() - pose.receivedAt > POSE_TIMEOUT then
		return false
	end
	local humanoid = pose.character:FindFirstChildOfClass("Humanoid")
	local dx, dy, dz = x - pose.x, y - pose.y, z - pose.z
	return humanoid ~= nil and humanoid.Health > 0 and dx * dx + dy * dy + dz * dz <= range * range
end

local function place(player: Player, slot: number, x: number, y: number, z: number)
	if TerritoryStore.get(player) then
		flagError:FireClient(player, "Твой флаг уже стоит")
		return
	end
	-- Запас на шаг между докладом и щелчком.
	if not nearby(player, x, y, z, Spec.PLACE_RANGE + 2) then
		flagError:FireClient(player, "Подойди ближе к месту установки")
		return
	end
	local dx, dy, dz = x - Planet.centerX, y - Planet.centerY, z - Planet.centerZ
	local r = math.sqrt(dx * dx + dy * dy + dz * dz)
	if not (r > 0 and math.abs(r - Planet.radius - Relief.height(dx / r, dy / r, dz / r, 0)) <= GROUND_TOLERANCE) then
		flagError:FireClient(player, "Поставь флаг на землю")
		return
	end
	if not TerritoryStore.canPlace(player, x, y, z) then
		flagError:FireClient(player, "Слишком близко к чужой территории")
		return
	end
	-- За время полёта запроса флаг могли переложить из выбранной ячейки.
	if InventoryStore.take(player, "Flag", 1, slot) then
		TerritoryStore.set(player, {
			owner = player.UserId, squad = player:GetAttribute("Squad"),
			x = x, y = y, z = z,
		})
		if player:GetAttribute("TutorialStep") == "Flag" then
			player:SetAttribute("TutorialStep", "Floor")
		end
	end
end

local function nearOwnFlag(player: Player, range: number): boolean
	local flag = TerritoryStore.get(player)
	return flag ~= nil and nearby(player, flag.x, flag.y, flag.z, range)
end

local function beginPickup(player: Player, character: Model, now: number)
	-- При подходе нажатие может обогнать ближайший доклад.
	if not nearOwnFlag(player, Spec.PICKUP_RANGE + 2) then
		return
	end
	holding[player] = now
	-- Нельзя начать у мачты, отбежать и вернуться только к концу удержания.
	task.wait(0.1)
	while holding[player] == now do
		if player.Character ~= character or not nearOwnFlag(player, Spec.PICKUP_RANGE) or os.clock() - now > Spec.HOLD_SECONDS + 2 then
			holding[player] = nil
			return
		end
		task.wait(0.1)
	end
end

local function isCoordinate(value: unknown): boolean
	return typeof(value) == "number" and math.abs(value) < 1e8
end

Remotes.get("FlagRequest").OnServerEvent:Connect(function(player: Player, character: unknown, action: unknown,
	slot: unknown, x: unknown, y: unknown, z: unknown)
	if not character or character ~= player.Character then
		return
	end
	local lesson = player:GetAttribute("TutorialStep")
	if lesson and (lesson ~= "Flag" or action ~= "place") then
		holding[player] = nil
		return
	end
	local now = os.clock()
	-- Даже короткое нажатие должно отмениться. На одно начало принимаем только один конец.
	if action == "cancel" or action == "pickup" then
		local started = holding[player]
		holding[player] = nil
		-- Небольшой запас на разницу задержек двух пакетов.
		if action == "pickup" and started and now - started >= Spec.HOLD_SECONDS - 0.1 and nearOwnFlag(player, Spec.PICKUP_RANGE) then
			if InventoryStore.give(player, "Flag", 1) == 1 then
				TerritoryStore.set(player, nil)
			else
				flagError:FireClient(player, "Освободи ячейку в инвентаре")
			end
		end
		return
	end
	-- Два запроса подряд допустимы: сразу после установки уже можно зажать E.
	local nextTime = nextRequest[player] or now
	if now < nextTime - REQUEST_INTERVAL then
		return
	end
	nextRequest[player] = math.max(now, nextTime) + REQUEST_INTERVAL
	if action == "begin" then
		beginPickup(player, character :: Model, now)
	elseif action == "place" and typeof(slot) == "number" and slot >= 1 and slot <= Items.HOTBAR and slot % 1 == 0
		and isCoordinate(x) and isCoordinate(y) and isCoordinate(z) then
		place(player, slot, x :: number, y :: number, z :: number)
	end
end)

local function onPlayer(player: Player)
	player:GetAttributeChangedSignal("Squad"):Connect(function()
		TerritoryStore.setSquad(player, player:GetAttribute("Squad"))
	end)
	TerritoryStore.sync(player)
end

Players.PlayerAdded:Connect(onPlayer)
for _, player in Players:GetPlayers() do
	onPlayer(player)
end
Players.PlayerRemoving:Connect(function(player)
	TerritoryStore.setSquad(player, nil)
	nextRequest[player], holding[player] = nil, nil
end)
