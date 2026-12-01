--!strict
-- Grafo viário local do cliente: arestas, nós, faixas (lane polylines mão-direita), conectores Bézier
-- nas interseções, conflitos entre conectores, linhas de retenção e vagas estacionadas.
-- Construído a partir de snapshots enviados por TrafficSnapshot (servidor). Toda a geometria de
-- faixas usa RoadGraph.GetLaneOffsetMeters (contrato já implementado na infraestrutura do grafo).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local Config = require(IFSulFolder:WaitForChild("Config"))
local RoadGraph = require(IFSulFolder:WaitForChild("RoadGraph"))
local TrafficConfig = require(IFSulFolder:WaitForChild("TrafficConfig"))
local TrafficMath = require(IFSulFolder:WaitForChild("TrafficMath"))

local SPM = Config.STUDS_PER_METER
local ROAD_Y = TrafficConfig.ROAD_SURFACE_Y

export type Seg = {
	id: number,
	kind: number, -- 1 = faixa, 2 = conector de interseção
	path: TrafficMath.PolyPath,
	vehicles: { any },
	speed: number, -- limite em studs/s
	rclass: number,
	rank: number, -- prioridade da via (maior = preferencial)
	dead: boolean,
	-- faixa
	edge: Edge?,
	dir: number,
	lane: number,
	laneCount: number,
	endNode: string?,
	stopS: number,
	group: number?,
	endDirX: number,
	endDirZ: number,
	-- conector
	node: string?,
	fromSeg: Seg?,
	toSeg: Seg?,
	fromExitS: number,
	toEntryS: number,
	move: number, -- 3 reto, 2 direita, 1 esquerda, 0 retorno
	angle: number,
}

export type Edge = {
	key: string,
	from: string,
	to: string,
	pts: { Vector3 },
	rclass: number,
	oneway: number,
	lf: number,
	lb: number,
	lw: number,
	speedMps: number,
	rank: number,
	lengthStuds: number,
	arterial: boolean,
	rg: any,
	lanesFwd: { Seg }?,
	lanesBwd: { Seg }?,
	lastSeen: number,
	dead: boolean,
	geomHash: number,
	weight: number,
}

export type Node = {
	key: string,
	x: number,
	z: number,
	ct: number,
	e: { string },
	tn: { [string]: { string } },
	sg: { [string]: number }?,
	incoming: { Seg }?,
}

local Graph = {}

Graph.edges = {} :: { [string]: Edge }
Graph.nodes = {} :: { [string]: Node }
Graph.lights = {} :: { any }
Graph.crosswalks = {} :: { any }
Graph.version = -1
Graph.centerX = 0
Graph.centerZ = 0
Graph.sequence = 0
Graph.edgeCount = 0

Graph.spawnEdges = {} :: { Edge }
Graph.spawnCum = {} :: { number }
Graph.spawnTotal = 0

Graph.slotX = {} :: { number }
Graph.slotZ = {} :: { number }
Graph.slotYaw = {} :: { number }
Graph.slotCount = 0
local slotGrid: { [number]: { number } } = {}
local SLOT_CELL = 30 * SPM

local nextSegId = 1
local connCache: { [string]: Seg? } = {}
local conflictCache: { [string]: boolean } = {}

local SET_BACK = TrafficConfig.STOP_LINE_SETBACK_M * SPM

local function kmhToStudsPerSec(kmh: number): number
	return kmh / 3.6 * SPM
end

local function cellKey(cx: number, cz: number): number
	return (cx + 100000) * 262144 + (cz + 100000)
end

local function geomHash(pts: { Vector3 }): number
	local a = pts[1]
	local b = pts[#pts]
	return #pts * 1000003 + math.floor(a.X * 10) * 31 + math.floor(a.Z * 10) * 17 + math.floor(b.X * 10) * 13 + math.floor(b.Z * 10) * 7
end

local function newSeg(kind: number, path: TrafficMath.PolyPath): Seg
	local s: Seg = {
		id = nextSegId,
		kind = kind,
		path = path,
		vehicles = {},
		speed = 0,
		rclass = 0,
		rank = 0,
		dead = false,
		edge = nil,
		dir = 1,
		lane = 1,
		laneCount = 1,
		endNode = nil,
		stopS = path.len,
		group = nil,
		endDirX = 0,
		endDirZ = 1,
		node = nil,
		fromSeg = nil,
		toSeg = nil,
		fromExitS = path.len,
		toEntryS = 0,
		move = 3,
		angle = 0,
	}
	nextSegId += 1
	return s
end

-- ===================== Faixas =====================

local function laneCountFor(edge: Edge, dir: number): number
	if edge.oneway == 1 then
		return if dir == 1 then math.max(1, edge.lf) else 0
	elseif edge.oneway == 2 then
		return if dir == -1 then math.max(1, edge.lb) else 0
	end
	return math.max(1, if dir == 1 then edge.lf else edge.lb)
end

-- Posição da linha de retenção ao longo da faixa (considera faixas de pedestres próximas do nó).
local function computeStopS(seg: Seg, endNodeKey: string): number
	local stop = seg.path.len - SET_BACK
	local pts = seg.path.pts
	local bestS = -1
	for _, cw in ipairs(Graph.crosswalks) do
		local dx = cw.x - pts[#pts].X
		local dz = cw.z - pts[#pts].Z
		if dx * dx + dz * dz < (38 * SPM) ^ 2 then
			local _, _, dSq, _, _, frac = RoadGraph.ClosestPointOnPolyline(pts, cw.x, cw.z)
			if dSq < (7 * SPM) ^ 2 then
				local sCw = frac * seg.path.len
				if sCw > seg.path.len - 38 * SPM and sCw > bestS then
					bestS = sCw - (math.max(cw.w, 2) * 0.5 + 1.6) * SPM
				end
			end
		end
	end
	if bestS > 0 then
		stop = math.min(stop, bestS)
	end
	return math.max(stop, 0)
end

local function buildLanes(edge: Edge, dir: number): { Seg }
	local count = laneCountFor(edge, dir)
	local out: { Seg } = {}
	local endNode = if dir == 1 then edge.to else edge.from
	for i = 1, count do
		local offM = RoadGraph.GetLaneOffsetMeters(edge.rg, dir, i)
		local pts = TrafficMath.OffsetPolyline(edge.pts, offM * SPM, ROAD_Y)
		if dir == -1 then
			local rev: { Vector3 } = table.create(#pts)
			for k = #pts, 1, -1 do
				table.insert(rev, pts[k])
			end
			pts = rev
		end
		local seg = newSeg(1, TrafficMath.BuildPath(pts))
		seg.edge = edge
		seg.dir = dir
		seg.lane = i
		seg.laneCount = count
		seg.speed = edge.speedMps
		seg.rclass = edge.rclass
		seg.rank = edge.rank
		seg.endNode = endNode
		local _, dx, dz = TrafficMath.SamplePath(seg.path, seg.path.len, nil)
		seg.endDirX, seg.endDirZ = dx, dz
		seg.stopS = computeStopS(seg, endNode)
		local node = Graph.nodes[endNode]
		if node and node.sg then
			seg.group = node.sg[edge.key]
		end
		table.insert(out, seg)
	end
	return out
end

function Graph.GetLanes(edge: Edge, dir: number): { Seg }
	if dir == 1 then
		if not edge.lanesFwd then
			edge.lanesFwd = buildLanes(edge, 1)
		end
		return edge.lanesFwd :: { Seg }
	end
	if not edge.lanesBwd then
		edge.lanesBwd = buildLanes(edge, -1)
	end
	return edge.lanesBwd :: { Seg }
end

-- Faixa adjacente (delta = -1 ou +1) na mesma aresta e sentido, se existir.
function Graph.GetAdjacentLane(seg: Seg, delta: number): Seg?
	local edge = seg.edge
	if not edge or seg.kind ~= 1 then
		return nil
	end
	local lanes = Graph.GetLanes(edge, seg.dir)
	return lanes[seg.lane + delta]
end

-- ===================== Conectores =====================

local function buildConnector(from: Seg, to: Seg, nodeKey: string): Seg
	local fromLen = from.path.len
	local toLen = to.path.len

	-- ângulo estimado a partir das tangentes de entrada/saída no nó
	local _, d0x, d0z = TrafficMath.SamplePath(from.path, fromLen, nil)
	local _, d2x, d2z = TrafficMath.SamplePath(to.path, 0, nil)
	local angle = TrafficMath.SignedTurnAngle(d0x, d0z, d2x, d2z)
	local absAngle = math.abs(angle)

	local c0 = (2.5 + 7.0 * math.clamp(absAngle / (math.pi * 0.5), 0, 1)) * SPM
	local c = math.min(c0, fromLen * 0.45, toLen * 0.45)
	local p0, e0x, e0z = TrafficMath.SamplePath(from.path, fromLen - c, nil)
	local p2, e2x, e2z = TrafficMath.SamplePath(to.path, c, nil)

	local p1: Vector3
	if absAngle > 2.5 then
		-- retorno em "U": controle à frente de p0
		local mid = (p0 + p2) * 0.5
		local sep = (p0 - p2).Magnitude
		p1 = mid + Vector3.new(e0x, 0, e0z) * (sep * 0.5 + 4 * SPM)
	elseif absAngle < 0.06 then
		p1 = (p0 + p2) * 0.5
	else
		p1 = TrafficMath.TangentIntersection(p0, e0x, e0z, p2, e2x, e2z) or ((p0 + p2) * 0.5)
	end

	local pts = TrafficMath.QuadBezier(p0, p1, p2, TrafficConfig.CONNECTOR_SAMPLES)
	local seg = newSeg(2, TrafficMath.BuildPath(pts))
	seg.node = nodeKey
	seg.fromSeg = from
	seg.toSeg = to
	seg.fromExitS = fromLen - c
	seg.toEntryS = c
	seg.angle = angle
	seg.move = if absAngle > 2.5 then 0 elseif absAngle < 0.52 then 3 elseif angle > 0 then 2 else 1
	seg.rclass = from.rclass
	seg.rank = from.rank

	local limit = math.min(from.speed, to.speed)
	local t = math.clamp(absAngle / (math.pi * 0.5), 0, 1)
	local turnSpeed = kmhToStudsPerSec(34 - 22 * t) -- reto 34 km/h; 90° ~12 km/h
	if absAngle > 2.5 then
		turnSpeed = kmhToStudsPerSec(9)
	end
	seg.speed = math.min(limit, math.max(turnSpeed, kmhToStudsPerSec(8)))
	if absAngle < 0.2 then
		seg.speed = limit
	end
	return seg
end

function Graph.GetConnectorBetween(from: Seg, to: Seg, nodeKey: string): Seg
	local key = tostring(from.id) .. ">" .. tostring(to.id)
	local cached = connCache[key]
	if cached then
		return cached
	end
	local conn = buildConnector(from, to, nodeKey)
	connCache[key] = conn
	return conn
end

-- Conector de uma faixa de chegada para a aresta de saída informada (nil se ilegal).
function Graph.GetConnector(from: Seg, toEdgeKey: string): Seg?
	local nodeKey = from.endNode
	if not nodeKey then
		return nil
	end
	local toEdge = Graph.edges[toEdgeKey]
	if not toEdge then
		return nil
	end
	local tdir
	if toEdge.from == nodeKey then
		tdir = 1
	elseif toEdge.to == nodeKey then
		tdir = -1
	else
		return nil
	end
	local lanes = Graph.GetLanes(toEdge, tdir)
	if #lanes == 0 then
		return nil
	end
	local idx = math.clamp(math.round(from.lane / math.max(1, from.laneCount) * #lanes), 1, #lanes)
	return Graph.GetConnectorBetween(from, lanes[idx], nodeKey)
end

-- Retorno (U-turn) no fim de via sem saída: faixa oposta da mesma aresta.
function Graph.GetUTurn(from: Seg): Seg?
	local edge = from.edge
	local nodeKey = from.endNode
	if not edge or not nodeKey then
		return nil
	end
	local lanes = Graph.GetLanes(edge, -from.dir)
	if #lanes == 0 then
		return nil
	end
	-- da faixa mais externa para a mais interna da pista oposta
	return Graph.GetConnectorBetween(from, lanes[math.min(#lanes, 1)], nodeKey)
end

function Graph.GetAllowedExits(from: Seg): { string }
	local nodeKey = from.endNode
	local edge = from.edge
	if not nodeKey or not edge then
		return {}
	end
	local node = Graph.nodes[nodeKey]
	if not node then
		return {}
	end
	return node.tn[edge.key] or {}
end

-- Dois conectores do mesmo nó se cruzam/fundem? (cache simétrico)
function Graph.Conflict(a: Seg, b: Seg): boolean
	if a == b then
		return false
	end
	if a.fromSeg == b.fromSeg then
		return false -- mesma faixa de origem: seguem em fila
	end
	if a.toSeg == b.toSeg then
		return true -- fusão na mesma faixa de destino
	end
	local k = if a.id < b.id then tostring(a.id) .. ":" .. tostring(b.id) else tostring(b.id) .. ":" .. tostring(a.id)
	local cached = conflictCache[k]
	if cached ~= nil then
		return cached
	end
	local res = TrafficMath.PolylinesIntersect(a.path.pts, b.path.pts)
	conflictCache[k] = res
	return res
end

-- Todas as faixas que chegam ao nó.
function Graph.GetIncoming(nodeKey: string): { Seg }
	local node = Graph.nodes[nodeKey]
	if not node then
		return {}
	end
	if node.incoming then
		return node.incoming
	end
	local list: { Seg } = {}
	for _, ek in ipairs(node.e) do
		local edge = Graph.edges[ek]
		if edge then
			local dir = if edge.to == nodeKey then 1 elseif edge.from == nodeKey then -1 else 0
			if dir ~= 0 then
				for _, lane in ipairs(Graph.GetLanes(edge, dir)) do
					table.insert(list, lane)
				end
			end
		end
	end
	node.incoming = list
	return list
end

-- ===================== Spawn =====================

function Graph.RandomEdge(r: number): Edge?
	local total = Graph.spawnTotal
	if total <= 0 then
		return nil
	end
	local target = r * total
	local lo, hi = 1, #Graph.spawnCum
	while lo < hi do
		local mid = (lo + hi) // 2
		if Graph.spawnCum[mid] < target then
			lo = mid + 1
		else
			hi = mid
		end
	end
	return Graph.spawnEdges[lo]
end

-- ===================== Vagas estacionadas =====================

function Graph.QuerySlots(x: number, z: number, radius: number, out: { number })
	table.clear(out)
	local inv = 1 / SLOT_CELL
	local rSq = radius * radius
	for cx = math.floor((x - radius) * inv), math.floor((x + radius) * inv) do
		for cz = math.floor((z - radius) * inv), math.floor((z + radius) * inv) do
			local cell = slotGrid[cellKey(cx, cz)]
			if cell then
				for _, i in ipairs(cell) do
					local dx = Graph.slotX[i] - x
					local dz = Graph.slotZ[i] - z
					if dx * dx + dz * dz <= rSq then
						table.insert(out, i)
					end
				end
			end
		end
	end
end

-- ===================== Aplicação de snapshots =====================

local function classWeight(edge: Edge): number
	if edge.arterial then
		return TrafficConfig.ARTERIAL_WEIGHT
	end
	return TrafficConfig.ClassWeight[edge.rclass] or 0.08
end

local function rebuildSpawnList()
	table.clear(Graph.spawnEdges)
	table.clear(Graph.spawnCum)
	local total = 0
	for _, edge in pairs(Graph.edges) do
		if not edge.dead and edge.weight > 0 then
			total += edge.weight
			table.insert(Graph.spawnEdges, edge)
			table.insert(Graph.spawnCum, total)
		end
	end
	Graph.spawnTotal = total
end

local function retireEdge(edge: Edge)
	edge.dead = true
	for _, list in ipairs({ edge.lanesFwd or {}, edge.lanesBwd or {} }) do
		for _, seg in ipairs(list) do
			seg.dead = true
		end
	end
end

function Graph.Apply(snap: any)
	Graph.sequence += 1
	local seq = Graph.sequence
	Graph.version = snap.version
	Graph.centerX = snap.cx
	Graph.centerZ = snap.cz

	-- nós: substitui integralmente (turnos/semáforos podem ter mudado)
	local newNodes: { [string]: Node } = {}
	for key, n in pairs(snap.nodes) do
		newNodes[key] = {
			key = key,
			x = n.x,
			z = n.z,
			ct = n.ct,
			e = n.e,
			tn = n.tn,
			sg = n.sg,
			incoming = nil,
		}
	end
	Graph.nodes = newNodes

	table.clear(Graph.crosswalks)
	for _, cw in ipairs(snap.crosswalks) do
		table.insert(Graph.crosswalks, cw)
	end
	Graph.lights = snap.lights

	local added = 0
	for _, se in ipairs(snap.edges) do
		local existing = Graph.edges[se.k]
		local gh = geomHash(se.p)
		if existing and existing.geomHash == gh and not existing.dead then
			existing.lastSeen = seq
		else
			if existing then
				retireEdge(existing)
			end
			local len = RoadGraph.ComputePolylineLengthStuds(se.p)
			local speedKmh = if se.sp > 0 then se.sp else (RoadGraph.DEFAULT_SPEED_LIMIT_KMH[se.c] or 40)
			local edge: Edge = {
				key = se.k,
				from = se.f,
				to = se.t,
				pts = se.p,
				rclass = se.c,
				oneway = se.ow,
				lf = se.lf,
				lb = se.lb,
				lw = se.lw,
				speedMps = kmhToStudsPerSec(speedKmh),
				rank = if se.ar then 255 else se.dn,
				lengthStuds = len,
				arterial = se.ar,
				rg = {
					isOneway = se.ow ~= 0,
					onewayBackward = se.ow == 2,
					lanesForward = se.lf,
					lanesBackward = se.lb,
					laneWidthMeters = se.lw,
				},
				lanesFwd = nil,
				lanesBwd = nil,
				lastSeen = seq,
				dead = false,
				geomHash = gh,
				weight = 0,
			}
			local dnFactor = 0.7 + 0.6 * math.clamp(se.dn / 255, 0, 1)
			edge.weight = classWeight(edge) * dnFactor * math.min(len, 400 * SPM)
			Graph.edges[se.k] = edge
			added += 1
		end
	end

	-- aposenta arestas que sumiram do snapshot (tiles descarregados / região deixada para trás)
	local removed = 0
	for key, edge in pairs(Graph.edges) do
		if edge.lastSeen ~= seq then
			retireEdge(edge)
			Graph.edges[key] = nil
			removed += 1
		end
	end
	if added > 0 or removed > 0 then
		table.clear(connCache)
		table.clear(conflictCache)
		-- faixas guardam o grupo semafórico no momento da criação: invalida os caches de faixas vivas
		for _, edge in pairs(Graph.edges) do
			if edge.lanesFwd or edge.lanesBwd then
				-- mantém segmentos (veículos podem estar neles); apenas atualiza o grupo
				for _, list in ipairs({ edge.lanesFwd or {}, edge.lanesBwd or {} }) do
					for _, seg in ipairs(list) do
						local node = if seg.endNode then newNodes[seg.endNode] else nil
						seg.group = if node and node.sg then node.sg[edge.key] else nil
					end
				end
			end
		end
	end
	rebuildSpawnList()

	-- vagas estacionadas
	table.clear(Graph.slotX)
	table.clear(Graph.slotZ)
	table.clear(Graph.slotYaw)
	table.clear(slotGrid)
	local slots: { number } = snap.slots
	local n = 0
	local inv = 1 / SLOT_CELL
	for i = 1, #slots, 3 do
		n += 1
		Graph.slotX[n] = slots[i]
		Graph.slotZ[n] = slots[i + 1]
		Graph.slotYaw[n] = slots[i + 2]
		local ck = cellKey(math.floor(slots[i] * inv), math.floor(slots[i + 1] * inv))
		local cell = slotGrid[ck]
		if not cell then
			cell = {}
			slotGrid[ck] = cell
		end
		table.insert(cell, n)
	end
	Graph.slotCount = n
end

return Graph
