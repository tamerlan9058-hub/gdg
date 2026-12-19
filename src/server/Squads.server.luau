-- Команды игроков. Команда — атрибут Squad у игрока (UserId того, кто её собрал, строкой): его
-- видят все клиенты, и по нему союзники рисуют друг другу метки (client/Squad). Решает всё
-- сервер: клиент только просит («позови», «принимаю», «отказываюсь», «выхожу»).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Remotes = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Remotes"))

local MAX_MEMBERS = 6
-- Сколько живёт приглашение, секунды, и как часто игрок может что-то просить.
local INVITE_TTL = 60
local REQUEST_INTERVAL = 0.5

local squadRequest = Remotes.get("SquadRequest")
local squadEvent = Remotes.get("SquadEvent")

-- invites[приглашённый][кто позвал] = когда истечёт.
local invites: { [Player]: { [Player]: number } } = {}
local lastRequest: { [Player]: number } = {}

local function squadOf(player: Player): string?
	local squad = player:GetAttribute("Squad")
	return if typeof(squad) == "string" then squad else nil
end

local function members(squad: string): { Player }
	local list = {}
	for _, player in Players:GetPlayers() do
		if squadOf(player) == squad then
			table.insert(list, player)
		end
	end
	return list
end

local function leave(player: Player)
	local squad = squadOf(player)
	if not squad then
		return
	end
	player:SetAttribute("Squad", nil)
	-- Остался один — это уже не команда.
	local rest = members(squad)
	if #rest == 1 then
		rest[1]:SetAttribute("Squad", nil)
	end
end

local handlers = {}

function handlers.invite(player: Player, target: Player)
	if target == player then
		return
	end
	local squad = squadOf(player)
	if squad and squadOf(target) == squad then
		return
	end
	if squad and #members(squad) >= MAX_MEMBERS then
		return
	end
	local pending = invites[target] or {}
	invites[target] = pending
	pending[player] = os.clock() + INVITE_TTL
	squadEvent:FireClient(target, "invited", player)
end

function handlers.accept(player: Player, inviter: Player)
	local pending = invites[player]
	local expires = pending and pending[inviter]
	if not expires then
		return
	end
	pending[inviter] = nil
	if os.clock() > expires then
		return
	end
	local squad = squadOf(inviter)
	if not squad then
		squad = tostring(inviter.UserId)
		inviter:SetAttribute("Squad", squad)
	end
	if #members(squad) >= MAX_MEMBERS or squadOf(player) == squad then
		return
	end
	leave(player)
	player:SetAttribute("Squad", squad)
end

function handlers.decline(player: Player, inviter: Player)
	local pending = invites[player]
	if pending then
		pending[inviter] = nil
	end
end

function handlers.leave(player: Player)
	leave(player)
end

squadRequest.OnServerEvent:Connect(function(player: Player, action: unknown, target: unknown)
	local now = os.clock()
	if now - (lastRequest[player] or 0) < REQUEST_INTERVAL then
		return
	end
	lastRequest[player] = now
	if typeof(action) ~= "string" or not handlers[action] then
		return
	end
	if action ~= "leave" then
		-- Только живой игрок этого сервера.
		if typeof(target) ~= "Instance" or not target:IsA("Player") or target.Parent ~= Players then
			return
		end
	end
	handlers[action](player, target)
end)

Players.PlayerRemoving:Connect(function(player)
	leave(player)
	invites[player] = nil
	lastRequest[player] = nil
	for _, pending in invites do
		pending[player] = nil
	end
end)
