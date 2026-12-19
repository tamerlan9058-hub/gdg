-- Клиент: плавающее начало координат (а с ним и гравитация к центру планеты, см. FloatingOrigin),
-- планета с рельефом и твёрдой землёй под ногами (PlanetView), вид с орбиты и другие игроки
-- (CharacterSync).
-- M — посмотреть на планету с орбиты и вернуться.

local Lighting = game:GetService("Lighting")
local Settings = require(script.Parent.Settings)
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local CharacterSync = require(script.Parent.CharacterSync)
local FirstPerson = require(script.Parent.FirstPerson)
local FloatingOrigin = require(script.Parent.FloatingOrigin)
local MiningClient = require(script.Parent.MiningClient)
local PlanetRocksView = require(script.Parent.PlanetRocksView)
local PlanetSpires = require(script.Parent.PlanetSpires)
local PlanetView = require(script.Parent.PlanetView)
local Shared = ReplicatedStorage:WaitForChild("Shared")
local PlanetRelief = require(Shared:WaitForChild("PlanetRelief"))
local PlanetSpec = require(Shared:WaitForChild("PlanetSpec"))

local CX, CY, CZ = PlanetSpec.centerX, PlanetSpec.centerY, PlanetSpec.centerZ
local RADIUS = PlanetSpec.radius
local ScoutFlight = require(script.Parent.ScoutFlight)
local MarsSky = require(script.Parent.MarsSky)
local DayCycle = require(Shared:WaitForChild("DayCycle"))

-- Тёплое послеполуденное марсианское солнце: мягкий матовый свет без пластикового блика на песке.
-- Положение солнца ставит DayLight по смене дня и ночи (shared/DayCycle).
Lighting.ColorShift_Top = Color3.fromRGB(255, 212, 178)
Lighting.Brightness = 2.35
Lighting.GlobalShadows = true
Lighting.EnvironmentDiffuseScale = 0.25
Lighting.EnvironmentSpecularScale = 0
Lighting.ExposureCompensation = 0.05

local grading = Lighting:FindFirstChildOfClass("ColorGradingEffect") or Instance.new("ColorGradingEffect")
grading.TonemapperPreset = Enum.TonemapperPreset.Default
grading.Parent = Lighting

local bloom = Lighting:FindFirstChildOfClass("BloomEffect") or Instance.new("BloomEffect")
bloom.Intensity = 0.22
bloom.Size = 26
bloom.Threshold = 1.6
bloom.Parent = Lighting

local sunRays = Lighting:FindFirstChildOfClass("SunRaysEffect") or Instance.new("SunRaysEffect")
sunRays.Intensity = 0.035
sunRays.Spread = 0.65
sunRays.Parent = Lighting
MarsSky.start(sunRays)
local originalSoftness = Lighting.ShadowSoftness
local dust = game:GetService("MaterialService"):FindFirstChild("MarsDust2")
local originalTile = dust and dust.StudsPerTile
Settings.graphicsChanged.Event:Connect(function(ultra)
	Lighting.ShadowSoftness = if ultra then .32 else originalSoftness
	Lighting.EnvironmentSpecularScale = if ultra then .32 else 0
	bloom.Intensity = if ultra then .29 else .22
	bloom.Size = if ultra then 34 else 26
	if dust then dust.StudsPerTile = if ultra then 11 else originalTile end
end)

-- Облака отключены по запросу пользователя.
local existingClouds = Workspace.Terrain:FindFirstChildOfClass("Clouds")
if existingClouds then
	existingClouds.Enabled = false
	existingClouds:Destroy()
end

local player = Players.LocalPlayer
local camera = Workspace.CurrentCamera

local Buildings = require(script.Parent.Buildings)
local spires = PlanetSpires.new(PlanetSpec)
local rocks = PlanetRocksView.new(PlanetSpec)
local view = PlanetView.new(PlanetSpec, spires)
local ship = ScoutFlight.new(view,rocks)
-- Новичок появляется на станции на орбите и улетает с неё на своём корабле.
local Station = require(script.Parent.Station)
-- Чужие корабли, стоящие на планете.
local ParkedShips = require(script.Parent.ParkedShips)
local Flags = require(script.Parent.Flags)
local RaidView = require(script.Parent.RaidView)
-- Инвентарь и хотбар: 1–9 — предмет в руке, B — окно.
local Inventory = require(script.Parent.Inventory)
local ToolView = require(script.Parent.ToolView)
-- Автомат: стрельба, оптика и патроны.
local Weapon = require(script.Parent.Weapon)
local Tutorial = require(script.Parent.Tutorial)
ParkedShips.start()
-- Заставка, пока входной сервер отправляет игрока в его мир.
require(script.Parent.WorldRouting).start()
Flags.start(view.groundFolder)
Buildings.start(view.groundFolder)
-- Самое долгое обновление планеты за последнюю четверть секунды, мс — для отладочной строки.
local slowestUpdate = 0
local inStudio = RunService:IsStudio()
local workersReported = false
local lastOrigin = FloatingOrigin.shifts
local hudStats = false
-- Studio-only two-second windows, named by their end altitude. Rendering
-- cost includes ship camera and scenery. PostSimulation is timed separately.
local seconds,frames,totalMs,maxMs,misses = 0,0,0,0,0
local function record(dt,ms)
	seconds += dt
	frames += 1
	totalMs += ms
	maxMs = math.max(maxMs,ms)
	if not view.complete and view.farBlend < .999 then misses+=1 end
	if seconds>=2 then
		local fps = frames/seconds
		script:SetAttribute("AvgFPS",fps)
		script:SetAttribute("AvgUpdateMs",totalMs/frames)
		script:SetAttribute("Misses",misses)
		if ship.active or hudStats then
			print(("[Flight] h=%.0f v=%.0f fps=%.1f UpdateMs=%.3f max=%.2f missing=%d chunks=%d far=%.2f shifts=%d"):format(
				ship.altitude,ship.velocity.Magnitude,fps,totalMs/frames,maxMs,misses,view.shownCount,view.farBlend,FloatingOrigin.shifts))
		end
		seconds,frames,totalMs,maxMs,misses = 0,0,0,0,0
	end
end


-- Вид с орбиты. Камера при этом стоит локально высоко над игроком, где её ничто не заслонит,
-- а планету PlanetView рисует так, будто смотрят из настоящей точки на орбите.
local ORBIT_DISTANCE = 2.4 * RADIUS
-- Рад/с: полный круг примерно за две минуты.
local ORBIT_SPEED = 0.05
local ORBIT_EYE = Vector3.new(0, 5000, 0)

local spawnView = true
local orbiting = false
local orbitAngle = 0

UserInputService.InputBegan:Connect(function(input, processed)
	if processed or Settings.lesson or Settings.mouseFree() or ship.active or input.KeyCode ~= Enum.KeyCode.M then
		return
	end
	orbiting = not orbiting
	FirstPerson.setOrbiting(orbiting)
	MiningClient.setOrbiting(orbiting)
end)

-- Корабль дальше этого от базы при возрождении перегоняем к ней, студы.
local HOME_SHIP_RANGE = 400

-- Свой флаг на планете — точка возрождения: персонаж встаёт у мачты, корабль — на прежней
-- стоянке, если она рядом, иначе на ровном месте у базы. Без флага — false.
local function goHome(character: Model): boolean
	local flag
	for _, other in Flags.all() do
		if other.owner == player.UserId then
			flag = other
			break
		end
	end
	if not flag then
		return false
	end
	local up = Vector3.new(flag.x - CX, flag.y - CY, flag.z - CZ).Unit
	local side = up:Cross(if math.abs(up.Y) < 0.9 then Vector3.yAxis else Vector3.xAxis).Unit
	-- В шаге от мачты, чуть над рельефом: пол базы или земля подхватят.
	local dir = (Vector3.new(flag.x - CX, flag.y - CY, flag.z - CZ) + side * 6).Unit
	local r = RADIUS + PlanetRelief.height(dir.X, dir.Y, dir.Z, 0) + 4
	Station.away()
	local frame = FloatingOrigin.jump(CX + dir.X * r, CY + dir.Y * r, CZ + dir.Z * r)
	view:updateGround(Vector3.zero, frame)
	local park = player:GetAttribute("ShipPark")
	if typeof(park) ~= "CFrame" or (frame:toLocal(park.X, park.Y, park.Z)).Magnitude > HOME_SHIP_RANGE then
		park = nil
	end
	ship:park(frame, park, Vector3.new(0, 0, -40))
	ship.landedCharacter = character
	task.spawn(function()
		local root = character:WaitForChild("HumanoidRootPart", 10) :: BasePart?
		if root and player.Character == character and not Station.inside then
			root.AssemblyLinearVelocity = Vector3.zero
			character:PivotTo(CFrame.lookAt(Vector3.zero, Vector3.new(0, 0, -40)))
		end
	end)
	return true
end

player.CharacterAdded:Connect(function(character)
	spawnView = true
	FloatingOrigin.reset()
	orbiting = false
	ship:reset()
	if goHome(character) then
		return
	end
	Station.enter()
	if player:GetAttribute("SaveLoaded") then
		return
	end
	-- Первый заход: сохранение ещё грузится. Пришла база, а игрок всё ещё на станции — переносим.
	task.spawn(function()
		local started = os.clock()
		while not player:GetAttribute("SaveLoaded") and os.clock() - started < 30 do
			task.wait(0.2)
		end
		-- Флаги приходят отдельным событием; даём им догнать атрибут.
		for _ = 1, 10 do
			if player.Character ~= character or not Station.inside or ship.active then
				return
			end
			for _, flag in Flags.all() do
				if flag.owner == player.UserId then
					FloatingOrigin.reset()
					ship:reset()
					goHome(character)
					return
				end
			end
			task.wait(0.2)
		end
	end)
end)
Station.start(ship)

-- Сдвиг и земля под ногами — после физики: в этом кадре персонаж уже сдвинулся, к следующему
-- шагу физики земля встанет под него, а камера и планета — по нему в рендере.
RunService.PostSimulation:Connect(function(dt)
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root then
		local began = os.clock()
		Station.update()
		if ship.active then
			ship:step(dt,root)
		else
			FloatingOrigin.update(root.Position)
		end
		local moved = os.clock()
		-- На станции пол свой. Убираем старые коллизии без генерации
		-- участка поверхности за 30 км под станцией.
		if not ship.active then
			if not Station.inside then
				view:updateGround(root.Position, FloatingOrigin.current)
			elseif Station.groundStale then
				Station.groundStale = false
				view:releaseGround(math.huge)
			end
		end
		if inStudio and FloatingOrigin.shifts ~= lastOrigin then
			lastOrigin = FloatingOrigin.shifts
			local finished = os.clock()
			script:SetAttribute("OriginMs",(moved-began)*1000)
			script:SetAttribute("GroundMs",(finished-moved)*1000)
		end
	end
end)

-- Сразу после штатной камеры, чтобы куски встали по её позиции в этом же кадре.
RunService:BindToRenderStep("PlanetView", Enum.RenderPriority.Camera.Value + 1, function(dt)
	local started = os.clock()
	ship:render(dt,orbiting)
	Station.render(view.altitude, orbiting)
	-- Карта теней стоит ~9–10 мс видеокарты при любом числе теней. Высоко над планетой их не
	-- видно; на станции свет почти весь от ламп, и тени там только на «Ультра». У земли они
	-- нужны всегда. Запас между порогами — чтобы не переключать их туда-сюда на одной высоте.
	local shadows = if Station.inside then Settings.ultra
		else view.altitude < (if Lighting.GlobalShadows then 2500 else 2000)
	if Lighting.GlobalShadows ~= shadows then
		Lighting.GlobalShadows = shadows
	end
	-- На станции под камерой только сама станция (до ~105 стюдов): планету можно придвинуть,
	-- и на низкой графике она не пропадает.
	view.nearLimit = if Station.inside and not orbiting then 150 else nil
	ParkedShips.update(ship, Station.inside)
	Tutorial.update(not Station.inside and not ship.active and not orbiting and ship.landedCharacter == player.Character, rocks)
	Buildings.update(Station.inside, ship.active, orbiting)
	Flags.update(Station.inside, ship.active, orbiting)
	local surface = not Station.inside and not orbiting
	RaidView.update(if surface then FloatingOrigin.current else nil,
		if surface and not ship.active then Flags.all()[player.UserId] else nil,dt)
	Inventory.setPiloting(ship.active)
	ToolView.update(dt, Inventory.selectedId(), ship.active or orbiting)
	Weapon.update(dt, Inventory.selectedId() == "Rifle", ship.active or orbiting)
	if spawnView and not orbiting and not ship.active then
		local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
		if root and camera.CameraSubject and root.Position.Magnitude>1 then
			local eye = root.Position + Vector3.yAxis*1.55
			camera.CFrame = CFrame.lookAt(eye,ship.body.Root.Position + Vector3.yAxis*7)
			spawnView = false
		end
	end
	if orbiting then
		orbitAngle += dt * ORBIT_SPEED
		local dirX, dirY, dirZ = math.cos(orbitAngle) * 0.8, 0.6, math.sin(orbitAngle) * 0.8
		camera.CameraType = Enum.CameraType.Scriptable
		-- Рамка для вида с орбиты: Y — к солнцу (иначе Roblox сочтёт солнце под горизонтом и засветит
		-- луной), а камера в ней стоит в настоящей точке орбиты.
		local sx, sy, sz = DayCycle.sun()
		local up = Vector3.new(sx, sy, sz)
		local right = (if math.abs(sy) < 0.99 then Vector3.yAxis else Vector3.xAxis):Cross(up).Unit
		local axes = FloatingOrigin.newFrame(0, 0, 0, right.X, right.Y, right.Z, up.X, up.Y, up.Z)
		local ex, ey, ez = axes:toReal(ORBIT_EYE)
		local orbit = FloatingOrigin.newFrame(
			CX + dirX * ORBIT_DISTANCE - ex,
			CY + dirY * ORBIT_DISTANCE - ey,
			CZ + dirZ * ORBIT_DISTANCE - ez,
			right.X,
			right.Y,
			right.Z,
			up.X,
			up.Y,
			up.Z
		)
		camera.CFrame = CFrame.lookAt(ORBIT_EYE, ORBIT_EYE + orbit:directionToLocal(-dirX, -dirY, -dirZ))
		-- В режиме Scriptable держим фокус в этом же кадре у планеты.
		camera.Focus = camera.CFrame * CFrame.new(0, 0, -120)
		view:update(ORBIT_EYE, orbit)
		spires:setHidden(true)
		rocks:setHidden(true)
		MarsSky.update(camera,orbit,view.altitude)
	else
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		local focus = if root then root.Position else nil
		-- При автопосадке скорость уже нулевая, а камера остаётся за кораблём.
		-- Начинаем уточнять место выхода до переключения на первое лицо.
		local landingFocus = if ship.landing then ship.landing.exit
			elseif not ship.active and not Station.inside then focus
			elseif ship.active and ship.altitude < 130 and focus and ship.velocity.Magnitude < 90
			then focus - Vector3.yAxis * math.max(0, ship.altitude + 9)
			else nil
		view:update(camera.CFrame.Position, FloatingOrigin.current, dt, ship.velocity, camera.CFrame.LookVector, landingFocus)
		spires:update(camera.CFrame.Position, FloatingOrigin.current, view, focus)
		rocks:update(camera.CFrame.Position, FloatingOrigin.current, view.scale, focus, ship.velocity.Magnitude, view.altitude)
		MarsSky.update(camera,FloatingOrigin.current,view.altitude)
	end
	local elapsed = (os.clock() - started) * 1000
	slowestUpdate = math.max(slowestUpdate, elapsed)
	if inStudio then
		record(dt,elapsed)
		script:SetAttribute("UpdateMs",elapsed)
		script:SetAttribute("VisibleChunks",view.shownCount)
		script:SetAttribute("Settled",view.stable == true)
		script:SetAttribute("OriginShifts",FloatingOrigin.shifts)
		script:SetAttribute("FlightAltitude",ship.altitude)
		script:SetAttribute("Speed",ship.velocity.Magnitude)
		script:SetAttribute("Coverage",view.complete or view.farBlend>=.999)
		script:SetAttribute("FarBlend",view.farBlend)
		script:SetAttribute("Flying",ship.active)
		script:SetAttribute("StrictOnFoot",player.CameraMode == Enum.CameraMode.LockFirstPerson and player.CameraMinZoomDistance==.5 and player.CameraMaxZoomDistance==.5)
		script:SetAttribute("Ground",view.groundCount)
	end
end)

FirstPerson.start()
-- N — настройки (чувствительность мыши пешком и в корабле).
Settings.start()
-- T — команда: позвать игрока, метки союзников.
require(script.Parent.Squad).start()
Inventory.start()
require(script.Parent.Oxygen).start()
-- Меню игры (P): при входе, со списком серверов.
require(script.Parent.GameMenu).start()
Weapon.start()
require(script.Parent.ChestView).start()
MiningClient.start(rocks)
CharacterSync.start()

-- Отладочная строка: проверить, что начало координат сдвигается, а куски строятся.
local hud = Instance.new("ScreenGui")
hud.Name = "PlanetDebug"
hud.Enabled = false
if inStudio then
	UserInputService.InputBegan:Connect(function(input,processed)
		if not processed and not Settings.lesson and input.KeyCode==Enum.KeyCode.F3 then hud.Enabled=not hud.Enabled hudStats=hud.Enabled end
	end)
end
hud.ResetOnSpawn = false
local label = Instance.new("TextLabel")
label.BackgroundColor3 = Color3.new(0, 0, 0)
label.BackgroundTransparency = 0.4
label.TextColor3 = Color3.new(1, 1, 1)
label.Font = Enum.Font.Code
label.TextSize = 14
label.TextXAlignment = Enum.TextXAlignment.Left
label.Position = UDim2.fromOffset(12, 8)
label.Size = UDim2.fromOffset(860, 58)
label.Parent = hud
hud.Parent = player:WaitForChild("PlayerGui")

while true do
	if inStudio and not workersReported and #view.workers > 0 then
		local ready = 0
		for _, worker in view.workers do
			if worker.actor:GetAttribute("Ready") then ready += 1 end
		end
		if ready == #view.workers then
			print(("Workers: %d/%d ready"):format(ready, #view.workers))
			workersReported = true
		end
	end
	if not hud.Enabled then
		slowestUpdate = 0
		task.wait(.25)
		continue
	end
	local frame = FloatingOrigin.current
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	local height, relief, fromPole = "—", "—", "—"
	if root then
		local x, y, z = frame:toReal(root.Position)
		local rx, ry, rz = x - CX, y - CY, z - CZ
		local distance = math.sqrt(rx * rx + ry * ry + rz * rz)
		local ground = PlanetRelief.height(rx / distance, ry / distance, rz / distance, 0)
		height = string.format("%.2f", distance - RADIUS - ground)
		relief = string.format("%.1f", ground)
		fromPole = string.format("%.2f°", math.deg(math.acos(math.clamp(ry / distance, -1, 1))))
	end
	local nearest = CharacterSync.nearest
	label.Text = string.format(
		" персонаж над землёй: %s | рельеф: %s | от полюса: %s | сдвигов: %d | ноль: %.0f, %.0f, %.0f\n"
			.. " кусков: %d (мешей: %d/%d), треуг.: %d, твёрдых: %d | игл: %d | камней: %d, руд: %d | обновление: %.1f мс | M — орбита\n"
			.. " других игроков: %d | до ближайшего: %s",
		height,
		relief,
		fromPole,
		FloatingOrigin.shifts,
		frame.x,
		frame.y,
		frame.z,
		view.shownCount,
		view.activeSlots,
		view.poolTotal,
		view.triangleCount,
		view.groundCount,
		spires.count,
		rocks.decorCount,
		rocks.oreCount,
		slowestUpdate,
		CharacterSync.count,
		if nearest then string.format("%.1f", nearest) else "—"
	)
	slowestUpdate = 0
	task.wait(0.25)
end
