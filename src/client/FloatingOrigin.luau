-- Плавающее начало координат, как FloatingOrigin.cs в Unity-проекте, и заодно плавающий «верх».
--
-- Roblox хранит позиции во float32, и в сотнях тысяч студов от нуля соседние числа отстоят на
-- сотые доли стада: физика и камера там дрожат. Поэтому настоящие координаты мира живут здесь,
-- в double, а локальная система, в которой Roblox считает и рисует, задана рамкой: где её ноль в
-- настоящих координатах и куда смотрят её оси. Как только персонаж уходит от нуля дальше
-- THRESHOLD, рамка переезжает к нему, а мир, персонаж и камера — в новую рамку, так что на
-- экране ничего не меняется.
--
-- Гравитация к центру планеты — тоже отсюда. Humanoid, камера и физика Roblox знают только
-- гравитацию вниз по -Y, поэтому при переезде рамка ещё и поворачивается: её Y встаёт по
-- вертикали планеты под персонажем. Пока он не ушёл на THRESHOLD, настоящая вертикаль
-- отклоняется от Y не больше чем на THRESHOLD / радиус — на нашей планете 0.6°, это не заметно.
--
-- Детей workspace.World от рамки к рамке не двигаем: при поворотах во float32 копилась бы
-- ошибка. Их ставим каждый раз заново из серверного положения, пересчитанного в double (в Unity
-- так делает WorldPosition).
--
-- Сдвиг — дело одного клиента, сервер о нём не знает. Других игроков каждый клиент ставит в
-- свою рамку сам, по их докладам в настоящих координатах (CharacterSync).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local PlanetSpec = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("PlanetSpec"))

-- Насколько персонаж может отойти от нуля до сдвига. Шаг float32 на 4096 студах — полтысячной
-- стада, отклонение вертикали на планете радиусом 400 км — меньше 0.6°.
local THRESHOLD = 4096

local player = Players.LocalPlayer

-- Рамка локальной системы: настоящая позиция её нуля и её оси X, Y, Z в настоящих координатах
-- (как столбцы CFrame: right, up, back). Рамка не меняется — при переезде появляется новая,
-- так что по ссылке видно, сменилась ли она.
local Frame = {}
Frame.__index = Frame

export type Frame = typeof(setmetatable(
	{} :: {
		x: number,
		y: number,
		z: number,
		rightX: number,
		rightY: number,
		rightZ: number,
		upX: number,
		upY: number,
		upZ: number,
		backX: number,
		backY: number,
		backZ: number,
	},
	Frame
))

-- Оси right и up — единичные и перпендикулярные; back = right × up, тройка правая, как у CFrame.
local function newFrame(
	x: number,
	y: number,
	z: number,
	rightX: number,
	rightY: number,
	rightZ: number,
	upX: number,
	upY: number,
	upZ: number
): Frame
	return setmetatable({
		x = x,
		y = y,
		z = z,
		rightX = rightX,
		rightY = rightY,
		rightZ = rightZ,
		upX = upX,
		upY = upY,
		upZ = upZ,
		backX = rightY * upZ - rightZ * upY,
		backY = rightZ * upX - rightX * upZ,
		backZ = rightX * upY - rightY * upX,
	}, Frame)
end

-- Настоящие координаты локальной точки.
function Frame.toReal(self: Frame, p: Vector3): (number, number, number)
	return self.x + self.rightX * p.X + self.upX * p.Y + self.backX * p.Z,
		self.y + self.rightY * p.X + self.upY * p.Y + self.backY * p.Z,
		self.z + self.rightZ * p.X + self.upZ * p.Y + self.backZ * p.Z
end

-- Локальное направление по настоящему.
function Frame.directionToLocal(self: Frame, x: number, y: number, z: number): Vector3
	return Vector3.new(
		x * self.rightX + y * self.rightY + z * self.rightZ,
		x * self.upX + y * self.upY + z * self.upZ,
		x * self.backX + y * self.backY + z * self.backZ
	)
end

-- Локальная точка по настоящим координатам. Разность — в double, и только потом во float32.
function Frame.toLocal(self: Frame, x: number, y: number, z: number): Vector3
	return self:directionToLocal(x - self.x, y - self.y, z - self.z)
end

-- Как локальные координаты этой рамки становятся координатами рамки to: через настоящие, в double.
function Frame.transformTo(self: Frame, to: Frame): CFrame
	return CFrame.fromMatrix(
		to:toLocal(self.x, self.y, self.z),
		to:directionToLocal(self.rightX, self.rightY, self.rightZ),
		to:directionToLocal(self.upX, self.upY, self.upZ),
		to:directionToLocal(self.backX, self.backY, self.backZ)
	)
end

-- Поворот из настоящих осей в локальные: для деталей, чья ориентация задана в настоящих.
function Frame.rotation(self: Frame): CFrame
	return CFrame.new(
		0,
		0,
		0,
		self.rightX,
		self.rightY,
		self.rightZ,
		self.upX,
		self.upY,
		self.upZ,
		self.backX,
		self.backY,
		self.backZ
	)
end

local FloatingOrigin = {}

FloatingOrigin.newFrame = newFrame

-- Стартовая рамка — над точкой спавна (PlanetSpec.spawnX..Z), с Y по вертикали планеты там:
-- локальный ноль там, где сервер ставит спавн, и локальные координаты совпадают с серверными.
-- Ось X — мировая X без составляющей вдоль вертикали.
local START = (function()
	local upX, upY, upZ = PlanetSpec.spawnX, PlanetSpec.spawnY, PlanetSpec.spawnZ
	local rightX, rightY, rightZ = 1 - upX * upX, -upX * upY, -upX * upZ
	local length = math.sqrt(rightX * rightX + rightY * rightY + rightZ * rightZ)
	local radius = PlanetSpec.radius
	return newFrame(
		PlanetSpec.centerX + upX * radius,
		PlanetSpec.centerY + upY * radius,
		PlanetSpec.centerZ + upZ * radius,
		rightX / length,
		rightY / length,
		rightZ / length,
		upX,
		upY,
		upZ
	)
end)()

FloatingOrigin.start = START
FloatingOrigin.current = START
-- Сколько раз переезжали — для отладки, как ShiftCount в Unity.
FloatingOrigin.shifts = 0

-- Серверное положение детей workspace.World (то есть в стартовой рамке) запоминаем в атрибуте
-- при первой встрече: до первого переезда клиент их не трогает. Атрибут, а не таблица: из слабой
-- таблицы Roblox теряет ключи-Instance, пока на них нет ссылок из Luau, а сильная держала бы
-- удалённые детали. Атрибут, поставленный клиентом, на сервер не уходит.
local PIVOT_ATTRIBUTE = "ServerPivot"

local function placeWorld(frame: Frame)
	local world = Workspace:FindFirstChild("World")
	if not world then
		return
	end
	local rotation = frame:rotation() * START:rotation():Inverse()
	for _, child in world:GetChildren() do
		if child:IsA("PVInstance") then
			local pivot = child:GetAttribute(PIVOT_ATTRIBUTE)
			if typeof(pivot) ~= "CFrame" then
				pivot = child:GetPivot()
				child:SetAttribute(PIVOT_ATTRIBUTE, pivot)
			end
			-- Стартовая рамка без поворота: серверная ориентация и есть настоящая.
			local x, y, z = START:toReal(pivot.Position)
			child:PivotTo(CFrame.new(frame:toLocal(x, y, z)) * rotation * pivot.Rotation)
		end
	end
end

-- Перейти в рамку frame. Мир ставится в неё заново; персонажа и камеру, если moveCharacter,
-- переносим тем же движением, что и всё остальное, — тогда на экране ничего не дёргается.
local function moveTo(frame: Frame, moveCharacter: boolean)
	local character = player.Character
	if moveCharacter and character then
		local transform = FloatingOrigin.current:transformTo(frame)
		character:PivotTo(transform * character:GetPivot())
		local root = character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if root then
			root.AssemblyLinearVelocity = transform:VectorToWorldSpace(root.AssemblyLinearVelocity)
			root.AssemblyAngularVelocity = transform:VectorToWorldSpace(root.AssemblyAngularVelocity)
		end
		-- Штатная камера каждый кадр берёт направление взгляда из camera.CFrame: повернём его
		-- вместе с миром, иначе горизонт при переезде чуть дёрнется.
		local camera = Workspace.CurrentCamera
		camera.CFrame = transform * camera.CFrame
		camera.Focus = transform * camera.Focus
	end
	FloatingOrigin.current = frame
	FloatingOrigin.shifts += 1
	placeWorld(frame)
end

-- Рамка с нулём там, где локально стоит focus, и с Y по вертикали планеты в этой точке.
local function frameAt(x: number, y: number, z: number): Frame
	local frame = FloatingOrigin.current

	local upX, upY, upZ = x - PlanetSpec.centerX, y - PlanetSpec.centerY, z - PlanetSpec.centerZ
	local length = math.sqrt(upX * upX + upY * upY + upZ * upZ)
	upX, upY, upZ = upX / length, upY / length, upZ / length

	-- Новый X — прежний без составляющей вдоль нового Y: рамка поворачивается на тот же малый
	-- угол, что и вертикаль, а оси заново выравниваются и не расползаются от ошибок округления.
	local rightX, rightY, rightZ = frame.rightX, frame.rightY, frame.rightZ
	local along = rightX * upX + rightY * upY + rightZ * upZ
	rightX, rightY, rightZ = rightX - along * upX, rightY - along * upY, rightZ - along * upZ
	-- Parallel transport the previous tangent. Only a remote teleport can
	-- make it parallel to up; in that case recover it from the back axis.
	if rightX*rightX + rightY*rightY + rightZ*rightZ < 1e-12 then
		rightX, rightY, rightZ = upY*frame.backZ-upZ*frame.backY,
			upZ*frame.backX-upX*frame.backZ, upX*frame.backY-upY*frame.backX
	end
	length = math.sqrt(rightX * rightX + rightY * rightY + rightZ * rightZ)

	return newFrame(x, y, z, rightX / length, rightY / length, rightZ / length, upX, upY, upZ)
end

-- Каждый кадр после физики: не пора ли переехать в новую рамку.
function FloatingOrigin.update(focus: Vector3)
	-- Сравнения так, чтобы NaN (если физика взорвалась) не увёл рамку в никуда.
	if focus.Magnitude > THRESHOLD then
		moveTo(frameAt(FloatingOrigin.current:toReal(focus)), true)
	end
end

-- Новый персонаж появляется на спавне в координатах сервера, то есть в стартовой рамке.
-- Возвращаем к ней мир; самого персонажа не трогаем — он уже там, где надо.
-- Flight position stays in three doubles; rotation and velocity stay in
-- planet axes. Reproject all four consumers before yielding to the renderer.
function FloatingOrigin.followShip(x: number, y: number, z: number): Frame
	local p = FloatingOrigin.current:toLocal(x,y,z)
	if p.Magnitude > THRESHOLD or p.Y < -340 then
		local nextFrame = frameAt(x,y,z)
		-- On descent put the origin below the craft. This keeps local Y
		-- above the destruction plane for another ~3.7 km at full boost.
		if p.Y < -340 then
			local lead = 3392
			nextFrame.x -= nextFrame.upX*lead
			nextFrame.y -= nextFrame.upY*lead
			nextFrame.z -= nextFrame.upZ*lead
		end
		moveTo(nextFrame, true)
	end
	return FloatingOrigin.current
end

-- Перейти в рамку с нулём в настоящей точке (x, y, z) и Y по вертикали там: возрождение у базы.
-- Персонажа не трогаем — его ставит вызывающий.
function FloatingOrigin.jump(x: number, y: number, z: number): Frame
	moveTo(frameAt(x, y, z), false)
	return FloatingOrigin.current
end

-- На станции (client/Station) рамка каждый кадр следует за станцией: та неподвижна вокруг
-- персонажа, а планета под ней поворачивается. Персонажа не двигаем, мир ставим заново.
function FloatingOrigin.follow(frame: Frame)
	FloatingOrigin.current = frame
	placeWorld(frame)
end

-- Как докладывать и ставить игроков у станции (CharacterSync). Станция летит около километра в
-- секунду, а кто вылетел, у того она застыла: в настоящих координатах игроки у станции видели бы
-- друг друга в разных местах. Поэтому рядом со станцией все считают относительно неё.
-- stationSync — общая для всех неподвижная рамка (станция в начале суток), в ней доклад;
-- stationLink() — переход из локальных координат в оси станции или nil, если станция далеко.
FloatingOrigin.stationSync = nil :: Frame?
FloatingOrigin.stationLink = nil :: (() -> CFrame?)?

function FloatingOrigin.reset()
	if FloatingOrigin.current ~= START then
		moveTo(START, false)
	end
end

return FloatingOrigin
