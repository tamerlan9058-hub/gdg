-- Расчёт электросетей базы. Сеть — детали, связанные проводами, и соседние крыши.
-- Панели дают ток по высоте солнца над собой, батареи копят излишек. Нехватку первыми
-- чувствуют лампы, потом генераторы: кислород важнее света.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local DayCycle = require(Shared:WaitForChild("DayCycle"))
local Power = require(Shared:WaitForChild("PowerSpec"))
local Spec = require(Shared:WaitForChild("BuildingSpec"))

export type Wire = { id: number, a: number, b: number, owner: number }
-- Что видят клиенты: выработка панели, заряд батареи 0..1, работа генератора или ламп.
-- net — приход минус расход сети, единиц в секунду, capacity — ёмкость всех её батарей:
-- по ним видно, на сколько хватит запаса.
export type State = Power.State
export type Dome = { x: number, y: number, z: number, radius: number }

local PowerGrid = {}

-- Заряд батарей и время до следующей штуки льда живут только здесь.
local charge: { [number]: number } = {}
local burning: { [number]: number } = {}

local paused: { [number]: boolean } = {}

-- Заряд батареи для сохранения базы (server/Persistence) и его возврат при загрузке.
function PowerGrid.charge(id: number): number?
	return charge[id]
end

function PowerGrid.setCharge(id: number, value: number)
	charge[id] = math.max(0, value)
end

function PowerGrid.forget(id: number)
	charge[id], burning[id], paused[id] = nil, nil, nil
end

local function networks(pieces: { [number]: Spec.Piece }, wires: { [number]: Wire }): { { Spec.Piece } }
	local links: { [number]: { number } } = {}
	local function link(a: number, b: number)
		links[a] = links[a] or {}
		table.insert(links[a], b)
	end
	local roofs = {}
	for id, piece in pieces do
		if Spec.wired[piece.kind] then
			links[id] = links[id] or {}
		end
		if piece.kind=="CeilingLamp" and piece.host and pieces[piece.host] then
			link(id,piece.host)
			link(piece.host,id)
		end
		if Spec.roofs[piece.kind] then
			table.insert(roofs, piece)
		end
	end
	for _, wire in wires do
		link(wire.a, wire.b)
		link(wire.b, wire.a)
	end
	for i, a in roofs do
		for j = i + 1, #roofs do
			local b = roofs[j]
			if Spec.distanceSquared(a, b.x, b.y, b.z) <= (Spec.GRID + 2) ^ 2 and Spec.roofsTouch(a, b) then
				link(a.id, b.id)
				link(b.id, a.id)
			end
		end
	end
	local seen, list = {}, {}
	for id in links do
		if seen[id] then
			continue
		end
		local net, queue = {}, { id }
		seen[id] = true
		while #queue > 0 do
			local current = table.remove(queue) :: number
			table.insert(net, pieces[current])
			for _, other in links[current] do
				if not seen[other] and pieces[other] then
					seen[other] = true
					table.insert(queue, other)
				end
			end
		end
		table.insert(list, net)
	end
	return list
end

-- Шаг всех сетей. Возвращает состояние каждой детали сети и работающие купола.
function PowerGrid.step(pieces: { [number]: Spec.Piece }, wires: { [number]: Wire }, dt: number, time: number?): ({ [number]: State }, { Dome })
	local states: { [number]: State } = {}
	local domes: { Dome } = {}
	local sx, sy, sz = DayCycle.sun(time)
	for _, network in networks(pieces, wires) do
		local produced, stored, capacity, nightDraw = 0,0,0,0
		local batteries, generators, lamps, skylights, turrets = {}, {}, {}, {}, {}
		local hasPanel = false
		local function elevation(piece)
			local up = piece.rotation.UpVector
			return up.X*sx + up.Y*sy + up.Z*sz
		end
		for _, piece in network do
			local id = piece.id
			if piece.kind=="Solar" then
				hasPanel = true
				local output = Power.SOLAR_PEAK * math.max(0,elevation(piece))
				produced += output
				states[id] = {output=output}
			elseif piece.kind=="Battery" then
				table.insert(batteries,piece)
				stored += charge[id] or 0
				capacity += Power.BATTERY
			elseif piece.kind=="Generator" then
				if (piece.ice or 0)>0 then nightDraw += Power.GENERATOR_DRAW end
				table.insert(generators,piece)
			elseif piece.kind=="Turret" then
				nightDraw += Power.TURRET_DRAW
				table.insert(turrets,piece)
			elseif piece.kind=="Skylight" then
				table.insert(skylights,piece)
			elseif Power.LIGHT_DRAW[piece.kind] then
				nightDraw += Power.LIGHT_DRAW[piece.kind]
				table.insert(lamps,piece)
			end
		end
		-- Сначала кислород. После разрядки ждём устойчивой выработки
		-- либо небольшого запаса, чтобы купол не мигал каждую секунду.
		local energy = stored + produced*dt
		local linked = hasPanel or capacity>0
		for _,roof in skylights do states[roof.id]={linked=linked} end
		local demand = 0
		local shortage = false
		table.sort(generators,function(a,b) return a.id<b.id end)
		for _,generator in generators do
			local id = generator.id
			local fueled = (generator.ice or 0)>0
			if fueled then demand += Power.GENERATOR_DRAW end
			local stable = not paused[id] or produced>=demand or stored>=Power.GENERATOR_DRAW*20
			local on = fueled and stable and energy>=Power.GENERATOR_DRAW*dt
			paused[id] = fueled and not on
			if paused[id] then shortage = true end
			if on then
				energy -= Power.GENERATOR_DRAW*dt
				local elapsed = (burning[id] or 0)+dt
				local used = math.floor(elapsed/Power.ICE_SECONDS)
				burning[id] = elapsed%Power.ICE_SECONDS
				generator.ice = math.max(0,(generator.ice or 0)-used)
				local x,y,z = Spec.domeCenter(generator)
				table.insert(domes,{x=x,y=y,z=z,radius=Power.LEVELS[generator.level or 1].radius})
			end
			states[id] = {on=on, linked=linked, ice=generator.ice or 0, level=generator.level or 1}
		end
		-- В сумерках сначала питаем отдельные светильники, затем подсветку крыш.
		local reserve = shortage or (demand>0 and capacity>0 and stored<=capacity*Power.RESERVE and produced<nightDraw)
		-- Кислород и его аварийный запас важнее обороны. Днём приводы выключены.
		table.sort(turrets,function(a,b) return a.id < b.id end)
		for _,turret in turrets do
			local dark = elevation(turret) < 0
			local cost = Power.TURRET_DRAW*dt
			local on = dark and not reserve and energy >= cost
			if on then energy -= cost end
			states[turret.id] = {on=on, dark=dark, linked=linked, reserve=reserve}
		end
		table.sort(lamps,function(a,b)
			if (a.kind=="Roof")~=(b.kind=="Roof") then return b.kind=="Roof" end
			return a.id<b.id
		end)
		for _,lamp in lamps do
			local dark = elevation(lamp)<Power.LIGHT_ELEVATION
			local cost = Power.LIGHT_DRAW[lamp.kind]*dt
			local lit = dark and not reserve and energy>=cost
			if lit then energy -= cost end
			states[lamp.id] = {on=lit,dark=dark,linked=linked,reserve=reserve}
		end
		-- Заряд делится поровну только внутри одной связной сети.
		local left = math.clamp(energy,0,capacity)
		for _,battery in batteries do
			charge[battery.id] = left/#batteries
			states[battery.id] = {
				charge=left/capacity, net=(energy-stored)/dt, capacity=capacity,
				nightDraw=nightDraw, linked=hasPanel, reserve=reserve,
			}
		end
	end
	return states,domes
end

return PowerGrid
