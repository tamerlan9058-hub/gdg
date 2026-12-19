--!optimize 2
-- Ship centre, velocity and attitude live in planet axes. Only the final
-- transform is local; a 4096-stud shift never enters the flight integrator.
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")
local player = game:GetService("Players").LocalPlayer
local Origin = require(script.Parent.FloatingOrigin)
local FirstPerson = require(script.Parent.FirstPerson)
local Mining = require(script.Parent.MiningClient)
local FlightHUD = require(script.Parent.FlightHUD)
local Settings = require(script.Parent.Settings)
local Spec = require(RS.Shared.PlanetSpec)
local Relief = require(RS.Shared.PlanetRelief)
local Pad = require(RS.Shared.ShipPad)
local inputs = RS:WaitForChild("Inputs")
local controls = inputs:WaitForChild("ScoutFlight")
local CX, CY, CZ, R = Spec.centerX, Spec.centerY, Spec.centerZ, Spec.radius
local CENTRE = Vector3.new(0,10,0)
local ZERO = Vector3.zero
-- Управление мышью: радиан на пиксель (умножается на настройку игрока, Settings), как быстро доводится поворот (1/с), предел скорости
-- поворота (рад/с) и сколько поворота может ждать в запасе (рад).
local MOUSE_SENSITIVITY = .001
local TURN_RESPONSE = 14
local TURN_RATE = 2.5
local TURN_BACKLOG = .35
-- Нос в атмосфере не выше и не ниже этого угла к горизонту (рад).
local MAX_PITCH = math.rad(80)
-- Как быстро тормоз (S) гасит скорость, 1/с.
local BRAKE_RATE = 9
local function blend(a,b,x)
	local t = math.clamp((x-a)/(b-a),0,1)
	return t*t*(3-2*t)
end
local function response(rate,dt)
	return 1-math.exp(-rate*dt)
end
local function sample(x,y,z)
	local dx,dy,dz = x-CX,y-CY,z-CZ
	local d = math.sqrt(dx*dx+dy*dy+dz*dz)
	dx,dy,dz = dx/d,dy/d,dz/d
	return d-R-Relief.height(dx,dy,dz,0),dx,dy,dz
end
local function ground(frame,x,z)
	-- Solve in local Y, including when the origin is thousands of studs up.
	local a = Vector3.new(x,0,z)
	local h,dx,dy,dz = sample(frame:toReal(a))
	local y = -h
	h,dx,dy,dz = sample(frame:toReal(Vector3.new(x,y,z)))
	return y-h,dx,dy,dz
end
local function flatNose(orientation)
	local v = orientation.LookVector
	local horizontal = Vector3.new(v.X,0,v.Z)
	if horizontal.Magnitude < .001 then return -Vector3.zAxis end
	return horizontal.Unit
end

-- Spread the slope/contact search across frames. Never settle onto a spire,
-- even if a local patch of the underlying height field is level.
local function findSite(frame,pose)
	local nose = flatNose(pose)
	local function height(x,z) return ground(frame,x,z) end
	for ring=0,7 do
		local count = math.max(1,ring*6)
		for j=1,count do
			local theta = j*math.pi*2/count
			local x = pose.X + math.cos(theta)*ring*12
			local z = pose.Z + math.sin(theta)*ring*12
			local target = Pad.tryPad(x,z,nose,height)
			if target then
				-- The side hatch is in front of the wing.
				local exit = target:PointToWorldSpace(Vector3.new(-20,0,-16))
				local y = height(exit.X,exit.Z)
				if math.abs(y-target.Y)<5 then
					return target,Vector3.new(exit.X,y+4,exit.Z)
				end
			end
			coroutine.yield()
		end
	end
end

local Scout = {}
Scout.__index = Scout

function Scout:place(frame,pose)
	local center = pose:PointToWorldSpace(CENTRE)
	self.x,self.y,self.z = frame:toReal(center)
	self.rotation = frame:rotation():Inverse()*pose.Rotation
	self.altitude = sample(self.x,self.y,self.z)-10
end

function Scout:pose(frame)
	local rotation = frame:rotation()*self.rotation
	return CFrame.new(frame:toLocal(self.x,self.y,self.z))*rotation*CFrame.new(-CENTRE)
end

function Scout:moveBody(pose)
	if self.lastBodyPose == pose then
		return
	end
	self.lastBodyPose = pose
	local parts = self.shipParts
	local rels = self.shipRelCF
	local cfs = self.shipCFrames
	for i = 1, #parts do
		cfs[i] = pose * rels[i]
	end
	Workspace:BulkMoveTo(parts, cfs, Enum.BulkMoveMode.FireCFrameChanged)
end

function Scout:jets(force)
	local level = self.power
	local flame = self.flame
	if not force and math.abs(level - self.lastJetPower) < 0.008 and math.abs(flame - self.lastJetFlame) < 0.008 then
		return
	end
	self.lastJetPower, self.lastJetFlame = level, flame
	local hot = Color3.fromRGB(115,199,255):Lerp(Color3.fromRGB(255,177,92),flame)
	local seq = ColorSequence.new(hot,Color3.fromRGB(231,96,48))
	local coreColor = Color3.fromRGB(27,52,69):Lerp(hot, .14+level*.86)
	local bright = level*(1.3+2*flame)
	local plumeOn = level>.09
	local tipOffset = Vector3.zAxis*(.4+level*(7+19*flame))
	for _,jet in self.engines do
		jet.core.Color = coreColor
		jet.light.Color = hot
		jet.light.Brightness = bright
		jet.plume.Enabled = plumeOn
		jet.plume.Color = seq
		jet.tip.Position = jet.base.Position + tipOffset
	end
end

function Scout:setActive(active)
	self.active = active
	controls.Enabled = active
	Settings.setPiloting(active)
	self.landing,self.search = nil,nil
	self.velocity,self.turn = ZERO,Vector2.zero
	self.chase,self.survey = false,false
	self.power,self.flame,self.boost = 0,0,false
	self.chaseRotation = nil
	self.messageUntil = 0
	for _,part in self.colliders do part.CanCollide = not active end
	FirstPerson.setOrbiting(active)
	Mining.setOrbiting(active)
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if root and humanoid then
		root.AssemblyLinearVelocity = ZERO
		root.AssemblyAngularVelocity = ZERO
		root.Anchored = active
		humanoid.AutoRotate = not active
		humanoid.PlatformStand = active
		humanoid.Jump = false
		character:SetAttribute("Piloting",active)
		for _,v in character:GetDescendants() do
			if v:IsA("BasePart") or v:IsA("Decal") then
				v.LocalTransparencyModifier = if active then 1 else 0
			end
		end
	end
	if active then
		self.grounded = true
		workspace.CurrentCamera.CameraType = Enum.CameraType.Scriptable
		UIS.MouseIconEnabled = false
	else
		self:jets(true)
	end
end

function Scout:reset()
	self:setActive(false)
	self:place(Origin.start,assert(Pad.pose,"Scout parking site unavailable"))
	self.lastFrame = nil
	self.rocks:setPad(nil)
end

-- Возрождение у базы: корабль на прежней стоянке (park — Root в настоящих координатах
-- и осях планеты) или на ближайшей ровной площадке у точки near (локальной в рамке frame).
function Scout:park(frame,park,near)
	local pose
	if park then
		pose = CFrame.new(frame:toLocal(park.X,park.Y,park.Z))*frame:rotation()*park.Rotation
	else
		local nose = flatNose(CFrame.new(near))
		local function height(x,z) return ground(frame,x,z) end
		for ring=0,10 do
			for j=1,math.max(1,ring*6) do
				local theta = j*math.pi*2/math.max(1,ring*6)
				pose = Pad.tryPad(near.X+math.cos(theta)*ring*12,near.Z+math.sin(theta)*ring*12,nose,height)
				if pose then break end
			end
			if pose then break end
		end
		pose = pose or CFrame.new(near.X,height(near.X,near.Z),near.Z)
	end
	self:place(frame,pose)
	self.lastFrame = nil
	self.rocks:setPad(pose)
end

function Scout:interact()
	if self.preview or Settings.menuOpen or Settings.lesson or UIS:GetFocusedTextBox() then return end
	if not self.active then
		if self.near then self:setActive(true) end
	elseif self.altitude<80 and not self.landing and not self.search then
		self.velocity = ZERO
		self.search = coroutine.create(findSite)
	end
end

function Scout.new(view,rocks)
	local body = RS.Assets:WaitForChild("ScoutShip"):Clone()
	body.PrimaryPart = body.Root
	local shipParts, shipRelCF = {}, {}
	local pivotInv = body:GetPivot():Inverse()
	local self = setmetatable({
		body=body, rocks=rocks, view=view, hud=FlightHUD.new(),
		engines={}, colliders={},
		shipParts=shipParts, shipRelCF=shipRelCF, shipCFrames={},
		lastJetPower=-1, lastJetFlame=-1,
	},Scout)
	for _,part in body:GetDescendants() do
		if part:IsA("BasePart") then
			table.insert(shipParts, part)
			table.insert(shipRelCF, pivotInv * part.CFrame)
			part.Anchored = true
			part.CanTouch = false
			part.CanCollide = part.Name:match("^Gear_") ~= nil or part.Name:match("^Ext_") ~= nil
			if part.CanCollide then table.insert(self.colliders,part) end
			if part.Name:find("Canopy_Glass") then
				self.glass = part
				part.Transparency = .73
			elseif part.Name:find("Engine_Glow") then
				part.Material = Enum.Material.Neon
				local light = Instance.new("PointLight")
				light.Range = 18
				light.Parent = part
				local base = Instance.new("Attachment",body.Root)
				base.Position = body.Root.CFrame:PointToObjectSpace(part.Position)
				local tip = Instance.new("Attachment",body.Root)
				local plume = Instance.new("Beam")
				plume.Name = "Exhaust"
				plume.Attachment0,plume.Attachment1 = base,tip
				plume.Width0,plume.Width1 = 4.5,.5
				plume.FaceCamera,plume.LightEmission,plume.Segments = true,1,12
				plume.Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0,.05),NumberSequenceKeypoint.new(.45,.46),NumberSequenceKeypoint.new(1,1)
				})
				plume.Parent = body.Root
				table.insert(self.engines,{core=part,light=light,plume=plume,base=base,tip=tip})
			end
		end
	end
	self.shipCFrames = table.create(#shipParts)
	self:reset()
	self:moveBody(self:pose(Origin.current))
	body.Parent = workspace
	inputs.ScoutAccess.Board.Pressed:Connect(function() self:interact() end)
	controls.Camera.Pressed:Connect(function()
		if self.active and not Settings.menuOpen and not UIS:GetFocusedTextBox() then
			self.chase = not self.chase
			self.survey = false
			self.chaseRotation = nil
		end
	end)
	controls.Planet.Pressed:Connect(function()
		if self.active and not Settings.menuOpen then
			self.survey = not self.survey
			self.chase = true
		end
	end)
	return self
end

local function down(action)
	return if action:GetState() then 1 else 0
end

function Scout:input()
	if Settings.menuOpen or UIS:GetFocusedTextBox() then
		self.braking = false
		return 0,0,0,false,Vector2.zero,0
	end
	-- S — тормоз, а не задний ход (Scout.braking).
	self.braking = controls.Reverse:GetState()
	return down(controls.Forward), down(controls.Lift)-down(controls.Descend),
		down(controls.Left)-down(controls.Right), controls.Boost:GetState(),controls.Look:GetState(),
		down(controls.StrafeRight)-down(controls.StrafeLeft)
end

local probes = {
	Vector3.new(0,-4,-26),Vector3.new(0,-4,23),
	Vector3.new(-26,-6,13),Vector3.new(26,-6,13),
	Vector3.new(0,10,19)
}
for _,foot in Pad.feet do table.insert(probes,foot-CENTRE) end

function Scout:integrate(dt,forward,lift,roll,boost,look,strafe,lastStep)
	local up = Vector3.new(self.x-CX,self.y-CY,self.z-CZ).Unit
	local a = math.max(0,self.altitude)
	local vacuum = blend(16000,42000,a)
	if self.grounded and (lift>0 or forward~=0) then self.grounded=false end
	if self.grounded then return end
	local attitude = self.rotation
	local level = 0
	if roll==0 and vacuum<1 then
		local x,y = attitude.RightVector:Dot(up),attitude.UpVector:Dot(up)
		level = math.clamp(-math.atan2(x,y)*1.6,-1.2,1.2)*math.sqrt(x*x+y*y)*(1-vacuum)
	end
	-- Мышь влево-вправо — поворот вокруг вертикали планеты (в космосе — вокруг своей оси), чтобы
	-- горизонт не заваливался; вверх-вниз — нос вокруг оси крыльев, в атмосфере не круче MAX_PITCH.
	local yawAxis = up:Lerp(attitude.UpVector,vacuum)
	if yawAxis.Magnitude<.1 then yawAxis = attitude.UpVector end
	local pitch = -look.Y
	local limit = MAX_PITCH+(math.pi/2-MAX_PITCH)*vacuum
	local nose = math.asin(math.clamp(attitude.LookVector:Dot(up),-1,1))
	if vacuum<.99 then pitch = math.clamp(pitch,-limit-nose,limit-nose) end
	local yawed = CFrame.fromAxisAngle(yawAxis.Unit,-look.X)*attitude
	local rotation = (yawed*CFrame.Angles(pitch,0,(roll*1.59+level)*dt)):Orthonormalize()
	self.rotation = rotation
	-- Continuous low-altitude band, rapid boost ramp through the upper atmosphere.
	local cruise = 140+360*blend(1400,6500,a)+2500*blend(5200,42000,a)
	local fast = 420+3650*blend(1700,9200,a)+15930*blend(7500,42000,a)
	local speed = if boost then fast else cruise
	local vertical = up:Lerp(rotation.UpVector,vacuum)
	if vertical.Magnitude<.1 then vertical=up end
	local vtol = if boost then 1 else .24+.76*blend(50,1600,a)
	if lift<0 then vtol *= .12+.88*blend(40,530,a) end
	local travel = rotation.LookVector*forward + vertical.Unit*(lift*vtol) + rotation.RightVector*(strafe*vacuum)
	local target = travel*(speed/math.max(1,travel.Magnitude))
	local rate = 5.8-vacuum*2.5
	if self.braking then
		-- Тормоз: гасим скорость к нулю втрое быстрее, чем корабль сбрасывает её сам.
		target, rate = ZERO, BRAKE_RATE
	end
	local velocity = self.velocity:Lerp(target,response(rate,dt))
	-- Brake on reentry, including after releasing boost in a steep dive.
	local limit = fast*1.06
	if velocity.Magnitude>limit then velocity=velocity.Unit*limit end
	local x,y,z = self.x+velocity.X*dt,self.y+velocity.Y*dt,self.z+velocity.Z*dt
	-- Even at maximum boost a substep travels at most 354 studs.
	-- Far above all possible relief sample the exact ground once per frame.
	if not lastStep and a>Relief.MAX_HEIGHT*3 then
		self.x,self.y,self.z = x,y,z
		self.velocity,self.altitude = velocity,a+velocity:Dot(up)*dt
		return
	end
	local gap,nx,ny,nz = sample(x,y,z)
	local deficit = 13-gap
	-- Полные 9 проб корпуса нужны у земли (gap < 20) или на финальном подшаге при gap < 48:
	-- экономит до 36 синхронных PlanetRelief.height() на главном потоке при низком полёте.
	if gap < (if lastStep then 48 else 20) then
		for _,point in probes do
			local v = rotation:VectorToWorldSpace(point)
			local clearance = sample(x+v.X,y+v.Y,z+v.Z)
			deficit = math.max(deficit,1.3-clearance)
		end
	end
	if deficit>0 then
		-- Ease off the pad; hard floor only once the feet are clear.
		local correction = if a<2.99 and gap>=9 and deficit<=4 then math.min(deficit,dt*12) else deficit
		x,y,z = x+nx*correction,y+ny*correction,z+nz*correction
		velocity -= up*math.min(0,velocity:Dot(up))
		gap += correction
	end
	self.x,self.y,self.z = x,y,z
	self.velocity,self.altitude = velocity,gap-10
end

function Scout:autoland(dt,frame,root)
	if self.search then
		local begin = os.clock()
		local pose = self:pose(frame)
		repeat
			local ok,target,exit = coroutine.resume(self.search,frame,pose)
			if not ok then warn(target) end
			if coroutine.status(self.search)=="dead" then
				self.search = nil
				if ok and target then
					local distance = (pose.Position-target.Position).Magnitude
					self.landing = {start=pose,target=target,exit=exit,time=0,duration=math.clamp(.85+distance/29,1,4)}
					self.rocks:setPad(target)
				else
					self.messageUntil = os.clock()+2
				end
				break
			end
		until os.clock()-begin > .0013
		return
	end
	local l = self.landing
	l.time += dt
	local t = math.min(1,l.time/l.duration)
	local q = blend(0,1,t)
	local pose = l.start:Lerp(l.target,q)
	if t<1 and not self.grounded then
		local floor = ground(frame,pose.X,pose.Z)
		local arc = math.sin(t*math.pi)*math.min(16,(l.start.Position-l.target.Position).Magnitude*.35)
		pose += Vector3.yAxis*(math.max(0,floor-pose.Y)*blend(0,.1,t)*(1-blend(.9,1,t))+arc)
	end
	self:place(frame,pose)
	if t>=1 then
		self:moveBody(l.target)
		self.lastFrame = frame
		self.view:updateGround(l.exit,frame)
		root.CFrame = CFrame.lookAt(l.exit,Vector3.new(l.target.X,l.exit.Y,l.target.Z))
		workspace.CurrentCamera.CFrame = root.CFrame+Vector3.yAxis*1.5
		self:setActive(false)
		-- Только успешная высадка, без сброса корабля и стыковки в ангаре.
		self.landedCharacter = player.Character
	end
end

function Scout:step(dt,root)
	local frame = Origin.current
	if self.search or self.landing then
		self:autoland(dt,frame,root)
		if not self.active then return end
	else
		local forward,lift,roll,boost,delta,strafe = self:input()
		local elapsed = math.min(dt,.12)
		-- Мышь: поворот копится и доводится плавно, не быстрее TURN_RATE; запас не больше
		-- TURN_BACKLOG, чтобы резкий рывок не продолжал крутить корабль.
		if Settings.mouseFree() then delta = Vector2.zero end
		self.turn += delta*MOUSE_SENSITIVITY*Settings.shipSensitivity
		if self.turn.Magnitude > TURN_BACKLOG then self.turn = self.turn.Unit*TURN_BACKLOG end
		local look = self.turn*response(TURN_RESPONSE,elapsed)
		if look.Magnitude > TURN_RATE*elapsed then look = look.Unit*TURN_RATE*elapsed end
		self.turn -= look
		local steps = math.ceil(elapsed*60)
		for index=1,steps do
			self:integrate(elapsed/steps,forward,lift,roll,boost,look/steps,strafe,index==steps)
		end
		self.boost = boost and (forward~=0 or lift~=0 or (strafe~=0 and self.altitude>16000))
		frame = Origin.followShip(self.x,self.y,self.z)
	end
	local pose = self:pose(frame)
	self:moveBody(pose)
	root.CFrame = pose*CFrame.new(0,9,-7)
	local power = if self.landing or self.search then .23 elseif self.boost then 1 else math.clamp(self.velocity.Magnitude/225,.06,.65)
	self.power += (power-self.power)*response(8,dt)
	self.flame += ((if self.boost then 1 else 0)-self.flame)*response(6,dt)
	self:jets()
	local lateral = frame:rotation():VectorToWorldSpace(self.velocity)
	if self.landing then
		self.view:updateGround(self.landing.exit,frame,nil,nil,true)
	else
		self.view:updateGround(root.Position,frame,self.altitude,Vector3.new(lateral.X,0,lateral.Z).Magnitude)
	end
end

function Scout:render(dt,preview)
	self.preview = preview
	local frame = Origin.current
	local camera = workspace.CurrentCamera
	if not self.active then
		if self.lastFrame ~= frame then
			self:moveBody(self:pose(frame))
			self.lastFrame = frame
		end
		local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
		self.near = not Settings.lesson and root and (root.Position-self.body.Root.Position).Magnitude<34
		if self.glass then self.glass.LocalTransparencyModifier = 0 end
	else
		if not Settings.mouseFree() then
			UIS.MouseBehavior = Enum.MouseBehavior.LockCenter
			UIS.MouseIconEnabled = false
		end
		local position = self.body.Root.CFrame
		if self.glass then self.glass.LocalTransparencyModifier = if self.chase then 0 else .92 end
		local cf = position*CFrame.new(0,11.3,-7.55)*CFrame.Angles(-.055,0,0)
		if self.chase then
			local center = position:PointToWorldSpace(CENTRE)
			local target = self.rotation*CFrame.Angles(-.245,0,0)
			if self.survey then
				local downDir = -Vector3.new(self.x-CX,self.y-CY,self.z-CZ).Unit
				local right = self.rotation.RightVector
				local tangent = right:Cross(downDir)
				if tangent.Magnitude>.01 then
					target = CFrame.lookAlong(ZERO,downDir,tangent.Unit)
				end
			end
			self.chaseRotation = (self.chaseRotation or target):Lerp(target,response(10,dt))
			local orbit = CFrame.new(center)*frame:rotation()*self.chaseRotation
			cf = orbit*CFrame.new(0,9,78+self.flame*9)
		end
		camera.CFrame = cf
		camera.Focus = cf*CFrame.new(0,0,-80)
		camera.FieldOfView += ((if self.survey then 117 else 76+self.flame*7)-camera.FieldOfView)*response(5,dt)
	end
	self.hud:update(self,self.near and not Settings.mouseFree() and not Settings.building,preview)
end

return Scout
