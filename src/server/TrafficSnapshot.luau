--!strict
-- Constrói snapshots compactos do grafo viário ativo (RoadGraphManager) para o cliente simular o tráfego.
-- Apenas topologia estática (arestas, nós, conversões permitidas, fases semafóricas, semáforos, vagas):
-- nenhum dado por veículo trafega pela rede.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local Config = require(IFSulFolder:WaitForChild("Config"))
local RoadGraph = require(IFSulFolder:WaitForChild("RoadGraph"))
local TrafficConfig = require(IFSulFolder:WaitForChild("TrafficConfig"))
local TrafficMath = require(IFSulFolder:WaitForChild("TrafficMath"))
local RoadGraphManager = require(script.Parent:WaitForChild("RoadGraphManager"))

export type SnapEdge = {
	k: string, -- chave da aresta ativa
	f: string, -- nó de origem
	t: string, -- nó de destino
	p: { Vector3 },
	c: number, -- rclass
	ow: number, -- 0 mão dupla, 1 mão única direta, 2 mão única reversa
	lf: number,
	lb: number,
	lw: number, -- largura de faixa (m)
	sp: number, -- limite km/h
	dn: number, -- trafficDensity (0..255)
	ar: boolean, -- via arterial (Av. Copacabana)
	rb: boolean, -- rotatória
}

export type SnapNode = {
	x: number,
	z: number,
	ct: number, -- controlType
	e: { string }, -- arestas incidentes presentes no snapshot
	tn: { [string]: { string } }, -- por aresta de chegada: arestas de saída permitidas
	sg: { [string]: number }?, -- grupo semafórico por aresta (apenas nós semaforizados)
}

export type SnapLight = {
	x: number,
	z: number,
	yaw: number,
	n: string?,
	e: string?,
	cant: boolean,
}

export type SnapCrosswalk = {
	x: number,
	z: number,
	yaw: number,
	w: number,
	n: string?,
	e: string?,
}

export type Snapshot = {
	version: number,
	cx: number,
	cz: number,
	radius: number,
	edges: { SnapEdge },
	nodes: { [string]: SnapNode },
	lights: { SnapLight },
	crosswalks: { SnapCrosswalk },
	slots: { number }, -- x, z, yaw (triplas)
}

local TrafficSnapshot = {}

local CELL_M = 120
local cache: { [string]: Snapshot } = {}
local cacheVersion = -1

local function approachHeading(edge: RoadGraph.TileRoadEdge, atToEnd: boolean): (number, number)
	local pts = edge.points
	local n = #pts
	if n < 2 then
		return 0, 1
	end
	local a, b
	if atToEnd then
		a, b = pts[n - 1], pts[n]
	else
		a, b = pts[2], pts[1]
	end
	local dx, dz = b.X - a.X, b.Z - a.Z
	local l = math.sqrt(dx * dx + dz * dz)
	if l < 1e-4 then
		return 0, 1
	end
	return dx / l, dz / l
end

local function build(cx: number, cz: number, radiusStuds: number): Snapshot
	local center = Vector3.new(cx, 0, cz)
	local hits = RoadGraphManager.FindEdgesInRadius(center, radiusStuds)

	local edges: { SnapEdge } = {}
	local inSet: { [string]: boolean } = {}
	local nodeKeys: { [string]: boolean } = {}

	for _, hit in ipairs(hits) do
		local ae = RoadGraphManager.GetEdge(hit.edgeKey)
		if ae and ae.fromNodeKey ~= ae.toNodeKey and #ae.edge.points >= 2 and not inSet[ae.key] then
			local e = ae.edge
			inSet[ae.key] = true
			nodeKeys[ae.fromNodeKey] = true
			nodeKeys[ae.toNodeKey] = true
			table.insert(edges, {
				k = ae.key,
				f = ae.fromNodeKey,
				t = ae.toNodeKey,
				p = e.points,
				c = e.rclass,
				ow = if e.isOneway then (if e.onewayBackward then 2 else 1) else 0,
				lf = e.lanesForward,
				lb = e.lanesBackward,
				lw = e.laneWidthMeters,
				sp = e.speedLimitKmh,
				dn = e.trafficDensity,
				ar = e.name ~= nil and string.find(e.name, TrafficConfig.ARTERIAL_NAME_PATTERN, 1, true) ~= nil,
				rb = e.isRoundabout,
			})
		end
	end

	local nodes: { [string]: SnapNode } = {}
	for nodeKey in pairs(nodeKeys) do
		local node = RoadGraphManager.GetNode(nodeKey)
		if node then
			local incident: { string } = {}
			for _, ek in ipairs(node.edgeKeys) do
				if inSet[ek] then
					table.insert(incident, ek)
				end
			end

			local turns: { [string]: { string } } = {}
			for _, ek in ipairs(incident) do
				local options = RoadGraphManager.GetAllowedTurns(nodeKey, ek, nil, true, false)
				local list: { string } = {}
				for _, opt in ipairs(options) do
					if inSet[opt.toEdgeKey] then
						table.insert(list, opt.toEdgeKey)
					end
				end
				turns[ek] = list
			end

			local groups: { [string]: number }? = nil
			if node.controlType == RoadGraph.CONTROL_SIGNALIZED and #node.edgeKeys >= 2 then
				local approaches: { TrafficMath.Approach } = {}
				for _, ek in ipairs(node.edgeKeys) do
					local ae = RoadGraphManager.GetEdge(ek)
					if ae and ae.fromNodeKey ~= ae.toNodeKey then
						local atTo = ae.toNodeKey == nodeKey
						local hx, hz = approachHeading(ae.edge, atTo)
						table.insert(approaches, { key = ek, hx = hx, hz = hz })
					end
				end
				groups = TrafficMath.ComputeApproachGroups(approaches)
			end

			nodes[nodeKey] = {
				x = node.x,
				z = node.z,
				ct = node.controlType,
				e = incident,
				tn = turns,
				sg = groups,
			}
		end
	end

	local lights: { SnapLight } = {}
	for _, tl in ipairs(RoadGraphManager.FindTrafficLightsInRadius(center, radiusStuds)) do
		table.insert(lights, {
			x = tl.data.x,
			z = tl.data.z,
			yaw = tl.data.yaw,
			n = tl.nodeKey,
			e = tl.edgeKey,
			cant = tl.data.isCantilever,
		})
	end

	local crosswalks: { SnapCrosswalk } = {}
	for _, cw in ipairs(RoadGraphManager.FindCrosswalksInRadius(center, radiusStuds)) do
		table.insert(crosswalks, {
			x = cw.data.x,
			z = cw.data.z,
			yaw = cw.data.yaw,
			w = cw.data.widthMeters,
			n = cw.nodeKey,
			e = cw.edgeKey,
		})
	end

	local slots: { number } = {}
	for _, ps in ipairs(RoadGraphManager.FindParkedSlotsInRadius(center, radiusStuds)) do
		table.insert(slots, ps.data.x)
		table.insert(slots, ps.data.z)
		table.insert(slots, ps.data.yaw)
	end

	return {
		version = RoadGraphManager.GetVersion(),
		cx = cx,
		cz = cz,
		radius = radiusStuds,
		edges = edges,
		nodes = nodes,
		lights = lights,
		crosswalks = crosswalks,
		slots = slots,
	}
end

-- Retorna snapshot (cacheado por versão do grafo e célula de 120 m) ou nil se o cliente já está atualizado.
function TrafficSnapshot.Get(cx: number, cz: number, knownVersion: number?, knownCx: number?, knownCz: number?): Snapshot?
	local version = RoadGraphManager.GetVersion()
	local radiusStuds = TrafficConfig.SNAPSHOT_RADIUS_M * Config.STUDS_PER_METER

	if knownVersion == version and knownCx and knownCz then
		local dx, dz = cx - knownCx, cz - knownCz
		local refresh = TrafficConfig.SNAPSHOT_REFRESH_DIST_M * Config.STUDS_PER_METER
		if dx * dx + dz * dz < refresh * refresh then
			return nil
		end
	end

	if cacheVersion ~= version then
		table.clear(cache)
		cacheVersion = version
	end

	local cellStuds = CELL_M * Config.STUDS_PER_METER
	local qx = math.floor(cx / cellStuds)
	local qz = math.floor(cz / cellStuds)
	local key = tostring(qx) .. ":" .. tostring(qz)
	local snap = cache[key]
	if not snap then
		snap = build((qx + 0.5) * cellStuds, (qz + 0.5) * cellStuds, radiusStuds)
		cache[key] = snap
	end
	return snap
end

return TrafficSnapshot
