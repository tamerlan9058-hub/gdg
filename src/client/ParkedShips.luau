-- Корабли других игроков, стоящие на планете. Свой корабль каждый клиент рисует сам
-- (ScoutFlight), а где стоит чужой — узнаёт от сервера (server/ParkedShips): владелец сообщает
-- место, как только посадил корабль, и nil, когда взлетел или стоит в ангаре станции (там у
-- каждого только свой). Чужие корабли твёрдые, как свой: на них можно залезть.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Remotes = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Remotes"))
local FloatingOrigin = require(script.Parent.FloatingOrigin)

-- Чужой корабль рисуем ближе этого к нулю рамки, студы.
local DRAW_RANGE = 8000
-- Своё место сообщаем, если корабль сдвинулся дальше этого, и не чаще раза в RESEND секунд.
local MOVED = 1
local RESEND = 0.3

local shipPark = Remotes.get("ShipPark")
local shipParked = Remotes.get("ShipParked")

type Other = { x: number, y: number, z: number, rotation: CFrame, model: Model?, placedIn: FloatingOrigin.Frame? }

local ParkedShips = {}

local others: { [Player]: Other } = {}
-- Что сообщили о своём: nil — «нет на планете».
local sent: { x: number, y: number, z: number, rotation: CFrame }? = nil
local sentNothing = true
local lastSend = 0

local function makeModel(): Model
	local model = ReplicatedStorage:WaitForChild("Assets"):WaitForChild("ScoutShip"):Clone()
	model.PrimaryPart = model:FindFirstChild("Root") :: BasePart
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			part.Anchored = true
			part.CanTouch = false
			-- Твёрдые, как у своего корабля (ScoutFlight): корпус и опоры.
			part.CanCollide = part.Name:match("^Gear_") ~= nil or part.Name:match("^Ext_") ~= nil
		end
	end
	return model
end

local function forget(owner: Player)
	local other = others[owner]
	if other and other.model then
		other.model:Destroy()
	end
	others[owner] = nil
end

-- Своё: сообщить, где стоит корабль, или что его на планете нет.
local function report(ship: any, inStation: boolean)
	local now = os.clock()
	if now - lastSend < RESEND then
		return
	end
	local frame = FloatingOrigin.current
	if ship.active or inStation then
		if not sentNothing then
			sentNothing, sent, lastSend = true, nil, now
			shipPark:FireServer(nil)
		end
		return
	end
	local root = ship.body:FindFirstChild("Root") :: BasePart?
	if not root then
		return
	end
	local cf = root.CFrame
	local x, y, z = frame:toReal(cf.Position)
	local rotation = frame:rotation():Inverse() * cf.Rotation
	if sent and not sentNothing then
		local dx, dy, dz = x - sent.x, y - sent.y, z - sent.z
		if dx * dx + dy * dy + dz * dz < MOVED * MOVED and sent.rotation.LookVector:Dot(rotation.LookVector) > 0.9999 then
			return
		end
	end
	sent, sentNothing, lastSend = { x = x, y = y, z = z, rotation = rotation }, false, now
	shipPark:FireServer(x, y, z, rotation)
end

-- Каждый кадр после своего корабля: сообщить своё и поставить чужие в текущую рамку.
function ParkedShips.update(ship: any, inStation: boolean)
	report(ship, inStation)
	local frame = FloatingOrigin.current
	for _, other in others do
		if other.placedIn == frame then
			continue
		end
		other.placedIn = frame
		local position = frame:toLocal(other.x, other.y, other.z)
		if position.Magnitude > DRAW_RANGE then
			if other.model then
				other.model.Parent = nil
			end
			continue
		end
		local model = other.model or makeModel()
		other.model = model
		model:PivotTo(CFrame.new(position) * frame:rotation() * other.rotation)
		model.Parent = Workspace
	end
end

function ParkedShips.start()
	shipParked.OnClientEvent:Connect(function(owner: Player, x: number?, y: number?, z: number?, rotation: CFrame?)
		if owner == Players.LocalPlayer then
			return
		end
		if x == nil or y == nil or z == nil or rotation == nil then
			forget(owner)
			return
		end
		local other = others[owner] or {} :: any
		other.x, other.y, other.z, other.rotation, other.placedIn = x, y, z, rotation, nil
		others[owner] = other
	end)
	Players.PlayerRemoving:Connect(forget)
end

return ParkedShips
