-- Остаток в баллоне приходит с сервера. По местным часам его не отсчитываем:
-- на станции и в кабине запас не меняется, а заправку должен подтвердить сервер.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Spec = require(Shared:WaitForChild("OxygenSpec"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Inventory = require(script.Parent.Inventory)
local Settings = require(script.Parent.Settings)

local player = Players.LocalPlayer
local rgb = Color3.fromRGB
local ICE = rgb(115, 228, 255)
local LOW = rgb(255, 92, 83)

local Oxygen = {}

local function makeBeep(): AudioPlayer
	local beep = Instance.new("AudioPlayer")
	beep.Name = "LowOxygen"
	beep.Asset = "rbxasset://sounds/electronicpingshort.wav"
	beep.Volume = 0.65
	beep.Parent = SoundService
	local output = Instance.new("AudioDeviceOutput")
	output.Parent = beep
	local wire = Instance.new("Wire")
	wire.SourceInstance, wire.TargetInstance = beep, output
	wire.Parent = beep
	return beep
end

local function buildHud()
	local gui = Instance.new("ScreenGui")
	gui.Name = "Oxygen"
	gui.IgnoreGuiInset = true
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 4

	-- Два градиента оставляют центр прозрачным при любом соотношении сторон.
	local edges = Instance.new("Frame")
	edges.Name = "Edges"
	edges.Size = UDim2.fromScale(1, 1)
	edges.BackgroundTransparency = 1
	edges.Visible = false
	edges.Parent = gui
	for _, angle in { 0, 90 } do
		local shade = Instance.new("Frame")
		shade.Size = UDim2.fromScale(1, 1)
		shade.BackgroundColor3 = rgb(12, 3, 5)
		shade.BorderSizePixel = 0
		shade.Parent = edges
		local gradient = Instance.new("UIGradient")
		gradient.Rotation = angle
		gradient.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.13),
			NumberSequenceKeypoint.new(0.28, 1),
			NumberSequenceKeypoint.new(0.72, 1),
			NumberSequenceKeypoint.new(1, 0.13),
		})
		gradient.Parent = shade
	end

	local panel = Instance.new("Frame")
	panel.Name = "Gauge"
	panel.AnchorPoint = Vector2.new(0, 1)
	panel.Size = UDim2.fromOffset(216, 46)
	panel.BackgroundColor3 = rgb(22, 18, 19)
	panel.BackgroundTransparency = 0.21
	panel.BorderSizePixel = 0
	panel.Parent = gui
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 9)
	corner.Parent = panel
	local stroke = Instance.new("UIStroke")
	stroke.Color = ICE
	stroke.Transparency = 0.68
	stroke.Parent = panel
	local function place()
		-- В узком окне над хотбаром и приборами корабля.
		panel.Position = UDim2.new(0, 16, 1, if gui.AbsoluteSize.X < 1130 then -126 else -16)
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(place)

	local percent = Instance.new("TextLabel")
	percent.Name = "Percent"
	percent.BackgroundTransparency = 1
	percent.Position = UDim2.fromOffset(12, 4)
	percent.Size = UDim2.fromOffset(88, 22)
	percent.Font = Enum.Font.GothamBold
	percent.TextSize = 16
	percent.TextXAlignment = Enum.TextXAlignment.Left
	percent.Parent = panel
	local time = Instance.new("TextLabel")
	time.Name = "Remaining"
	time.BackgroundTransparency = 1
	time.Position = UDim2.fromOffset(96, 4)
	time.Size = UDim2.fromOffset(108, 22)
	time.Font = Enum.Font.GothamMedium
	time.TextSize = 14
	time.TextColor3 = rgb(255, 242, 227)
	time.TextXAlignment = Enum.TextXAlignment.Right
	time.Parent = panel

	local track = Instance.new("Frame")
	track.Name = "Track"
	track.Position = UDim2.fromOffset(12, 30)
	track.Size = UDim2.new(1, -24, 0, 6)
	track.BorderSizePixel = 0
	track.BackgroundColor3 = rgb(79, 77, 80)
	track.Parent = panel
	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.BorderSizePixel = 0
	fill.Parent = track
	gui.Parent = player:WaitForChild("PlayerGui")
	place()

	local beep = makeBeep()
	local previous = 100
	local function redraw()
		local value = player:GetAttribute("Oxygen") or 100
		local seconds = math.ceil(value * Spec.CAPACITY / 100)
		local color = if value <= 25 then LOW else ICE
		percent.Text = ("O₂  %d%%"):format(math.ceil(value))
		-- Под куполом генератора баллон не тратится, а пополняется (server/OxygenStore).
		time.Text = if player:GetAttribute("TutorialStep") then "пауза · урок"
			elseif player:GetAttribute("Sheltered") then "под куполом"
			else ("осталось %d:%02d"):format(seconds // 60, seconds % 60)
		percent.TextColor3, fill.BackgroundColor3, stroke.Color = color, color, color
		fill.Size = UDim2.fromScale(value / 100, 1)
		edges.Visible = value <= 0
		-- Один писк на пересечении порога, а не на каждом шаге до конца баллона.
		if previous > 10 and value <= 10 then
			beep:Play()
		end
		previous = value
	end
	player:GetAttributeChangedSignal("Oxygen"):Connect(redraw)
	player:GetAttributeChangedSignal("TutorialStep"):Connect(redraw)
	player:GetAttributeChangedSignal("Sheltered"):Connect(redraw)
	redraw()
end

function Oxygen.start()
	buildHud()
	local refill = Remotes.get("RefillOxygen")
	local context = ReplicatedStorage:WaitForChild("Inputs"):WaitForChild("Inventory")
	local use = context:WaitForChild("Use") :: InputAction
	local press = 0
	use.Released:Connect(function()
		press += 1
	end)
	use.Pressed:Connect(function()
		local current = press
		local character = player.Character
		while character and character == player.Character and current == press and Inventory.selectedId() == "Ice" do
			if Settings.lesson or Settings.building or Settings.mouseFree() or UserInputService:GetFocusedTextBox() or character:GetAttribute("Piloting")
				or workspace.CurrentCamera.CameraType == Enum.CameraType.Scriptable then
				return
			end
			local value = player:GetAttribute("Oxygen") or 100
			if value >= 100 then
				return
			end
			refill:FireServer(character, Inventory.selectedSlot())
			-- После последней порции остановимся, иначе уже через полсекунды на поверхности
			-- потратим следующий лёд на полсекунды дыхания.
			if (100 - value) * Spec.CAPACITY / 100 <= Spec.ICE_SECONDS then
				return
			end
			task.wait(Spec.REFILL_INTERVAL)
		end
	end)
end

return Oxygen
