local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")
local Input = game:GetService("UserInputService")
local Settings = require(script.Parent.Settings)
local drawMars = require(script.Parent.MenuMars)
local Remotes = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Remotes"))
local serverList = Remotes.get("ServerList")
local joinServer = Remotes.get("JoinServer")
local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")

local rgb = Color3.fromRGB
local white, muted = rgb(249,248,245), rgb(179,192,213)
local accent, dark = rgb(255,151,94), rgb(15,18,28)
local panel, slate = rgb(19,24,37), rgb(40,48,66)
local pos = UDim2.fromOffset
local scale = UDim2.fromScale
local bold = Enum.Font.GothamBold
local GameMenu = {}

local function screen(name, order)
	local gui = Instance.new("ScreenGui")
	gui.Name = name
	gui.DisplayOrder = order
	gui.ResetOnSpawn = false
	gui.Enabled = false
	gui.Parent = playerGui
	return gui
end

local function round(obj, radius)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0,radius)
	corner.Parent = obj
end

local function frame(parent, name, size, position, color)
	local f = Instance.new("Frame")
	f.Name = name
	f.BorderSizePixel = 0
	f.Size, f.Position = size, position
	f.BackgroundColor3 = color or white
	f.BackgroundTransparency = if color then 0 else 1
	f.Parent = parent
	return f
end

local function label(parent, text, size, color, x, y, w, h, font)
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Position, l.Size = pos(x,y), pos(w,h)
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.TextColor3, l.TextSize, l.Font = color, size, font or Enum.Font.Gotham
	l.Text = text
	l.Parent = parent
	return l
end

local function button(parent, name, text, x, y, w, h, primary)
	local b = Instance.new("TextButton")
	b.Name = name
	b.Position, b.Size = pos(x,y), pos(w,h)
	b.BackgroundColor3 = if primary then accent else slate
	b.TextColor3 = if primary then dark else white
	b.TextSize, b.Font, b.Text = 17, bold, text
	round(b,9)
	b.Parent = parent
	return b
end

local function background()
	local sky = screen("MenuSky",29)
	sky.ScreenInsets = Enum.ScreenInsets.None
	local space = frame(sky,"Space",scale(1,1),pos(0,0),Color3.new(1,1,1))
	space.Active = true
	local gradient = Instance.new("UIGradient")
	gradient.Color = ColorSequence.new(rgb(7,12,23),rgb(39,28,38))
	gradient.Rotation = 18
	gradient.Parent = space
	local rng = Random.new(57)
	for i = 1, 155 do
		local n = if i % 6 == 0 then 2 else 1
		local star = frame(space,"Star",pos(n,n),scale(rng:NextNumber(),rng:NextNumber()),white)
		star.BackgroundTransparency = rng:NextNumber(.25,.88)
	end
	local mars = frame(space,"Mars",pos(0,0),scale(.82,.55))
	mars.AnchorPoint = Vector2.new(.5,.5)
	drawMars(mars)
	local function resize()
		local w,h = space.AbsoluteSize.X,space.AbsoluteSize.Y
		local narrow = w < h
		local size = if narrow then w*.94 else math.min(w*.68,h*1.27)
		mars.Position = if narrow then scale(.83,.15) else scale(.865,.59)
		mars.Size = pos(size,size)
	end
	space:GetPropertyChangedSignal("AbsoluteSize"):Connect(resize)
	resize()
	return sky
end

local function serverPanel(gui)
	local box = frame(gui,"Servers",pos(480,346),scale(.5,.5),panel)
	box.AnchorPoint = Vector2.new(.5,.5)
	box.Visible = false
	round(box,16)
	local fit = Instance.new("UIScale")
	fit.Parent = box
	local function resize()
		local size = gui.AbsoluteSize
		fit.Scale = math.max(.1,math.min(1,(size.X-24)/480,(size.Y-16)/346))
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(resize)
	resize()
	label(box,"Миры",26,white,22,16,400,36,bold)
	local status = label(box,"",14,muted,22,53,440,24)
	local list = Instance.new("ScrollingFrame")
	list.Size, list.Position = pos(442,184), pos(20,84)
	list.ScrollBarThickness = 4
	list.BackgroundTransparency, list.BorderSizePixel = 1,0
	list.Parent = box
	local back = button(box,"Back","Назад",20,282,164,44)
	local update = button(box,"Refresh","Обновить",296,282,164,44,true)
	local generation = 0
	local joining
	local function failed(id, reason)
		if not joining or joining.id ~= id then return end
		joining.button.Text = "Переселиться"
		joining = nil
		status.Text = reason
		update.Interactable = true
	end
	joinServer.OnClientEvent:Connect(failed)
	local function addRow(i, server)
		local row = frame(list,"Server"..i,pos(434,54),pos(0,(i-1)*62),slate)
		round(row,9)
		local name = if server.id == 0 then "Roblox Studio" else "Мир "..server.id
		label(row,name,15,white,12,0,110,54,Enum.Font.GothamMedium)
		local info = label(row,string.format("онлайн %d / %d · баз %d / %d",server.players,server.max,server.bases,server.maxBases),12,muted,122,0,170,54)
		info.TextXAlignment = Enum.TextXAlignment.Left
		if server.current or server.bases >= server.maxBases then
			local text = if server.current then "Твой мир" else "Нет мест"
			local tag = label(row,text,15,if server.current then rgb(125,235,192) else muted,303,0,116,54)
			tag.TextXAlignment = Enum.TextXAlignment.Center
			return
		end
		local join = button(row,"Join","Переселиться",303,7,116,40,true)
		join.TextSize = 13
		join.Activated:Connect(function()
			if joining then return end
			local attempt = {id = server.id, button = join}
			joining = attempt
			join.Text = "Переход…"
			update.Interactable = false
			joinServer:FireServer(server.id)
			task.delay(20,function()
				if joining == attempt then failed(server.id,"Мир не ответил. Обнови список.") end
			end)
		end)
	end
	local function refresh()
		if joining or not update.Interactable then return end
		generation += 1
		local token = generation
		update.Interactable = false
		list:ClearAllChildren()
		list.CanvasSize, list.CanvasPosition = pos(0,0), Vector2.zero
		status.Text = "Загрузка…"
		task.delay(10,function()
			if token == generation and not update.Interactable and not joining then
				generation += 1
				status.Text = "Сервер не ответил. Попробуй ещё раз."
				update.Interactable = true
			end
		end)
		local ok, result = pcall(function() return serverList:InvokeServer() end)
		if token ~= generation then return end
		update.Interactable = true
		if not ok or type(result) ~= "table" then
			status.Text = "Не удалось загрузить список. Попробуй ещё раз."
			return
		end
		table.sort(result,function(a,b)
			if a.current ~= b.current then return a.current end
			return a.players > b.players
		end)
		status.Text = string.format("Миров: %d · переселиться можно только без базы",#result)
		for i, server in result do addRow(i,server) end
		list.CanvasSize = pos(0,math.max(0,#result*62-8))
	end
	update.Activated:Connect(refresh)
	return box,back,refresh
end

function GameMenu.start()
	local sky = background()
	local gui = screen("GameMenu",30)
	local modal = button(gui,"Modal","",0,0,0,0)
	modal.Modal, modal.Selectable = true,false
	local main = frame(gui,"Main",pos(360,350),scale(.1,.5))
	main.AnchorPoint = Vector2.new(0,.5)
	local fit = Instance.new("UIScale")
	fit.Parent = main
	local function resize()
		local w,h = gui.AbsoluteSize.X,gui.AbsoluteSize.Y
		local narrow = w < h
		fit.Scale = math.max(.1,math.min(1.2, (h-20)/350, w/(if narrow then 410 else 810)))
		main.Position = if narrow then UDim2.new(.5,-180*fit.Scale,.56,0) else scale(.09,.48)
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(resize)
	resize()
	frame(main,"Line",pos(34,2),pos(2,11),accent)
	label(main,"М А Р С    /    0 4",14,accent,48,0,290,22,bold)
	label(main,"COSMOS",74,white,-3,25,366,82,Enum.Font.GothamBlack)
	label(main,"Выживание на Марсе",20,muted,2,109,350,28)
	local play = button(main,"Play","Играть",0,171,360,60,true)
	play.TextSize = 21
	local browse = button(main,"ServersButton","Миры",0,243,174,52)
	local settings = button(main,"SettingsButton","Настройки",186,243,174,52)
	local hint = label(main,"P  Меню      N  Настройки      T  Команда      B  Инвентарь",13,muted,0,312,360,30)
	local touchGui = screen("TouchMenu", 16)
	local menuButton = button(touchGui,"Open","Меню",0,6,88,40)
	menuButton.Position = UDim2.new(.5,-44,0,6)
	local function updateInput()
		hint.Visible = Input.PreferredInput == Enum.PreferredInput.KeyboardAndMouse
		touchGui.Enabled = Input.TouchEnabled and not Settings.lesson and not Settings.menuOpen and not Settings.open
	end
	Settings.lessonChanged.Event:Connect(updateInput)
	Input:GetPropertyChangedSignal("PreferredInput"):Connect(updateInput)
	Input:GetPropertyChangedSignal("TouchEnabled"):Connect(updateInput)
	local servers,back,refresh = serverPanel(gui)
	local function home()
		main.Visible,servers.Visible = true,false
	end
	local showPlayers
	local function setOpen(open)
		if Settings.lesson then return end
		if Settings.open then Settings.toggle() end
		Settings.menuOpen = open
		updateInput()
		gui.Enabled,sky.Enabled = open,open
		if open then
			home()
			showPlayers = StarterGui:GetCoreGuiEnabled(Enum.CoreGuiType.PlayerList)
			StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList,false)
		elseif showPlayers then
			StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList,true)
		end
		Input.MouseIconEnabled = Settings.mouseFree()
		Input.MouseBehavior = if Settings.mouseFree() then Enum.MouseBehavior.Default else Enum.MouseBehavior.LockCenter
	end
	Settings.changed.Event:Connect(function(open)
		updateInput()
		if Settings.menuOpen then gui.Enabled = not open end
	end)
	play.Activated:Connect(function()
		play.Text = "Продолжить"
		setOpen(false)
	end)
	menuButton.Activated:Connect(function() setOpen(true) end)
	back.Activated:Connect(home)
	browse.Activated:Connect(function()
		main.Visible, servers.Visible = false,true
		refresh()
	end)
	settings.Activated:Connect(Settings.toggle)
	local action = ReplicatedStorage:WaitForChild("Inputs"):WaitForChild("Settings"):WaitForChild("Menu")
	action.Pressed:Connect(function()
		if Input:GetFocusedTextBox() then return end
		if Settings.menuOpen and Settings.open then
			Settings.toggle()
		elseif Settings.menuOpen and servers.Visible then
			home()
		else
			play.Text = "Продолжить"
			setOpen(not Settings.menuOpen)
		end
	end)
	setOpen(true)
end

return GameMenu
