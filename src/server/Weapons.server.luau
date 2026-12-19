-- Автомат «Ка-7». Сервер ведёт магазин и темп; клиент сообщает, в какую тварь целился
-- (или 0 — мимо), попадание проверяет server/NightRaids. Запас патронов бесконечный:
-- ограничивают только магазин и время перезарядки.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
local InventoryStore = require(script.Parent.InventoryStore)
local Raids = require(script.Parent.NightRaids)

local MAGAZINE = 30
local INTERVAL = 0.1
-- Запас на неровную доставку пакетов: очередь не должна терять выстрелы.
local SLACK = 0.025
local RELOAD = 1.7
local DAMAGE = 9
local RANGE = 160

local nextShot: { [Player]: number } = {}
local reloading: { [Player]: boolean } = {}

local function armed(player: Player): boolean
	local character = player.Character
	local tool = character and character:FindFirstChildOfClass("Tool")
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	return tool ~= nil and tool.Name == "Rifle" and humanoid ~= nil and humanoid.Health > 0
		and InventoryStore.count(player, "Rifle") > 0
end

Remotes.get("RifleFire").OnServerEvent:Connect(function(player: Player, target: unknown)
	if typeof(target) ~= "number" or target % 1 ~= 0 or target < 0 or not armed(player) or reloading[player] then
		return
	end
	local now = os.clock()
	if now < (nextShot[player] or 0) - SLACK then
		return
	end
	local mag = player:GetAttribute("RifleMag") or MAGAZINE
	if mag <= 0 then
		return
	end
	nextShot[player] = math.max(now, nextShot[player] or 0) + INTERVAL
	player:SetAttribute("RifleMag", mag - 1)
	if target > 0 then
		Raids.shoot(player, target, DAMAGE, RANGE)
	end
end)

Remotes.get("RifleReload").OnServerEvent:Connect(function(player: Player)
	local mag = player:GetAttribute("RifleMag") or MAGAZINE
	if reloading[player] or mag >= MAGAZINE or not armed(player) then
		return
	end
	reloading[player] = true
	player:SetAttribute("RifleReloading", true)
	task.delay(RELOAD, function()
		reloading[player] = nil
		if player.Parent then
			player:SetAttribute("RifleReloading", nil)
			player:SetAttribute("RifleMag", MAGAZINE)
		end
	end)
end)

Players.PlayerAdded:Connect(function(player)
	player:SetAttribute("RifleMag", MAGAZINE)
end)
for _, player in Players:GetPlayers() do
	player:SetAttribute("RifleMag", player:GetAttribute("RifleMag") or MAGAZINE)
end
Players.PlayerRemoving:Connect(function(player)
	nextShot[player], reloading[player] = nil, nil
end)
