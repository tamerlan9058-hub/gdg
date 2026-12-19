-- Команда (T): позвать игрока, принять или отклонить приглашение, выйти. Решает сервер
-- (server/Squads), состав — атрибут Squad у игроков. Союзникам рисуем метки на экране: имя и
-- расстояние, у края экрана, если он за спиной. Место союзника — там, куда его поставил
-- CharacterSync в этом кадре.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Remotes = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Remotes"))
local CharacterSync = require(script.Parent.CharacterSync)
local Settings = require(script.Parent.Settings)

local player = Players.LocalPlayer
local rgb = Color3.fromRGB

local TEAM = rgb(120, 255, 170)
local PANEL = rgb(24, 26, 32)
local ACCENT = rgb(188, 63, 63)
-- Поля экрана для меток у края: внизу — панель полёта.
local EDGE_TOP, EDGE_BOTTOM, EDGE_SIDE = 60, 180, 60

local squadRequest = Remotes.get("SquadRequest")
local squadEvent = Remotes.get("SquadEvent")

local Squad = {}
-- Панель или приглашение на экране: мышь свободна, камера и корабль её не трогают.
Squad.open = false

local gui: ScreenGui
local panel: Frame
local list: ScrollingFrame
local leaveButton: TextButton
local invite: Frame
local inviteText: TextLabel
local modal: TextButton
local markers: { [Player]: Frame } = {}
local inviter: Player? = nil

local function squadOf(p: Player): string?
	local squad = p:GetAttribute("Squad")
	return if typeof(squad) == "string" then squad else nil
end

local function allies(other: Player): boolean
	local mine = squadOf(player)
	return mine ~= nil and other ~= player and squadOf(other) == mine
end

local function button(parent: Instance, text: string, color: Color3, size: UDim2, position: UDim2): TextButton
	local b = Instance.new("TextButton")
	b.Size = size
	b.Position = position
	b.BackgroundColor3 = color
	b.TextColor3 = Color3.new(1, 1, 1)
	b.Font = Enum.Font.GothamBold
	b.TextSize = 16
	b.Text = text
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 6)
	corner.Parent = b
	b.Parent = parent
	return b
end

local function updateMouse()
	Squad.open = panel.Visible or invite.Visible
	Settings.squadOpen = Squad.open
	modal.Visible = Squad.open
	UserInputService.MouseIconEnabled = Settings.mouseFree()
	if not Settings.mouseFree() then
		UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
	end
end

-- Список игроков в панели: свои — с пометкой, остальных можно позвать.
local function refresh()
	for _, child in list:GetChildren() do
		if child:IsA("Frame") then
			child:Destroy()
		end
	end
	local others = Players:GetPlayers()
	local row = 0
	for _, other in others do
		if other == player then
			continue
		end
		local line = Instance.new("Frame")
		line.Size = UDim2.new(1, -8, 0, 38)
		line.Position = UDim2.fromOffset(4, row * 42)
		line.BackgroundTransparency = 1
		line.Parent = list
		local name = Instance.new("TextLabel")
		name.Size = UDim2.new(1, -140, 1, 0)
		name.BackgroundTransparency = 1
		name.TextColor3 = if allies(other) then TEAM else rgb(236, 240, 245)
		name.Font = Enum.Font.GothamMedium
		name.TextSize = 17
		name.TextXAlignment = Enum.TextXAlignment.Left
		name.Text = other.DisplayName
		name.Parent = line
		if allies(other) then
			local tag = Instance.new("TextLabel")
			tag.Size = UDim2.fromOffset(130, 38)
			tag.Position = UDim2.new(1, -130, 0, 0)
			tag.BackgroundTransparency = 1
			tag.TextColor3 = TEAM
			tag.Font = Enum.Font.Gotham
			tag.TextSize = 15
			tag.Text = "в команде"
			tag.Parent = line
		else
			local b = button(line, "Пригласить", ACCENT, UDim2.fromOffset(130, 34), UDim2.new(1, -130, 0, 2))
			b.Activated:Connect(function()
				squadRequest:FireServer("invite", other)
				b.Text = "Отправлено"
				b.AutoButtonColor = false
				b.BackgroundColor3 = rgb(70, 72, 78)
			end)
		end
		row += 1
	end
	list.CanvasSize = UDim2.fromOffset(0, row * 42)
	leaveButton.Visible = squadOf(player) ~= nil
	if row == 0 then
		local line = Instance.new("Frame")
		line.Size = UDim2.new(1, -8, 0, 38)
		line.BackgroundTransparency = 1
		line.Parent = list
		local empty = Instance.new("TextLabel")
		empty.Size = UDim2.fromScale(1, 1)
		empty.BackgroundTransparency = 1
		empty.TextColor3 = rgb(160, 166, 176)
		empty.Font = Enum.Font.Gotham
		empty.TextSize = 16
		empty.Text = "На сервере больше никого нет"
		empty.Parent = line
	end
end

local function build()
	gui = Instance.new("ScreenGui")
	gui.Name = "Squad"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 15

	panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromOffset(420, 360)
	panel.BackgroundColor3 = PANEL
	panel.BackgroundTransparency = 0.08
	panel.Visible = false
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 10)
	corner.Parent = panel
	panel.Parent = gui
	local title = Instance.new("TextLabel")
	title.Position = UDim2.fromOffset(20, 12)
	title.Size = UDim2.fromOffset(380, 32)
	title.BackgroundTransparency = 1
	title.TextColor3 = rgb(255, 196, 150)
	title.Font = Enum.Font.GothamBold
	title.TextSize = 20
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.Text = "Команда"
	title.Parent = panel
	list = Instance.new("ScrollingFrame")
	list.Position = UDim2.fromOffset(16, 52)
	list.Size = UDim2.fromOffset(388, 240)
	list.BackgroundTransparency = 1
	list.BorderSizePixel = 0
	list.ScrollBarThickness = 4
	list.Parent = panel
	leaveButton = button(panel, "Покинуть команду", rgb(70, 72, 78), UDim2.fromOffset(180, 34), UDim2.fromOffset(20, 306))
	leaveButton.Activated:Connect(function()
		squadRequest:FireServer("leave")
	end)
	local hint = Instance.new("TextLabel")
	hint.Position = UDim2.fromOffset(220, 306)
	hint.Size = UDim2.fromOffset(180, 34)
	hint.BackgroundTransparency = 1
	hint.TextColor3 = rgb(160, 166, 176)
	hint.Font = Enum.Font.Gotham
	hint.TextSize = 14
	hint.TextXAlignment = Enum.TextXAlignment.Right
	hint.Text = "T — закрыть"
	hint.Parent = panel

	invite = Instance.new("Frame")
	invite.Name = "Invite"
	invite.AnchorPoint = Vector2.new(0.5, 0)
	invite.Position = UDim2.new(0.5, 0, 0, 90)
	invite.Size = UDim2.fromOffset(420, 110)
	invite.BackgroundColor3 = PANEL
	invite.BackgroundTransparency = 0.08
	invite.Visible = false
	local inviteCorner = Instance.new("UICorner")
	inviteCorner.CornerRadius = UDim.new(0, 10)
	inviteCorner.Parent = invite
	invite.Parent = gui
	inviteText = Instance.new("TextLabel")
	inviteText.Position = UDim2.fromOffset(16, 10)
	inviteText.Size = UDim2.fromOffset(388, 40)
	inviteText.BackgroundTransparency = 1
	inviteText.TextColor3 = rgb(236, 240, 245)
	inviteText.Font = Enum.Font.GothamMedium
	inviteText.TextSize = 18
	inviteText.TextWrapped = true
	inviteText.Parent = invite
	local accept = button(invite, "Принять", rgb(60, 150, 90), UDim2.fromOffset(180, 38), UDim2.fromOffset(20, 60))
	local decline = button(invite, "Отклонить", rgb(70, 72, 78), UDim2.fromOffset(180, 38), UDim2.fromOffset(220, 60))
	accept.Name, decline.Name = "Accept", "Decline"
	accept.Activated:Connect(function()
		if inviter then
			squadRequest:FireServer("accept", inviter)
		end
		inviter = nil
		invite.Visible = false
		updateMouse()
	end)
	decline.Activated:Connect(function()
		if inviter then
			squadRequest:FireServer("decline", inviter)
		end
		inviter = nil
		invite.Visible = false
		updateMouse()
	end)

	-- Невидимая модальная кнопка освобождает мышь, пока открыта панель или приглашение.
	modal = Instance.new("TextButton")
	modal.Size = UDim2.fromOffset(0, 0)
	modal.BackgroundTransparency = 1
	modal.Text = ""
	modal.Modal = true
	modal.Visible = false
	modal.Parent = gui

	gui.Parent = player:WaitForChild("PlayerGui")
end

local function marker(other: Player): Frame
	local frame = markers[other]
	if frame then
		return frame
	end
	frame = Instance.new("Frame")
	frame.AnchorPoint = Vector2.new(0.5, 1)
	frame.Size = UDim2.fromOffset(160, 40)
	frame.BackgroundTransparency = 1
	local dot = Instance.new("Frame")
	dot.Name = "Dot"
	dot.AnchorPoint = Vector2.new(0.5, 1)
	dot.Position = UDim2.fromScale(0.5, 1)
	dot.Size = UDim2.fromOffset(12, 12)
	dot.BackgroundColor3 = TEAM
	local dotCorner = Instance.new("UICorner")
	dotCorner.CornerRadius = UDim.new(1, 0)
	dotCorner.Parent = dot
	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.new(0, 0, 0)
	stroke.Thickness = 1.5
	stroke.Parent = dot
	dot.Parent = frame
	local label = Instance.new("TextLabel")
	label.Name = "Label"
	label.Size = UDim2.new(1, 0, 0, 24)
	label.BackgroundTransparency = 1
	label.TextColor3 = TEAM
	label.TextStrokeTransparency = 0.35
	label.Font = Enum.Font.GothamBold
	label.TextSize = 15
	label.Parent = frame
	frame.Parent = gui
	markers[other] = frame
	return frame
end

local function distanceText(studs: number): string
	return if studs < 1000 then string.format("%d м", math.floor(studs)) else string.format("%.1f км", studs / 1000)
end

-- Метки союзников: каждый кадр после того, как CharacterSync поставил чужих.
local function drawMarkers()
	local camera = Workspace.CurrentCamera
	local view = camera.ViewportSize
	for other, frame in markers do
		if not allies(other) or not CharacterSync.placed[other] then
			frame.Visible = false
		end
	end
	for other, position in CharacterSync.placed do
		if not allies(other) then
			continue
		end
		local target = position + Vector3.new(0, 3.5, 0)
		local point, onScreen = camera:WorldToViewportPoint(target)
		local screen = Vector2.new(point.X, point.Y)
		if not onScreen then
			local direction = camera.CFrame:VectorToObjectSpace(target - camera.CFrame.Position)
			local flat = Vector2.new(direction.X, -direction.Y)
			if flat.Magnitude < 1e-3 then
				flat = Vector2.new(0, 1)
			end
			local center = Vector2.new(view.X / 2, (EDGE_TOP + view.Y - EDGE_BOTTOM) / 2)
			local half = Vector2.new(view.X / 2 - EDGE_SIDE, (view.Y - EDGE_BOTTOM - EDGE_TOP) / 2)
			local scale = math.min(half.X / math.max(math.abs(flat.X), 1e-3), half.Y / math.max(math.abs(flat.Y), 1e-3))
			screen = center + flat * scale
		end
		local frame = marker(other)
		frame.Position = UDim2.fromOffset(screen.X, screen.Y)
		local label = frame:FindFirstChild("Label") :: TextLabel
		label.Text = string.format("%s · %s", other.DisplayName, distanceText((target - camera.CFrame.Position).Magnitude))
		frame.Visible = true
	end
end

function Squad.start()
	build()
	local action = ReplicatedStorage:WaitForChild("Inputs"):WaitForChild("Settings"):WaitForChild("Team") :: InputAction
	action.Pressed:Connect(function()
		if Settings.menuOpen or Settings.open or Settings.lesson then return end
		panel.Visible = not panel.Visible
		if panel.Visible then
			refresh()
		end
		updateMouse()
	end)
	squadEvent.OnClientEvent:Connect(function(kind: string, from: Player)
		if kind == "invited" and typeof(from) == "Instance" and from:IsA("Player") then
			inviter = from
			inviteText.Text = string.format("%s зовёт тебя в команду", from.DisplayName)
			if not Settings.lesson then
				invite.Visible = true
				updateMouse()
			end
		end
	end)
	Settings.lessonChanged.Event:Connect(function()
		if not Settings.lesson and inviter and inviter.Parent == Players then
			invite.Visible = true
			updateMouse()
		end
	end)
	-- Состав поменялся — список в открытой панели тоже.
	local function watch(p: Player)
		p:GetAttributeChangedSignal("Squad"):Connect(function()
			if panel.Visible then
				refresh()
			end
		end)
	end
	for _, p in Players:GetPlayers() do
		watch(p)
	end
	Players.PlayerAdded:Connect(function(p)
		watch(p)
		if panel.Visible then
			refresh()
		end
	end)
	Players.PlayerRemoving:Connect(function(p)
		if markers[p] then
			markers[p]:Destroy()
			markers[p] = nil
		end
		if inviter == p then
			inviter = nil
			invite.Visible = false
			updateMouse()
		end
		if panel.Visible then
			task.defer(refresh)
		end
	end)
	RunService:BindToRenderStep("SquadMarkers", Enum.RenderPriority.Camera.Value + 2, drawMarkers)
end

return Squad
