-- Таймер считает по серверным часам. Для боя приходят позы, а не десятки
-- деталей на каждый кадр. Отрисовка в текущих осях FloatingOrigin.
local Players = game:GetService("Players")
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Clock = require(Shared.RaidClock)
local Day = require(Shared.DayCycle)
local Remotes = require(Shared.Remotes)
local Settings = require(script.Parent.Settings)
local View = require(script.Parent.BuildingView)
local Beast = require(script.Parent.MonsterModel)
local FX = require(script.Parent.ActionEffects)
local player = Players.LocalPlayer
local attack = Remotes.get("DrillAttack")
local rgb,ud = Color3.fromRGB,UDim2.fromOffset
local cream,amber,red,night = rgb(255,242,224),rgb(255,188,96),rgb(255,95,87),rgb(24,20,28)
local RaidView = {}
-- Пока клиент ещё на станции, у рельефа нет сотен активных сеток.
Beast.prepare()
local folder = Instance.new("Folder")
folder.Name,folder.Parent = "RaidCreatures",workspace
local gui = Instance.new("ScreenGui")
gui.Name,gui.IgnoreGuiInset,gui.ResetOnSpawn,gui.Enabled = "BaseWatch",true,false,false
gui.DisplayOrder,gui.Parent = 6,player:WaitForChild("PlayerGui")

local function box(parent,pos,size,color,radius)
	local f=Instance.new("Frame")
	f.Position,f.Size,f.BackgroundColor3,f.BorderSizePixel=pos,size,color,0
	if radius then
		local curve=Instance.new("UICorner")
		curve.CornerRadius,curve.Parent=UDim.new(0,radius),f
	end
	f.Parent=parent
	return f
end
local function label(parent,name,pos,size,textSize,bold)
	local l=Instance.new("TextLabel")
	l.Name,l.Position,l.Size,l.BackgroundTransparency=name,pos,size,1
	l.Font=if bold then Enum.Font.GothamBold else Enum.Font.GothamMedium
	l.TextSize,l.TextColor3,l.TextXAlignment=textSize,cream,Enum.TextXAlignment.Left
	l.Parent=parent
	return l
end
local panel=box(gui,ud(16,78),ud(254,64),night,11)
panel.BackgroundTransparency=.14
local stripe=box(panel,ud(0,12),ud(4,40),amber,3)
local title=label(panel,"Days",ud(16,6),ud(142,22),14,true)
local wave=label(panel,"Night",ud(147,6),ud(93,22),13,true)
local text=label(panel,"Event",ud(16,30),ud(160,25),15,false)
local timer=label(panel,"Countdown",ud(173,28),ud(67,28),21,true)
wave.TextXAlignment,timer.TextXAlignment=Enum.TextXAlignment.Right,Enum.TextXAlignment.Right
local tip=label(gui,"Defense",UDim2.new(.5,0,.5,88),ud(272,31),14,true)
tip.AnchorPoint,tip.TextXAlignment=Vector2.new(.5,0),Enum.TextXAlignment.Center
tip.BackgroundColor3,tip.BackgroundTransparency,tip.Visible=night,.16,false
local curve=Instance.new("UICorner")
curve.Parent=tip
tip.Text="Удерживай ЛКМ или E  ·  атака буром"
local lastFlag,schedule,lastSecond
local function hud(flag)
	if lastFlag~=flag then
		lastFlag,schedule,lastSecond=flag,flag and Clock.schedule(flag),nil
	end
	gui.Enabled=schedule~=nil and not Settings.lesson and not Settings.mouseFree()
	if not gui.Enabled then return end
	local now=Day.clock()
	if lastSecond==math.floor(now*5) then return end
	lastSecond=math.floor(now*5)
	local days,active,remaining,index=Clock.read(schedule,now)
	title.Text="Дней прожито  "..days
	local color=if active then red else amber
	stripe.BackgroundColor3,timer.TextColor3,wave.TextColor3=color,color,color
	wave.Text=if active then "ТРЕВОГА" else "БАЗА"
	local nextWave=player:GetAttribute("NextRaidWave")
	local waitTime=nextWave and nextWave-workspace:GetServerTimeNow()
	local incoming=active and waitTime and waitTime>0 and waitTime<remaining
	text.Text=if incoming then "До новой волны" elseif active then "До конца атаки"
		elseif remaining then "До атаки · ночь "..index else "Полярный день"
	local s=math.ceil(if incoming then waitTime else remaining or 0)
	timer.Text=if remaining then string.format("%02d:%02d",math.floor(s/60),s%60) else "—"
end

local function health(beast,level)
	local bb=Instance.new("BillboardGui")
	bb.Name,bb.Size,bb.MaxDistance="Threat",ud(114,36),55
	bb.StudsOffsetWorldSpace=Vector3.yAxis*(if beast.four then 3.1 else 4.7)*(beast.scale or 1)
	bb.Adornee,bb.Parent=beast.model,beast.model
	local name=label(bb,"Type",ud(0,0),ud(114,20),14,true)
	name.TextXAlignment,name.TextStrokeTransparency=Enum.TextXAlignment.Center,.21
	-- Номер ночи: с каждой твари крепче (server/NightRaids).
	name.Text=(if beast.scale then "БОСС" elseif beast.four then "Гончая" else "Жнец")..(if level and level>1 then " · ур. "..level else "")
	local bg=box(bb,ud(18,23),ud(78,6),night,3)
	return box(bg,ud(0,0),UDim2.fromScale(1,1),if beast.four then red else amber,3)
end

local frame,received,drillTime=nil,0,0
-- Босс — тот же жнец, только крупнее (server/NightRaids).
local BOSS_SCALE=1.8
local actors,sides={},{}
local walls=RaycastParams.new()
walls.FilterType=Enum.RaycastFilterType.Include
walls.FilterDescendantsInstances={workspace.Buildings}
local function remove(id)
	actors[id].beast.model:Destroy()
	actors[id]=nil
end
local function effects(hit)
	local target=frame:toLocal(hit.x,hit.y,hit.z)
	if hit.gun then
		sides[hit.gun]=-(sides[hit.gun] or 1)
		local start=View.fire(hit.gun,target,sides[hit.gun])
		if start then FX.tracer(start,target) end
	end
	if hit.dead then FX.burst(target,rgb(100,63,98),2.8)
	else FX.sparks(target,Vector3.yAxis,amber,7,1.66) end
end

Remotes.get("RaidUpdate").OnClientEvent:Connect(function(list,hits)
	if not frame then return end
	received=os.clock()
	for _,m in list do
		local a=actors[m.id]
		if not a then
			local beast=Beast.new(m.kind,if m.kind=="Boss" then BOSS_SCALE else nil)
			a={beast=beast,health=health(beast,m.level),phase=m.id,speed=0,hit=0}
			actors[m.id]=a
		end
		a.sample=m
		a.health.Size=UDim2.fromScale(m.hp,1)
		a.seen=received
		if m.swing then a.hit=received end
	end
	for id,a in actors do if a.seen~=received then remove(id) end end
	for _,hit in hits do effects(hit) end
end)

function RaidView.update(current,flag,dt)
	frame=current
	hud(flag)
	local now=os.clock()
	for id,a in actors do
		if not frame or now-received>2 then remove(id) continue end
		local m=a.sample
		local at=frame:toLocal(m.x,m.y,m.z)
		local face=frame:directionToLocal(m.face.X,m.face.Y,m.face.Z)
		local goal=CFrame.lookAlong(at,face)
		local blend=1-math.exp(-dt*13)
		a.root=if a.frame==frame then a.root:Lerp(goal,blend) else goal
		a.frame=frame
		a.speed+=((if m.moving then 1 else 0)-a.speed)*blend
		a.phase+=dt*(2+a.speed*(if a.beast.four then 10 else 6))
		local lunge=math.sin(math.clamp((now-a.hit)/.38,0,1)*math.pi)
		a.beast:draw(a.root,a.phase,a.speed,lunge)
		if not a.beast.model.Parent then a.beast.model.Parent=folder end
	end
end

-- Первая тварь на луче выстрела (client/Weapon): номер и точка попадания. Тварь — вертикальный
-- цилиндр от лап до макушки, как у прицела бура; постройки заслоняют.
function RaidView.hitscan(origin: Vector3, direction: Vector3, range: number): (number?, Vector3?)
	local best, dist = nil, range
	for id, a in actors do
		if not a.root then continue end
		local size = a.beast.scale or 1
		local height = (if a.beast.four then 3.6 else 6.7)*size
		local base = a.root.Position
		local depth = (base + Vector3.yAxis*(height*.5) - origin):Dot(direction)
		if depth > 0 and depth < dist then
			local off = origin + direction*depth - base
			if off.X^2 + off.Z^2 < (1.85*size)^2 and off.Y >= 0 and off.Y <= height then
				best, dist = id, depth
			end
		end
	end
	if best and workspace:Raycast(origin, direction*dist, walls) then
		best = nil
	end
	return best, if best then origin + direction*dist else nil
end

function RaidView.targeting()
	return tip.Visible
end

function RaidView.aimDrill(camera,held)
	if not camera or not next(actors) then tip.Visible=false return false end
	local best,dist=nil,11
	for id,a in actors do
		if not a.root then continue end
		local point=a.root.Position
		local size=a.beast.scale or 1
		local height=(if a.beast.four then 3.6 else 6.7)*size
		local eye=camera.CFrame
		local depth=(point+Vector3.yAxis*(height*.5)-eye.Position):Dot(eye.LookVector)
		local aim=eye.Position+eye.LookVector*depth-point
		if depth>0 and depth<dist and aim.X^2+aim.Z^2<(1.85*size)^2 and aim.Y>=0 and aim.Y<=height then
			best,dist=id,depth
		end
	end
	if best and workspace:Raycast(camera.CFrame.Position,camera.CFrame.LookVector*dist,walls) then best=nil end
	tip.Visible=best~=nil
	if best and held and os.clock()>=drillTime then
		drillTime=os.clock()+.31
		attack:FireServer(best)
	end
	return best~=nil
end
return RaidView
