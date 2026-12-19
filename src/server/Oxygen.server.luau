-- Расход и урон считает сервер. С клиента приходит только просьба взять лёд из хотбара.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Items = require(Shared:WaitForChild("Items"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local OxygenStore = require(script.Parent.OxygenStore)

local STEP = 0.5

local function onPlayer(player: Player)
	player.CharacterAdded:Connect(function(character)
		OxygenStore.spawn(player, character)
	end)
	if player.Character then
		OxygenStore.spawn(player, player.Character)
	end
end

Players.PlayerAdded:Connect(onPlayer)
Players.PlayerRemoving:Connect(OxygenStore.remove)
for _, player in Players:GetPlayers() do
	onPlayer(player)
end

Remotes.get("RefillOxygen").OnServerEvent:Connect(function(player: Player, character: unknown, slot: unknown)
	if player:GetAttribute("TutorialStep") then return end
	if not character or character ~= player.Character then
		return
	end
	if typeof(slot) ~= "number" or not (slot >= 1 and slot <= Items.HOTBAR and slot % 1 == 0) then
		return
	end
	OxygenStore.useIce(player, character :: Model, slot)
end)

-- task.wait может занять больше полсекунды: запас должен хватать ровно на пять минут.
while true do
	OxygenStore.step(task.wait(STEP))
end
