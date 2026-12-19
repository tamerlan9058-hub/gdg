-- Ответ относится к игроку во всей игре, материалы — к инвентарю текущего мира.
-- В Studio не обращаемся к данным игроков из опубликованной игры.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local DataStoreService = game:GetService("DataStoreService")
local Remotes = require(game:GetService("ReplicatedStorage").Shared.Remotes)
local choice = Remotes.get("TutorialChoice")
local InventoryStore = require(script.Parent.InventoryStore)
local TerritoryStore = require(script.Parent.TerritoryStore)

local function endLesson(player: Player)
	player:SetAttribute("TutorialStep", nil)
	player:SetAttribute("TutorialCell", nil)
end
local store = if RunService:IsStudio() then nil else DataStoreService:GetDataStore("CosmosFirstLanding_v1")
local answered: { [number]: boolean } = {}
local saving = 0

local function retry(operation)
	for i = 1, 3 do
		local ok, result = pcall(operation)
		if ok then return true, result end
		if i < 3 then task.wait(i) end
	end
	warn("[Tutorial] Хранилище недоступно. Решение запоминается в этом сервере.")
	return false, nil
end

local function load(player: Player)
	player.CharacterRemoving:Connect(function() endLesson(player) end)
	local id = player.UserId
	if store and not answered[id] then
		local ok, value = retry(function()
			return store:GetAsync(tostring(id))
		end)
		if ok and value ~= nil then answered[id] = true end
	end
	if player.Parent == Players then
		-- Пока атрибут отсутствует, клиент ждёт загрузки, даже если уже сел.
		player:SetAttribute("TutorialAnswered", answered[id] == true)
	end
end

choice.OnServerEvent:Connect(function(player: Player, accepted)
	if typeof(accepted) ~= "boolean" then return end
	if not accepted and player:GetAttribute("TutorialStep") then
		endLesson(player)
		return
	end
	if player:GetAttribute("TutorialAnswered") ~= false then return end
	if accepted then
		InventoryStore.prepareTutorial(player)
		player:SetAttribute("TutorialStep", if TerritoryStore.get(player) then "Floor" else "Flag")
	end
	local id = player.UserId
	answered[id] = true
	player:SetAttribute("TutorialAnswered", true)
	if not store then return end
	saving += 1
	retry(function()
		store:UpdateAsync(tostring(id), function(previous)
			if previous ~= nil then return nil end
			return if accepted then "accepted" else "skipped"
		end)
	end)
	saving -= 1
end)

Players.PlayerAdded:Connect(load)
for _, player in Players:GetPlayers() do task.spawn(load, player) end
if store then
	game:BindToClose(function()
		while saving > 0 do task.wait(.1) end
	end)
end
