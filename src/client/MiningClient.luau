--!optimize 2
-- Клиентская система добычи рудных жил от первого лица:
-- наведение центральным прицелом (до 18 студов), удержание ЛКМ (или E), прогресс-бар,
-- отдача/осколки руды, мгновенная синхронизация с сервером и компактный HUD ресурсов.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PlanetRocks = require(Shared:WaitForChild("PlanetRocks"))
local Remotes = require(Shared:WaitForChild("Remotes"))
-- Добывать можно только с буром в руке (client/Inventory).
local Inventory = require(script.Parent.Inventory)
local Settings = require(script.Parent.Settings)

local ToolView = require(script.Parent.ToolView)
local RaidView = require(script.Parent.RaidView)
local FX = require(script.Parent.ActionEffects)
local pendingKey, pendingUntil = nil,0
local fullUntil = 0
local glow = Instance.new("Highlight")
glow.Name = "MiningContact"
glow.DepthMode = Enum.HighlightDepthMode.Occluded
glow.Enabled = false
glow.Parent = Workspace

local MINE_RANGE = 18
local MINE_DPS = 65
local CHIP_INTERVAL = 0.19

type Particle = {
	part: Part,
	vel: Vector3,
	rotVel: Vector3,
	age: number,
	life: number,
	startSize: number,
}

local MiningClient = {}

local player = Players.LocalPlayer
local orbiting = false
local holdingMine = false
local rocksViewRef: any = nil

local currentTarget: Model? = nil
local currentKey: string? = nil
local currentHitPos = Vector3.zero
local currentHitNormal = Vector3.yAxis
local mineProgress = 0
local chipTimer = 0
local shakeOffset = 0

local particles: { Particle } = {}
local particleFolder: Folder? = nil

-- HUD ссылки
local hudGui: ScreenGui? = nil
local promptFrame: Frame? = nil
local promptDot: Frame? = nil
local promptTitle: TextLabel? = nil
local promptHint: TextLabel? = nil
local barBg: Frame? = nil
local barFill: Frame? = nil
local resCounts: { [string]: TextLabel } = {}
local toastLabel: TextLabel? = nil
local toastAge = 99

local function resourceColor(resType: string?): Color3
	local info = if resType then PlanetRocks.RESOURCES[resType] else nil
	return if info then info.color else Color3.fromRGB(230, 170, 120)
end

local function resourceShortName(resType: string?): string
	local info = if resType then PlanetRocks.RESOURCES[resType] else nil
	return if info then info.shortName else "Ресурс"
end

local function spawnDebris(pos: Vector3, normal: Vector3, color: Color3, count: number, burstSpeed: number, neon: boolean)
	if not particleFolder then
		local f = Instance.new("Folder")
		f.Name = "MiningDebris"
		f.Parent = Workspace
		particleFolder = f
	end
	for _ = 1, count do
		local p = Instance.new("Part")
		local size = 0.16 + math.random() * 0.24
		p.Size = Vector3.new(size, size * (0.7 + math.random() * 0.6), size)
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
		p.Color = color
		p.Material = if neon then Enum.Material.Neon else Enum.Material.Slate
		p.CFrame = CFrame.new(pos) * CFrame.Angles(math.random() * 6.28, math.random() * 6.28, math.random() * 6.28)
		p.Parent = particleFolder

		local spread = Vector3.new(math.random() - 0.5, math.random() - 0.2, math.random() - 0.5)
		local dir = (normal * 0.8 + spread * 1.4).Unit
		local speed = burstSpeed * (0.65 + math.random() * 0.75)
		table.insert(particles, {
			part = p,
			vel = dir * speed + Vector3.new(0, 4 + math.random() * 4, 0),
			rotVel = Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * 14,
			age = 0,
			life = 0.34 + math.random() * 0.24,
			startSize = size,
		})
	end
end

local function restoreTargetPivot(model: Model?)
	if not model or not rocksViewRef then
		return
	end
	local baseCF = rocksViewRef:getBaseCFrame(model)
	if baseCF then
		model:PivotTo(baseCF)
	end
end

local function buildHud()
	local gui = Instance.new("ScreenGui")
	gui.Name = "MarsMiningHUD"
	gui.IgnoreGuiInset = true
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 6

	-- Подсказка ниже луча и точки удара
	local prompt = Instance.new("Frame")
	prompt.Name = "MinePrompt"
	prompt.AnchorPoint = Vector2.new(0.5, 0)
	prompt.Position = UDim2.fromScale(.5,.69)
	prompt.Size = UDim2.fromOffset(244, 54)
	prompt.BackgroundColor3 = Color3.fromRGB(22, 14, 12)
	prompt.BackgroundTransparency = 0.28
	prompt.BorderSizePixel = 0
	prompt.Visible = false
	prompt.Parent = gui

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = prompt

	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(220, 155, 118)
	stroke.Transparency = 0.58
	stroke.Thickness = 1
	stroke.Parent = prompt

	local dot = Instance.new("Frame")
	dot.Name = "Dot"
	dot.Position = UDim2.fromOffset(12, 11)
	dot.Size = UDim2.fromOffset(10, 10)
	dot.BackgroundColor3 = Color3.fromRGB(218, 154, 108)
	dot.BorderSizePixel = 0
	dot.Parent = prompt
	local dotCorner = Instance.new("UICorner")
	dotCorner.CornerRadius = UDim.new(1, 0)
	dotCorner.Parent = dot

	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.BackgroundTransparency = 1
	title.Position = UDim2.fromOffset(29, 6)
	title.Size = UDim2.fromOffset(206, 20)
	title.Font = Enum.Font.GothamBold
	title.TextSize = 14
	title.TextColor3 = Color3.fromRGB(252, 244, 236)
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.Text = "Железная руда"
	title.Parent = prompt

	local hint = Instance.new("TextLabel")
	hint.Name = "Hint"
	hint.BackgroundTransparency = 1
	hint.Position = UDim2.fromOffset(12, 28)
	hint.Size = UDim2.fromOffset(220, 18)
	hint.Font = Enum.Font.GothamMedium
	hint.TextSize = 12
	hint.TextColor3 = Color3.fromRGB(218, 192, 174)
	hint.TextXAlignment = Enum.TextXAlignment.Left
	hint.Text = "[Удерживай ЛКМ] Добыть"
	hint.Parent = prompt

	local bg = Instance.new("Frame")
	bg.Name = "BarBg"
	bg.Position = UDim2.fromOffset(12, 34)
	bg.Size = UDim2.fromOffset(220, 8)
	bg.BackgroundColor3 = Color3.fromRGB(48, 32, 26)
	bg.BorderSizePixel = 0
	bg.Visible = false
	bg.Parent = prompt
	local bgCorner = Instance.new("UICorner")
	bgCorner.CornerRadius = UDim.new(0, 4)
	bgCorner.Parent = bg

	local fill = Instance.new("Frame")
	fill.Name = "BarFill"
	fill.Size = UDim2.fromScale(0, 1)
	fill.BackgroundColor3 = Color3.fromRGB(235, 165, 110)
	fill.BorderSizePixel = 0
	fill.Parent = bg
	local fillCorner = Instance.new("UICorner")
	fillCorner.CornerRadius = UDim.new(0, 4)
	fillCorner.Parent = fill

	-- Компактная панель ресурсов в левом нижнем углу
	local resBar = Instance.new("Frame")
	resBar.Name = "ResourcesBar"
	resBar.AnchorPoint = Vector2.new(0, 1)
	resBar.Position = UDim2.new(0, 16, 1, -16)
	resBar.Size = UDim2.fromOffset(296, 42)
	resBar.BackgroundColor3 = Color3.fromRGB(22, 14, 12)
	resBar.BackgroundTransparency = 0.30
	resBar.BorderSizePixel = 0
	-- Запасы теперь видны в инвентаре и хотбаре (client/Inventory).
	resBar.Visible = false
	resBar.Parent = gui

	local resCorner = Instance.new("UICorner")
	resCorner.CornerRadius = UDim.new(0, 9)
	resCorner.Parent = resBar

	local resStroke = Instance.new("UIStroke")
	resStroke.Color = Color3.fromRGB(214, 152, 115)
	resStroke.Transparency = 0.62
	resStroke.Thickness = 1
	resStroke.Parent = resBar

	local order = {
		{ key = "Metal", label = "Металл", x = 12 },
		{ key = "Ice", label = "Лёд O₂", x = 110 },
		{ key = "Rare", label = "Ксено", x = 208 },
	}
	for _, item in order do
		local cDot = Instance.new("Frame")
		cDot.Position = UDim2.fromOffset(item.x, 16)
		cDot.Size = UDim2.fromOffset(9, 9)
		cDot.BackgroundColor3 = resourceColor(item.key)
		cDot.BorderSizePixel = 0
		cDot.Parent = resBar
		local cc = Instance.new("UICorner")
		cc.CornerRadius = UDim.new(1, 0)
		cc.Parent = cDot

		local lbl = Instance.new("TextLabel")
		lbl.BackgroundTransparency = 1
		lbl.Position = UDim2.fromOffset(item.x + 14, 5)
		lbl.Size = UDim2.fromOffset(76, 14)
		lbl.Font = Enum.Font.Gotham
		lbl.TextSize = 11
		lbl.TextColor3 = Color3.fromRGB(200, 178, 164)
		lbl.TextXAlignment = Enum.TextXAlignment.Left
		lbl.Text = item.label
		lbl.Parent = resBar

		local val = Instance.new("TextLabel")
		val.BackgroundTransparency = 1
		val.Position = UDim2.fromOffset(item.x + 14, 19)
		val.Size = UDim2.fromOffset(76, 18)
		val.Font = Enum.Font.GothamBold
		val.TextSize = 15
		val.TextColor3 = Color3.fromRGB(255, 248, 240)
		val.TextXAlignment = Enum.TextXAlignment.Left
		val.Text = "0"
		val.Parent = resBar
		resCounts[item.key] = val
	end

	-- Всплывающее уведомление о добыче (+12 Металл)
	local toast = Instance.new("TextLabel")
	toast.Name = "GainToast"
	toast.AnchorPoint = Vector2.new(.5, 1)
	toast.Position = UDim2.fromScale(.5,.45)
	toast.Size = UDim2.fromOffset(260, 26)
	toast.BackgroundTransparency = 1
	toast.Font = Enum.Font.GothamBold
	toast.TextSize = 16
	toast.TextXAlignment = Enum.TextXAlignment.Center
	toast.TextColor3 = Color3.fromRGB(255, 220, 160)
	toast.TextStrokeColor3 = Color3.fromRGB(16, 10, 8)
	toast.TextStrokeTransparency = 0.35
	toast.Text = ""
	toast.Visible = false
	toast.Parent = gui

	gui.Parent = player:WaitForChild("PlayerGui")
	hudGui = gui
	promptFrame = prompt
	promptDot = dot
	promptTitle = title
	promptHint = hint
	barBg = bg
	barFill = fill
	toastLabel = toast
end

local function findMineableModel(inst: Instance?): Model?
	local cur = inst
	while cur and cur ~= Workspace do
		if cur:IsA("Model") and cur:GetAttribute("Mineable") == true then
			return cur
		end
		cur = cur.Parent
	end
	return nil
end

-- У жилы с буром E остаётся за добычей, даже если рядом стоит свой флаг.
function MiningClient.aimingWithDrill(): boolean
	return (currentTarget ~= nil or RaidView.targeting()) and Inventory.selectedId() == "Drill"
end

function MiningClient.setOrbiting(active: boolean)
	orbiting = active
	if active then
		holdingMine = false
		restoreTargetPivot(currentTarget)
		currentTarget = nil
		currentKey = nil
		mineProgress = 0
		if promptFrame then
			promptFrame.Visible = false
		end
	end
	if hudGui then
		hudGui.Enabled = not active
	end
end

function MiningClient.start(rocksView: any)
	rocksViewRef = rocksView
	buildHud()

	local mineRockRemote = Remotes.get("MineRock") :: RemoteEvent
	local rockStateRemote = Remotes.get("RockState") :: RemoteEvent
	local resourceUpdateRemote = Remotes.get("ResourceUpdate") :: RemoteEvent

	rockStateRemote.OnClientEvent:Connect(function(action: string, payload: any)
		if action == "sync" and type(payload) == "table" then
			rocksView:syncDepleted(payload)
		elseif action == "depleted" and type(payload) == "string" then
			-- Только сервер подтверждает разрушение. В полный рюкзак жила не пропадает.
			if pendingKey == payload then pendingKey = nil end
			local center, resource = rocksView:markDepleted(payload)
			if center then
				local impact = if currentKey==payload then currentHitPos else center
				FX.burst(impact,resourceColor(resource),2.45)
			end
			if currentKey == payload then
				currentTarget = nil
				currentKey = nil
				mineProgress = 0
			end
		elseif action=="full" and pendingKey==payload then
			pendingKey, mineProgress, holdingMine = nil,0,false
			fullUntil = os.clock()+1.8
		elseif action == "respawned" and type(payload) == "string" then
			rocksView:markRespawned(payload)
		end
	end)

	resourceUpdateRemote.OnClientEvent:Connect(function(totals: any, gainedType: string?, gainedAmount: number?)
		if type(totals) == "table" then
			for key, label in resCounts do
				if totals[key] ~= nil then
					label.Text = tostring(totals[key])
				end
			end
		end
		if gainedType and gainedAmount and gainedAmount > 0 and toastLabel then
			Inventory.collect(gainedType)
			toastLabel.Text = string.format("+%d %s", gainedAmount, resourceShortName(gainedType))
			toastLabel.TextColor3 = resourceColor(gainedType):Lerp(Color3.new(1,1,1),.55)
			toastLabel.TextTransparency = 0
			toastLabel.TextStrokeTransparency = 0.35
			toastLabel.Visible = true
			toastAge = 0
		end
	end)

	UserInputService.InputBegan:Connect(function(input, processed)
		if processed or orbiting or Settings.building or Settings.mouseFree()
			or (Settings.lesson and Settings.lesson ~= "Drill") then
			return
		end
		if (input.UserInputType == Enum.UserInputType.MouseButton1 or input.KeyCode == Enum.KeyCode.E) and Inventory.selectedId() == "Drill" then
			holdingMine = true
		end
	end)

	UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.KeyCode == Enum.KeyCode.E then
			holdingMine = false
		end
	end)

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Include
	rayParams.FilterDescendantsInstances = { rocksView:getFolder() }

	RunService.RenderStepped:Connect(function(dt: number)
		ToolView.drill(false)
		glow.Enabled = false
		-- Обновляем частицы осколков
		for i = #particles, 1, -1 do
			local pt = particles[i]
			pt.age += dt
			if pt.age >= pt.life then
				pt.part:Destroy()
				table.remove(particles, i)
			else
				local t = pt.age / pt.life
				pt.vel += Vector3.new(0, -28 * dt, 0)
				local pos = pt.part.Position + pt.vel * dt
				local rot = pt.part.CFrame.Rotation * CFrame.Angles(pt.rotVel.X * dt, pt.rotVel.Y * dt, pt.rotVel.Z * dt)
				pt.part.CFrame = CFrame.new(pos) * rot
				local s = pt.startSize * (1 - t * 0.75)
				pt.part.Size = Vector3.new(s, s, s)
				pt.part.Transparency = t * t
			end
		end

		-- Анимация всплывающего тоста ресурсов
		if toastLabel and toastLabel.Visible then
			toastAge += dt
			if toastAge > 1.8 then
				toastLabel.Visible = false
			else
				local rise = math.min(toastAge / 1.8, 1) * 18
				toastLabel.Position = UDim2.new(.5,0,.45,-math.round(rise))
				if toastAge > 1.1 then
					local fade = (toastAge - 1.1) / 0.7
					toastLabel.TextTransparency = fade
					toastLabel.TextStrokeTransparency = 0.35 + fade * 0.65
				end
			end
		end

		if orbiting then
			RaidView.aimDrill(nil,false)
			return
		end
		-- Вход в стройку прерывает и уже зажатый бур. После выхода нужен новый щелчок.
		if Settings.building or Settings.mouseFree() or (Settings.lesson and Settings.lesson ~= "Drill")
			or (player.Character and player.Character:GetAttribute("Piloting")) then
			RaidView.aimDrill(nil,false)
			holdingMine = false
			restoreTargetPivot(currentTarget)
			currentTarget, currentKey, mineProgress = nil, nil, 0
			if promptFrame then
				promptFrame.Visible = false
			end
			return
		end
		-- При смене бура на лёд ЛКМ уже заправляет баллон, даже если кнопку ещё не отпустили.
		local hasDrill = Inventory.selectedId() == "Drill"
		if not hasDrill then
			holdingMine = false
		end

		local camera = Workspace.CurrentCamera
		if not camera then
			return
		end

		if RaidView.aimDrill(if hasDrill and not Settings.lesson then camera else nil,holdingMine) then
			restoreTargetPivot(currentTarget)
			currentTarget,currentKey,mineProgress=nil,nil,0
			if promptFrame then promptFrame.Visible=false end
			if holdingMine then ToolView.drill(true) end
			return
		end

		local hit = Workspace:Raycast(camera.CFrame.Position, camera.CFrame.LookVector * MINE_RANGE, rayParams)
		local target: Model? = nil
		if hit then
			target = findMineableModel(hit.Instance)
			if target then
				currentHitPos = hit.Position
				currentHitNormal = hit.Normal
			end
		end

		if target ~= currentTarget then
			restoreTargetPivot(currentTarget)
			currentTarget = target
			currentKey = if target then target:GetAttribute("RockKey") else nil
			mineProgress = 0
			chipTimer = 0
			shakeOffset = 0
		end

		if not target then
			if promptFrame then
				promptFrame.Visible = false
			end
			return
		end

		local resType = target:GetAttribute("ResourceType") :: string?
		local displayName = (target:GetAttribute("DisplayName") or "Рудная жила") :: string
		local maxHP = (target:GetAttribute("MaxHP") or 100) :: number
		local color = resourceColor(resType)

		if promptFrame and promptDot and promptTitle and promptHint and barBg and barFill then
			promptFrame.Visible = true
			promptDot.BackgroundColor3 = color
			promptTitle.Text = displayName
			barFill.BackgroundColor3 = color
		end

		if pendingKey==currentKey and os.clock()<pendingUntil then
			if promptHint and barBg then
				barBg.Visible = false
				promptHint.Visible = true
				promptHint.Text = "Собираем ресурс…"
			end
			return
		end
		if holdingMine then
			ToolView.drill(true)
			glow.Adornee, glow.Enabled = target,true
			glow.OutlineColor,glow.FillColor = color:Lerp(Color3.new(1,1,1),.34),color
			glow.FillTransparency = .96-.24*mineProgress
			glow.OutlineTransparency = .37
			mineProgress += (MINE_DPS / maxHP) * dt
			chipTimer += dt

			if barBg and barFill and promptHint then
				promptHint.Visible = false
				barBg.Visible = true
				barFill.Size = UDim2.fromScale(math.clamp(mineProgress, 0, 1), 1)
			end

			if chipTimer >= CHIP_INTERVAL then
				chipTimer -= CHIP_INTERVAL
				shakeOffset = 1
				FX.sparks(currentHitPos,currentHitNormal,color,6,1.2+mineProgress*.67)
				spawnDebris(currentHitPos, currentHitNormal, color, 3, 7, resType ~= "Metal" and resType ~= "Copper")
			end

			-- Мягкая отдача/вибрация камня при добыче
			if shakeOffset > 0 then
				shakeOffset = math.max(0, shakeOffset - dt * 7)
				local baseCF = rocksView:getBaseCFrame(target)
				if baseCF then
					local amp = 0.09 * shakeOffset
					local jx = (math.random() - 0.5) * 2 * amp
					local jz = (math.random() - 0.5) * 2 * amp
					target:PivotTo(baseCF * CFrame.new(jx, 0, jz) * CFrame.Angles(jz * 0.15, 0, -jx * 0.15))
				end
			end

			if mineProgress >= 1 then
				local ix = target:GetAttribute("CellX")
				local iy = target:GetAttribute("CellY")
				local iz = target:GetAttribute("CellZ")
				local key = target:GetAttribute("RockKey")
				restoreTargetPivot(target)
				mineProgress = 0
				if type(key)=="string" and type(ix)=="number" and type(iy)=="number" and type(iz)=="number" then
					pendingKey, pendingUntil = key, os.clock()+2.5
					mineRockRemote:FireServer(ix, iy, iz)
				end
			end
		else
			if mineProgress > 0 then
				mineProgress = math.max(0, mineProgress - dt * 0.85)
				restoreTargetPivot(target)
			end
			if barBg and promptHint then
				if mineProgress > 0.02 and barFill then
					promptHint.Visible = false
					barBg.Visible = true
					barFill.Size = UDim2.fromScale(mineProgress, 1)
				else
					barBg.Visible = false
					promptHint.Visible = true
					promptHint.Text = if os.clock()<fullUntil then "Рюкзак полон · освободи ячейку" elseif hasDrill then "Удерживай ЛКМ или E" else "Для добычи возьми бур"
				end
			end
		end
	end)
end

return MiningClient
