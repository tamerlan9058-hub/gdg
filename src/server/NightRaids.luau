-- Сервер считает бой в метрах относительно мачты, независимо от сдвигов мира у клиентов.
local Players = game:GetService("Players")
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Day = require(Shared.DayCycle)
local Clock = require(Shared.RaidClock)
local Territory = require(Shared.TerritorySpec)
local Spec = require(Shared.BuildingSpec)
local Power = require(Shared.PowerSpec)
local Planet = require(Shared.PlanetSpec)
local Relief = require(Shared.PlanetRelief)
local Remotes = require(Shared.Remotes)
local Flags = require(script.Parent.TerritoryStore)
local Positions = require(script.Parent.PositionStore)
local Inventory = require(script.Parent.InventoryStore)
local update = Remotes.get("RaidUpdate")
local attack = Remotes.get("DrillAttack")

local RADIUS = Territory.RADIUS
local INTERVAL = .16
-- Сила ночи n (первая — 1): с каждой ночью твари крепче и злее, волны начинаются крупнее.
local function strength(n: number)
	return {
		health = 1 + .3*(n-1),
		damage = 1 + .18*(n-1),
		speed = 1 + math.min(.4, .05*(n-1)),
		alive = 40,
		delay = math.max(22, 32 - (n-1)),
		-- Первая ночь — только гончие; дальше доля жнецов растёт.
		stalkers = if n<=1 then 0 else math.min(.6, .25 + .07*(n-2)),
	}
end
-- Волна k за ночь: 2, 4, 6… тварей (с каждой ночью на одну больше), и каждая волна быстрее
-- прежней в WAVE_SPEED раз, но не быстрее MAX_WAVE_SPEED.
local WAVE_SPEED, MAX_WAVE_SPEED = 1.2, 2
local function waveSize(k: number, n: number): number
	return 2*k + (n-1)
end
local function waveSpeed(k: number): number
	return math.min(MAX_WAVE_SPEED, WAVE_SPEED^(k-1))
end
-- Босс приходит, когда до рассвета остаётся меньше BOSS_LEAD секунд.
local BOSS_LEAD = 50
local types = {
	Crawler = {hp=54, speed=12, hit=8, reach=5, height=2.1},
	Stalker = {hp=90, speed=7.6, hit=15, reach=5.6, height=3.6},
	-- Пока это крупный жнец: втрое больше урона и вдесятеро больше здоровья.
	Boss = {hp=900, speed=7.6, hit=40, reach=8, height=4.5},
}
local rng = Random.new()
local nextId = 0
local raids, gunReady, drillReady, watching = {}, {}, {}, {}

local function relative(obj, f)
	return Vector3.new(obj.x-f.x, obj.y-f.y, obj.z-f.z)
end

local function ground(f, point)
	local x, y, z = f.x-Planet.centerX+point.X, f.y-Planet.centerY+point.Y, f.z-Planet.centerZ+point.Z
	local d = math.sqrt(x*x+y*y+z*z)
	local nx, ny, nz = x/d,y/d,z/d
	return point + Vector3.new(nx,ny,nz)*(Planet.radius + Relief.height(nx,ny,nz,0)-d)
end

local function defender(player, f)
	local pose = Positions.get(player)
	if not pose or pose.inStation or pose.piloting or os.clock()-pose.receivedAt>2
		or player:GetAttribute("TutorialStep") or not Territory.friendly(f,player)
		or Territory.distanceSquared(f,pose.x,pose.y,pose.z)>RADIUS^2 then return end
	local h = pose.character:FindFirstChildOfClass("Humanoid")
	if h and h.Health>0 then return relative(pose,f),h end
end

-- Пересекает ли отрезок повёрнутый объём постройки?
local function intersects(piece, origin, delta)
	local rot = piece.rotation
	local p, d = rot:VectorToObjectSpace(origin), rot:VectorToObjectSpace(delta)
	local half = Spec.defs[piece.kind].size*.5
	local enter, leave = 0,1
	for _,axis in {"X","Y","Z"} do
		if math.abs(d[axis])<1e-5 then
			if math.abs(p[axis])>half[axis] then return false end
		else
			local a,b = (-half[axis]-p[axis])/d[axis],(half[axis]-p[axis])/d[axis]
			enter = math.max(enter,math.min(a,b))
			leave = math.min(leave,math.max(a,b))
			if enter>leave then return false end
		end
	end
	return true
end

local function clear(r, a, b, gun)
	local delta = b-a
	for _,block in r.blocks do
		if block.piece~=gun and intersects(block.piece,a-block.pos,delta) then return false end
	end
	local n = math.ceil(delta.Magnitude/7)
	for i=1,n-1 do
		local point = a+delta*(i/n)
		if (ground(r.flag,point)-point):Dot(r.up)>.05 then return false end
	end
	return true
end

-- На открытые плиты можно шагнуть. Стена на их краю по-прежнему блокирует путь.
local function stepOntoFloor(r,point)
	for _,block in r.blocks do
		local piece = block.piece
		if piece.kind~="Floor" or (point-block.pos).Magnitude>8 then continue end
		local localPos = piece.rotation:VectorToObjectSpace(point-block.pos)
		local lift = Spec.defs.Floor.size.Y*.5-localPos.Y
		if math.max(math.abs(localPos.X),math.abs(localPos.Z))<=Spec.GRID*.5 and lift>0 and lift<2.2 then
			return point+r.up*lift
		end
	end
	return point
end

local function walkable(r, pos, height, other)
	if pos.Magnitude>RADIUS-2 then return false end
	local mid = pos+r.up*height
	for _,block in r.blocks do
		local p = block.piece
		if other and p.kind=="Floor" and (block.pos-pos):Dot(r.up)<2.2-Spec.defs.Floor.size.Y*.5 then continue end
		if (mid-block.pos).Magnitude<16 and Spec.touches(p,r.flag.x+mid.X,r.flag.y+mid.Y,r.flag.z+mid.Z,1.25,height*2) then
			return false
		end
	end
	for _,mob in r.mobs do
		if mob~=other and (pos-mob.pos).Magnitude<3.7 then return false end
	end
	return true
end

local function nearest(r, pos)
	local best, distance = nil, math.huge
	for _,t in r.targets do
		local d = (t.pos-pos).Magnitude
		if d<distance then best,distance = t,d end
	end
	return best,distance
end

local function planar(r,v)
	return v-r.up*v:Dot(r.up)
end

local function spawnMob(r, kind, near, power, pace)
	local spec = types[kind]
	local tangent = if math.abs(r.up.Y)<.95 then Vector3.yAxis else Vector3.xAxis
	local right = r.up:Cross(tangent).Unit
	for _=1,12 do
		local axis = CFrame.fromAxisAngle(r.up,rng:NextNumber(0,math.pi*2))*right
		local pos = ground(r.flag,near*.87+axis*rng:NextNumber(65,106))
		local t,dist = nearest(r,pos)
		local dir = planar(r,t.pos-pos)
		if dist>46 and dir.Magnitude>30 and walkable(r,pos,spec.height,nil) then
			nextId += 1
			local hp = math.round(spec.hp*power.health)
			table.insert(r.mobs,{id=nextId,kind=kind,pos=pos,face=dir.Unit,hp=hp,maxHp=hp,spec=spec,
				speed=spec.speed*power.speed*(pace or 1),hit=math.round(spec.hit*power.damage),level=r.night,
				nextHit=0,side=if nextId%2==0 then 1 else -1})
			return true
		end
	end
	return false
end

local function chest(r,m)
	return m.pos+r.up*m.spec.height
end

local function chase(r,m,now,dt)
	local t = nearest(r,m.pos)
	local d = (t.pos-chest(r,m)).Magnitude
	local dir = planar(r,t.pos-m.pos)
	m.moving, m.swing = false,false
	if dir.Magnitude>.1 then m.face = dir.Unit end
	if d<m.spec.reach and clear(r,chest(r,m),t.pos) then
		if now>=m.nextHit then
			m.nextHit,m.swing = now+1.65,true
			t.h:TakeDamage(m.hit)
		end
		return
	end
	if dir.Magnitude<.1 then return end
	-- При встрече со стеной сохраняем сторону обхода до следующего свободного шага.
	for _,angle in {0, .87, 1.56, -.87, -1.56} do
		local heading = CFrame.fromAxisAngle(r.up,angle*m.side)*dir.Unit
		local stride = math.min(m.speed*dt,dir.Magnitude)
		-- Последний шаг заканчивается на дистанции удара, не внутри камеры игрока.
		if angle==0 and d>=m.spec.reach then stride=math.min(stride,d-m.spec.reach+.15) end
		local point = stepOntoFloor(r,ground(r.flag,m.pos+heading*stride))
		if math.abs((point-m.pos):Dot(r.up))<2.6 and walkable(r,point,m.spec.height,m) then
			m.pos,m.face,m.moving = point,heading,true
			if angle<0 then m.side = -m.side end
			break
		end
	end
end

local function damage(r,m,amount,gun)
	local p = chest(r,m)
	m.hp -= amount
	table.insert(r.hits,{gun=gun,x=r.flag.x+p.X,y=r.flag.y+p.Y,z=r.flag.z+p.Z,dead=m.hp<=0})
end

local function fire(r, gun, now)
	if (gunReady[gun.id] or 0)>now then return end
	local origin = relative(gun,r.flag)+gun.rotation.UpVector*1.35
	local best,range = nil,Power.TURRET_RANGE
	for _,m in r.mobs do
		local target = chest(r,m)
		local d = (target-origin).Magnitude
		if m.hp>0 and d<=range and clear(r,origin,target,gun) then
			best,range = m,d
		end
	end
	if best then
		gunReady[gun.id] = now+.48
		damage(r,best,18,gun.id)
	end
end

local function defense(r, pieces, states, now, dt)
	table.clear(r.blocks)
	local guns = {}
	for id,p in pieces do
		if Spec.distanceSquared(p,r.flag.x,r.flag.y,r.flag.z) > (RADIUS+Power.TURRET_RANGE)^2 then continue end
		if p.kind=="Turret" and states[id] and states[id].on then
			table.insert(guns,p)
		end
		if not (p.kind=="Door" and p.open) and p.kind~="WallLamp" and p.kind~="CeilingLamp" then
			table.insert(r.blocks,{piece=p,pos=relative(p,r.flag)})
		end
	end
	local power = strength(r.night)
	-- Новая ночь: волны снова с первой, босс ещё не приходил.
	if r.waveNight ~= r.night then
		r.waveNight, r.waveIndex, r.bossDone = r.night, 0, false
	end
	if now>=r.wave then
		local target = r.targets[rng:NextInteger(1,#r.targets)].pos
		r.waveIndex += 1
		local pace = waveSpeed(r.waveIndex)
		for _=1,waveSize(r.waveIndex,r.night) do
			if #r.mobs>=power.alive then break end
			spawnMob(r,if rng:NextNumber()<power.stalkers then "Stalker" else "Crawler",target,power,pace)
		end
		r.wave = now + power.delay
		r.nextWave = workspace:GetServerTimeNow()+power.delay
	end
	if not r.bossDone and r.left and r.left < BOSS_LEAD then
		-- Не нашлось места — попробуем на следующем шаге.
		r.bossDone = spawnMob(r,"Boss",r.targets[rng:NextInteger(1,#r.targets)].pos,power,math.min(1.5,waveSpeed(r.waveIndex)))
	end
	for _,gun in guns do fire(r,gun,now) end
	local bodies = {}
	for i=#r.mobs,1,-1 do
		local m = r.mobs[i]
		if m.hp<=0 then
			table.remove(r.mobs,i)
		else
			chase(r,m,now,dt)
			table.insert(bodies,{id=m.id,kind=m.kind,x=r.flag.x+m.pos.X,y=r.flag.y+m.pos.Y,z=r.flag.z+m.pos.Z,
				face=m.face,hp=m.hp/m.maxHp,swing=m.swing,moving=m.moving,level=m.level})
		end
	end
	-- Один общий снимок всех видимых участков для каждого наблюдателя.
	return bodies
end

local function tickRaids(pieces,states,dt)
	local now,t = os.clock(),Day.clock()
	local flags = Flags.all()
	local players = Players:GetPlayers()
	local packets = {}
	local waves = {}
	for id in gunReady do if not pieces[id] then gunReady[id]=nil end end
	for owner,r in raids do if flags[owner]~=r.flag then raids[owner]=nil end end
	for owner,f in flags do
		-- Пока хозяина нет, база неуязвима: ночь для неё не наступает.
		if not Players:GetPlayerByUserId(owner) then
			raids[owner] = nil
			continue
		end
		local r = raids[owner]
		if not r then
			r = {flag=f,schedule=Clock.schedule(f),mobs={},hits={},blocks={},wave=0,targets={},
				up=Vector3.new(f.x-Planet.centerX,f.y-Planet.centerY,f.z-Planet.centerZ).Unit}
			raids[owner]=r
		end
		local _,active,left,night = Clock.read(r.schedule,t)
		r.night = night
		r.left = if active then left else nil
		table.clear(r.targets)
		if active then
			for _,p in players do
				local pos,h = defender(p,f)
				if pos then table.insert(r.targets,{pos=pos,h=h}) end
			end
		end
		if #r.targets==0 then
			table.clear(r.mobs)
			table.clear(r.hits)
			r.wave=0
			continue
		end
		local bodies = defense(r,pieces,states,now,dt)
		if #bodies<strength(r.night).alive then waves[owner]=r.nextWave end
		if #bodies>0 or #r.hits>0 then
			for _,p in players do
				local pose = Positions.get(p)
				if not pose or pose.inStation or relative(pose,f).Magnitude>RADIUS+220 then continue end
				local packet = packets[p] or {bodies={},hits={}}
				packets[p] = packet
				for _,m in bodies do table.insert(packet.bodies,m) end
				for _,hit in r.hits do table.insert(packet.hits,hit) end
			end
		end
		table.clear(r.hits)
	end
	for _,p in players do
		-- Между волнами пакетов с позами может вообще не быть.
		local wave = waves[p.UserId]
		if p:GetAttribute("NextRaidWave")~=wave then p:SetAttribute("NextRaidWave",wave) end
		local packet = packets[p]
		if packet then
			update:FireClient(p,packet.bodies,packet.hits)
			watching[p]=true
		elseif watching[p] then
			update:FireClient(p,{},{})
			watching[p]=nil
		end
	end
end

local function drill(player,id)
	local now = os.clock()
	if type(id)~="number" or now<(drillReady[player] or 0) then return end
	drillReady[player] = now+.25
	local tool = player.Character and player.Character:FindFirstChildOfClass("Tool")
	if not tool or tool.Name~="Drill" or Inventory.count(player,"Drill")==0 then return end
	for owner,r in raids do
		if #r.mobs==0 or Flags.all()[owner]~=r.flag then continue end
		local pos = defender(player,r.flag)
		if not pos then continue end
		for _,m in r.mobs do
			if m.id==id and m.hp>0 and (chest(r,m)-pos).Magnitude<=12 and clear(r,pos,chest(r,m)) then
				damage(r,m,18,nil)
				return
			end
		end
	end
end

local Raids = {}

-- Выстрел из автомата (server/Weapons): та же проверка, что у бура, но дальше. true — попал.
function Raids.shoot(player: Player, id: number, amount: number, range: number): boolean
	for owner,r in raids do
		if #r.mobs==0 or Flags.all()[owner]~=r.flag then continue end
		local pos = defender(player,r.flag)
		if not pos then continue end
		local eye = pos+r.up*1.5
		for _,m in r.mobs do
			if m.id==id and m.hp>0 and (chest(r,m)-eye).Magnitude<=range and clear(r,eye,chest(r,m)) then
				damage(r,m,amount,nil)
				return true
			end
		end
	end
	return false
end
function Raids.start(pieces,getStates)
	attack.OnServerEvent:Connect(drill)
	Players.PlayerRemoving:Connect(function(p) watching[p],drillReady[p]=nil,nil end)
	task.spawn(function()
		while true do
			local dt = task.wait(INTERVAL)
			tickRaids(pieces,getStates(),math.min(dt,.2))
		end
	end)
end
return Raids
