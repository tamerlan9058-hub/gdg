-- На первой высадке предлагаем урок. Шаг меняет сервер после успешного
-- действия. Окна подтверждения останавливают движение, задания — нет.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local Input = game:GetService("UserInputService")
local player = Players.LocalPlayer
local choice = require(RS.Shared.Remotes).get("TutorialChoice")
local Spec = require(RS.Shared.BuildingSpec)
local Settings = require(script.Parent.Settings)
local Buildings = require(script.Parent.Buildings)
local Menu = require(script.Parent.BuildingMenu)
local Inventory = require(script.Parent.Inventory)
local View = require(script.Parent.TutorialView)
local Tutorial = {}

local phase = "waiting"
local ui, skipKey, readyAt, finishedAt
local rock, nextSearch = nil, 0

local function modal(open)
	Settings.tutorialOpen = open
	ui.offer.Visible = open and phase == "waiting"
	ui.confirm.Visible = open and phase == "confirm"
	ui.task.Visible, ui.marker.Visible = false, false
	Input.MouseIconEnabled = Settings.mouseFree()
	Input.MouseBehavior = if Settings.mouseFree() then Enum.MouseBehavior.Default else Enum.MouseBehavior.LockCenter
end

local function unlock()
	Menu.suggest(nil)
	Settings.setLesson(nil)
	if skipKey then skipKey:Disconnect() skipKey = nil end
end

local function close()
	phase = "closed"
	if ui then
		modal(false)
		ui.gui:Destroy()
		ui = nil
	end
	unlock()
end

local function skip()
	if phase ~= "playing" or Input:GetFocusedTextBox() then return end
	phase = "confirm"
	modal(true)
end

local function leave(confirmed)
	if phase ~= "confirm" then return end
	if confirmed then
		choice:FireServer(false)
		close()
	else
		phase = "playing"
		modal(false)
	end
end

local function answer(accepted)
	if phase ~= "waiting" or not Settings.tutorialOpen then return end
	choice:FireServer(accepted)
	if not accepted then close() return end
	phase = "starting"
	modal(false)
	skipKey = RS.Inputs.Settings.SkipTutorial.Pressed:Connect(skip)
end

local function equip(id, name, hint)
	if Inventory.selectedId() == id then return hint end
	local slot = Inventory.hotkey(id)
	if slot then return "Нажми "..slot..", чтобы взять "..name.."." end
	return "Ждём "..name.." на панели предметов."
end

local stages = {
	Floor = {2, "Положи пол", "Наведи прицел на землю сбоку от флага. Когда пол станет зелёным, нажми ЛКМ."},
	Window = {3, "Стена с окном", "Наведи прицел на край своего пола. Когда стена станет зелёной, нажми ЛКМ."},
	Roof = {4, "Добавь крышу", "Наведи прицел на свой пол у стены и нажми ЛКМ. Крыша встанет сверху."},
}

local function guide(step, rocks)
	local part = stages[step]
	if part then
		local hint = if Buildings.selectedKind() == step then part[3]
			else "Нажми ПКМ и выбери «"..Spec.defs[step].name.."». Остальные детали пока закрыты."
		local icon = if Inventory.selectedId()=="Blueprint" then step else "Blueprint"
		ui.show(part[1],part[2],equip("Blueprint","чертёж",hint),icon)
	elseif step == "Flag" then
		ui.show(1,"Поставь флаг",equip("Flag","флаг","Отойди от корабля. Наведи прицел на землю рядом и нажми ЛКМ."),"Flag")
	elseif step == "Drill" then
		ui.show(5,"Добудь руду",equip("Drill","бур","Подойди к метке руды. Наведи прицел на кристаллы и удерживай ЛКМ."),"Drill")
		local root = player.Character:FindFirstChild("HumanoidRootPart")
		if root and os.clock() >= nextSearch then
			rock = rocks:nearestOre(root.Position)
			nextSearch = os.clock() + .4
		end
		if root and rock and rock.Parent and rock:GetAttribute("Mineable") then
			local position = rock:GetPivot().Position
			ui.pointAt(position, (position-root.Position).Magnitude)
		end
	end
end

function Tutorial.update(onSurface: boolean, rocks)
	if phase == "closed" then return end
	if ui then ui.marker.Visible = false end
	local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
	if not onSurface or not humanoid or humanoid.Health <= 0 then
		if phase ~= "waiting" then
			if phase ~= "done" then choice:FireServer(false) end
			close()
		elseif readyAt then
			readyAt = nil
			if ui then modal(false) end
			unlock()
		end
		return
	end

	if phase == "waiting" then
		local answered = player:GetAttribute("TutorialAnswered")
		if answered then close() return end
		if not Settings.tutorialOpen and Settings.mouseFree() then return end
		if not readyAt then
			Settings.setLesson("Offer")
			readyAt = os.clock()+.55
		end
		if answered == nil or os.clock() < readyAt then return end
		if not ui then ui = View.new(answer,skip,leave) end
		if not Settings.tutorialOpen then modal(true) end
		return
	end

	local step = player:GetAttribute("TutorialStep")
	if phase == "starting" then
		if not step then return end
		phase = "playing"
	end
	if phase ~= "done" and not step then
		phase, finishedAt = "done", os.clock()
		modal(false)
		unlock()
	end
	if phase == "done" then
		if os.clock() - finishedAt >= 6 then close() return end
		if Settings.mouseFree() then ui.task.Visible = false return end
		ui.show(6,"Обучение пройдено!","Все действия открыты. B — инвентарь. Лёд пополняет кислород.","Ice")
		return
	end
	if phase == "confirm" then return end
	if Settings.lesson ~= step then
		Settings.setLesson(step)
		Menu.suggest(if stages[step] then step else nil, skip)
	end
	if Settings.mouseFree() then
		ui.task.Visible = false
	else
		guide(step, rocks)
	end
end

return Tutorial
