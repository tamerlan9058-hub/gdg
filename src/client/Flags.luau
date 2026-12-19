-- На сервере живут координаты оснований мачт. Каждый видит все ближайшие флаги
-- в своей рамке, а подсказку о снятии — только у своего.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Planet = require(Shared:WaitForChild("PlanetSpec"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Spec = require(Shared:WaitForChild("TerritorySpec"))
local FloatingOrigin = require(script.Parent.FloatingOrigin)
local Inventory = require(script.Parent.Inventory)
local MiningClient = require(script.Parent.MiningClient)
local Settings = require(script.Parent.Settings)

local player = Players.LocalPlayer
local request = Remotes.get("FlagRequest")
local inputs = ReplicatedStorage:WaitForChild("Inputs")
local pickup = inputs:WaitForChild("FlagPickup") :: InputContext
local DRAW_RANGE = 8000
local rgb = Color3.fromRGB
local TEAM = rgb(120, 255, 170)
local IVORY = rgb(255, 242, 227)

local Flags = {}
local flags: { [number]: Spec.Flag } = {}
local models: { [number]: Model } = {}
local placedIn: FloatingOrigin.Frame? = nil
local changed = false
local onFoot = false
local holding: Model? = nil
local started = 0
local message, showUntil = "", 0

-- Метка базы: свой флаг, а без него — ближайший флаг команды. Видна издалека, сквозь
-- рельеф и с корабля; у края экрана показывает, куда поворачивать.
local BASE_SHOW = 120
local beacon: ScreenGui
local beaconIcon: Frame
local beaconCloth: Frame
local beaconText: TextLabel

local gui: ScreenGui
local territory: TextLabel
local hint: TextLabel
local progress: Frame

-- У одиночек полотнище как на плитке предмета. Squad — UserId основателя
-- строкой: у всей команды получается один цвет на всех клиентах.
local function colorOf(flag: Spec.Flag): Color3
	local squad = flag.squad and tonumber(flag.squad)
	return if squad then Color3.fromHSV((squad * 0.618034) % 1, 0.8, 0.82) else rgb(191, 48, 49)
end

local function makeModel(flag: Spec.Flag): Model
	local model = Instance.new("Model")
	model.Name = "Flag_" .. flag.owner
	local color = colorOf(flag)
	local function part(name: string, size: Vector3, cf: CFrame, tint: Color3, material: Enum.Material)
		local p = Instance.new("Part")
		p.Name, p.Size, p.CFrame = name, size, cf
		p.Color, p.Material = tint, material
		p.Anchored = true
		p.CanCollide, p.CanTouch, p.CanQuery = false, false, false
		p.Parent = model
	end
	local metal = Enum.Material.Metal
	part("Foot", Vector3.new(0.66, 0.58, 0.66), CFrame.new(0, 0.06, 0), rgb(61, 65, 73), metal)
	part("Pole", Vector3.new(0.14, 7, 0.14), CFrame.new(0, 3.5, 0), rgb(214, 219, 222), metal)
	part("Cap", Vector3.new(0.23, 0.26, 0.23), CFrame.new(0, 7, 0), IVORY, Enum.Material.Neon)
	part("Sleeve", Vector3.new(0.26, 1.8, 0.08), CFrame.new(0.2, 5.8, 0), rgb(177, 171, 161), Enum.Material.Neon)
	-- Складка видна и с ребра. Приглушённый неон сохраняет цвет в тени и ночью.
	local edge = Vector3.new(0.33, 5.8, 0)
	for i, angle in { 12, -22, 16 } do
		local fold = CFrame.new(edge) * CFrame.Angles(0, math.rad(angle), 0)
		local tint = if i == 2 then color:Lerp(Color3.new(), 0.2) else color
		part("Cloth", Vector3.new(1, 1.8, 0.05), fold * CFrame.new(0.5, 0, 0), tint, Enum.Material.Neon)
		edge += fold.RightVector
	end
	model.WorldPivot = CFrame.identity
	return model
end

local FX = require(script.Parent.ActionEffects)
local ToolView = require(script.Parent.ToolView)
local placingUntil = 0

local function sync(list: { Spec.Flag })
	local fresh = {}
	for _, flag in list do
		fresh[flag.owner] = flag
	end
	for owner, model in models do
		if not fresh[owner] or fresh[owner].squad ~= flags[owner].squad then
			model:Destroy()
			models[owner] = nil
		end
	end
	flags, changed = fresh, true
end

local function draw(frame: FloatingOrigin.Frame?)
	-- На станции рамка меняется каждый кадр, но до всех флагов не меньше 30 км.
	if frame == placedIn and not changed then
		return
	end
	placedIn, changed = frame, false
	for owner, flag in flags do
		local position = frame and frame:toLocal(flag.x, flag.y, flag.z)
		local model = models[owner]
		if not frame or not position or position.Magnitude > DRAW_RANGE then
			if model then
				model:Destroy()
				models[owner] = nil
			end
			continue
		end
		local up = Vector3.new(flag.x - Planet.centerX, flag.y - Planet.centerY, flag.z - Planet.centerZ).Unit
		local right = (if math.abs(up.Y) < 0.99 then Vector3.yAxis else Vector3.xAxis):Cross(up).Unit
		model = model or makeModel(flag)
		model:PivotTo(CFrame.new(position) * frame:rotation() * CFrame.fromMatrix(Vector3.zero, right, up))
		model.Parent = Workspace
		models[owner] = model
		if owner == player.UserId and os.clock()<placingUntil then
			placingUntil = 0
			FX.assemble(model)
		end
	end
end

local function buildBeacon()
	beacon = Instance.new("ScreenGui")
	beacon.Name = "BaseMarker"
	beacon.ResetOnSpawn, beacon.IgnoreGuiInset, beacon.DisplayOrder = false, true, 5
	-- Значок — маленький флажок: древко и полотнище цвета флага на тёмной подложке.
	beaconIcon = Instance.new("Frame")
	beaconIcon.AnchorPoint = Vector2.new(0.5, 0.5)
	beaconIcon.Size = UDim2.fromOffset(26, 26)
	beaconIcon.BackgroundColor3, beaconIcon.BackgroundTransparency = rgb(22, 18, 19), 0.2
	beaconIcon.Visible = false
	local round = Instance.new("UICorner")
	round.CornerRadius = UDim.new(1, 0)
	round.Parent = beaconIcon
	local ring = Instance.new("UIStroke")
	ring.Color, ring.Thickness = IVORY, 1.5
	ring.Parent = beaconIcon
	local pole = Instance.new("Frame")
	pole.BorderSizePixel, pole.BackgroundColor3 = 0, IVORY
	pole.Position, pole.Size = UDim2.fromOffset(9, 5), UDim2.fromOffset(2, 16)
	pole.Parent = beaconIcon
	beaconCloth = Instance.new("Frame")
	beaconCloth.BorderSizePixel = 0
	beaconCloth.Position, beaconCloth.Size = UDim2.fromOffset(11, 5), UDim2.fromOffset(8, 6)
	beaconCloth.Parent = beaconIcon
	beaconIcon.Parent = beacon
	beaconText = Instance.new("TextLabel")
	beaconText.AnchorPoint = Vector2.new(0.5, 0)
	beaconText.Size = UDim2.fromOffset(220, 20)
	beaconText.BackgroundTransparency = 1
	beaconText.Font, beaconText.TextSize, beaconText.TextColor3 = Enum.Font.GothamBold, 14, IVORY
	beaconText.TextStrokeTransparency = 0.35
	beaconText.Visible = false
	beaconText.Parent = beacon
	beacon.Parent = player:WaitForChild("PlayerGui")
end

-- Своя база или ближайшая база команды.
local function home(x: number, y: number, z: number): Spec.Flag?
	local best, distance = flags[player.UserId], math.huge
	if best then
		return best
	end
	for _, flag in flags do
		local d = Spec.distanceSquared(flag, x, y, z)
		if d < distance and Spec.friendly(flag, player) then
			best, distance = flag, d
		end
	end
	return best
end

local function drawBeacon(frame: FloatingOrigin.Frame, hidden: boolean)
	local camera = Workspace.CurrentCamera
	local x, y, z = frame:toReal(camera.CFrame.Position)
	local flag = not hidden and home(x, y, z)
	local far = flag and Spec.distanceSquared(flag, x, y, z) > BASE_SHOW ^ 2
	beaconIcon.Visible, beaconText.Visible = far == true, far == true
	if not flag or not far then
		return
	end
	-- Над мачтой, чтобы метка не пряталась в грунт.
	local up = Vector3.new(flag.x - Planet.centerX, flag.y - Planet.centerY, flag.z - Planet.centerZ).Unit * 9
	local target = frame:toLocal(flag.x + up.X, flag.y + up.Y, flag.z + up.Z)
	local view = camera.ViewportSize
	local point, onScreen = camera:WorldToViewportPoint(target)
	local screen = Vector2.new(point.X, point.Y)
	if not onScreen then
		-- За краем или за спиной: прижать к краю в сторону базы, выше хотбара и панели полёта.
		local direction = camera.CFrame:VectorToObjectSpace(target - camera.CFrame.Position)
		local flat = Vector2.new(direction.X, -direction.Y)
		if flat.Magnitude < 1e-3 then
			flat = Vector2.new(0, 1)
		end
		local top, bottom, side = 60, 190, 60
		local center = Vector2.new(view.X / 2, (top + view.Y - bottom) / 2)
		local half = Vector2.new(view.X / 2 - side, (view.Y - bottom - top) / 2)
		local scale = math.min(half.X / math.max(math.abs(flat.X), 1e-3), half.Y / math.max(math.abs(flat.Y), 1e-3))
		screen = center + flat * scale
	end
	local distance = (target - camera.CFrame.Position).Magnitude
	local owner = if flag.owner == player.UserId then nil else Players:GetPlayerByUserId(flag.owner)
	beaconCloth.BackgroundColor3 = colorOf(flag)
	beaconIcon.Position = UDim2.fromOffset(screen.X, screen.Y)
	beaconText.Position = UDim2.fromOffset(screen.X, screen.Y + 17)
	beaconText.Text = string.format("%s · %s", if owner then "База " .. owner.DisplayName else "База",
		if distance < 1000 then string.format("%d м", math.floor(distance)) else string.format("%.1f км", distance / 1000))
end

local function buildHud()
	gui = Instance.new("ScreenGui")
	gui.Name = "Territory"
	gui.IgnoreGuiInset = true
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 6
	local function label(name: string, position: UDim2, width: number): TextLabel
		local l = Instance.new("TextLabel")
		l.Name = name
		l.AnchorPoint = Vector2.new(0.5, 0.5)
		l.Position, l.Size = position, UDim2.fromOffset(width, 34)
		l.BackgroundColor3, l.BackgroundTransparency = rgb(22, 18, 19), 0.21
		l.Font, l.TextSize = Enum.Font.GothamMedium, 15
		l.Visible = false
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 8)
		corner.Parent = l
		l.Parent = gui
		return l
	end
	-- Справа внизу теперь рука с инструментом.
	territory = label("Inside", UDim2.fromOffset(16,66), 240)
	territory.AnchorPoint = Vector2.zero
	territory.Text, territory.TextColor3 = "Твоя база  ·  строй по чертежу", TEAM
	hint = label("Hint", UDim2.new(0.5, 0, 0.5, -56), 300)
	progress = Instance.new("Frame")
	progress.Name = "Progress"
	progress.Position = UDim2.new(0, 8, 1, -4)
	progress.BackgroundColor3 = TEAM
	progress.BorderSizePixel = 0
	progress.Visible = false
	progress.Parent = hint
	gui.Parent = player:WaitForChild("PlayerGui")
end

local function warnPlayer(text: string)
	message, showUntil = text, os.clock() + 2.5
end

local function canInteract(): boolean
	return onFoot and (not Settings.lesson or Settings.lesson == "Flag")
		and not Settings.building and not Settings.mouseFree() and not UserInputService:GetFocusedTextBox()
end

-- Стройка пользуется тем же снимком участков, что и подсказка у флага.
function Flags.all(): { [number]: Spec.Flag }
	return flags
end

local function endPickup(action: string)
	if holding then
		request:FireServer(holding, action)
		holding = nil
	end
end

function Flags.start(ground: Folder)
	buildHud()
	buildBeacon()
	Remotes.get("FlagsUpdate").OnClientEvent:Connect(sync)
	Remotes.get("FlagError").OnClientEvent:Connect(warnPlayer)
	local use = inputs:WaitForChild("Inventory"):WaitForChild("Use") :: InputAction
	use.Pressed:Connect(function()
		local character = player.Character
		local camera = Workspace.CurrentCamera
		if not character or not camera or not canInteract() or Inventory.selectedId() ~= "Flag" then
			return
		end
		-- Берём первое попадание, чтобы не ставить флаг сквозь корабль или камень.
		local params = RaycastParams.new()
		params.ExcludeInstances = { character }
		local hit = Workspace:Raycast(camera.CFrame.Position, camera.CFrame.LookVector * Spec.PLACE_RANGE, params)
		if not hit or (hit.Instance.Parent ~= ground and hit.Instance.Name ~= "PlanetSpawn") then
			warnPlayer("Наведи прицел на землю рядом")
			return
		end
		showUntil = 0
		placingUntil = os.clock()+3
		ToolView.place()
		request:FireServer(character, "place", Inventory.selectedSlot(), FloatingOrigin.current:toReal(hit.Position))
	end)
	local take = pickup:WaitForChild("PickUp") :: InputAction
	take.Pressed:Connect(function()
		if pickup.Enabled and canInteract() and player.Character then
			holding, started, showUntil = player.Character, os.clock(), 0
			request:FireServer(holding, "begin")
		end
	end)
	take.Released:Connect(function()
		endPickup("cancel")
	end)
end

function Flags.update(inStation: boolean, piloting: boolean, orbiting: boolean)
	local frame = FloatingOrigin.current
	draw(if inStation or orbiting then nil else frame)
	drawBeacon(frame, inStation)
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	onFoot = not inStation and not piloting and not orbiting and root ~= nil and humanoid ~= nil and humanoid.Health > 0
	gui.Enabled = canInteract()
	if not gui.Enabled or not root then
		pickup.Enabled = false
		endPickup("cancel")
		return
	end
	local x, y, z = frame:toReal(root.Position)
	territory.Visible = not flags[player.UserId] and Spec.contains(flags, player, x, y, z)
	local mine = flags[player.UserId]
	pickup.Enabled = not Settings.lesson and mine ~= nil and Spec.distanceSquared(mine, x, y, z) <= Spec.PICKUP_RANGE ^ 2
		and not MiningClient.aimingWithDrill()
	local now = os.clock()
	if holding then
		if not pickup.Enabled or holding ~= character then
			endPickup("cancel")
		elseif now - started >= Spec.HOLD_SECONDS then
			endPickup("pickup")
		end
	end
	progress.Visible = holding ~= nil
	if holding then
		progress.Size = UDim2.fromOffset((hint.AbsoluteSize.X - 16) * (now - started) / Spec.HOLD_SECONDS, 3)
	end
	local warning = now < showUntil
	hint.Visible = warning or pickup.Enabled or Inventory.selectedId() == "Flag"
	if hint.Visible then
		hint.TextColor3 = if warning then rgb(255, 166, 127) else IVORY
		hint.Text = if warning then message elseif pickup.Enabled then "Удерживай E, чтобы снять флаг" else "ЛКМ — поставить флаг"
	end
end

return Flags
