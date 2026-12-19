-- Чертёж в руке включает стройку с последней выбранной деталью, ПКМ открывает выбор детали.
-- После выбора мышь снова ведёт камеру, а ЛКМ и R получает только стройка. До ответа сервера
-- в мире есть лишь местный призрак. Провод тянут чертежом от прибора к прибору, режут киянкой.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
local Spec = require(Shared:WaitForChild("BuildingSpec"))
local Territory = require(Shared:WaitForChild("TerritorySpec"))
local Power = require(Shared:WaitForChild("PowerSpec"))
local CharacterSync = require(script.Parent.CharacterSync)
local Flags = require(script.Parent.Flags)
local FloatingOrigin = require(script.Parent.FloatingOrigin)
local Inventory = require(script.Parent.Inventory)
local Menu = require(script.Parent.BuildingMenu)
local Settings = require(script.Parent.Settings)
local View = require(script.Parent.BuildingView)
local ToolView = require(script.Parent.ToolView)

local player = Players.LocalPlayer
local inputs = ReplicatedStorage:WaitForChild("Inputs")
local controls = inputs:WaitForChild("Building") :: InputContext
local request = Remotes.get("BuildRequest")
local GREEN, RED, AMBER = Color3.fromRGB(103, 251, 157), Color3.fromRGB(255, 103, 91), Color3.fromRGB(255, 196, 119)

local Buildings = {}
local pieces: { [number]: Spec.Piece } = {}
local ground: Folder
local ray = RaycastParams.new()
local onFoot = false
local selected: string? = nil
function Buildings.selectedKind(): string?
	return selected
end
local turn = 0
local ghost: Model? = nil
local tint: Color3? = nil
local mark = Instance.new("Highlight")
mark.DepthMode = Enum.HighlightDepthMode.Occluded
mark.FillTransparency = 0.62
mark.Enabled = false
mark.Parent = Workspace

local anchor: Territory.Flag? = nil
local fallback: Territory.Flag? = nil
local preview: Spec.Piece? = nil
local occupied = false
local held = true
local cellX, cellZ, cellSide, cellOnPiece = 0, 0, 0, false
local placeX, placeZ, placeTurn = 0, 0, 0
local message, showUntil = "", 0
local wires: { [number]: View.Wire } = {}
-- Первый конец провода, пока игрок ищет второй, и его призрак.
local wireFrom: number? = nil
local wireGhost: Part? = nil

local function receive(action: string, value: any, open: any)
	if action ~= "door" then
		preview = nil
	end
	if action == "sync" then
		for id in wires do
			View.unwire(id)
		end
		table.clear(wires)
		for id in pieces do
			View.remove(id)
			View.forget(id)
		end
		table.clear(pieces)
		for _, piece in value do
			pieces[piece.id] = piece
			View.place(piece)
		end
		for _, wire in open or {} do
			wires[wire.id] = wire
			View.wire(wire)
		end
	elseif action == "load" then
		-- База вернувшегося игрока: ставим сразу, без анимации стройки.
		for _, piece in value do
			pieces[piece.id] = piece
			View.place(piece)
		end
		for _, wire in open or {} do
			wires[wire.id] = wire
			View.wire(wire)
		end
	elseif action == "unload" then
		for _, id in value do
			pieces[id] = nil
			View.remove(id)
			View.forget(id)
		end
	elseif action == "add" then
		pieces[value.id] = value
		View.place(value,true)
	elseif action == "remove" then
		pieces[value] = nil
		View.remove(value,true)
		View.forget(value)
	elseif action == "collapse" then
		for _, id in value do
			pieces[id] = nil
			View.fall(id)
			View.forget(id)
		end
	elseif action == "wire" then
		wires[value.id] = value
		View.wire(value,true)
	elseif action == "unwire" then
		wires[value] = nil
		View.unwire(value,true)
	elseif action == "door" and pieces[value] then
		pieces[value].open = open
		View.door(value, open == true)
	end
end

local lastKind = "Floor"

-- Что делать с предметом в руке: чертёж строит последнюю выбранную деталь, киянка ломает.
-- Ничего, если игрок не пешком или мышь занята другим окном.
local function holding(): string?
	if not onFoot or Settings.tutorialOpen or Settings.open or Settings.squadOpen or Settings.inventoryOpen or Settings.menuOpen then
		return nil
	end
	local id = Inventory.selectedId()
	if Settings.lesson then
		if id ~= "Blueprint" then return nil end
		return if lastKind == Settings.lesson then lastKind else "Choose"
	end
	return if id == "Blueprint" then lastKind elseif id == "Hammer" then "Remove" else nil
end

local function setMode(menu: boolean, kind: string?)
	if ghost then
		ghost:Destroy()
		ghost = nil
	end
	mark.Enabled, mark.Adornee = false, nil
	wireFrom = nil
	if wireGhost then
		wireGhost.Parent = nil
	end
	selected, turn, showUntil = kind, 0, 0
	anchor, fallback, preview, tint = nil, nil, nil, nil
	Settings.building = menu or kind ~= nil
	Settings.buildMenuOpen = menu
	controls.Enabled = kind ~= nil
	Menu.show(menu, kind ~= nil and kind ~= "Choose")
	if kind and kind ~= "Choose" and kind ~= "Remove" and kind ~= "Wire" then
		ghost = View.make(kind, true)
	end
	UserInputService.MouseIconEnabled = Settings.mouseFree()
	if not Settings.mouseFree() then
		UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
	end
end

local function closest(x: number, y: number, z: number): Territory.Flag?
	if Settings.lesson then return Flags.all()[player.UserId] end
	local best, distance = nil, (Territory.RADIUS + Spec.RANGE) ^ 2
	for _, flag in Flags.all() do
		local d = Territory.distanceSquared(flag, x, y, z)
		if d < distance and Territory.friendly(flag, player) then
			best, distance = flag, d
		end
	end
	return best
end

local function guide(text: string, color: Color3)
	if os.clock() < showUntil then
		Menu.guide(message, RED, selected)
	else
		Menu.guide(text, color, selected)
	end
end

local function name(kind: string): string
	return if kind == "Wire" then Spec.WIRE.name else Spec.defs[kind].name
end

local function aimRemoval(hit: RaycastResult?, character: Model, confirm: boolean)
	-- Провод тонкий: ломаем его, если прицел попал прямо в него.
	local wireId = hit and hit.Instance.Name == "Wire" and hit.Instance:GetAttribute("WireId")
	local wire = wireId and wires[wireId]
	local model = hit and hit.Instance.Parent
	local id = model and model:GetAttribute("BuildId")
	local piece = id and pieces[id]
	local target = if wire then hit.Instance elseif piece then model else nil
	mark.Adornee = target
	mark.Enabled = target ~= nil
	if not target then
		guide("Наведи киянку на свою постройку или провод", AMBER)
		return
	end
	local kind = if wire then "Wire" else piece.kind
	local own = (if wire then wire.owner else piece.owner) == player.UserId
	local color = if own then AMBER else RED
	mark.FillColor, mark.OutlineColor = color, color
	if not own then
		guide("Это чужая постройка", RED)
		return
	end
	guide(name(kind) .. "   ·   вернётся " .. Menu.price(Spec.refund(kind)), AMBER)
	if confirm then
		ToolView.hit()
		if wire then
			request:FireServer(character, "unwire", wireId)
		else
			request:FireServer(character, "remove", id)
		end
	end
end

local function missing(cost: Spec.Cost): string?
	for _, pair in cost do
		if Inventory.count(pair[1]) < pair[2] then
			return "Не хватает: " .. Menu.price({ pair })
		end
	end
	return nil
end

local function aimWire(hit: RaycastResult?, character: Model, eye: CFrame, confirm: boolean)
	local model = hit and hit.Instance.Parent
	local id = model and model:GetAttribute("BuildId")
	local piece = id and pieces[id]
	if piece and not Spec.wired[piece.kind] then
		piece = nil
	end
	mark.Adornee = if piece then model else nil
	mark.Enabled = piece ~= nil
	mark.FillColor, mark.OutlineColor = GREEN, GREEN
	local from = wireFrom and pieces[wireFrom]
	if wireFrom and not from then
		wireFrom = nil
	end
	-- Пока выбран первый конец, провод тянется за прицелом.
	local start = from and View.socket(from)
	local finish = if piece then View.socket(piece) elseif hit then hit.Position else eye.Position + eye.LookVector * 12
	local length = if start and finish then (finish - start).Magnitude else 0
	if start and finish then
		local cable = View.cable(start, finish, wireGhost)
		cable.CanQuery, cable.Material, cable.Transparency = false, Enum.Material.Neon, 0.3
		cable.Color = if piece and piece ~= from and length <= Spec.WIRE.length then GREEN else RED
		cable.Parent = Workspace
		wireGhost = cable
	elseif wireGhost then
		wireGhost.Parent = nil
	end
	if not piece then
		guide(if from then "Наведи на второй прибор или крышу" else "Наведи на прибор, светильник или крышу", AMBER)
		return
	end
	local title = Spec.defs[piece.kind].name
	if not from then
		local reason = missing(Spec.WIRE.cost)
		guide(title .. "   ·   " .. (reason or "ЛКМ — начать провод"), if reason then RED else GREEN)
		if confirm and not reason then
			wireFrom = id
		end
		return
	end
	if piece == from then
		guide("ЛКМ — отменить провод", AMBER)
		if confirm then
			wireFrom = nil
		end
		return
	end
	if length > Spec.WIRE.length then
		guide("Слишком далеко: провод до " .. Spec.WIRE.length .. " м", RED)
		return
	end
	guide(title .. "   ·   ЛКМ — соединить, " .. Menu.price(Spec.WIRE.cost), GREEN)
	if confirm then
		ToolView.place()
		request:FireServer(character, "wire", wireFrom, id)
		wireFrom = nil
	end
end

local function problem(piece: Spec.Piece, flag: Territory.Flag?, root: BasePart, blocked: boolean): string?
	if not flag or not Territory.contains(Flags.all(), player, piece.x, piece.y, piece.z) then
		return "Нужна своя или союзная территория"
	end
	if Settings.lesson and piece.kind ~= "Floor" and player:GetAttribute("TutorialCell") ~= Vector2.new(placeX, placeZ) then
		return "Наведи прицел на свой пол"
	end
	local x, y, z = FloatingOrigin.current:toReal(root.Position)
	if Spec.distanceSquared(piece, x, y, z) > Spec.RANGE ^ 2 then
		return "Подойди ближе"
	end
	if blocked or occupied or Spec.blocksFlag(piece, Flags.all()) then
		return "Место занято"
	end
	if not held then
		return if Spec.roofs[piece.kind] then "Крыше нужна стена рядом" else "Поставь на пол"
	end
	-- Плита пола ниже колена: игрок просто окажется на ней.
	if piece.kind ~= "Floor" and Spec.touches(piece, x, y, z, 1, 5) then
		return "Отойди от места постройки"
	end
	for _, position in if piece.kind == "Floor" then {} else CharacterSync.placed do
		local px, py, pz = FloatingOrigin.current:toReal(position)
		if Spec.touches(piece, px, py, pz, 1, 5) then
			return "Здесь стоит игрок"
		end
	end
	return missing(Spec.defs[piece.kind].cost)
end

local function aim(confirm: boolean)
	local kind, character, camera = selected, player.Character, Workspace.CurrentCamera
	if Settings.lesson and (kind ~= Settings.lesson or Inventory.selectedId() ~= "Blueprint") then return end
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not kind or not character or not root or not camera or not onFoot or Settings.mouseFree()
		or character:GetAttribute("Piloting") or UserInputService:GetFocusedTextBox() then
		return
	end
	local frame, eye = FloatingOrigin.current, camera.CFrame
	ray.ExcludeInstances = { character }
	local hit = Workspace:Raycast(eye.Position, eye.LookVector * Spec.RANGE, ray)
	if kind == "Remove" then
		aimRemoval(hit, character, confirm)
		return
	elseif kind == "Wire" then
		aimWire(hit, character, eye, confirm)
		return
	end
	if not ghost then
		return
	end
	-- При взгляде вдаль оставляем деталь перед игроком. Если луч упёрся в корабль
	-- или камень, не переносим прицел на землю за ним. Точку чуть отодвигаем от поверхности
	-- к игроку: прицел на стене попадает в клетку с его стороны, а не на её край.
	local point = if hit then hit.Position + hit.Normal * 0.5 else eye.Position + eye.LookVector * 12
	local onPiece = hit ~= nil and hit.Instance.Parent:GetAttribute("BuildId") ~= nil
	local blocked = hit ~= nil and hit.Instance.Parent ~= ground and hit.Instance.Name ~= "PlanetSpawn"
		and hit.Instance.Name ~= "Wire" and not onPiece
	local x, y, z = frame:toReal(point)
	local flag = closest(x, y, z)
	-- Без флага всё равно показываем красный призрак, но запрос отправить нельзя.
	if not flag and (not fallback or Territory.distanceSquared(fallback, x, y, z) > Territory.RADIUS ^ 2) then
		local rx, ry, rz = frame:toReal(root.Position)
		fallback = { owner = 0, x = rx, y = ry, z = rz }
	end
	local grid = flag or fallback :: Territory.Flag
	-- Бра защёлкивается на той стороне стены, с которой смотрит игрок.
	if Spec.mounted[kind] then
		local host = hit and pieces[hit.Instance.Parent:GetAttribute("BuildId")]
		local side = turn
		if host and kind=="WallLamp" then
			local localEye = View.pose(frame,host):PointToObjectSpace(eye.Position)
			side = if localEye.Z<0 then 0 else 2
		elseif host and kind=="Railing" then
			local p = View.pose(frame,host):PointToObjectSpace(hit.Position)
			side = if math.abs(p.X)>math.abs(p.Z) then (if p.X<0 then 1 else 3) else (if p.Z<0 then 0 else 2)
		end
		local mounted = Spec.mount(kind,host,side)
		if not mounted then
			ghost.Parent = nil
			preview = nil
			guide(Spec.need[kind],AMBER)
			return
		end
		if not preview or preview.host~=mounted.host or side~=placeTurn then
			occupied = Spec.occupied(mounted,pieces)
		end
		preview,held,placeTurn,placeX,placeZ = mounted,true,side,0,0
	else
		local ix, iz, side = Spec.cell(grid, x, y, z)
		-- Рельеф дорогой: пока прицел в той же клетке и у того же края, деталь не пересчитываем.
		if not preview or grid ~= anchor or ix ~= cellX or iz ~= cellZ or side ~= cellSide or onPiece ~= cellOnPiece then
			anchor, cellX, cellZ, cellSide, cellOnPiece = grid, ix, iz, side, onPiece
			local edge = Spec.walls[kind]
			-- Стена и дверь встают на ближайший к прицелу край, R для них не нужен.
			placeTurn = if edge then side else turn
			placeX, placeZ = ix, iz
			preview = Spec.piece(grid, ix, iz, kind, placeTurn)
			occupied = Spec.occupied(preview :: Spec.Piece, pieces)
			-- Прицел на уже построенном полу или крыше: новая плита ложится рядом, за ближайшим краем.
			if occupied and onPiece and not edge then
				placeX, placeZ = Spec.neighbor(ix, iz, side)
				preview = Spec.piece(grid, placeX, placeZ, kind, placeTurn)
				occupied = Spec.occupied(preview :: Spec.Piece, pieces)
			end
			held = Spec.supported(preview :: Spec.Piece, pieces)
		end
	end
	local piece = preview :: Spec.Piece
	local reason = problem(piece, flag, root, blocked)
	local color = if reason then RED else GREEN
	if tint ~= color then
		-- Неон под марсианским солнцем сильно высветляется.
		local glow = if reason then Color3.fromRGB(225, 36, 27) else Color3.fromRGB(22, 187, 71)
		for _, part in ghost:GetChildren() do
			(part :: BasePart).Color = if part.Name == "Stripe" then glow:Lerp(Color3.new(), 0.6) else glow
		end
		tint = color
	end
	ghost:PivotTo(View.pose(frame, piece))
	ghost.Parent = Workspace
	local def = Spec.defs[kind]
	guide(def.name .. "   ·   " .. (reason or Menu.price(def.cost)), color)
	if confirm and flag and not reason then
		showUntil = 0
		ToolView.place()
		request:FireServer(character, kind, flag.owner, placeX, placeZ, placeTurn, piece.host)
	end
end

-- Что показывает прибор под прицелом: выработку, заряд, лёд и купол.
local function inspect()
	local camera, character = Workspace.CurrentCamera, player.Character
	if not onFoot or not camera or not character or Settings.lesson or Settings.mouseFree() then
		View.focus(nil)
		Menu.info(nil)
		return
	end
	ray.ExcludeInstances = { character }
	local hit = Workspace:Raycast(camera.CFrame.Position, camera.CFrame.LookVector * (Spec.RANGE + 8), ray)
	local model = hit and hit.Instance.Parent
	local id = model and model:GetAttribute("BuildId")
	local piece = id and pieces[id]
	local kind = piece and piece.kind
	View.focus(if kind=="Generator" and not Settings.building then id else nil)
	if not piece or not Spec.wired[kind] then
		Menu.info(nil)
		return
	end
	local state = View.state(id) or {}
	local text, fraction
	if kind=="Solar" then
		fraction = (state.output or 0)/Power.SOLAR_PEAK
		text = string.format("Панель   ·   выработка %.1f из %d ед/с",state.output or 0,Power.SOLAR_PEAK)
	elseif kind=="Battery" then
		local charge, net = state.charge or 0, state.net or 0
		local load = state.nightDraw or 0
		local seconds = if load>0 then charge*(state.capacity or Power.BATTERY)/load else 0
		local trend = if net<-.005 then string.format("расход %.2f/с",-net)
			elseif charge>=.999 then "заряжена"
			elseif net>.005 then string.format("заряд +%.2f/с",net)
			elseif not state.linked then "подключи панель" else "ожидание солнца"
		local remaining = if load<=0 then "нет нагрузки" elseif seconds<60 then math.floor(seconds).." с" else math.floor(seconds/60+.001).." мин"
		text = string.format("%d%%   ·   %s   ·   без солнца %s",math.round(charge*100),trend,remaining)
		fraction = charge
	elseif kind=="Turret" then
		local status = if not state.linked then "подключи провод к батарее"
			elseif not state.dark then "ждёт ночи" elseif state.on then "на страже"
			elseif state.reserve then "резерв для O₂" else "нет тока"
		text = string.format("Турель  ·  %d м  ·  %.2f ед/с  ·  %s", Power.TURRET_RANGE,Power.TURRET_DRAW,status)
	elseif kind=="Generator" then
		local level, ice = state.level or 1, state.ice or 0
		local status = if state.on then "работает" elseif ice==0 then "добавь лёд" elseif not state.linked then "подключи провод" else "нет тока"
		text = string.format("O₂ ур. %d   ·   радиус %d м   ·   лёд %d/%d   ·   %s",level,Power.LEVELS[level].radius,ice,Power.ICE_TANK,status)
		fraction = ice/Power.ICE_TANK
	else
		local status = if not state.linked then "подключи провод" elseif kind=="Skylight" then "в сети"
			elseif state.on then "горит" elseif not state.dark then "включится вечером"
			elseif state.reserve then "энергия для O₂" else "нет тока"
		text = name(kind).."   ·   "..status
	end
	Menu.info(text,kind,fraction)
end

function Buildings.start(groundFolder: Folder)
	ground = groundFolder
	Remotes.get("BuildingsUpdate").OnClientEvent:Connect(receive)
	Remotes.get("PowerState").OnClientEvent:Connect(View.power)
	View.onPrompt = function(id: number, action: string)
		local character = player.Character
		if character and onFoot and not Settings.lesson then
			request:FireServer(character, action, id)
		end
	end
	Remotes.get("BuildError").OnClientEvent:Connect(function(text: string)
		message, showUntil = text, os.clock() + 2
	end)
	Menu.start(function(kind)
		if Settings.lesson and kind ~= Settings.lesson then return end
		if Settings.buildMenuOpen and holding() and kind ~= "Remove" then
			-- «Закрыть» возвращает к прежней детали: чертёж всё ещё в руке.
			lastKind = kind or lastKind
			Menu.current(lastKind)
			setMode(false, lastKind)
		end
	end)
	Menu.current(lastKind)
	local pick = controls:WaitForChild("Pick") :: InputAction
	pick.Pressed:Connect(function()
		if Settings.lesson and selected ~= "Choose" then return end
		if controls.Enabled and selected ~= "Remove" and not Settings.mouseFree() and not UserInputService:GetFocusedTextBox() then
			setMode(true, nil)
		end
	end)
	local rotate = controls:WaitForChild("Rotate") :: InputAction
	rotate.Pressed:Connect(function()
		if Settings.lesson then return end
		if ghost and controls.Enabled and not Settings.mouseFree() and not UserInputService:GetFocusedTextBox() then
			turn = (turn + 1) % 4
			preview = nil
		end
	end)
	local confirm = controls:WaitForChild("Confirm") :: InputAction
	confirm.Pressed:Connect(function()
		if controls.Enabled then
			aim(true)
		end
	end)
end

function Buildings.update(inStation: boolean, piloting: boolean, orbiting: boolean)
	-- Вид с орбиты меняет только камеру: пол под ногами должен остаться твёрдым.
	View.draw(if inStation then nil else FloatingOrigin.current, pieces)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	onFoot = not inStation and not piloting and not orbiting and humanoid ~= nil and humanoid.Health > 0
	local wanted = holding()
	if not wanted then
		if Settings.building then
			setMode(false, nil)
			if orbiting then
				UserInputService.MouseIconEnabled = true
				UserInputService.MouseBehavior = Enum.MouseBehavior.Default
			end
		end
	elseif not Settings.building or (not Settings.buildMenuOpen or wanted == "Remove") and selected ~= wanted then
		-- Взял чертёж или сменил его на киянку прямо в стройке, даже при открытом меню.
		setMode(false, wanted)
	elseif Settings.buildMenuOpen then
		Menu.balance(Inventory.count)
	else
		aim(false)
	end
	inspect()
end

return Buildings
