-- Меню чертежа (ПКМ с чертежом в руке): разделы слева, карточки деталей с теми же моделями,
-- что на земле, и описание с ценой внизу. Внизу экрана — подсказка стройки и строка о
-- приборе под прицелом.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Items = require(Shared:WaitForChild("Items"))
local Spec = require(Shared:WaitForChild("BuildingSpec"))
local View = require(script.Parent.BuildingView)
local itemIcon = require(script.Parent.ItemIcons)

local rgb = Color3.fromRGB
local BACK, SIDE, CARD, CARD_HOVER = rgb(16, 20, 28), rgb(22, 27, 37), rgb(30, 36, 48), rgb(38, 46, 62)
local ACCENT, ACCENT_DARK = rgb(86, 150, 232), rgb(34, 70, 122)
local GOLD, WHITE, MUTED, FAINT = rgb(255, 196, 120), rgb(240, 244, 250), rgb(150, 160, 176), rgb(92, 102, 118)
local SHORT = rgb(255, 110, 96)
local POP = TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local FAST = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
-- Окно рисуем в этом размере и ужимаем на маленьких экранах.
local WIDTH, HEIGHT = 820, 524
local COLUMNS, CARD_W, CARD_H, GAP = 3, 180, 134, 12
-- Запас в шапке.
local STOCK = { "Metal", "Copper", "Silicon", "Lithium", "Ice", "Rare" }

type Card = { button: TextButton, stroke: UIStroke, price: TextLabel, tag: TextLabel, kind: string }
type Tab = { button: TextButton, bar: Frame, name: TextLabel, icon: TextLabel }

local Menu = {}
local gui: ScreenGui
local panel: Frame
local scale: UIScale
local bar: Frame
local hint: TextLabel
local help: TextLabel
local info: TextLabel
local infoArt, infoMeter: Frame
local infoKind
local chips: { [string]: TextLabel } = {}
local cards: { [string]: Card } = {}
local tabs: { Tab } = {}
local detailName: TextLabel
local detailAbout: TextLabel
local detailCost: Frame
local section = 1
local hovered: string? = nil
local current: string? = nil
local lesson: string? = nil
local exitLesson: (() -> ())?
local subtitle, footer: TextLabel
local close: TextButton
local normalFooter = "ЛКМ — выбрать      ПКМ — закрыть      Киянка — разобрать и вернуть материалы"
local openedAt = 0
local counts: (string) -> number = function()
	return 0
end

local function corner(parent: Instance, radius: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
end

local function stroke(parent: Instance, color: Color3, transparency: number, thickness: number?): UIStroke
	local s = Instance.new("UIStroke")
	s.Color, s.Transparency, s.Thickness = color, transparency, thickness or 1
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
	return s
end

local function text(parent: Instance, value: string, size: number, color: Color3, font: Enum.Font?): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Font, l.TextSize, l.TextColor3 = font or Enum.Font.GothamMedium, size, color
	l.Text = value
	l.Parent = parent
	return l
end

local function frame(parent: Instance, position: UDim2, size: UDim2, color: Color3, transparency: number?): Frame
	local f = Instance.new("Frame")
	f.Position, f.Size, f.BackgroundColor3 = position, size, color
	f.BackgroundTransparency, f.BorderSizePixel = transparency or 0, 0
	f.Parent = parent
	return f
end

local function cost(kind: string): Spec.Cost
	return if kind == "Wire" then Spec.WIRE.cost else Spec.defs[kind].cost
end

local function title(kind: string): string
	return if kind == "Wire" then Spec.WIRE.name else Spec.defs[kind].name
end

local names = { Metal="железо", Copper="медь", Silicon="кремний", Lithium="литий", Rare="ксено", Ice="лёд" }
function Menu.price(list: Spec.Cost): string
	local parts = {}
	for _, pair in list do
		table.insert(parts, (names[pair[1]] or Items.defs[pair[1]].name) .. " ×" .. pair[2])
	end
	return table.concat(parts, " · ")
end

local function mineral(parent,id,size,x)
	local holder = frame(parent,UDim2.new(0,x,.5,-size/2),UDim2.fromOffset(size,size),BACK,1)
	itemIcon(holder,id)
end

local function preview(parent: GuiObject, kind: string, small: boolean?)
	local viewport = Instance.new("ViewportFrame")
	viewport.BackgroundTransparency = 1
	viewport.Position, viewport.Size = UDim2.fromOffset(0, 6), UDim2.new(1, 0, 0, 80)
	if small then
		viewport.Size,viewport.Position=UDim2.fromScale(1,1),UDim2.fromScale(0,0)
	end
	viewport.Ambient, viewport.LightColor = rgb(170, 180, 198), rgb(255, 242, 228)
	viewport.LightDirection = Vector3.new(-1, -1, -1)
	local camera = Instance.new("Camera")
	camera.FieldOfView = 30
	-- Ракурсы стен и пола подобраны под клетку 4 студа, деталь растёт вместе с клеткой.
	-- Приборы нарисованы в студах сразу.
	local eye = if Spec.roofs[kind] then Vector3.new(14,-16,16)
		elseif kind=="Stairs" then Vector3.new(28,18,24)
		elseif kind=="Railing" then Vector3.new(6,4,11)
		elseif kind=="WallLamp" then Vector3.new(2,1.3,-3.7)
		elseif kind=="CeilingLamp" then Vector3.new(3,-3.4,4)
		elseif kind=="StreetLamp" then Vector3.new(9,4,18)
		elseif kind=="Turret" then Vector3.new(10,6,-12)
		elseif kind == "Floor" then Vector3.new(12, 14, 16)
		elseif Spec.walls[kind] then Vector3.new(16, 10, 28)
		elseif kind == "Generator" then Vector3.new(11, 9, -19)
		elseif kind == "Battery" then Vector3.new(7, 5, -12)
		elseif kind == "Chest" then Vector3.new(6, 5, -9)
		elseif kind == "Solar" then Vector3.new(9, 9, -14)
		else Vector3.new(4, 6, 10)
	if small then
		eye *= if kind=="Railing" or kind=="CeilingLamp" then 1.65 elseif kind=="Solar" then 1.25 else 1
	end
	camera.CFrame = CFrame.lookAt(eye, Vector3.zero)
	camera.Parent = viewport
	viewport.CurrentCamera = camera
	View.make(kind, false).Parent = viewport
	viewport.Parent = parent
end
Menu.preview = preview

-- Внизу окна: что за деталь под мышью (или выбранная) и чего на неё хватает.
local function showDetail(kind: string?)
	local visible = Spec.sections[section].kinds
	kind = kind or hovered or (if lesson and table.find(visible,lesson) then lesson
		elseif current and table.find(visible,current) then current else visible[1])
	if not kind then
		return
	end
	detailName.Text = title(kind)
	detailAbout.Text = Spec.about[kind] or ""
	for _, child in detailCost:GetChildren() do
		if child:IsA("TextLabel") then
			child:Destroy()
		end
	end
	for index, pair in cost(kind) do
		local have, need = counts(pair[1]), pair[2]
		local chip = text(detailCost, string.format("       %d / %d", have, need), 13,
			if have >= need then WHITE else SHORT, Enum.Font.GothamBold)
		chip.LayoutOrder = index
		chip.Size = UDim2.fromOffset(98, 28)
		mineral(chip,pair[1],26,3)
		chip.BackgroundColor3, chip.BackgroundTransparency = Items.defs[pair[1]].color, 0.78
		corner(chip, 8)
	end
end

local function highlight()
	subtitle.Text = if lesson then "Выбери «"..title(lesson).."»" else "Выбери деталь для постройки"
	subtitle.TextColor3 = if lesson then rgb(92,244,184) else MUTED
	footer.Text = if lesson then "ЛКМ — выбрать подсвеченную деталь      K — выйти из обучения" else normalFooter
	for kind, card in cards do
		local inHand = not lesson and kind == current
		local locked = lesson ~= nil and kind ~= lesson
		card.button.Interactable = not locked
		card.button.LessonShade.Visible = locked
		local suggested = kind == lesson
		local over = kind == hovered
		card.stroke.Color = if suggested then rgb(92,244,184) elseif inHand then GOLD elseif over then ACCENT else FAINT
		card.stroke.Transparency = if suggested or inHand or over then 0 else 0.7
		card.stroke.Thickness = if suggested then 3 elseif inHand or over then 2 else 1
		card.button.BackgroundColor3 = if over then CARD_HOVER else CARD
		card.tag.Visible = inHand or suggested
		card.tag.Text = if suggested then "ЗАДАНИЕ" else "В РУКЕ"
		card.tag.Size = UDim2.fromOffset(if suggested then 69 else 52, 18)
		card.tag.BackgroundColor3 = if suggested then rgb(92,244,184) else GOLD
		for _,amount in card.price:GetChildren() do
			if amount:IsA("TextLabel") then
				amount.TextColor3=if counts(amount.Name)>=amount:GetAttribute("Need") then GOLD else SHORT
			end
		end
	end
	for i, tab in tabs do
		local active = i == section
		tab.button.Interactable = lesson == nil
		tab.button.BackgroundColor3 = if active then ACCENT_DARK else SIDE
		tab.button.BackgroundTransparency = if active then 0 else 1
		tab.bar.Visible = active
		tab.name.TextColor3 = if active then WHITE else MUTED
		tab.icon.BackgroundTransparency = if active then .46 else .85
	end
end

function Menu.suggest(kind: string?, onExit: (() -> ())?)
	exitLesson = onExit
	if lesson == kind then return end
	lesson = kind
	if panel.Visible then highlight() end
end

local function openSection(index: number)
	section = index
	local shown = {}
	for _, kind in Spec.sections[index].kinds do
		shown[kind] = true
	end
	for kind, card in cards do
		card.button.Visible = shown[kind] == true
	end
	hovered = nil
	highlight()
	showDetail(if lesson and shown[lesson] then lesson elseif current and shown[current] then current else Spec.sections[index].kinds[1])
end

local function build(choose: (string?) -> ())
	gui = Instance.new("ScreenGui")
	gui.Name = "Building"
	gui.ResetOnSpawn, gui.IgnoreGuiInset, gui.DisplayOrder = false, true, 14

	panel = frame(gui, UDim2.fromScale(0.5, 0.5), UDim2.fromOffset(WIDTH, HEIGHT), BACK, 0.03)
	panel.Name = "Menu"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Visible = false
	corner(panel, 16)
	stroke(panel, ACCENT, 0.45, 1.5)
	local gradient = Instance.new("UIGradient")
	gradient.Color = ColorSequence.new(rgb(255, 255, 255), rgb(200, 210, 230))
	gradient.Rotation = 90
	gradient.Parent = panel
	scale = Instance.new("UIScale")
	scale.Parent = panel
	local modal = Instance.new("TextButton")
	modal.Size, modal.Text, modal.Modal, modal.BackgroundTransparency = UDim2.fromOffset(0, 0), "", true, 1
	modal.Parent = panel

	-- Шапка: значок, название и запас ресурсов.
	local badge = frame(panel, UDim2.fromOffset(20, 18), UDim2.fromOffset(46, 46), ACCENT)
	corner(badge, 12)
	local badgeGradient = Instance.new("UIGradient")
	badgeGradient.Color = ColorSequence.new(rgb(130, 190, 255), rgb(50, 100, 190))
	badgeGradient.Rotation = 45
	badgeGradient.Parent = badge
	mineral(badge,"Blueprint",40,3)
	local name = text(panel, "ЧЕРТЁЖ", 24, WHITE, Enum.Font.GothamBlack)
	name.Position, name.Size = UDim2.fromOffset(78, 16), UDim2.fromOffset(200, 28)
	name.TextXAlignment = Enum.TextXAlignment.Left
	subtitle = text(panel, "Выбери деталь для постройки", 13, MUTED)
	subtitle.Position, subtitle.Size = UDim2.fromOffset(78, 44), UDim2.fromOffset(300, 18)
	subtitle.TextXAlignment = Enum.TextXAlignment.Left

	local stock = frame(panel, UDim2.fromOffset(WIDTH - 72 - 438, 24), UDim2.fromOffset(438, 32), BACK, 1)
	local row = Instance.new("UIListLayout")
	row.FillDirection, row.HorizontalAlignment = Enum.FillDirection.Horizontal, Enum.HorizontalAlignment.Right
	row.Padding = UDim.new(0, 6)
	row.SortOrder = Enum.SortOrder.LayoutOrder
	row.Parent = stock
	for index, id in STOCK do
		local chip = text(stock, "", 13, WHITE, Enum.Font.GothamBold)
		chip.LayoutOrder = index
		chip.Size = UDim2.fromOffset(67, 32)
		mineral(chip,id,27,2)
		chip.BackgroundColor3, chip.BackgroundTransparency = Items.defs[id].color, 0.8
		corner(chip, 9)
		stroke(chip, Items.defs[id].color, 0.5)
		chips[id] = chip
	end

	close = Instance.new("TextButton")
	close.Position, close.Size = UDim2.fromOffset(WIDTH - 54, 22), UDim2.fromOffset(36, 36)
	-- Шрифт Gotham не знает «✕»: крестик — буква.
	close.BackgroundColor3, close.Text = CARD, "X"
	close.Font, close.TextSize, close.TextColor3 = Enum.Font.GothamBold, 16, MUTED
	corner(close, 10)
	close.Parent = panel
	close.Activated:Connect(function()
		if lesson and exitLesson then exitLesson() return end
		choose(nil)
	end)
	close.MouseEnter:Connect(function()
		close.TextColor3 = WHITE
	end)
	close.MouseLeave:Connect(function()
		close.TextColor3 = MUTED
	end)
	frame(panel, UDim2.fromOffset(20, 78), UDim2.new(1, -40, 0, 1), ACCENT, 0.75)

	-- Разделы.
	local sidebar = frame(panel, UDim2.fromOffset(20, 94), UDim2.fromOffset(200, 382), SIDE)
	corner(sidebar, 12)
	local list = Instance.new("UIListLayout")
	list.Padding = UDim.new(0, 6)
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = sidebar
	local pad = Instance.new("UIPadding")
	pad.PaddingTop, pad.PaddingLeft, pad.PaddingRight = UDim.new(0, 8), UDim.new(0, 8), UDim.new(0, 8)
	pad.Parent = sidebar
	for i, group in Spec.sections do
		local tab = Instance.new("TextButton")
		tab.Size, tab.Text, tab.AutoButtonColor = UDim2.new(1, 0, 0, 56), "", false
		corner(tab, 10)
		tab.LayoutOrder = i
		tab.Parent = sidebar
		local accent = frame(tab, UDim2.fromOffset(0, 12), UDim2.fromOffset(4, 32), ACCENT)
		corner(accent, 2)
		tab.Name = "Page"..i
		local icon = text(tab, "", 16, ACCENT, Enum.Font.GothamBold)
		preview(icon,group.icon,true)
		icon.Position, icon.Size = UDim2.fromOffset(12, 11), UDim2.fromOffset(34, 34)
		icon.BackgroundColor3, icon.BackgroundTransparency = ACCENT, 0.82
		corner(icon, 17)
		local label = text(tab, group.name, 14, MUTED, Enum.Font.GothamBold)
		label.Position, label.Size = UDim2.fromOffset(54, 9), UDim2.new(1, -58, 0, 20)
		label.TextXAlignment = Enum.TextXAlignment.Left
		label.TextTruncate = Enum.TextTruncate.AtEnd
		local count = text(tab, #group.kinds .. (if #group.kinds == 1 then " деталь" elseif #group.kinds < 5 then " детали" else " деталей"), 12, FAINT)
		count.Position, count.Size = UDim2.fromOffset(54, 29), UDim2.new(1, -58, 0, 16)
		count.TextXAlignment = Enum.TextXAlignment.Left
		tab.Activated:Connect(function()
			if not lesson then openSection(i) end
		end)
		table.insert(tabs, { button = tab, bar = accent, name = label, icon = icon })
	end
	local guide = text(sidebar, "Сначала поставь флаг.\nВыбери пол, затем стены\nи крышу.\n\nКрасное число — нужно\nещё собрать ресурс.", 12, MUTED)
	guide.LayoutOrder = #Spec.sections + 1
	guide.Size = UDim2.new(1,0,0,112)
	guide.TextWrapped = true

	-- Карточки деталей текущего раздела.
	local grid = frame(panel, UDim2.fromOffset(236, 94), UDim2.fromOffset(COLUMNS * CARD_W + (COLUMNS - 1) * GAP, 2 * CARD_H + GAP), BACK, 1)
	grid.Name = "Parts"
	sidebar.Name = "Sections"
	local layout = Instance.new("UIGridLayout")
	layout.CellSize, layout.CellPadding = UDim2.fromOffset(CARD_W, CARD_H), UDim2.fromOffset(GAP, GAP)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = grid
	for _, group in Spec.sections do
		for order, kind in group.kinds do
			local button = Instance.new("TextButton")
			button.Name, button.Text, button.AutoButtonColor = kind, "", false
			button.BackgroundColor3, button.LayoutOrder = CARD, order
			corner(button, 12)
			local outline = stroke(button, FAINT, 0.7)
			button.Parent = grid
			local glow = frame(button, UDim2.fromOffset(0, 0), UDim2.new(1, 0, 0, 92), ACCENT, 0.9)
			corner(glow, 12)
			local fade = Instance.new("UIGradient")
			fade.Transparency = NumberSequence.new(0.2, 1)
			fade.Rotation = 90
			fade.Parent = glow
			preview(button, kind)
			local label = text(button, title(kind), 14, WHITE, Enum.Font.GothamBold)
			label.Position, label.Size = UDim2.fromOffset(8, 90), UDim2.new(1, -16, 0, 18)
			local price = text(button,"",12,GOLD)
			price.Position,price.Size = UDim2.fromOffset(8,108),UDim2.new(1,-16,0,24)
			local row=Instance.new("UIListLayout")
			row.FillDirection=Enum.FillDirection.Horizontal
			row.HorizontalAlignment=Enum.HorizontalAlignment.Center
			row.SortOrder=Enum.SortOrder.LayoutOrder
			row.Parent=price
			for index,pair in cost(kind) do
				local amount=text(price,"     "..pair[2],13,GOLD,Enum.Font.GothamBold)
				amount.LayoutOrder=index
				amount.Name=pair[1]
				amount:SetAttribute("Need",pair[2])
				amount.Size=UDim2.fromOffset(46,23)
				mineral(amount,pair[1],23,0)
			end
			local tag = text(button, "В РУКЕ", 10, BACK, Enum.Font.GothamBlack)
			tag.Position, tag.Size = UDim2.fromOffset(8, 8), UDim2.fromOffset(52, 18)
			tag.BackgroundColor3, tag.BackgroundTransparency = GOLD, 0
			corner(tag, 6)
			local shade = frame(button, UDim2.fromOffset(0,0), UDim2.fromScale(1,1), BACK, .22)
			shade.Name, shade.ZIndex, shade.Visible = "LessonShade", 6, false
			corner(shade,12)
			local size = Instance.new("UIScale")
			size.Parent = button
			button.MouseEnter:Connect(function()
				if lesson and lesson ~= kind then return end
				hovered = kind
				TweenService:Create(size, FAST, { Scale = 1.04 }):Play()
				highlight()
				showDetail(kind)
			end)
			button.MouseLeave:Connect(function()
				if hovered == kind then
					hovered = nil
				end
				TweenService:Create(size, FAST, { Scale = 1 }):Play()
				highlight()
				showDetail(nil)
			end)
			button.Activated:Connect(function()
				if not lesson or lesson == kind then choose(kind) end
			end)
			cards[kind] = { button = button, stroke = outline, price = price, tag = tag, kind = kind }
		end
	end

	-- Описание и цена: есть / нужно по каждому ресурсу.
	local detail = frame(panel, UDim2.fromOffset(236, 384), UDim2.fromOffset(COLUMNS * CARD_W + (COLUMNS - 1) * GAP, 92), SIDE)
	corner(detail, 12)
	detailName = text(detail, "", 17, WHITE, Enum.Font.GothamBold)
	detailName.Position, detailName.Size = UDim2.fromOffset(16, 12), UDim2.new(1, -32, 0, 22)
	detailName.TextXAlignment = Enum.TextXAlignment.Left
	detailAbout = text(detail, "", 13, MUTED)
	detailAbout.Position, detailAbout.Size = UDim2.fromOffset(16, 36), UDim2.new(0.55, 0, 0, 40)
	detailAbout.TextXAlignment, detailAbout.TextYAlignment = Enum.TextXAlignment.Left, Enum.TextYAlignment.Top
	detailAbout.TextWrapped = true
	detailCost = frame(detail, UDim2.new(0.55, 24, 0, 14), UDim2.new(0.45, -40, 1, -28), SIDE, 1)
	local costGrid = Instance.new("UIGridLayout")
	costGrid.CellSize, costGrid.CellPadding = UDim2.fromOffset(98, 28), UDim2.fromOffset(8, 8)
	costGrid.HorizontalAlignment = Enum.HorizontalAlignment.Right
	costGrid.SortOrder = Enum.SortOrder.LayoutOrder
	costGrid.Parent = detailCost

	footer = text(panel, normalFooter, 12, MUTED)
	footer.Position, footer.Size = UDim2.fromOffset(20, HEIGHT - 38), UDim2.new(1, -40, 0, 24)

	-- Подсказка стройки внизу экрана.
	bar = frame(gui, UDim2.new(0.5, 0, 1, -102), UDim2.fromOffset(460, 56), BACK, 0.1)
	bar.Name = "Guide"
	bar.AnchorPoint = Vector2.new(0.5, 1)
	bar.Visible = false
	corner(bar, 10)
	stroke(bar, ACCENT, 0.7)
	hint = text(bar, "", 15, WHITE)
	hint.TextScaled = true
	local constraint = Instance.new("UITextSizeConstraint")
	constraint.MaxTextSize, constraint.Parent = 15, hint
	hint.Position, hint.Size = UDim2.fromOffset(8, 6), UDim2.new(1, -16, 0, 22)
	help = text(bar, "", 12, MUTED)
	help.Position, help.Size = UDim2.fromOffset(0, 29), UDim2.new(1, 0, 0, 20)

	-- Над подсказкой стройки, чтобы не спорить с ней за место.
	info = Instance.new("TextLabel")
	info.Name = "Info"
	info.AnchorPoint = Vector2.new(0.5, 1)
	info.Position, info.Size = UDim2.new(0.5, 0, 1, -164), UDim2.fromOffset(0, 40)
	info.AutomaticSize = Enum.AutomaticSize.X
	info.BackgroundColor3, info.BackgroundTransparency = BACK, 0.15
	info.Font, info.TextSize, info.TextColor3 = Enum.Font.GothamMedium, 14, WHITE
	info.Visible = false
	local infoPad = Instance.new("UIPadding")
	infoPad.PaddingLeft, infoPad.PaddingRight = UDim.new(0, 48), UDim.new(0, 14)
	infoPad.Parent = info
	corner(info, 9)
	stroke(info, ACCENT, 0.7)
	infoArt = frame(info,UDim2.fromOffset(-44,2),UDim2.fromOffset(36,36),BACK,1)
	infoMeter = frame(info,UDim2.new(0,0,1,-5),UDim2.new(0,0,0,3),ACCENT)
	corner(infoMeter,2)
	info.Parent = gui
	local scaleBar,scaleInfo=Instance.new("UIScale"),Instance.new("UIScale")
	scaleBar.Parent,scaleInfo.Parent=bar,info
	local function fitGuide()
		local k=math.clamp(math.min((gui.AbsoluteSize.X-18)/480,gui.AbsoluteSize.Y/470),.4,1)
		scaleBar.Scale,scaleInfo.Scale=k,k
		info.Position=UDim2.new(.5,0,1,-102-62*k)
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(fitGuide)
	fitGuide()

	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
end

-- На маленьком экране окно ужимается целиком.
local function fit(): number
	local size = gui.AbsoluteSize
	return math.min(1, (size.X - 40) / WIDTH, (size.Y - 40) / HEIGHT)
end

function Menu.start(choose: (string?) -> ())
	build(choose)
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		scale.Scale = fit()
	end)
	-- ПКМ ещё раз закрывает окно. Тот же щелчок, что его открыл, не считаем.
	UserInputService.InputBegan:Connect(function(input)
		if not lesson and input.UserInputType == Enum.UserInputType.MouseButton2 and panel.Visible and os.clock() - openedAt > 0.2 then
			choose(nil)
		end
	end)
	openSection(1)
end

function Menu.show(open: boolean, active: boolean)
	if open and not panel.Visible then
		openedAt = os.clock()
		hovered = nil
		-- На обучении сразу открываем нужный раздел.
		local target = lesson or current
		for i, group in Spec.sections do
			if target and table.find(group.kinds, target) then
				openSection(i)
			end
		end
		scale.Scale = fit() * 0.92
		TweenService:Create(scale, POP, { Scale = fit() }):Play()
	end
	panel.Visible = open
	bar.Visible = active
end

-- Какая деталь сейчас в руке: подсвечивается в меню.
function Menu.current(kind: string?)
	current = kind
	if panel.Visible then
		highlight()
	end
end

function Menu.balance(count: (string) -> number)
	counts = count
	local dirty=false
	for id, chip in chips do
		local value = "       "..count(id)
		if chip.Text ~= value then
			chip.Text = value
			dirty = true
		end
	end
	if dirty then showDetail(nil) highlight() end
end

function Menu.info(value: string?,kind: string?,fraction: number?)
	info.Visible = value~=nil
	if not value then return end
	info.Text = value
	if kind and kind~=infoKind then
		infoKind=kind
		infoArt:ClearAllChildren()
		preview(infoArt,kind,true)
	end
	infoMeter.Visible = fraction~=nil
	if fraction then
		infoMeter.Size=UDim2.new(math.clamp(fraction,0,1),0,0,3)
		infoMeter.BackgroundColor3=if fraction<.15 then SHORT elseif kind=="Battery" then rgb(108,246,162) else ACCENT
	end
end

function Menu.guide(value: string, color: Color3, kind: string?)
	hint.Text, hint.TextColor3 = value, color
	-- Стена и дверь сами встают на край клетки, ближайший к прицелу.
	help.Text = if lesson then "ЛКМ — поставить подсвеченную деталь" elseif kind == "Remove" then "ЛКМ — сломать"
		elseif kind == "Wire" then "ЛКМ — первый прибор, потом второй     ПКМ — детали"
		elseif kind and Spec.mounted[kind] and kind~="CeilingLamp" then "ЛКМ — закрепить     ПКМ — детали"
		elseif kind and Spec.walls[kind] then "ЛКМ — поставить     край — куда смотришь     ПКМ — детали"
		else "ЛКМ — поставить     R — повернуть     ПКМ — детали"
end

return Menu
