-- Инвентарь и хотбар. Содержимое — от сервера (server/InventoryStore, InventoryUpdate); клиент
-- только показывает его, выбирает предмет в руке (1–9) и просит переложить (InventoryMove).
-- Окно инвентаря — B (I занята приближением штатной камеры): щелчок по предмету берёт его, щелчок по другой ячейке кладёт туда
-- (одинаковые складываются, разные меняются местами).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Items = require(Shared:WaitForChild("Items"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local icon = require(script.Parent.ItemIcons)
local TweenService = game:GetService("TweenService")
local Settings = require(script.Parent.Settings)

local player = Players.LocalPlayer
local rgb = Color3.fromRGB

local SLOT = 56
local GAP = 6
local PANEL = rgb(24, 26, 32)
local SELECTED = rgb(255, 214, 90)
local PICKED = rgb(110, 190, 255)

type Stack = { id: string, count: number }

local updateRemote = Remotes.get("InventoryUpdate")
local moveRemote = Remotes.get("InventoryMove")

local Inventory = {}

local slots: { Stack | false } = table.create(Items.SLOTS, false)
local selected = 1
local picked: number? = nil
local gainedSlot = {}

local gui: ScreenGui
local hotbar: Frame
local window: Frame
local itemName: TextLabel
local modal: TextButton
-- Кнопки ячеек: в хотбаре (1..9) и в окне (1..SLOTS).
local hotbarCells: { TextButton } = {}
local windowCells: { TextButton } = {}
local nameShownAt = 0
local inspectTitle: TextLabel

-- Что в руке (id) или nil.
function Inventory.selectedId(): string?
	local stack = slots[selected]
	if Settings.lesson and stack and stack.id ~= Settings.lessonTool then return nil end
	return if stack then stack.id else nil
end

-- Стопка в ячейке i или nil (client/ChestView).
function Inventory.at(i: number): { id: string, count: number }?
	local stack = slots[i]
	return if stack then stack else nil
end

-- Серверу нужен номер ячейки: что в ней лежит, он проверит сам.
function Inventory.selectedSlot(): number
	return selected
end

-- Показываем настоящую клавишу, даже если игрок переложил предмет.
function Inventory.hotkey(id: string): number?
	for i = 1, Items.HOTBAR do
		local stack = slots[i]
		if stack and stack.id == id then return i end
	end
	return nil
end

function Inventory.count(id: string): number
	local total = 0
	for _, stack in slots do
		if stack and stack.id == id then
			total += stack.count
		end
	end
	return total
end

local function drawCell(cell: TextButton, index: number, highlight: Color3?)
	local stack = slots[index]
	local tile = cell:FindFirstChild("Tile") :: Frame
	local count = cell:FindFirstChild("Count") :: TextLabel
	local stroke = cell:FindFirstChildOfClass("UIStroke") :: UIStroke
	local id = if stack then stack.id else nil
	local def = id and Items.defs[id]
	icon(tile,id)
	local previous = cell:GetAttribute("Amount")
	local amount = if stack then stack.count else 0
	local newItem = cell:GetAttribute("ItemId") ~= id
	local active = highlight ~= nil
	local wasActive = cell:GetAttribute("Active")
	cell:SetAttribute("Active",active)
	cell:SetAttribute("ItemId",id)
	cell:SetAttribute("Amount",amount)
	cell.BackgroundColor3 = if active then rgb(62,52,43) elseif def then rgb(30,38,54) else rgb(26,31,43)
	cell.BackgroundTransparency = if def then .035 else .39
	count.Text = if amount>1 then tostring(amount) else ""
	stroke.Color = highlight or (if def then def.color:Lerp(rgb(128,152,180),.4) else rgb(116,122,139))
	stroke.Transparency = if active then 0 elseif def then .22 else .5
	stroke.Thickness = if active then 2.6 else 1.3
	if def and ((active and not wasActive) or (previous and amount>previous) or newItem) then
		local scale = tile:FindFirstChildOfClass("UIScale")
		scale.Scale = .72
		TweenService:Create(scale,TweenInfo.new(.25,Enum.EasingStyle.Back),{Scale=1}):Play()
	end
end

local function allowed(index: number): boolean
	if not Settings.lesson then return true end
	local stack = slots[index]
	return stack ~= false and stack.id == Settings.lessonTool
end

local function redraw()
	for i, cell in hotbarCells do
		local enabled = allowed(i)
		cell.Interactable = enabled
		cell.LessonShade.Visible = not enabled
		local color = if Settings.lesson and enabled then rgb(92,244,184) elseif i == selected and enabled then SELECTED else nil
		drawCell(cell, i, color)
	end
	for i, cell in windowCells do
		drawCell(cell, i, if i == picked then PICKED elseif i == selected then SELECTED else nil)
	end
end

local function makeCell(parent: Instance, position: UDim2, index: number?): TextButton
	local cell = Instance.new("TextButton")
	cell.Name = "Slot"..tostring(index)
	cell.Size = UDim2.fromOffset(SLOT, SLOT)
	cell.Position = position
	cell.BackgroundColor3 = rgb(36, 38, 46)
	cell.BackgroundTransparency = 0.2
	cell.Text = ""
	cell.AutoButtonColor = false
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = cell
	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = cell
	local tile = Instance.new("Frame")
	tile.Name = "Tile"
	tile.AnchorPoint = Vector2.new(0.5, 0.5)
	tile.Position = UDim2.fromScale(.52,.515)
	tile.Size = UDim2.fromOffset(SLOT - 7,SLOT - 7)
	tile.BackgroundTransparency = 1
	Instance.new("UIScale").Parent = tile
	tile.Parent = cell
	local count = Instance.new("TextLabel")
	count.Name = "Count"
	count.ZIndex = 3
	count.AnchorPoint = Vector2.new(1, 1)
	count.Position = UDim2.new(1, -4, 1, -2)
	count.Size = UDim2.fromOffset(40, 16)
	count.BackgroundTransparency = 1
	count.TextColor3 = Color3.new(1, 1, 1)
	count.TextStrokeTransparency = 0.2
	count.Font = Enum.Font.GothamBold
	count.TextSize = 14
	count.TextXAlignment = Enum.TextXAlignment.Right
	count.Parent = cell
	if index and index <= Items.HOTBAR then
		local number = Instance.new("TextLabel")
		number.Position = UDim2.fromOffset(1, 1)
		number.ZIndex = 3
		number.TextStrokeTransparency = .17
		number.Size = UDim2.fromOffset(14, 14)
		number.BackgroundTransparency = 1
		number.TextColor3 = rgb(190, 196, 206)
		number.Font = Enum.Font.GothamBold
		number.TextSize = 11
		number.Text = tostring(index)
		number.Parent = cell
	end
	cell.Parent = parent
	return cell
end

local function showName()
	local stack = slots[selected]
	local def = stack and Items.defs[stack.id]
	itemName.Text = if def then def.name else ""
	if stack and stack.id == "Ice" and not Settings.building then
		itemName.Text ..= " · ЛКМ — заправить"
	end
	itemName.TextTransparency = 0
	itemName.TextStrokeTransparency = 0.4
	nameShownAt = os.clock()
end

-- Предмет в руке рисует сервер (server/HeldItems): так его видят и другие игроки.
local holdRemote = Remotes.get("HoldItem")
local piloting = false
local function hold()
	holdRemote:FireServer(if piloting or not allowed(selected) then 0 else selected)
end

-- Только после выдачи ресурса сервером. Значок летит в реальную ячейку.
function Inventory.collect(id: string)
	if not hotbar.Visible or Settings.mouseFree() then return end
	local destination = hotbarCells[gainedSlot[id]]
	if not destination or destination:GetAttribute("ItemId")~=id then return end
	local target = destination.AbsolutePosition - gui.AbsolutePosition + destination.AbsoluteSize*.5
	local pickup = Instance.new("Frame")
	pickup.Name = "Pickup"
	pickup.AnchorPoint = Vector2.new(.5,.5)
	pickup.Position = UDim2.new(.5,32,.5,-18)
	pickup.Size = UDim2.fromOffset(45,45)
	pickup.BackgroundTransparency = 1
	pickup.ZIndex = 5
	icon(pickup,id)
	pickup.Parent = gui
	local move = TweenService:Create(pickup,TweenInfo.new(.49,Enum.EasingStyle.Quad,Enum.EasingDirection.In),{
		Position=UDim2.fromOffset(target.X,target.Y),Size=UDim2.fromOffset(21,21),
	})
	move.Completed:Once(function()
		pickup:Destroy()
		if destination:GetAttribute("ItemId")==id then
			local scale = destination.Tile:FindFirstChildOfClass("UIScale")
			scale.Scale = 1.15
			TweenService:Create(scale,TweenInfo.new(.2),{Scale=1}):Play()
		end
	end)
	move:Play()
end

local function select(index: number)
	if not allowed(index) or (Settings.lesson and Settings.buildMenuOpen) then return end
	if selected ~= index then
		selected = index
		redraw()
		showName()
		hold()
	end
end

local function setOpen(open: boolean)
	hotbar.Visible = not open and not piloting
	window.Visible = open
	inspectTitle.Text = "Инвентарь"
	itemName.Visible = not open and not piloting
	modal.Visible = open
	picked = nil
	Settings.inventoryOpen = open
	UserInputService.MouseIconEnabled = Settings.mouseFree()
	if not Settings.mouseFree() then
		UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
	end
	redraw()
end

local function build()
	gui = Instance.new("ScreenGui")
	gui.Name = "Inventory"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 10

	local width = Items.HOTBAR * SLOT + (Items.HOTBAR - 1) * GAP
	hotbar = Instance.new("Frame")
	hotbar.Name = "Hotbar"
	hotbar.AnchorPoint = Vector2.new(0.5, 1)
	hotbar.Position = UDim2.new(0.5, 0, 1, -14)
	hotbar.Size = UDim2.fromOffset(width, SLOT)
	hotbar.BackgroundTransparency = 1
	hotbar.Parent = gui
	for i = 1, Items.HOTBAR do
		local cell = makeCell(hotbar, UDim2.fromOffset((i - 1) * (SLOT + GAP), 0), i)
		cell.Activated:Connect(function()
			if not Settings.menuOpen and not Settings.open and not Settings.tutorialOpen then select(i) end
		end)
		local lock = Instance.new("Frame")
		lock.Name, lock.Size = "LessonShade", UDim2.fromScale(1,1)
		lock.BackgroundColor3, lock.BackgroundTransparency = rgb(10,14,24), .23
		lock.ZIndex, lock.Visible = 4, false
		Instance.new("UICorner",lock).CornerRadius = UDim.new(0,8)
		lock.Parent = cell
		hotbarCells[i] = cell
	end

	itemName = Instance.new("TextLabel")
	itemName.AnchorPoint = Vector2.new(0.5, 1)
	itemName.Position = UDim2.new(0.5, 0, 1, -14 - SLOT - 6)
	itemName.Size = UDim2.fromOffset(300, 22)
	itemName.BackgroundTransparency = 1
	itemName.TextColor3 = Color3.new(1, 1, 1)
	itemName.TextTransparency = 1
	itemName.TextStrokeTransparency = 1
	itemName.Font = Enum.Font.GothamBold
	itemName.TextSize = 17
	itemName.Parent = gui

	-- Окно: рюкзак (3 ряда) и хотбар отдельной строкой снизу.
	local rows = Items.SLOTS // Items.HOTBAR
	window = Instance.new("Frame")
	window.Name = "Window"
	window.AnchorPoint = Vector2.new(0.5, 0.5)
	window.Position = UDim2.fromScale(0.5, 0.48)
	window.Size = UDim2.fromOffset(width + 32, rows * (SLOT + GAP) + 16 + 60)
	window.BackgroundColor3 = PANEL
	window.BackgroundTransparency = 0.08
	window.Visible = false
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 10)
	corner.Parent = window
	window.Parent = gui
	local title = Instance.new("TextLabel")
	title.Position = UDim2.fromOffset(16, 8)
	title.Size = UDim2.fromOffset(width, 32)
	title.BackgroundTransparency = 1
	title.TextColor3 = rgb(255, 196, 150)
	title.Font = Enum.Font.GothamBold
	title.TextSize = 20
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.Text = "Инвентарь"
	title.Parent = window
	inspectTitle = title
	local hint = Instance.new("TextLabel")
	hint.Position = UDim2.fromOffset(16, 8)
	hint.Size = UDim2.fromOffset(width, 32)
	hint.BackgroundTransparency = 1
	hint.TextColor3 = rgb(160, 166, 176)
	hint.Font = Enum.Font.Gotham
	hint.TextSize = 14
	hint.TextXAlignment = Enum.TextXAlignment.Right
	hint.Text = "Щелчок — взять / положить  ·  B — закрыть"
	hint.Parent = window
	for i = 1, Items.SLOTS do
		-- Ячейки хотбара — нижний ряд окна, рюкзак — над ним.
		local row = if i <= Items.HOTBAR then rows - 1 else (i - Items.HOTBAR - 1) // Items.HOTBAR
		local column = (i - 1) % Items.HOTBAR
		local y = 48 + row * (SLOT + GAP) + (if i <= Items.HOTBAR then 10 else 0)
		local cell = makeCell(window, UDim2.fromOffset(16 + column * (SLOT + GAP), y), i)
		local function identify()
			local item = slots[i]
			title.Text = if item then Items.defs[item.id].name else "Инвентарь"
		end
		cell.MouseEnter:Connect(identify)
		cell.MouseLeave:Connect(function() title.Text = "Инвентарь" end)
		cell.Activated:Connect(function()
			if Settings.lesson then return end
			identify()
			if picked == nil then
				if slots[i] then
					picked = i
				end
			else
				if picked ~= i then
					moveRemote:FireServer(picked, i)
				end
				picked = nil
			end
			redraw()
		end)
		windowCells[i] = cell
	end

	-- Невидимая модальная кнопка освобождает мышь, пока окно открыто.
	modal = Instance.new("TextButton")
	modal.Size = UDim2.fromOffset(0, 0)
	modal.BackgroundTransparency = 1
	modal.Text = ""
	modal.Modal = true
	modal.Visible = false
	modal.Parent = gui

	local barScale = Instance.new("UIScale")
	barScale.Parent = hotbar
	local windowScale = Instance.new("UIScale")
	windowScale.Parent = window
	local function resize()
		local size = gui.AbsoluteSize
		barScale.Scale = math.clamp((size.X - 24) / width, 0.1, 1)
		window.Position = UDim2.fromScale(.5,if size.Y>=535 and size.X<1130 then .392 else .48)
		windowScale.Scale = math.clamp(math.min((size.X - 16) / (width + 32),
			(size.Y - 28) * 0.88 / window.Size.Y.Offset), 0.1, 1)
		itemName.Position = UDim2.new(0.5, 0, 1, -20 - SLOT * barScale.Scale)
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(resize)
	gui.Parent = player:WaitForChild("PlayerGui")
	resize()
end

-- В корабле хотбар прячем: внизу панель полёта.
function Inventory.setPiloting(active: boolean)
	if piloting == active then
		return
	end
	piloting = active
	hold()
	hotbar.Visible = not active
	itemName.Visible = not active
	if active and window.Visible then
		setOpen(false)
	end
end

function Inventory.start()
	-- Свой хотбар: штатный рюкзак Roblox показал бы ещё один для инструмента в руке.
	game:GetService("StarterGui"):SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)
	-- Новое тело приходит с пустыми руками.
	Players.LocalPlayer.CharacterAdded:Connect(function()
		task.wait(0.5)
		hold()
	end)
	build()
	Settings.lessonChanged.Event:Connect(function()
		redraw()
		hold()
		if not allowed(selected) then itemName.Text = "" end
	end)
	redraw()
	updateRemote.OnClientEvent:Connect(function(list: { Stack | false })
		local oldItem = Inventory.selectedId()
		for i = 1, Items.SLOTS do
			local stack,old = list[i],slots[i]
			if type(stack)=="table" and (not old or old.id~=stack.id or old.count<stack.count) then
				gainedSlot[stack.id] = i
			end
			slots[i] = if type(stack) == "table" then stack else false
		end
		redraw()
		-- Предмет могли переложить или потратить.
		if oldItem ~= Inventory.selectedId() then hold() end
	end)
	local context = ReplicatedStorage:WaitForChild("Inputs"):WaitForChild("Inventory")
	for i = 1, Items.HOTBAR do
		(context:WaitForChild("Slot" .. i) :: InputAction).Pressed:Connect(function()
			if not Settings.menuOpen and not Settings.open and not Settings.tutorialOpen then select(i) end
		end)
	end
	local toggle = context:WaitForChild("Toggle") :: InputAction
	toggle.Pressed:Connect(function()
		if not piloting and not Settings.menuOpen and not Settings.open and not Settings.lesson then
			setOpen(not window.Visible)
		end
	end)
	game:GetService("RunService").RenderStepped:Connect(function()
		local age = os.clock() - nameShownAt
		if age > 1.5 then
			local fade = math.clamp((age - 1.5) / 0.5, 0, 1)
			itemName.TextTransparency = fade
			itemName.TextStrokeTransparency = 0.4 + 0.6 * fade
		end
	end)
end

return Inventory
