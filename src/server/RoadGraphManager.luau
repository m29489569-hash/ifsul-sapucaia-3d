--!strict
-- Gerenciador server-side do grafo viário ativo para os tiles carregados em memória.
-- Mantém exclusivamente os tiles ativos, costura nós `tile_border` entre tiles/cidades,
-- conflaciona com as 9 ruas-âncora do câmpus e mantém grids espaciais O(1).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local Config = require(IFSulFolder:WaitForChild("Config"))
local CampusData = require(IFSulFolder:WaitForChild("CampusData"))
local RoadGraph = require(IFSulFolder:WaitForChild("RoadGraph"))

local RoadGraphManager = {}

local CELL_SIZE_METERS = 40
local CELL_SIZE_STUDS = CELL_SIZE_METERS * Config.STUDS_PER_METER
local BORDER_STITCH_RADIUS_STUDS = 1.6
local CAMPUS_STITCH_RADIUS_STUDS = 2.8
local CAMPUS_UID = "campus:anchor"

export type ActiveTurnRule = {
	tileUid: string,
	viaNodeKey: string,
	fromEdgeKey: string,
	toEdgeKey: string,
	flags: number,
	isProhibited: boolean,
	fromBackward: boolean,
	toBackward: boolean,
	motorVehicleOnly: boolean,
}

export type ActiveCrosswalk = {
	key: string,
	tileUid: string,
	nodeKey: string?,
	edgeKey: string?,
	data: RoadGraph.TileCrosswalk,
}

export type ActiveParkedSlot = {
	key: string,
	tileUid: string,
	edgeKey: string?,
	data: RoadGraph.TileParkedSlot,
}

export type ActiveTrafficLight = {
	key: string,
	tileUid: string,
	nodeKey: string?,
	edgeKey: string?,
	data: RoadGraph.TileTrafficLight,
}

export type ActiveRoadNode = {
	key: string,
	id: number,
	x: number,
	z: number,
	controlType: number,
	controlTypeName: RoadGraph.ControlTypeName,
	isBorder: boolean,
	isCampusAnchor: boolean,
	edgeKeys: { string },
	tileRefs: { [string]: { number } },
	turnRules: { ActiveTurnRule },
	crosswalks: { ActiveCrosswalk },
	trafficLights: { ActiveTrafficLight },
}

export type ActiveRoadEdge = {
	key: string,
	tileUid: string,
	fromNodeKey: string,
	toNodeKey: string,
	lengthStuds: number,
	edge: RoadGraph.TileRoadEdge,
}

export type IntersectionControlState = {
	nodeKey: string,
	x: number,
	z: number,
	controlType: number,
	controlTypeName: RoadGraph.ControlTypeName,
	isSignalized: boolean,
	isRoundabout: boolean,
	isPriority: boolean,
	isBorder: boolean,
	connectedEdgeCount: number,
	crosswalks: { ActiveCrosswalk },
	trafficLights: { ActiveTrafficLight },
	turnRuleCount: number,
}

export type AllowedTurnOption = {
	toEdgeKey: string,
	toEdge: ActiveRoadEdge,
	toBackward: boolean,
	nextNodeKey: string,
}

export type RoadMetadataAtPos = {
	hit: RoadGraph.SpatialQueryHit,
	speedLimitKmh: number,
	trafficDensity: number,
	trafficWeight: number,
	allowsParking: boolean,
	rclass: number,
	rclassName: RoadGraph.RoadClassName,
	nearestIntersection: IntersectionControlState?,
}

export type GraphStats = {
	activeTiles: number,
	nodes: number,
	edges: number,
	stitchedBorderNodes: number,
	turnRules: number,
	crosswalks: number,
	parkedSlots: number,
	trafficLights: number,
	spatialEdgeCells: number,
}

type RegisteredTileState = {
	tileUid: string,
	cityName: string,
	tileKey: string,
	graph: RoadGraph.TileRoadGraph,
	edgeKeys: { string },
	nodeKeys: { string },
	crosswalkKeys: { string },
	parkedSlotKeys: { string },
	trafficLightKeys: { string },
	turnRuleNodes: { string },
	touchesCampus: boolean,
}

type CampusPolylineDef = {
	id: string,
	name: string,
	widthMeters: number,
	rclass: number,
	speedLimitKmh: number,
	lanesForward: number,
	lanesBackward: number,
	isDriveway: boolean,
	points: { Vector3 },
}

local initialized = false
local registeredTiles: { [string]: RegisteredTileState } = {}
local nodesByKey: { [string]: ActiveRoadNode } = {}
local edgesByKey: { [string]: ActiveRoadEdge } = {}
local crosswalksByKey: { [string]: ActiveCrosswalk } = {}
local parkedSlotsByKey: { [string]: ActiveParkedSlot } = {}
local trafficLightsByKey: { [string]: ActiveTrafficLight } = {}

local edgeGrid = RoadGraph.CreateSpatialGrid(CELL_SIZE_STUDS)
local nodeGrid = RoadGraph.CreateSpatialGrid(CELL_SIZE_STUDS)
local crosswalkGrid = RoadGraph.CreateSpatialGrid(CELL_SIZE_STUDS)
local parkedSlotGrid = RoadGraph.CreateSpatialGrid(CELL_SIZE_STUDS)
local trafficLightGrid = RoadGraph.CreateSpatialGrid(CELL_SIZE_STUDS)

local campusEdgeKeys: { string } = {}
local campusBoundsMinX = 0
local campusBoundsMaxX = 0
local campusBoundsMinZ = 0
local campusBoundsMaxZ = 0
local campusDefs: { CampusPolylineDef } = {}
local graphVersion = 0

local function makeTileUid(cityName: string, tileKey: string): string
	return cityName .. ":" .. tileKey
end

local function hashStr32(s: string): number
	local h = 2166136261
	for i = 1, #s do
		h = bit32.bxor(h, string.byte(s, i))
		h = bit32.band(h * 16777619, 0xFFFFFFFF)
	end
	return h
end

local function countMapKeys<K, V>(tbl: { [K]: V }): number
	local c = 0
	for _ in pairs(tbl) do
		c += 1
	end
	return c
end

local function removeValueFromArray<T>(arr: { T }, val: T)
	local idx = table.find(arr, val)
	if idx then
		local last = #arr
		if idx ~= last then
			arr[idx] = arr[last]
		end
		arr[last] = nil
	end
end

local function getOrCreateNode(
	key: string,
	id: number,
	x: number,
	z: number,
	controlType: number,
	isBorder: boolean,
	isCampusAnchor: boolean
): ActiveRoadNode
	local existing = nodesByKey[key]
	if existing then
		if isCampusAnchor then
			existing.isCampusAnchor = true
		end
		return existing
	end

	local node: ActiveRoadNode = {
		key = key,
		id = id,
		x = x,
		z = z,
		controlType = controlType,
		controlTypeName = RoadGraph.GetControlTypeName(controlType),
		isBorder = isBorder,
		isCampusAnchor = isCampusAnchor,
		edgeKeys = {},
		tileRefs = {},
		turnRules = {},
		crosswalks = {},
		trafficLights = {},
	}
	nodesByKey[key] = node
	RoadGraph.InsertPointToSpatialGrid(nodeGrid, key, x, z)
	return node
end

local function addTileRefToNode(node: ActiveRoadNode, tileUid: string, localIndex: number)
	local refs = node.tileRefs[tileUid]
	if not refs then
		refs = {}
		node.tileRefs[tileUid] = refs
	end
	if not table.find(refs, localIndex) then
		table.insert(refs, localIndex)
	end
end

local function tryReleaseNodeIfOrphan(nodeKey: string)
	local node = nodesByKey[nodeKey]
	if not node then
		return
	end
	if next(node.tileRefs) == nil and #node.edgeKeys == 0 then
		nodesByKey[nodeKey] = nil
		RoadGraph.RemoveFromSpatialGrid(nodeGrid, nodeKey)
	end
end

local function findBorderStitchTarget(rawNode: RoadGraph.TileRoadNode): ActiveRoadNode?
	local borderKey = "border:" .. tostring(rawNode.id)
	local direct = nodesByKey[borderKey]
	if direct then
		local dx = direct.x - rawNode.x
		local dz = direct.z - rawNode.z
		if (dx * dx + dz * dz) <= (BORDER_STITCH_RADIUS_STUDS * BORDER_STITCH_RADIUS_STUDS) then
			return direct
		end
	end

	local nearbyKeys = RoadGraph.QuerySpatialGridRadius(nodeGrid, rawNode.x, rawNode.z, BORDER_STITCH_RADIUS_STUDS)
	local bestNode: ActiveRoadNode? = nil
	local bestDistSq = BORDER_STITCH_RADIUS_STUDS * BORDER_STITCH_RADIUS_STUDS
	for _, k in ipairs(nearbyKeys) do
		local n = nodesByKey[k]
		if n and n.isBorder then
			local dx = n.x - rawNode.x
			local dz = n.z - rawNode.z
			local dSq = dx * dx + dz * dz
			if dSq <= bestDistSq then
				bestDistSq = dSq
				bestNode = n
			end
		end
	end
	return bestNode
end

local function addActiveEdge(
	edgeKey: string,
	tileUid: string,
	fromNode: ActiveRoadNode,
	toNode: ActiveRoadNode,
	rawEdge: RoadGraph.TileRoadEdge
): ActiveRoadEdge
	local lenS = RoadGraph.ComputePolylineLengthStuds(rawEdge.points)
	local active: ActiveRoadEdge = {
		key = edgeKey,
		tileUid = tileUid,
		fromNodeKey = fromNode.key,
		toNodeKey = toNode.key,
		lengthStuds = lenS,
		edge = rawEdge,
	}
	edgesByKey[edgeKey] = active
	table.insert(fromNode.edgeKeys, edgeKey)
	if toNode.key ~= fromNode.key then
		table.insert(toNode.edgeKeys, edgeKey)
	end
	RoadGraph.InsertPolylineToSpatialGrid(edgeGrid, edgeKey, rawEdge.points)
	return active
end

-- ===================== Conflação das 9 ruas-âncora do câmpus =====================

local function buildCampusDefs()
	if #campusDefs > 0 then
		return
	end

	local minX = math.huge
	local maxX = -math.huge
	local minZ = math.huge
	local maxZ = -math.huge

	for _, spec in ipairs(RoadGraph.CampusAnchorStreets) do
		local pts: { Vector3 } = table.create(#spec.pointsMeters)
		for _, ptM in ipairs(spec.pointsMeters) do
			local xs = ptM[1] * Config.STUDS_PER_METER
			local zs = ptM[2] * Config.STUDS_PER_METER
			minX = math.min(minX, xs)
			maxX = math.max(maxX, xs)
			minZ = math.min(minZ, zs)
			maxZ = math.max(maxZ, zs)
			table.insert(pts, Vector3.new(xs, 0, zs))
		end
		table.insert(campusDefs, {
			id = spec.id,
			name = spec.name,
			widthMeters = spec.widthMeters,
			rclass = spec.rclass,
			speedLimitKmh = spec.speedLimitKmh,
			lanesForward = spec.lanesForward,
			lanesBackward = spec.lanesBackward,
			isDriveway = spec.isDriveway,
			points = pts,
		})
	end

	-- Suporte adicional caso CampusData.Streets seja populado no futuro
	local extraStreets = (CampusData :: any).Streets
	if type(extraStreets) == "table" then
		for idx, st in ipairs(extraStreets) do
			if type(st) == "table" and type(st.points) == "table" and #st.points >= 2 then
				local stName = if type(st.name) == "string" then st.name else ("CampusStreet_" .. tostring(idx))
				local alreadyPresent = false
				for _, def in ipairs(campusDefs) do
					if def.name == stName then
						alreadyPresent = true
						break
					end
				end
				if not alreadyPresent then
					local pts: { Vector3 } = {}
					for _, p in ipairs(st.points) do
						local xs = (p[1] or 0) * Config.STUDS_PER_METER
						local zs = (p[2] or 0) * Config.STUDS_PER_METER
						minX = math.min(minX, xs)
						maxX = math.max(maxX, xs)
						minZ = math.min(minZ, zs)
						maxZ = math.max(maxZ, zs)
						table.insert(pts, Vector3.new(xs, 0, zs))
					end
					local wM = if type(st.width) == "number" then st.width else 7.5
					table.insert(campusDefs, {
						id = "campus_extra_" .. tostring(idx),
						name = stName,
						widthMeters = wM,
						rclass = RoadGraph.RCLASS_TERTIARY,
						speedLimitKmh = 40,
						lanesForward = 1,
						lanesBackward = 1,
						isDriveway = false,
						points = pts,
					})
				end
			end
		end
	end

	local pad = 25 * Config.STUDS_PER_METER
	campusBoundsMinX = minX - pad
	campusBoundsMaxX = maxX + pad
	campusBoundsMinZ = minZ - pad
	campusBoundsMaxZ = maxZ + pad
end

local function tileTouchesCampusBounds(graph: RoadGraph.TileRoadGraph): boolean
	if #campusDefs == 0 then
		return false
	end
	local tileMinX = graph.originXStuds - 10
	local tileMinZ = graph.originZStuds - 10
	local tileMaxX = graph.originXStuds + 500 * Config.STUDS_PER_METER + 10
	local tileMaxZ = graph.originZStuds + 500 * Config.STUDS_PER_METER + 10
	return not (
		tileMaxX < campusBoundsMinX
		or tileMinX > campusBoundsMaxX
		or tileMaxZ < campusBoundsMinZ
		or tileMinZ > campusBoundsMaxZ
	)
end

local function segmentIntersection2D(
	a1: Vector3,
	a2: Vector3,
	b1: Vector3,
	b2: Vector3
): (boolean, number, number, Vector3)
	local dax = a2.X - a1.X
	local daz = a2.Z - a1.Z
	local dbx = b2.X - b1.X
	local dbz = b2.Z - b1.Z
	local denom = dax * dbz - daz * dbx
	if math.abs(denom) < 1e-6 then
		return false, 0, 0, Vector3.zero
	end
	local qpx = b1.X - a1.X
	local qpz = b1.Z - a1.Z
	local t = (qpx * dbz - qpz * dbx) / denom
	local u = (qpx * daz - qpz * dax) / denom
	if t >= -0.001 and t <= 1.001 and u >= -0.001 and u <= 1.001 then
		local ct = math.clamp(t, 0, 1)
		local cu = math.clamp(u, 0, 1)
		return true, ct, cu, Vector3.new(a1.X + dax * ct, 0, a1.Z + daz * ct)
	end
	return false, 0, 0, Vector3.zero
end

local function projectPointToSegment(p: Vector3, a: Vector3, b: Vector3): (number, Vector3, number)
	local dx = b.X - a.X
	local dz = b.Z - a.Z
	local lenSq = dx * dx + dz * dz
	if lenSq <= 1e-6 then
		local ex = p.X - a.X
		local ez = p.Z - a.Z
		return 0, a, math.sqrt(ex * ex + ez * ez)
	end
	local t = math.clamp(((p.X - a.X) * dx + (p.Z - a.Z) * dz) / lenSq, 0, 1)
	local cx = a.X + dx * t
	local cz = a.Z + dz * t
	local ex = p.X - cx
	local ez = p.Z - cz
	return t, Vector3.new(cx, 0, cz), math.sqrt(ex * ex + ez * ez)
end

local function clearCampusAnchors()
	local affectedNodes: { [string]: boolean } = {}
	for _, eKey in ipairs(campusEdgeKeys) do
		local ae = edgesByKey[eKey]
		if ae then
			edgesByKey[eKey] = nil
			RoadGraph.RemoveFromSpatialGrid(edgeGrid, eKey)
			local fn = nodesByKey[ae.fromNodeKey]
			if fn then
				removeValueFromArray(fn.edgeKeys, eKey)
				affectedNodes[fn.key] = true
			end
			local tn = nodesByKey[ae.toNodeKey]
			if tn then
				removeValueFromArray(tn.edgeKeys, eKey)
				affectedNodes[tn.key] = true
			end
		end
	end
	table.clear(campusEdgeKeys)

	for nodeKey in pairs(affectedNodes) do
		local n = nodesByKey[nodeKey]
		if n then
			n.tileRefs[CAMPUS_UID] = nil
			if next(n.tileRefs) == nil and #n.edgeKeys == 0 then
				nodesByKey[nodeKey] = nil
				RoadGraph.RemoveFromSpatialGrid(nodeGrid, nodeKey)
			else
				n.isCampusAnchor = false
			end
		end
	end
end

-- Reconstrói as arestas-âncora do câmpus dividindo-as nas interseções internas
-- e nos nós de tiles carregados que tocam as 9 vias-âncora.
local function rebuildCampusAnchors()
	buildCampusDefs()
	clearCampusAnchors()

	-- Coleta nós de tiles carregados próximos à caixa do câmpus para costura topológica
	local tileNodesNearCampus: { ActiveRoadNode } = {}
	for _, n in pairs(nodesByKey) do
		if
			n.x >= campusBoundsMinX
			and n.x <= campusBoundsMaxX
			and n.z >= campusBoundsMinZ
			and n.z <= campusBoundsMaxZ
		then
			table.insert(tileNodesNearCampus, n)
		end
	end

	-- Coleta vértices de âncora e pontos de junção entre as próprias vias-âncora
	local anchorJunctionPts: { Vector3 } = {}
	for _, def in ipairs(campusDefs) do
		table.insert(anchorJunctionPts, def.points[1])
		table.insert(anchorJunctionPts, def.points[#def.points])
	end

	-- Interseções segmento-a-segmento entre vias-âncora distintas
	for i = 1, #campusDefs do
		local d1 = campusDefs[i]
		for j = i + 1, #campusDefs do
			local d2 = campusDefs[j]
			for s1 = 1, #d1.points - 1 do
				for s2 = 1, #d2.points - 1 do
					local hit, _, _, pt = segmentIntersection2D(
						d1.points[s1],
						d1.points[s1 + 1],
						d2.points[s2],
						d2.points[s2 + 1]
					)
					if hit then
						table.insert(anchorJunctionPts, pt)
					end
				end
			end
		end
	end

	-- Função auxiliar para resolver/criar nó âncora (ou reutilizar nó de tile próximo)
	local campusNodeCounter = 0
	local campusLocalNodes: { ActiveRoadNode } = {}

	local function resolveAnchorNode(pt: Vector3): ActiveRoadNode
		-- 1) Reutiliza nó de tile carregado que esteja dentro do raio de costura
		local bestTileNode: ActiveRoadNode? = nil
		local bestTileDistSq = CAMPUS_STITCH_RADIUS_STUDS * CAMPUS_STITCH_RADIUS_STUDS
		for _, tn in ipairs(tileNodesNearCampus) do
			local dx = tn.x - pt.X
			local dz = tn.z - pt.Z
			local dSq = dx * dx + dz * dz
			if dSq <= bestTileDistSq then
				bestTileDistSq = dSq
				bestTileNode = tn
			end
		end
		if bestTileNode then
			bestTileNode.isCampusAnchor = true
			campusNodeCounter += 1
			addTileRefToNode(bestTileNode, CAMPUS_UID, campusNodeCounter)
			return bestTileNode
		end

		-- 2) Reutiliza nó-âncora já criado neste build (~0.6m / 2.2 studs)
		local mergeSq = (2.2 * 2.2)
		for _, cn in ipairs(campusLocalNodes) do
			local dx = cn.x - pt.X
			local dz = cn.z - pt.Z
			if (dx * dx + dz * dz) <= mergeSq then
				return cn
			end
		end

		campusNodeCounter += 1
		local nodeKey = string.format("campus:n_%d_%d", math.round(pt.X * 10), math.round(pt.Z * 10))
		local existing = nodesByKey[nodeKey]
		if existing then
			nodeKey = nodeKey .. "_" .. tostring(campusNodeCounter)
		end
		local node = getOrCreateNode(
			nodeKey,
			hashStr32(nodeKey),
			pt.X,
			pt.Z,
			RoadGraph.CONTROL_PRIORITY,
			false,
			true
		)
		addTileRefToNode(node, CAMPUS_UID, campusNodeCounter)
		table.insert(campusLocalNodes, node)
		return node
	end

	-- Para cada via-âncora, divide sua polilinha nos pontos de interseção internos e nós de tile próximos
	local edgeCounter = 0
	local splitSnapStuds = 1.8 * Config.STUDS_PER_METER -- ~6.4 studs para conectar Av. Copacabana -> João Rodrigues
	for _, def in ipairs(campusDefs) do
		-- Acumula pontos ao longo da polilinha com distância acumulada
		local cumDist: { number } = { 0 }
		for i = 1, #def.points - 1 do
			local a = def.points[i]
			local b = def.points[i + 1]
			local segLen = math.sqrt((b.X - a.X) ^ 2 + (b.Z - a.Z) ^ 2)
			cumDist[i + 1] = cumDist[i] + segLen
		end
		local totalLen = cumDist[#cumDist]
		if totalLen < 0.5 then
			continue
		end

		type SplitSample = { dist: number, pt: Vector3, isJunction: boolean }
		local samples: { SplitSample } = {}
		for i, p in ipairs(def.points) do
			table.insert(samples, {
				dist = cumDist[i],
				pt = p,
				isJunction = (i == 1 or i == #def.points),
			})
		end

		-- Junções com outras vias-âncora
		for _, jp in ipairs(anchorJunctionPts) do
			for i = 1, #def.points - 1 do
				local t, projPt, dist = projectPointToSegment(jp, def.points[i], def.points[i + 1])
				local tol = if def.isDriveway then 1.0 else splitSnapStuds
				if dist <= tol then
					local segLen = cumDist[i + 1] - cumDist[i]
					local dAlong = cumDist[i] + segLen * t
					table.insert(samples, { dist = dAlong, pt = projPt, isJunction = true })
				end
			end
		end

		-- Junções com nós de tiles carregados
		for _, tn in ipairs(tileNodesNearCampus) do
			local tPt = Vector3.new(tn.x, 0, tn.z)
			for i = 1, #def.points - 1 do
				local t, _, dist = projectPointToSegment(tPt, def.points[i], def.points[i + 1])
				if dist <= CAMPUS_STITCH_RADIUS_STUDS then
					local segLen = cumDist[i + 1] - cumDist[i]
					local dAlong = cumDist[i] + segLen * t
					table.insert(samples, { dist = dAlong, pt = tPt, isJunction = true })
				end
			end
		end

		table.sort(samples, function(a: SplitSample, b: SplitSample): boolean
			return a.dist < b.dist
		end)

		-- Deduplica amostras muito próximas (< 1.5 studs), preservando prioridade de junção
		local dedup: { SplitSample } = {}
		for _, s in ipairs(samples) do
			local last = dedup[#dedup]
			if last and math.abs(s.dist - last.dist) < 1.5 then
				if s.isJunction and not last.isJunction then
					dedup[#dedup] = s
				end
			else
				table.insert(dedup, s)
			end
		end
		if #dedup < 2 then
			continue
		end
		dedup[1].isJunction = true
		dedup[#dedup].isJunction = true

		-- Emite uma aresta entre cada par consecutivo de junções (preservando vértices intermediários)
		local segStartIdx = 1
		while segStartIdx < #dedup do
			local segEndIdx = segStartIdx + 1
			while segEndIdx < #dedup and not dedup[segEndIdx].isJunction do
				segEndIdx += 1
			end

			local subPts: { Vector3 } = {}
			for k = segStartIdx, segEndIdx do
				table.insert(subPts, dedup[k].pt)
			end
			if #subPts >= 2 and RoadGraph.ComputePolylineLengthStuds(subPts) >= 0.5 then
				local fromNode = resolveAnchorNode(subPts[1])
				local toNode = resolveAnchorNode(subPts[#subPts])
				if fromNode.key == toNode.key then
					segStartIdx = segEndIdx
					continue
				end
				-- Alinha pontas exatamente às coordenadas do nó resolvido
				subPts[1] = Vector3.new(fromNode.x, 0, fromNode.z)
				subPts[#subPts] = Vector3.new(toNode.x, 0, toNode.z)

				edgeCounter += 1
				local edgeKey = string.format("%s#%d", CAMPUS_UID, edgeCounter)
				local laneCountTotal = math.max(1, def.lanesForward + def.lanesBackward)
				local laneW = def.widthMeters / laneCountTotal
				local rawEdge: RoadGraph.TileRoadEdge = {
					id = hashStr32(edgeKey),
					fromNode = 0,
					toNode = 0,
					points = subPts,
					rclass = def.rclass,
					flags = RoadGraph.EDGE_FLAGS.HAS_SIDEWALK,
					isOneway = false,
					onewayBackward = false,
					allowsParking = not def.isDriveway,
					isBridge = false,
					isRoundabout = false,
					isLink = false,
					isUnpaved = false,
					hasSidewalk = true,
					lanesForward = def.lanesForward,
					lanesBackward = def.lanesBackward,
					laneWidthMeters = laneW,
					speedLimitKmh = def.speedLimitKmh,
					trafficDensity = if def.isDriveway then 25 elseif def.rclass == RoadGraph.RCLASS_SECONDARY then 140 else 90,
					name = def.name,
					isCampusAnchor = true,
				}
				addActiveEdge(edgeKey, CAMPUS_UID, fromNode, toNode, rawEdge)
				table.insert(campusEdgeKeys, edgeKey)
			end

			segStartIdx = segEndIdx
		end
	end
end

-- ===================== Ciclo de vida (Init / Register / Unregister) =====================

function RoadGraphManager.Init()
	if initialized then
		return
	end
	initialized = true
	rebuildCampusAnchors()
end

-- Contador monotônico incrementado a cada alteração topológica (usado para invalidar caches de snapshot).
function RoadGraphManager.GetVersion(): number
	return graphVersion
end

function RoadGraphManager.Reset()
	graphVersion += 1
	table.clear(registeredTiles)
	table.clear(nodesByKey)
	table.clear(edgesByKey)
	table.clear(crosswalksByKey)
	table.clear(parkedSlotsByKey)
	table.clear(trafficLightsByKey)
	table.clear(campusEdgeKeys)
	RoadGraph.ClearSpatialGrid(edgeGrid)
	RoadGraph.ClearSpatialGrid(nodeGrid)
	RoadGraph.ClearSpatialGrid(crosswalkGrid)
	RoadGraph.ClearSpatialGrid(parkedSlotGrid)
	RoadGraph.ClearSpatialGrid(trafficLightGrid)
	initialized = false
	RoadGraphManager.Init()
end

function RoadGraphManager.UnregisterTile(cityName: string, tileKey: string)
	local tileUid = makeTileUid(cityName, tileKey)
	local state = registeredTiles[tileUid]
	if not state then
		return
	end
	registeredTiles[tileUid] = nil
	graphVersion += 1

	for _, eKey in ipairs(state.edgeKeys) do
		local ae = edgesByKey[eKey]
		if ae then
			edgesByKey[eKey] = nil
			RoadGraph.RemoveFromSpatialGrid(edgeGrid, eKey)
			local fn = nodesByKey[ae.fromNodeKey]
			if fn then
				removeValueFromArray(fn.edgeKeys, eKey)
			end
			local tn = nodesByKey[ae.toNodeKey]
			if tn then
				removeValueFromArray(tn.edgeKeys, eKey)
			end
		end
	end

	for _, cwKey in ipairs(state.crosswalkKeys) do
		local cw = crosswalksByKey[cwKey]
		if cw then
			crosswalksByKey[cwKey] = nil
			RoadGraph.RemoveFromSpatialGrid(crosswalkGrid, cwKey)
			if cw.nodeKey then
				local n = nodesByKey[cw.nodeKey]
				if n then
					removeValueFromArray(n.crosswalks, cw)
				end
			end
		end
	end

	for _, psKey in ipairs(state.parkedSlotKeys) do
		if parkedSlotsByKey[psKey] then
			parkedSlotsByKey[psKey] = nil
			RoadGraph.RemoveFromSpatialGrid(parkedSlotGrid, psKey)
		end
	end

	for _, tlKey in ipairs(state.trafficLightKeys) do
		local tl = trafficLightsByKey[tlKey]
		if tl then
			trafficLightsByKey[tlKey] = nil
			RoadGraph.RemoveFromSpatialGrid(trafficLightGrid, tlKey)
			if tl.nodeKey then
				local n = nodesByKey[tl.nodeKey]
				if n then
					removeValueFromArray(n.trafficLights, tl)
				end
			end
		end
	end

	for _, nodeKey in ipairs(state.turnRuleNodes) do
		local n = nodesByKey[nodeKey]
		if n then
			for idx = #n.turnRules, 1, -1 do
				if n.turnRules[idx].tileUid == tileUid then
					table.remove(n.turnRules, idx)
				end
			end
		end
	end

	for _, nodeKey in ipairs(state.nodeKeys) do
		local n = nodesByKey[nodeKey]
		if n then
			n.tileRefs[tileUid] = nil
			tryReleaseNodeIfOrphan(nodeKey)
		end
	end

	if state.touchesCampus then
		rebuildCampusAnchors()
	end
end

function RoadGraphManager.RegisterTile(cityName: string, tileKey: string, graph: RoadGraph.TileRoadGraph)
	RoadGraphManager.Init()

	local tileUid = makeTileUid(cityName, tileKey)
	if registeredTiles[tileUid] then
		RoadGraphManager.UnregisterTile(cityName, tileKey)
	end

	local touchesCampus = tileTouchesCampusBounds(graph)
	local state: RegisteredTileState = {
		tileUid = tileUid,
		cityName = cityName,
		tileKey = tileKey,
		graph = graph,
		edgeKeys = {},
		nodeKeys = {},
		crosswalkKeys = {},
		parkedSlotKeys = {},
		trafficLightKeys = {},
		turnRuleNodes = {},
		touchesCampus = touchesCampus,
	}

	local localToActiveNode: { [number]: ActiveRoadNode } = {}
	local localToActiveEdgeKey: { [number]: string } = {}
	local touchedNodeKeys: { [string]: boolean } = {}

	-- 1) Registra nós e costura automaticamente `tile_border` entre tiles/cidades
	for localIdx, rawNode in ipairs(graph.nodes) do
		local isBorder = rawNode.controlType == RoadGraph.CONTROL_TILE_BORDER
		local activeNode: ActiveRoadNode? = nil

		if isBorder then
			activeNode = findBorderStitchTarget(rawNode)
		end

		if not activeNode then
			local nodeKey: string
			if isBorder then
				nodeKey = "border:" .. tostring(rawNode.id)
				if nodesByKey[nodeKey] then
					nodeKey = string.format("border:%s:%s#%d", tostring(rawNode.id), tileUid, localIdx)
				end
			else
				nodeKey = tileUid .. "#" .. tostring(localIdx)
			end
			activeNode = getOrCreateNode(
				nodeKey,
				rawNode.id,
				rawNode.x,
				rawNode.z,
				rawNode.controlType,
				isBorder,
				false
			)
		end

		local resolved = activeNode :: ActiveRoadNode
		addTileRefToNode(resolved, tileUid, localIdx)
		localToActiveNode[localIdx] = resolved
		if not touchedNodeKeys[resolved.key] then
			touchedNodeKeys[resolved.key] = true
			table.insert(state.nodeKeys, resolved.key)
		end
	end

	-- 2) Registra arestas
	for localEdgeIdx, rawEdge in ipairs(graph.edges) do
		local fromNode = localToActiveNode[rawEdge.fromNode]
		local toNode = localToActiveNode[rawEdge.toNode]
		if not fromNode and #rawEdge.points >= 1 then
			local p0 = rawEdge.points[1]
			local synKey = tileUid .. "#syn_f_" .. tostring(localEdgeIdx)
			fromNode = getOrCreateNode(synKey, rawEdge.id, p0.X, p0.Z, RoadGraph.CONTROL_UNCONTROLLED, false, false)
			addTileRefToNode(fromNode, tileUid, -localEdgeIdx)
			table.insert(state.nodeKeys, synKey)
		end
		if not toNode and #rawEdge.points >= 1 then
			local pN = rawEdge.points[#rawEdge.points]
			local synKey = tileUid .. "#syn_t_" .. tostring(localEdgeIdx)
			toNode = getOrCreateNode(synKey, rawEdge.id, pN.X, pN.Z, RoadGraph.CONTROL_UNCONTROLLED, false, false)
			addTileRefToNode(toNode, tileUid, -100000 - localEdgeIdx)
			table.insert(state.nodeKeys, synKey)
		end

		if fromNode and toNode then
			local edgeKey = tileUid .. "#" .. tostring(localEdgeIdx)
			addActiveEdge(edgeKey, tileUid, fromNode, toNode, rawEdge)
			localToActiveEdgeKey[localEdgeIdx] = edgeKey
			table.insert(state.edgeKeys, edgeKey)
		end
	end

	-- 3) Registra restrições de conversão
	local turnRuleSet: { [string]: boolean } = {}
	for _, tr in ipairs(graph.turnRestrictions) do
		local viaNode = localToActiveNode[tr.viaNode]
		local fromEdgeKey = localToActiveEdgeKey[tr.fromEdge]
		local toEdgeKey = localToActiveEdgeKey[tr.toEdge]
		if viaNode and fromEdgeKey and toEdgeKey then
			table.insert(viaNode.turnRules, {
				tileUid = tileUid,
				viaNodeKey = viaNode.key,
				fromEdgeKey = fromEdgeKey,
				toEdgeKey = toEdgeKey,
				flags = tr.flags,
				isProhibited = tr.isProhibited,
				fromBackward = tr.fromBackward,
				toBackward = tr.toBackward,
				motorVehicleOnly = tr.motorVehicleOnly,
			})
			if not turnRuleSet[viaNode.key] then
				turnRuleSet[viaNode.key] = true
				table.insert(state.turnRuleNodes, viaNode.key)
			end
		end
	end

	-- 4) Faixas de pedestre / linhas de parada
	for idx, cw in ipairs(graph.crosswalks) do
		local cwKey = tileUid .. "#cw_" .. tostring(idx)
		local nNode = if cw.nodeIndex then localToActiveNode[cw.nodeIndex] else nil
		local eKey = if cw.edgeIndex then localToActiveEdgeKey[cw.edgeIndex] else nil
		local activeCw: ActiveCrosswalk = {
			key = cwKey,
			tileUid = tileUid,
			nodeKey = if nNode then nNode.key else nil,
			edgeKey = eKey,
			data = cw,
		}
		crosswalksByKey[cwKey] = activeCw
		table.insert(state.crosswalkKeys, cwKey)
		RoadGraph.InsertPointToSpatialGrid(crosswalkGrid, cwKey, cw.x, cw.z)
		if nNode then
			table.insert(nNode.crosswalks, activeCw)
		end
	end

	-- 5) Vagas de estacionamento explícitas
	for idx, ps in ipairs(graph.parkedSlots) do
		local psKey = tileUid .. "#ps_" .. tostring(idx)
		local eKey = if ps.edgeIndex then localToActiveEdgeKey[ps.edgeIndex] else nil
		local activePs: ActiveParkedSlot = {
			key = psKey,
			tileUid = tileUid,
			edgeKey = eKey,
			data = ps,
		}
		parkedSlotsByKey[psKey] = activePs
		table.insert(state.parkedSlotKeys, psKey)
		RoadGraph.InsertPointToSpatialGrid(parkedSlotGrid, psKey, ps.x, ps.z)
	end

	-- 6) Semáforos explícitos
	for idx, tl in ipairs(graph.trafficLights) do
		local tlKey = tileUid .. "#tl_" .. tostring(idx)
		local nNode = if tl.nodeIndex then localToActiveNode[tl.nodeIndex] else nil
		local eKey = if tl.edgeIndex then localToActiveEdgeKey[tl.edgeIndex] else nil
		local activeTl: ActiveTrafficLight = {
			key = tlKey,
			tileUid = tileUid,
			nodeKey = if nNode then nNode.key else nil,
			edgeKey = eKey,
			data = tl,
		}
		trafficLightsByKey[tlKey] = activeTl
		table.insert(state.trafficLightKeys, tlKey)
		RoadGraph.InsertPointToSpatialGrid(trafficLightGrid, tlKey, tl.x, tl.z)
		if nNode then
			table.insert(nNode.trafficLights, activeTl)
		end
	end

	registeredTiles[tileUid] = state
	graphVersion += 1

	-- 7) Conflaciona com as 9 ruas-âncora do câmpus se o tile intercepta a área do câmpus
	if touchesCampus then
		rebuildCampusAnchors()
	end
end

function RoadGraphManager.IsTileRegistered(cityName: string, tileKey: string): boolean
	return registeredTiles[makeTileUid(cityName, tileKey)] ~= nil
end

function RoadGraphManager.GetTileGraph(cityName: string, tileKey: string): RoadGraph.TileRoadGraph?
	local state = registeredTiles[makeTileUid(cityName, tileKey)]
	return if state then state.graph else nil
end

-- ===================== Consultas Topológicas e Espaciais =====================

function RoadGraphManager.GetNode(nodeKey: string): ActiveRoadNode?
	RoadGraphManager.Init()
	return nodesByKey[nodeKey]
end

function RoadGraphManager.GetEdge(edgeKey: string): ActiveRoadEdge?
	RoadGraphManager.Init()
	return edgesByKey[edgeKey]
end

function RoadGraphManager.GetAdjacentEdges(nodeKey: string): { ActiveRoadEdge }
	RoadGraphManager.Init()
	local node = nodesByKey[nodeKey]
	if not node then
		return {}
	end
	local out: { ActiveRoadEdge } = {}
	for _, eKey in ipairs(node.edgeKeys) do
		local ae = edgesByKey[eKey]
		if ae then
			table.insert(out, ae)
		end
	end
	return out
end

function RoadGraphManager.FindNearestEdgeXZ(
	xStuds: number,
	zStuds: number,
	maxRadiusStuds: number?
): RoadGraph.SpatialQueryHit?
	RoadGraphManager.Init()
	local radius = maxRadiusStuds or (80 * Config.STUDS_PER_METER)
	local candidateKeys = RoadGraph.QuerySpatialGridRadius(edgeGrid, xStuds, zStuds, radius)
	local bestDistSq = radius * radius
	local bestHit: RoadGraph.SpatialQueryHit? = nil

	for _, eKey in ipairs(candidateKeys) do
		local ae = edgesByKey[eKey]
		if ae then
			local cx, cz, dSq, segIdx, segT, frac, dirX, dirZ =
				RoadGraph.ClosestPointOnPolyline(ae.edge.points, xStuds, zStuds)
			if dSq < bestDistSq then
				bestDistSq = dSq
				local distS = math.sqrt(dSq)
				bestHit = {
					edgeKey = eKey,
					tileUid = ae.tileUid,
					edge = ae.edge,
					pointX = cx,
					pointZ = cz,
					distStuds = distS,
					distMeters = distS * Config.METERS_PER_STUD,
					segmentIndex = segIdx,
					t = segT,
					alongFraction = frac,
					dirX = dirX,
					dirZ = dirZ,
					lane = nil,
				}
			end
		end
	end

	return bestHit
end

function RoadGraphManager.FindNearestEdge(pos: Vector3, maxRadiusStuds: number?): RoadGraph.SpatialQueryHit?
	return RoadGraphManager.FindNearestEdgeXZ(pos.X, pos.Z, maxRadiusStuds)
end

function RoadGraphManager.FindNearestLane(
	pos: Vector3,
	maxRadiusStuds: number?,
	preferredDirX: number?,
	preferredDirZ: number?
): RoadGraph.SpatialQueryHit?
	local radius = maxRadiusStuds or (80 * Config.STUDS_PER_METER)
	local hasPref = preferredDirX ~= nil and preferredDirZ ~= nil
	local pLen = if hasPref then math.sqrt((preferredDirX :: number) ^ 2 + (preferredDirZ :: number) ^ 2) else 0

	local candidates: { RoadGraph.SpatialQueryHit }
	if pLen > 1e-4 then
		candidates = RoadGraphManager.FindEdgesInRadius(pos, radius)
	else
		local single = RoadGraphManager.FindNearestEdgeXZ(pos.X, pos.Z, radius)
		candidates = if single then { single } else {}
	end
	if #candidates == 0 then
		return nil
	end

	local pdx = if pLen > 1e-4 then (preferredDirX :: number) / pLen else 0
	local pdz = if pLen > 1e-4 then (preferredDirZ :: number) / pLen else 0

	local bestHit: RoadGraph.SpatialQueryHit = candidates[1]
	local bestLane: RoadGraph.LaneInfo? = nil
	local bestScore = math.huge

	for _, hit in ipairs(candidates) do
		local lanes = RoadGraph.GetAllLanes(hit.edge, hit.pointX, hit.pointZ, hit.dirX, hit.dirZ)
		if #lanes == 0 then
			if hit.distStuds * hit.distStuds < bestScore then
				bestScore = hit.distStuds * hit.distStuds
				bestHit = hit
				bestLane = nil
			end
		else
			for _, lane in ipairs(lanes) do
				local dx = pos.X - lane.centerX
				local dz = pos.Z - lane.centerZ
				local score = dx * dx + dz * dz
				if pLen > 1e-4 then
					local dot = lane.dirX * pdx + lane.dirZ * pdz
					if dot < -0.2 then
						score += 10000
					end
				end
				if score < bestScore then
					bestScore = score
					bestHit = hit
					bestLane = lane
				end
			end
		end
	end

	bestHit.lane = bestLane
	return bestHit
end

function RoadGraphManager.FindEdgesInRadius(pos: Vector3, radiusStuds: number): { RoadGraph.SpatialQueryHit }
	RoadGraphManager.Init()
	local candidateKeys = RoadGraph.QuerySpatialGridRadius(edgeGrid, pos.X, pos.Z, radiusStuds)
	local rSq = radiusStuds * radiusStuds
	local out: { RoadGraph.SpatialQueryHit } = {}

	for _, eKey in ipairs(candidateKeys) do
		local ae = edgesByKey[eKey]
		if ae then
			local cx, cz, dSq, segIdx, segT, frac, dirX, dirZ =
				RoadGraph.ClosestPointOnPolyline(ae.edge.points, pos.X, pos.Z)
			if dSq <= rSq then
				local distS = math.sqrt(dSq)
				table.insert(out, {
					edgeKey = eKey,
					tileUid = ae.tileUid,
					edge = ae.edge,
					pointX = cx,
					pointZ = cz,
					distStuds = distS,
					distMeters = distS * Config.METERS_PER_STUD,
					segmentIndex = segIdx,
					t = segT,
					alongFraction = frac,
					dirX = dirX,
					dirZ = dirZ,
					lane = nil,
				})
			end
		end
	end

	table.sort(out, function(a: RoadGraph.SpatialQueryHit, b: RoadGraph.SpatialQueryHit): boolean
		return a.distStuds < b.distStuds
	end)
	return out
end

function RoadGraphManager.FindNodesInRadius(pos: Vector3, radiusStuds: number): { ActiveRoadNode }
	RoadGraphManager.Init()
	local keys = RoadGraph.QuerySpatialGridRadius(nodeGrid, pos.X, pos.Z, radiusStuds)
	local rSq = radiusStuds * radiusStuds
	local out: { ActiveRoadNode } = {}

	for _, k in ipairs(keys) do
		local n = nodesByKey[k]
		if n then
			local dx = n.x - pos.X
			local dz = n.z - pos.Z
			if dx * dx + dz * dz <= rSq then
				table.insert(out, n)
			end
		end
	end

	table.sort(out, function(a: ActiveRoadNode, b: ActiveRoadNode): boolean
		local da = (a.x - pos.X) ^ 2 + (a.z - pos.Z) ^ 2
		local db = (b.x - pos.X) ^ 2 + (b.z - pos.Z) ^ 2
		return da < db
	end)
	return out
end

function RoadGraphManager.FindCrosswalksInRadius(pos: Vector3, radiusStuds: number): { ActiveCrosswalk }
	RoadGraphManager.Init()
	local keys = RoadGraph.QuerySpatialGridRadius(crosswalkGrid, pos.X, pos.Z, radiusStuds)
	local rSq = radiusStuds * radiusStuds
	local out: { ActiveCrosswalk } = {}
	for _, k in ipairs(keys) do
		local cw = crosswalksByKey[k]
		if cw then
			local dx = cw.data.x - pos.X
			local dz = cw.data.z - pos.Z
			if dx * dx + dz * dz <= rSq then
				table.insert(out, cw)
			end
		end
	end
	return out
end

function RoadGraphManager.FindParkedSlotsInRadius(pos: Vector3, radiusStuds: number): { ActiveParkedSlot }
	RoadGraphManager.Init()
	local keys = RoadGraph.QuerySpatialGridRadius(parkedSlotGrid, pos.X, pos.Z, radiusStuds)
	local rSq = radiusStuds * radiusStuds
	local out: { ActiveParkedSlot } = {}
	for _, k in ipairs(keys) do
		local ps = parkedSlotsByKey[k]
		if ps then
			local dx = ps.data.x - pos.X
			local dz = ps.data.z - pos.Z
			if dx * dx + dz * dz <= rSq then
				table.insert(out, ps)
			end
		end
	end
	return out
end

function RoadGraphManager.FindTrafficLightsInRadius(pos: Vector3, radiusStuds: number): { ActiveTrafficLight }
	RoadGraphManager.Init()
	local keys = RoadGraph.QuerySpatialGridRadius(trafficLightGrid, pos.X, pos.Z, radiusStuds)
	local rSq = radiusStuds * radiusStuds
	local out: { ActiveTrafficLight } = {}
	for _, k in ipairs(keys) do
		local tl = trafficLightsByKey[k]
		if tl then
			local dx = tl.data.x - pos.X
			local dz = tl.data.z - pos.Z
			if dx * dx + dz * dz <= rSq then
				table.insert(out, tl)
			end
		end
	end
	return out
end

function RoadGraphManager.GetSpeedLimitAtPosition(pos: Vector3, maxRadiusStuds: number?): number?
	local hit = RoadGraphManager.FindNearestEdgeXZ(pos.X, pos.Z, maxRadiusStuds)
	if not hit then
		return nil
	end
	if hit.edge.speedLimitKmh > 0 then
		return hit.edge.speedLimitKmh
	end
	return RoadGraph.DEFAULT_SPEED_LIMIT_KMH[hit.edge.rclass] or 40
end

function RoadGraphManager.GetTrafficDensityAtPosition(pos: Vector3, maxRadiusStuds: number?): number?
	local hit = RoadGraphManager.FindNearestEdgeXZ(pos.X, pos.Z, maxRadiusStuds)
	if not hit then
		return nil
	end
	return hit.edge.trafficDensity
end

function RoadGraphManager.GetTrafficWeightAtPosition(pos: Vector3, maxRadiusStuds: number?): number?
	local density = RoadGraphManager.GetTrafficDensityAtPosition(pos, maxRadiusStuds)
	if density == nil then
		return nil
	end
	return math.clamp(density / 255, 0, 1)
end

function RoadGraphManager.GetIntersectionControlState(nodeKey: string): IntersectionControlState?
	RoadGraphManager.Init()
	local node = nodesByKey[nodeKey]
	if not node then
		return nil
	end
	local isSignalized = node.controlType == RoadGraph.CONTROL_SIGNALIZED or #node.trafficLights > 0
	local effType = if isSignalized and node.controlType ~= RoadGraph.CONTROL_TILE_BORDER
		then RoadGraph.CONTROL_SIGNALIZED
		else node.controlType
	return {
		nodeKey = node.key,
		x = node.x,
		z = node.z,
		controlType = effType,
		controlTypeName = RoadGraph.GetControlTypeName(effType),
		isSignalized = isSignalized,
		isRoundabout = node.controlType == RoadGraph.CONTROL_ROUNDABOUT,
		isPriority = node.controlType == RoadGraph.CONTROL_PRIORITY,
		isBorder = node.isBorder,
		connectedEdgeCount = #node.edgeKeys,
		crosswalks = node.crosswalks,
		trafficLights = node.trafficLights,
		turnRuleCount = #node.turnRules,
	}
end

function RoadGraphManager.GetNearestIntersectionControlState(
	pos: Vector3,
	maxRadiusStuds: number?
): IntersectionControlState?
	local radius = maxRadiusStuds or (50 * Config.STUDS_PER_METER)
	local nodes = RoadGraphManager.FindNodesInRadius(pos, radius)
	if #nodes == 0 then
		return nil
	end
	return RoadGraphManager.GetIntersectionControlState(nodes[1].key)
end

function RoadGraphManager.GetRoadMetadataAtPosition(
	pos: Vector3,
	maxRadiusStuds: number?
): RoadMetadataAtPos?
	local hit = RoadGraphManager.FindNearestLane(pos, maxRadiusStuds)
	if not hit then
		return nil
	end
	local e = hit.edge
	local speed = if e.speedLimitKmh > 0
		then e.speedLimitKmh
		else (RoadGraph.DEFAULT_SPEED_LIMIT_KMH[e.rclass] or 40)
	local nearestInt = RoadGraphManager.GetNearestIntersectionControlState(pos, 35 * Config.STUDS_PER_METER)

	return {
		hit = hit,
		speedLimitKmh = speed,
		trafficDensity = e.trafficDensity,
		trafficWeight = math.clamp(e.trafficDensity / 255, 0, 1),
		allowsParking = e.allowsParking,
		rclass = e.rclass,
		rclassName = RoadGraph.GetRoadClassName(e.rclass),
		nearestIntersection = nearestInt,
	}
end

function RoadGraphManager.GetTurnRulesAtNode(nodeKey: string): { ActiveTurnRule }
	RoadGraphManager.Init()
	local node = nodesByKey[nodeKey]
	if not node then
		return {}
	end
	return node.turnRules
end

local function isEdgeTraversalLegal(edge: ActiveRoadEdge, enteringAtFromNode: boolean): boolean
	if not edge.edge.isOneway then
		return true
	end
	if enteringAtFromNode then
		return not edge.edge.onewayBackward
	else
		return edge.edge.onewayBackward
	end
end

function RoadGraphManager.IsTurnAllowed(
	viaNodeKey: string,
	fromEdgeKey: string,
	toEdgeKey: string,
	fromBackward: boolean?,
	toBackward: boolean?,
	isMotorVehicle: boolean?
): boolean
	RoadGraphManager.Init()
	local node = nodesByKey[viaNodeKey]
	local fromEdge = edgesByKey[fromEdgeKey]
	local toEdge = edgesByKey[toEdgeKey]
	if not node or not fromEdge or not toEdge then
		return false
	end

	-- Verifica conectividade física ao nó
	if fromEdge.fromNodeKey ~= viaNodeKey and fromEdge.toNodeKey ~= viaNodeKey then
		return false
	end
	local enteringAtFrom: boolean
	if toEdge.fromNodeKey == viaNodeKey then
		enteringAtFrom = true
	elseif toEdge.toNodeKey == viaNodeKey then
		enteringAtFrom = false
	else
		return false
	end

	-- Verifica sentido único da via de destino
	if not isEdgeTraversalLegal(toEdge, enteringAtFrom) then
		return false
	end

	local effFromBackward: boolean? = fromBackward
	if effFromBackward == nil and fromEdge.fromNodeKey ~= fromEdge.toNodeKey then
		effFromBackward = (fromEdge.fromNodeKey == viaNodeKey)
	end

	local motorOnlyCheck = if isMotorVehicle == nil then true else isMotorVehicle
	local hasMandatoryOnlyRule = false
	local matchedMandatory = false

	for _, rule in ipairs(node.turnRules) do
		if rule.fromEdgeKey == fromEdgeKey then
			local dirMatchFrom = (effFromBackward == nil) or (rule.fromBackward == effFromBackward)
			local dirMatchTo = (toBackward == nil) or (rule.toBackward == toBackward)
			local vehMatch = (not rule.motorVehicleOnly) or motorOnlyCheck
			if dirMatchFrom and vehMatch then
				if not rule.isProhibited then
					hasMandatoryOnlyRule = true
					if rule.toEdgeKey == toEdgeKey and dirMatchTo then
						matchedMandatory = true
					end
				elseif rule.toEdgeKey == toEdgeKey and dirMatchTo then
					return false
				end
			end
		end
	end

	if hasMandatoryOnlyRule and not matchedMandatory then
		return false
	end

	return true
end

function RoadGraphManager.GetAllowedTurns(
	viaNodeKey: string,
	fromEdgeKey: string,
	fromBackward: boolean?,
	isMotorVehicle: boolean?,
	allowUTurn: boolean?
): { AllowedTurnOption }
	RoadGraphManager.Init()
	local node = nodesByKey[viaNodeKey]
	if not node then
		return {}
	end

	local out: { AllowedTurnOption } = {}
	for _, toEdgeKey in ipairs(node.edgeKeys) do
		if not allowUTurn and toEdgeKey == fromEdgeKey then
			continue
		end
		local toEdge = edgesByKey[toEdgeKey]
		if toEdge then
			local enteringAtFrom = (toEdge.fromNodeKey == viaNodeKey)
			local toBwd = not enteringAtFrom
			if RoadGraphManager.IsTurnAllowed(viaNodeKey, fromEdgeKey, toEdgeKey, fromBackward, toBwd, isMotorVehicle) then
				local nextNodeKey = if enteringAtFrom then toEdge.toNodeKey else toEdge.fromNodeKey
				table.insert(out, {
					toEdgeKey = toEdgeKey,
					toEdge = toEdge,
					toBackward = toBwd,
					nextNodeKey = nextNodeKey,
				})
			end
		end
	end
	return out
end

function RoadGraphManager.BuildClientSnapshotAround(
	pos: Vector3,
	radiusStuds: number
): RoadGraph.ClientRoadSnapshot
	RoadGraphManager.Init()
	local hits = RoadGraphManager.FindEdgesInRadius(pos, radiusStuds)
	local clientEdges: { RoadGraph.ClientRoadEdge } = table.create(#hits)
	local nodeSet: { [string]: boolean } = {}
	local clientNodes: { RoadGraph.ClientRoadNode } = {}

	for _, hit in ipairs(hits) do
		local ae = edgesByKey[hit.edgeKey]
		if ae then
			local e = ae.edge
			table.insert(clientEdges, {
				key = ae.key,
				points = e.points,
				rclass = e.rclass,
				isOneway = e.isOneway,
				onewayBackward = e.onewayBackward,
				lanesForward = e.lanesForward,
				lanesBackward = e.lanesBackward,
				laneWidthMeters = e.laneWidthMeters,
				speedLimitKmh = e.speedLimitKmh,
				trafficDensity = e.trafficDensity,
				name = e.name,
			})
			for _, nk in ipairs({ ae.fromNodeKey, ae.toNodeKey }) do
				if not nodeSet[nk] then
					nodeSet[nk] = true
					local n = nodesByKey[nk]
					if n then
						table.insert(clientNodes, {
							key = n.key,
							x = n.x,
							z = n.z,
							controlType = n.controlType,
						})
					end
				end
			end
		end
	end

	return {
		centerX = pos.X,
		centerZ = pos.Z,
		radiusStuds = radiusStuds,
		edges = clientEdges,
		nodes = clientNodes,
	}
end

function RoadGraphManager.GetStats(): GraphStats
	RoadGraphManager.Init()
	local stitchedBorders = 0
	local turnRulesCount = 0
	for _, n in pairs(nodesByKey) do
		if n.isBorder and countMapKeys(n.tileRefs) > 1 then
			stitchedBorders += 1
		end
		turnRulesCount += #n.turnRules
	end

	return {
		activeTiles = countMapKeys(registeredTiles),
		nodes = countMapKeys(nodesByKey),
		edges = countMapKeys(edgesByKey),
		stitchedBorderNodes = stitchedBorders,
		turnRules = turnRulesCount,
		crosswalks = countMapKeys(crosswalksByKey),
		parkedSlots = countMapKeys(parkedSlotsByKey),
		trafficLights = countMapKeys(trafficLightsByKey),
		spatialEdgeCells = countMapKeys(edgeGrid.cells),
	}
end

return RoadGraphManager
