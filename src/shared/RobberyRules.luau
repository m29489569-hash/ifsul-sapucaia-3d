--!strict
-- Regras puras da carga nas costas e do roubo (cabo de guerra entre dois jogadores).

local LassoMath = require(script.Parent:WaitForChild("LassoMath"))
local SpeedCurve = require(script.Parent:WaitForChild("SpeedCurve"))

local RobberyRules = {}

RobberyRules.MAX_CARGO = 3
-- Guardar mais criaturas de uma vez vale mais: é o prêmio de quem arrisca
RobberyRules.BANK_BONUS = { 1, 1.15, 1.35 }
RobberyRules.CONSOLATION = 0.3 -- parte do valor paga à vítima
RobberyRules.STATION_REWARD = 60
-- Abaixo desta velocidade máxima o jogador não rouba nem é roubado (até existir o renascimento)
RobberyRules.PROTECTED_BELOW = SpeedCurve.FromKmh(150)

-- Quem carrega e quem persegue ficam com velocidades parecidas
RobberyRules.CHASE_RADIUS = 350
RobberyRules.CHASE_MIN = 70
RobberyRules.CHASE_MAX = 150
RobberyRules.HUNTER_ADVANTAGE = 1.1

-- Distância em que a carga aparece no radar dos outros, por raridade
RobberyRules.VISIBLE_RADIUS = { 500, 800, 1300, 2200, 4000 }

RobberyRules.DUEL_SECONDS = 12
RobberyRules.START_GRIP = 0.4

local GRIP_SPEED = 0.3
local STUN_SECONDS = 1.1

export type Side = { tension: number, stun: number, pulling: boolean }
export type Duel = { grip: number, time: number, seed: number, thief: Side, victim: Side }

function RobberyRules.BankBonus(count: number): number
	return RobberyRules.BANK_BONUS[math.clamp(count, 1, #RobberyRules.BANK_BONUS)]
end

function RobberyRules.IsProtected(maxSpeed: unknown): boolean
	return typeof(maxSpeed) ~= "number" or maxSpeed < RobberyRules.PROTECTED_BELOW
end

function RobberyRules.NewDuel(seed: number): Duel
	return {
		grip = RobberyRules.START_GRIP,
		time = 0,
		seed = seed,
		thief = { tension = 0.35, stun = 0, pulling = false },
		victim = { tension = 0.35, stun = 0, pulling = false },
	}
end

-- Avança um lado e devolve a força aplicada (0 a 1)
function RobberyRules.StepSide(side: Side, seed: number, t: number, dt: number): number
	if side.stun > 0 then
		side.stun = math.max(0, side.stun - dt)
		side.tension = math.max(0.2, side.tension - 0.8 * dt)
		return 0
	end
	if not side.pulling then
		side.tension = math.max(0, side.tension - 0.8 * dt)
		return 0
	end
	-- O ritmo muda o tempo todo, então não dá para decorar o momento de soltar
	local rate = 0.8 * (1 + 0.4 * math.sin(t * 2.3 + seed % 17))
	side.tension += rate * dt
	if side.tension >= 1 then
		side.tension = 1
		side.stun = STUN_SECONDS
		return 0
	end
	return if side.tension > LassoMath.SWEET_MAX then 0.5 elseif side.tension >= LassoMath.SWEET_MIN then 1 else 0.25
end

-- grip 1 = roubou; grip 0 = a vítima se soltou; no fim do tempo leva quem estiver puxando melhor.
-- Com habilidade igual o ladrão vence cerca de metade das vezes; contra quem não reage, em ~5 s.
function RobberyRules.Step(duel: Duel, dt: number, thiefPower: number, victimPower: number): string?
	duel.time += dt
	local thief = RobberyRules.StepSide(duel.thief, duel.seed, duel.time, dt)
	local victim = RobberyRules.StepSide(duel.victim, duel.seed + 9, duel.time, dt)
	duel.grip = math.clamp(duel.grip + (thief * thiefPower - victim * victimPower) * GRIP_SPEED * dt, 0, 1)
	if duel.grip >= 1 then
		return "stolen"
	elseif duel.grip <= 0 then
		return "defended"
	elseif duel.time > RobberyRules.DUEL_SECONDS then
		return if duel.grip >= 0.5 then "stolen" else "defended"
	end
	return nil
end

return RobberyRules
