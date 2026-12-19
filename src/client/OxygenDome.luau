-- Замкнутая сфера вместо обрезанной полусферы. На уклоне грунт сам
-- отсекает нижний сегмент точно по границе зоны дыхания.
local assets = game:GetService("AssetService")
local segments,bands = 64,32
local template, pending = nil, {}

local function build()
	local mesh = assert(assets:CreateEditableMesh(),"нет памяти для оболочки")
	local normals = {}
	local function vertex(p)
		local id=mesh:AddVertex(p)
		normals[id]=mesh:AddNormal(p)
		return id
	end
	local function tri(a,b,c)
		local face=mesh:AddTriangle(a,b,c)
		mesh:SetFaceNormals(face,{normals[a],normals[b],normals[c]})
	end
	local south,north = vertex(-Vector3.yAxis),vertex(Vector3.yAxis)
	local prev
	for j=1,bands-1 do
		local lat=math.pi*(j/bands-.5)
		local ring={}
		for i=1,segments do
			local lon=math.pi*2*i/segments
			ring[i]=vertex(Vector3.new(math.cos(lon)*math.cos(lat),math.sin(lat),math.sin(lon)*math.cos(lat)))
		end
		for i=1,segments do
			local k=i%segments+1
			if prev then
				tri(prev[i],ring[i],prev[k])
				tri(prev[k],ring[i],ring[k])
			else
				tri(south,ring[i],ring[k])
			end
			if j==bands-1 then tri(ring[i],north,ring[k]) end
		end
		prev=ring
	end
	-- Статическая копия не занимает память изменяемых сеток планеты.
	local ok, result, content = pcall(function()
		return assets:CreateDataModelContentAsync(Content.fromObject(mesh))
	end)
	mesh:Destroy()
	assert(ok and result==Enum.CreateContentResult.Success, "не удалось сохранить сетку купола")
	local sphere=assets:CreateMeshPartAsync(content,{CollisionFidelity=Enum.CollisionFidelity.Box})
	sphere.DoubleSided=true
	return sphere
end

local function install(model,part)
	local radius=model:GetAttribute("Radius")
	local old=model:FindFirstChild("Field")
	part.Name="Field"
	part.Anchored,part.CanCollide,part.CanQuery,part.CanTouch,part.CastShadow=true,false,false,false,false
	part.Color,part.Material,part.Transparency=Color3.fromRGB(111,224,255),Enum.Material.ForceField,.29
	part.Size=Vector3.one*radius*2
	part.CFrame=model:GetPivot()
	part.Parent=model
	if old then old:Destroy() end
end

-- Одна сетка на клиент. Готовим её до заполнения пула ландшафта.
task.spawn(function()
	local ok, result = pcall(build)
	if ok then
		template = result
		for item in pending do
			if item.Parent then install(item,template:Clone()) end
		end
	end
	pending = nil
end)

return function(radius)
	local model=Instance.new("Model")
	model.Name="Dome"
	model.WorldPivot=CFrame.identity
	model:SetAttribute("Radius",radius)
	if template then
		install(model,template:Clone())
	else
		-- При ограничении EditableMesh остаётся цельный штатный шар.
		local ball=Instance.new("Part")
		ball.Shape=Enum.PartType.Ball
		install(model,ball)
		if pending then pending[model]=true end
	end
	return model
end
