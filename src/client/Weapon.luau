-- Автомат «Ка-7» в руке: ЛКМ — очередь, ПКМ — оптика ×3.5, R — перезарядка.
-- Цель выбирает клиент по лучу из центра экрана (client/RaidView), урон и магазин —
-- сервер (server/Weapons). Отдача поворачивает штатную камеру: каждый выстрел ровно на свой
-- толчок (за несколько кадров), после очереди прицел сам возвращается почти на место.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
local FX = require(script.Parent.ActionEffects)
local RaidView = require(script.Parent.RaidView)
local Settings = require(script.Parent.Settings)
local ToolView = require(script.Parent.ToolView)

local player = Players.LocalPlayer
local rgb = Color3.fromRGB
local CYAN, AMBER, INK = rgb(110, 232, 255), rgb(255, 188, 96), rgb(14, 18, 24)
local MAGAZINE, INTERVAL, RANGE = 30, 0.1, 160
local ZOOM_FOV = 20
-- Разброс в радианах: от бедра, в оптике и добавка на бегу.
local HIP, SCOPED, MOVING = 0.022, 0.0025, 0.02
-- Отдача за выстрел, градусы: вверх от бедра и в оптике, разброс вбок. Толчок доходит до камеры
-- со скоростью KICK_RATE (1/с); через RECOVER_DELAY после последнего выстрела RECOVER_SHARE
-- набранного подъёма уходит обратно со скоростью RECOVER_RATE.
local KICK_HIP, KICK_SCOPED, KICK_SIDE = 0.28, 0.14, 0.1
local KICK_RATE = 30
local RECOVER_DELAY, RECOVER_SHARE, RECOVER_RATE = 0.12, 0.7, 7

local Weapon = {}
local context: InputContext
local fire: InputAction
local aim: InputAction
local fireRemote, reloadRemote
local gui: ScreenGui
local scope: Frame
local hud: TextLabel
local scopeInfo: TextLabel
local mag = MAGAZINE
local nextShot = 0
local zoom = 0
local baseFov = 70
-- Ещё не доведённый до камеры толчок и набранный за очередь подъём (градусы, x — вбок, y — вверх).
local kick = Vector2.zero
local climb = Vector2.zero
local lastShot = 0
local wasActive = false

local function line(parent: Instance, size: UDim2, position: UDim2, color: Color3)
	local f = Instance.new("Frame")
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Size, f.Position = size, position
	f.BackgroundColor3, f.BorderSizePixel = color, 0
	f.Parent = parent
	return f
end

local function build()
	gui = Instance.new("ScreenGui")
	gui.Name = "Weapon"
	gui.IgnoreGuiInset, gui.ResetOnSpawn, gui.DisplayOrder = true, false, 3

	-- Окуляр: круг, всё вокруг закрывает очень толстая обводка.
	scope = Instance.new("Frame")
	scope.Name = "Scope"
	scope.AnchorPoint = Vector2.new(0.5, 0.5)
	scope.Position = UDim2.fromScale(0.5, 0.5)
	scope.BackgroundColor3, scope.BackgroundTransparency = CYAN, 0.94
	scope.Visible = false
	local round = Instance.new("UICorner")
	round.CornerRadius = UDim.new(0.5, 0)
	round.Parent = scope
	local dark = Instance.new("UIStroke")
	dark.Color, dark.Thickness = INK, 3000
	dark.Parent = scope
	scope.Parent = gui
	local rim = Instance.new("Frame")
	rim.Size, rim.BackgroundTransparency = UDim2.fromScale(1, 1), 1
	local rimRound = round:Clone()
	rimRound.Parent = rim
	local rimStroke = Instance.new("UIStroke")
	rimStroke.Color, rimStroke.Thickness, rimStroke.Transparency = rgb(60, 70, 84), 7, 0
	rimStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	rimStroke.Parent = rim
	rim.Parent = scope
	-- Сетка: тонкие нити с разрывом в центре, толстые к краям, метки дальности.
	for _, side in { -1, 1 } do
		line(scope, UDim2.new(0.42, 0, 0, 1), UDim2.fromScale(0.5 + side * 0.24, 0.5), INK)
		line(scope, UDim2.new(0, 1, 0.42, 0), UDim2.fromScale(0.5, 0.5 + side * 0.24), INK)
		line(scope, UDim2.new(0.12, 0, 0, 4), UDim2.fromScale(0.5 + side * 0.44, 0.5), INK)
		line(scope, UDim2.new(0, 4, 0.12, 0), UDim2.fromScale(0.5, 0.5 + side * 0.44), INK)
	end
	for i = 1, 4 do
		line(scope, UDim2.new(0, 10 - i, 0, 1), UDim2.new(0.5, 0, 0.5, i * 18), INK)
	end
	local dot = line(scope, UDim2.fromOffset(4, 4), UDim2.fromScale(0.5, 0.5), rgb(255, 70, 60))
	local dotRound = Instance.new("UICorner")
	dotRound.CornerRadius = UDim.new(0.5, 0)
	dotRound.Parent = dot
	scopeInfo = Instance.new("TextLabel")
	scopeInfo.AnchorPoint = Vector2.new(0.5, 0)
	scopeInfo.Position, scopeInfo.Size = UDim2.fromScale(0.5, 0.8), UDim2.fromOffset(200, 20)
	scopeInfo.BackgroundTransparency = 1
	scopeInfo.Font, scopeInfo.TextSize, scopeInfo.TextColor3 = Enum.Font.GothamBold, 14, CYAN
	scopeInfo.Parent = scope

	hud = Instance.new("TextLabel")
	hud.Name = "Ammo"
	-- Над шкалой кислорода: справа внизу стоит сам автомат.
	hud.AnchorPoint = Vector2.new(0, 1)
	hud.Position, hud.Size = UDim2.new(0, 20, 1, -232), UDim2.fromOffset(150, 46)
	hud.BackgroundColor3, hud.BackgroundTransparency = INK, 0.2
	hud.Font, hud.TextSize, hud.TextColor3 = Enum.Font.GothamBold, 22, rgb(240, 244, 250)
	hud.RichText = true
	hud.Visible = false
	local hudRound = Instance.new("UICorner")
	hudRound.CornerRadius = UDim.new(0, 10)
	hudRound.Parent = hud
	hud.Parent = gui

	local function fit()
		local side = math.min(gui.AbsoluteSize.X, gui.AbsoluteSize.Y) * 0.92
		scope.Size = UDim2.fromOffset(side, side)
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	gui.Parent = player:WaitForChild("PlayerGui")
	fit()
end

local function reload()
	if mag < MAGAZINE and not player:GetAttribute("RifleReloading") then
		reloadRemote:FireServer()
	end
end

local function shoot(camera: Camera)
	local now = os.clock()
	if now < nextShot or player:GetAttribute("RifleReloading") then
		return
	end
	if mag <= 0 then
		reload()
		return
	end
	nextShot = now + INTERVAL
	mag -= 1
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local spread = (if zoom > 0.8 then SCOPED else HIP) + (if humanoid then humanoid.MoveDirection.Magnitude * MOVING * (1 - zoom) else 0)
	local eye = camera.CFrame
	local dir = (eye.LookVector + eye.RightVector * (math.random() * 2 - 1) * spread
		+ eye.UpVector * (math.random() * 2 - 1) * spread).Unit
	local target, point = RaidView.hitscan(eye.Position, dir, RANGE)
	local normal = -dir
	if not point then
		local params = RaycastParams.new()
		params.FilterDescendantsInstances = { character }
		local hit = Workspace:Raycast(eye.Position, dir * RANGE, params)
		point = if hit then hit.Position else eye.Position + dir * RANGE
		normal = if hit then hit.Normal else normal
	end
	fireRemote:FireServer(target or 0)
	ToolView.shoot()
	local up = if zoom > 0.8 then KICK_SCOPED else KICK_HIP
	local push = Vector2.new((math.random() * 2 - 1) * KICK_SIDE, up)
	kick += push
	climb += push
	lastShot = now
	-- Трассер от ствола в правом нижнем углу кадра; в оптике — из центра.
	local muzzle = if zoom > 0.8 then eye.Position + eye.LookVector * 2 - eye.UpVector * 0.4
		else eye.Position + eye.LookVector * 2.2 + eye.RightVector * 0.55 - eye.UpVector * 0.45
	FX.tracer(muzzle, point :: Vector3)
	FX.sparks(point :: Vector3, normal, if target then rgb(160, 255, 140) else AMBER, if target then 6 else 4, 1.2)
end

local function setActive(active: boolean)
	context.Enabled = active
	hud.Visible = active
	if not active then
		zoom = 0
		kick, climb = Vector2.zero, Vector2.zero
		scope.Visible = false
		ToolView.scope(false)
		Settings.setAimScale(1)
	end
end

function Weapon.update(dt: number, held: boolean, blocked: boolean)
	if not gui then
		return
	end
	local camera = Workspace.CurrentCamera
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local active = held and not blocked and camera ~= nil and humanoid ~= nil and humanoid.Health > 0
		and not Settings.mouseFree() and not Settings.building
	if active ~= wasActive then
		if not active and zoom > 0 and camera then
			camera.FieldOfView = baseFov
		end
		wasActive = active
		setActive(active)
	end
	if not active then
		return
	end
	local want = if aim:GetState() then 1 else 0
	if zoom == 0 and want == 1 then
		baseFov = camera.FieldOfView
	end
	zoom = math.clamp(zoom + (want - zoom) * math.min(1, dt * 14), 0, 1)
	if zoom < 0.01 and want == 0 then
		zoom = 0
	end
	camera.FieldOfView = baseFov + (ZOOM_FOV - baseFov) * zoom
	local scoped = zoom > 0.8
	scope.Visible = scoped
	ToolView.scope(zoom > 0.6)
	Settings.setAimScale(1 + (ZOOM_FOV / baseFov - 1) * zoom)
	local crosshair = player.PlayerGui:FindFirstChild("FirstPersonCrosshair")
	if crosshair and crosshair:IsA("ScreenGui") then
		crosshair.Enabled = not scoped
	end

	if fire:GetState() then
		shoot(camera)
	end
	-- Толчок доводим за несколько кадров; после очереди большая часть подъёма уходит обратно.
	local step = kick * math.min(1, dt * KICK_RATE)
	kick -= step
	if os.clock() - lastShot > RECOVER_DELAY and climb.Magnitude > 0.001 then
		local back = climb * math.min(1, dt * RECOVER_RATE)
		climb -= back
		step -= back * RECOVER_SHARE
	end
	if step.Magnitude > 1e-4 then
		camera.CFrame *= CFrame.Angles(math.rad(step.Y), math.rad(step.X), 0)
	end

	local reloading = player:GetAttribute("RifleReloading")
	local text = if reloading then "Перезарядка…" else string.format("%d <font size=\"14\" color=\"#9aa4b2\">/ %d</font>", mag, MAGAZINE)
	hud.Text = text
	hud.TextColor3 = if reloading then AMBER elseif mag <= 5 then rgb(255, 110, 96) else rgb(240, 244, 250)
	scopeInfo.Text = if reloading then "ПЕРЕЗАРЯДКА" else string.format("×3.5   ·   %d / %d", mag, MAGAZINE)
end

function Weapon.start()
	build()
	fireRemote = Remotes.get("RifleFire")
	reloadRemote = Remotes.get("RifleReload")
	context = ReplicatedStorage:WaitForChild("Inputs"):WaitForChild("Weapon") :: InputContext
	fire = context:WaitForChild("Fire") :: InputAction
	aim = context:WaitForChild("Aim") :: InputAction
	local reloadAction = context:WaitForChild("Reload") :: InputAction
	reloadAction.Pressed:Connect(function()
		if context.Enabled then
			reload()
		end
	end)
	-- Сервер — источник правды: после перезарядки и при расхождении берём его магазин.
	local function sync()
		mag = player:GetAttribute("RifleMag") or MAGAZINE
	end
	player:GetAttributeChangedSignal("RifleMag"):Connect(function()
		local server = player:GetAttribute("RifleMag") or MAGAZINE
		if server > mag or math.abs(server - mag) > 3 then
			sync()
		end
	end)
	sync()
	setActive(false)
end

return Weapon
