-- Окно первой высадки и небольшая карточка текущего действия.
local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local Items = require(game:GetService("ReplicatedStorage").Shared.Items)
local itemIcon = require(script.Parent.ItemIcons)
local buildings = require(script.Parent.BuildingView)
local menu = require(script.Parent.BuildingMenu)
local rgb, xy = Color3.fromRGB, UDim2.fromOffset
local paper, muted, sky = rgb(248,250,255), rgb(190,205,224), rgb(126,198,255)
local dark, panel = rgb(13,18,29), rgb(28,39,57)
local amber, mint = rgb(255,175,99), rgb(92,244,184)
local UI = {}

local function box(parent, name, x,y,w,h, color, radius)
	local f = Instance.new("Frame")
	f.Name, f.Position, f.Size = name, xy(x,y), xy(w,h)
	f.BorderSizePixel = 0
	f.BackgroundColor3, f.BackgroundTransparency = color or dark, if color then 0 else 1
	if radius then Instance.new("UICorner",f).CornerRadius = UDim.new(0,radius) end
	f.Parent = parent
	return f
end

local function label(parent, name, value, x,y,w,h, size, color, font)
	local t = Instance.new("TextLabel")
	t.Name, t.Text = name, value
	t.BackgroundTransparency = 1
	t.Position, t.Size = xy(x,y), xy(w,h)
	t.TextColor3, t.TextSize = color, size
	t.Font = font or Enum.Font.GothamMedium
	t.TextXAlignment, t.TextWrapped = Enum.TextXAlignment.Left, true
	t.Parent = parent
	return t
end

local function button(parent, name, value, x,y,w,h, bg, color)
	local b = Instance.new("TextButton")
	b.Name, b.Text, b.Font, b.TextSize = name, value, Enum.Font.GothamBold, 18
	b.Position, b.Size = xy(x,y), xy(w,h)
	b.BackgroundColor3, b.TextColor3, b.BorderSizePixel = bg, color, 0
	Instance.new("UICorner",b).CornerRadius = UDim.new(0,12)
	b.Parent = parent
	return b
end

-- Макет укрытия состоит из тех же трёх модулей, что и задание.
local function shelter(parent)
	local view = Instance.new("ViewportFrame")
	view.Size, view.Position = xy(205,178), xy(320,2)
	view.BackgroundTransparency = 1
	view.Ambient, view.LightColor = rgb(178,185,208), rgb(255,235,200)
	view.LightDirection = Vector3.new(-.6,-1,-.5)
	local camera = Instance.new("Camera")
	camera.FieldOfView = 35
	camera.CFrame = CFrame.lookAt(Vector3.new(19,18,27),Vector3.new(0,4.85,0))
	camera.Parent, view.CurrentCamera = view, camera
	local function detail(size, pos, color)
		local p = Instance.new("Part")
		p.Anchored, p.Size, p.Position, p.Color = true, size, pos, color
		p.Parent = view
		return p
	end
	local ground = detail(Vector3.new(1.5,17,17),Vector3.new(0,-1.3,0),rgb(201,107,66))
	ground.Shape, ground.CFrame = Enum.PartType.Cylinder, ground.CFrame*CFrame.Angles(0,0,math.pi/2)
	for kind, position in {Floor=Vector3.new(1,-.8,0),Window=Vector3.new(1,6,-4),Roof=Vector3.new(1,12.2,0)} do
		local m = buildings.make(kind,false)
		m:PivotTo(CFrame.new(position))
		m.Parent = view
	end
	detail(Vector3.new(.22,9,.22),Vector3.new(-5.6,3.9,2),paper)
	detail(Vector3.new(3.4,2.5,.25),Vector3.new(-4,7.05,2),rgb(249,77,54))
	detail(Vector3.new(1.2,.9,1.2),Vector3.new(-5.6,-.2,2),panel)
	for i=1,4 do
		local p = detail(Vector3.new(.65,.6,.92),Vector3.new(i-1,-.36,5.7+math.sin(i)),rgb(141,70,45))
		p.CFrame *= CFrame.Angles(i,.4*i,0)
	end
	view.Parent = parent
end

function UI.new(answer, skip, leave)
	local gui = Instance.new("ScreenGui")
	gui.Name, gui.IgnoreGuiInset, gui.ResetOnSpawn = "FirstLanding", true, false
	gui.DisplayOrder, gui.ZIndexBehavior = 28, Enum.ZIndexBehavior.Sibling
	local shade = box(gui,"Shade",0,0,0,0,dark)
	shade.Size, shade.BackgroundTransparency = UDim2.fromScale(1,1), .35
	shade.Visible, shade.Active = false, true
	local card = box(shade,"Offer",0,0,528,354,dark,22)
	card.AnchorPoint, card.Position = Vector2.new(.5,.5), UDim2.fromScale(.5,.5)
	local edge = Instance.new("UIStroke",card)
	edge.Color, edge.Transparency = sky,.65
	local gradient = Instance.new("UIGradient",card)
	card.BackgroundColor3 = Color3.new(1,1,1)
	gradient.Color = ColorSequence.new(rgb(32,48,72),dark)
	gradient.Rotation = 72
	local offerScale = Instance.new("UIScale",card)
	box(card,"Signal",27,33,9,9,mint,6)
	label(card,"Landing","ПЕРВАЯ ВЫСАДКА",45,24,260,26,14,mint,Enum.Font.GothamBold)
	label(card,"Question","Пройти обучение?",26,56,340,42,29,paper,Enum.Font.GothamBlack)
	label(card,"Goal","Построй укрытие и добудь руду. На каждом шаге доступно только нужное действие.",27,99,304,67,16,muted)
	shelter(card)
	label(card,"Kit","СТАРТОВЫЙ НАБОР В ИНВЕНТАРЕ",27,172,470,20,12,sky,Enum.Font.GothamBold)
	local i = 0
	for _, stack in Items.STARTER do
		if Items.defs[stack.id].stack <= 1 then continue end
		local chip = box(card,stack.id,26+i*162,202,152,52,panel,11)
		itemIcon(box(chip,"Picture",7,5,42,42),stack.id)
		local name = if stack.id=="Metal" then "Железо" elseif stack.id=="Ice" then "Лёд" else Items.defs[stack.id].name
		label(chip,"Stock",name.." ×"..stack.count,54,0,98,52,15,paper,Enum.Font.GothamBold)
		i += 1
	end
	local no = button(card,"No","Нет, пропустить",26,275,220,54,rgb(48,62,83),paper)
	local yes = button(card,"Yes","Да, начать",258,275,244,54,amber,dark)
	yes.Modal = true
	no.Activated:Connect(function() answer(false) end)
	yes.Activated:Connect(function() answer(true) end)

	local confirm = box(gui,"Leave",0,0,0,0,dark)
	confirm.Size, confirm.BackgroundTransparency = UDim2.fromScale(1,1), .35
	confirm.Active, confirm.Visible = true, false
	local dialog = box(confirm,"Dialog",0,0,466,196,dark,19)
	dialog.AnchorPoint, dialog.Position = Vector2.new(.5,.5), UDim2.fromScale(.5,.5)
	local dialogScale = Instance.new("UIScale",dialog)
	label(dialog,"Question","Выйти из обучения?",24,19,420,34,23,paper,Enum.Font.GothamBold)
	label(dialog,"Detail","Постройки и ресурсы останутся. Запустить урок заново не получится.",24,57,418,54,16,muted)
	local resume = button(dialog,"Resume","Продолжить",24,122,207,50,amber,dark)
	local exit = button(dialog,"Exit","Выйти",243,122,199,50,panel,paper)
	resume.Modal = true
	resume.Activated:Connect(function() leave(false) end)
	exit.Activated:Connect(function() leave(true) end)

	local taskCard = box(gui,"Task",0,0,446,108,dark,15)
	taskCard.Visible, taskCard.BackgroundTransparency = false,.05
	taskCard.AnchorPoint = Vector2.new(.5,0)
	local taskScale = Instance.new("UIScale",taskCard)
	local art = box(taskCard,"Picture",13,18,66,66,panel,12)
	local title = label(taskCard,"Title","",92,11,212,27,17,paper,Enum.Font.GothamBold)
	local instruction = label(taskCard,"Hint","",92,37,342,49,15,muted)
	local stop = button(taskCard,"Skip","K · Выйти",307,11,126,26,panel,muted)
	stop.TextSize = 12
	stop.Activated:Connect(skip)
	local segments = {}
	for j=1,5 do segments[j] = box(taskCard,"Step"..j,15+(j-1)*84,93,80,5,panel,3) end
	local marker = box(gui,"OreMarker",0,0,112,30,dark,10)
	marker.AnchorPoint = Vector2.new(.5,.5)
	marker.Visible = false
	local distance = label(marker,"Distance","",0,0,112,30,14,mint,Enum.Font.GothamBold)
	distance.TextXAlignment = Enum.TextXAlignment.Center
	local arrow = box(marker,"Direction",56,15,14,14)
	arrow.AnchorPoint = Vector2.new(.5,.5)
	box(arrow,"Left",1,4,9,3,mint,2).Rotation = -45
	box(arrow,"Right",6,4,9,3,mint,2).Rotation = 45

	local function resize()
		local size = gui.AbsoluteSize
		offerScale.Scale = math.clamp(math.min((size.X-24)/528,(size.Y-32)/354),.2,1)
		dialogScale.Scale = math.clamp(math.min((size.X-24)/466,(size.Y-32)/196),.2,1)
		taskScale.Scale = math.clamp(math.min((size.X-22)/446,size.Y/490),.35,1)
		taskCard.Position = UDim2.new(.5,0,0,if size.Y<450 then 42 else 64)
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(resize)
	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	resize()

	local ui = {gui=gui, offer=shade, confirm=confirm, task=taskCard, marker=marker}
	-- В кадре метка находится над жилой, за кадром стрелка ведёт к ней.
	function ui.pointAt(position, metres)
		local camera = workspace.CurrentCamera
		local screen = camera.ViewportSize
		local p = camera:WorldToViewportPoint(position + Vector3.yAxis * 2.7)
		local center = screen * .5
		local delta = Vector2.new(p.X,p.Y) - center
		local edge = Vector2.new(math.max(10,center.X-85),math.max(10,center.Y-185))
		local outside = p.Z <= 0 or math.abs(delta.X)>edge.X or math.abs(delta.Y-38)>edge.Y
		if outside then
			if p.Z <= 0 then delta = -delta end
			if delta.Magnitude < .01 then delta = Vector2.xAxis end
			local s = math.max(math.abs(delta.X)/edge.X,math.abs(delta.Y)/edge.Y)
			local pos = center + delta/s
			marker.Position = xy(pos.X,pos.Y)
			arrow.Rotation = math.deg(math.atan2(delta.Y,delta.X))+90
			local offset = delta.Unit * (25 + math.abs(delta.Unit.X)*42)
			arrow.Position = xy(56+offset.X,15+offset.Y)
		else
			marker.Position = xy(p.X,p.Y-38)
			arrow.Rotation, arrow.Position = 180, xy(56,39)
		end
		distance.Text = "Руда · "..math.round(metres).." м"
		marker.Visible = outside or metres > 12
	end
	local lastIcon, lastStep, lastHint
	function ui.show(step, text, hint, id)
		taskCard.Visible = true
		if step == lastStep and id == lastIcon and hint == lastHint then return end
		lastHint = hint
		title.Text, instruction.Text = text, hint
		stop.Visible = step <= #segments
		title.Size = xy(if stop.Visible then 212 else 338,27)
		title.TextColor3 = if stop.Visible then paper else mint
		if id ~= lastIcon then
			art:ClearAllChildren()
			Instance.new("UICorner",art).CornerRadius = UDim.new(0,12)
			local holder = box(art,"Object",4,4,58,58)
			if Items.defs[id] then itemIcon(holder,id) else menu.preview(holder,id,true) end
			lastIcon = id
		end
		if step ~= lastStep then
			for j, bar in segments do
				bar.BackgroundColor3 = if j<step then mint elseif j==step then amber else panel
			end
			art.Size, art.Position = xy(66,66),xy(13,23)
			TweenService:Create(art,TweenInfo.new(.24,Enum.EasingStyle.Back),{Position=xy(13,18)}):Play()
			lastStep = step
		end
	end
	return ui
end

return UI
