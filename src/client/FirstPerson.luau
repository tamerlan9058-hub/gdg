--!optimize 2
-- Строгое управление от первого лица (без 3-го лица): блокировка камеры LockFirstPerson,
-- спринт на LeftShift, плавный FOV, мягкое покачивание шага и аккуратный центр-прицел.
-- Корректно уступает управление при переключении на вид с орбиты (M) и возвращает 1-е лицо обратно.

local Settings = require(script.Parent.Settings)
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local WALK_SPEED = 16
local SPRINT_SPEED = 26
local BASE_FOV = 76
local SPRINT_FOV = 82
local ORBIT_FOV = 70

local FirstPerson = {}

local player = Players.LocalPlayer
local orbiting = false
local sprinting = false
local bobPhase = 0
local currentFov = BASE_FOV
local crosshairGui: ScreenGui? = nil

local function enforceFirstPerson()
	if orbiting then
		return
	end
	if player.CameraMode ~= Enum.CameraMode.LockFirstPerson then
		player.CameraMode = Enum.CameraMode.LockFirstPerson
	end
	if player.CameraMinZoomDistance ~= 0.5 then
		player.CameraMinZoomDistance = 0.5
	end
	if player.CameraMaxZoomDistance ~= 0.5 then
		player.CameraMaxZoomDistance = 0.5
	end
end

local function buildCrosshair(): ScreenGui
	local gui = Instance.new("ScreenGui")
	gui.Name = "FirstPersonCrosshair"
	gui.IgnoreGuiInset = true
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 5

	local root = Instance.new("Frame")
	root.Name = "Reticle"
	root.AnchorPoint = Vector2.new(0.5, 0.5)
	root.Position = UDim2.fromScale(0.5, 0.5)
	root.Size = UDim2.fromOffset(22, 22)
	root.BackgroundTransparency = 1
	root.Parent = gui

	local function makeBar(name: string, x: number, y: number, w: number, h: number)
		local f = Instance.new("Frame")
		f.Name = name
		f.AnchorPoint = Vector2.new(0.5, 0.5)
		f.Position = UDim2.new(0.5, x, 0.5, y)
		f.Size = UDim2.fromOffset(w, h)
		f.BackgroundColor3 = Color3.fromRGB(255, 248, 240)
		f.BackgroundTransparency = 0.25
		f.BorderSizePixel = 0
		local stroke = Instance.new("UIStroke")
		stroke.Color = Color3.fromRGB(20, 12, 10)
		stroke.Transparency = 0.45
		stroke.Thickness = 1
		stroke.Parent = f
		f.Parent = root
	end

	-- Центральная точка + 4 коротких штриха
	makeBar("Dot", 0, 0, 2, 2)
	makeBar("Top", 0, -7, 2, 5)
	makeBar("Bottom", 0, 7, 2, 5)
	makeBar("Left", -7, 0, 5, 2)
	makeBar("Right", 7, 0, 5, 2)

	gui.Parent = player:WaitForChild("PlayerGui")
	return gui
end

local function setupCharacter(character: Model)
	local humanoid = character:WaitForChild("Humanoid", 5) :: Humanoid?
	if humanoid then
		humanoid.WalkSpeed = if sprinting then SPRINT_SPEED else WALK_SPEED
		humanoid.CameraOffset = Vector3.zero
		if not orbiting then
			local camera = Workspace.CurrentCamera
			if camera then
				camera.CameraType = Enum.CameraType.Custom
				camera.CameraSubject = humanoid
			end
		end
	end
	enforceFirstPerson()
end

function FirstPerson.setOrbiting(active: boolean)
	orbiting = active
	local camera = Workspace.CurrentCamera
	if active then
		sprinting = false
		UserInputService.MouseIconEnabled = true
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default
		if crosshairGui then
			crosshairGui.Enabled = false
		end
		if camera then
			camera.FieldOfView = ORBIT_FOV
		end
		local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
		if humanoid then
			humanoid.CameraOffset = Vector3.zero
		end
	else
		enforceFirstPerson()
		UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
		UserInputService.MouseIconEnabled = Settings.mouseFree()
		if crosshairGui then
			crosshairGui.Enabled = true
		end
		if camera then
			camera.CameraType = Enum.CameraType.Custom
			local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
			if humanoid then
				camera.CameraSubject = humanoid
			end
		end
	end
end

function FirstPerson.start()
	enforceFirstPerson()
	UserInputService.MouseIconEnabled = false
	crosshairGui = buildCrosshair()

	player:GetPropertyChangedSignal("CameraMode"):Connect(enforceFirstPerson)
	player:GetPropertyChangedSignal("CameraMaxZoomDistance"):Connect(enforceFirstPerson)

	if player.Character then
		task.spawn(setupCharacter, player.Character)
	end
	player.CharacterAdded:Connect(setupCharacter)

	UserInputService.InputBegan:Connect(function(input, processed)
		if processed or Settings.menuOpen or Settings.tutorialOpen or orbiting then
			return
		end
		if input.KeyCode == Enum.KeyCode.LeftShift or input.KeyCode == Enum.KeyCode.RightShift then
			sprinting = true
		end
	end)

	UserInputService.InputEnded:Connect(function(input)
		if input.KeyCode == Enum.KeyCode.LeftShift or input.KeyCode == Enum.KeyCode.RightShift then
			sprinting = false
		end
	end)

	RunService:BindToRenderStep("FirstPersonControl", Enum.RenderPriority.Camera.Value - 1, function(dt: number)
		if orbiting then
			return
		end
		enforceFirstPerson()

		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
		local camera = Workspace.CurrentCamera
		if not humanoid or not root or not camera then
			return
		end

		local stopped = Settings.menuOpen or Settings.tutorialOpen
			or (Settings.lesson ~= nil and Settings.buildMenuOpen)
		if stopped then
			sprinting = false
			humanoid:Move(Vector3.zero)
			humanoid.Jump = false
		end
		local vel = root.AssemblyLinearVelocity
		local horizSpeed = math.sqrt(vel.X * vel.X + vel.Z * vel.Z)
		local moving = humanoid.MoveDirection.Magnitude > 0.1
		local grounded = humanoid.FloorMaterial ~= Enum.Material.Air

		local wantSprint = sprinting and moving
		local targetSpeed = if stopped then 0 elseif wantSprint then SPRINT_SPEED else WALK_SPEED
		if humanoid.WalkSpeed ~= targetSpeed then
			humanoid.WalkSpeed = targetSpeed
		end

		local targetFov = if wantSprint and horizSpeed > 18 then SPRINT_FOV else BASE_FOV
		local alpha = 1 - math.exp(-dt * 10)
		currentFov += (targetFov - currentFov) * alpha
		camera.FieldOfView = currentFov

		-- Лёгкое естественное покачивание при ходьбе/беге по грунту.
		local targetOffset = Vector3.zero
		if grounded and moving and horizSpeed > 1.5 then
			local freq = if wantSprint then 12.5 else 8.8
			local ampY = if wantSprint then 0.14 else 0.08
			local ampX = if wantSprint then 0.07 else 0.04
			bobPhase += dt * freq
			targetOffset = Vector3.new(math.cos(bobPhase * 0.5) * ampX, math.abs(math.sin(bobPhase)) * ampY - ampY * 0.5, 0)
		else
			bobPhase = 0
		end
		humanoid.CameraOffset = humanoid.CameraOffset:Lerp(targetOffset, 1 - math.exp(-dt * 14))
	end)
end

return FirstPerson
