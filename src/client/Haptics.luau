--!strict
-- Vibração curta no celular e no controle. Em aparelho sem suporte, nada acontece.

local Workspace = game:GetService("Workspace")

local Haptics = {}

local TYPES = {
	tap = Enum.HapticEffectType.UIClick, -- corda presa, começo do arranque
	good = Enum.HapticEffectType.UINotification, -- captura, moedas
	hit = Enum.HapticEffectType.GameplayCollision, -- batida, corda arrebentada, roubo
}
local effects: { [string]: HapticEffect } = {}

function Haptics.Play(kind: string)
	local effect = effects[kind]
	if not effect then
		effect = Instance.new("HapticEffect")
		effect.Type = TYPES[kind]
		effect.Parent = Workspace
		effects[kind] = effect
	end
	effect:Play()
end

return Haptics
