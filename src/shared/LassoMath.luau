--!strict
-- Regras puras do laço (arremesso e cabo de guerra). O servidor decide com este módulo e o
-- cliente roda a mesma conta para responder na hora ao toque.

local LassoMath = {}

LassoMath.CHARGE_PERIOD = 1.7 -- segundos para a força ir de 0 a 1 e voltar
LassoMath.HIT_TOLERANCE = 0.14
LassoMath.PERFECT_TOLERANCE = 0.05
LassoMath.THROW_SECONDS = 0.35
LassoMath.TIMEOUT_SECONDS = 60
LassoMath.SURGE_WARNING = 0.55
LassoMath.SWEET_MIN = 0.5
LassoMath.SWEET_MAX = 0.88
LassoMath.SWEET_WIDTH = 0.34
LassoMath.BUMP_TENSION = 0.16

local SURGE_WINDOW = 3.6
local SURGE_SECONDS = 0.95

export type Params = {
	power: number, -- força da criatura já dividida pelo controle do laço
	drain: number, -- estamina perdida por segundo na faixa ideal
	seed: number,
	timeout: number?, -- sem valor, usa TIMEOUT_SECONDS
}

export type State = {
	tension: number,
	stamina: number,
	time: number,
	slack: number,
}

export type Outcome = "caught" | "snapped" | "escaped"

function LassoMath.NewParams(
	speciesPower: number,
	speciesStamina: number,
	fleeSpeed: number,
	playerSpeed: number,
	lassoStrength: number,
	lassoControl: number,
	seed: number
): Params
	-- Quem é mais lento que a criatura sofre mais tensão; quem é mais rápido, menos
	local ratio = math.clamp((fleeSpeed / math.max(1, playerSpeed)) ^ 0.5, 0.75, 1.7)
	return {
		power = speciesPower * ratio / lassoControl,
		drain = lassoStrength / speciesStamina,
		seed = seed,
	}
end

function LassoMath.NewState(perfect: boolean): State
	return { tension = 0.45, stamina = if perfect then 0.8 else 1, time = 0, slack = 0 }
end

-- Força do arremesso em função do tempo segurando (sobe e desce)
function LassoMath.ChargePower(heldSeconds: number): number
	local phase = (heldSeconds / LassoMath.CHARGE_PERIOD) % 1
	return if phase < 0.5 then phase * 2 else (1 - phase) * 2
end

function LassoMath.TargetPower(distance: number, range: number): number
	return math.clamp(distance / range, 0.12, 1)
end

-- Alvo verde do arremesso: nasce em um lugar diferente a cada tentativa (seed) e desliza enquanto segura
function LassoMath.TargetPowerAt(distance: number, range: number, seed: number?, heldSeconds: number?): number
	local base = LassoMath.TargetPower(distance, range)
	if not seed then
		return base
	end
	local s = math.floor(math.abs(seed))
	local h1 = ((s * 7919 + 104729) % 1000003) / 1000003
	local h2 = ((s * 1299709 + 373587) % 1000003) / 1000003
	local shifted = 0.20 + ((base * 0.5 + h1 * 0.85) % 0.60)
	local t = math.max(0, heldSeconds or 0)
	local speed = 1.55 + h2 * 0.75
	local drift = 0.14 * math.sin(t * speed + h2 * 2 * math.pi)
	return math.clamp(shifted + drift, 0.16, 0.84)
end

-- Faixa verde da barra de tensão: começa em uma posição própria de cada disputa e desliza suavemente
function LassoMath.SweetZone(seed: number, t: number): (number, number)
	local p1 = (seed * 1.6180339) % (2 * math.pi)
	local p2 = (seed * 2.7182818) % (2 * math.pi)
	local wave = 0.65 * math.sin(t * 0.75 + p1) + 0.35 * math.sin(t * 1.37 + p2)
	local center = 0.55 + wave * 0.18
	local lo = math.clamp(center - LassoMath.SWEET_WIDTH * 0.5, 0.18, 0.92 - LassoMath.SWEET_WIDTH)
	return lo, lo + LassoMath.SWEET_WIDTH
end

-- Tempo até o próximo arranque (<= 0 enquanto ele acontece). Determinístico pela semente.
function LassoMath.SurgeIn(params: Params, t: number): number
	for window = math.max(0, math.floor(t / SURGE_WINDOW)), math.floor(t / SURGE_WINDOW) + 1 do
		local hash = ((params.seed * 7919 + window * 104729) % 1000003) / 1000003
		local start = window * SURGE_WINDOW + 1 + hash * (SURGE_WINDOW - 1 - SURGE_SECONDS)
		if t < start + SURGE_SECONDS then
			return start - t
		end
	end
	return SURGE_WINDOW
end

function LassoMath.Step(params: Params, state: State, dt: number, pulling: boolean): Outcome?
	state.time += dt
	local surging = LassoMath.SurgeIn(params, state.time) <= 0
	local tension = state.tension

	if pulling then
		local sweetMin, sweetMax = LassoMath.SweetZone(params.seed, state.time)
		-- O arranque pesa mais quanto mais forte a criatura: as comuns perdoam distrações
		state.tension = tension + 0.42 * params.power * (if surging then 1 + 0.9 * params.power else 1) * dt
		local efficiency = if tension < sweetMin * 0.6
			then 0.35
			elseif tension < sweetMin then 0.7
			elseif tension <= sweetMax then 1.25
			else 1
		state.stamina -= params.drain * efficiency * dt
	else
		state.tension = tension - (if surging then 0.35 else 0.75) * dt
		state.stamina = math.min(1, state.stamina + 0.015 * dt)
	end
	state.tension = math.max(0, state.tension)

	if state.stamina <= 0 then
		state.stamina = 0
		return "caught"
	end
	if state.tension >= 1 then
		state.tension = 1
		return "snapped"
	end
	state.slack = if state.tension < 0.06 then state.slack + dt else 0
	if state.slack > 2.2 or state.time > (params.timeout or LassoMath.TIMEOUT_SECONDS) then
		return "escaped"
	end
	return nil
end

return LassoMath
