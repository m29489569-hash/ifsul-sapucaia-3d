--!strict
-- Renascimento: troca a velocidade acumulada por bônus permanentes e libera o roubo.
-- Moedas, laços, álbum, estações e capturas guardadas continuam.

local RebirthRules = {}

RebirthRules.MAX = 20
RebirthRules.TRAIN_BONUS = 0.5
RebirthRules.COIN_BONUS = 0.2
RebirthRules.LUCK_BONUS = 0.15

-- O que falta para o próximo: velocidade máxima (km/h) e espécies no álbum
function RebirthRules.Requirement(rebirths: number): (number, number)
	return math.min(350, 150 + 25 * rebirths), math.min(56, 8 + 4 * rebirths)
end

function RebirthRules.CanRebirth(rebirths: number, kmh: number, species: number): boolean
	local needKmh, needSpecies = RebirthRules.Requirement(rebirths)
	return rebirths < RebirthRules.MAX and math.floor(kmh + 1e-6) >= needKmh and species >= needSpecies
end

function RebirthRules.TrainMultiplier(rebirths: number): number
	return 1 + RebirthRules.TRAIN_BONUS * rebirths
end

function RebirthRules.CoinMultiplier(rebirths: number): number
	return 1 + RebirthRules.COIN_BONUS * rebirths
end

function RebirthRules.Luck(rebirths: number): number
	return 1 + RebirthRules.LUCK_BONUS * rebirths
end

return RebirthRules
