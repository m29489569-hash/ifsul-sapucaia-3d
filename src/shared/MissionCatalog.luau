--!strict
-- Missões do dia: três por jogador (fácil, média e difícil), iguais o dia todo e trocadas à meia-noite
-- de Brasília. O progresso é contado só no servidor.

export type Context = {
	rank: number?, -- raridade da criatura (1 a 5)
	city: string?,
	mutation: string?,
	count: number?, -- capturas guardadas de uma vez
}
export type Mission = {
	id: string,
	level: number, -- 1 fácil, 2 média, 3 difícil
	text: string,
	goal: number,
	reward: number,
	event: string, -- "catch" | "perfect" | "bank" | "meters" | "station" | "legend" | "species"
	accept: ((Context) -> boolean)?,
	needsCity: string?, -- só é sorteada para quem já desbloqueou uma estação desta cidade
}

local MissionCatalog = {}

MissionCatalog.BONUS = 1000 -- prêmio por completar as três
MissionCatalog.STREAK_BONUS = 200 -- a mais por dia seguido
MissionCatalog.STREAK_MAX = 7

local function rankAtLeast(rank: number): (Context) -> boolean
	return function(c)
		return (c.rank or 0) >= rank
	end
end
local function inCity(city: string): (Context) -> boolean
	return function(c)
		return c.city == city
	end
end

MissionCatalog.List = {
	{ id = "corrida", level = 1, text = "Corra 8 km", goal = 8000, reward = 250, event = "meters" },
	{ id = "capturas", level = 1, text = "Capture 6 criaturas", goal = 6, reward = 250, event = "catch" },
	{ id = "sapucaia", level = 1, text = "Capture 5 criaturas em Sapucaia", goal = 5, reward = 250, event = "catch", accept = inCity("sapucaia") },
	{ id = "estacoes", level = 1, text = "Passe por 3 estações", goal = 3, reward = 300, event = "station" },

	{ id = "perfeitos", level = 2, text = "Acerte 4 arremessos perfeitos", goal = 4, reward = 450, event = "perfect" },
	{ id = "incomuns", level = 2, text = "Capture 4 criaturas incomuns ou melhores", goal = 4, reward = 450, event = "catch", accept = rankAtLeast(2) },
	{
		id = "carga_cheia",
		level = 2,
		text = "Guarde 3 capturas de uma vez, 2 vezes",
		goal = 2,
		reward = 500,
		event = "bank",
		accept = function(c: Context)
			return (c.count or 0) >= 3
		end,
	},
	{ id = "especies", level = 2, text = "Descubra 2 espécies novas", goal = 2, reward = 500, event = "species" },

	{ id = "raras", level = 3, text = "Capture 2 criaturas raras ou melhores", goal = 2, reward = 800, event = "catch", accept = rankAtLeast(3) },
	{
		id = "mutacao",
		level = 3,
		text = "Capture uma criatura com mutação",
		goal = 1,
		reward = 800,
		event = "catch",
		accept = function(c: Context)
			return c.mutation ~= nil
		end,
	},
	{ id = "lenda", level = 3, text = "Ajude a laçar uma lenda", goal = 1, reward = 900, event = "legend" },
	{ id = "sao_leopoldo", level = 3, text = "Capture 4 criaturas em São Leopoldo", goal = 4, reward = 1000, event = "catch", accept = inCity("sao_leopoldo"), needsCity = "sao_leopoldo" },
	{ id = "portao", level = 3, text = "Capture 4 criaturas em Portão", goal = 4, reward = 1400, event = "catch", accept = inCity("portao"), needsCity = "portao" },
} :: { Mission }

local byId: { [string]: Mission } = {}
for _, m in ipairs(MissionCatalog.List) do
	byId[m.id] = m
end

function MissionCatalog.Get(id: string): Mission?
	return byId[id]
end

-- Dia no horário de Brasília (UTC-3) e segundos até o próximo
function MissionCatalog.Day(unixTime: number): (number, number)
	local shifted = unixTime - 3 * 3600
	local day = shifted // 86400
	return day, (day + 1) * 86400 - shifted
end

-- O sorteio depende só do jogador e do dia: sair e voltar não troca as missões
function MissionCatalog.Pick(userId: number, day: number, cities: { [string]: boolean }, speciesLeft: number): { Mission }
	local rng = Random.new((math.abs(userId) % 1000003) * 31 + day * 7919)
	local chosen: { Mission } = {}
	for level = 1, 3 do
		local options: { Mission } = {}
		for _, m in ipairs(MissionCatalog.List) do
			local reachable = (not m.needsCity or cities[m.needsCity]) and (m.event ~= "species" or speciesLeft >= 6)
			if m.level == level and reachable then
				table.insert(options, m)
			end
		end
		table.insert(chosen, options[rng:NextInteger(1, #options)])
	end
	return chosen
end

return MissionCatalog
