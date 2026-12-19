-- Экран перехода в мир: на входном сервере игрок сразу отправляется в свой мир (server/Persistence),
-- и пока это идёт, вместо станции видна заставка. Она же остаётся на время телепорта.

local Players = game:GetService("Players")
local TeleportService = game:GetService("TeleportService")

local player = Players.LocalPlayer
local rgb = Color3.fromRGB

local WorldRouting = {}

function WorldRouting.start()
	local gui = Instance.new("ScreenGui")
	gui.Name = "WorldRouting"
	gui.IgnoreGuiInset, gui.ResetOnSpawn, gui.DisplayOrder = true, false, 100
	gui.Enabled = false
	local back = Instance.new("Frame")
	back.Size, back.BackgroundColor3, back.BorderSizePixel = UDim2.fromScale(1, 1), rgb(12, 10, 16), 0
	back.Parent = gui
	local text = Instance.new("TextLabel")
	text.AnchorPoint = Vector2.new(0.5, 0.5)
	text.Position, text.Size = UDim2.fromScale(0.5, 0.5), UDim2.new(1, -40, 0, 40)
	text.BackgroundTransparency = 1
	text.Font, text.TextSize, text.TextColor3 = Enum.Font.GothamBold, 24, rgb(240, 244, 250)
	text.Parent = back
	local hint = text:Clone()
	hint.Position, hint.TextSize, hint.TextColor3 = UDim2.new(0.5, 0, 0.5, 36), 15, rgb(214, 118, 64)
	hint.Font = Enum.Font.GothamMedium
	hint.Text = "COSMOS · база ждёт тебя в твоём мире"
	hint.Parent = back
	gui.Parent = player:WaitForChild("PlayerGui")

	local function update()
		local world = player:GetAttribute("Routing")
		gui.Enabled = world ~= nil
		text.Text = if typeof(world) == "number" and world > 0 then "Летим в мир " .. world .. "…" else "Ищем твой мир…"
		if gui.Enabled then
			pcall(function()
				TeleportService:SetTeleportGui(gui)
			end)
		end
	end
	player:GetAttributeChangedSignal("Routing"):Connect(update)
	update()
end

return WorldRouting
