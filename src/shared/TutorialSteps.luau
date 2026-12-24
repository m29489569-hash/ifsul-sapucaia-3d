--!strict
-- Passos do tutorial. O servidor conta os eventos (os mesmos de Missions.Track, mais "buy" e "goals")
-- e o cliente mostra o texto. Atributos no Player: Tutorial (passo atual; sem valor = terminou) e TutorialHave.

export type Step = { id: string, event: string, goal: number, title: string, reward: number, item: string? }

local TutorialSteps = {}

TutorialSteps.List = {
	{ id = "run", event = "meters", goal = 80, title = "Corra!", reward = 20 },
	{ id = "catch", event = "catch", goal = 1, title = "Lace uma criatura", reward = 40 },
	{ id = "bank", event = "bank", goal = 1, title = "Guarde a captura", reward = 100 },
	{ id = "buy", event = "buy", goal = 1, title = "Compre o Tênis de Feira", reward = 40, item = "tenis_feira" },
	{ id = "goals", event = "goals", goal = 1, title = "Veja suas Metas", reward = 100 },
} :: { Step }

TutorialSteps.DONE = #TutorialSteps.List + 1

return TutorialSteps
