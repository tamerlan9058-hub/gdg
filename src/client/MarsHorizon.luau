-- Профиль гор дневного куба MarsSky5. Замер по четырём видам с горизонтальным
-- FOV 90°, высоты в пикселях от центра (фокусное расстояние 587.5 px).
-- Строка идёт слева направо; у соседних граней общая крайняя точка.
local Lighting = game:GetService("Lighting")
local profiles = {
	{98,96,91,85,75,75,70,64,57,54,55,58,57,61,66,75,82,88,100,99,100,97,94,85,75,61,47,42,38,32,29,32,36}, -- -Z
	{36,29,24,22,21,18,12,13,17,18,14,13,14,16,14,17,23,30,32,27,32,41,42,35,31,35,42,53,59,66,66,64,57}, -- +X
	{57,54,56,48,45,46,45,41,34,32,32,35,34,24,34,36,47,54,59,50,49,51,59,65,82,84,88,92,100,106,109,106,108}, -- +Z
	{108,104,104,111,110,109,113,117,112,106,100,95,90,86,78,73,69,61,65,67,66,78,94,99,107,106,101,101,95,96,98,94,98}, -- -X
}

local function ridge(x: number, z: number): number
	local face, u, depth
	if math.abs(x) > math.abs(z) then
		face = if x > 0 then 2 else 4
		u, depth = z/x, math.abs(x)
	else
		face = if z > 0 then 3 else 1
		u, depth = -x/z, math.abs(z)
	end
	local col = math.clamp((u+1)*16, 0, 32)
	local i = math.min(31, math.floor(col))
	local row = profiles[face]
	return (row[i+1] + (row[i+2]-row[i+1])*(col-i) + 2) * depth / 587.5
end

-- Sky рисует штатный диск поверх всех шести текстур. Только при пересечении
-- хребта заменяем его срезанным диском с проверкой глубины настоящей сцены.
local DISTANCE, RADIUS, COLUMNS = 12000, .054, 64
local plane, surface
local strips = {}
local previous

local function build()
	plane = Instance.new("Part")
	plane.Name = "SunLimb"
	plane.Anchored, plane.CanCollide, plane.CanTouch, plane.CanQuery = true,false,false,false
	plane.Transparency, plane.CastShadow = 1,false
	plane.Size = Vector3.new(2*DISTANCE*RADIUS, 2*DISTANCE*RADIUS, .05)
	surface = Instance.new("SurfaceGui")
	surface.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
	surface.CanvasSize = Vector2.new(COLUMNS*4,COLUMNS*4)
	surface.LightInfluence = 0
	surface.MaxDistance = DISTANCE*2
	surface.Active = false
	surface.Parent = plane
	for i=1,COLUMNS do
		local strip = Instance.new("Frame")
		strip.BorderSizePixel = 0
		strip.BackgroundColor3 = Color3.fromRGB(255,239,185)
		strip.Parent = surface
		strips[i] = strip
	end
end

local function clip(sun)
	local flat = math.sqrt(1-sun.Y*sun.Y)
	local right = sun:Cross(Vector3.yAxis).Unit
	local visible, total = 0, 0
	for i=1,COLUMNS do
		local x = ((i-.5)*2/COLUMNS-1)
		local top = math.sqrt(1-x*x)
		local offset = x*RADIUS
		-- Сечение единичной плоскости, перпендикулярной направлению света.
		local cut = (ridge(sun.X+offset*right.X, sun.Z+offset*right.Z)-sun.Y)/(flat*RADIUS)
		local length = math.clamp(top-cut,0,2*top)
		local strip = strips[i]
		strip.Position = UDim2.fromScale((i-1)/COLUMNS,(1-top)*.5)
		strip.Size = UDim2.fromScale(1/COLUMNS,length*.5)
		total += 2*top
		visible += length
	end
	return visible/total
end

local fraction = 1
return function(sky: Sky, eye: Vector3, daySky: boolean, height: number): number
	local sun = Lighting:GetSunDirection()
	local weight = 1
	if daySky and sun.Y < .28 then
		if sun.Y <= -.04 then
			weight = 0
		else
			if not plane then build() end
			if sun ~= previous then
				fraction = clip(sun)
				previous = sun
			end
			weight = fraction
		end
	end
	local partial = weight > 0 and weight < 1
	if partial then
		plane.CFrame = CFrame.lookAlong(eye + sun*DISTANCE,-sun)
		surface.Brightness = 680 * math.exp(-height/2600)
		plane.Parent = workspace
	elseif plane and plane.Parent then
		plane.Parent = nil
	end
	local size = if weight < 1 then 0 else 10
	if sky.SunAngularSize ~= size then sky.SunAngularSize = size end
	return weight
end
