-- Локальный тест Studio. Временно вставить сразу после local view = PlanetView.new(...)
-- в Main.client.luau. Запускается вместо обычного управления персонажем.
-- t=0 — начало посадки, t=2 — выход. Атрибуты Main после прогона:
-- Samples = сек., видимые чанки, самый мелкий LOD, из них в радиусе 90,
-- очередь готовых мешей, занятые слоты и число мешей с CastShadow.
-- Measured = FPS, среднее/максимальное время view:update (мс), кадры без покрытия.
-- Prepared/Ground = деталей опоры до/после выхода, PrepMs/GroundMs = пик подготовки и время при выходе.
if RunService:IsStudio() then
	local f = FloatingOrigin.start
	local exit = Vector3.new(4.2,70,-3.43)
	local t, n, total, worst, gaps = -5,0,0,0,0
	local samples = {}
	local function pose(t)
		local h = math.max(0,-t)*260
		if t < 0 then return exit + Vector3.new(h*.65,95+h,120) end
		if t < 2 then return exit + Vector3.new(0,95-t*32,120-t*18) end
		return exit
	end
	camera.CameraType=Enum.CameraType.Scriptable
	local last = -6
	RunService:BindToRenderStep("Bench",201,function(dt)
		local v=if t<0 then f:rotation():VectorToObjectSpace(Vector3.new(-169,-260,0)) else Vector3.zero
		local position = pose(t)
		local dir = Vector3.new(-.4,-.25,-.9)
		camera.CFrame=CFrame.lookAlong(position,dir)
		camera.Focus=camera.CFrame*CFrame.new(0,0,-60)
		local now=os.clock()
		view:update(position,f,dt,v,dir.Unit,if t>=0 then exit else nil)
		local ms=(os.clock()-now)*1000
		if t>=0 and t<2 then
			local begin = os.clock()
			view:updateGround(exit,f,nil,nil,true)
			script:SetAttribute("PrepMs",math.max(script:GetAttribute("PrepMs") or 0,(os.clock()-begin)*1000))
			script:SetAttribute("Prepared",view.groundCount)
		end
		if t>=2 and not script:GetAttribute("Ground") then
			local begin = os.clock()
			view:updateGround(exit,f)
			script:SetAttribute("Ground",view.groundCount)
			script:SetAttribute("GroundMs",(os.clock()-begin)*1000)
		end
		spires:update(position,f,view,position)
		rocks:update(position,f,view.scale,position,v.Magnitude,view.altitude)
		MarsSky.update(camera,f,view.altitude)
		if t==-5 and not (view.stable or (view.poolTotal>=290 and view.shownCount>85 and view.frame>260)) then return end
		if t<8 then
			n+=1 total+=ms worst=math.max(worst,ms)
			if not view.complete then gaps+=1 end
			if t-last>=.48 or (t>=2 and last<2) then
				last=t
				local leaf,near,shadows=0,0,0
				for node in view.shown do
					if node.depth==view.maxDepth then
						leaf+=1
						local d=f:toLocal(node.ox,node.oy,node.oz)-exit
						if d.X*d.X+d.Z*d.Z<90^2 then near+=1 end
					end
					if node.slot.part.CastShadow then shadows+=1 end
				end
				table.insert(samples,("%.2f %d %d %d %d %d %d"):format(t,view.shownCount,leaf,near,#view.completedQueue,view.activeSlots,shadows))
				script:SetAttribute("Samples",table.concat(samples," / "))
			end
			t+=dt
			if t>=8 then script:SetAttribute("Measured",("fps=%.1f update=%.3f max=%.3f gaps=%d"):format(n/13,total/n,worst,gaps)) end
		end
	end)
	return
end

