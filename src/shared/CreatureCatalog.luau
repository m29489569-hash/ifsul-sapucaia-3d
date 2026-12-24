--!strict
-- As 10 criaturas da primeira etapa (Sapucaia do Sul). O visual fica em client/CreatureModels.

export type Species = {
	id: string,
	name: string,
	rarity: string,
	lore: string,
	weight: number, -- peso no sorteio de aparição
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

CreatureCatalog.RarityRank = {
	Comum = 1,
	Incomum = 2,
	Raro = 3,
	["Épico"] = 4,
	["Lendário"] = 5,
} :: { [string]: number }

CreatureCatalog.List = {
	{
		id = "caramelo",
		name = "Caramelo Turbo",
		rarity = "Comum",
		lore = "Conhece todas as lancherias da Vargas e nunca pagou por um xis.",
		weight = 26,
		habitat = "any",
		flee = 34,
		power = 0.7,
		stamina = 4.5,
		coins = 14,
		massMin = 9,
		massMax = 28,
	},
	{
		id = "pombo",
		name = "Pombo da Praça",
		rarity = "Comum",
		lore = "Treinado para roubar pipoca em pleno voo.",
		weight = 24,
		habitat = "any",
		flee = 38,
		power = 0.65,
		stamina = 4,
		coins = 12,
		massMin = 0.2,
		massMax = 0.6,
	},
	{
		id = "quero_quero",
		name = "Quero-Quero Bravo",
		rarity = "Comum",
		lore = "Dono de todo gramado do estado. Não discuta.",
		weight = 18,
		habitat = "any",
		flee = 42,
		power = 0.8,
		stamina = 5,
		coins = 18,
		massMin = 0.2,
		massMax = 0.5,
	},
	{
		id = "capivara",
		name = "Capivara de Mochila",
		rarity = "Incomum",
		lore = "Está sempre indo para a aula. Nunca chegou.",
		weight = 12,
		habitat = "any",
		flee = 46,
		power = 0.9,
		stamina = 7,
		coins = 45,
		massMin = 35,
		massMax = 75,
	},
	{
		id = "gamba",
		name = "Gambá Mascarado",
		rarity = "Incomum",
		lore = "O herói que as lixeiras do bairro não pediram.",
		weight = 10,
		habitat = "any",
		flee = 52,
		power = 1,
		stamina = 6.5,
		coins = 50,
		massMin = 1,
		massMax = 3.5,
	},
	{
		id = "graxaim",
		name = "Graxaim Ligeiro",
		rarity = "Incomum",
		lore = "Desceu do morro atrás de aventura e galinha.",
		weight = 8,
		habitat = "any",
		flee = 62,
		power = 1.05,
		stamina = 7.5,
		coins = 60,
		massMin = 4,
		massMax = 8,
	},
	{
		id = "coruja",
		name = "Coruja Bibliotecária",
		rarity = "Raro",
		lore = "Vive perto do IFSul e sabe quem não devolveu o livro.",
		weight = 6,
		habitat = "campus",
		flee = 66,
		power = 1.15,
		stamina = 9,
		coins = 150,
		massMin = 0.4,
		massMax = 1.2,
	},
	{
		id = "joao_de_barro",
		name = "João-de-Barro Pedreiro",
		rarity = "Raro",
		lore = "Entrega a obra no prazo. Ninguém acredita.",
		weight = 3,
		habitat = "any",
		flee = 72,
		power = 1.2,
		stamina = 9.5,
		coins = 170,
		massMin = 0.05,
		massMax = 0.12,
	},
	{
		id = "lobisomem",
		name = "Lobisomem da BR",
		rarity = "Épico",
		lore = "Aparece no acostamento e ultrapassa caminhão a pé.",
		weight = 1.4,
		habitat = "avenue",
		flee = 100,
		power = 1.4,
		stamina = 13,
		coins = 700,
		massMin = 90,
		massMax = 190,
	},
	{
		id = "boitata",
		name = "Boitatá",
		rarity = "Lendário",
		lore = "A serpente de fogo do pampa. Quem a laça vira história.",
		weight = 0.3,
		habitat = "any",
		flee = 130,
		power = 1.6,
		stamina = 17,
		coins = 3500,
		massMin = 220,
		massMax = 600,
	},
} :: { Species }

local byId: { [string]: Species } = {}
for _, sp in ipairs(CreatureCatalog.List) do
	byId[sp.id] = sp
end

function CreatureCatalog.Get(id: string): Species?
	return byId[id]
end

function CreatureCatalog.CanSpawn(sp: Species, isCampus: boolean, isAvenue: boolean): boolean
	if sp.habitat == "campus" then
		return isCampus
	elseif sp.habitat == "avenue" then
		return isAvenue
	end
	return true
end

function CreatureCatalog.Roll(rng: Random, isCampus: boolean, isAvenue: boolean): Species
	local total = 0
	for _, sp in ipairs(CreatureCatalog.List) do
		if CreatureCatalog.CanSpawn(sp, isCampus, isAvenue) then
			total += sp.weight
		end
	end
	local pick = rng:NextNumber() * total
	for _, sp in ipairs(CreatureCatalog.List) do
		if CreatureCatalog.CanSpawn(sp, isCampus, isAvenue) then
			pick -= sp.weight
			if pick <= 0 then
				return sp
			end
		end
	end
	return CreatureCatalog.List[1]
end

function CreatureCatalog.FormatMass(kg: number): string
	if kg < 1 then
		return string.format("%d g", math.round(kg * 1000))
	end
	return (string.format("%.1f kg", kg):gsub("%.", ","))
end

return CreatureCatalog
