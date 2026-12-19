-- Чужие персонажи — в своей рамке.
--
-- Roblox пересылает персонажей сам: владелец считает физику своего и шлёт его положение
-- серверу, а тот — остальным. Только шлёт он локальные координаты владельца, а рамка у каждого
-- клиента своя (src/client/FloatingOrigin): чужой персонаж приезжает в точку, которая что-то
-- значит лишь у его хозяина. Поэтому каждый ещё и докладывает о себе сам — в настоящих
-- координатах, в double, — а остальные ставят его персонажа по этому докладу в свою рамку.
-- Внешность, анимации, имя над головой — по-прежнему штатная пересылка; от неё берём всё,
-- кроме места.
--
-- Доклады ненадёжные (UnreliableRemoteEvent) и приходят рывками, поэтому чужой персонаж
-- рисуется с отставанием DELAY: между двумя докладами по обе стороны от этого момента, по часам
-- сервера. Пока о новом теле нет ни одного доклада, где оно, неизвестно, — и оно спрятано.
--
-- Ставим чужих каждый кадр перед отрисовкой. В проверке на двух клиентах штатная пересылка
-- нашу расстановку между кадрами не трогала, но обещаний на этот счёт у Roblox нет: она вправе
-- вернуть персонажа туда, где он у владельца, — в чужую рамку. Поэтому персонажи друг с другом
-- и не сталкиваются (src/server/CharacterSync).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local FloatingOrigin = require(script.Parent.FloatingOrigin)
local Remotes = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Remotes"))

-- Докладов о себе в секунду.
local SEND_RATE = 20
-- На сколько показ чужих отстаёт от их докладов, секунды: два-три доклада в запасе.
local DELAY = 0.15
-- Сколько последних докладов о каждом держать.
local KEEP = 16

type Snapshot = {
	t: number,
	x: number,
	y: number,
	z: number,
	rotation: CFrame,
}

-- Всё, что известно о теле другого игрока. Новое тело — новая запись.
type View = {
	character: Model,
	snapshots: { Snapshot },
	hidden: boolean,
	scout: Model?,
	piloting: boolean?,
	-- Доклады — в рамке станции (игрок внутри неё), а не в настоящих координатах.
	inStation: boolean?,
}

local player = Players.LocalPlayer
local reportPose = Remotes.get("ReportPose")
local poseUpdate = Remotes.get("PoseUpdate")

local CharacterSync = {}
-- Для отладочной строки: сколько других игроков видно и сколько студов до ближайшего.
CharacterSync.count = 0
CharacterSync.nearest = nil :: number?
-- Где в этом кадре стоят другие игроки (локально); кого не поставили — нет. Для меток команды.
CharacterSync.placed = {} :: { [Player]: Vector3 }

local views: { [Player]: View } = {}

local function viewOf(other: Player, character: Model): View
	local view = views[other]
	if not view or view.character ~= character then
		if view and view.scout then view.scout:Destroy() end
		view = { character = character, snapshots = {}, hidden = false }
		views[other] = view
	end
	return view
end

local function setHidden(view: View, hidden: boolean)
	view.hidden = hidden
	local value = if hidden then 1 else 0
	for _, descendant in view.character:GetDescendants() do
		if descendant:IsA("BasePart") or descendant:IsA("Decal") then
			descendant.LocalTransparencyModifier = value
		end
	end
	local humanoid = view.character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.DisplayDistanceType = if hidden
			then Enum.HumanoidDisplayDistanceType.None
			else Enum.HumanoidDisplayDistanceType.Viewer
	end
end

-- Настоящее положение в момент t: между двумя докладами по обе стороны от него, а за краями —
-- крайний доклад, без угадывания наперёд.
local function poseAt(snapshots: { Snapshot }, t: number): (number, number, number, CFrame)
	local last = snapshots[#snapshots]
	if t >= last.t then
		return last.x, last.y, last.z, last.rotation
	end
	for i = #snapshots - 1, 1, -1 do
		local a = snapshots[i]
		if a.t <= t then
			-- Следующий доклад позже t, так что знаменатель не ноль.
			local b = snapshots[i + 1]
			local alpha = (t - a.t) / (b.t - a.t)
			return a.x + (b.x - a.x) * alpha,
				a.y + (b.y - a.y) * alpha,
				a.z + (b.z - a.z) * alpha,
				a.rotation:Lerp(b.rotation, alpha)
		end
	end
	local first = snapshots[1]
	return first.x, first.y, first.z, first.rotation
end

local function sendOwn()
	local character = player.Character
	if not character or not character.PrimaryPart then
		return
	end
	-- У станции — относительно неё, в общей рамке FloatingOrigin.stationSync; иначе — в настоящих.
	local link = FloatingOrigin.stationLink and FloatingOrigin.stationLink()
	local inStation = link ~= nil and FloatingOrigin.stationSync ~= nil
	local frame = if inStation then FloatingOrigin.stationSync :: FloatingOrigin.Frame else FloatingOrigin.current
	local pivot = character:GetPivot()
	if inStation then
		pivot = (link :: CFrame) * pivot
	end
	local x, y, z = frame:toReal(pivot.Position)
	-- rotation() поворачивает настоящие оси в локальные, обратный — локальные в настоящие.
	reportPose:FireServer(character, Workspace:GetServerTimeNow(), x, y, z, frame:rotation():Inverse() * pivot.Rotation, character:GetAttribute("Piloting")==true, inStation)
end

local function onPose(other: Player, character: Model, t: number, x: number, y: number, z: number, rotation: CFrame, piloting: boolean, inStation: boolean)
	-- Доклад про прежнее тело (ненадёжный пакет мог опоздать) или про новое, которое сюда
	-- ещё не доехало, — некуда ставить.
	if character ~= other.Character then
		return
	end
	local view = viewOf(other, character)
	if view.piloting ~= piloting or view.inStation ~= inStation then
		view.piloting, view.inStation = piloting, inStation
		table.clear(view.snapshots)
	end
	local snapshots = view.snapshots
	-- Пакеты приходят и не по порядку: вставляем по времени.
	local at = #snapshots + 1
	while at > 1 and snapshots[at - 1].t > t do
		at -= 1
	end
	table.insert(snapshots, at, { t = t, x = x, y = y, z = z, rotation = rotation })
	if #snapshots > KEEP then
		table.remove(snapshots, 1)
	end
end

local function placeOthers()
	local t = Workspace:GetServerTimeNow() - DELAY
	table.clear(CharacterSync.placed)
	local ownRoot = player.Character and player.Character.PrimaryPart

	local count, nearest = 0, nil
	for _, other in Players:GetPlayers() do
		local character = other.Character
		if other == player or not character or not character.PrimaryPart then
			continue
		end
		local view = viewOf(other, character)
		if #view.snapshots == 0 then
			if not view.hidden then
				setHidden(view, true)
			end
			continue
		end
		-- Кто у станции, тот относительно неё: ставим его к своей станции, если и мы рядом с ней.
		-- Остальные — в настоящих координатах.
		local link = if view.inStation and FloatingOrigin.stationLink then FloatingOrigin.stationLink() else nil
		local frame = if view.inStation then (if link then FloatingOrigin.stationSync else nil) else FloatingOrigin.current
		if not frame then
			if not view.hidden then
				setHidden(view, true)
			end
			if view.scout then
				view.scout.Parent = nil
			end
			continue
		end
		local rotation = frame:rotation()
		if view.hidden ~= (view.piloting==true) then
			setHidden(view,view.piloting==true)
		end

		local x, y, z, realRotation = poseAt(view.snapshots, t)
		local pose = CFrame.new(frame:toLocal(x, y, z)) * rotation * realRotation
		if link then
			pose = link:Inverse() * pose
		end
		character:PivotTo(pose)
		CharacterSync.placed[other] = pose.Position
		if view.piloting and pose.Position.Magnitude<12000 then
			if not view.scout then
				local ship = ReplicatedStorage.Assets.ScoutShip:Clone()
				ship.PrimaryPart = ship.Root
				for _,part in ship:GetChildren() do
					if part:IsA("BasePart") then part.CanCollide,part.CanQuery = false,false end
				end
				view.scout = ship
			end
			view.scout:PivotTo(pose*CFrame.new(0,-9,7))
			view.scout.Parent = Workspace
		elseif view.scout then
			view.scout.Parent = nil
		end

		count += 1
		if ownRoot then
			local distance = (pose.Position - ownRoot.Position).Magnitude
			if not nearest or distance < nearest then
				nearest = distance
			end
		end
	end
	CharacterSync.count = count
	CharacterSync.nearest = nearest
end

function CharacterSync.start()
	poseUpdate.OnClientEvent:Connect(onPose)
	Players.PlayerRemoving:Connect(function(other)
		local view = views[other]
		if view and view.scout then view.scout:Destroy() end
		views[other] = nil
	end)

	local sinceSent = 0
	RunService.PostSimulation:Connect(function(dt)
		sinceSent += dt
		if sinceSent >= 1 / SEND_RATE then
			sinceSent = 0
			sendOwn()
		end
	end)

	-- До штатной камеры: она уже должна видеть чужих на их местах (скажем, когда они её
	-- заслоняют).
	RunService:BindToRenderStep("OtherCharacters", Enum.RenderPriority.Camera.Value - 1, placeOthers)
end

return CharacterSync
