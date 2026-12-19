-- Настройки игрока (N): графика и чувствительность мыши.
--
-- Пешком камера штатная (PlayerModule), её чувствительность — UserInputService.MouseDeltaSensitivity.
-- Корабль считает мышь сам (ScoutFlight) и берёт множитель отсюда; пока игрок в корабле,
-- MouseDeltaSensitivity держим 1, чтобы его настройка не умножалась ещё раз.
-- Значения живут до выхода из игры.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local player = Players.LocalPlayer
local rgb = Color3.fromRGB

local MIN, MAX, STEP = 0.05, 2, 0.05

local Settings = {}
Settings.ultra = false
Settings.graphicsChanged = Instance.new("BindableEvent")

-- Ползунок Roblox ограничивает дальность даже у уже созданных MeshPart.
-- В Auto фактический уровень клиенту неизвестен, оставляем запас как на первой ступени.
local userGraphics = UserSettings():GetService("UserGameSettings")
local reachByLevel = {360, 780, 940, 1100, 1250, 1600, 2100, 2700, 3500, 4400}
local function updateReach()
	Settings.terrainReach = reachByLevel[userGraphics.SavedQualityLevel.Value] or reachByLevel[1]
	Settings.horizonReach = math.min(550, Settings.terrainReach * .75)
end
userGraphics:GetPropertyChangedSignal("SavedQualityLevel"):Connect(updateReach)
updateReach()

-- Дальние центры остаются внутри видимой зоны. Размер и смещение от глаза
-- делим на одно и то же число, поэтому вершины на границе двух кусков
-- остаются на тех же лучах. Не меняем Size при каждом мелком движении.
function Settings.terrainScale(base: number, distance: number, previous: number): number
	local target = base * .45 + distance / Settings.terrainReach
	if target <= base then return base end
	if previous >= base and previous >= target * .965 and previous <= target * 1.035 then
		return previous
	end
	return target
end

function Settings.setUltra(enabled: boolean)
	if Settings.ultra == enabled then return end
	Settings.ultra = enabled
	Settings.graphicsChanged:Fire(enabled)
end

Settings.footSensitivity = 1
Settings.shipSensitivity = 0.4
-- Панель открыта: мышь свободна, корабль и камера её не трогают.
Settings.open = false
-- Открыта панель команды или приглашение (client/Squad): мышь тоже свободна.
Settings.squadOpen = false
-- Открыто окно инвентаря (client/Inventory).
Settings.inventoryOpen = false
-- Открыто меню игры (client/GameMenu).
Settings.menuOpen = false
-- Открытый вопрос освобождает мышь. Сам урок оставляет камеру и ходьбу.
Settings.tutorialOpen = false
Settings.lesson = nil :: string?
Settings.lessonTool = nil :: string?
Settings.lessonChanged = Instance.new("BindableEvent")
local lessonTools = {Flag="Flag", Floor="Blueprint", Window="Blueprint", Roof="Blueprint", Drill="Drill"}

function Settings.setLesson(step: string?)
	if Settings.lesson == step then return end
	Settings.lesson = step
	Settings.lessonTool = if step then lessonTools[step] else nil
	Settings.lessonChanged:Fire()
end
-- В стройке предмет в руке не действует. Мышь нужна только для выбора детали.
Settings.building = false
Settings.buildMenuOpen = false
-- Открыто окно сундука (client/ChestView).
Settings.chestOpen = false

function Settings.mouseFree(): boolean
	return Settings.tutorialOpen or Settings.open or Settings.squadOpen or Settings.inventoryOpen or Settings.menuOpen or Settings.buildMenuOpen or Settings.chestOpen
end

local gui: ScreenGui
local piloting = false

-- В оптике (client/Weapon) мышь медленнее во столько раз, во сколько ближе картинка.
local aimScale = 1
local function applyMouse()
	UserInputService.MouseDeltaSensitivity = if piloting then 1 else Settings.footSensitivity * aimScale
end

function Settings.setAimScale(scale: number)
	if aimScale ~= scale then
		aimScale = scale
		applyMouse()
	end
end

local function row(parent: Frame, y: number, title: string, key: "footSensitivity" | "shipSensitivity")
	local label = Instance.new("TextLabel")
	label.Position = UDim2.fromOffset(20, y)
	label.Size = UDim2.fromOffset(200, 36)
	label.BackgroundTransparency = 1
	label.TextColor3 = rgb(236, 240, 245)
	label.Font = Enum.Font.GothamMedium
	label.TextSize = 17
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.Text = title
	label.Parent = parent

	local value = Instance.new("TextLabel")
	value.Position = UDim2.fromOffset(268, y)
	value.Size = UDim2.fromOffset(64, 36)
	value.BackgroundTransparency = 1
	value.TextColor3 = rgb(255, 255, 255)
	value.Font = Enum.Font.GothamBold
	value.TextSize = 18
	value.Parent = parent

	local function refresh()
		value.Text = string.format("%.2f", Settings[key])
	end
	local function button(x: number, text: string, delta: number)
		local b = Instance.new("TextButton")
		b.Position = UDim2.fromOffset(x, y + 2)
		b.Size = UDim2.fromOffset(36, 32)
		b.BackgroundColor3 = rgb(54, 63, 82)
		b.TextColor3 = Color3.new(1, 1, 1)
		b.Font = Enum.Font.GothamBold
		b.TextSize = 20
		b.Text = text
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 6)
		corner.Parent = b
		b.Activated:Connect(function()
			Settings[key] = math.clamp(math.round((Settings[key] + delta) / STEP) * STEP, MIN, MAX)
			refresh()
			applyMouse()
		end)
		b.Parent = parent
	end
	button(226, "−", -STEP)
	button(336, "+", STEP)
	refresh()
end

local function graphics(panel: Frame)
	local function option(name, text, x, ultra)
		local b = Instance.new("TextButton")
		b.Name = name
		b.Position = UDim2.fromOffset(x, 84)
		b.Size = UDim2.fromOffset(171, 40)
		b.Text = text
		b.TextSize = 16
		b.Font = Enum.Font.GothamBold
		local function refresh()
			local selected = Settings.ultra == ultra
			b.BackgroundColor3 = if selected then rgb(255,152,96) else rgb(42,51,69)
			b.TextColor3 = if selected then rgb(22,20,26) else rgb(209,220,236)
			b.AutoButtonColor = not selected
		end
		Instance.new("UICorner").Parent = b
		b.Activated:Connect(function() Settings.setUltra(ultra) end)
		Settings.graphicsChanged.Event:Connect(refresh)
		refresh()
		b.Parent = panel
	end
	local function caption(text, y)
		local l = Instance.new("TextLabel")
		l.BackgroundTransparency = 1
		l.TextXAlignment = Enum.TextXAlignment.Left
		l.TextSize = 14
		l.TextColor3 = rgb(176,190,213)
		l.Font = Enum.Font.GothamMedium
		l.Position = UDim2.fromOffset(20,y)
		l.Size = UDim2.fromOffset(352,24)
		l.Text = text
		l.Parent = panel
		return l
	end
	caption("Качество графики", 53)
	option("Standard","Стандарт",20,false)
	option("Ultra","Ультра",201,true)
	local hint = caption("",130)
	local function refresh()
		hint.Text = if Settings.ultra then "Детальный грунт, освещение и тени"
			else "Обычная детализация и освещение"
	end
	Settings.graphicsChanged.Event:Connect(refresh)
	refresh()
end

local back: TextButton
local function build()
	gui = Instance.new("ScreenGui")
	gui.Name = "Settings"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 35
	gui.Enabled = false

	local panel = Instance.new("Frame")
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromOffset(392, 322)
	panel.BackgroundColor3 = rgb(19, 24, 37)
	panel.BackgroundTransparency = 0
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 10)
	corner.Parent = panel
	panel.Parent = gui

	local title = Instance.new("TextLabel")
	title.Position = UDim2.fromOffset(20, 12)
	title.Size = UDim2.fromOffset(352, 32)
	title.BackgroundTransparency = 1
	title.TextColor3 = rgb(255, 196, 150)
	title.Font = Enum.Font.GothamBold
	title.TextSize = 20
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.Text = "Настройки"
	title.Parent = panel

	graphics(panel)
	row(panel, 166, "Мышь пешком", "footSensitivity")
	row(panel, 210, "Мышь в корабле", "shipSensitivity")

	local scale = Instance.new("UIScale")
	scale.Parent = panel
	local function resize()
		scale.Scale = math.min(1, (gui.AbsoluteSize.X - 20)/392, (gui.AbsoluteSize.Y - 16)/322)
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(resize)

	back = Instance.new("TextButton")
	back.Name = "Back"
	back.Position = UDim2.fromOffset(20, 262)
	back.Size = UDim2.fromOffset(352, 42)
	back.BackgroundColor3 = rgb(255, 152, 96)
	back.TextColor3 = rgb(22, 20, 26)
	back.Font = Enum.Font.GothamBold
	back.TextSize = 17
	Instance.new("UICorner").Parent = back
	back.Activated:Connect(function() Settings.toggle() end)
	back.Parent = panel

	-- Невидимая модальная кнопка освобождает мышь, пока панель открыта (и от первого лица).
	local modal = Instance.new("TextButton")
	modal.Size = UDim2.fromOffset(0, 0)
	modal.BackgroundTransparency = 1
	modal.Text = ""
	modal.Modal = true
	modal.Parent = gui

	gui.Parent = player:WaitForChild("PlayerGui")
	resize()
end

Settings.changed = Instance.new("BindableEvent")

function Settings.toggle()
	if Settings.lesson then return end
	Settings.open = not Settings.open
	gui.Enabled = Settings.open
	back.Text = if Settings.menuOpen then "Назад" else "Закрыть"
	Settings.changed:Fire(Settings.open)
	UserInputService.MouseIconEnabled = Settings.mouseFree()
	if not Settings.mouseFree() then
		UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
	end
end

-- Сел в корабль или вышел: чувствительность штатной камеры нужна только пешком.
function Settings.setPiloting(active: boolean)
	piloting = active
	applyMouse()
end

function Settings.start()
	build()
	applyMouse()
	local action = ReplicatedStorage:WaitForChild("Inputs"):WaitForChild("Settings"):WaitForChild("Toggle")
	action.Pressed:Connect(function()
		if not UserInputService:GetFocusedTextBox() then Settings.toggle() end
	end)
end

return Settings
