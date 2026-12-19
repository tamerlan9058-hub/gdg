-- Только короткие местные эффекты. Геометрия стройки, её коллизии и проверка
-- сервером не зависят от движения декоративных деталей.
local TweenService = game:GetService("TweenService")
local v, cf, rot, rgb = Vector3.new, CFrame.new, CFrame.Angles, Color3.fromRGB
local cyan, gold, white = rgb(58,221,255), rgb(255,168,48), rgb(255,253,218)
local fx = {}
local group = Instance.new("Folder")
group.Name = "ActionEffects"
group.Parent = workspace
local count, limit = 0,84
local rng = Random.new()

local function close(pos)
	local camera = workspace.CurrentCamera
	return camera and (camera.CFrame.Position-pos).Magnitude < 78
end

local function piece(pose, size, color, material)
	if count >= limit then return nil end
	count += 1
	local p = Instance.new("Part")
	p.Name = "Spark"
	p.Anchored, p.CastShadow = true,false
	p.CanCollide,p.CanTouch,p.CanQuery = false,false,false
	p.Size,p.Color,p.Material,p.CFrame = size,color,material or Enum.Material.Neon,pose
	p.Parent = group
	return p
end

local function animate(p,t,goal,delayTime)
	-- Траектория замедляется, а цвет сохраняется до середины полёта.
	if goal.Transparency==1 then
		goal.Transparency = nil
		TweenService:Create(p,TweenInfo.new(t*.56,Enum.EasingStyle.Quad,Enum.EasingDirection.In,0,false,t*.44),{Transparency=1}):Play()
	end
	local tween = TweenService:Create(p,TweenInfo.new(t,Enum.EasingStyle.Quad,Enum.EasingDirection.Out,0,false,delayTime or 0),goal)
	tween.Completed:Once(function()
		count -= 1
		p:Destroy()
	end)
	tween:Play()
end

-- Направленные искры. Ограничение общее для всей сцены, в том числе массового обвала.
function fx.sparks(center,normal,color,n,radius)
	if not close(center) then return end
	for i=1,n do
		local dir = (rng:NextUnitVector()+normal*.74).Unit
		local length = rng:NextNumber(.55,1.2)*radius
		local pose = CFrame.lookAlong(center,dir)
		local p = piece(pose,v(.063,.063,length*.36),if i%3==0 then white else color)
		if not p then break end
		animate(p,rng:NextNumber(.18,.39),{CFrame=pose*cf(0,0,-length), Size=v(.018,.018,.06), Transparency=1})
	end
end

function fx.tracer(start,target)
	local delta=target-start
	if delta.Magnitude<.05 then return end
	local p=piece(CFrame.lookAlong(start+delta*.5,delta),v(.14,.14,delta.Magnitude),cyan)
	if p then animate(p,.14,{Size=v(.02,.02,delta.Magnitude),Transparency=1}) end
	fx.sparks(start,delta.Unit,cyan,4,1.04)
end

function fx.burst(center,color,radius)
	if not close(center) then return end
	fx.sparks(center,Vector3.yAxis,gold,13,radius*1.14)
	for i=1,10 do
		local dir = rng:NextUnitVector()
		local delta = v(dir.X,.12+math.abs(dir.Y)*.8,dir.Z)*radius
		local pose = cf(center+delta*.12)*rot(i*2,i*.74,i*.34)
		local d = rng:NextNumber(.13,.32)*math.min(radius,2.2)
		local p = piece(pose,v(d,d*.76,d*.65),if i%2==1 then color else color:Lerp(white,.3),Enum.Material.Slate)
		if not p then break end
		animate(p,rng:NextNumber(.35,.63),{CFrame=cf(delta)*pose*rot(2,1,.8), Size=v(.042,.042,.042),Transparency=1})
	end
end

function fx.assemble(model)
	local box,size = model:GetBoundingBox()
	if not close(box.Position) then return end
	-- Короткая голубая проекция собирается снизу вверх. Настоящие части
	-- остаются на местах даже при переносе координат или открытии двери.
	local up = box.UpVector
	local flat = size.Y < 2
	local start = box*cf(0,-size.Y/2,0)
	local focus = box.Position+up*(if flat then size.Y/2 else 0)
	fx.sparks(focus,up,cyan,14,math.min(size.Magnitude*.39,4.6))
	local scan = piece(start,v(size.X+.1,.085,size.Z+.1),cyan)
	if scan then
		scan.Transparency = .32
		animate(scan,.48,{CFrame=start*cf(0,size.Y+.2,0),Transparency=.94})
	end
	for _,part in model:GetChildren() do
		if not part:IsA("BasePart") or part.Transparency>=1 then continue end
		local goal = part.CFrame
		local y = start:PointToObjectSpace(goal.Position).Y
		local delayTime = math.clamp(y/size.Y,0,1)*.17
		local copy = piece(goal+up*(.6+delayTime*5),part.Size*.79,cyan)
		if not copy then break end
		copy.Name,copy.Shape,copy.Transparency = "Assembly",part.Shape,.49
		local was = part.LocalTransparencyModifier
		part.LocalTransparencyModifier = 1
		animate(copy,.29,{CFrame=goal,Size=part.Size,Color=part.Color,Transparency=.15},delayTime)
		task.delay(.27+delayTime,function()
			if part.Parent then part.LocalTransparencyModifier=was end
		end)
	end
end

function fx.dismantle(model)
	local box,size = model:GetBoundingBox()
	if not close(box.Position) then return end
	local center = box.Position
	local up = box.UpVector
	if size.Y<2 then center += up*size.Y*.5 end
	fx.burst(center,gold,2.6)
	-- Показываем несколько крупных фрагментов даже у цельной плиты.
	for x=-1,1 do
		for y=-1,1 do
			local flat = size.Y<2
			local step = if flat then v(size.X/3,.28,size.Z/3) else v(size.X/3,size.Y/3,math.min(.4,size.Z))
			local offset = if flat then v(x,0,y) else v(x,y,0)
			local pose = cf(center)*box.Rotation*cf(step*offset)
			local p = piece(pose,step*.87,if x==y then rgb(122,151,174) else rgb(64,83,106),Enum.Material.Metal)
			if not p then return end
			local jump = up*rng:NextNumber(.5,1.55)+rng:NextUnitVector()*.9
			animate(p,rng:NextNumber(.4,.63),{CFrame=cf(jump)*pose*rot(.55*x,1.12,.65*y),Size=step*.14,Transparency=1})
		end
	end
end

function fx.cable(wire,connected)
	if not wire or not close(wire.Position) then return end
	local color = if connected then cyan else gold
	for _,s in {-1,1} do
		fx.sparks(wire.Position+wire.CFrame.LookVector*wire.Size.Z*.5*s,Vector3.yAxis,color,7,1.35)
	end
	local pulse = piece(wire.CFrame,wire.Size+v(.16,.16,0),color)
	if pulse then animate(pulse,.34,{Size=wire.Size,Transparency=1}) end
end

return fx
