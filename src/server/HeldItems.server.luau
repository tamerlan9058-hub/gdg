-- Предмет в руке. Клиент говорит только номер ячейки, что в ней лежит, сервер берёт из
-- инвентаря. Модель — настоящий Tool в персонаже: штатный Animate сам поднимает руку,
-- а другие игроки видят предмет без отдельной синхронизации.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Items = require(Shared:WaitForChild("Items"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local InventoryStore = require(script.Parent.InventoryStore)

local ToolModels = require(Shared:WaitForChild("ToolModels"))
local REQUEST_INTERVAL = 0.05
local queued: { [Player]: number } = {}
local lastRequest: { [Player]: number } = {}

local function show(player: Player, id: string?)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return
	end
	local current = character:FindFirstChildOfClass("Tool")
	if current and current.Name == id then
		return
	end
	if current and current:GetAttribute("CosmosItem") then
		current:Destroy()
	end
	if not id then return end
	local tool = ToolModels.equip(id)
	if tool then
		tool.ToolTip = Items.defs[id].name
		humanoid:EquipTool(tool)
	end
end

Remotes.get("HoldItem").OnServerEvent:Connect(function(player: Player, slot: unknown)
	local now = os.clock()
	if typeof(slot) ~= "number" or slot % 1 ~= 0 or slot < 0 or slot > Items.HOTBAR then
		return
	end
	-- При быстром выборе исполнить последнюю ячейку, даже если запрос попал в паузу.
	local pending = queued[player] ~= nil
	queued[player] = slot
	if pending then return end
	local pause = REQUEST_INTERVAL - (now - (lastRequest[player] or -math.huge))
	local function apply()
		local index = queued[player]
		if not index then return end
		queued[player] = nil
		lastRequest[player] = os.clock()
		show(player, if index == 0 then nil else InventoryStore.at(player, index))
	end
	if pause > 0 then task.delay(pause, apply) else apply() end
end)

Players.PlayerRemoving:Connect(function(player)
	queued[player], lastRequest[player] = nil, nil
end)
