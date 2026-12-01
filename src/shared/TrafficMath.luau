--!strict
-- Matemática pura e determinística do sistema de tráfego: fases semafóricas, curvas Bézier,
-- polilinhas amostráveis, offsets de faixa e densidade por horário. Sem dependência de rede.

local TrafficConfig = require(script.Parent:WaitForChild("TrafficConfig"))

export type PolyPath = {
	pts: { Vector3 },
	cum: { number }, -- cum[i] = distância acumulada até pts[i] (cum[1] = 0)
	len: number,
}

export type Approach = {
	key: string,
	hx: number,
	hz: number,
}

local TrafficMath = {}

local GREEN = TrafficConfig.SIGNAL_GREEN_SEC
local YELLOW = TrafficConfig.SIGNAL_YELLOW_SEC
local ALL_RED = TrafficConfig.SIGNAL_ALL_RED_SEC
local HALF_CYCLE = GREEN + YELLOW + ALL_RED
local CYCLE = HALF_CYCLE * 2

TrafficMath.SIGNAL_CYCLE_SECONDS = CYCLE

-- ===================== Hash / semáforos determinísticos =====================

function TrafficMath.HashString(s: string): number
	local h = 2166136261
	for i = 1, #s do
		h = bit32.bxor(h, string.byte(s, i))
		h = bit32.band(h * 16777619, 0xFFFFFFFF)
	end
	return h
end

function TrafficMath.SignalOffset(nodeKey: string): number
	return (TrafficMath.HashString(nodeKey) % 1000) / 1000 * CYCLE
end

-- Estado do grupo (0 ou 1) de um nó semaforizado no instante t (tempo de servidor sincronizado).
-- Retorna (estado, segundos restantes até a próxima mudança). Os grupos 0 e 1 jamais ficam
-- simultaneamente verdes/amarelos (há "todo-vermelho" de limpeza entre fases).
function TrafficMath.SignalState(nodeKey: string, group: number, t: number): (number, number)
	local x = (t + TrafficMath.SignalOffset(nodeKey)) % CYCLE
	local x2 = (x - group * HALF_CYCLE) % CYCLE
	if x2 < GREEN then
		return TrafficConfig.SIGNAL_STATE_GREEN, GREEN - x2
	elseif x2 < GREEN + YELLOW then
		return TrafficConfig.SIGNAL_STATE_YELLOW, GREEN + YELLOW - x2
	end
	return TrafficConfig.SIGNAL_STATE_RED, CYCLE - x2
end

-- Agrupa aproximações em duas fases perpendiculares. A primeira (ordenada por chave) é a referência.
function TrafficMath.ComputeApproachGroups(approaches: { Approach }): { [string]: number }
	local sorted = table.clone(approaches)
	table.sort(sorted, function(a: Approach, b: Approach): boolean
		return a.key < b.key
	end)
	local out: { [string]: number } = {}
	local ref = sorted[1]
	if not ref then
		return out
	end
	for _, ap in ipairs(sorted) do
		local d = math.abs(ap.hx * ref.hx + ap.hz * ref.hz)
		out[ap.key] = if d >= 0.7071 then 0 else 1
	end
	return out
end

-- ===================== Densidade por horário =====================

function TrafficMath.HourlyDensity(hour: number): number
	local h = hour % 24
	local table_ = TrafficConfig.HourlyDensity
	for i = 1, #table_ - 1 do
		local a = table_[i]
		local b = table_[i + 1]
		if h >= a[1] and h <= b[1] then
			local span = b[1] - a[1]
			local f = if span > 0 then (h - a[1]) / span else 0
			return a[2] + (b[2] - a[2]) * f
		end
	end
	return 0.5
end

-- ===================== Polilinhas =====================

function TrafficMath.BuildPath(pts: { Vector3 }): PolyPath
	local cum: { number } = table.create(#pts)
	local total = 0
	for i = 1, #pts do
		if i > 1 then
			local a = pts[i - 1]
			local b = pts[i]
			local dx = b.X - a.X
			local dz = b.Z - a.Z
			total += math.sqrt(dx * dx + dz * dz)
		end
		cum[i] = total
	end
	return { pts = pts, cum = cum, len = total }
end

-- Amostra a polilinha à distância s (clamp). Retorna posição, direção XZ unitária e novo índice-hint.
function TrafficMath.SamplePath(path: PolyPath, s: number, hint: number?): (Vector3, number, number, number)
	local pts = path.pts
	local cum = path.cum
	local n = #pts
	if n == 1 then
		return pts[1], 0, 1, 1
	end
	local sc = math.clamp(s, 0, path.len)
	local i = hint or 1
	if i < 1 or i > n - 1 then
		i = 1
	end
	while i > 1 and cum[i] > sc do
		i -= 1
	end
	while i < n - 1 and cum[i + 1] < sc do
		i += 1
	end
	local a = pts[i]
	local b = pts[i + 1]
	local segLen = cum[i + 1] - cum[i]
	local t = if segLen > 1e-5 then (sc - cum[i]) / segLen else 0
	local dx = b.X - a.X
	local dz = b.Z - a.Z
	local invLen = if segLen > 1e-5 then 1 / segLen else 0
	return a:Lerp(b, t), dx * invLen, dz * invLen, i
end

-- Offset lateral (studs; + = direita da direção de percurso) com junta em esquadro limitada.
function TrafficMath.OffsetPolyline(pts: { Vector3 }, offsetStuds: number, y: number): { Vector3 }
	local n = #pts
	local out: { Vector3 } = table.create(n)
	if n == 0 then
		return out
	end
	if n == 1 then
		out[1] = Vector3.new(pts[1].X, y, pts[1].Z)
		return out
	end
	local nx: { number } = {}
	local nz: { number } = {}
	for i = 1, n - 1 do
		local dx = pts[i + 1].X - pts[i].X
		local dz = pts[i + 1].Z - pts[i].Z
		local l = math.sqrt(dx * dx + dz * dz)
		if l < 1e-4 then
			nx[i] = if i > 1 then nx[i - 1] else 0
			nz[i] = if i > 1 then nz[i - 1] else 1
		else
			nx[i] = -dz / l
			nz[i] = dx / l
		end
	end
	for i = 1, n do
		local ax, az
		if i == 1 then
			ax, az = nx[1], nz[1]
		elseif i == n then
			ax, az = nx[n - 1], nz[n - 1]
		else
			ax, az = nx[i - 1] + nx[i], nz[i - 1] + nz[i]
			local l = math.sqrt(ax * ax + az * az)
			if l < 1e-3 then
				ax, az = nx[i], nz[i]
			else
				ax, az = ax / l, az / l
				-- escala de esquadro: 1/cos(meio-ângulo), limitada
				local cosHalf = math.max(0.55, ax * nx[i] + az * nz[i])
				local k = 1 / cosHalf
				ax, az = ax * k, az * k
			end
		end
		out[i] = Vector3.new(pts[i].X + ax * offsetStuds, y, pts[i].Z + az * offsetStuds)
	end
	return out
end

-- ===================== Bézier quadrática / interseção de tangentes =====================

function TrafficMath.QuadBezier(p0: Vector3, p1: Vector3, p2: Vector3, samples: number): { Vector3 }
	local out: { Vector3 } = table.create(samples + 1)
	for i = 0, samples do
		local t = i / samples
		local u = 1 - t
		out[i + 1] = p0 * (u * u) + p1 * (2 * u * t) + p2 * (t * t)
	end
	return out
end

-- Interseção das retas p0 + d0*a e p2 + d2*b no plano XZ (nil se quase paralelas ou atrás).
function TrafficMath.TangentIntersection(p0: Vector3, d0x: number, d0z: number, p2: Vector3, d2x: number, d2z: number): Vector3?
	local det = d0x * d2z - d0z * d2x
	if math.abs(det) < 0.05 then
		return nil
	end
	local rx = p2.X - p0.X
	local rz = p2.Z - p0.Z
	local a = (rx * d2z - rz * d2x) / det
	local b = (rx * d0z - rz * d0x) / det
	-- a deve ser positivo (frente de p0) e b negativo (atrás de p2) para curva convexa válida.
	if a < 0 or b > 0 then
		return nil
	end
	return Vector3.new(p0.X + d0x * a, p0.Y, p0.Z + d0z * a)
end

local function segIntersect(a: Vector3, b: Vector3, c: Vector3, d: Vector3): boolean
	local r1x, r1z = b.X - a.X, b.Z - a.Z
	local r2x, r2z = d.X - c.X, d.Z - c.Z
	local det = r1x * r2z - r1z * r2x
	if math.abs(det) < 1e-6 then
		return false
	end
	local qx, qz = c.X - a.X, c.Z - a.Z
	local t = (qx * r2z - qz * r2x) / det
	local u = (qx * r1z - qz * r1x) / det
	return t >= 0 and t <= 1 and u >= 0 and u <= 1
end

function TrafficMath.PolylinesIntersect(a: { Vector3 }, b: { Vector3 }): boolean
	for i = 1, #a - 1 do
		for j = 1, #b - 1 do
			if segIntersect(a[i], a[i + 1], b[j], b[j + 1]) then
				return true
			end
		end
	end
	return false
end

-- Ângulo assinado (rad) da curva de d0 para d1 no plano XZ; > 0 = giro à direita (sistema +X Leste, +Z Sul).
function TrafficMath.SignedTurnAngle(d0x: number, d0z: number, d1x: number, d1z: number): number
	local cross = d0x * d1z - d0z * d1x
	local dot = d0x * d1x + d0z * d1z
	return math.atan2(cross, dot)
end

return TrafficMath
