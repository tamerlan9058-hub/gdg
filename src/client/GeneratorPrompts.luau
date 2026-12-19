-- Одна подсказка вверху для действий с баком. Нажатие и удержание
-- обрабатывают штатные ProximityPrompt, включая сенсорный экран.
local Players=game:GetService("Players")
local TweenService=game:GetService("TweenService")
local icon=require(script.Parent.ItemIcons)
local gui=Instance.new("ScreenGui")
gui.Name="GeneratorControls"
gui.ResetOnSpawn=false
gui.DisplayOrder=12
local row=Instance.new("Frame")
row.BackgroundTransparency=1
row.AnchorPoint=Vector2.new(.5,.5)
row.Position=UDim2.fromScale(.5,.21)
row.Size=UDim2.fromOffset(438,46)
row.Parent=gui
local scale=Instance.new("UIScale")
scale.Parent=row
local layout=Instance.new("UIListLayout")
layout.FillDirection=Enum.FillDirection.Horizontal
layout.HorizontalAlignment=Enum.HorizontalAlignment.Center
layout.SortOrder=Enum.SortOrder.LayoutOrder
layout.Padding=UDim.new(0,8)
layout.Parent=row
local function fit()
	scale.Scale=math.clamp((gui.AbsoluteSize.X-20)/438,.25,1)
end
gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
gui.Parent=Players.LocalPlayer:WaitForChild("PlayerGui")
fit()

local function round(parent,radius)
	local u=Instance.new("UICorner")
	u.CornerRadius=UDim.new(0,radius)
	u.Parent=parent
end

return function(prompt)
	local button
	local function hide()
		if button then button:Destroy() button=nil end
	end
	prompt.Destroying:Connect(hide)
	prompt.PromptHidden:Connect(hide)
	prompt.PromptShown:Connect(function(input)
		hide()
		local ice=prompt.Name=="Ice"
		local b=Instance.new("TextButton")
		button=b
		b.Text=""
		b.Name=prompt.Name
		b.LayoutOrder=if ice then 1 else 2
		b.BackgroundColor3=Color3.fromRGB(18,26,39)
		b.BackgroundTransparency=.06
		b.Size=UDim2.fromOffset(if ice then 184 else 242,46)
		round(b,10)
		b.Parent=row
		local key=Instance.new("TextLabel")
		key.Font=Enum.Font.GothamBold
		key.TextSize=14
		key.TextColor3=Color3.new(1,1,1)
		key.Text=if input==Enum.ProximityPromptInputType.Touch then (if ice then "+" else "↑") else prompt.KeyboardKeyCode.Name
		key.BackgroundColor3=Color3.fromRGB(56,71,94)
		key.Size,key.Position=UDim2.fromOffset(27,27),UDim2.fromOffset(9,9)
		round(key,6)
		key.Parent=b
		local image=Instance.new("Frame")
		image.BackgroundTransparency=1
		image.Size,image.Position=UDim2.fromOffset(34,34),UDim2.fromOffset(42,6)
		icon(image,if ice then "Ice" else "Rare")
		image.Parent=b
		local label=Instance.new("TextLabel")
		label.BackgroundTransparency=1
		label.Font=Enum.Font.GothamBold
		label.TextSize=13
		label.TextColor3=Color3.new(1,1,1)
		label.Size,label.Position=UDim2.new(1,-82,1,0),UDim2.fromOffset(76,0)
		label.Name,label.Text="Action",prompt.ActionText
		label.Parent=b
		local progress=Instance.new("Frame")
		progress.Name="Progress"
		progress.BorderSizePixel=0
		progress.BackgroundColor3=Color3.fromRGB(255,191,87)
		progress.Position,progress.Size=UDim2.new(0,6,1,-4),UDim2.fromOffset(0,3)
		progress.Parent=b
		b.InputBegan:Connect(function(event)
			if event.UserInputType==Enum.UserInputType.Touch or event.UserInputType==Enum.UserInputType.MouseButton1 then
				prompt:InputHoldBegin()
			end
		end)
		b.InputEnded:Connect(function(event)
			if event.UserInputType==Enum.UserInputType.Touch or event.UserInputType==Enum.UserInputType.MouseButton1 then
				prompt:InputHoldEnd()
			end
		end)
	end)
	prompt:GetPropertyChangedSignal("ActionText"):Connect(function()
		if button then button.Action.Text=prompt.ActionText end
	end)
	local tween
	prompt.PromptButtonHoldBegan:Connect(function()
		if not button then return end
		tween=TweenService:Create(button.Progress, TweenInfo.new(prompt.HoldDuration,Enum.EasingStyle.Linear),{Size=UDim2.new(1,-12,0,3)})
		tween:Play()
	end)
	prompt.PromptButtonHoldEnded:Connect(function()
		if tween then tween:Cancel() tween=nil end
		if button then button.Progress.Size=UDim2.fromOffset(0,3) end
	end)
end
