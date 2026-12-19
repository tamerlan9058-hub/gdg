-- Станция новичков на орбите (shared/StationOrbit): здесь появляется игрок, отсюда улетает на своём
-- корабле. Три отсека в линию по оси X: шлюз прибытия с табло, коридор с окном на Марс, ангар
-- с кораблём и выходом в космос за силовым полем.
--
-- Станция у каждого клиента своя и стоит в рамке станции неподвижно, а рамка каждый кадр
-- следует за станцией по орбите (FloatingOrigin.follow): планета и солнце поворачиваются вокруг.
-- Корабль, пока игрок на станции, каждый кадр ставим в ангар. Сел в корабль — станция замирает
-- там, где была (дальше её ставим в рамку корабля), и корабль спокойно вылетает из ангара.

local Settings = require(script.Parent.Settings)
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local StationOrbit = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("StationOrbit"))

local FloatingOrigin = require(script.Parent.FloatingOrigin)

local player = Players.LocalPlayer
local rgb = Color3.fromRGB

local HULL = rgb(226, 226, 220)
local ACCENT = rgb(188, 63, 63)
local DECK = rgb(58, 60, 64)
local LAMP = rgb(255, 228, 196)
local FIELD = rgb(110, 190, 255)
local SOLAR = rgb(52, 84, 160)

-- Где появляется игрок и где стоит корабль (Root — низ опор по центру), в осях станции.
local SPAWN = CFrame.lookAt(Vector3.new(-6, 3, 0), Vector3.new(10, 3, 0))
local HANGAR_PAD = CFrame.lookAt(Vector3.new(118, 0, 0), Vector3.new(119, 0, 0))
-- Где встаёт игрок после стыковки — у корабля, лицом к нему.
local HANGAR_EXIT = CFrame.lookAt(Vector3.new(100, 3, -34), Vector3.new(118, 3, 0))
-- Объём ангара (центр корабля внутри — можно стыковаться) и куда показывает метка — в проём.
local HANGAR_MIN, HANGAR_MAX = Vector3.new(80, 0, -44), Vector3.new(172, 33, 44)
local MARKER_POINT = Vector3.new(175, 17, 0)
-- Стыкуемся, если корабль в ангаре медленнее этого, студ/с.
local DOCK_SPEED = 60
-- Ближе этого к станции (студы) в корабле предлагаем посадку на E: в маленький проём в космосе
-- попасть трудно.
local DOCK_PROMPT_DISTANCE = 3000
-- Ближе этого к станции игроки видят друг друга относительно неё (CharacterSync).
local SYNC_RANGE = 15000
-- Метка станции видна выше этой высоты: там уже чёрное небо, у поверхности её нет.
local MARKER_ALTITUDE = 15000

local BOARD_TEXT = table.concat({
	"ДОБРО ПОЖАЛОВАТЬ НА МАРС",
	"",
	"1. Пройди в ангар: там твой корабль (F — сесть)",
	"2. Спустись на планету — под станцией всегда утро",
	"3. Поставь флаг: 300 м вокруг — твоя земля",
	"4. Построй базу и переживи ночь: после заката придут монстры",
}, "\n")

type Ship = {
	active: boolean,
	x: number,
	y: number,
	z: number,
	velocity: Vector3,
	place: (any, FloatingOrigin.Frame, CFrame) -> (),
	setActive: (any, boolean) -> (),
}

local Station = {}
Station.inside = false
-- При входе на станцию освобождаем оставшиеся коллайдеры планеты.
Station.groundStale = false

local model: Model
-- Лампы станции: включены только ближние к камере (Station.render).
local lamps: { PointLight } = {}
local LAMP_REACH = 70
local lampsCheckedAt = 0
local setStationNear: (boolean) -> ()
local ship: Ship
local marker: ScreenGui
local markerIcon: Frame
local markerText: TextLabel
local fade: Frame
local dockPrompt: Frame
local dockContext: InputContext
-- Корабль хоть раз вылетел из ангара: иначе он стыковался бы сразу после посадки в него.
local departed = false
local docking = false
-- Рамка станции, где она замерла после вылета, и рамка, в которую её ставили в последний раз.
local frozen: FloatingOrigin.Frame? = nil
local placedIn: FloatingOrigin.Frame? = nil
-- Общая неподвижная рамка станции для CharacterSync: у всех клиентов одна и та же.
local syncFrame = FloatingOrigin.newFrame(StationOrbit.frame(0))

local function box(name: string, size: Vector3, position: Vector3, color: Color3, material: Enum.Material?, props: { [string]: any }?): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Anchored = true
	part.Size = size
	part.CFrame = CFrame.new(position)
	part.Color = color
	part.Material = material or Enum.Material.SmoothPlastic
	part.TopSurface, part.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
	if props then
		for key, value in props do
			(part :: any)[key] = value
		end
	end
	part.Parent = model
	return part
end

local function lamp(position: Vector3, size: Vector3, range: number)
	local panel = box("Lamp", size, position, LAMP, Enum.Material.Neon, { CanCollide = false, CastShadow = false })
	-- Свет чуть ниже панели: из её плоскости он не достаёт до потолка, и тот выходит чёрным.
	local at = Instance.new("Attachment")
	at.Position = Vector3.new(0, -3, 0)
	at.Parent = panel
	local light = Instance.new("PointLight")
	light.Color = LAMP
	light.Range = range
	light.Brightness = 1.6
	-- Тени от девяти ламп роняли кадр с ~35 до ~22 в секунду; тени от солнца остаются.
	light.Shadows = false
	light.Parent = at
	table.insert(lamps, light)
end

-- Стена вдоль X или Z с проёмом посередине (ширина door по горизонтали, высота doorHeight).
local function wallWithDoor(alongZ: boolean, at: number, from: number, to: number, height: number, door: number, doorHeight: number)
	local span = to - from
	local side = (span - door) / 2
	local mid = (from + to) / 2
	for _, sign in { -1, 1 } do
		local center = mid + sign * (door / 2 + side / 2)
		local size = if alongZ then Vector3.new(1, height, side) else Vector3.new(side, height, 1)
		local position = if alongZ then Vector3.new(at, height / 2, center) else Vector3.new(center, height / 2, at)
		box("Wall", size, position, HULL)
	end
	local lintel = height - doorHeight
	box("Wall", if alongZ then Vector3.new(1, lintel, door) else Vector3.new(door, lintel, 1),
		if alongZ then Vector3.new(at, doorHeight + lintel / 2, mid) else Vector3.new(mid, doorHeight + lintel / 2, at), HULL)
	-- Красная рамка проёма.
	box("DoorFrame", if alongZ then Vector3.new(1.2, 0.6, door) else Vector3.new(door, 0.6, 1.2),
		if alongZ then Vector3.new(at, doorHeight, mid) else Vector3.new(mid, doorHeight, at), ACCENT, nil, { CanCollide = false })
end

-- Стена вдоль X на z = at от x0 до x1 с проёмами (центры по X) шириной doorW и высотой doorH.
local function wallX(at: number, x0: number, x1: number, height: number, doors: { number }, doorW: number, doorH: number)
	local edges = { x0 }
	for _, center in doors do
		table.insert(edges, center - doorW / 2)
		table.insert(edges, center + doorW / 2)
	end
	table.insert(edges, x1)
	for i = 1, #edges, 2 do
		local a, b = edges[i], edges[i + 1]
		if b - a > 0.01 then
			box("Wall", Vector3.new(b - a, height, 1), Vector3.new((a + b) / 2, height / 2, at), HULL)
		end
	end
	for _, center in doors do
		box("Wall", Vector3.new(doorW, height - doorH, 1), Vector3.new(center, doorH + (height - doorH) / 2, at), HULL)
		box("DoorFrame", Vector3.new(doorW, 0.6, 1.2), Vector3.new(center, doorH, at), ACCENT, nil, { CanCollide = false })
	end
end

-- Надпись на грани детали.
local function sign(part: BasePart, face: Enum.NormalId, text: string, centered: boolean?)
	part.CastShadow = false
	local gui = Instance.new("SurfaceGui")
	gui.Face = face
	gui.PixelsPerStud = 40
	gui.LightInfluence = 0
	gui.Parent = part
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.TextColor3 = rgb(236, 240, 245)
	label.Font = Enum.Font.GothamMedium
	label.TextScaled = true
	label.TextXAlignment = if centered then Enum.TextXAlignment.Center else Enum.TextXAlignment.Left
	if centered then
		label.Font = Enum.Font.GothamBold
		label.TextColor3 = rgb(255, 214, 90)
	end
	label.Text = text
	local padding = Instance.new("UIPadding")
	padding.PaddingLeft, padding.PaddingRight = UDim.new(0.05, 0), UDim.new(0.05, 0)
	padding.PaddingTop, padding.PaddingBottom = UDim.new(0.08, 0), UDim.new(0.08, 0)
	padding.Parent = label
	label.Parent = gui
end

-- Круг на полу (цилиндр осью вверх).
local function disc(name: string, diameter: number, position: Vector3, color: Color3, material: Enum.Material, props: { [string]: any }?): Part
	local part = box(name, Vector3.new(0.3, diameter, diameter), position, color, material, props)
	part.Shape = Enum.PartType.Cylinder
	part.CFrame = CFrame.new(position) * CFrame.Angles(0, 0, math.pi / 2)
	return part
end

local function build()
	model = Instance.new("Model")
	model.Name = "Station"

	-- Шлюз прибытия: x −15..15, z −15..15, высота 14. На −X — проход в холл.
	box("Deck", Vector3.new(30, 1, 30), Vector3.new(0, -0.5, 0), DECK, Enum.Material.DiamondPlate)
	box("Ceiling", Vector3.new(30, 1, 30), Vector3.new(0, 14.5, 0), HULL)
	box("Wall", Vector3.new(30, 14, 1), Vector3.new(0, 7, -15.5), HULL)
	box("Wall", Vector3.new(30, 14, 1), Vector3.new(0, 7, 15.5), HULL)
	wallWithDoor(true, 15.5, -15, 15, 14, 10, 10)
	box("Stripe", Vector3.new(30, 0.8, 0.2), Vector3.new(0, 4, 14.95), ACCENT, nil, { CanCollide = false })
	lamp(Vector3.new(0, 13.9, 0), Vector3.new(12, 0.2, 12), 40)
	local board = box("Board", Vector3.new(16, 8, 0.4), Vector3.new(0, 6.5, -14.8), rgb(24, 26, 32), nil, { CanCollide = false })
	sign(board, Enum.NormalId.Back, BOARD_TEXT)

	-- Холл: x −75..−15, z −30..30, высота 20. Голограмма Марса, круги для донатов у −X, каюты на +Z.
	box("Deck", Vector3.new(60, 1, 60), Vector3.new(-45, -0.5, 0), DECK, Enum.Material.DiamondPlate)
	box("Ceiling", Vector3.new(60, 1, 60), Vector3.new(-45, 20.5, 0), HULL)
	box("Wall", Vector3.new(1, 20, 60), Vector3.new(-75.5, 10, 0), HULL)
	box("Wall", Vector3.new(60, 20, 1), Vector3.new(-45, 10, -30.5), HULL)
	wallWithDoor(true, -15.5, -30, 30, 20, 10, 10)
	wallX(30.5, -75, -15, 20, { -60, -30 }, 6, 9)
	box("Stripe", Vector3.new(60, 0.8, 0.2), Vector3.new(-45, 4, -29.95), ACCENT, nil, { CanCollide = false })
	-- На +Z полоса — кусками между проёмами кают.
	for _, span in { { -75, -63 }, { -57, -33 }, { -27, -15 } } do
		box("Stripe", Vector3.new(span[2] - span[1], 0.8, 0.2), Vector3.new((span[1] + span[2]) / 2, 4, 29.95), ACCENT, nil, { CanCollide = false })
	end
	for _, x in { -60, -30 } do
		for _, z in { -15, 15 } do
			lamp(Vector3.new(x, 19.9, z), Vector3.new(10, 0.2, 10), 45)
		end
	end
	-- Голограмма Марса над постаментом.
	disc("Pedestal", 10, Vector3.new(-45, 0.15, 0), rgb(70, 72, 78), Enum.Material.Metal)
	box("Pillar", Vector3.new(2, 4, 2), Vector3.new(-45, 2, 0), rgb(120, 122, 128), Enum.Material.Metal)
	local mars = box("Mars", Vector3.new(9, 9, 9), Vector3.new(-45, 10, 0), rgb(196, 104, 66), Enum.Material.Sand, { CanCollide = false })
	mars.Shape = Enum.PartType.Ball
	local shell = box("HoloShell", Vector3.new(11, 11, 11), Vector3.new(-45, 10, 0), FIELD, Enum.Material.ForceField, { CanCollide = false, CastShadow = false })
	shell.Shape = Enum.PartType.Ball
	-- Пять кругов для донатов (пока без покупки).
	local donateColors = { rgb(120, 200, 255), rgb(120, 255, 170), rgb(255, 214, 90), rgb(255, 140, 70), rgb(230, 90, 255) }
	for i, z in { -24, -12, 0, 12, 24 } do
		local position = Vector3.new(-66, 0.1, z)
		disc("DonateRim", 10.4, position, rgb(30, 32, 38), Enum.Material.Metal, { CanCollide = false })
		local pad = disc("DonatePad" .. i, 9, position + Vector3.new(0, 0.05, 0), donateColors[i], Enum.Material.Neon, { CanCollide = false, CastShadow = false })
		local tag = Instance.new("BillboardGui")
		tag.Size = UDim2.fromOffset(160, 70)
		tag.StudsOffsetWorldSpace = Vector3.new(0, 6, 0)
		tag.LightInfluence = 0
		tag.MaxDistance = 120
		local label = Instance.new("TextLabel")
		label.Size = UDim2.fromScale(1, 1)
		label.BackgroundTransparency = 1
		label.TextColor3 = donateColors[i]
		label.TextStrokeTransparency = 0.3
		label.Font = Enum.Font.GothamBold
		label.TextSize = 24
		label.Text = "ДОНАТ\nскоро"
		label.Parent = tag
		tag.Parent = pad
	end
	local donateBoard = box("DonateBoard", Vector3.new(0.4, 6, 24), Vector3.new(-74.7, 13, 0), rgb(24, 26, 32), nil, { CanCollide = false })
	sign(donateBoard, Enum.NormalId.Right, "ПОДДЕРЖАТЬ ИГРУ\nвстань в круг", true)
	for _, x in { -40, -50 } do
		for _, z in { -18, 18 } do
			box("Bench", Vector3.new(8, 1.6, 2.4), Vector3.new(x, 0.8, z), rgb(60, 62, 68), Enum.Material.Metal)
		end
	end

	-- Каюты: x −72..−48 и −42..−18, z 30..46, высота 10, иллюминатор во внешней стене.
	for _, cx in { -60, -30 } do
		box("Deck", Vector3.new(24, 1, 16), Vector3.new(cx, -0.5, 38.5), DECK, Enum.Material.DiamondPlate)
		box("Ceiling", Vector3.new(26, 1, 17), Vector3.new(cx, 10.5, 38.5), HULL)
		for _, side in { -1, 1 } do
			box("Wall", Vector3.new(1, 10, 16), Vector3.new(cx + side * 12.5, 5, 38.5), HULL)
		end
		box("Wall", Vector3.new(24, 4, 1), Vector3.new(cx, 2, 46.5), HULL)
		box("Wall", Vector3.new(24, 3, 1), Vector3.new(cx, 8.5, 46.5), HULL)
		for _, side in { -1, 1 } do
			box("Wall", Vector3.new(9, 3, 1), Vector3.new(cx + side * 7.5, 5.5, 46.5), HULL)
		end
		box("Porthole", Vector3.new(6, 3, 0.4), Vector3.new(cx, 5.5, 46.5), rgb(150, 190, 220), Enum.Material.Glass, { Transparency = 0.6, CastShadow = false })
		for _, y in { 1.2, 5 } do
			box("Bunk", Vector3.new(4, 0.8, 9), Vector3.new(cx - 8, y, 40), rgb(70, 72, 78), Enum.Material.Metal)
			box("Blanket", Vector3.new(3.6, 0.3, 6.5), Vector3.new(cx - 8, y + 0.55, 41), ACCENT, Enum.Material.Fabric)
		end
		box("Desk", Vector3.new(3, 2.6, 5), Vector3.new(cx + 8, 1.3, 42), rgb(90, 92, 98), Enum.Material.Metal)
		lamp(Vector3.new(cx, 9.9, 38.5), Vector3.new(6, 0.2, 4), 22)
	end

	-- Коридор: x 15..75, z −7..7, высота 12. Окно во всю стену на +Z, на −Z — проход на обзорную палубу.
	box("Deck", Vector3.new(60, 1, 9), Vector3.new(45, -0.5, -2.5), DECK, Enum.Material.DiamondPlate)
	box("GlassDeck", Vector3.new(60, 0.4, 5), Vector3.new(45, -0.2, 4.5), rgb(150, 190, 220), Enum.Material.Glass, { Transparency = 0.55 })
	box("Ceiling", Vector3.new(60, 1, 14), Vector3.new(45, 12.5, 0), HULL)
	wallX(-7.5, 15, 75, 12, { 45 }, 10, 10)
	box("Window", Vector3.new(60, 12, 0.4), Vector3.new(45, 6, 7.3), rgb(150, 190, 220), Enum.Material.Glass, { Transparency = 0.6, CastShadow = false })
	for x = 15, 75, 10 do
		box("Rib", Vector3.new(0.8, 12, 1), Vector3.new(x, 6, 7.5), HULL)
	end
	for x = 25, 65, 20 do
		lamp(Vector3.new(x, 11.9, -3), Vector3.new(8, 0.2, 2), 26)
	end

	-- Обзорная палуба: x 30..60, z −37..−7, стеклянные пол и внешняя стена.
	box("GlassDeck", Vector3.new(30, 0.4, 30), Vector3.new(45, -0.2, -22.5), rgb(150, 190, 220), Enum.Material.Glass, { Transparency = 0.5 })
	box("Ceiling", Vector3.new(32, 1, 31), Vector3.new(45, 12.5, -22.5), HULL)
	for _, x in { 29.5, 60.5 } do
		box("Wall", Vector3.new(1, 12, 30), Vector3.new(x, 6, -22.5), HULL)
	end
	box("Window", Vector3.new(30, 12, 0.4), Vector3.new(45, 6, -37.3), rgb(150, 190, 220), Enum.Material.Glass, { Transparency = 0.6, CastShadow = false })
	for x = 30, 60, 10 do
		box("Rib", Vector3.new(0.8, 12, 1), Vector3.new(x, 6, -37.5), HULL)
		box("FloorRib", Vector3.new(0.8, 0.6, 30), Vector3.new(x, -0.5, -22.5), HULL)
	end
	for _, x in { 39, 51 } do
		box("Bench", Vector3.new(8, 1.6, 2.4), Vector3.new(x, 0.8, -14), rgb(60, 62, 68), Enum.Material.Metal)
	end
	lamp(Vector3.new(45, 11.9, -12), Vector3.new(6, 0.2, 2), 22)

	-- Ангар: x 75..175, z −45..45, высота 34; на +X открыт, там силовое поле.
	box("Deck", Vector3.new(100, 1, 90), Vector3.new(125, -0.5, 0), DECK, Enum.Material.DiamondPlate)
	box("Ceiling", Vector3.new(100, 1, 90), Vector3.new(125, 34.5, 0), HULL)
	box("Wall", Vector3.new(100, 34, 1), Vector3.new(125, 17, -45.5), HULL)
	box("Wall", Vector3.new(100, 34, 1), Vector3.new(125, 17, 45.5), HULL)
	wallWithDoor(true, 75.5, -45, 45, 34, 10, 10)
	box("Field", Vector3.new(0.4, 34, 90), Vector3.new(175, 17, 0), FIELD, Enum.Material.ForceField, { Transparency = 0.35, CastShadow = false })
	for _, z in { -30, 30 } do
		box("Marking", Vector3.new(64, 0.1, 1), Vector3.new(118, 0.05, z), ACCENT, Enum.Material.Neon, { CanCollide = false, CastShadow = false })
	end
	for _, x in { 86, 150 } do
		box("Marking", Vector3.new(1, 0.1, 60), Vector3.new(x, 0.05, 0), ACCENT, Enum.Material.Neon, { CanCollide = false, CastShadow = false })
	end
	for _, z in { -44.9, 44.9 } do
		box("Stripe", Vector3.new(100, 1.2, 0.2), Vector3.new(125, 6, z), ACCENT, nil, { CanCollide = false })
	end
	for _, x in { 95, 145 } do
		for _, z in { -22, 22 } do
			lamp(Vector3.new(x, 33.9, z), Vector3.new(10, 0.2, 10), 60)
		end
	end
	-- Рёбра снаружи ангара и ходовые огни у проёма.
	for x = 80, 170, 18 do
		for _, z in { -46.5, 46.5 } do
			box("Frame", Vector3.new(2.5, 36, 2), Vector3.new(x, 17, z), rgb(200, 200, 196), Enum.Material.Metal)
		end
	end
	for _, nav in { { -46, rgb(255, 60, 60) }, { 46, rgb(70, 255, 120) } } do
		local light = box("NavLight", Vector3.new(2, 2, 2), Vector3.new(176, 35.5, nav[1]), nav[2], Enum.Material.Neon, { CanCollide = false, CastShadow = false })
		light.Shape = Enum.PartType.Ball
	end
	-- Антенна-тарелка на крыше ангара.
	box("Mast", Vector3.new(2, 24, 2), Vector3.new(155, 47, 30), rgb(160, 162, 168), Enum.Material.Metal)
	local dish = box("Dish", Vector3.new(1.5, 18, 18), Vector3.new(155, 60, 30), HULL, Enum.Material.Metal)
	dish.Shape = Enum.PartType.Cylinder
	dish.CFrame = CFrame.new(155, 60, 30) * CFrame.Angles(math.rad(35), 0, 0) * CFrame.Angles(0, 0, math.pi / 2)

	-- Жилое кольцо вокруг холла (в плоскости YZ, радиус 110) со светящимися окнами и четырьмя спицами.
	local ringCenter = CFrame.new(-45, 10, 0)
	local segments = 32
	for i = 0, segments - 1 do
		local segment = ringCenter * CFrame.Angles(i / segments * 2 * math.pi, 0, 0) * CFrame.new(0, 110, 0)
		local part = box("Ring", Vector3.new(16, 8, 22.4), Vector3.zero, HULL)
		part.CFrame = segment
		for _, side in { -1, 1 } do
			local window = box("RingWindow", Vector3.new(0.2, 2, 16), Vector3.zero, LAMP, Enum.Material.Neon, { CanCollide = false, CastShadow = false })
			window.CFrame = segment * CFrame.new(side * 8.05, 0, 0)
		end
	end
	for i = 0, 3 do
		local spoke = box("Spoke", Vector3.new(4, 78, 4), Vector3.zero, rgb(180, 182, 186), Enum.Material.Metal)
		spoke.CFrame = ringCenter * CFrame.Angles((i + 0.5) * math.pi / 2, 0, 0) * CFrame.new(0, 67, 0)
	end

	-- Ферма с солнечными панелями за холлом (−X) и панели у шлюза.
	box("Truss", Vector3.new(138, 3, 3), Vector3.new(-146, 10, 0), rgb(140, 142, 148), Enum.Material.Metal)
	for _, x in { -100, -130, -160, -190 } do
		for _, side in { -1, 1 } do
			box("Truss", Vector3.new(3, 3, 32), Vector3.new(x, 10, side * 17.5), rgb(140, 142, 148), Enum.Material.Metal)
			box("SolarPanel", Vector3.new(24, 0.4, 50), Vector3.new(x, 10, side * 58), SOLAR, Enum.Material.Glass, { Reflectance = 0.3 })
		end
	end
	for _, side in { -1, 1 } do
		box("Truss", Vector3.new(2, 2, 24), Vector3.new(0, 7, side * 28), rgb(140, 142, 148), Enum.Material.Metal)
		box("SolarPanel", Vector3.new(26, 0.4, 44), Vector3.new(0, 7, side * 62), SOLAR, Enum.Material.Glass, { Reflectance = 0.3 })
	end

	model.WorldPivot = CFrame.identity
	setStationNear = require(script.Parent.StationDetail)(model, Settings)
	model.Parent = Workspace
end

local function buildHud()
	marker = Instance.new("ScreenGui")
	marker.Name = "StationMarker"
	marker.ResetOnSpawn = false
	marker.IgnoreGuiInset = true
	marker.DisplayOrder = 5
	markerIcon = Instance.new("Frame")
	markerIcon.AnchorPoint = Vector2.new(0.5, 0.5)
	markerIcon.Size = UDim2.fromOffset(18, 18)
	markerIcon.Rotation = 45
	markerIcon.BackgroundColor3 = FIELD
	markerIcon.BackgroundTransparency = 0.15
	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.new(1, 1, 1)
	stroke.Thickness = 2
	stroke.Parent = markerIcon
	markerIcon.Visible = false
	markerIcon.Parent = marker
	markerText = Instance.new("TextLabel")
	markerText.AnchorPoint = Vector2.new(0.5, 0)
	markerText.Size = UDim2.fromOffset(160, 20)
	markerText.BackgroundTransparency = 1
	markerText.TextColor3 = Color3.new(1, 1, 1)
	markerText.TextStrokeTransparency = 0.4
	markerText.Font = Enum.Font.GothamMedium
	markerText.TextSize = 15
	markerText.Visible = false
	markerText.Parent = marker
	-- Подсказка посадки: крупная клавиша E посреди экрана.
	dockPrompt = Instance.new("Frame")
	dockPrompt.AnchorPoint = Vector2.new(0.5, 0.5)
	dockPrompt.Position = UDim2.fromScale(0.5, 0.42)
	dockPrompt.Size = UDim2.fromOffset(360, 200)
	dockPrompt.BackgroundTransparency = 1
	dockPrompt.Visible = false
	local key = Instance.new("TextLabel")
	key.AnchorPoint = Vector2.new(0.5, 0)
	key.Position = UDim2.fromScale(0.5, 0)
	key.Size = UDim2.fromOffset(120, 120)
	key.BackgroundColor3 = rgb(24, 26, 32)
	key.BackgroundTransparency = 0.15
	key.TextColor3 = Color3.new(1, 1, 1)
	key.Font = Enum.Font.GothamBold
	key.TextSize = 72
	key.Text = "E"
	local keyCorner = Instance.new("UICorner")
	keyCorner.CornerRadius = UDim.new(0, 16)
	keyCorner.Parent = key
	local keyStroke = Instance.new("UIStroke")
	keyStroke.Color = FIELD
	keyStroke.Thickness = 4
	keyStroke.Parent = key
	key.Parent = dockPrompt
	local caption = Instance.new("TextLabel")
	caption.AnchorPoint = Vector2.new(0.5, 0)
	caption.Position = UDim2.new(0.5, 0, 0, 132)
	caption.Size = UDim2.fromOffset(360, 40)
	caption.BackgroundTransparency = 1
	caption.TextColor3 = Color3.new(1, 1, 1)
	caption.TextStrokeTransparency = 0.3
	caption.Font = Enum.Font.GothamBold
	caption.TextSize = 30
	caption.Text = "Посадка на станцию"
	caption.Parent = dockPrompt
	dockPrompt.Parent = marker

	fade = Instance.new("Frame")
	fade.Size = UDim2.fromScale(1, 1)
	fade.BackgroundColor3 = Color3.new(0, 0, 0)
	fade.BackgroundTransparency = 1
	fade.ZIndex = 10
	fade.Parent = marker
	marker.Parent = player:WaitForChild("PlayerGui")
end

local function stationFrame(): FloatingOrigin.Frame
	local frame = FloatingOrigin.newFrame(StationOrbit.frame())
	-- Рамка плывёт каждый кадр: PlanetView не должен принимать это за скачок начала координат.
	;(frame :: any).continuous = true
	return frame
end

-- Появиться на станции: и при первом входе, и после смерти.
function Station.enter(at: CFrame?)
	local character = player.Character
	if not character then
		return
	end
	Station.inside = true
	frozen = nil
	Station.groundStale = true
	local frame = stationFrame()
	FloatingOrigin.follow(frame)
	model:PivotTo(CFrame.identity)
	setStationNear(true)
	placedIn = nil
	ship:place(frame, HANGAR_PAD)
	-- Сервер ставит персонажа на спавн на планете; переносим его на станцию, как только тело готово.
	task.spawn(function()
		local root = character:WaitForChild("HumanoidRootPart", 10) :: BasePart?
		if root and Station.inside and player.Character == character then
			root.AssemblyLinearVelocity = Vector3.zero
			character:PivotTo(at or SPAWN)
		end
	end)
end

-- Возрождение у своей базы на планете: станция остаётся на орбите там, где она сейчас.
function Station.away()
	Station.inside = false
	frozen = stationFrame()
	placedIn = nil
	departed = false
end

-- Корабль сел в ангар: на затемнении станция возвращается на орбиту, корабль — на площадку,
-- игрок — рядом с ним.
local function dock()
	docking = true
	task.spawn(function()
		for i = 1, 10 do
			fade.BackgroundTransparency = 1 - i / 10
			task.wait(0.03)
		end
		ship:setActive(false)
		Station.enter(HANGAR_EXIT)
		task.wait(0.25)
		for i = 1, 10 do
			fade.BackgroundTransparency = i / 10
			task.wait(0.03)
		end
		docking = false
	end)
end

-- Каждый кадр после физики, до полёта корабля.
function Station.update()
	if Station.inside then
		if ship.active then
			-- Сел в корабль: станция замирает здесь, игроки снова в настоящих координатах.
			Station.inside = false
			departed = false
			frozen = FloatingOrigin.current
			placedIn = frozen
			return
		end
		local frame = stationFrame()
		FloatingOrigin.follow(frame)
		ship:place(frame, HANGAR_PAD)
	elseif frozen then
		if placedIn ~= FloatingOrigin.current then
			placedIn = FloatingOrigin.current
			local pose = frozen:transformTo(FloatingOrigin.current)
			model:PivotTo(pose)
			setStationNear(pose.Position.Magnitude < 1800)
		end
		if ship.active and not docking then
			local p = frozen:toLocal(ship.x, ship.y, ship.z)
			local inHangar = p.X > HANGAR_MIN.X and p.X < HANGAR_MAX.X and p.Y > HANGAR_MIN.Y and p.Y < HANGAR_MAX.Y
				and p.Z > HANGAR_MIN.Z and p.Z < HANGAR_MAX.Z
			if not inHangar then
				departed = true
			elseif departed and ship.velocity.Magnitude < DOCK_SPEED then
				dock()
			end
		end
	end
	-- Посадка на E — в корабле, ближе DOCK_PROMPT_DISTANCE к станции, но только когда корабль уже
	-- вылетел из ангара: стоящему в ангаре садиться некуда.
	local canDock = false
	if not Station.inside and frozen and ship.active and departed and not docking then
		canDock = (frozen:toLocal(ship.x, ship.y, ship.z) - MARKER_POINT).Magnitude < DOCK_PROMPT_DISTANCE
	end
	dockContext.Enabled = canDock
	dockPrompt.Visible = canDock
end

-- Метка станции на экране: только вне станции и выше атмосферы.
-- Семнадцать ламп стоили ~3 мс видеокарты, а видно из одной точки три-пять. Свет дальней
-- лампы сквозь стены не проходит, так что гасим всё дальше LAMP_REACH.
local function updateLamps()
	local now = os.clock()
	if now - lampsCheckedAt < 0.25 then
		return
	end
	lampsCheckedAt = now
	local eye = Workspace.CurrentCamera.CFrame.Position
	for _, light in lamps do
		local at = light.Parent :: Attachment
		light.Enabled = (at.WorldPosition - eye).Magnitude < LAMP_REACH
	end
end

function Station.render(altitude: number, hidden: boolean)
	updateLamps()
	local show = not Station.inside and not hidden and altitude > MARKER_ALTITUDE
	if not show then
		markerIcon.Visible, markerText.Visible = false, false
		return
	end
	local camera = Workspace.CurrentCamera
	local target = model:GetPivot():PointToWorldSpace(MARKER_POINT)
	local view = camera.ViewportSize
	local point, onScreen = camera:WorldToViewportPoint(target)
	local screen = Vector2.new(point.X, point.Y)
	if not onScreen then
		-- За краем или за спиной: прижать к краю в сторону станции.
		local direction = camera.CFrame:VectorToObjectSpace(target - camera.CFrame.Position)
		local flat = Vector2.new(direction.X, -direction.Y)
		if flat.Magnitude < 1e-3 then flat = Vector2.new(0, 1) end
		-- Внизу — панель полёта (FlightHUD), значок держим выше неё.
		local top, bottom, side = 60, 180, 60
		local center = Vector2.new(view.X / 2, (top + view.Y - bottom) / 2)
		local half = Vector2.new(view.X / 2 - side, (view.Y - bottom - top) / 2)
		local scale = math.min(half.X / math.max(math.abs(flat.X), 1e-3), half.Y / math.max(math.abs(flat.Y), 1e-3))
		screen = center + flat * scale
	end
	local distance = (target - camera.CFrame.Position).Magnitude
	markerIcon.Position = UDim2.fromOffset(screen.X, screen.Y)
	markerText.Position = UDim2.fromOffset(screen.X, screen.Y + 16)
	markerText.Text = string.format("Станция · %.1f км", distance / 1000)
	markerIcon.Visible, markerText.Visible = true, true
end

-- Переход из локальных координат в оси станции (для CharacterSync): на станции — тождество, после
-- вылета — через застывшую станцию, пока до неё ближе SYNC_RANGE; дальше — nil.
local function link(): CFrame?
	if Station.inside then
		return CFrame.identity
	end
	if not frozen then
		return nil
	end
	local placed = frozen:transformTo(FloatingOrigin.current)
	if placed:PointToObjectSpace(Workspace.CurrentCamera.CFrame.Position).Magnitude > SYNC_RANGE then
		return nil
	end
	return placed:Inverse()
end

function Station.start(scout: Ship)
	ship = scout
	FloatingOrigin.stationSync = syncFrame
	FloatingOrigin.stationLink = link
	build()
	buildHud()
	dockContext = ReplicatedStorage:WaitForChild("Inputs"):WaitForChild("StationDock") :: InputContext
	local dockAction = dockContext:WaitForChild("Dock") :: InputAction
	dockAction.Pressed:Connect(function()
		if dockContext.Enabled and not Settings.mouseFree() and not docking then
			dock()
		end
	end)
	if player.Character then
		Station.enter()
	end
end

return Station
