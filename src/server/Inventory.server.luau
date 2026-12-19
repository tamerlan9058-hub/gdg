-- Инвентарь игроков (InventoryStore): выдаёт стартовый набор и перекладывает предметы по просьбе
-- клиента (client/Inventory), проверив номера ячеек.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Items = require(Shared:WaitForChild("Items"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local InventoryStore = require(script.Parent.InventoryStore)

-- Не чаще этого, секунды: перекладывание — щелчки мышью.
local MOVE_INTERVAL = 0.05

local moveRemote = Remotes.get("InventoryMove")
local lastMove: { [Player]: number } = {}

local function isSlot(value: unknown): boolean
	return typeof(value) == "number" and value == math.floor(value) and value >= 1 and value <= Items.SLOTS
end

moveRemote.OnServerEvent:Connect(function(player: Player, from: unknown, to: unknown)
	if player:GetAttribute("TutorialStep") then return end
	local now = os.clock()
	if now - (lastMove[player] or 0) < MOVE_INTERVAL then
		return
	end
	lastMove[player] = now
	if not (isSlot(from) and isSlot(to)) then
		return
	end
	InventoryStore.move(player, from :: number, to :: number)
end)

-- Выдаёт и убирает инвентарь server/Persistence: сначала загрузка, при выходе — сохранение.
Players.PlayerRemoving:Connect(function(player)
	lastMove[player] = nil
end)
