-- Предметы инвентаря: общий список для сервера (server/InventoryStore) и клиента (client/Inventory).
-- id совпадает с типом ресурса жилы (PlanetRocks.RESOURCES): добытое сразу ложится в инвентарь.

local rgb = Color3.fromRGB

export type Item = {
	name: string,
	-- Сколько штук в одной ячейке.
	stack: number,
	-- Цвет предмета и сокращение для цен в меню строительства.
	color: Color3,
	short: string,
}

local Items = {}

-- Ячеек всего и сколько из них — хотбар (первые).
Items.SLOTS = 36
Items.HOTBAR = 9

Items.defs = {
	Drill = { name = "Бур", stack = 1, color = rgb(255, 196, 150), short = "БУР" },
	Flag = { name = "Флаг", stack = 1, color = rgb(188, 63, 63), short = "ФЛАГ" },
	-- В руке включает стройку (client/Buildings).
	Blueprint = { name = "Чертёж", stack = 1, color = rgb(86, 150, 232), short = "ПЛАН" },
	-- В руке ломает свои постройки (client/Buildings).
	Hammer = { name = "Киянка", stack = 1, color = rgb(196, 160, 112), short = "КИЯН" },
	-- Автомат с оптикой против ночных тварей (client/Weapon, server/Weapons).
	Rifle = { name = "Автомат «Ка-7»", stack = 1, color = rgb(232, 238, 244), short = "КА-7" },
	Metal = { name = "Железная руда", stack = 999, color = rgb(218, 154, 108), short = "Fe" },
	Ice = { name = "Лёд (O₂)", stack = 999, color = rgb(115, 228, 255), short = "O₂" },
	Rare = { name = "Ксено", stack = 999, color = rgb(255, 178, 56), short = "Кс" },
	Copper = { name = "Медь", stack = 999, color = rgb(214, 118, 64), short = "Cu" },
	Silicon = { name = "Кремний", stack = 999, color = rgb(122, 140, 214), short = "Si" },
	Lithium = { name = "Литий", stack = 999, color = rgb(240, 160, 214), short = "Li" },
} :: { [string]: Item }

-- Содержимое хотбара при первом входе в мир. Материалов хватает ровно
-- на пол, стену с окном и крышу. Лёд даёт минуту дыхания в скафандре.
Items.STARTER = {
	{ id = "Drill", count = 1 }, { id = "Flag", count = 1 },
	{ id = "Blueprint", count = 1 }, { id = "Hammer", count = 1 },
	{ id = "Metal", count = 12 }, { id = "Silicon", count = 2 }, { id = "Ice", count = 6 },
	{ id = "Rifle", count = 1 },
}

return Items
