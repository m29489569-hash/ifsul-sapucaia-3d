--!strict
-- Mutações: versões especiais de qualquer criatura, sorteadas quando ela aparece.
-- Na carga pública o formato é "especie:mutacao".

export type Mutation = {
	id: string,
	name: string,
	chance: number,
	value: number, -- multiplica as moedas
	mass: number,
	scale: number,
	power: number, -- multiplica a força na disputa
	flee: number,
	color: Color3,
}

local Mutations = {}

Mutations.List = {
	{ id = "filhote", name = "Filhote", chance = 0.05, value = 1.5, mass = 0.35, scale = 0.6, power = 0.9, flee = 1.05, color = Color3.fromRGB(255, 186, 214) },
	{ id = "gigante", name = "Gigante", chance = 0.03, value = 2.5, mass = 3, scale = 1.7, power = 1.15, flee = 0.95, color = Color3.fromRGB(255, 140, 80) },
	{ id = "ouro", name = "Ouro", chance = 0.015, value = 4, mass = 1.5, scale = 1, power = 1.12, flee = 1.05, color = Color3.fromRGB(255, 206, 50) },
	{ id = "raio", name = "Raio", chance = 0.005, value = 7, mass = 1, scale = 1, power = 1.2, flee = 1.25, color = Color3.fromRGB(110, 226, 255) },
	{ id = "arco_iris", name = "Arco-íris", chance = 0.0015, value = 15, mass = 1, scale = 1.1, power = 1.25, flee = 1.15, color = Color3.fromRGB(255, 120, 230) },
} :: { Mutation }

local byId: { [string]: Mutation } = {}
for _, m in ipairs(Mutations.List) do
	byId[m.id] = m
end

function Mutations.Get(id: string?): Mutation?
	return if id then byId[id] else nil
end

function Mutations.Roll(rng: Random, luck: number, maxValue: number?): string?
	local pick = rng:NextNumber()
	-- Da mais rara para a mais comum
	for i = #Mutations.List, 1, -1 do
		local m = Mutations.List[i]
		if not maxValue or m.value < maxValue then
			pick -= m.chance * luck
			if pick <= 0 then
				return m.id
			end
		end
	end
	return nil
end

function Mutations.Encode(speciesId: string, mutation: string?): string
	return if mutation then speciesId .. ":" .. mutation else speciesId
end

function Mutations.Decode(text: string): (string, string?)
	local parts = string.split(text, ":")
	return parts[1], parts[2]
end

-- Nome em destaque ("ARCO-ÍRIS"): string.upper não conhece acentos
function Mutations.Tag(m: Mutation): string
	return (string.gsub(string.upper(m.name), "í", "Í"))
end

-- Nome completo mostrado ao jogador
function Mutations.FullName(name: string, mutation: string?): string
	local m = Mutations.Get(mutation)
	return if m then name .. " (" .. m.name .. ")" else name
end

return Mutations
