--!strict
-- Simulação de tráfego urbano 100% no cliente: spawn/despawn com pooling, IA de faixa (IDM simplificado),
-- interseções (semáforos determinísticos, prioridade por hierarquia, anti-deadlock), trocas de faixa,
-- reação ao jogador, LOD + time-slicing e regulador adaptativo de frametime.
-- Nenhum dado por veículo trafega pela rede: apenas o snapshot estático do grafo (RemoteFunction).

local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local TrafficConfig = require(IFSulFolder:WaitForChild("TrafficConfig"))
local TrafficMath = require(IFSulFolder:WaitForChild("TrafficMath"))
local TrafficGraph = require(script.Parent:WaitForChild("TrafficGraph"))
local TrafficVehicles = require(script.Parent:WaitForChild("TrafficVehicles"))
local TrafficSignals = require(script.Parent:WaitForChild("TrafficSignals"))

type Vehicle = TrafficVehicles.Vehicle
type Seg = TrafficGraph.Seg
type Node = TrafficGraph.Node

local SPM = TrafficConfig.SPM
local ROAD_Y = TrafficConfig.ROAD_SURFACE_Y

-- ===================== Parâmetros em studs =====================
local B_COMFORT = TrafficConfig.DECEL_COMFORT_MPS2 * SPM
local B_MAX = TrafficConfig.DECEL_MAX_MPS2 * SPM
local MIN_GAP = TrafficConfig.MIN_GAP_M * SPM
local LEADER_LOOK = TrafficConfig.LEADER_LOOKAHEAD_M * SPM
local SIGNAL_LOOK = TrafficConfig.SIGNAL_LOOKAHEAD_M * SPM
local NEAR_SQ = (TrafficConfig.NEAR_RANGE_M * SPM) ^ 2
local MEDIUM_SQ = (TrafficConfig.MEDIUM_RANGE_M * SPM) ^ 2
local DESPAWN_SQ = (TrafficConfig.DESPAWN_RANGE_M * SPM) ^ 2
local SPAWN_MIN_SQ = (TrafficConfig.SPAWN_MIN_RANGE_M * SPM) ^ 2
local SPAWN_MAX_SQ = (TrafficConfig.SPAWN_MAX_RANGE_M * SPM) ^ 2
local SPAWN_VIS_SQ = (TrafficConfig.SPAWN_VISIBLE_MIN_RANGE_M * SPM) ^ 2
local LIGHT_FOCUS_SQ = (TrafficConfig.LIGHT_FOCUS_RANGE_M * SPM) ^ 2
local MEDIUM_DT = 1 / TrafficConfig.MEDIUM_HZ
local FAR_DT = 1 / TrafficConfig.FAR_HZ
local LANE_CHANGE_SECONDS = TrafficConfig.LANE_CHANGE_SECONDS
local STATE_GREEN = TrafficConfig.SIGNAL_STATE_GREEN
local STATE_YELLOW = TrafficConfig.SIGNAL_STATE_YELLOW
local STATE_RED = TrafficConfig.SIGNAL_STATE_RED

local localPlayer = Players.LocalPlayer

-- ===================== Estado global =====================
local active: { Vehicle } = {}
local occupants: { [string]: { Vehicle } } = {}
local peds: { { x: number, y: number, z: number, vx: number, vz: number } } = {}
local slotBuf: { number } = {}

local camPos = Vector3.zero
local camLookX, camLookZ = 0, -1
local nowClock = 0
local serverNow = 0
local isNight = false
local clockHour = 14
local blinkOn = false

local ceiling = 0 -- teto adaptativo de veículos ativos
local poolReady = false
local frameEma = 1 / 60
local lastCeilingChange = 0

local stats = { spawned = 0, recycled = 0, forced = 0, laneChanges = 0, uTurns = 0 }

-- ===================== Utilidades =====================

local function removeFrom<T>(list: { T }, item: T)
	local i = table.find(list, item)
	if i then
		local n = #list
		list[i] = list[n]
		list[n] = nil
	end
end

local function samplePos(path: TrafficMath.PolyPath, s: number): Vector3
	local p = TrafficMath.SamplePath(path, s, nil)
	return p
end

local function brakeDist(v: number, decel: number): number
	return v * v / (2 * decel)
end

local function idmAccel(v: Vehicle, v0: number, gap: number, vL: number, s0: number): number
	local vv = v.v
	local sStar = s0 + math.max(0, vv * v.headway + vv * (vv - vL) / (2 * math.sqrt(v.aMax * B_COMFORT)))
	local g = math.max(gap, 0.05)
	local r = vv / math.max(v0, 0.1)
	local q = sStar / g
	return v.aMax * (1 - r * r * r * r - q * q)
end

local function exitS(v: Vehicle): number
	local seg = v.seg :: Seg
	if seg.kind == 1 then
		local nxt = v.plan[1]
		if nxt then
			return nxt.fromExitS
		end
	end
	return seg.path.len
end

-- ===================== Registro em segmentos / nós =====================

local function enterSeg(v: Vehicle, seg: Seg)
	table.insert(seg.vehicles, v)
	if seg.kind == 2 and seg.node then
		local list = occupants[seg.node]
		if not list then
			list = {}
			occupants[seg.node] = list
		end
		table.insert(list, v)
		v.crossing = true
		v.forceGo = false
		v.waitTime = 0
	end
end

local function leaveSeg(v: Vehicle, seg: Seg)
	removeFrom(seg.vehicles, v)
	if seg.kind == 2 and seg.node then
		local list = occupants[seg.node]
		if list then
			removeFrom(list, v)
			if #list == 0 then
				occupants[seg.node] = nil
			end
		end
		v.crossing = false
	end
end

-- ===================== Planejamento de rota =====================

local function chooseConnector(lane: Seg): Seg?
	local exits = TrafficGraph.GetAllowedExits(lane)
	local opts: { Seg } = {}
	local weights: { number } = {}
	local total = 0
	for _, ek in ipairs(exits) do
		local conn = TrafficGraph.GetConnector(lane, ek)
		if conn then
			local w = if conn.move == 3 then 3.0 elseif conn.move == 0 then 0.05 else 1.0
			local to = conn.toSeg
			w *= 0.35 + (if to then to.rank else 0) / 255
			total += w
			table.insert(opts, conn)
			table.insert(weights, total)
		end
	end
	if #opts == 0 then
		local node = if lane.endNode then TrafficGraph.nodes[lane.endNode] else nil
		if node and not lane.dead then
			local u = TrafficGraph.GetUTurn(lane)
			if u then
				stats.uTurns += 1
			end
			return u
		end
		return nil
	end
	local r = math.random() * total
	for i, c in ipairs(weights) do
		if r <= c then
			return opts[i]
		end
	end
	return opts[#opts]
end

local function ensurePlan(v: Vehicle): boolean
	local plan = v.plan
	local last: Seg = plan[#plan] or (v.seg :: Seg)
	while #plan < 2 do
		if last.kind == 1 then
			local conn = chooseConnector(last)
			if not conn then
				return false
			end
			table.insert(plan, conn)
			last = conn
		else
			local to = last.toSeg
			if not to then
				return false
			end
			table.insert(plan, to)
			last = to
		end
	end
	return true
end

-- ===================== Pose =====================

local function routePoint(v: Vehicle, s: number, e: number): Vector3
	local seg = v.seg :: Seg
	if s > e then
		local nxt = v.plan[1]
		if nxt then
			local ns = if seg.kind == 1 then s - e else seg.toEntryS + (s - seg.path.len)
			return samplePos(nxt.path, ns)
		end
	elseif seg.kind == 2 then
		if s < 0 and v.prevSeg then
			return samplePos(v.prevSeg.path, seg.fromExitS + s)
		end
	else
		local prv = v.prevSeg
		if prv and prv.kind == 2 and s < prv.toEntryS then
			return samplePos(prv.path, prv.path.len + (s - prv.toEntryS))
		end
	end
	return samplePos(seg.path, s)
end

local function updatePose(v: Vehicle)
	local seg = v.seg :: Seg
	local e = exitS(v)
	local half = v.wheelBase * 0.5
	local pF = routePoint(v, v.s + half, e)
	local pR = routePoint(v, v.s - half, e)
	local dx, dz = pF.X - pR.X, pF.Z - pR.Z
	local l = math.sqrt(dx * dx + dz * dz)
	if l < 0.05 then
		local _, sx, sz = TrafficMath.SamplePath(seg.path, v.s, nil)
		dx, dz, l = sx, sz, 1
		if sx == 0 and sz == 0 then
			dx, dz = v.dirX, v.dirZ
		end
	end
	local ux, uz = dx / l, dz / l
	local cx, cz = (pF.X + pR.X) * 0.5, (pF.Z + pR.Z) * 0.5
	local lat = v.lateral + v.nudge
	if lat ~= 0 then
		cx += -uz * lat
		cz += ux * lat
	end
	local pos = Vector3.new(cx, ROAD_Y, cz)
	v.pos = pos
	v.dirX, v.dirZ = ux, uz
	TrafficVehicles.MoveTo(v, CFrame.lookAt(pos, pos + Vector3.new(ux, 0, uz)))
end

-- ===================== Líder / pedestres =====================

local function findLeader(v: Vehicle, e: number): (number, number)
	local seg = v.seg :: Seg
	local best, vL = math.huge, 0
	local halfV = v.length * 0.5
	for _, u in ipairs(seg.vehicles) do
		if u ~= v and u.s > v.s then
			local g = u.s - v.s - halfV - u.length * 0.5
			if g < best then
				best, vL = g, u.v
			end
		end
	end
	if best < math.huge then
		return best, vL
	end
	local base = e - v.s
	local nxt = v.plan[1]
	if nxt then
		local off = if seg.kind == 2 then -seg.toEntryS else 0
		for _, u in ipairs(nxt.vehicles) do
			local g = base + off + u.s - halfV - u.length * 0.5
			if g < best then
				best, vL = g, u.v
			end
		end
		local nxt2 = v.plan[2]
		if best == math.huge and nxt2 and seg.kind == 1 and nxt2.kind == 1 then
			for _, u in ipairs(nxt2.vehicles) do
				local g = base + nxt.path.len + (u.s - nxt.toEntryS) - halfV - u.length * 0.5
				if g < best then
					best, vL = g, u.v
				end
			end
		end
	end
	return best, vL
end

local function pedGap(v: Vehicle): number
	local best = math.huge
	local rx, rz = -v.dirZ, v.dirX
	local halfLen = v.length * 0.5
	local lim = (TrafficConfig.CAR_HALF_WIDTH_M + TrafficConfig.PLAYER_LANE_MARGIN_M) * SPM
	local look = TrafficConfig.PLAYER_BRAKE_LOOKAHEAD_M * SPM
	for _, p in ipairs(peds) do
		if math.abs(p.y - ROAD_Y) < 9 then
			local dx, dz = p.x - v.pos.X, p.z - v.pos.Z
			local along = dx * v.dirX + dz * v.dirZ
			if along > halfLen - SPM and along < look then
				local lat = dx * rx + dz * rz
				local tArr = math.clamp(along / math.max(v.v, 3 * SPM), 0, 2.5)
				local latPred = lat + (p.vx * rx + p.vz * rz) * tArr
				if math.abs(lat) < lim or math.abs(latPred) < lim then
					local gap = along - halfLen - 2.5 * SPM
					if gap < best then
						best = gap
					end
				end
			end
		end
	end
	return best
end

-- ===================== Interseções =====================

local function yieldsTo(v: Vehicle, lane: Seg, conn: Seg, m: Vehicle, L: Seg, cm: Seg, isSignal: boolean): boolean
	if isSignal then
		if L.group ~= lane.group then
			return false -- fases não sobrepostas
		end
		if conn.move ~= cm.move then
			return conn.move < cm.move
		end
		return v.id > m.id
	end
	if lane.rank ~= L.rank then
		return lane.rank < L.rank
	end
	if conn.move ~= cm.move then
		return conn.move < cm.move
	end
	-- regra da mão direita
	local rx, rz = -lane.endDirZ, lane.endDirX
	local side = (-L.endDirX) * rx + (-L.endDirZ) * rz
	if side > 0.2 then
		return true
	elseif side < -0.2 then
		return false
	end
	return v.id > m.id
end

-- Retorna (deve ceder, deve reduzir) para o conector `conn` a partir da faixa `lane`.
local function mustYield(v: Vehicle, lane: Seg, conn: Seg, node: Node?): (boolean, boolean)
	local nodeKey = lane.endNode :: string
	local isSignal = lane.group ~= nil and node ~= nil and node.ct == 2
	local forced1 = v.waitTime > TrafficConfig.YIELD_FORCE_SECONDS
	local forced2 = v.waitTime > TrafficConfig.BOX_FORCE_SECONDS
	local slow = false

	if not forced1 then
		local occ = occupants[nodeKey]
		if occ then
			for _, o in ipairs(occ) do
				local os_ = o.seg
				if o ~= v and os_ and os_.kind == 2 and TrafficGraph.Conflict(conn, os_) then
					return true, false
				end
			end
		end
		for _, L in ipairs(TrafficGraph.GetIncoming(nodeKey)) do
			if L ~= lane then
				if not isSignal and L.rank > lane.rank then
					slow = true
				end
				for _, m in ipairs(L.vehicles) do
					local cm = m.plan[1]
					if m.seg == L and cm and cm.kind == 2 and TrafficGraph.Conflict(conn, cm) then
						local dM = math.max(0, cm.fromExitS - m.s)
						if dM < 45 * SPM then
							local eta = dM / math.max(m.v, 4 * SPM)
							if eta < 6 and yieldsTo(v, lane, conn, m, L, cm, isSignal) then
								return true, slow
							end
						end
					end
				end
			end
		end
	end

	if not forced2 then
		local to = conn.toSeg
		if to then
			for _, u in ipairs(to.vehicles) do
				local d = u.s - conn.toEntryS
				if d < v.length + 6 * SPM or (u.v < SPM and d < 28 * SPM) then
					if d > -4 * SPM then
						return true, slow
					end
				end
			end
		end
	end
	return false, slow
end

-- ===================== Passo da simulação de um veículo =====================

local function recycle(v: Vehicle)
	local seg = v.seg
	if seg then
		leaveSeg(v, seg)
	end
	removeFrom(active, v)
	TrafficVehicles.Release(v)
	stats.recycled += 1
end

local function updateNudge(v: Vehicle)
	TrafficGraph.QuerySlots(v.pos.X + v.dirX * 16 * SPM, v.pos.Z + v.dirZ * 16 * SPM, 22 * SPM, slotBuf)
	local rx, rz = -v.dirZ, v.dirX
	local need = (TrafficConfig.PARKED_SLOT_HALF_WIDTH_M + TrafficConfig.CAR_HALF_WIDTH_M + 0.35) * SPM
	local target = 0
	for _, i in ipairs(slotBuf) do
		local dx, dz = TrafficGraph.slotX[i] - v.pos.X, TrafficGraph.slotZ[i] - v.pos.Z
		local along = dx * v.dirX + dz * v.dirZ
		if along > -v.length * 0.6 and along < 26 * SPM then
			local latLane = dx * rx + dz * rz + v.nudge
			if math.abs(latLane) < need then
				local sign = if latLane >= 0 then 1 else -1
				local n = latLane - sign * need
				if math.abs(n) > math.abs(target) then
					target = n
				end
			end
		end
	end
	v.nudgeTarget = math.clamp(target, -1.3 * SPM, 1.3 * SPM)
end

local function tryLaneChange(v: Vehicle, e: number)
	local seg = v.seg :: Seg
	if seg.kind ~= 1 or seg.laneCount < 2 or v.laneChangeT < 1 or nowClock < v.laneCooldown then
		return
	end
	if v.s < 20 * SPM or v.s > e - 70 * SPM then
		return
	end
	local gapL, vL = findLeader(v, e)
	if gapL > 30 * SPM or vL > 0.75 * seg.speed * v.speedFactor then
		return
	end
	local firstDelta = if math.random() < 0.5 then -1 else 1
	for _, delta in ipairs({ firstDelta, -firstDelta }) do
		local adj = TrafficGraph.GetAdjacentLane(seg, delta)
		if adj and not adj.dead then
			local clear = true
			local bestAhead = math.huge
			for _, u in ipairs(adj.vehicles) do
				if u.s > v.s - 16 * SPM and u.s < v.s + 28 * SPM then
					clear = false
					break
				end
				if u.s > v.s then
					bestAhead = math.min(bestAhead, u.s - v.s - u.length)
				end
			end
			if clear and (bestAhead == math.huge or bestAhead > gapL + 12 * SPM) then
				local oldPos = samplePos(seg.path, v.s)
				local newS = v.s * adj.path.len / math.max(seg.path.len, 1)
				local newPos, tx, tz = TrafficMath.SamplePath(adj.path, newS, nil)
				local rel = oldPos - newPos
				v.lateralStart = rel.X * (-tz) + rel.Z * tx + v.lateral * 0
				v.lateral = v.lateralStart
				v.laneChangeT = 0
				v.laneCooldown = nowClock + TrafficConfig.LANE_CHANGE_COOLDOWN
				leaveSeg(v, seg)
				v.seg = adj
				v.prevSeg = nil
				v.s = newS
				table.clear(v.plan)
				enterSeg(v, adj)
				v.signalL = delta < 0
				v.signalR = delta > 0
				if not ensurePlan(v) then
					v.plan = {}
				end
				stats.laneChanges += 1
				return
			end
		end
	end
end

local function updateSignals(v: Vehicle)
	local seg = v.seg :: Seg
	local nxt = v.plan[1]
	local l, r = false, false
	if v.laneChangeT < 1 then
		return
	end
	if seg.kind == 1 and nxt and nxt.kind == 2 and (nxt.move == 1 or nxt.move == 2 or nxt.move == 0) then
		local d = nxt.fromExitS - v.s
		if d < 45 * SPM then
			l = nxt.move == 1 or nxt.move == 0
			r = nxt.move == 2
		end
	elseif seg.kind == 2 and (seg.move == 1 or seg.move == 2 or seg.move == 0) and v.s < seg.path.len * 0.85 then
		l = seg.move == 1 or seg.move == 0
		r = seg.move == 2
	end
	v.signalL, v.signalR = l, r
end

local function stepVehicle(v: Vehicle, dt: number)
	local seg = v.seg :: Seg
	local spd = v.v
	local e = exitS(v)
	local frontS = v.s + v.length * 0.5
	local nxt = v.plan[1]

	-- velocidade desejada (limite da via × perfil, reduzida com antecedência para curvas)
	local v0 = seg.speed * (if seg.kind == 1 then v.speedFactor else 1)
	if seg.kind == 1 and nxt and nxt.speed < v0 then
		local d = math.max(0, e - frontS)
		v0 = math.min(v0, math.sqrt(nxt.speed * nxt.speed + 2 * B_COMFORT * d))
	end
	local r = spd / math.max(v0, 0.1)
	local a = v.aMax * (1 - r * r * r * r)

	-- seguimento de faixa
	local gapL, vL = findLeader(v, e)
	if gapL < LEADER_LOOK then
		a = math.min(a, idmAccel(v, v0, gapL, vL, MIN_GAP))
	end

	-- semáforos, prioridade e fim de rota
	if seg.kind == 1 then
		local node = if seg.endNode then TrafficGraph.nodes[seg.endNode] else nil
		local stopS = math.min(seg.stopS, e - SPM)
		local gapStop = stopS - frontS
		if not nxt then
			-- sem rota: para ao fim da faixa
			a = math.min(a, idmAccel(v, v0, e - frontS - SPM, 0, SPM))
			v.noRoute = true
		elseif gapStop > -2.5 * SPM and gapStop < SIGNAL_LOOK then
			local mustStop = false
			local yielding = false
			if node and seg.group ~= nil and node.ct == 2 then
				local state = TrafficMath.SignalState(seg.endNode :: string, seg.group, serverNow)
				if state == STATE_RED then
					mustStop = not (spd > 3 * SPM and gapStop < brakeDist(spd, 6 * SPM))
				elseif state == STATE_YELLOW then
					mustStop = spd < 2 * SPM or gapStop > brakeDist(spd, 3.5 * SPM)
				end
			end
			if not mustStop and nxt.kind == 2 and not v.forceGo then
				local decision = brakeDist(spd, B_COMFORT) + 12 * SPM
				if gapStop < decision then
					local y, slow = mustYield(v, seg, nxt, node)
					if y then
						mustStop = true
						yielding = true
					end
					if slow and gapStop < 30 * SPM then
						v0 = math.min(v0, 8 * SPM)
					end
				end
			end
			if yielding then
				if spd < 0.5 * SPM and gapStop < 5 * SPM then
					v.waitTime += dt
					if v.waitTime > TrafficConfig.YIELD_FORCE_SECONDS and not v.forceGo then
						-- desempate: após o timeout, ignora cessão de passagem (anti-deadlock)
						if v.waitTime > TrafficConfig.BOX_FORCE_SECONDS then
							v.forceGo = true
						end
						stats.forced += 1
					end
				end
			else
				v.waitTime = math.max(0, v.waitTime - dt)
			end
			if mustStop and gapStop > -2.5 * SPM then
				a = math.min(a, idmAccel(v, v0, gapStop, 0, SPM))
			end
		end
	end

	-- jogador à frente na pista (somente LOD próximo)
	if v.tier == 1 and #peds > 0 then
		local pg = pedGap(v)
		if pg < math.huge then
			a = math.min(a, idmAccel(v, v0, pg, 0, 2 * SPM))
		end
	end

	a = math.clamp(a, -B_MAX, v.aMax)
	local vNew = math.max(0, spd + a * dt)
	v.s += (spd + vNew) * 0.5 * dt
	v.v = vNew
	v.braking = a < -0.7 * SPM or (vNew < SPM and a < 0.25 * SPM)
	if vNew < 0.3 * SPM then
		v.stoppedTime += dt
	else
		v.stoppedTime = 0
	end

	-- transições de segmento
	for _ = 1, 3 do
		local es = exitS(v)
		if v.s < es then
			break
		end
		local nx = v.plan[1]
		local cur = v.seg :: Seg
		if not nx then
			v.s = es
			v.v = 0
			v.noRoute = true
			break
		end
		local newS = if cur.kind == 1 then v.s - es else cur.toEntryS + (v.s - cur.path.len)
		leaveSeg(v, cur)
		v.prevSeg = cur
		v.seg = nx
		table.remove(v.plan, 1)
		v.s = newS
		enterSeg(v, nx)
		if not ensurePlan(v) then
			-- fim de rota (sem conectores): o veículo para ao fim da faixa e será reciclado
			v.noRoute = true
		end
	end

	-- suavização lateral (troca de faixa + desvio de carros estacionados)
	if v.laneChangeT < 1 then
		v.laneChangeT = math.min(1, v.laneChangeT + dt / LANE_CHANGE_SECONDS)
		local t = v.laneChangeT
		local sm = t * t * (3 - 2 * t)
		v.lateral = v.lateralStart * (1 - sm)
		if v.laneChangeT >= 1 then
			v.lateral = 0
			v.signalL, v.signalR = false, false
		end
	end
	local dn = v.nudgeTarget - v.nudge
	if dn ~= 0 then
		local mx = 1.2 * SPM * dt
		v.nudge += math.clamp(dn, -mx, mx)
	end
end

-- ===================== Spawn =====================

local function inView(px: number, pz: number, distSq: number): boolean
	local l = math.sqrt(distSq)
	if l < 1 then
		return true
	end
	local dot = ((px - camPos.X) * camLookX + (pz - camPos.Z) * camLookZ) / l
	return dot > 0.4
end

local function pickProfile(): TrafficConfig.DriverProfile
	local r = math.random()
	local acc = 0
	for _, p in ipairs(TrafficConfig.DriverProfiles) do
		acc += p.weight
		if r <= acc then
			return p
		end
	end
	return TrafficConfig.DriverProfiles[2]
end

local function trySpawn(): boolean
	if TrafficGraph.spawnTotal <= 0 then
		return false
	end
	for _ = 1, 8 do
		local edge = TrafficGraph.RandomEdge(math.random())
		if edge and not edge.dead then
			local dir = if math.random() < 0.5 then 1 else -1
			local lanes = TrafficGraph.GetLanes(edge, dir)
			if #lanes == 0 then
				lanes = TrafficGraph.GetLanes(edge, -dir)
			end
			if #lanes > 0 then
				local lane = lanes[math.random(#lanes)]
				local len = lane.path.len
				if len > 30 * SPM then
					local s = (8 + math.random() * (len / SPM - 30)) * SPM
					local p = samplePos(lane.path, s)
					local dx, dz = p.X - camPos.X, p.Z - camPos.Z
					local dSq = dx * dx + dz * dz
					if dSq >= SPAWN_MIN_SQ and dSq <= SPAWN_MAX_SQ and (dSq >= SPAWN_VIS_SQ or not inView(p.X, p.Z, dSq)) then
						local free = true
						for _, u in ipairs(lane.vehicles) do
							if math.abs(u.s - s) < 18 * SPM + u.length then
								free = false
								break
							end
						end
						if free then
							local v = TrafficVehicles.Acquire()
							if v then
								local prof = pickProfile()
								v.profileName = prof.name
								v.speedFactor = prof.speedMin + math.random() * (prof.speedMax - prof.speedMin)
								v.aMax = prof.accelMps2 * SPM
								v.headway = prof.headwaySec
								v.seg = lane
								v.prevSeg = nil
								table.clear(v.plan)
								v.s = s
								v.v = math.min(lane.speed * v.speedFactor * 0.85, lane.speed)
								v.lateral, v.lateralStart, v.laneChangeT = 0, 0, 1
								v.nudge, v.nudgeTarget = 0, 0
								v.laneCooldown = nowClock + math.random() * 5
								v.waitTime, v.stoppedTime = 0, 0
								v.forceGo, v.crossing, v.noRoute = false, false, false
								v.braking, v.signalL, v.signalR = false, false, false
								v.nextUpdate = nowClock + math.random() * MEDIUM_DT
								v.accDt = 0
								v.nextSlow = nowClock + math.random() * 0.3
								enterSeg(v, lane)
								if ensurePlan(v) then
									updatePose(v)
									TrafficVehicles.SetTier(v, 3)
									TrafficVehicles.Show(v)
									table.insert(active, v)
									stats.spawned += 1
									return true
								end
								leaveSeg(v, lane)
								v.seg = nil
								TrafficVehicles.Release(v)
							end
						end
					end
				end
			end
		end
	end
	return false
end

-- ===================== Ciclo principal =====================

local function refreshPeds()
	table.clear(peds)
	for _, plr in ipairs(Players:GetPlayers()) do
		local ch = plr.Character
		local root = if ch then ch:FindFirstChild("HumanoidRootPart") else nil
		if root and root:IsA("BasePart") then
			local vel = root.AssemblyLinearVelocity
			table.insert(peds, { x = root.Position.X, y = root.Position.Y, z = root.Position.Z, vx = vel.X, vz = vel.Z })
		end
	end
end

local function refreshEnvironment()
	local nightAttr = Lighting:GetAttribute("IFSulIsNight")
	clockHour = Lighting.ClockTime
	if type(nightAttr) == "boolean" then
		isNight = nightAttr
	else
		isNight = clockHour < 5.5 or clockHour > 18.5
	end
end

local lastLightAssign = 0
local lastSlow = 0
local lastDebug = 0

local function onFrame(dt: number)
	nowClock = os.clock()
	serverNow = Workspace:GetServerTimeNow()
	blinkOn = (math.floor(nowClock * 1.6) % 2) == 0
	if dt > 0.1 then
		dt = 0.1
	end

	local cam = Workspace.CurrentCamera
	if cam then
		camPos = cam.CFrame.Position
		local lv = cam.CFrame.LookVector
		local l = math.sqrt(lv.X * lv.X + lv.Z * lv.Z)
		if l > 0.01 then
			camLookX, camLookZ = lv.X / l, lv.Z / l
		end
	end

	-- regulador adaptativo de frametime
	frameEma = frameEma * 0.92 + dt * 0.08
	local poolSize = TrafficVehicles.PoolSize()
	if nowClock - lastCeilingChange > 0.5 then
		if frameEma > TrafficConfig.FRAMETIME_HIGH then
			ceiling = math.max(TrafficConfig.MIN_ACTIVE_VEHICLES, math.floor(ceiling * 0.9))
			lastCeilingChange = nowClock
		elseif frameEma < TrafficConfig.FRAMETIME_LOW and nowClock - lastCeilingChange > 4 and ceiling < poolSize then
			ceiling = math.min(poolSize, ceiling + 2)
			lastCeilingChange = nowClock
		end
	end
	local densityCap = math.floor(ceiling * TrafficMath.HourlyDensity(clockHour) + 0.5)
	local target = math.max(math.min(ceiling, TrafficConfig.MIN_ACTIVE_VEHICLES), densityCap)
	target = math.min(target, ceiling)

	-- simulação com LOD + time-slicing
	local farthest: Vehicle? = nil
	local farthestSq = -1
	local lightCandidates: { Vehicle } = {}
	local doSlow = nowClock - lastSlow > 0.2
	if doSlow then
		lastSlow = nowClock
	end

	local i = 1
	while i <= #active do
		local v = active[i]
		local dx, dz = v.pos.X - camPos.X, v.pos.Z - camPos.Z
		local dSq = dx * dx + dz * dz
		v.camDistSq = dSq

		local seg = v.seg
		local drop = false
		if not seg or dSq > DESPAWN_SQ then
			drop = true
		elseif v.noRoute and (dSq > (60 * SPM) ^ 2 or v.stoppedTime > 20) then
			drop = true
		elseif seg.dead and dSq > (110 * SPM) ^ 2 then
			drop = true
		elseif v.stoppedTime > TrafficConfig.STUCK_RECYCLE_SECONDS and dSq > (90 * SPM) ^ 2 then
			drop = true
		end

		if drop then
			recycle(v)
		else
			local tier = if dSq < NEAR_SQ then 1 elseif dSq < MEDIUM_SQ then 2 else 3
			if tier ~= v.tier then
				TrafficVehicles.SetTier(v, tier)
			end
			v.accDt += dt
			if tier == 1 or nowClock >= v.nextUpdate then
				local step = math.min(v.accDt, 0.12)
				v.accDt = 0
				v.nextUpdate = nowClock + (if tier == 2 then MEDIUM_DT elseif tier == 3 then FAR_DT else 0)
				if doSlow and tier <= 2 then
					local e = exitS(v)
					if tier == 1 then
						updateNudge(v)
						updateSignals(v)
					end
					tryLaneChange(v, e)
				end
				if v.seg then
					stepVehicle(v, step)
					updatePose(v)
					if tier <= 2 then
						TrafficVehicles.UpdateLights(v, isNight, v.braking, blinkOn and tier == 1)
					end
				end
			end
			if tier == 1 and isNight and dSq < LIGHT_FOCUS_SQ then
				table.insert(lightCandidates, v)
			end
			if dSq > farthestSq then
				farthestSq = dSq
				farthest = v
			end
			i += 1
		end
	end

	-- poucos focos reais apenas perto do jogador, à noite
	if nowClock - lastLightAssign > 0.5 then
		lastLightAssign = nowClock
		table.sort(lightCandidates, function(a: Vehicle, b: Vehicle): boolean
			return a.camDistSq < b.camDistSq
		end)
		TrafficVehicles.AssignRealLights(lightCandidates, isNight)
	end

	-- reduz excesso (teto adaptativo / densidade horária) removendo o mais distante
	if #active > target and farthest then
		recycle(farthest)
	elseif #active < target and poolReady then
		for _ = 1, TrafficConfig.SPAWNS_PER_FRAME do
			if #active >= target or not trySpawn() then
				break
			end
		end
	end

	if nowClock - lastDebug > 1 then
		lastDebug = nowClock
		Workspace:SetAttribute("TrafficActive", #active)
		Workspace:SetAttribute("TrafficCeiling", ceiling)
		Workspace:SetAttribute("TrafficTarget", target)
		Workspace:SetAttribute("TrafficFrameMs", math.floor(frameEma * 10000) / 10)
		Workspace:SetAttribute("TrafficEdges", #TrafficGraph.spawnEdges)
		Workspace:SetAttribute("TrafficSpawned", stats.spawned)
		Workspace:SetAttribute("TrafficRecycled", stats.recycled)
		Workspace:SetAttribute("TrafficForced", stats.forced)
		Workspace:SetAttribute("TrafficLaneChanges", stats.laneChanges)
		Workspace:SetAttribute("TrafficUTurns", stats.uTurns)
		local stopped, moving = 0, 0
		local maxStop = 0
		for _, v in ipairs(active) do
			if v.v < 0.3 * SPM then
				stopped += 1
			else
				moving += 1
			end
			maxStop = math.max(maxStop, v.stoppedTime)
		end
		Workspace:SetAttribute("TrafficStopped", stopped)
		Workspace:SetAttribute("TrafficMoving", moving)
		Workspace:SetAttribute("TrafficMaxStopSeconds", math.floor(maxStop))
	end
end

-- ===================== Inicialização =====================

local function waitForTemplates(): { Model }
	local folder = IFSulFolder:WaitForChild(TrafficConfig.TEMPLATE_FOLDER_NAME, 60)
	local deadline = os.clock() + 15
	while folder do
		local ready = folder:GetAttribute("Ready") == true
		local expected = (folder:GetAttribute("ExpectedCount") :: number?) or 1
		if ready and #folder:GetChildren() >= expected then
			break
		end
		if os.clock() > deadline and ready and #folder:GetChildren() > 0 then
			break
		end
		task.wait(0.2)
	end
	local out: { Model } = {}
	if folder then
		for _, c in ipairs(folder:GetChildren()) do
			if c:IsA("Model") then
				table.insert(out, c)
			end
		end
		table.sort(out, function(a: Model, b: Model): boolean
			return a.Name < b.Name
		end)
	end
	return out
end

local function snapshotLoop()
	local remotes = IFSulFolder:WaitForChild("Remotes")
	local rf = remotes:WaitForChild(TrafficConfig.SNAPSHOT_REMOTE_NAME) :: RemoteFunction
	local lastApply = -10
	while true do
		local cam = Workspace.CurrentCamera
		local pos = if cam then cam.CFrame.Position else Vector3.zero
		local ok, res = pcall(function()
			return rf:InvokeServer(pos.X, pos.Z, TrafficGraph.version, TrafficGraph.centerX, TrafficGraph.centerZ)
		end)
		local wait = TrafficConfig.SNAPSHOT_POLL_SECONDS
		if ok and type(res) == "table" then
			if res.unchanged ~= true and type(res.edges) == "table" then
				local now = os.clock()
				if TrafficGraph.version == -1 or (now - lastApply) >= 2 then
					TrafficGraph.Apply(res)
					lastApply = now
				end
			end
		elseif ok then
			wait = 1.5 -- limitado pelo servidor; tenta de novo logo
		end
		task.wait(wait)
	end
end

task.spawn(function()
	local templates = waitForTemplates()
	if #templates == 0 then
		warn("[Traffic] Nenhum template de veículo disponível; tráfego desativado.")
		return
	end

	TrafficSignals.Init()
	task.spawn(snapshotLoop)

	local mobile = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
	local size = if mobile then TrafficConfig.POOL_SIZE_MOBILE else TrafficConfig.POOL_SIZE_DESKTOP
	ceiling = size
	TrafficVehicles.BuildPool(templates, size, 4)
	poolReady = true

	refreshEnvironment()
	Lighting:GetAttributeChangedSignal("IFSulIsNight"):Connect(refreshEnvironment)
	Lighting:GetPropertyChangedSignal("ClockTime"):Connect(refreshEnvironment)

	task.spawn(function()
		while true do
			refreshPeds()
			if Workspace.CurrentCamera then
				TrafficSignals.Step(Workspace.CurrentCamera.CFrame.Position)
			end
			task.wait(0.2)
		end
	end)

	RunService.PreRender:Connect(onFrame)
end)

_ = localPlayer
