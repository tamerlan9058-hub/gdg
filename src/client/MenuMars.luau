-- Рисуем планету один раз, частями, без загрузки внешней текстуры.
local AssetService = game:GetService("AssetService")
local N = 512
local SIZE = Vector2.new(N, N)

local function render(parent: Frame)
	local image = AssetService:CreateEditableImage({ Size = SIZE })
	if not image then return end
	local pixels = buffer.create(N * N * 4)
	for j = 0, N - 1 do
		local y = (j + 0.5) / (N * 0.46) - 1 / 0.92
		for i = 0, N - 1 do
			local x = (i + 0.5) / (N * 0.46) - 1 / 0.92
			local d = x*x + y*y
			local r, g, b, a
			if d < 1 then
				local z = math.sqrt(1 - d)
				local light = math.max(0, -0.79*x - 0.54*y + 0.23*z)
				local u, v = x*2 + 8, y*3 - x
				local dust = math.noise(u, v, z*2)
				local terrain = math.noise(u*3, v*4 + dust*2, z*6)
					+ 0.52*math.noise(u*9, v*10, z*14)
					+ 0.3*math.noise(u*31, v*43, z*62)
					+ 0.18*math.noise(u*91, v*100, z*150)
				local rock = math.clamp(0.82 + dust*0.45 + terrain*0.46, 0.26, 1.3)
				local sun = light^0.72 * rock
				local rim = (1-z)^4 * light
				r = 14 + 238*sun + 140*rim
				g = 16 + 97*sun^1.5 + 154*rim
				b = 27 + 52*sun^1.6 + 120*rim
				a = 255
			else
				r, g, b = 255, 121, 70
				a = 150 * math.max(0, -x*.79 - y*.54) * math.exp((1-d)*42)
			end
			local offset = (j*N + i)*4
			buffer.writeu8(pixels, offset, math.min(255,r))
			buffer.writeu8(pixels, offset+1, math.min(255,g))
			buffer.writeu8(pixels, offset+2, math.min(255,b))
			buffer.writeu8(pixels, offset+3, a)
		end
		if j % 32 == 0 then task.wait() end
	end
	image:WritePixelsBuffer(Vector2.zero, SIZE, pixels)
	local surface = Instance.new("ImageLabel")
	surface.Size = UDim2.fromScale(1,1)
	surface.BackgroundTransparency = 1
	surface.ImageContent = Content.fromObject(image)
	surface.Parent = parent
	parent.Disc.Visible = false
end

return function(parent: Frame)
	-- Запасной диск на устройствах с ограниченной памятью.
	local disc = Instance.new("Frame")
	disc.Name = "Disc"
	disc.Size = UDim2.fromScale(.92,.92)
	disc.Position = UDim2.fromScale(.04,.04)
	disc.BackgroundColor3 = Color3.new(1,1,1)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(.5,0)
	corner.Parent = disc
	local gradient = Instance.new("UIGradient")
	gradient.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0,Color3.fromRGB(255,202,139)),
		ColorSequenceKeypoint.new(.3,Color3.fromRGB(205,76,44)),
		ColorSequenceKeypoint.new(.68,Color3.fromRGB(15,16,27)),
		ColorSequenceKeypoint.new(1,Color3.fromRGB(12,14,24)),
	})
	gradient.Rotation = 36
	gradient.Parent = disc
	disc.Parent = parent
	task.spawn(function()
		local ok, err = pcall(render, parent)
		if not ok then warn("MenuMars:", err) end
	end)
end
