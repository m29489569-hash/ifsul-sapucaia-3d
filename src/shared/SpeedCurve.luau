--!strict
-- Curva de evolução da corrida: metros de treino -> velocidade máxima.
-- Curiosidade útil: na escala do mapa (0,28 m por stud), 1 stud/s equivale a ~1 km/h.

local RebirthRules = require(script.Parent:WaitForChild("RebirthRules"))

local SpeedCurve = {}

SpeedCurve.WALK = 16
SpeedCurve.BASE = 28
-- Teto definido pela velocidade com que o servidor consegue construir os tiles da cidade.
SpeedCurve.CAP = 400
SpeedCurve.HALF_POINTS = 60000
SpeedCurve.EXPONENT = 0.6
SpeedCurve.KMH_PER_STUD = 0.28 * 3.6
-- Cada espécie descoberta acelera o treino
SpeedCurve.BONUS_PER_SPECIES = 0.05

local SPAN = SpeedCurve.CAP - SpeedCurve.BASE

function SpeedCurve.MaxSpeed(points: number): number
	local x = (math.max(0, points) / SpeedCurve.HALF_POINTS) ^ SpeedCurve.EXPONENT
	return SpeedCurve.BASE + SPAN * (x / (1 + x))
end

function SpeedCurve.PointsFor(speed: number): number
	local r = (speed - SpeedCurve.BASE) / SPAN
	if r <= 0 then
		return 0
	elseif r >= 1 then
		return math.huge
	end
	return SpeedCurve.HALF_POINTS * (r / (1 - r)) ^ (1 / SpeedCurve.EXPONENT)
end

function SpeedCurve.ToKmh(speed: number): number
	return speed * SpeedCurve.KMH_PER_STUD
end

function SpeedCurve.FromKmh(kmh: number): number
	return kmh / SpeedCurve.KMH_PER_STUD
end

-- Marco atual, próximo marco (de 10 em 10 km/h) e progresso 0..1 entre eles
function SpeedCurve.Milestone(points: number): (number, number, number)
	local kmh = SpeedCurve.ToKmh(SpeedCurve.MaxSpeed(points))
	local current = math.floor(kmh / 10 + 1e-6) * 10
	local nextKmh = current + 10
	local from = SpeedCurve.PointsFor(current / SpeedCurve.KMH_PER_STUD)
	local to = SpeedCurve.PointsFor(nextKmh / SpeedCurve.KMH_PER_STUD)
	if to == math.huge then
		return current, nextKmh, 1
	end
	return current, nextKmh, math.clamp((points - from) / math.max(1, to - from), 0, 1)
end

function SpeedCurve.TrainMultiplier(speciesCount: number, rebirths: number): number
	return (1 + speciesCount * SpeedCurve.BONUS_PER_SPECIES) * RebirthRules.TrainMultiplier(rebirths)
end

-- Cor do rastro por faixa de velocidade máxima
function SpeedCurve.TrailColor(speed: number): Color3
	if speed >= 300 then
		return Color3.fromRGB(255, 92, 60)
	elseif speed >= 200 then
		return Color3.fromRGB(255, 196, 40)
	elseif speed >= 120 then
		return Color3.fromRGB(196, 110, 255)
	elseif speed >= 60 then
		return Color3.fromRGB(80, 180, 255)
	end
	return Color3.fromRGB(150, 240, 165)
end

return SpeedCurve
