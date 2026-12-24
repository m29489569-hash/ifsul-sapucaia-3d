--!strict
-- As 60 criaturas: 12 vivem nas três cidades e cada cidade tem mais 16 só dela.
-- Os números saem da raridade e da cidade (mais longe do IFSul = mais rápida e mais valiosa).
-- O visual fica em client/CreatureModels e client/CreatureDesigns.

export type Species = {
	id: string,
	name: string,
	rarity: string,
	lore: string,
	city: string, -- "all" | "sapucaia" | "sao_leopoldo" | "portao"
	habitat: string, -- "any" | "campus" (ruas em volta do IFSul) | "avenue" (avenidas e rodovias)
	flee: number, -- velocidade de fuga (studs/s)
	power: number, -- quão rápido a tensão sobe
	stamina: number, -- segundos de puxada ideal para cansar
	coins: number,
	massMin: number,
	massMax: number,
}

local CreatureCatalog = {}

CreatureCatalog.RarityColors = {
	Comum = Color3.fromRGB(150, 220, 150),
	Incomum = Color3.fromRGB(90, 180, 250),
	Raro = Color3.fromRGB(190, 120, 255),
	["Épico"] = Color3.fromRGB(255, 100, 170),
	["Lendário"] = Color3.fromRGB(255, 200, 40),
} :: { [string]: Color3 }

CreatureCatalog.Rarities = { "Comum", "Incomum", "Raro", "Épico", "Lendário" }

CreatureCatalog.RarityRank = {
	Comum = 1,
	Incomum = 2,
	Raro = 3,
	["Épico"] = 4,
	["Lendário"] = 5,
} :: { [string]: number }

CreatureCatalog.Cities = {
	{ id = "sapucaia", name = "Sapucaia do Sul" },
	{ id = "sao_leopoldo", name = "São Leopoldo" },
	{ id = "portao", name = "Portão" },
}

-- Distâncias do câmpus (em metros) usadas para escalonar a raridade
CreatureCatalog.CAMPUS_NEAR_METERS = 400
CreatureCatalog.CAMPUS_MID_METERS = 800

-- Chance de cada raridade no sorteio de aparição (perto do câmpus raros são mais difíceis e muito raros não aparecem)
local RARITY_WEIGHT = { Comum = 62, Incomum = 26, Raro = 9.2, ["Épico"] = 2.3, ["Lendário"] = 0.5 } :: { [string]: number }
local NEAR_WEIGHT = { Comum = 74, Incomum = 23, Raro = 3, ["Épico"] = 0, ["Lendário"] = 0 } :: { [string]: number }
local MID_WEIGHT = { Comum = 66, Incomum = 26, Raro = 6.5, ["Épico"] = 1.5, ["Lendário"] = 0 } :: { [string]: number }

type Base = { flee: number, power: number, stamina: number, coins: number }
local BASE = {
	Comum = { flee = 38, power = 0.61, stamina = 4.5, coins = 15 },
	Incomum = { flee = 53, power = 0.98, stamina = 7, coins = 52 },
	Raro = { flee = 69, power = 1.17, stamina = 9.2, coins = 160 },
	["Épico"] = { flee = 100, power = 1.4, stamina = 13, coins = 700 },
	["Lendário"] = { flee = 130, power = 1.6, stamina = 17, coins = 3500 },
} :: { [string]: Base }

local CITY_SPEED = { all = 1, sapucaia = 1, sao_leopoldo = 1.12, portao = 1.22 } :: { [string]: number }
local CITY_COINS = { all = 1, sapucaia = 1, sao_leopoldo = 1.5, portao = 2.1 } :: { [string]: number }

CreatureCatalog.List = {} :: { Species }
local byId: { [string]: Species } = {}

-- agility: 1 é o normal da raridade; mais ágil foge mais e vale mais
local function add(
	city: string,
	rarity: string,
	id: string,
	name: string,
	massMin: number,
	massMax: number,
	agility: number,
	habitat: string,
	lore: string
)
	local base = BASE[rarity]
	local species: Species = {
		id = id,
		name = name,
		rarity = rarity,
		lore = lore,
		city = city,
		habitat = habitat,
		flee = math.round(base.flee * agility * CITY_SPEED[city]),
		power = base.power * agility ^ 0.4,
		stamina = base.stamina,
		coins = math.round(base.coins * agility * CITY_COINS[city]),
		massMin = massMin,
		massMax = massMax,
	}
	table.insert(CreatureCatalog.List, species)
	byId[id] = species
end

-- ===================== Nas três cidades =====================
add("all", "Comum", "caramelo", "Caramelo Turbo", 9, 28, 0.9, "any", "Conhece todas as lancherias da Vargas e nunca pagou por um xis.")
add("all", "Comum", "pombo", "Pombo da Praça", 0.2, 0.6, 1, "any", "Treinado para roubar pipoca em pleno voo.")
add("all", "Comum", "quero_quero", "Quero-Quero Bravo", 0.2, 0.5, 1.1, "any", "Dono de todo gramado do estado. Não discuta.")
add("all", "Comum", "gato_telhado", "Gato de Telhado", 2.5, 7, 1.05, "any", "Dorme em todas as casas e não mora em nenhuma.")
add("all", "Incomum", "capivara", "Capivara de Mochila", 35, 75, 0.88, "any", "Está sempre indo para a aula. Nunca chegou.")
add("all", "Incomum", "gamba", "Gambá Mascarado", 1, 3.5, 0.98, "any", "O herói que as lixeiras do bairro não pediram.")
add("all", "Incomum", "graxaim", "Graxaim Ligeiro", 4, 8, 1.15, "any", "Desceu do morro atrás de aventura e galinha.")
add("all", "Incomum", "bem_te_vi", "Bem-te-vi Fofoqueiro", 0.05, 0.09, 1.05, "any", "Viu, ouviu e vai contar para a rua inteira.")
add("all", "Raro", "joao_de_barro", "João-de-Barro Pedreiro", 0.05, 0.12, 1.05, "any", "Entrega a obra no prazo. Ninguém acredita.")
add("all", "Raro", "cuia", "Cuia Andante", 0.4, 1.4, 0.98, "any", "Só para quando a água acaba. E a água nunca acaba.")
add("all", "Épico", "lobisomem", "Lobisomem da BR", 90, 190, 1, "avenue", "Aparece no acostamento e ultrapassa caminhão a pé.")
add("all", "Lendário", "boitata", "Boitatá", 220, 600, 1, "any", "A serpente de fogo do pampa. Quem a laça vira história.")

-- ===================== Sapucaia do Sul =====================
add("sapucaia", "Comum", "cone", "Cone Fujão", 2, 5, 0.95, "any", "Cansou de guardar vaga e saiu pelo mundo.")
add("sapucaia", "Comum", "sapo", "Sapo da Sarjeta", 0.2, 0.9, 1, "any", "Previsão do tempo: se ele cantou, vai alagar.")
add("sapucaia", "Comum", "galinha", "Galinha Atravessada", 1.5, 4, 1.05, "any", "Atravessou a rua e se recusa a explicar o motivo.")
add("sapucaia", "Incomum", "ratao", "Ratão do Arroio", 4, 9, 0.95, "any", "Mergulha no arroio e volta limpinho, segundo ele.")
add("sapucaia", "Incomum", "teiu", "Teiú de Muro", 2, 6, 1.08, "any", "Toma sol em cima do muro e não escolhe lado.")
add("sapucaia", "Incomum", "arara", "Arara Fugitiva", 0.9, 1.6, 1.1, "any", "Fugiu do zoológico contando o plano para todo mundo.")
add("sapucaia", "Incomum", "lixeira", "Lixeira Faminta", 6, 18, 0.9, "any", "Come de tudo, mas separa o reciclável.")
add("sapucaia", "Raro", "coruja", "Coruja Bibliotecária", 0.4, 1.2, 0.96, "campus", "Vive perto do IFSul e sabe quem não devolveu o livro.")
add("sapucaia", "Raro", "robo", "Robô do Laboratório", 12, 40, 1.05, "campus", "TCC que passou com dez e saiu para comemorar.")
add("sapucaia", "Raro", "macaco", "Macaco Chaveiro", 2, 5, 1.12, "any", "Abriu a própria jaula e ainda vendeu a chave.")
add("sapucaia", "Raro", "girafa", "Girafa Curiosa", 700, 1200, 0.95, "any", "Lê as conversas de todos os segundos andares.")
add("sapucaia", "Raro", "zebra", "Zebra de Pedestre", 220, 350, 1.05, "any", "Só atravessa na faixa. Às vezes, ela é a faixa.")
add("sapucaia", "Épico", "leao", "Leão de Folga", 150, 240, 1.02, "any", "Pediu um dia de descanso no zoológico e não voltou.")
add("sapucaia", "Épico", "hipopotamo", "Hipopótamo de Boia", 1200, 2600, 0.94, "any", "Leva a boia para o caso de encontrar uma piscina.")
add("sapucaia", "Épico", "vagao", "Vagão Fantasma", 9000, 20000, 1.1, "avenue", "Passa às três da manhã e não para em estação nenhuma.")
add("sapucaia", "Lendário", "dragao_plastico", "Dragão de Plástico", 300, 700, 1.04, "any", "Nasceu numa injetora do IFSul. Cospe fogo e não derrete.")

-- ===================== São Leopoldo =====================
add("sao_leopoldo", "Comum", "cuco", "Cuco Atrasado", 0.1, 0.3, 1, "any", "Saiu do relógio e agora chega na hora que quer.")
add("sao_leopoldo", "Comum", "pretzel", "Pretzel Rolante", 0.1, 0.4, 1.05, "any", "Crocante por fora, veloz por dentro.")
add("sao_leopoldo", "Comum", "salsicha", "Salsicha Comprido", 6, 14, 0.95, "any", "A frente vira a esquina e o resto ainda está em casa.")
add("sao_leopoldo", "Comum", "pato", "Pato Remador", 1, 3, 1, "any", "Rema contra a correnteza do Sinos por esporte.")
add("sao_leopoldo", "Incomum", "dourado", "Dourado do Sinos", 3, 18, 1.12, "any", "O mais rápido do rio, dentro e fora da água.")
add("sao_leopoldo", "Incomum", "tartaruga", "Tartaruga de Patins", 3, 11, 1.1, "any", "Cansou das piadas e comprou patins.")
add("sao_leopoldo", "Incomum", "garca", "Garça Elegante", 0.8, 1.6, 0.98, "any", "Fica numa perna só para economizar sapato.")
add("sao_leopoldo", "Incomum", "cuca", "Cuca de Uva", 0.6, 1.5, 0.92, "any", "Ouviu a palavra lanche e saiu correndo.")
add("sao_leopoldo", "Raro", "ourico", "Ouriço Acadêmico", 1, 4, 0.98, "any", "Faz três cursos e espeta em todos.")
add("sao_leopoldo", "Raro", "lontra", "Lontra Surfista", 5, 14, 1.08, "any", "Espera a onda perfeita debaixo da ponte.")
add("sao_leopoldo", "Raro", "javali", "Javali Blindado", 60, 140, 1.05, "avenue", "Não desvia de nada. Os postes é que desviam.")
add("sao_leopoldo", "Raro", "gaita", "Gaita Desafinada", 6, 11, 0.95, "any", "Toca sozinha e só conhece uma música.")
add("sao_leopoldo", "Épico", "cavalo_fantasma", "Cavalo Fantasma", 320, 480, 1.08, "any", "Galopa pela cidade antiga sem deixar pegada.")
add("sao_leopoldo", "Épico", "urso", "Urso Padeiro", 180, 320, 0.94, "any", "Acorda às quatro para assar pão. Não o atrase.")
add("sao_leopoldo", "Épico", "locomotiva", "Locomotiva Fujona", 15000, 38000, 1.04, "avenue", "Saiu do Museu do Trem e não cabe mais na garagem.")
add("sao_leopoldo", "Lendário", "dragao_sinos", "Serpente do Sinos", 800, 2200, 1.02, "any", "Quando o rio sobe, é ela se espreguiçando.")

-- ===================== Portão =====================
add("portao", "Comum", "ovelha", "Ovelha Despenteada", 35, 80, 0.95, "any", "Perdeu a hora da tosquia e gostou do resultado.")
add("portao", "Comum", "porco", "Porco da Lama", 60, 150, 0.95, "any", "Diz que é tratamento de pele.")
add("portao", "Comum", "galo", "Galo Despertador", 2, 5, 1.05, "any", "Canta às cinco. E às cinco e um. E às cinco e dois.")
add("portao", "Comum", "bergamota", "Bergamota Saltitante", 0.1, 0.3, 1.05, "any", "Rola ladeira abaixo no sol de inverno.")
add("portao", "Incomum", "vaca", "Vaca Conselheira", 350, 600, 0.9, "any", "Dá leite, conselho e carona.")
add("portao", "Incomum", "tatu", "Tatu Escavador", 3, 7, 1.05, "any", "Já abriu três túneis até São Leopoldo.")
add("portao", "Incomum", "bota", "Bota Perdida", 0.8, 1.6, 1, "any", "Procura o outro pé desde 1987.")
add("portao", "Incomum", "cabrito", "Cabrito Alpinista", 12, 35, 1.1, "any", "Já esteve em cima do seu carro.")
add("portao", "Raro", "seriema", "Seriema Fiscal", 1.5, 2.5, 1.12, "avenue", "Confere a velocidade de todo mundo na RS-240.")
add("portao", "Raro", "espantalho", "Espantalho Ambulante", 8, 20, 0.98, "any", "Cansou de ficar parado. Os corvos estão preocupados.")
add("portao", "Raro", "trator", "Trator Selvagem", 1800, 3500, 0.98, "any", "Sem motorista, sem freio e com muita opinião.")
add("portao", "Raro", "guara", "Lobo-Guará Pernudo", 20, 30, 1.08, "any", "Pernas longas, paciência curta.")
add("portao", "Épico", "touro", "Touro Mecânico", 400, 900, 1.02, "any", "Ninguém passou de oito segundos.")
add("portao", "Épico", "mula", "Mula Sem Cabeça", 250, 400, 1.08, "any", "Solta fogo e não vê por onde anda.")
add("portao", "Épico", "onca", "Onça do Morro", 70, 130, 1.05, "any", "Vigia a cidade lá de cima e desce quando tem fome.")
add("portao", "Lendário", "guardiao", "Guardião do Portão", 2500, 6000, 1, "any", "O portão que deu nome à cidade acordou.")

function CreatureCatalog.Get(id: string): Species?
	return byId[id]
end

function CreatureCatalog.CanSpawn(sp: Species, city: string, isCampus: boolean, isAvenue: boolean): boolean
	if sp.city ~= "all" and sp.city ~= city then
		return false
	elseif sp.habitat == "campus" then
		return isCampus
	elseif sp.habitat == "avenue" then
		return isAvenue
	end
	return true
end

-- Sorteia a raridade (mais difícil perto do câmpus) e depois, por igual, uma espécie que possa aparecer neste lugar
function CreatureCatalog.Roll(rng: Random, city: string, isCampus: boolean, isAvenue: boolean, campusMeters: number?): Species
	local weights = if campusMeters and campusMeters < CreatureCatalog.CAMPUS_NEAR_METERS
		then NEAR_WEIGHT
		elseif campusMeters and campusMeters < CreatureCatalog.CAMPUS_MID_METERS then MID_WEIGHT
		else RARITY_WEIGHT
	local groups: { [string]: { Species } } = {}
	for _, sp in ipairs(CreatureCatalog.List) do
		local weight = weights[sp.rarity]
		if weight and weight > 0 and CreatureCatalog.CanSpawn(sp, city, isCampus, isAvenue) then
			local group = groups[sp.rarity] or {}
			groups[sp.rarity] = group
			table.insert(group, sp)
		end
	end
	local total = 0
	for rarity in pairs(groups) do
		total += weights[rarity]
	end
	local pick = rng:NextNumber() * total
	for _, rarity in ipairs(CreatureCatalog.Rarities) do
		local group = groups[rarity]
		if group then
			pick -= weights[rarity]
			if pick <= 0 then
				return group[rng:NextInteger(1, #group)]
			end
		end
	end
	return CreatureCatalog.List[1]
end

function CreatureCatalog.FormatMass(kg: number): string
	if kg < 1 then
		return string.format("%d g", math.round(kg * 1000))
	elseif kg >= 1000 then
		return (string.format("%.1f t", kg / 1000):gsub("%.", ","))
	end
	return (string.format("%.1f kg", kg):gsub("%.", ","))
end

return CreatureCatalog
