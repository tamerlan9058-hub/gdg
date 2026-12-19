-- Декоративная отделка в координатах станции. Не участвует в физике или прицеливании.
local rgb, vec = Color3.fromRGB, Vector3.new
local steel, graphite = rgb(82,99,119), rgb(29,40,54)
local porcelain, signal = rgb(183,197,209), rgb(239,90,46)
local cool, warm = rgb(149,225,255), rgb(255,145,68)
local metal, glow = Enum.Material.Metal, Enum.Material.Neon

local function build()
	local detail = Instance.new("Model")
	detail.Name = "StationDetail"
	local function panel(name, x,y,z, w,h,d, color, material, angle)
		local part = Instance.new("Part")
		part.Name = name
		part.Anchored = true
		part.CanCollide, part.CanTouch, part.CanQuery, part.CastShadow = false,false,false,false
		part.Size = vec(w,h,d)
		part.Color = color
		part.Material = material or metal
		part.CFrame = CFrame.new(x,y,z)*CFrame.Angles(math.rad(angle or 0),0,0)
		part.Parent = detail
		return part
	end

	local function label(part, face, text, color)
		local gui = Instance.new("SurfaceGui")
		gui.Face = face
		gui.LightInfluence = .15
		gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
		gui.PixelsPerStud = 48
		gui.MaxDistance = 120
		gui.Parent = part
		local t = Instance.new("TextLabel")
		t.Size = UDim2.fromScale(.9,.72)
		t.Position = UDim2.fromScale(.05,.14)
		t.BackgroundTransparency = 1
		t.Font = Enum.Font.GothamBold
		t.TextScaled = true
		t.TextColor3 = color
		t.Text = text
		t.Parent = gui
	end

	-- Сегментированные переборки и направляющие на настиле.
	for _,s in {-1,1} do
		local z = 10*s
		panel("Recess",14.69,7,z, .37,14,9.99, graphite)
		for _,y in {2.1,8.9,12.65} do
			local height = if y == 2.1 then 3.7 elseif y == 8.9 then 4.6 else 2.65
			panel("Armor",14.55,y,z, .26,height,9.55,porcelain,Enum.Material.SmoothPlastic)
		end
		panel("Signal",14.45,4.45,z, .24,.6,9.75,signal)
		panel("Sill",14.41,.52,z, .55,1,9.88,steel)
		for j=0,5 do
			panel("Vent",14.38,1.66+j*.24,12.2*s, .1,.095,3.65,graphite)
		end
		for _,offset in {6.5,13.65} do
			panel("Rail",14.37,8.95,offset*s, .2,4.1,.12,steel)
		end
		panel("Edge",14.27,5.2,5.43*s, 1.23,10.4,.86,steel)
		panel("Seal",13.6,5.25,5.43*s, .24,10.5,.6,graphite)
		panel("Indicator",13.45,6.25,5.43*s, .065,5.8,.145,cool,glow)
		panel("Handle",13.39,2.75,5.43*s, .17,.62,.31,signal)
		panel("Corner",14.27,9.65,5.11*s, 1.24,.65,2.35,graphite,metal,45*s)
		local side = panel("Bay",14.31,5.66,z,.22,1.4,8.9,graphite)
		label(side, Enum.NormalId.Left, if s==1 then "СЕКТОР   /   01" else "COSMOS", porcelain)
		panel("Skirt",0,.62,14.76*s, 29.8,1.24,.37,graphite)
		panel("Light",0,1.28,14.52*s, 29.6,.085,.12,cool,glow)
		for _,x in {-12,12} do
			panel("Pillar",x,7,14.55*s, 1.15,14,.8,steel)
			panel("Light",x,8.8,14.12*s, .24,7,.09,cool,glow)
		end
		for x=-12,12,6 do
			panel("Lane",x,.057,3.68*s, 5.91,.025,.16,signal)
			panel("Guide",x,.045,4.19*s, 4.5,.045,.12,cool,glow)
		end
		-- Галерея от шлюза к ангару.
		for x=20,70,10 do
			panel("Frame",x,11.5,s*3.5, .43,.66,7,graphite)
			panel("Brace",x,10.15,s*5.45, .43,.55,4.1,steel,metal,45*s)
			panel("Light",x,11.12,s*1.25, .23,.09,2.5,cool,glow)
			panel("Lane",x,.042,s*1.75, 8.5,.04,.11,warm,glow)
		end
		for x=87,163,19 do
			panel("Column",x,17,s*44.1, 1.75,34,1.6,steel)
			panel("BayLight",x,21,s*43.2, .46,18,.2,cool,glow)
			panel("Beam",x,30,s*40, 1.75,1.6,12,graphite,metal,45*s)
		end
		for x=87,147,6 do
			panel("Landing",x,.12,32*s, 3,.045,.42,warm,glow)
		end
	end
	for x=-12,12,6 do
		panel("Floor",x,.025,0, 5.91,.05,7.8,steel)
	end
	for _,x in {14,74} do
		local header = panel("Header",x,10.91,0, 1.65,1.74,11.8,graphite)
		label(header,Enum.NormalId.Left,"АНГАР   /   01",Color3.new(1,1,1))
		label(header,Enum.NormalId.Right,"ШЛЮЗ",cool)
		panel("Lintel",x,9.89,0, 1.65,.39,10,graphite)
		panel("HeaderLight",x-.86,10.13,0, .08,.1,10.9,warm,glow)
	end
	for _,z in {-4.1,4.1} do
		panel("Runway",118,.055,z, 80,.045,.13,cool,glow)
	end
	detail.WorldPivot = CFrame.identity
	return detail
end

return function(station, settings)
	local trim
	local lamps = {}
	for _,obj in station:GetDescendants() do
		if obj:IsA("PointLight") and obj.Parent.Parent.Name=="Lamp" then
			local p = obj.Parent.Parent
			lamps[obj] = {color=obj.Color, power=obj.Brightness, main=p.Position.X==0}
		end
	end
	local nearby = true
	local function switch()
		local ultra = nearby and settings.ultra
		if ultra then
			trim = trim or build()
			trim:PivotTo(station:GetPivot())
			trim.Parent = station
		elseif trim then
			trim.Parent = nil
		end
		for light,base in lamps do
			light.Color = if ultra then rgb(216,235,255) else base.color
			light.Brightness = base.power * (if ultra then .86 else 1)
			light.Shadows = ultra and base.main
		end
	end
	settings.graphicsChanged.Event:Connect(switch)
	switch()
	return function(near)
		if near == nearby then return end
		nearby = near
		if settings.ultra then switch() end
	end
end
