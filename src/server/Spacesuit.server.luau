-- Шлем и баллон — часть персонажа. Их вместе с ним переставляет чужой CharacterSync,
-- а у владельца прячет штатная камера от первого лица.

local Players = game:GetService("Players")

local rgb = Color3.fromRGB
local WHITE = rgb(235, 239, 242)
local GREY = rgb(191, 202, 211)
local SEAL = rgb(47, 61, 76)
local BLUE = rgb(84, 196, 231)
local UPRIGHT = CFrame.Angles(0, 0, math.pi / 2)

local function attach(suit: Folder, body: BasePart, name: string, shape: Enum.PartType, size: Vector3, offset: CFrame, color: Color3): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Shape = shape
	part.Size = size
	part.Color = color
	part.Material = Enum.Material.SmoothPlastic
	part.CanCollide, part.CanTouch, part.CanQuery = false, false, false
	part.Massless = true
	part.CFrame = body.CFrame * offset
	local weld = Instance.new("WeldConstraint")
	weld.Part0, weld.Part1 = body, part
	weld.Parent = part
	part.Parent = suit
	return part
end

local function equip(character: Model)
	local head = character:FindFirstChild("Head")
	local torso = character:FindFirstChild("UpperTorso") or character:FindFirstChild("Torso")
	if not (head and head:IsA("BasePart") and torso and torso:IsA("BasePart")) then
		return
	end
	for _, item in character:GetChildren() do
		if item:IsA("Accoutrement") or item:IsA("Clothing") or item:IsA("ShirtGraphic") then
			item:Destroy()
		end
	end
	local colors = character:FindFirstChildOfClass("BodyColors") or Instance.new("BodyColors")
	colors.HeadColor3, colors.TorsoColor3 = GREY, WHITE
	colors.LeftArmColor3, colors.RightArmColor3 = WHITE, WHITE
	colors.LeftLegColor3, colors.RightLegColor3 = GREY, GREY
	colors.Parent = character

	local suit = Instance.new("Folder")
	suit.Name = "Spacesuit"
	-- У R6 голова вдвое шире своей высоты, у R15 размеры зависят от аватара.
	local d = math.max(head.Size.X * 1.05, head.Size.Y * 1.6, head.Size.Z * 1.5)
	local helmet = attach(suit, head, "Helmet", Enum.PartType.Ball, Vector3.one * d, CFrame.identity, rgb(128, 201, 235))
	helmet.Material = Enum.Material.Glass
	helmet.Transparency = 0.42
	helmet.CastShadow = false
	attach(suit, head, "Collar", Enum.PartType.Cylinder, Vector3.new(0.16, d * 0.8, d * 0.8),
		CFrame.new(0, -d * 0.33, 0) * UPRIGHT, SEAL)
	for _, side in { -1, 1 } do
		attach(suit, head, "Earpiece", Enum.PartType.Cylinder, Vector3.new(0.16, 0.48, 0.48),
			CFrame.new(side * d * 0.48, 0, 0), WHITE)
	end

	local back = torso.Size.Z / 2
	attach(suit, torso, "Harness", Enum.PartType.Block, Vector3.new(1.12, 1.42, 0.24), CFrame.new(0, 0, back + 0.09), SEAL)
	local tank = CFrame.new(0, 0, back + 0.52) * UPRIGHT
	attach(suit, torso, "Tank", Enum.PartType.Cylinder, Vector3.new(1.76, 0.84, 0.84), tank, WHITE)
	for _, y in { -0.59, 0.59 } do
		attach(suit, torso, "Band", Enum.PartType.Cylinder, Vector3.new(0.14, 0.87, 0.87), tank * CFrame.new(y, 0, 0), BLUE)
	end
	attach(suit, torso, "Valve", Enum.PartType.Cylinder, Vector3.new(0.18, 0.36, 0.36), tank * CFrame.new(0.97, 0, 0), SEAL)
	suit.Parent = character
end

local function onPlayer(player: Player)
	-- В CharacterAdded одежда может ещё не приехать, а размеры тела — измениться.
	player.CharacterAppearanceLoaded:Connect(equip)
	if not player.CanLoadCharacterAppearance then
		player.CharacterAdded:Connect(equip)
	end
	if player.Character and (player:HasAppearanceLoaded() or not player.CanLoadCharacterAppearance) then
		equip(player.Character)
	end
end

Players.PlayerAdded:Connect(onPlayer)
for _, player in Players:GetPlayers() do
	onPlayer(player)
end
