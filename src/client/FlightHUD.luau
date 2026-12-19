-- Flight instruments share the mining HUD palette.
local player = game:GetService("Players").LocalPlayer
local HUD = {}
HUD.__index = HUD

local rust = Color3.fromRGB(255, 162, 106)
local ice = Color3.fromRGB(137, 227, 246)
local ivory = Color3.fromRGB(255, 242, 227)

local function panel(parent, name, y, w, h)
	local f = Instance.new("Frame")
	f.Name = name
	f.AnchorPoint = Vector2.new(.5,1)
	f.Position = UDim2.new(.5,0,1,y)
	f.Size = UDim2.fromOffset(w,h)
	f.BackgroundColor3 = Color3.fromRGB(22,18,19)
	f.BackgroundTransparency = .21
	f.BorderSizePixel = 0
	f.Parent = parent
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0,10)
	corner.Parent = f
	local stroke = Instance.new("UIStroke")
	stroke.Color = rust
	stroke.Transparency = .72
	stroke.Parent = f
	return f
end

local function label(parent, text, x, y, w, h, color, size)
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Font = Enum.Font.GothamMedium
	l.TextColor3 = color
	l.TextSize = size
	l.Text = text
	l.Size = UDim2.fromOffset(w,h)
	l.Position = UDim2.fromOffset(x,y)
	l.Parent = parent
	return l
end

function HUD.new()
	local self = setmetatable({}, HUD)
	local gui = Instance.new("ScreenGui")
	gui.Name = "MarsFlightHUD"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 6
	gui.Parent = player:WaitForChild("PlayerGui")
	self.gui = gui
	local prompt = panel(gui,"Board",-76,222,40)
	label(prompt,"[F]   Сесть в корабль",0,0,222,40,ivory,16)
	self.prompt = prompt
	prompt.Visible = false

	local instruments = panel(gui,"Instruments",-20,646,94)
	self.instruments = instruments
	self.scale = Instance.new("UIScale",instruments)
	for i,t in {"ВЫСОТА","СКОРОСТЬ","СРЕДА"} do
		label(instruments,t,8+(i-1)*150,9,150,16,rust,11)
	end
	self.alt = label(instruments,"",8,26,150,28,ivory,20)
	self.speed = label(instruments,"",158,26,150,28,ivory,20)
	self.zone = label(instruments,"",308,26,150,28,ivory,17)
	self.power = label(instruments,"",478,9,148,16,ice,11)
	local track = Instance.new("Frame")
	track.Position = UDim2.fromOffset(480,37)
	track.Size = UDim2.fromOffset(144,6)
	track.BorderSizePixel = 0
	track.BackgroundColor3 = Color3.fromRGB(88,74,71)
	track.Parent = instruments
	self.bar = track:Clone()
	self.bar.Position = UDim2.fromScale(0,0)
	self.bar.Parent = track
	label(instruments,"W вперёд  •  S тормоз  •  A/D крен  •  Мышь  •  Shift ускор.  •  Space/Ctrl высота  •  V камера  •  R планета  •  F посадка/выход",0,59,646,27,ivory,13)
	local aim = label(gui,"·",0,0,20,20,ice,30)
	aim.AnchorPoint = Vector2.new(.5,.5)
	aim.Position = UDim2.fromScale(.5,.5)
	aim.TextStrokeTransparency = .45
	self.aim = aim
	instruments.Visible = false
	aim.Visible = false
	return self
end

function HUD:update(ship,near,preview)
	self.prompt.Visible = near and not preview and not ship.active
	self.instruments.Visible = ship.active
	self.aim.Visible = ship.active and not ship.survey
	if not ship.active then return end
	self.scale.Scale = math.clamp((workspace.CurrentCamera.ViewportSize.X-20)/646,.52,1)
	local h = math.max(0,ship.altitude)
	self.alt.Text = if h < 10000 then ("%.0f м"):format(h) else ("%.1f км"):format(h/1000)
	self.speed.Text = ("%.0f м/с"):format(ship.velocity.Magnitude)
	self.zone.Text = if ship.landing then "Автопосадка" elseif ship.search then "Поиск площадки"
		elseif ship.messageUntil > os.clock() then "Нет площадки"
		elseif h < 80 then "Поверхность" elseif h < 42000 then "Атмосфера" else "Космос"
	local color = if ship.boost then rust else ice
	self.power.TextColor3 = color
	self.bar.BackgroundColor3 = color
	self.bar.Size = UDim2.fromScale(ship.power,1)
	self.power.Text = (if ship.boost then "ФОРСАЖ  " else "ТЯГА  ") .. math.round(ship.power*100) .. "%"
end

return HUD
