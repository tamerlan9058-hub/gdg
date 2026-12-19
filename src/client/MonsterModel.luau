-- Огранённые сегменты панциря. Запекаем неподвижные группы один раз
-- на клиенте, двигаем только суставы. Поза задаётся от точки опоры ног.
local Assets = game:GetService("AssetService")
local v, cf, rot, rgb = Vector3.new,CFrame.new,CFrame.Angles,Color3.fromRGB
local shell,hide,bone,edge = rgb(82,65,98),rgb(34,28,47),rgb(238,203,157),rgb(143,111,144)
local blood, boneDark = rgb(111,32,51),rgb(160,106,86)
local profiles,templates = {},{}
local Beast = {}
Beast.__index = Beast

-- Отрезок с широким гребнем, сужающимися концами и шестью гранями.
local function shape(name,build)
	local pieces = {}
	build(function(a,b,width,depth,tint,tail,tip)
		table.insert(pieces,{a,b,width,depth,tint,tail or .52,tip or .28})
	end)
	profiles[name] = pieces
end
shape("Carapace",function(add)
	add(v(0,0,-1.5),v(0,-.23,1.98),1.22,1.14,hide)
	add(v(0,.24,-1.49),v(0,.26,1.92),1.26,.93,shell,.71,.1)
	add(v(0,-.15,1.45),v(0,.57,3.25),.41,.45,hide,.97,.02)
	for i=0,3 do
		add(v(0,.72,-.96+i*.69),v(0,2.06-i*.21,-.34+i*.69),.26,.31,edge,.95,.02)
	end
	for _,s in {-1,1} do
		add(v(s*.82,0,-1.48),v(s*1.25,.67,-.07),.55,.74,shell)
		for i=0,2 do
			add(v(s*1.15,.44,-.84+i*.65),v(s*1.8,1.37-i*.1,-.2+i*.65),.23,.32,boneDark,.83,.02)
		end
	end
end)
shape("Fangs",function(add)
	add(v(0,.17,.49),v(0,0,-1.24),.95,.75,shell,.72,.6)
	add(v(0,-.31,-.38),v(0,-.54,-1.45),.71,.32,blood)
	add(v(0,-.38,-.32),v(0,-.8,-1.41),.72,.21,hide,.86,.56)
	for _,s in {-1,1} do
		add(v(s*.48,.2,-.83),v(s*1.18,1.35,.17),.31,.33,hide,.95,.018)
		add(v(s*.15,.24,-1.23),v(s*.91,.54,-.95),.14,.29,edge)
		add(v(s*.51,-.17,-1.17),v(s*.45,-.92,-1.49),.14,.17,bone,1,.01)
		add(v(s*.23,-.16,-1.22),v(s*.21,-.59,-1.44),.11,.11,bone,.92,.02)
		add(v(s*.5,-.69,-1.31),v(s*.72,-.32,-1.72),.1,.14,bone,.94,.01)
	end
end)
shape("Thorax",function(add)
	add(v(0,-.88,0),v(0,1.74,-.39),.95,.75,hide,.58,.73)
	add(v(0,1.48,-.34),v(0,-.22,-.15),1.24,.86,shell,.9,.43)
	add(v(0,-.7,0),v(0,-1.44,.14),.77,.63,shell,.89,.61)
	for _,s in {-1,1} do
		add(v(s*.8,1,-.12),v(s*1.64,1.32,-.27),.83,.78,hide,.66,.54)
		add(v(s*1.13,1.22,-.23),v(s*2.08,2.53,.25),.44,.48,boneDark,.83,.01)
		add(v(s*.8,1.41,.07),v(s*1.18,2.82,.79),.26,.34,edge,.89,.01)
		for i=0,2 do
			add(v(s*(1.06-i*.14),1.17-i*.44,-.39),v(s*.19,.54-i*.44,-.93+i*.1),.17,.24,bone,.85,.16)
		end
	end
end)
shape("Mask",function(add)
	add(v(0,.54,0),v(0,-.82,-.18),.74,.65,hide,.83,.56)
	add(v(0,.66,-.4),v(0,.09,-.71),.78,.37,bone,.68,.75)
	for _,s in {-1,1} do
		add(v(s*.44,.33,-.18),v(s*1.22,1.02,.02),.31,.32,boneDark,.99,.61)
		add(v(s*1.13,.91,.02),v(s*.94,1.88,-.19),.18,.19,bone,.97,.02)
		add(v(s*.62,.24,-.59),v(s*.24,-1.04,-.78),.21,.24,bone,.95,.02)
		add(v(s*.24,-.26,-.68),v(s*.14,-.87,-.9),.1,.12,bone,.96,.01)
	end
end)

-- У конечностей ось -Z направлена от сустава к следующему суставу.
shape("Thigh",function(add)
	add(v(0,0,0),v(0,0,-1),.43,.47,hide,.89,.62)
	add(v(0,.21,-.02),v(0,.21,-.91),.43,.37,shell,.7,.19)
end)
shape("Shin",function(add)
	add(v(0,0,0),v(0,0,-1),.3,.33,shell,.86,.5)
	add(v(0,.14,-.42),v(0,.38,-.07),.17,.25,boneDark,.94,.02)
end)
shape("Paw",function(add)
	add(v(0,.22,.24),v(0,.13,-.5),.43,.24,hide)
	for i=-1,1 do
		add(v(i*.23,.18,-.18),v(i*.28,.065,-.83+math.abs(i)*.17),.105,.13,bone,.84,.015)
	end
end)
shape("Scythe",function(add)
	add(v(0,0,0),v(0,0,-.72),.37,.39,shell,.97,.52)
	add(v(0,.12,-.2),v(0,.65,.13),.22,.33,boneDark,.91,.01)
	for i=-1,1 do
		add(v(i*.14,0,-.56),v(i*.29,.3,-1),.123,.16,bone,.96,.01)
	end
end)

local function basis(a,b)
	local n=(b-a).Unit
	local u=if math.abs(n.X)<.9 then Vector3.xAxis else Vector3.zAxis
	u=(u-n*n:Dot(u)).Unit
	return n,u,n:Cross(u)
end

local function facets(mesh,seg)
	local a,b,w,d,tint,base,tip=table.unpack(seg)
	local _,u,h=basis(a,b)
	local color=mesh:AddColor(tint,1)
	local function face(p,q,r)
		local f=mesh:AddTriangle(p,q,r)
		mesh:SetFaceColors(f,{color,color,color})
	end
	local last
	for i,radius in {base,1,tip} do
		local center = if i==1 then a elseif i==2 then a:Lerp(b,.38) else b
		local ring={}
		for j=1,6 do
			local angle = j*math.pi/3
			ring[j] = mesh:AddVertex(center+(u*w*math.cos(angle)+h*d*math.sin(angle))*radius)
		end
		if last then
			for j=1,6 do
				local k=j%6+1
				face(last[j],last[k],ring[j])
				face(ring[j],last[k],ring[k])
			end
		end
		if i~=2 then
			for j=2,5 do
				if i==1 then face(ring[1],ring[j+1],ring[j]) else face(ring[1],ring[j],ring[j+1]) end
			end
		end
		last=ring
	end
end

local function bake(segments)
	local mesh=Assets:CreateEditableMesh()
	if not mesh then return end
	for _,seg in segments do facets(mesh,seg) end
	local center,size=mesh:GetCenter(),mesh:GetSize()
	-- Контент хранит смещение вершин от начала координат.
	-- Сдвигаем в центр, чтобы не учесть его дважды в позе сустава.
	for _,id in mesh:GetVertices() do mesh:SetPosition(id,mesh:GetPosition(id)-center) end
	local result,content=Assets:CreateDataModelContentAsync(Content.fromObject(mesh))
	mesh:Destroy()
	if result~=Enum.CreateContentResult.Success then return end
	local part=Assets:CreateMeshPartAsync(content,{CollisionFidelity=Enum.CollisionFidelity.Box,RenderFidelity=Enum.RenderFidelity.Precise})
	part.Size,part.Color=size,Color3.new(1,1,1)
	return {part=part,center=center}
end
local started=false
function Beast.prepare()
	if started then return end
	started=true
	task.spawn(function()
		for name,segments in profiles do
			local ok,data=pcall(bake,segments)
			if not ok or not data then break end
			templates[name]=data
		end
	end)
end

local function mount(model,part,name)
	part.Name=name
	part.Anchored=true
	part.CanCollide,part.CanQuery,part.CanTouch=false,false,false
	part.Parent=model
	return part
end

local function segment(model,name,length)
	local scale=v(1,1,length or 1)
	local data=templates[name]
	if data then
		local p=mount(model,data.part:Clone(),name)
		p.Size *= scale
		local offset=cf(data.center*scale)
		return function(pose) p.CFrame=pose*offset end
	end
	-- Тот же силуэт из обычных деталей при недоступном EditableMesh.
	local parts={}
	for _,s in profiles[name] do
		local a,b,w,d=s[1]*scale,s[2]*scale,s[3],s[4]
		local n,u,h=basis(a,b)
		local p=mount(model,Instance.new(if s[7]<.1 then "WedgePart" else "Part"),name)
		p.Size,p.Color=v(w*1.56,d*1.48,(a-b).Magnitude),s[5]
		parts[p]=CFrame.fromMatrix((a+b)/2,u,-h,-n)
	end
	return function(pose)
		for p,offset in parts do p.CFrame=pose*offset end
	end
end

-- scale — во сколько раз крупнее обычного (босс).
function Beast.new(kind,scale)
	local four=kind=="Crawler"
	local model=Instance.new("Model")
	model.Name=kind
	local self=setmetatable({model=model,four=four,limbs={},lights={}},Beast)
	self.body=segment(model,if four then "Carapace" else "Thorax")
	self.head=segment(model,if four then "Fangs" else "Mask")
	local glow=if four then rgb(255,38,88) else rgb(255,136,39)
	local function light(head,at,size)
		local p=mount(model,Instance.new("Part"),"Glow")
		p.Size,p.Color,p.Material,p.CastShadow=size,glow,Enum.Material.Neon,false
		if #self.lights==0 then
			local light=Instance.new("PointLight")
			light.Range,light.Brightness,light.Color,light.Shadows=7,.66,glow,false
			light.Parent=p
		end
		table.insert(self.lights,{p=p,offset=at,head=head})
	end
	for _,s in {-1,1} do
		if four then
			light(true,cf(s*.442,.083,-1.28)*rot(0,-s*.19,s*.32),v(.53,.164,.14))
			light(true,cf(s*.784,.22,-.74)*rot(0,-s*.85,s*.29),v(.29,.12,.14))
			for i=0,2 do light(false,cf(s*1.1,.11,-.6+i*.59)*rot(.46,0,0),v(.19,.64,.13)) end
		else
			light(true,cf(s*.29,-.048,-.925)*rot(0,0,s*.22),v(.49,.156,.15))
			light(false,cf(s*.186,.62,-1.038)*rot(0,0,s*.41),v(.136,.85,.18))
		end
		for _,front in {false,true} do
			local arm=front and not four
			local thigh=if four then 1.44 elseif arm then 1.98 else 1.65
			local shin=if four then 1.61 elseif arm then 2.76 else 1.86
			table.insert(self.limbs,{s=s,front=front,arm=arm,a=thigh,b=shin,
				upper=segment(model,"Thigh",thigh),lower=segment(model,if arm then "Scythe" else "Shin",shin),
				paw=if not arm then segment(model,"Paw") else nil})
		end
	end
	if scale and scale~=1 then
		self.scale,self.parts=scale,{}
		for _,p in model:GetDescendants() do
			if p:IsA("BasePart") then
				p.Size*=scale
				table.insert(self.parts,p)
			elseif p:IsA("PointLight") then
				p.Range*=scale
			end
		end
	end
	return self
end

-- Два звена постоянной длины. Колени сгибаются в плоскости шага.
local function limb(l,root,from,to,bend)
	local d=to-from
	local dir=d.Unit
	local dist=math.clamp(d.Magnitude,math.abs(l.a-l.b)+.01,l.a+l.b-.01)
	local along=(dist^2+l.a^2-l.b^2)/(2*dist)
	local joint=from+dir*along+(bend-dir*dir:Dot(bend)).Unit*math.sqrt(math.max(0,l.a^2-along^2))
	l.upper(root*CFrame.lookAt(from,joint,Vector3.zAxis))
	l.lower(root*CFrame.lookAt(joint,to,Vector3.zAxis))
	if l.paw then l.paw(root*cf(to-v(0,.16,0))) end
end

function Beast:draw(root,t,move,lunge)
	local four=self.four
	local rise=math.sin(t*2)*(.044+move*.097)
	local center=v(0,(if four then 2.14 else 3.94)+rise,-lunge*.68)
	local body=root*cf(center)*rot(-lunge*.24,math.sin(t)*.055,math.cos(t)*.074*move)
	local head=body*(if four then cf(0,.02,-1.43) else cf(0,1.67,-.89))*rot(math.sin(t*2)*.064,0,.055*math.sin(t))
	self.body(body)
	self.head(head)
	for _,g in self.lights do g.p.CFrame=(if g.head then head else body)*g.offset end
	for _,l in self.limbs do
		local s=l.s
		local cycle=t+(if s==1 then 0 else math.pi)+(if l.front then math.pi else 0)
		local step=math.sin(cycle)*move
		local lift=math.max(0,math.cos(cycle))*move
		if l.arm then
			limb(l,root,center+v(1.37*s,1,-.2),v(s*(2.26-lunge),1.48+step*.39+lunge*2,-1.86-step*.82-lunge*2.67),v(s*.68,0,1))
		else
			local z=if four then (if l.front then -1 else 1.2) else 0
			local hip=center+v(s*(if four then .93 else .56),if four then 0 else -1.02,z)
			local foot=v(s*(if four then 1.53 else 1.01),.16+lift*.68,z+step*1.03+s*.19)
			limb(l,root,hip,foot,v(s*.65,0,if l.front then 1 else -1))
		end
	end
	-- Крупная тварь: та же поза, раздвинутая от точки опоры.
	if self.scale then
		for _,p in self.parts do
			local rel=root:ToObjectSpace(p.CFrame)
			p.CFrame=root*(rel.Rotation+rel.Position*self.scale)
		end
	end
end

return Beast
