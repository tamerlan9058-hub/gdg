-- Рисуем только руку владельца отдельной камерой. Так инструмент не проходит
-- сквозь стену при подходе и не прыгает из-за смены начала координат.
local Players = game:GetService("Players")
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Tools = require(Shared:WaitForChild("ToolModels"))
local Settings = require(script.Parent.Settings)
local player = Players.LocalPlayer
local v, cf, rot, rgb = Vector3.new, CFrame.new, CFrame.Angles, Color3.fromRGB
local ToolView = {}
local frame, model, equipped
local rotor = {}
local raised, spin, rev, phase, clock = 0,0,0,0,0
local strike, pulse = 1,1
local working, beam = false,nil
-- Автомат (client/Weapon): отдача после выстрела, вспышка и прицеливание в оптику.
local kick, flash, scoped = 0, 0, false

local function glove(m)
	local dark, pad, ivory = rgb(34,46,65), rgb(73,90,113), rgb(224,233,242)
	local function block(size,pose,color)
		local p = Instance.new("Part")
		p.Name = "Glove"
		p.Size,p.CFrame,p.Color = size,pose,color
		p.Anchored,p.CanCollide,p.CanQuery,p.CanTouch = true,false,false,false
		p.Parent = m
	end
	block(v(.31,.4,.34),cf(.085,-.037,.03),dark)
	for i=0,3 do
		block(v(.21,.088,.235),cf(-.089,.096-i*.095,-.048)*rot(0,-.12,0),pad)
	end
	block(v(.153,.14,.27),cf(-.092,.055,.12)*rot(.3,.18,.3),dark)
	block(v(.31,.255,.15),cf(.087,-.024,.175),pad)
	local wrist = cf(.102,-.083,.135)*rot(.69,.29,-.14)
	block(v(.39,.355,.2),wrist*cf(0,0,.135),dark)
	block(v(.449,.404,.101),wrist*cf(0,0,.253),rgb(255,120,36))
	block(v(.429,.409,.133),wrist*cf(0,0,.365),dark)
	block(v(.452,.432,.055),wrist*cf(0,0,.39),rgb(79,222,251))
	block(v(.492,.47,1.25),wrist*cf(0,0,1.04),ivory)
end

local function create()
	local gui = Instance.new("ScreenGui")
	gui.Name,gui.IgnoreGuiInset,gui.ResetOnSpawn = "SuitTools",true,false
	gui.DisplayOrder = 1
	frame = Instance.new("ViewportFrame")
	frame.Name = "Hand"
	frame.AnchorPoint = Vector2.one
	frame.Position = UDim2.fromScale(1.012,1.045)
	frame.BackgroundTransparency = 1
	frame.Active = false
	frame.Ambient = rgb(139,159,188)
	frame.LightColor = rgb(255,234,208)
	frame.LightDirection = v(.65,-1,-.63)
	local camera = Instance.new("Camera")
	camera.FieldOfView, camera.CFrame = 30,cf(0,0,5)
	camera.Parent,frame.CurrentCamera = frame,camera
	frame.Parent = gui
	beam = Instance.new("Frame")
	beam.Name = "Plasma"
	beam.Visible = false
	beam.BorderSizePixel = 0
	beam.BackgroundColor3 = rgb(77,228,255)
	beam.BackgroundTransparency = .56
	beam.AnchorPoint = Vector2.new(.5,.5)
	beam.Parent = gui
	local core = Instance.new("Frame")
	core.AnchorPoint,core.Position = Vector2.new(.5,.5),UDim2.fromScale(.5,.5)
	core.Size = UDim2.new(1,0,0,2)
	core.BorderSizePixel,core.BackgroundColor3 = 0,rgb(224,255,255)
	core.Parent = beam
	local function resize()
		local side = math.min(gui.AbsoluteSize.Y*.65, gui.AbsoluteSize.X*.56)
		frame.Size = UDim2.fromOffset(side,side)
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(resize)
	gui.Parent = player:WaitForChild("PlayerGui")
	resize()
end

local function change(id)
	if model then model:Destroy() end
	table.clear(rotor)
	equipped, raised, rev, spin, pulse, strike = id,0,0,0,1,1
	model = id and Tools.make(id)
	if not model then return end
	glove(model)
	local axis = cf(0,.43,0)
	for _,p in model:GetChildren() do
		if p.Name=="Bit" then rotor[p]=axis:ToObjectSpace(p.CFrame) end
	end
	model.Parent = frame
end

function ToolView.drill(active)
	working = active
end

function ToolView.hit()
	if strike >= .3 then strike = 0 end
end

function ToolView.place()
	pulse = 0
end

function ToolView.shoot()
	kick, flash = 1, .05
end

-- В оптике руку с автоматом не рисуем: вместо неё окуляр на весь экран.
function ToolView.scope(active: boolean)
	scoped = active
end

function ToolView.update(dt, id, hidden)
	if not frame then create() end
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local replica = character and character:FindFirstChildOfClass("Tool")
	-- Штатная камера скрывает тело, но оставляет Tool видимым.
	if replica and replica:GetAttribute("CosmosItem") then
		for _,p in replica:GetChildren() do
			if p:IsA("BasePart") and p.LocalTransparencyModifier~=1 then p.LocalTransparencyModifier=1 end
		end
	end
	if equipped ~= id then change(id) end
	beam.Visible = false
	frame.Visible = model ~= nil and not hidden and not scoped and not Settings.mouseFree() and humanoid~=nil and humanoid.Health>0
	if not frame.Visible then
		raised, rev, strike, pulse = 0,0,1,1
		return
	end
	dt = math.min(dt,.09)
	clock += dt
	raised = math.min(1, raised+dt*4.8)
	strike,pulse = math.min(1,strike+dt*2.6),math.min(1,pulse+dt*3.4)
	local moving = humanoid.MoveDirection.Magnitude
	phase += dt*10*moving
	local bob = math.sin(clock*2.4)*.012 + math.sin(phase)*.035*moving
	local lift = (1-raised)^3
	local push = math.sin(pulse*math.pi)
	local pose = cf(.31+math.cos(phase*.5)*moving*.035,-.59+bob-lift*1.64,.07-push*.13)
	if id=="Hammer" then
		local arc = if strike<.18 then -.32*math.sin(strike/.18*1.57)
			elseif strike<.43 then -.32+1.52*math.sin((strike-.18)/.25*1.57)
			else 1.2*math.cos((strike-.43)/.57*1.57)^2
		pose *= cf(-arc*.39,arc*.095,-arc*.2)*rot(0,.69,0)*rot(-.06-arc,0,.17)
	elseif id=="Drill" then
		rev += ((if working then 1 else 0)-rev)*(1-math.exp(-16*dt))
		spin = (spin+dt*rev*23)%(math.pi*2)
		pose *= cf(-.10*rev,.09+.01*math.sin(clock*62)*rev,.04*math.cos(clock*49)*rev)*rot(.44,.84,-.08)
	elseif id=="Blueprint" then
		pose *= cf(.28,.065,.12)*rot(-.38+.19*push,-.27,-.18)
	elseif id=="Flag" then
		pose *= cf(-.31,-.094,0)*rot(-.14,.39,.14)
	elseif id=="Rifle" then
		kick = math.max(0, kick-dt*9)
		local back = kick*kick
		pose *= cf(.02,-.12-back*.03,-.75+back*.22)*rot(.06+back*.12,.52,0)
		flash -= dt
		local muzzle = model:FindFirstChild("Muzzle") :: BasePart?
		if muzzle then
			muzzle.Transparency = if flash>0 then 0 else 1
			muzzle.Size = if flash>0 then v(.35,.35,.5) else v(.06,.06,.06)
		end
	end
	model:PivotTo(pose)
	if id=="Drill" and rev>.001 then
		local spinCF = pose*cf(0,.43,0)*rot(0,0,spin)
		for p,offset in rotor do p.CFrame = spinCF*offset end
		if working then
			-- Координаты острия в отдельной камере, конечная точка всегда в прицеле.
			local point = pose * v(0,.43,-1.37)
			local side = frame.AbsoluteSize.X
			local scale = side/(2*(5-point.Z)*math.tan(math.rad(15)))
			local start = frame.AbsolutePosition-frame.Parent.AbsolutePosition + Vector2.one*(side*.5) + Vector2.new(point.X,-point.Y)*scale
			local finish = frame.Parent.AbsoluteSize*.5
			local delta = finish-start
			beam.Position = UDim2.fromOffset((start.X+finish.X)*.5,(start.Y+finish.Y)*.5)
			beam.Rotation = math.deg(math.atan2(delta.Y,delta.X))
			beam.Size = UDim2.fromOffset(delta.Magnitude+5,5+1.3*math.sin(clock*17))
			beam.Visible = true
		end
	end
end

return ToolView
