--!strict
-- Destino marcado no mapa. O WorldHud mostra a seta e apaga a marca na chegada.

export type Mark = { title: string, position: Vector3 }

local Gps = {}

local changed = Instance.new("BindableEvent")
local current: Mark? = nil

Gps.Changed = changed.Event

function Gps.Get(): Mark?
	return current
end

function Gps.Set(mark: Mark?)
	current = mark
	changed:Fire()
end

return Gps
