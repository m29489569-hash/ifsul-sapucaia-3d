--!strict
-- Estado compartilhado entre a corrida e o laço no cliente.

export type Tow = {
	speed: number,
	-- Recebe o desvio lateral desejado (studs) e devolve o ponto do chão a seguir
	getTarget: (lateral: number) -> Vector3?,
}

local RunState = {
	tow = nil :: Tow?,
	speed = 0, -- velocidade horizontal real (studs/s)
	auto = false, -- corrida automática ligada
	aiming = false, -- há um alvo ao alcance do laço
	lite = 0, -- modo leve: 0 normal, 1 sem efeitos, 2 sem sombras
}

return RunState
