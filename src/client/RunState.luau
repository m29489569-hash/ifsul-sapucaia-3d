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
}

return RunState
