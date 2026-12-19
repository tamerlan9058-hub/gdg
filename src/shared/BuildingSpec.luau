-- Сетка лежит в касательной плоскости у флага. Оба игрока и сервер получают одну
-- и ту же клетку, даже если начала координат у игроков давно разъехались.

local Planet = require(script.Parent.PlanetSpec)
local Relief = require(script.Parent.PlanetRelief)
local Territory = require(script.Parent.TerritorySpec)

export type Piece = {
	id: number, owner: number, kind: string,
	x: number, y: number, z: number,
	rotation: CFrame,
	open: boolean?,
	host: number?,
	-- Генератор кислорода (server/PowerGrid): лёд в баке и уровень купола.
	ice: number?,
	level: number?,
}

-- Цена: пары { предмет, штук } в порядке показа.
export type Cost = { { any } }
type Definition = { name: string, cost: Cost, size: Vector3, offset: Vector3 }

local Spec = {}
-- Клетка и высота стены, студы. Клетка вдвое больше прежней (было 4 × 8), высота — в полтора
-- раза: дверь остаётся по росту.
local GRID, HEIGHT = 8, 12
Spec.GRID, Spec.HEIGHT = GRID, HEIGHT
local EDGE = Vector3.new(0, HEIGHT / 2, -GRID / 2)
local PANEL = Vector3.new(GRID, HEIGHT, 0.36)

Spec.RANGE = 22
Spec.MAX_CELL = math.ceil(Territory.RADIUS / GRID) + 1
Spec.walls = { Wall=true, Window=true, Door=true }
Spec.roofs = { Roof=true, Skylight=true }
Spec.mounted = { WallLamp=true, CeilingLamp=true, Railing=true }
Spec.lights = { StreetLamp=true, WallLamp=true, CeilingLamp=true }
Spec.STAIR_RUN, Spec.STAIR_RISE = GRID*2-.44, HEIGHT+.4
-- Стоят на грунте или на полу, как пол, опора им не нужна. Подключаются проводами.
local function device(height: number, width: number): (Vector3, Vector3)
	return Vector3.new(width, height, width), Vector3.new(0, height / 2, 0)
end
local solarSize, solarOffset = device(4, 7)
local batterySize, batteryOffset = device(5, 4)
local generatorSize, generatorOffset = device(7, 6.5)
Spec.defs = {
	Floor = { name = "Пол", cost = { { "Metal", 4 } }, size = Vector3.new(GRID, 1.6, GRID), offset = Vector3.new(0, -0.8, 0) },
	Window = { name = "Стена с окном", cost = { {"Metal",4}, {"Silicon",2} }, size = PANEL, offset = EDGE },
	Skylight = { name = "Стеклянная крыша", cost = { {"Metal",3}, {"Silicon",3} }, size = Vector3.new(GRID,.4,GRID), offset = Vector3.new(0,HEIGHT+.2,0) },
	Stairs = { name = "Лестница", cost = { {"Metal",7} }, size = Vector3.new(5.6,Spec.STAIR_RISE,Spec.STAIR_RUN), offset = Vector3.new(0,Spec.STAIR_RISE/2,-GRID/2) },
	Railing = { name = "Перила", cost = { {"Metal",2} }, size = Vector3.new(GRID,3.1,.24), offset = Vector3.zero },
	WallLamp = { name = "Бра", cost = { {"Metal",1},{"Copper",1} }, size = Vector3.new(1.42,1.7,.64), offset = Vector3.zero },
	CeilingLamp = { name = "Плафон", cost = { {"Metal",2},{"Copper",1} }, size = Vector3.new(3.6,.5,1.5), offset = Vector3.zero },
	StreetLamp = { name = "Уличный фонарь", cost = { {"Metal",3},{"Copper",1} }, size = Vector3.new(1.6,8,1.6), offset = Vector3.new(0,4,0) },
	Wall = { name = "Стена", cost = { { "Metal", 6 } }, size = PANEL, offset = EDGE },
	Door = { name = "Дверь", cost = { { "Metal", 8 } }, size = PANEL, offset = EDGE },
	Roof = { name = "Крыша", cost = { { "Metal", 4 } }, size = Vector3.new(GRID, 0.4, GRID), offset = Vector3.new(0, HEIGHT + 0.2, 0) },
	Turret = { name = "Турель", cost = { {"Metal",10}, {"Copper",4}, {"Silicon",2} }, size = Vector3.new(5,6,5), offset = Vector3.new(0,3,0) },
	Solar = { name = "Солнечная панель", cost = { { "Metal", 6 }, { "Silicon", 4 }, { "Copper", 2 } }, size = solarSize, offset = solarOffset },
	Battery = { name = "Батарея", cost = { { "Metal", 8 }, { "Lithium", 4 }, { "Copper", 2 } }, size = batterySize, offset = batteryOffset },
	Generator = { name = "Генератор O₂", cost = { { "Metal", 20 }, { "Copper", 8 } }, size = generatorSize, offset = generatorOffset },
	Chest = { name = "Сундук", cost = { { "Metal", 10 } }, size = Vector3.new(4, 2.6, 2.6), offset = Vector3.new(0, 1.3, 0) },
} :: { [string]: Definition }
-- Провод не деталь сетки: он соединяет две детали, его цена — за штуку (server/Buildings).
Spec.WIRE = { name = "Провод", cost = { { "Copper", 1 } } :: Cost, length = 30 }
Spec.devices = { Turret=true, Solar=true, Battery=true, Generator=true, StreetLamp=true, Chest=true }
-- Ячеек в сундуке (server/Chests, client/ChestView).
Spec.CHEST_SLOTS = 18

-- Разделы меню чертежа (client/BuildingMenu) и пара строк о каждой детали.
Spec.sections = {
	{ name = "Дом", icon = "Window", kinds = { "Floor", "Wall", "Window", "Door", "Roof", "Skylight" } },
	{ name = "Терраса", icon = "Stairs", kinds = { "Stairs", "Railing" } },
	{ name = "Энергия и O₂", icon = "Battery", kinds = { "Solar", "Battery", "Wire", "Generator", "Turret" } },
	{ name = "Освещение", icon = "StreetLamp", kinds = { "WallLamp", "CeilingLamp", "StreetLamp" } },
	{ name = "Хранение", icon = "Chest", kinds = { "Chest" } },
}
Spec.order = {}
for _, section in Spec.sections do
	for _,kind in section.kinds do table.insert(Spec.order,kind) end
end
Spec.about = {
	Floor = "Основа дома. Сначала поставь пол, затем стены по краям.",
	Wall = "Наведи на край пола. Стена держит крышу и бра.",
	Window = "Панорамное окно из кремния. Держит крышу, как обычная стена.",
	Door = "Открывается сама, когда подходишь. Ставь на край пола.",
	Roof = "Ночью светится от сети. Соседние крыши передают ток.",
	Skylight = "Пропускает дневной свет и проводит ток. Снизу можно повесить плафон.",
	Stairs = "Подъём на крышу. Оставь 2 клетки перед домом. Поворот — R.",
	Railing = "Наведи на край пола или крыши, чтобы оградить террасу.",
	Turret = "Подключи проводом к батарее. Ночью сама стреляет по монстрам.",
	Solar = "Две панели заряжают батарею днём и питают генератор.",
	Battery = "Полного заряда хватает на 40 мин для одного генератора без солнца.",
	Wire = "Нажми на два прибора, чтобы соединить их. Длина до 30 м.",
	Generator = "Для воздуха нужны ток и лёд. Ксено увеличивает купол.",
	WallLamp = "Наведи на стену и подключи провод. Включается в сумерках.",
	CeilingLamp = "Крепится к крыше. Получает ток от неё или по проводу.",
	StreetLamp = "Ставь на грунт или пол. Подключи провод, чтобы ночью было светло.",
	Chest = "18 ячеек для ресурсов. Открывается на E, открыть могут и союзники.",
}
Spec.need = { WallLamp="Наведи на стену", CeilingLamp="Наведи на крышу", Railing="Наведи на край пола или крыши" }

-- Своё ломают без потерь: можно спокойно перестраивать базу.
function Spec.refund(kind: string): Cost
	return if kind == "Wire" then Spec.WIRE.cost else Spec.defs[kind].cost
end

local function axes(flag: Territory.Flag): CFrame
	local up = Vector3.new(flag.x - Planet.centerX, flag.y - Planet.centerY, flag.z - Planet.centerZ).Unit
	local along = if math.abs(up.X) < 0.99 then Vector3.xAxis else Vector3.zAxis
	return CFrame.fromMatrix(Vector3.zero, (along - up * along:Dot(up)).Unit, up)
end

-- Номер клетки и сторона, к которой точка ближе: 0 — край −Z, 1 — −X, 2 — +Z, 3 — +X.
-- Это тот же поворот, с которым стена встаёт на этот край.
function Spec.cell(flag: Territory.Flag, x: number, y: number, z: number): (number, number, number)
	local p = axes(flag):VectorToObjectSpace(Vector3.new(x - flag.x, y - flag.y, z - flag.z))
	local ix, iz = math.round(p.X / GRID), math.round(p.Z / GRID)
	local ox, oz = p.X / GRID - ix, p.Z / GRID - iz
	local side = if math.abs(ox) > math.abs(oz) then (if ox < 0 then 1 else 3) else (if oz < 0 then 0 else 2)
	return ix, iz, side
end

-- Соседняя клетка за краем side.
function Spec.neighbor(ix: number, iz: number, side: number): (number, number)
	if side == 0 then
		return ix, iz - 1
	elseif side == 1 then
		return ix - 1, iz
	elseif side == 2 then
		return ix, iz + 1
	end
	return ix + 1, iz
end

-- Клиент выбирает клетку и сторону. Высоту, оси и размеры в запрос не берём.
function Spec.piece(flag: Territory.Flag, ix: number, iz: number, kind: string, turn: number): Piece
	local basis = axes(flag)
	local offset = basis * Vector3.new(ix * GRID, 0, iz * GRID)
	local x, y, z = flag.x + offset.X, flag.y + offset.Y, flag.z + offset.Z
	local dx, dy, dz = x - Planet.centerX, y - Planet.centerY, z - Planet.centerZ
	local r = math.sqrt(dx * dx + dy * dy + dz * dz)
	local ground = Planet.radius + Relief.height(dx / r, dy / r, dz / r, 0) - r
	-- На небольших неровностях пол остаётся ровным, а его низ утоплен в грунт.
	-- На склоне получаются ступени в один студ. У всех деталей клетки один уровень.
	local rotation = basis * CFrame.Angles(0, turn * math.pi / 2, 0)
	local level = if math.abs(ground) <= 1 then 1 else math.round(ground)+.8
	local delta = basis.UpVector * level + rotation * Spec.defs[kind].offset
	return {
		id = 0, owner = 0, kind = kind, rotation = rotation,
		x = x + delta.X, y = y + delta.Y, z = z + delta.Z,
	}
end

-- Центр видимой сферы совпадает с центром кислородной зоны на уровне основания.
function Spec.domeCenter(piece: Piece): (number,number,number)
	local d = piece.rotation.UpVector * (Spec.defs.Generator.size.Y / 2)
	return piece.x-d.X, piece.y-d.Y, piece.z-d.Z
end

-- Координаты навесных деталей вычисляются заново и на сервере. Клиент
-- передаёт только номер опоры и сторону, без свободного CFrame.
function Spec.mount(kind: string, base: Piece?, side: number): Piece?
	if not base then return nil end
	local rotation = base.rotation
	local d
	if kind=="WallLamp" and Spec.walls[base.kind] then
		if side~=0 and side~=2 then return nil end
		rotation *= CFrame.Angles(0,side*math.pi/2,0)
		d = rotation * Vector3.new(0,if base.kind=="Door" then 5.1 else 3.68,-.51)
	elseif kind=="CeilingLamp" and Spec.roofs[base.kind] then
		d = rotation * Vector3.new(0,-.45,0)
		rotation *= CFrame.Angles(0,side*math.pi/2,0)
	elseif kind=="Railing" and (Spec.roofs[base.kind] or base.kind=="Floor") then
		rotation *= CFrame.Angles(0,side*math.pi/2,0)
		d = rotation * Vector3.new(0,(if base.kind=="Floor" then .8 else .2)+1.55,-GRID/2)
	else
		return nil
	end
	return {id=0,owner=0,kind=kind,host=base.id,rotation=rotation,x=base.x+d.X,y=base.y+d.Y,z=base.z+d.Z}
end

function Spec.distanceSquared(piece: Piece, x: number, y: number, z: number): number
	local dx, dy, dz = piece.x - x, piece.y - y, piece.z - z
	return dx * dx + dy * dy + dz * dz
end

-- Места стыка панелей в углу могут касаться. Проём даже открытой двери занят целиком.
local function halfSize(kind: string): Vector3
	local size = Spec.defs[kind].size
	if Spec.walls[kind] or kind=="Railing" then
		return Vector3.new(size.X - size.Z, size.Y, size.Z) / 2
	end
	return size / 2
end

-- В пересечении двух участков сетки могут быть повёрнуты друг относительно друга.
-- Проверяем проекции на оси обеих деталей, не сравниваем номера клеток разных флагов.
local function separated(a: Piece, b: Piece, delta: Vector3): boolean
	local half, other = halfSize(a.kind), halfSize(b.kind)
	local p = a.rotation:VectorToObjectSpace(delta):Abs()
	local rot = a.rotation:ToObjectSpace(b.rotation)
	local reach = half + rot.RightVector:Abs() * other.X + rot.UpVector:Abs() * other.Y + rot.LookVector:Abs() * other.Z
	return p.X >= reach.X - 0.01 or p.Y >= reach.Y - 0.01 or p.Z >= reach.Z - 0.01
end

function Spec.occupied(piece: Piece, pieces: { [number]: Piece }): boolean
	for _, other in pieces do
		-- Дальше двух клеток детали не пересекутся.
		if Spec.distanceSquared(piece, other.x, other.y, other.z) > (3 * GRID) ^ 2 then
			continue
		end
		local delta = Vector3.new(other.x - piece.x, other.y - piece.y, other.z - piece.z)
		if not separated(piece, other, delta) and not separated(other, piece, delta) then
			return true
		end
	end
	return false
end

-- На сервере нет местных моделей. Сравниваем с местом мачты или тела в осях детали.
function Spec.touches(piece: Piece, x: number, y: number, z: number, radius: number, height: number): boolean
	local p = piece.rotation:VectorToObjectSpace(Vector3.new(x - piece.x, y - piece.y, z - piece.z))
	local half = Spec.defs[piece.kind].size / 2
	return math.abs(p.X) < half.X + radius and math.abs(p.Z) < half.Z + radius
		and math.abs(p.Y) < half.Y + height / 2
end

function Spec.blocksFlag(piece: Piece, flags: { [number]: Territory.Flag }): boolean
	for _, flag in flags do
		local up = piece.rotation.UpVector * 3.5
		if Spec.touches(piece, flag.x + up.X, flag.y + up.Y, flag.z + up.Z, 0.33, 7.4) then
			return true
		end
	end
	return false
end

-- Опора. Пол лежит на грунте. Стена и дверь стоят на краю пола. Крыша лежит на стене
-- под своим краем или на соседней крыше, но не дальше ROOF_REACH клеток от стены.
-- Сравниваем места, а не номера клеток: соседние участки могут быть от разных флагов.
local ROOF_REACH = 2
-- Запас по высоте: соседние клетки на склоне отличаются на студ.
local STEP = 1.5

local function inside(base: Piece, x: number, y: number, z: number): Vector3
	return base.rotation:VectorToObjectSpace(Vector3.new(x - base.x, y - base.y, z - base.z))
end

-- Середина нижнего (side = −1) или верхнего (side = 1) торца стены.
local function rim(wall: Piece, side: number): Vector3
	local up = wall.rotation.UpVector * (side * HEIGHT / 2)
	return Vector3.new(wall.x + up.X, wall.y + up.Y, wall.z + up.Z)
end

-- Точка на плите или у её края; level — высота грани плиты над её центром.
local function onSlab(slab: Piece, point: Vector3, level: number): boolean
	if Spec.distanceSquared(slab, point.X, point.Y, point.Z) > GRID ^ 2 then
		return false
	end
	local p = inside(slab, point.X, point.Y, point.Z)
	local reach = GRID / 2 + 0.5
	return math.abs(p.X) <= reach and math.abs(p.Z) <= reach and math.abs(p.Y - level) <= STEP
end

-- Соседние крыши: клетка рядом по стороне, не по диагонали. Держат друг друга и делят свет.
function Spec.roofsTouch(a: Piece, b: Piece): boolean
	local p = inside(a, b.x, b.y, b.z)
	local ax, az = math.abs(p.X), math.abs(p.Z)
	return math.abs(p.Y) <= STEP and math.max(ax, az) <= GRID + 0.5 and math.min(ax, az) <= 0.5
end

-- Куда цепляется провод: верх прибора или середина потолка под крышей.
function Spec.socket(piece: Piece): Vector3
	local up = piece.rotation.UpVector
	local lift = if piece.kind == "Turret" then -1.6 elseif Spec.roofs[piece.kind] then -.4 elseif Spec.lights[piece.kind] then (if piece.kind=="StreetLamp" then -2.5 else 0) else Spec.defs[piece.kind].size.Y/2-.3
	return Vector3.new(piece.x, piece.y, piece.z) + up * lift
end

-- К чему тянут провод.
Spec.wired = { Turret=true, Solar=true, Battery=true, Generator=true, Roof=true, Skylight=true, StreetLamp=true, CeilingLamp=true, WallLamp=true }

-- Детали без опоры: номера в pieces.
function Spec.unsupported(pieces: { [number]: Piece }): { number }
	local held: { [Piece]: boolean } = {}
	local walls, roofs = {}, {}
	for _, piece in pieces do
		if piece.kind=="Floor" or piece.kind=="Stairs" or Spec.devices[piece.kind] then
			held[piece] = true
		elseif Spec.roofs[piece.kind] then
			table.insert(roofs, piece)
		elseif Spec.walls[piece.kind] then
			table.insert(walls, piece)
		end
	end
	for _, wall in walls do
		local foot = rim(wall, -1)
		for _, floor in pieces do
			if floor.kind == "Floor" and onSlab(floor, foot, 0.8) then
				held[wall] = true
				break
			end
		end
	end
	local frontier = {}
	for _, roof in roofs do
		for _, wall in walls do
			if held[wall] and onSlab(roof, rim(wall, 1), -0.2) then
				held[roof] = true
				table.insert(frontier, roof)
				break
			end
		end
	end
	for _ = 1, ROOF_REACH do
		local reached = {}
		for _, roof in roofs do
			if held[roof] then
				continue
			end
			for _, base in frontier do
				if Spec.roofsTouch(base, roof) then
					held[roof] = true
					table.insert(reached, roof)
					break
				end
			end
		end
		frontier = reached
	end
	for _,piece in pieces do
		if piece.host and pieces[piece.host] and held[pieces[piece.host]] then held[piece]=true end
	end
	local fallen = {}
	for id, piece in pieces do
		if not held[piece] then
			table.insert(fallen, id)
		end
	end
	return fallen
end

-- Встанет ли новая деталь (ещё без номера) на то, что уже построено.
function Spec.supported(piece: Piece, pieces: { [number]: Piece }): boolean
	if piece.kind=="Floor" or piece.kind=="Stairs" or Spec.devices[piece.kind] then
		return true
	end
	if Spec.mounted[piece.kind] then return piece.host~=nil and pieces[piece.host]~=nil end
	local all = table.clone(pieces)
	all[0] = piece
	return table.find(Spec.unsupported(all), 0) == nil
end

return Spec
