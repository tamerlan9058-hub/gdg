--!native
--!optimize 2
-- Дополнение к близким теням Roblox: крупные уступы затеняют дно каньона
-- и за пределами карты теней движка. Берём только готовые вершины,
-- не вычисляем рельеф повторно и не меняем исходные цвета в кэше.
local Lighting = game:GetService("Lighting")
local Chunk = require(script.Parent.ChunkWorker)
local Settings = require(script.Parent.Settings)
local SIZE, CELL, CENTER = 128,16,64
local EMPTY = -1e6
local BLACK = Color3.new(0,0,0)
local readf32, readu8 = buffer.readf32, buffer.readu8
local floor, max, min, clamp = math.floor, math.max, math.min, math.clamp

local function vertex(buf, index, transform, scale)
	local offset = Chunk.OFF_LPOS + index*12
	return transform * (Vector3.new(readf32(buf,offset),readf32(buf,offset+4),readf32(buf,offset+8))*scale)
end

-- X поперёк луча, -Z в сторону источника. В каждой полосе сохраняем
-- верхнюю огибающую высот и ведём её вниз по наклону света.
local function build(grid, nodes, drop)
	table.clear(grid)
	for _, entry in nodes do
		local buf, transform, scale = entry.buf, entry.transform, entry.node.meshScale
		local reach = min(2, floor(entry.node.span / (Chunk.GRID * CELL * 2)))
		for i=0,Chunk.POINTS-1 do
			local p = vertex(buf,i,transform,scale)
			local x,z = floor(CENTER+p.X/CELL),floor(CENTER+p.Z/CELL)
			if x>=0 and x<SIZE and z>=0 and z<SIZE then
				for u=max(0,x-reach),min(SIZE-1,x+reach) do
					local k = z*SIZE+u+1
					grid[k] = max(grid[k] or EMPTY,p.Y)
				end
			end
		end
		coroutine.yield()
	end
	for z=1,SIZE-1 do
		for k=z*SIZE+1,(z+1)*SIZE do
			grid[k] = max(grid[k] or EMPTY,(grid[k-SIZE] or EMPTY)-drop)
		end
		if z%8 == 0 then coroutine.yield() end
	end
end

local function shade(grid,p)
	local x,z = p.X/CELL+CENTER-.5, p.Z/CELL+CENTER-.5
	local u,v = floor(x),floor(z)
	if u<0 or u>=SIZE-1 or v<1 or v>=SIZE-1 then return 0 end
	local k = v*SIZE+u+1
	-- Запас по высоте убирает самозатенение мелких складок в ячейке.
	local a = clamp((grid[k]-p.Y-12)/32,0,1)
	local b = clamp((grid[k+1]-p.Y-12)/32,0,1)
	local c = clamp((grid[k+SIZE]-p.Y-12)/32,0,1)
	local d = clamp((grid[k+SIZE+1]-p.Y-12)/32,0,1)
	local top = a+(b-a)*(x-u)
	local shadow = top + (c+(d-c)*(x-u)-top)*(z-v)
	return shadow * clamp((820-p.Magnitude)/300,0,1)
end

local function apply(entry, grid, strength)
	local node,buf = entry.node,entry.buf
	local slot = node.slot
	if not slot or slot.source ~= buf then return end
	local mask = slot.shadow
	local lit = true
	for i=0,Chunk.POINTS-1 do
		local amount = 0
		if grid then
			local p = vertex(buf,i,entry.transform,node.meshScale)
			amount = math.round(strength*shade(grid,p))
		end
		if amount>0 then lit = false end
		if amount ~= (if mask then readu8(mask,i) else 0) then
			if not mask then mask = buffer.create(Chunk.POINTS) end
			buffer.writeu8(mask,i,amount)
			local k = Chunk.OFF_COLS+i*3
			local rgb = Color3.fromRGB(readu8(buf,k),readu8(buf,k+1),readu8(buf,k+2))
			slot.mesh:SetColor(slot.cols[i+1],rgb:Lerp(BLACK,amount/100))
		end
	end
	slot.shadow = if lit then nil else mask
end

local function process(view,grid,space,eye,light)
	local flat = Vector3.new(light.X,0,light.Z)
	local enabled = light.Y > .045 and flat.Magnitude > .15 and view.altitude < 850
	local nodes, cleanup = {},{}
	local basis = if enabled then CFrame.lookAlong(eye,flat):Inverse() else CFrame.identity
	local rotation = space:rotation()
	local hasRidge = false
	for node in view.shown do
		local slot = node.slot
		local buf = slot.source
		if enabled and node.span < 1600 then
			local center = space:toLocal(node.ox,node.oy,node.oz)
			local cf = basis * CFrame.new(center) * rotation
			table.insert(nodes,{node=node,buf=buf,transform=cf})
			if readf32(buf,Chunk.OFF_RELIEF)>24 then hasRidge=true end
		elseif slot.shadow then
			table.insert(cleanup,{node=node,buf=buf})
		end
	end
	for _,entry in cleanup do
		apply(entry,nil,0)
		coroutine.yield()
	end
	if hasRidge then build(grid,nodes,CELL*light.Y/flat.Magnitude) end
	local strength = 36 * clamp((850-view.altitude)/300,0,1) * clamp((light.Y-.045)/.1,0,1)
	for _,entry in nodes do
		local slot = entry.node.slot
		if slot and view.shown[entry.node] and (hasRidge or slot.shadow) then
			apply(entry,if hasRidge then grid else nil,strength)
			coroutine.yield()
		end
	end
end

-- Дозируем работу после физики. При смене рамки/LOD старый результат
-- не попадает в переиспользованный слот. В полёте приоритет у стриминга.
return function(view)
	local grid = table.create(SIZE*SIZE)
	local job, lastLight, lastEye, lastSpace, lastFrame, lastQuality
	local lastStart = -math.huge
	return function()
		local space = view.lastFrame
		if not space then return end
		local now = os.clock()
		if Settings.ultra ~= lastQuality then
			job,lastSpace,lastQuality = nil,nil,Settings.ultra
			lastStart = -math.huge
			SIZE = if lastQuality then 192 else 128
			CELL, CENTER = 2048/SIZE, SIZE/2
		end
		if not job then
			if now-lastStart < .65 then return end
			local sun = Lighting:GetSunDirection()
			local light = if sun.Y < 0 then Lighting:GetMoonDirection() else sun
			if space == lastSpace and light:Dot(lastLight) > .99994
				and (view.lastEye-lastEye).Magnitude < 48 and view.lastUploadFrame <= lastFrame then return end
			if view.altitude > 900 and not lastSpace then return end
			lastSpace,lastLight,lastEye,lastStart = space,light,view.lastEye,now
			lastFrame = view.frame
			job = coroutine.create(function() process(view,grid,space,lastEye,light) end)
		end
		repeat
			local ok, err = coroutine.resume(job)
			if not ok then warn("TerrainShadow",err) end
			if coroutine.status(job)=="dead" then
				job=nil
				break
			end
		until os.clock()-now > .00032
	end
end
