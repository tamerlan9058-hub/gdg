--!optimize 2
-- Россыпи привязаны к треугольникам последнего LOD в осях грани куба.
-- Координаты камеры не влияют на случайную выборку, повторный пролёт
-- и перенос начала координат сохраняют положение камней.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Settings = require(script.Parent.Settings)
local Chunk = require(script.Parent.ChunkWorker)
local GRID, N = Chunk.GRID, Chunk.N
local RANGE, MAX_GROUPS = 50, 300
local read = buffer.readf32
local function point(buf, i)
	local k = Chunk.OFF_LPOS + 12*i
	return Vector3.new(read(buf,k), read(buf,k+4), read(buf,k+8))
end

local function scatter(node)
	local slot = node.slot
	local buf = slot.source
	local u,v = math.round((node.u0+1)/node.size), math.round((node.v0+1)/node.size)
	local rng = Random.new((node.face*32768+u)*32768+v)
	local sites = {}
	-- Высота берётся с точной плоскости выбранного треугольника.
	for j=0,GRID-1 do
		for i=0,GRID-1 do
			if rng:NextNumber() > .40 then continue end
			local k = j*N+i
			local a,c = point(buf,k),point(buf,k+N+1)
			local b = point(buf,if rng:NextNumber()<.5 then k+1 else k+N)
			local first = b-a
			local second = c-a
			local normal = first:Cross(second).Unit
			if normal:Dot(Vector3.new(node.dx,node.dy,node.dz)) < 0 then normal = -normal end
			local x,y = rng:NextNumber(),rng:NextNumber()
			if x+y>1 then x,y = 1-x,1-y end
			local p = (a+first*x+second*y)*node.meshScale
			local size = .065+.34*rng:NextNumber()^2
			local basis = CFrame.fromMatrix(p+normal*size*.22,first.Unit,normal)
			table.insert(sites,{
				offset=basis*CFrame.Angles(0,rng:NextNumber(0,math.pi*2),0),
				size=size, kind=rng:NextInteger(1,2),
				color=Color3.fromRGB(150,118,103):Lerp(Color3.fromRGB(248,215,181),rng:NextNumber()),
			})
		end
	end
	return sites
end

return function(view)
	local rocks = ReplicatedStorage.Assets:FindFirstChild("MarsRocks")
	local decor = rocks and rocks:FindFirstChild("Decor")
	if not decor then return end
	local templates = {}
	for i=1,2 do
		local model = decor:FindFirstChild("MarsScatter"..i)
		templates[i] = model and model:FindFirstChildOfClass("MeshPart")
		if not templates[i] then return end
	end
	local folder = Instance.new("Folder")
	folder.Name = "SurfaceDetail"
	local clusters, pools = {}, {{},{}}
	local active, total = 0, 0
	local lastOrigin, lastEye, lastFrame
	local pending, fillRange = false, 24
	local function release(site)
		local part = site.part
		if part then
			part.Parent = nil
			table.insert(pools[site.kind],part)
			site.part = nil
			site.fade = nil
			active -= 1
		end
	end
	local function clear()
		folder:ClearAllChildren()
		for _,pool in pools do
			for _,part in pool do part:Destroy() end
			table.clear(pool)
		end
		table.clear(clusters)
		active,total = 0,0
		lastOrigin,fillRange = nil,24
		folder.Parent = nil
	end
	return function()
		if not Settings.ultra or view.altitude > 160 or not view.lastLanding then
			if lastOrigin then clear() end
			return
		end
		local origin, eye = view.lastFrame, view.lastEye
		if not origin then return end
		local shifted = origin ~= lastOrigin
		if not shifted and not pending and view.lastUploadFrame <= lastFrame and (lastEye-eye).Magnitude < 2 then return end
		lastOrigin,lastEye,lastFrame = origin,eye,view.frame
		pending = false
		folder.Parent = workspace
		local added = false
		local function nearby(node)
			return node.depth == view.maxDepth and view.shown[node]
				and (node.slot.part.Position-eye).Magnitude < RANGE + node.span*.74
		end
		for node,sites in clusters do
			if not nearby(node) then
				for _,site in sites do release(site) end
				clusters[node] = nil
			end
		end
		for node in view.shown do
			if not clusters[node] and nearby(node) then
				if added then pending=true break end
				clusters[node] = scatter(node)
				added = true
			end
		end
		local spawned = 0
		for node,sites in clusters do
			local cf = node.slot.part.CFrame
			for _,site in sites do
				local transform = cf*site.offset
				local distance = (transform.Position-eye).Magnitude
				if distance > RANGE then
					release(site)
					continue
				end
				if not site.part and distance < fillRange and active < MAX_GROUPS then
					if spawned >= 10 then pending=true continue end
					local kind = site.kind
					local part = table.remove(pools[kind])
					if not part then
						if total>=MAX_GROUPS then
							local other = table.remove(pools[3-kind])
							if other then other:Destroy() total-=1 end
						end
						part = templates[kind]:Clone()
						part.Anchored,part.CanCollide,part.CanQuery,part.CanTouch = true,false,false,false
						part.CastShadow = true
						total+=1
					end
					part.Color = site.color
					part.Size = templates[kind].Size*site.size
					part.CFrame = transform
					site.part = part
					part.Parent = folder
					active+=1
					spawned+=1
				end
				if site.part then
					if shifted then site.part.CFrame=transform end
					local fade = math.clamp((distance-38)/12,0,1)
					if site.fade~=fade then
						site.part.LocalTransparencyModifier = fade
						site.fade = fade
					end
				end
			end
		end
		if not pending and fillRange < RANGE then
			fillRange, pending = RANGE, true
		end
	end
end
