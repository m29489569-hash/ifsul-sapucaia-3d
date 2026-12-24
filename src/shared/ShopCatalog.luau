--!strict
-- Catálogo da Loja de Laços. Todo item é comprado apenas com moedas ganhas no jogo.
-- Os atributos alimentam LassoMath (servidor e cliente usam os mesmos números).

export type LassoItem = {
	id: string,
	name: string,
	rarity: string,
	coinPrice: number,
	strength: number, -- multiplica a velocidade com que a criatura cansa
	control: number, -- divide a velocidade com que a tensão sobe
	range: number, -- alcance máximo do arremesso (studs)
	ropeColor: Color3,
	accentColor: Color3,
}

local ShopCatalog = {}

ShopCatalog.DefaultId = "corda_simples"

ShopCatalog.Items = {
	{
		id = "corda_simples",
		name = "Corda Simples",
		rarity = "Comum",
		coinPrice = 0,
		strength = 1,
		control = 1,
		range = 90,
		ropeColor = Color3.fromRGB(205, 170, 110),
		accentColor = Color3.fromRGB(92, 184, 92),
	},
	{
		id = "couro_campeiro",
		name = "Couro Campeiro",
		rarity = "Incomum",
		coinPrice = 350,
		strength = 1.15,
		control = 1.1,
		range = 105,
		ropeColor = Color3.fromRGB(150, 84, 44),
		accentColor = Color3.fromRGB(56, 152, 236),
	},
	{
		id = "trancado_oito",
		name = "Trançado de Oito",
		rarity = "Raro",
		coinPrice = 1800,
		strength = 1.3,
		control = 1.25,
		range = 120,
		ropeColor = Color3.fromRGB(226, 200, 150),
		accentColor = Color3.fromRGB(168, 85, 247),
	},
	{
		id = "laco_minuano",
		name = "Laço Minuano",
		rarity = "Épico",
		coinPrice = 7500,
		strength = 1.5,
		control = 1.45,
		range = 140,
		ropeColor = Color3.fromRGB(120, 226, 255),
		accentColor = Color3.fromRGB(236, 72, 153),
	},
	{
		id = "laco_farroupilha",
		name = "Laço Farroupilha",
		rarity = "Lendário",
		coinPrice = 30000,
		strength = 1.8,
		control = 1.7,
		range = 165,
		ropeColor = Color3.fromRGB(255, 206, 60),
		accentColor = Color3.fromRGB(250, 204, 21),
	},
} :: { LassoItem }

local byId: { [string]: LassoItem } = {}
for _, item in ipairs(ShopCatalog.Items) do
	byId[item.id] = item
end

function ShopCatalog.GetById(id: string): LassoItem?
	return byId[id]
end

function ShopCatalog.GetOrDefault(id: unknown): LassoItem
	local item = if typeof(id) == "string" then byId[id] else nil
	return item or byId[ShopCatalog.DefaultId]
end

function ShopCatalog.DescribeStats(item: LassoItem): string
	return string.format(
		"Força +%d%%\nControle +%d%%\nAlcance %d m",
		math.round((item.strength - 1) * 100),
		math.round((item.control - 1) * 100),
		math.round(item.range * 0.28)
	)
end

return ShopCatalog
