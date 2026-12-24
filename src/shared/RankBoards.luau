--!strict
-- Rankings do jogo. "week" zera toda segunda-feira à meia-noite (horário de Brasília).

export type Board = { id: string, name: string, title: string, unit: string }

local RankBoards = {}

RankBoards.List = {
	{ id = "week", name = "Semana", title = "Mais moedas ganhas na semana", unit = "moedas" },
	{ id = "speed", name = "Velocidade", title = "Maior velocidade já alcançada", unit = "km/h" },
	{ id = "catches", name = "Capturas", title = "Mais criaturas laçadas", unit = "capturas" },
	{ id = "rebirths", name = "Renascer", title = "Mais renascimentos", unit = "renascimentos" },
} :: { Board }

-- Número da semana e segundos até a próxima
function RankBoards.Week(unixTime: number): (number, number)
	local shifted = unixTime - 3 * 3600 + 3 * 86400 -- 01/01/1970 foi quinta: desloca o início para segunda
	local week = shifted // 604800
	return week, (week + 1) * 604800 - shifted
end

-- 1234567 -> "1.234.567"
function RankBoards.Format(value: number): string
	local text = tostring(math.floor(value))
	local grouped = string.reverse((string.gsub(string.reverse(text), "(%d%d%d)", "%1.")))
	return (string.gsub(grouped, "^%.", ""))
end

return RankBoards
