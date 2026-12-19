-- Статичные миниатюры. Камера пересчитывается только при замене самого предмета.
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Tools = require(Shared:WaitForChild("ToolModels"))
local Items = require(Shared:WaitForChild("Items"))
local v, cf, rot = Vector3.new, CFrame.new, CFrame.Angles
local white = Color3.new(1,1,1)
local views = {
	Drill = rot(0,0,.51)*rot(.23,-1.04,0),
	Hammer = rot(0,0,-.64)*rot(.21,1.06,0),
	Blueprint = rot(-.22,-.26,.18),
	Flag = rot(.18,-.24,-.19),
	Rifle = rot(.12,1.57,0)*rot(0,0,.08),
}

local function mineral(id)
	local tint = Items.defs[id].color
	local m = Instance.new("Model")
	local function facet(offset,size,color,shape)
		local p = Instance.new("Part")
		p.Anchored, p.Size, p.CFrame = true, size, offset
		p.Color, p.Shape = color, shape or Enum.PartType.Block
		p.Parent = m
	end
	if id=="Copper" or id=="Metal" then
		local base = if id=="Metal" then Color3.fromRGB(142,157,179) else Color3.fromRGB(246,119,47)
		for i,x in {-.31,.25,.06} do
			local ore = cf(x,if i==3 then .35 else -.1,i*.11)*rot(.45,i*.57,if i==2 then -.33 else .21)
			facet(ore,v(.62,.48,.5),base:Lerp(white,.09*i))
			facet(ore*cf(.03,.225,.06),v(.36,.13,.29),tint)
			facet(ore*cf(-.1,.02,.25),v(.21,.14,.041),tint:Lerp(white,.22))
		end
	else
		local height = if id=="Ice" then .56 elseif id=="Silicon" then .73 else 1
		local angles = if id=="Ice" then {-.58,.23} elseif id=="Rare" then {-.94,.92,-.51,.44,.02}
			elseif id=="Lithium" then {-.85,.73,-.34,.24} else {-.67,.59,.08}
		for i,a in angles do
			local h = height*(if i==#angles then 1.13 elseif i<=#angles-3 then .47 else .74)
			local pose = cf(0,-.4,i*.067)*rot(0,0,a)*cf(0,h*.45,0)*rot(0,.69,0)
			local d = if i==#angles then .42 else .32
			facet(pose,v(d,h,d),tint:Lerp(white,i*.065))
			facet(pose*cf(0,h*.5+.14,0),v(d,.28,d),tint:Lerp(white,.46),Enum.PartType.CornerWedge)
			facet(pose*cf(-d*.28,h*.07,d*.5),v(.043,h*.64,.02),tint:Lerp(white,.72))
		end
	end
	m.WorldPivot = CFrame.identity
	return m
end

return function(parent: GuiObject, id: string?)
	local old = parent:FindFirstChild("Icon")
	if old and old:GetAttribute("ItemId")==id then return end
	if old then old:Destroy() end
	if not id or not Items.defs[id] then return end
	local viewport = Instance.new("ViewportFrame")
	viewport.Name = "Icon"
	viewport:SetAttribute("ItemId",id)
	viewport.BackgroundTransparency = 1
	viewport.Size = UDim2.fromScale(1,1)
	viewport.LightColor = Color3.fromRGB(250,242,225)
	viewport.LightDirection = v(.45,-1,-.65)
	viewport.Ambient = Color3.fromRGB(174,188,213)
	local m = Tools.make(id) or mineral(id)
	m:PivotTo(views[id] or rot(.17,0,0))
	m.Parent = viewport
	-- Границы по осям камеры после поворота, включая рукоять и наконечник.
	m.WorldPivot = CFrame.identity
	local box,size = m:GetBoundingBox()
	local camera = Instance.new("Camera")
	camera.FieldOfView = 14
	camera.CFrame = cf(box.Position+v(0,0,math.max(size.X,size.Y)*4.46+size.Z*.19))
	camera.Parent = viewport
	viewport.CurrentCamera = camera
	viewport.Parent = parent
end
