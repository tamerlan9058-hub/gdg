-- Окно сундука: сверху его ячейки, снизу весь инвентарь. Щелчок по стопке в инвентаре
-- кладёт её в сундук, по стопке в сундуке — забирает. Решает сервер (server/Chests).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Items = require(Shared:WaitForChild("Items"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Spec = require(Shared:WaitForChild("BuildingSpec"))
local icon = require(script.Parent.ItemIcons)
local Inventory = require(script.Parent.Inventory)
local Settings = require(script.Parent.Settings)
local View = require(script.Parent.BuildingView)

local player = Players.LocalPlayer
local rgb = Color3.fromRGB
local BACK, CELL, CELL_HOVER = rgb(16, 20, 28), rgb(32, 38, 50), rgb(44, 54, 72)
local ACCENT, WHITE, MUTED = rgb(214, 118, 64), rgb(240, 244, 250), rgb(150, 160, 176)
local SIZE, GAP, COLUMNS = 56, 6, 9

local ChestView = {}
local request = Remotes.get("ChestRequest")
local gui: ScreenGui
local panel: Frame
local chestCells: { TextButton } = {}
local bagCells: { TextButton } = {}
local openId: number? = nil
-- Та же E, что закрыла окно, не должна сразу открыть его снова через кнопку сундука.
local closedAt = 0
local contents: { any } = {}

local function corner(parent: Instance, radius: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
end

local function text(parent: Instance, value: string, size: number, color: Color3, font: Enum.Font?): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Font, l.TextSize, l.TextColor3 = font or Enum.Font.GothamMedium, size, color
	l.Text = value
	l.Parent = parent
	return l
end

local function cell(parent: Instance, x: number, y: number, onClick: () -> ()): TextButton
	local b = Instance.new("TextButton")
	b.Text, b.AutoButtonColor = "", false
	b.Position, b.Size = UDim2.fromOffset(x, y), UDim2.fromOffset(SIZE, SIZE)
	b.BackgroundColor3 = CELL
	corner(b, 8)
	local count = text(b, "", 13, WHITE, Enum.Font.GothamBold)
	count.Name = "Count"
	count.AnchorPoint = Vector2.new(1, 1)
	count.Position, count.Size = UDim2.new(1, -4, 1, -2), UDim2.fromOffset(40, 16)
	count.TextXAlignment = Enum.TextXAlignment.Right
	count.TextStrokeTransparency = 0.4
	count.ZIndex = 3
	b.MouseEnter:Connect(function()
		b.BackgroundColor3 = CELL_HOVER
	end)
	b.MouseLeave:Connect(function()
		b.BackgroundColor3 = CELL
	end)
	b.Activated:Connect(onClick)
	b.Parent = parent
	return b
end

local function draw(button: TextButton, stack: any)
	icon(button, if stack then stack.id else nil)
	local count = button:FindFirstChild("Count") :: TextLabel
	count.Text = if stack and stack.count > 1 then tostring(stack.count) else ""
end

local function redraw()
	for i, button in chestCells do
		draw(button, contents[i])
	end
	for i, button in bagCells do
		draw(button, Inventory.at(i))
	end
end

local function setOpen(id: number?)
	if openId and not id then
		closedAt = os.clock()
	end
	openId = id
	panel.Visible = id ~= nil
	Settings.chestOpen = id ~= nil
	UserInputService.MouseIconEnabled = Settings.mouseFree()
	if not Settings.mouseFree() then
		UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
	end
end

local function close()
	if openId then
		request:FireServer("close")
		setOpen(nil)
	end
end

local function build()
	gui = Instance.new("ScreenGui")
	gui.Name = "Chest"
	gui.IgnoreGuiInset, gui.ResetOnSpawn, gui.DisplayOrder = true, false, 15
	local width = 24 * 2 + COLUMNS * SIZE + (COLUMNS - 1) * GAP
	local chestRows = math.ceil(Spec.CHEST_SLOTS / COLUMNS)
	local bagRows = math.ceil(Items.SLOTS / COLUMNS)
	local bagTop = 64 + chestRows * (SIZE + GAP) + 44
	local height = bagTop + bagRows * (SIZE + GAP) + 54
	panel = Instance.new("Frame")
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position, panel.Size = UDim2.fromScale(0.5, 0.5), UDim2.fromOffset(width, height)
	panel.BackgroundColor3, panel.BackgroundTransparency = BACK, 0.04
	panel.Visible = false
	corner(panel, 16)
	local stroke = Instance.new("UIStroke")
	stroke.Color, stroke.Transparency, stroke.Thickness = ACCENT, 0.45, 1.5
	stroke.Parent = panel
	local scale = Instance.new("UIScale")
	scale.Parent = panel
	panel.Parent = gui
	local modal = Instance.new("TextButton")
	modal.Size, modal.Text, modal.Modal, modal.BackgroundTransparency = UDim2.fromOffset(0, 0), "", true, 1
	modal.Parent = panel

	local title = text(panel, "СУНДУК", 22, WHITE, Enum.Font.GothamBlack)
	title.Position, title.Size = UDim2.fromOffset(24, 16), UDim2.fromOffset(200, 30)
	title.TextXAlignment = Enum.TextXAlignment.Left
	local hint = text(panel, "Щёлкни по стопке, чтобы переложить её целиком", 13, MUTED)
	hint.Position, hint.Size = UDim2.fromOffset(150, 22), UDim2.new(1, -230, 0, 20)
	hint.TextXAlignment = Enum.TextXAlignment.Left
	local shut = Instance.new("TextButton")
	shut.Position, shut.Size = UDim2.new(1, -56, 0, 14), UDim2.fromOffset(36, 36)
	shut.BackgroundColor3, shut.Text = CELL, "X"
	shut.Font, shut.TextSize, shut.TextColor3 = Enum.Font.GothamBold, 16, MUTED
	corner(shut, 10)
	shut.Activated:Connect(close)
	shut.Parent = panel

	for i = 1, Spec.CHEST_SLOTS do
		local column, row = (i - 1) % COLUMNS, (i - 1) // COLUMNS
		chestCells[i] = cell(panel, 24 + column * (SIZE + GAP), 64 + row * (SIZE + GAP), function()
			request:FireServer("take", openId, i)
		end)
	end
	local bagTitle = text(panel, "Инвентарь", 15, MUTED, Enum.Font.GothamBold)
	bagTitle.Position, bagTitle.Size = UDim2.fromOffset(24, bagTop - 32), UDim2.fromOffset(200, 22)
	bagTitle.TextXAlignment = Enum.TextXAlignment.Left
	for i = 1, Items.SLOTS do
		local column, row = (i - 1) % COLUMNS, (i - 1) // COLUMNS
		bagCells[i] = cell(panel, 24 + column * (SIZE + GAP), bagTop + row * (SIZE + GAP), function()
			request:FireServer("put", openId, i)
		end)
	end
	local footer = text(panel, "E или X — закрыть", 12, MUTED)
	footer.Position, footer.Size = UDim2.new(0, 24, 1, -34), UDim2.new(1, -48, 0, 20)

	local function fit()
		scale.Scale = math.min(1, (gui.AbsoluteSize.X - 30) / width, (gui.AbsoluteSize.Y - 30) / height)
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	gui.Parent = player:WaitForChild("PlayerGui")
	fit()
end

function ChestView.start()
	build()
	View.onChest = function(id: number)
		if not Settings.mouseFree() and os.clock() - closedAt > 0.3 then
			request:FireServer("open", id)
		end
	end
	Remotes.get("ChestUpdate").OnClientEvent:Connect(function(id: number?, list: { any }?)
		if not id then
			setOpen(nil)
			return
		end
		contents = list or {}
		if openId ~= id then
			setOpen(id)
		end
		redraw()
	end)
	Remotes.get("InventoryUpdate").OnClientEvent:Connect(function()
		if openId then
			-- Инвентарь обновляет свою копию в том же кадре; рисуем после него.
			task.defer(redraw)
		end
	end)
	UserInputService.InputBegan:Connect(function(input)
		if openId and (input.KeyCode == Enum.KeyCode.E or input.KeyCode == Enum.KeyCode.Escape) then
			close()
		end
	end)
	player.CharacterAdded:Connect(close)
end

return ChestView
