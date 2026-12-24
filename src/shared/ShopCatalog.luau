--!strict
-- Catálogo da loja: laços, mochilas, tênis e rastros. Tudo é comprado apenas com moedas ganhas no jogo.
-- Laço alimenta LassoMath, mochila define quantas capturas cabem nas costas, tênis acelera o treino
-- e rastro é só visual. O que está em uso fica público nos atributos Lasso, Bag, Shoes e Trail do Player.

export type Item = {
	id: string,
	kind: string, -- "lasso" | "bag" | "shoes" | "trail"
	name: string,
	rarity: string,
	coinPrice: number,
	rebirths: number, -- renascimentos exigidos para comprar
	accentColor: Color3,
	-- Laço
	strength: number, -- multiplica a velocidade com que a criatura cansa
	control: number, -- divide a velocidade com que a tensão sobe
	range: number, -- alcance máximo do arremesso (studs)
	ropeColor: Color3,
	-- Mochila
	capacity: number,
	-- Tênis
	train: number, -- multiplica o treino de corrida
	-- Rastro (vazio = cor da faixa de velocidade)
	colors: { Color3 },
}
export type Kind = { id: string, name: string, attribute: string, default: string }

local ShopCatalog = {}

local rgb = Color3.fromRGB
local RARITY_COLOR = {
	Comum = rgb(92, 184, 92),
	Incomum = rgb(56, 152, 236),
	Raro = rgb(168, 85, 247),
	["Épico"] = rgb(236, 72, 153),
	["Lendário"] = rgb(250, 204, 21),
	["Mítico"] = rgb(255, 96, 60),
} :: { [string]: Color3 }

ShopCatalog.Kinds = {
	{ id = "lasso", name = "Laços", attribute = "Lasso", default = "corda_simples" },
	{ id = "bag", name = "Mochilas", attribute = "Bag", default = "mochila_pano" },
	{ id = "shoes", name = "Tênis", attribute = "Shoes", default = "tenis_velho" },
	{ id = "trail", name = "Rastros", attribute = "Trail", default = "rastro_auto" },
} :: { Kind }

ShopCatalog.Items = {} :: { Item }
local byId: { [string]: Item } = {}

local function add(kind: string, rarity: string, id: string, name: string, price: number, rebirths: number, fields: { [string]: any })
	local item: Item = {
		id = id,
		kind = kind,
		name = name,
		rarity = rarity,
		coinPrice = price,
		rebirths = rebirths,
		accentColor = RARITY_COLOR[rarity],
		strength = fields.strength or 1,
		control = fields.control or 1,
		range = fields.range or 90,
		ropeColor = fields.ropeColor or rgb(205, 170, 110),
		capacity = fields.capacity or 3,
		train = fields.train or 1,
		colors = fields.colors or {},
	}
	table.insert(ShopCatalog.Items, item)
	byId[id] = item
end

add("lasso", "Comum", "corda_simples", "Corda Simples", 0, 0, { strength = 1, control = 1, range = 90, ropeColor = rgb(205, 170, 110) })
add("lasso", "Incomum", "couro_campeiro", "Couro Campeiro", 350, 0, { strength = 1.15, control = 1.1, range = 105, ropeColor = rgb(150, 84, 44) })
add("lasso", "Raro", "trancado_oito", "Trançado de Oito", 1800, 0, { strength = 1.3, control = 1.25, range = 120, ropeColor = rgb(226, 200, 150) })
add("lasso", "Épico", "laco_minuano", "Laço Minuano", 7500, 0, { strength = 1.5, control = 1.45, range = 140, ropeColor = rgb(120, 226, 255) })
add("lasso", "Lendário", "laco_farroupilha", "Laço Farroupilha", 30000, 1, { strength = 1.8, control = 1.7, range = 165, ropeColor = rgb(255, 206, 60) })
add("lasso", "Mítico", "laco_boitata", "Laço do Boitatá", 100000, 3, { strength = 2.1, control = 1.9, range = 180, ropeColor = rgb(255, 104, 40) })
add("lasso", "Mítico", "laco_salamanca", "Laço da Salamanca", 300000, 6, { strength = 2.45, control = 2.1, range = 195, ropeColor = rgb(190, 90, 255) })
add("lasso", "Mítico", "laco_cruzeiro", "Laço Cruzeiro do Sul", 900000, 10, { strength = 2.9, control = 2.3, range = 210, ropeColor = rgb(236, 246, 255) })

add("bag", "Comum", "mochila_pano", "Mochila de Pano", 0, 0, { capacity = 3 })
add("bag", "Raro", "mochila_escolar", "Mochila Escolar", 2500, 0, { capacity = 4 })
add("bag", "Épico", "mala_garupa", "Mala de Garupa", 20000, 1, { capacity = 5 })
add("bag", "Lendário", "mochila_trilha", "Mochila de Trilha", 120000, 4, { capacity = 6 })

add("shoes", "Comum", "tenis_velho", "Tênis Velho", 0, 0, { train = 1 })
add("shoes", "Incomum", "tenis_feira", "Tênis de Feira", 150, 0, { train = 1.15 })
add("shoes", "Raro", "bota_campeira", "Bota Campeira", 1200, 0, { train = 1.35 })
add("shoes", "Épico", "tenis_corrida", "Tênis de Maratona", 9000, 0, { train = 1.6 })
add("shoes", "Lendário", "patins_turbo", "Patins Turbo", 60000, 2, { train = 2 })
add("shoes", "Mítico", "bota_raio", "Botas do Raio", 350000, 6, { train = 2.6 })

add("trail", "Comum", "rastro_auto", "Rastro de Velocidade", 0, 0, {})
add("trail", "Incomum", "rastro_ifsul", "Verde IFSul", 400, 0, { colors = { rgb(52, 198, 92), rgb(220, 40, 50) } })
add("trail", "Incomum", "rastro_chimarrao", "Chimarrão", 1000, 0, { colors = { rgb(120, 170, 60), rgb(230, 240, 200) } })
add("trail", "Raro", "rastro_minuano", "Vento Minuano", 3000, 0, { colors = { rgb(210, 245, 255), rgb(70, 160, 255) } })
add("trail", "Épico", "rastro_fogo", "Fogo do Boitatá", 10000, 0, { colors = { rgb(255, 230, 80), rgb(255, 60, 20) } })
add("trail", "Lendário", "rastro_farrapo", "Farroupilha", 35000, 1, { colors = { rgb(0, 150, 60), rgb(230, 30, 40), rgb(255, 214, 30) } })
add("trail", "Mítico", "rastro_arco_iris", "Arco-íris", 150000, 3, {
	colors = { rgb(255, 70, 70), rgb(255, 210, 50), rgb(80, 220, 100), rgb(70, 170, 255), rgb(190, 90, 255) },
})

local kindById: { [string]: Kind } = {}
for _, kind in ipairs(ShopCatalog.Kinds) do
	kindById[kind.id] = kind
end

function ShopCatalog.GetById(id: string): Item?
	return byId[id]
end

function ShopCatalog.GetKind(id: string): Kind
	return kindById[id]
end

-- Item em uso de um tipo; id desconhecido ou de outro tipo vira o item inicial
function ShopCatalog.Resolve(kind: string, id: unknown): Item
	local item = if typeof(id) == "string" then byId[id] else nil
	return if item and item.kind == kind then item else byId[kindById[kind].default]
end

function ShopCatalog.WornBy(player: Player, kind: string): Item
	return ShopCatalog.Resolve(kind, player:GetAttribute(kindById[kind].attribute))
end

-- Laço (o tipo mais usado)
function ShopCatalog.GetOrDefault(id: unknown): Item
	return ShopCatalog.Resolve("lasso", id)
end

function ShopCatalog.CapacityOf(player: Player): number
	return ShopCatalog.WornBy(player, "bag").capacity
end

function ShopCatalog.DescribeStats(item: Item): string
	if item.kind == "bag" then
		return string.format("Carrega até %d capturas", item.capacity)
	elseif item.kind == "shoes" then
		return if item.train == 1 then "Treino normal" else string.format("Ganha velocidade\n%d%% mais rápido", math.round((item.train - 1) * 100))
	elseif item.kind == "trail" then
		return if #item.colors == 0 then "Muda de cor com a velocidade" else "Só visual"
	end
	return string.format(
		"Força +%d%%\nControle +%d%%\nAlcance %d m",
		math.round((item.strength - 1) * 100),
		math.round((item.control - 1) * 100),
		math.round(item.range * 0.28)
	)
end

function ShopCatalog.TrailSequence(item: Item): ColorSequence?
	local n = #item.colors
	if n < 2 then
		return nil
	end
	local keys = {}
	for i, color in ipairs(item.colors) do
		table.insert(keys, ColorSequenceKeypoint.new((i - 1) / (n - 1), color))
	end
	return ColorSequence.new(keys)
end

return ShopCatalog
