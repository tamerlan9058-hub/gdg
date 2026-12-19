-- Новые детали используют ту же разметку для меню, призрака и готового дома.
local Spec = require(game:GetService("ReplicatedStorage").Shared.BuildingSpec)
local v, cf, rgb = Vector3.new, CFrame.new, Color3.fromRGB
local steel, dark, ivory = rgb(100,122,143),rgb(37,49,66),rgb(220,227,228)
local orange, glass = rgb(245,110,49),rgb(114,201,229)
local warm, cool = rgb(255,211,144),rgb(190,233,255)

local function glazing(part,ghost,size,center)
	local pane=part("Glass",size,center,glass,true)
	if not ghost then
		pane.Material = Enum.Material.Glass
		pane.Transparency = .66
		pane.CastShadow = false
		pane.Reflectance = .055
	end
end

local function lamp(kind,part,ghost)
	local bulb
	local tint = if kind=="CeilingLamp" then cool else warm
	local reach,bright = 16,1.65
	if kind=="StreetLamp" then
		part("Foot",v(1.5,2,1.5),v(0,-4.45,0),dark,true)
		part("Socket",v(.76,1.65,.76),v(0,-2.82,0),ivory,true)
		part("Ring",v(.81,.22,.81),v(0,-2.15,0),orange)
		part("Mast",v(.36,4.35,.36),v(0,.1,0),steel,true)
		part("Bracket",v(1.24,.22,1.24),v(0,2.25,0),dark,true)
		bulb=part("Bulb",v(1.02,1.28,1.02),v(0,2.98,0),tint,false,true)
		for _,x in {-1,1} do
			for _,z in {-1,1} do
				part("Frame",v(.09,1.25,.09),v(x*.51,2.98,z*.51),dark)
			end
		end
		part("Hood",v(1.6,.22,1.6),v(0,3.68,0),dark)
		part("Cap",v(1.25,.14,1.25),v(0,3.86,0),orange)
		reach,bright=22,2.45
	elseif kind=="WallLamp" then
		part("Case",v(1.42,1.7,.22),v(0,0,.21),dark)
		bulb=part("Bulb",v(1.06,1.24,.38),v(0,0,-.11),tint,false,true)
		for _,s in {-1,1} do
			part("Trim",v(1.35,.17,.56),v(0,s*.695,-.04),steel)
		end
		part("Stripe",v(.54,.075,.03),v(0,-.69,-.323),orange)
	else
		part("Case",v(3.6,.23,1.5),v(0,.13,0),dark)
		bulb=part("Bulb",v(3.13,.26,1.21),v(0,-.11,0),tint,false,true)
		for _,s in {-1,1} do part("Trim",v(.14,.42,1.49),v(s*1.69,0,0),steel) end
		reach,bright=19,2.1
	end
	if ghost then return end
	bulb:SetAttribute("Glow",tint)
	local source=Instance.new("Attachment")
	source.Position=if kind=="WallLamp" then v(0,0,-.39) elseif kind=="CeilingLamp" then v(0,-.55,0) else Vector3.zero
	source.Parent=bulb
	local light=Instance.new("PointLight")
	light.Brightness,light.Color,light.Range=bright,tint,reach
	light.Enabled,light.Shadows=false,false
	light.Parent=source
end

local function stairs(part,ghost)
	local run,rise = Spec.STAIR_RUN,Spec.STAIR_RISE
	local angle=math.atan2(rise,run)
	local length=math.sqrt(run^2+rise^2)
	local pitch=CFrame.Angles(angle,0,0)
	-- Коллизия идёт по гладкому скату, ступени не зацепляют ноги.
	if not ghost then
		local slope=part("Ramp",v(5.28,.3,length),v(0,-.12,0),dark,true)
		slope.CFrame *= pitch
		slope.Transparency,slope.CastShadow=1,false
	end
	local n=20
	for i=1,n do
		local y=rise*(i/n-.5)
		local z=run*(.5-(i-.5)/n)
		part("Tread",v(5.22,.22,run/n+.01),v(0,y-.11,z),if i%5==0 then ivory else steel)
		part("Riser",v(5.16,rise/n-.2,.1),v(0,y-.41,z+run/n*.5-.05),dark)
	end
	for _,s in {-1,1} do
		local x=s*2.62
		part("Foot",v(.54,1.8,.7),v(x,-rise*.5-.64,run*.5-.42),dark)
		local beam=part("Beam",v(.31,.45,length),v(x,-.24,0),dark)
		beam.CFrame *= pitch
		local rail=part("Rail",v(.19,.2,length),v(x,2.6,0),orange,true)
		rail.CFrame *= pitch
		for i=-2,2 do
			part("Post",v(.175,2.76,.175),v(x,1.22+i*rise*.237,-i*run*.237),steel,true)
		end
	end
end

-- Неподвижная опора и подвижный блок. Детали остаются дочерними
-- объектами модели для общих правил наведения, провода и разборки.
local function turret(part,ghost)
	local function arm(name,size,at,color,lit)
		local p = part(name,size,at,color,false,lit)
		if not ghost then p:SetAttribute("AimOffset",p.CFrame-cf(0,1.35,0).Position) end
		return p
	end
	part("Foot",v(4.25,1.35,4.25),v(0,-2.62,0),dark,true)
	part("Plating",v(3.78,.36,3.78),v(0,-1.84,0),ivory,true)
	part("Post",v(1.74,2.53,1.74),v(0,-.62,0),steel,true)
	part("Socket",v(.84,.64,.35),v(0,-1.55,1.92),orange)
	part("Ring",v(2.38,.23,2.38),v(0,.39,0),orange)
	part("Indicator",v(.94,.33,.12),v(0,-.64,-.9),rgb(255,69,52),false,true)
	arm("Head",v(2.64,1.61,2.5),v(0,1.35,0),dark)
	arm("Armor",v(2.3,.44,2.25),v(0,2.22,.06),ivory)
	arm("Sight",v(1.1,.56,.52),v(0,2.61,-.56),steel)
	arm("Lens",v(.74,.24,.1),v(0,2.61,-.85),orange,true)
	for _,side in {-1,1} do
		local x = side*1.35
		arm("Housing",v(1.04,1.37,2.74),v(x,1.35,-.17),ivory)
		arm("Band",v(1.1,1.42,.42),v(x,1.35,-.98),orange)
		arm("Barrel",v(.65,.65,1.58),v(x,1.35,-2.2),steel)
		arm("Muzzle",v(.77,.77,.64),v(x,1.35,-2.96),dark)
		arm("Emitter",v(.43,.43,.06),v(x,1.35,-3.29),cool,true)
		for j=0,2 do
			arm("Vent",v(.08,.58,.17),v(x+side*.53,1.35,.16+j*.34),dark)
		end
	end
end

return function(kind,part,ghost)
	if kind=="Turret" then
		turret(part,ghost)
	elseif Spec.lights[kind] then
		lamp(kind,part,ghost)
	elseif kind=="Window" then
		-- Заполнение ровно между стойками. Полоса на обеих сторонах
		-- вынесена из панели, стекло не пересекает уплотнители и импост.
		local width = Spec.GRID-.88
		part("Sill",v(width,2.8,.36),v(0,-4.6,0),ivory,true)
		part("Header",v(width,3.35,.36),v(0,4.325,0),ivory,true)
		for _,s in {-1,1} do
			part("Stripe",v(width-.04,.21,.045),v(0,3,s*.203),orange)
			part("Frame",v(.44,12,.46),v(s*(Spec.GRID/2-.22),0,0),steel,true)
			part("Seal",v(width,.19,.42),v(0,-.275+s*2.83,0),dark)
		end
		glazing(part,ghost,v(1.715,5.47,.14),v(-2.7025,-.275,0))
		glazing(part,ghost,v(5.275,5.47,.14),v(.9225,-.275,0))
		part("Mullion",v(.13,5.47,.28),v(-1.78,-.275,0),dark,true)
	elseif kind=="Skylight" then
		for _,s in {-1,1} do
			part("Frame",v(.43,.4,8),v(3.785*s,0,0),steel,true)
			part("Frame",v(7.14,.4,.43),v(0,0,3.785*s),steel,true)
			part("Rib",v(.16,.3,7.14),v(s*1.65,0,0),dark)
		end
		glazing(part,ghost,v(7.14,.26,7.14),Vector3.zero)
		part("Socket",v(.62,.34,.62),Vector3.zero,orange)
	elseif kind=="Railing" then
		for _,s in {-1,1} do
			part("Post",v(.22,3,.24),v(s*3.84,0,0),steel,true)
		end
		part("Handrail",v(8,.2,.25),v(0,1.45,0),orange,true)
		part("Base",v(8,.3,.25),v(0,-1.4,0),dark,true)
		glazing(part,ghost,v(7.5,2.59,.1),Vector3.zero)
	elseif kind=="Stairs" then
		stairs(part,ghost)
	end
end
