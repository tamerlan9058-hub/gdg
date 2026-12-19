-- Одна модель для построенной детали, призрака и картинки в меню. Начало модели —
-- центр объёма, который проверяет сервер, даже у открытой двери.
-- Здесь же провода, купол генератора и то, как детали показывают состояние сети.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Spec = require(Shared:WaitForChild("BuildingSpec"))
local Power = require(Shared:WaitForChild("PowerSpec"))
local Planet = require(Shared:WaitForChild("PlanetSpec"))
local Relief = require(Shared:WaitForChild("PlanetRelief"))
local FloatingOrigin = require(script.Parent.FloatingOrigin)

local rgb = Color3.fromRGB
local STEEL, LIGHT, DARK = rgb(100, 116, 128), rgb(208, 216, 218), rgb(42, 52, 62)
local COPPER, ICE = rgb(215, 100, 48), rgb(132, 226, 251)
local CELL, GOOD, LOW, BAD = rgb(28, 44, 92), rgb(84, 230, 120), rgb(255, 190, 80), rgb(235, 70, 60)
local DRAW_RANGE = 8000
local SLIDE = TweenInfo.new(0.28, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

export type Wire = { id: number, a: number, b: number, owner: number }
-- Состояние детали в сети (server/PowerGrid).
export type State = Power.State
local details = require(script.Parent.BaseDetails)
local FX = require(script.Parent.ActionEffects)
local generatorPrompt = require(script.Parent.GeneratorPrompts)
local View = {}
local focused: number? = nil
local folder = Instance.new("Folder")
folder.Name = "Buildings"
folder.Parent = workspace

local models: { [number]: Model } = {}
local placedIn: FloatingOrigin.Frame? = nil
local moving: { [Model]: Tween } = {}
local states: { [number]: State } = {}
local domes: { [number]: Model } = {}
local cables: { [number]: Part } = {}
local wires: { [number]: Wire } = {}
local known: { [number]: Spec.Piece } = {}

-- Кнопки генератора (лёд, улучшение) обрабатывает client/Buildings.
View.onPrompt = nil :: ((id: number, action: string) -> ())?
-- Открыть сундук (client/ChestView).
View.onChest = nil :: ((id: number) -> ())?

function View.make(kind: string, ghost: boolean): Model
	local model = Instance.new("Model")
	model.Name = kind
	-- Стены, пол и крыша нарисованы под клетку 4 × 8 и растянуты под настоящую (BuildingSpec):
	-- у пола и крыши — по ширине, у стены и двери — по ширине и высоте; толщина прежняя.
	-- Приборы нарисованы сразу в студах.
	local flat = kind == "Floor" or kind == "Roof"
	local k = if flat then Vector3.new(Spec.GRID / 4, 1, Spec.GRID / 4)
		elseif kind == "Wall" or kind == "Door" then Vector3.new(Spec.GRID / 4, Spec.HEIGHT / 8, 1)
		else Vector3.one
	local function part(name: string, size: Vector3, position: Vector3, color: Color3, solid: boolean?, lit: boolean?): Part
		local p = Instance.new("Part")
		p.Name, p.Size, p.Position, p.Color = name, size * k, position * k, color
		-- Над уже занятой клеткой две одинаковые поверхности иначе мерцают.
		if ghost then
			p.Size += Vector3.one * 0.045
		end
		p.Material = if ghost or lit then Enum.Material.Neon else Enum.Material.Metal
		p.Anchored, p.CanTouch = true, false
		p.CanCollide, p.CanQuery = not ghost and solid == true, not ghost
		p.CastShadow = not ghost and not lit
		p.Transparency = if ghost then 0.6 else 0
		p.Parent = model
		return p
	end

	if kind == "Floor" or kind == "Roof" then
		local size = Spec.defs[kind].size
		local floor = kind == "Floor"
		part("Slab", size / k, Vector3.zero, DARK, true)
		local side = if floor then 1 else -1
		local y = side * (size.Y / 2 + 0.012)
		part("Panel", Vector3.new(3.84, 0.024, 3.84), Vector3.new(0, y, 0), if floor then STEEL else LIGHT)
		part("Stripe", Vector3.new(2.75, 0.03, 0.12), Vector3.new(0, y + side * 0.02, -1.57), if floor then COPPER else ICE, false, not floor)
		if floor then
			part("Skirt",Vector3.new(3.96,1.4,3.96),Vector3.new(0,-1.49,0),DARK)
		end
		if not ghost and not floor then
			-- Тонкие стены не держат рассеянный свет снаружи (он считается крупными вокселями),
			-- и без своей лампы комната пятнистая и рыжая. Без теней: на базе их были бы десятки.
			-- Горит, пока у крыши есть ток (View.power).
			local lamp = Instance.new("Attachment")
			lamp.Name = "Lamp"
			lamp.Position = Vector3.new(0, -1.2, 0)
			lamp.Parent = model:FindFirstChild("Slab")
			local light = Instance.new("PointLight")
			light.Color, light.Brightness, light.Range, light.Shadows = rgb(225, 236, 255), .76, 13, false
			light.Enabled = false
			light.Parent = lamp
		end
		if ghost and not floor then
			-- Вблизи потолок выше поля зрения. Обводка показывает клетку и внизу.
			for _, s in { -1, 1 } do
				part("Guide", Vector3.new(4, 0.04, 0.04), Vector3.new(0, -(Spec.HEIGHT + 0.1), s * 1.98), ICE)
				part("Guide", Vector3.new(0.04, 0.04, 4), Vector3.new(s * 1.98, -(Spec.HEIGHT + 0.1), 0), ICE)
				for _, t in { -1, 1 } do
					part("Guide", Vector3.new(0.02, Spec.HEIGHT, 0.02), Vector3.new(s * 1.98, -(Spec.HEIGHT / 2 + 0.1), t * 1.98), ICE)
				end
			end
		end
	elseif kind == "Wall" then
		part("Panel", Spec.defs[kind].size / k, Vector3.zero, LIGHT, true)
		for _, side in { -1, 1 } do
			part("Rib", Vector3.new(0.18, 8, 0.39), Vector3.new(1.85 * side, 0, 0), STEEL)
		end
		-- Цоколь уходит в грунт и там, где пол ещё не положили. Над полом — узкая полоса.
		part("Base", Vector3.new(3.54, 1.6, 0.38), Vector3.new(0, -4.57, 0), DARK)
		part("Stripe", Vector3.new(3.54, 0.24, 0.38), Vector3.new(0, 0.92, 0), COPPER)
	elseif kind == "Door" then
		for _, side in { -1, 1 } do
			part("Jamb", Vector3.new(0.3, 8.5, 0.36), Vector3.new(1.85 * side, -1.25, 0), LIGHT, true)
		end
		part("Header", Vector3.new(4, 1, 0.36), Vector3.new(0, 3.5, 0), DARK, true)
		part("Indicator", Vector3.new(2.1, 0.13, 0.38), Vector3.new(0, 3.5, 0), ICE, false, true)
		part("Shutter", Vector3.new(3.4, 7, 0.24), Vector3.new(0, -0.5, 0), STEEL, true)
	elseif kind == "Solar" then
		-- Начало на высоте 2 над полом: опора уходит в грунт, лист наклонён к небу.
		part("Foot", Vector3.new(2.4, 1.8, 2.4), Vector3.new(0, -2.3, 0), DARK, true)
		part("Post", Vector3.new(0.6, 2.8, 0.6), Vector3.new(0, -0.4, 0), STEEL, true)
		part("Indicator", Vector3.new(0.3, 0.3, 0.3), Vector3.new(0, -0.6, -0.4), BAD, false, true)
		local tilt = CFrame.new(0, 1.1, 0) * CFrame.Angles(math.rad(-20), 0, 0)
		local sheet = part("Sheet", Vector3.new(6.8, 0.2, 5.2), Vector3.zero, CELL, true)
		sheet.CFrame = tilt
		sheet.Reflectance = if ghost then 0 else 0.25
		local frame = part("Frame", Vector3.new(7, 0.16, 5.4), Vector3.zero, LIGHT)
		frame.CFrame = tilt * CFrame.new(0, -0.05, 0)
		for _, x in { -1.7, 0, 1.7 } do
			part("Line", Vector3.new(0.06, 0.04, 5.1), Vector3.zero, STEEL).CFrame = tilt * CFrame.new(x, 0.11, 0)
		end
	elseif kind == "Battery" then
		-- Начало на высоте 2,5 над полом. Полоса спереди — заряд.
		part("Plinth", Vector3.new(3.8, 1.4, 3.8), Vector3.new(0, -2.6, 0), DARK, true)
		part("Body", Vector3.new(3.4, 4.2, 3.4), Vector3.new(0, -0.1, 0), LIGHT, true)
		part("Cap", Vector3.new(3.6, 0.4, 3.6), Vector3.new(0, 2.1, 0), DARK)
		part("Terminal", Vector3.new(0.5, 0.5, 0.5), Vector3.new(0.9, 2.5, 0), COPPER)
		part("Slot", Vector3.new(0.9, 3.4, 0.06), Vector3.new(0, -0.1, -1.72), DARK)
		part("Charge", Vector3.new(0.6, 3.2, 0.08), Vector3.new(0, -0.1, -1.74), GOOD, false, true)
	elseif kind == "Generator" then
		-- Начало на высоте 3,5 над полом. Окно спереди — лёд в баке, огонь сверху — работа.
		part("Base", Vector3.new(6.5, 1.4, 6.5), Vector3.new(0, -3.2, 0), DARK, true)
		part("Tank", Vector3.new(4.6, 4.4, 4.6), Vector3.new(0, -0.3, 0), LIGHT, true)
		for _, x in { -1, 1 } do
			part("Pipe", Vector3.new(0.5, 3.6, 0.5), Vector3.new(2.6 * x, -0.8, 1.6), COPPER)
		end
		part("Window", Vector3.new(2.2, 3, 0.06), Vector3.new(0, -0.4, -2.32), DARK)
		part("Ice", Vector3.new(1.9, 2.8, 0.08), Vector3.new(0, -0.4, -2.34), ICE, false, true)
		local bulb = part("Bulb", Vector3.new(3.4, 3.4, 3.4), Vector3.new(0, 1.9, 0), ICE)
		bulb.Shape = Enum.PartType.Ball
		bulb.Material = if ghost then Enum.Material.Neon else Enum.Material.Glass
		bulb.Transparency = if ghost then 0.6 else 0.35
		part("Status", Vector3.new(0.7, 0.7, 0.7), Vector3.new(0, 3.3, 0), BAD, false, true)
	elseif kind == "Chest" then
		-- Начало на высоте 1,3 над полом. Замок спереди (-Z) светится.
		part("Base", Vector3.new(4, 0.3, 2.6), Vector3.new(0, -1.15, 0), DARK, true)
		part("Body", Vector3.new(3.8, 1.6, 2.4), Vector3.new(0, -0.2, 0), LIGHT, true)
		part("Lid", Vector3.new(3.9, 0.5, 2.5), Vector3.new(0, 0.85, 0), STEEL, true)
		for _, x in { -1, 1 } do
			part("Band", Vector3.new(0.2, 2.25, 2.54), Vector3.new(1.3 * x, -0.1, 0), COPPER)
			part("Grip", Vector3.new(0.16, 0.3, 0.7), Vector3.new(1.98 * x, 0.1, 0), DARK)
		end
		part("Lock", Vector3.new(0.6, 0.42, 0.08), Vector3.new(0, 0.3, -1.23), ICE, false, true)
	elseif kind == "Wire" then
		-- Только для меню: моток провода с двумя штекерами.
		part("Cable", Vector3.new(6, 0.3, 0.3), Vector3.zero, DARK)
		for _, x in { -1, 1 } do
			part("Plug", Vector3.new(0.8, 0.8, 0.8), Vector3.new(3.2 * x, 0, 0), COPPER)
		end
	else
		details(kind,part,ghost)
	end
	model.WorldPivot = CFrame.identity
	return model
end

function View.pose(frame: FloatingOrigin.Frame, piece: Spec.Piece): CFrame
	return CFrame.new(frame:toLocal(piece.x, piece.y, piece.z)) * frame:rotation() * piece.rotation
end

-- Провод от точки до точки в местных координатах. Новый — если cable не дан.
function View.cable(from: Vector3, to: Vector3, cable: Part?): Part
	local part = cable or Instance.new("Part")
	if not cable then
		part.Name = "Wire"
		part.Color, part.Material = rgb(30, 32, 36), Enum.Material.SmoothPlastic
		part.Anchored, part.CanCollide, part.CanTouch, part.CastShadow = true, false, false, false
	end
	local length = (to - from).Magnitude
	part.Size = Vector3.new(0.22, 0.22, math.max(length, 0.1))
	part.CFrame = CFrame.lookAt((from + to) / 2, to)
	return part
end

-- Гнездо провода в местных координатах.
function View.socket(piece: Spec.Piece): Vector3?
	local frame = placedIn
	if not frame then
		return nil
	end
	local p = Spec.socket(piece)
	return frame:toLocal(p.X, p.Y, p.Z)
end

local function stop(model: Model)
	local tween = moving[model]
	if tween then
		tween:Cancel()
		moving[model] = nil
	end
end

local function slide(model: Model, open: boolean, animate: boolean)
	-- При смене рамки прежняя цель анимации уже в чужих координатах.
	stop(model)
	local shutter = model:FindFirstChild("Shutter") :: Part
	-- Те же размеры, что у створки в View.make, растянутые под клетку.
	local kx, ky = Spec.GRID / 4, Spec.HEIGHT / 8
	local height = if open then 0.12 else 7 * ky
	local cf = model:GetPivot() * CFrame.new(0, 3 * ky - height / 2, 0)
	local size = Vector3.new(3.4 * kx, height, 0.24)
	if animate then
		local tween = TweenService:Create(shutter, SLIDE, { CFrame = cf, Size = size })
		moving[model] = tween
		tween:Play()
	else
		shutter.CFrame, shutter.Size = cf, size
	end
end

-- Полоса, растущая снизу: заряд батареи или лёд в окне генератора.
local function gauge(model: Model, name: string, bottom: number, full: number, fraction: number, z: number)
	local bar = model:FindFirstChild(name) :: Part?
	if not bar then
		return
	end
	local height = math.max(0.05, full * math.clamp(fraction, 0, 1))
	bar.Size = Vector3.new(bar.Size.X, height, bar.Size.Z)
	bar.CFrame = model:GetPivot() * CFrame.new(0, bottom + height / 2, z)
end

local makeDome = require(script.Parent.OxygenDome)

local function clearDome(id: number)
	if domes[id] then
		domes[id]:Destroy()
		domes[id] = nil
	end
end

local function apply(id: number)
	local model, state = models[id], states[id] or {}
	if not model then
		clearDome(id)
		return
	end
	local kind = model.Name
	if kind == "Turret" then
		local color = if state.on then ICE elseif state.linked and not state.dark then LOW else BAD
		model.Indicator.Color, model.Lens.Color = color, color
		for _,part in model:GetChildren() do
			if part.Name == "Emitter" then
				part.Material = if state.on then Enum.Material.Neon else Enum.Material.Metal
				part.Color = if state.on then ICE else STEEL
			end
		end
	elseif Spec.lights[kind] then
		local bulb=model:FindFirstChild("Bulb")
		local light=bulb:FindFirstChildWhichIsA("PointLight",true)
		local on=state.on==true
		light.Enabled=on
		bulb.Material=if on then Enum.Material.Neon else Enum.Material.SmoothPlastic
		bulb.Color=if on then bulb:GetAttribute("Glow") else STEEL
	elseif kind == "Roof" then
		local on = state.on == true
		local light = model:FindFirstChild("PointLight", true) :: PointLight?
		if light then
			light.Enabled = on
		end
		local stripe = model:FindFirstChild("Stripe") :: Part
		stripe.Color, stripe.Material = if on then ICE else STEEL, if on then Enum.Material.Neon else Enum.Material.Metal
	elseif kind == "Solar" then
		(model:FindFirstChild("Indicator") :: Part).Color = if (state.output or 0) > 0.05 then GOOD else BAD
	elseif kind == "Battery" then
		local charge = state.charge or 0
		gauge(model, "Charge", -1.7, 3.2, charge, -1.74);
		(model:FindFirstChild("Charge") :: Part).Color = if charge < 0.2 then BAD elseif charge < 0.5 then LOW else GOOD
	elseif kind == "Generator" then
		local on = state.on == true
		local level = state.level or 1
		gauge(model, "Ice", -1.8, 2.8, (state.ice or 0) / Power.ICE_TANK, -2.34);
		(model:FindFirstChild("Status") :: Part).Color = if on then GOOD elseif (state.ice or 0) == 0 then LOW else BAD
		local upgrade = model:FindFirstChild("Upgrade", true) :: ProximityPrompt?
		if upgrade then
			local next = Power.LEVELS[level + 1]
			upgrade.Enabled = next ~= nil and focused==id
			upgrade.ActionText = if next then "Купол больше · " .. next.upgrade .. " ксено" else ""
		end
		if on then
			-- Центр совпадает с PowerGrid (Spec.domeCenter).
			local radius = Power.LEVELS[level].radius
			local dome = domes[id]
			if dome and dome:GetAttribute("Radius") ~= radius then
				clearDome(id)
				dome = nil
			end
			if not dome then
				dome = makeDome(radius)
				dome.Parent = folder
				domes[id] = dome
			end
			dome:PivotTo(model:GetPivot() * CFrame.new(0, -Spec.defs.Generator.size.Y / 2, 0))
		else
			clearDome(id)
		end
	end
end

function View.power(list: { State })
	for _, state in list do
		if state.id then
			states[state.id] = state
			apply(state.id)
		end
	end
end

function View.state(id: number): State?
	return states[id]
end

local function addPrompts(model: Model, id: number)
	local tank = model:FindFirstChild("Tank")
	for _, info in { { "Ice", "Заложить лёд", Enum.KeyCode.E, 0 }, { "Upgrade", "Купол больше", Enum.KeyCode.Q, 1 } } do
		local prompt = Instance.new("ProximityPrompt")
		prompt.Name, prompt.ActionText, prompt.ObjectText = info[1], info[2], ""
		prompt.Style = Enum.ProximityPromptStyle.Custom
		prompt.KeyboardKeyCode, prompt.HoldDuration = info[3], info[4]
		prompt.MaxActivationDistance, prompt.RequiresLineOfSight = 11, false
		prompt.Enabled = false
		generatorPrompt(prompt)
		prompt.Triggered:Connect(function()
			if View.onPrompt then
				View.onPrompt(id, if info[1] == "Ice" then "ice" else "upgrade")
			end
		end)
		prompt.Parent = tank
	end
end

function View.focus(id: number?)
	if focused==id then return end
	local function toggle(target,enabled)
		local model = target and models[target]
		if not model then return end
		local tank=model:FindFirstChild("Tank")
		if not tank then return end
		tank.Ice.Enabled=enabled
		tank.Upgrade.Enabled=enabled and Power.LEVELS[((states[target] or {}).level or 1)+1]~=nil
	end
	toggle(focused,false)
	focused=id
	toggle(id,true)
end

local function drawWire(wire: Wire)
	local a, b = known[wire.a], known[wire.b]
	local from, to = a and View.socket(a), b and View.socket(b)
	if not from or not to or not models[wire.a] or not models[wire.b] then
		if cables[wire.id] then
			cables[wire.id]:Destroy()
			cables[wire.id] = nil
		end
		return
	end
	local cable = View.cable(from, to, cables[wire.id])
	cable:SetAttribute("WireId", wire.id)
	cable.Parent = folder
	cables[wire.id] = cable
end

function View.wire(wire: Wire, animate: boolean?)
	wires[wire.id] = wire
	drawWire(wire)
	if animate then FX.cable(cables[wire.id],true) end
end

function View.unwire(id: number, animate: boolean?)
	wires[id] = nil
	if cables[id] then
		if animate then FX.cable(cables[id],false) end
		cables[id]:Destroy()
		cables[id] = nil
	end
end

function View.remove(id: number, animate: boolean?)
	local model = models[id]
	if model then
		stop(model)
		if animate then FX.dismantle(model) end
		model:Destroy()
		models[id] = nil
	end
	clearDome(id)
end

-- Деталь без опоры: оседает с креном и тает. Сквозь неё сразу можно пройти.
function View.fall(id: number)
	local model = models[id]
	if not model then
		return
	end
	stop(model)
	models[id] = nil
	clearDome(id)
	local pivot = model:GetPivot()
	local drop = pivot.Rotation * CFrame.Angles(math.rad(math.random(-25, 25)), 0, math.rad(math.random(-25, 25)))
	local target = CFrame.new(pivot.Position - pivot.UpVector * 4) * drop
	local info = TweenInfo.new(0.7, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			part.CanCollide, part.CanQuery = false, false
			local cf = target * pivot:ToObjectSpace(part.CFrame)
			TweenService:Create(part, info, { CFrame = cf, Transparency = 1 }):Play()
		end
	end
	task.delay(0.75, function()
		model:Destroy()
	end)
end

function View.door(id: number, open: boolean)
	if models[id] then
		slide(models[id], open, true)
	end
end

-- Верх опоры остаётся на сетке. Низ доводим до грунта под самым
-- низким углом. Делаем это один раз при создании, до переноса модели в мир.
local bases = { Turret="Foot", Floor="Skirt", Solar="Foot", Generator="Base", Battery="Plinth", StreetLamp="Foot", Stairs="Foot" }
local function fitBase(model: Model, piece: Spec.Piece)
	local name = bases[piece.kind]
	if not name then return end
	for _, part in model:GetChildren() do
		if part.Name ~= name or not part:IsA("BasePart") then continue end
		local half = part.Size * .5
		local depth = 0
		for _, sx in {-1,1} do
			for _, sz in {-1,1} do
				local d = piece.rotation * (part.Position + Vector3.new(sx*half.X, -half.Y, sz*half.Z))
				local x = piece.x + d.X - Planet.centerX
				local y = piece.y + d.Y - Planet.centerY
				local z = piece.z + d.Z - Planet.centerZ
				local r = math.sqrt(x*x + y*y + z*z)
				local gap = r - Planet.radius - Relief.height(x/r, y/r, z/r, 0)
				depth = math.max(depth, gap + .45)
			end
		end
		if depth > 0 then
			local stretch = Vector3.yAxis * math.min(depth, Spec.HEIGHT)
			part.Size += stretch
			part.Position -= stretch * .5
		end
	end
end

function View.place(piece: Spec.Piece, animate: boolean?)
	known[piece.id] = piece
	local frame = placedIn
	if not frame or Spec.distanceSquared(piece, frame.x, frame.y, frame.z) > DRAW_RANGE ^ 2 then
		View.remove(piece.id)
		return
	end
	local model = models[piece.id]
	if not model then
		model = View.make(piece.kind, false)
		fitBase(model, piece)
		if piece.kind == "Window" then
			-- На углу верх и низ двух перпендикулярных стоек не лежат в одной плоскости.
			local axis = piece.rotation.RightVector
			local tangent = if math.abs(piece.rotation.UpVector.X)<.99 then Vector3.xAxis else Vector3.zAxis
			local trim = if math.abs(axis:Dot(tangent)) > math.abs(piece.rotation.LookVector:Dot(tangent)) then .04 else .10
			for _,p in model:GetChildren() do
				if p.Name == "Frame" then p.Size -= Vector3.yAxis*trim end
			end
		end
		if piece.kind == "Generator" then
			addPrompts(model, piece.id)
		elseif piece.kind == "Chest" then
			local prompt = Instance.new("ProximityPrompt")
			prompt.Name, prompt.ActionText, prompt.ObjectText = "Open", "Открыть", "Сундук"
			prompt.KeyboardKeyCode, prompt.MaxActivationDistance, prompt.RequiresLineOfSight = Enum.KeyCode.E, 9, false
			prompt.Triggered:Connect(function()
				if View.onChest then
					View.onChest(piece.id)
				end
			end)
			prompt.Parent = model:FindFirstChild("Body")
		end
	end
	model:SetAttribute("BuildId", piece.id)
	model:PivotTo(View.pose(frame, piece))
	if piece.kind == "Door" then
		slide(model, piece.open == true, false)
	end
	model.Parent = folder
	models[piece.id] = model
	apply(piece.id)
	if animate then FX.assemble(model) end
end

-- Каждая команда приходит только от сервера после списания энергии.
function View.fire(id: number, target: Vector3, side: number): Vector3?
	local model = models[id]
	if not model or model.Name ~= "Turret" then return nil end
	local base = model:GetPivot()
	local joint = base:PointToWorldSpace(Vector3.new(0,1.35,0))
	local head = CFrame.lookAt(joint,target,base.UpVector)
	for _,p in model:GetChildren() do
		local offset = p:GetAttribute("AimOffset")
		if offset then p.CFrame = head*offset end
	end
	return head:PointToWorldSpace(Vector3.new(side*1.35,0,-3.35))
end

function View.forget(id: number)
	known[id], states[id] = nil, nil
end

function View.draw(frame: FloatingOrigin.Frame?, pieces: { [number]: Spec.Piece })
	-- На станции рамка плывёт постоянно: убираем детали один раз при входе.
	if frame == placedIn then
		return
	end
	placedIn = frame
	for _, piece in pieces do
		View.place(piece)
	end
	for _, wire in wires do
		drawWire(wire)
	end
end

return View
