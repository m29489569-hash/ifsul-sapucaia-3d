--!strict
-- Tipos compartilhados, constantes IFC3, conversões métricas, cálculo de faixas (mão direita)
-- e índice espacial leve para o grafo viário de IFSul Sapucaia 3D.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local Config = require(IFSulFolder:WaitForChild("Config"))

local RoadGraph = {}

-- ===================== Constantes IFC3 =====================

RoadGraph.INVALID_INDEX = 0xFFFF

RoadGraph.CONTROL_UNCONTROLLED = 0
RoadGraph.CONTROL_PRIORITY = 1
RoadGraph.CONTROL_SIGNALIZED = 2
RoadGraph.CONTROL_ROUNDABOUT = 3
RoadGraph.CONTROL_TILE_BORDER = 4

export type ControlTypeName =
	"uncontrolled"
	| "priority"
	| "signalized"
	| "roundabout"
	| "tile_border"

RoadGraph.CONTROL_TYPES = {
	[0] = "uncontrolled" :: ControlTypeName,
	[1] = "priority" :: ControlTypeName,
	[2] = "signalized" :: ControlTypeName,
	[3] = "roundabout" :: ControlTypeName,
	[4] = "tile_border" :: ControlTypeName,
}

RoadGraph.CONTROL_TYPE_IDS = {
	uncontrolled = 0,
	priority = 1,
	signalized = 2,
	roundabout = 3,
	tile_border = 4,
}

export type RoadClassName =
	"unknown"
	| "motorway"
	| "trunk"
	| "primary"
	| "secondary"
	| "tertiary"
	| "residential"
	| "living_street"
	| "unclassified"
	| "service"
	| "track"

RoadGraph.RCLASS_UNKNOWN = 0
RoadGraph.RCLASS_MOTORWAY = 1
RoadGraph.RCLASS_TRUNK = 2
RoadGraph.RCLASS_PRIMARY = 3
RoadGraph.RCLASS_SECONDARY = 4
RoadGraph.RCLASS_TERTIARY = 5
RoadGraph.RCLASS_RESIDENTIAL = 6
RoadGraph.RCLASS_LIVING_STREET = 7
RoadGraph.RCLASS_UNCLASSIFIED = 8
RoadGraph.RCLASS_SERVICE = 9
RoadGraph.RCLASS_TRACK = 10

RoadGraph.ROAD_CLASSES = {
	[0] = "unknown" :: RoadClassName,
	[1] = "motorway" :: RoadClassName,
	[2] = "trunk" :: RoadClassName,
	[3] = "primary" :: RoadClassName,
	[4] = "secondary" :: RoadClassName,
	[5] = "tertiary" :: RoadClassName,
	[6] = "residential" :: RoadClassName,
	[7] = "living_street" :: RoadClassName,
	[8] = "unclassified" :: RoadClassName,
	[9] = "service" :: RoadClassName,
	[10] = "track" :: RoadClassName,
}

RoadGraph.ROAD_CLASS_IDS = {
	unknown = 0,
	motorway = 1,
	trunk = 2,
	primary = 3,
	secondary = 4,
	tertiary = 5,
	residential = 6,
	living_street = 7,
	unclassified = 8,
	service = 9,
	track = 10,
}

RoadGraph.DEFAULT_SPEED_LIMIT_KMH = {
	[0] = 40,
	[1] = 100,
	[2] = 80,
	[3] = 60,
	[4] = 50,
	[5] = 40,
	[6] = 30,
	[7] = 20,
	[8] = 40,
	[9] = 20,
	[10] = 20,
}

RoadGraph.EDGE_FLAGS = {
	ONEWAY = 1,
	ONEWAY_BACKWARD = 2,
	ALLOWS_PARKING = 4,
	IS_BRIDGE = 8,
	IS_ROUNDABOUT = 16,
	IS_LINK = 32,
	IS_UNPAVED = 64,
	HAS_SIDEWALK = 128,
}

RoadGraph.TURN_FLAGS = {
	PROHIBITED = 1,
	FROM_BACKWARD = 2,
	TO_BACKWARD = 4,
	MOTOR_VEHICLE_ONLY = 8,
}

RoadGraph.CROSSWALK_FLAGS = {
	HAS_STOP_LINE = 1,
	HAS_ZEBRA = 2,
}

RoadGraph.PARKED_FLAGS = {
	SIDE_LEFT = 1,
	IS_PARALLEL = 2,
}

RoadGraph.TRAFFIC_LIGHT_FLAGS = {
	IS_CANTILEVER = 1,
}

-- ===================== Tipos Luau estritos =====================

export type TileRoadNode = {
	id: number,
	x: number,
	z: number,
	controlType: number,
	edgeIndices: { number },
}

export type TileRoadEdge = {
	id: number,
	fromNode: number,
	toNode: number,
	points: { Vector3 },
	rclass: number,
	flags: number,
	isOneway: boolean,
	onewayBackward: boolean,
	allowsParking: boolean,
	isBridge: boolean,
	isRoundabout: boolean,
	isLink: boolean,
	isUnpaved: boolean,
	hasSidewalk: boolean,
	lanesForward: number,
	lanesBackward: number,
	laneWidthMeters: number,
	speedLimitKmh: number,
	trafficDensity: number,
	name: string?,
	isCampusAnchor: boolean?,
}

export type TileTurnRestriction = {
	viaNode: number,
	fromEdge: number,
	toEdge: number,
	flags: number,
	isProhibited: boolean,
	fromBackward: boolean,
	toBackward: boolean,
	motorVehicleOnly: boolean,
}

export type TileCrosswalk = {
	x: number,
	z: number,
	yaw: number,
	widthMeters: number,
	nodeIndex: number?,
	edgeIndex: number?,
	flags: number,
	hasStopLine: boolean,
	hasZebra: boolean,
}

export type TileParkedSlot = {
	x: number,
	z: number,
	yaw: number,
	edgeIndex: number?,
	flags: number,
	sideLeft: boolean,
	isParallel: boolean,
}

export type TileTrafficLight = {
	x: number,
	z: number,
	yaw: number,
	nodeIndex: number?,
	edgeIndex: number?,
	flags: number,
	isCantilever: boolean,
}

export type TileRoadGraph = {
	tx: number,
	tz: number,
	originXStuds: number,
	originZStuds: number,
	nodes: { TileRoadNode },
	edges: { TileRoadEdge },
	turnRestrictions: { TileTurnRestriction },
	crosswalks: { TileCrosswalk },
	parkedSlots: { TileParkedSlot },
	trafficLights: { TileTrafficLight },
}

-- Aliases semânticos públicos
export type RoadNode = TileRoadNode
export type RoadEdge = TileRoadEdge
export type TurnRule = TileTurnRestriction
export type StopLine = TileCrosswalk

export type LaneInfo = {
	laneIndex: number,
	direction: number, -- +1 = fromNode->toNode, -1 = toNode->fromNode
	lateralOffsetStuds: number,
	lateralOffsetMeters: number,
	widthMeters: number,
	widthStuds: number,
	speedLimitKmh: number,
	centerX: number,
	centerZ: number,
	dirX: number,
	dirZ: number,
}

export type SpatialQueryHit = {
	edgeKey: string,
	tileUid: string,
	edge: RoadEdge,
	pointX: number,
	pointZ: number,
	distStuds: number,
	distMeters: number,
	segmentIndex: number,
	t: number,
	alongFraction: number,
	dirX: number,
	dirZ: number,
	lane: LaneInfo?,
}

export type CampusAnchorStreetSpec = {
	id: string,
	name: string,
	widthMeters: number,
	rclass: number,
	speedLimitKmh: number,
	lanesForward: number,
	lanesBackward: number,
	isDriveway: boolean,
	pointsMeters: { { number } },
}

-- Estruturas compactas client-safe (baixo custo de rede)
export type ClientRoadEdge = {
	key: string,
	points: { Vector3 },
	rclass: number,
	isOneway: boolean,
	onewayBackward: boolean,
	lanesForward: number,
	lanesBackward: number,
	laneWidthMeters: number,
	speedLimitKmh: number,
	trafficDensity: number,
	name: string?,
}

export type ClientRoadNode = {
	key: string,
	x: number,
	z: number,
	controlType: number,
}

export type ClientRoadSnapshot = {
	centerX: number,
	centerZ: number,
	radiusStuds: number,
	edges: { ClientRoadEdge },
	nodes: { ClientRoadNode },
}

export type SpatialGrid = {
	cellSizeStuds: number,
	cells: { [number]: { string } },
	itemCells: { [string]: { number } },
}

-- ===================== Ruas-âncora do Câmpus (data/campus.json) =====================

RoadGraph.CampusAnchorStreets = {
	{
		id = "anchor_av_copacabana",
		name = "Avenida Copacabana",
		widthMeters = 7.5,
		rclass = RoadGraph.RCLASS_SECONDARY,
		speedLimitKmh = 50,
		lanesForward = 1,
		lanesBackward = 1,
		isDriveway = false,
		pointsMeters = { { -139.8, -320.0 }, { -115.0, -165.0 }, { -86.5, 13.0 }, { -58.2, 190.0 } },
	},
	{
		id = "anchor_av_copacabana_leste",
		name = "Avenida Copacabana (Pista Leste)",
		widthMeters = 7.5,
		rclass = RoadGraph.RCLASS_SECONDARY,
		speedLimitKmh = 50,
		lanesForward = 1,
		lanesBackward = 1,
		isDriveway = false,
		pointsMeters = { { -127.3, -320.0 }, { -102.5, -165.0 }, { -74.0, 13.0 }, { -45.7, 190.0 } },
	},
	{
		id = "anchor_cristovao_colombo",
		name = "Rua Cristóvão Colombo",
		widthMeters = 8.0,
		rclass = RoadGraph.RCLASS_TERTIARY,
		speedLimitKmh = 40,
		lanesForward = 1,
		lanesBackward = 1,
		isDriveway = false,
		pointsMeters = { { -112.6, -150.0 }, { -100.1, -150.0 }, { 48.3, -172.9 }, { 160.0, -190.5 } },
	},
	{
		id = "anchor_palestina",
		name = "Rua Palestina",
		widthMeters = 8.0,
		rclass = RoadGraph.RCLASS_TERTIARY,
		speedLimitKmh = 40,
		lanesForward = 1,
		lanesBackward = 1,
		isDriveway = false,
		pointsMeters = { { 26.1, -341.8 }, { 38.9, -250.6 }, { 48.3, -172.9 }, { 85.9, 69.8 }, { 87.4, 79.8 } },
	},
	{
		id = "anchor_joao_rodrigues",
		name = "Rua João Rodrigues",
		widthMeters = 9.0,
		rclass = RoadGraph.RCLASS_SECONDARY,
		speedLimitKmh = 50,
		lanesForward = 1,
		lanesBackward = 1,
		isDriveway = false,
		pointsMeters = {
			{ -151.3, 257.7 },
			{ -97.6, 226.0 },
			{ -59.0, 185.0 },
			{ -46.5, 185.0 },
			{ 25.5, 129.9 },
			{ 87.4, 79.8 },
			{ 113.6, 67.2 },
			{ 229.6, 18.1 },
		},
	},
	{
		id = "anchor_acacio_vitorino_machado",
		name = "Rua Acácio Vitorino Machado",
		widthMeters = 7.5,
		rclass = RoadGraph.RCLASS_RESIDENTIAL,
		speedLimitKmh = 30,
		lanesForward = 1,
		lanesBackward = 1,
		isDriveway = false,
		pointsMeters = { { -185.0, 32.5 }, { -86.0, 16.5 } },
	},
	{
		id = "anchor_waldemar_boa_vista",
		name = "Rua Waldemar Boa Vista",
		widthMeters = 7.5,
		rclass = RoadGraph.RCLASS_RESIDENTIAL,
		speedLimitKmh = 30,
		lanesForward = 1,
		lanesBackward = 1,
		isDriveway = false,
		pointsMeters = { { -185.0, -14.0 }, { -93.1, -28.0 } },
	},
	{
		id = "anchor_jeronimo_pires",
		name = "Rua Jerônimo Pires de Almeida",
		widthMeters = 7.5,
		rclass = RoadGraph.RCLASS_RESIDENTIAL,
		speedLimitKmh = 30,
		lanesForward = 1,
		lanesBackward = 1,
		isDriveway = false,
		pointsMeters = { { -185.0, -65.5 }, { -101.4, -80.0 } },
	},
	{
		id = "anchor_tercilio_joao_alves",
		name = "Rua Tercílio João Alves",
		widthMeters = 7.5,
		rclass = RoadGraph.RCLASS_RESIDENTIAL,
		speedLimitKmh = 30,
		lanesForward = 1,
		lanesBackward = 1,
		isDriveway = false,
		pointsMeters = { { -185.0, -118.0 }, { -109.7, -132.0 } },
	},
	{
		id = "campus_driveway_entrada",
		name = "Acesso Principal IFSul",
		widthMeters = 6.8,
		rclass = RoadGraph.RCLASS_SERVICE,
		speedLimitKmh = 20,
		lanesForward = 1,
		lanesBackward = 1,
		isDriveway = true,
		pointsMeters = { { -86.0, 16.5 }, { -73.4, 16.8 }, { -58.3, 18.2 }, { -36.5, 15.1 } },
	},
	{
		id = "campus_driveway_rotatoria",
		name = "Alameda Interna IFSul",
		widthMeters = 5.5,
		rclass = RoadGraph.RCLASS_SERVICE,
		speedLimitKmh = 20,
		lanesForward = 1,
		lanesBackward = 1,
		isDriveway = true,
		pointsMeters = { { -58.3, 18.2 }, { -50.1, 74.3 }, { -27.5, 70.3 }, { -28.6, 63.9 }, { -36.5, 15.1 } },
	},
	{
		id = "campus_driveway_leste",
		name = "Acesso Estacionamento IFSul",
		widthMeters = 5.5,
		rclass = RoadGraph.RCLASS_SERVICE,
		speedLimitKmh = 20,
		lanesForward = 1,
		lanesBackward = 1,
		isDriveway = true,
		pointsMeters = { { -28.6, 63.9 }, { 8.8, 58.4 } },
	},
} :: { CampusAnchorStreetSpec }

-- ===================== Conversões métricas & nomes =====================

function RoadGraph.MetersToStuds(meters: number): number
	return meters * Config.STUDS_PER_METER
end

function RoadGraph.StudsToMeters(studs: number): number
	return studs * Config.METERS_PER_STUD
end

function RoadGraph.MetersXZToStuds(xMeters: number, zMeters: number): (number, number)
	return xMeters * Config.STUDS_PER_METER, zMeters * Config.STUDS_PER_METER
end

function RoadGraph.StudsXZToMeters(xStuds: number, zStuds: number): (number, number)
	return xStuds * Config.METERS_PER_STUD, zStuds * Config.METERS_PER_STUD
end

function RoadGraph.Vector3ToMetersXZ(pos: Vector3): (number, number)
	return pos.X * Config.METERS_PER_STUD, pos.Z * Config.METERS_PER_STUD
end

function RoadGraph.MetersXZToVector3(xMeters: number, zMeters: number, yStuds: number?): Vector3
	return Vector3.new(xMeters * Config.STUDS_PER_METER, yStuds or 0, zMeters * Config.STUDS_PER_METER)
end

function RoadGraph.TileCoordsFromStuds(xStuds: number, zStuds: number, tileSizeMeters: number?): (number, number)
	local sizeM = tileSizeMeters or 500
	local xM = xStuds * Config.METERS_PER_STUD
	local zM = zStuds * Config.METERS_PER_STUD
	return math.floor(xM / sizeM), math.floor(zM / sizeM)
end

function RoadGraph.GetControlTypeName(controlTypeId: number): ControlTypeName
	return RoadGraph.CONTROL_TYPES[controlTypeId] or "uncontrolled"
end

function RoadGraph.GetRoadClassName(rclassId: number): RoadClassName
	return RoadGraph.ROAD_CLASSES[rclassId] or "unknown"
end

-- ===================== Geometria & Faixas (Mão Direita — Brasil) =====================

-- Sistema mão-direita (+Y cima, +X Leste, +Z Sul):
-- olhando para (dirX, 0, dirZ), a direita é fwd x up = (-dirZ, 0, dirX).
function RoadGraph.GetRightNormal(dirX: number, dirZ: number): (number, number)
	return -dirZ, dirX
end

function RoadGraph.GetDirectionFromYaw(yaw: number): (number, number)
	return math.sin(yaw), math.cos(yaw)
end

function RoadGraph.GetYawFromDirection(dirX: number, dirZ: number): number
	return math.atan2(dirX, dirZ)
end

-- Retorna o deslocamento lateral assinalado ao longo de right = (-dirZ, dirX) em metros.
-- direction = +1 (fromNode -> toNode) ou -1 (toNode -> fromNode).
-- laneIndex = 1 (faixa mais interna/junto ao eixo central) .. total de faixas daquela direção.
function RoadGraph.GetLaneOffsetMeters(edge: RoadEdge, direction: number, laneIndex: number): number
	local laneW = if edge.laneWidthMeters > 0 then edge.laneWidthMeters else 3.25
	local fwdCount = math.max(0, edge.lanesForward)
	local bwdCount = math.max(0, edge.lanesBackward)

	if edge.isOneway then
		if edge.onewayBackward then
			local count = math.max(1, bwdCount)
			local idx = math.clamp(laneIndex, 1, count)
			-- Sentido único reverso: faixas centralizadas em torno do eixo (0)
			return (count * 0.5 - (idx - 0.5)) * laneW
		else
			local count = math.max(1, fwdCount)
			local idx = math.clamp(laneIndex, 1, count)
			-- Sentido único direto: lane 1 à esquerda (-), lane N à direita (+)
			return (-count * 0.5 + (idx - 0.5)) * laneW
		end
	end

	-- Mão dupla (padrão brasileiro: fluxo direito no lado +right, reverso no lado -right)
	if fwdCount == 0 and bwdCount == 0 then
		fwdCount = 1
		bwdCount = 1
	end
	local total = fwdCount + bwdCount
	local dividerM = (-total * 0.5 + bwdCount) * laneW

	if direction >= 0 then
		local count = math.max(1, fwdCount)
		local idx = math.clamp(laneIndex, 1, count)
		return dividerM + (idx - 0.5) * laneW
	else
		local count = math.max(1, bwdCount)
		local idx = math.clamp(laneIndex, 1, count)
		return dividerM - (idx - 0.5) * laneW
	end
end

function RoadGraph.GetLaneOffsetStuds(edge: RoadEdge, direction: number, laneIndex: number): number
	return RoadGraph.GetLaneOffsetMeters(edge, direction, laneIndex) * Config.STUDS_PER_METER
end

function RoadGraph.BuildLaneInfo(
	edge: RoadEdge,
	direction: number,
	laneIndex: number,
	centerX: number,
	centerZ: number,
	dirX: number,
	dirZ: number
): LaneInfo
	local offsetM = RoadGraph.GetLaneOffsetMeters(edge, direction, laneIndex)
	local offsetS = offsetM * Config.STUDS_PER_METER
	local rightX = -dirZ
	local rightZ = dirX
	local laneW = if edge.laneWidthMeters > 0 then edge.laneWidthMeters else 3.25
	local travelSign = if direction >= 0 then 1 else -1

	return {
		laneIndex = laneIndex,
		direction = travelSign,
		lateralOffsetStuds = offsetS,
		lateralOffsetMeters = offsetM,
		widthMeters = laneW,
		widthStuds = laneW * Config.STUDS_PER_METER,
		speedLimitKmh = if edge.speedLimitKmh > 0
			then edge.speedLimitKmh
			else (RoadGraph.DEFAULT_SPEED_LIMIT_KMH[edge.rclass] or 40),
		centerX = centerX + rightX * offsetS,
		centerZ = centerZ + rightZ * offsetS,
		dirX = dirX * travelSign,
		dirZ = dirZ * travelSign,
	}
end

function RoadGraph.GetAllLanes(
	edge: RoadEdge,
	centerX: number,
	centerZ: number,
	dirX: number,
	dirZ: number
): { LaneInfo }
	local lanes: { LaneInfo } = {}

	if edge.isOneway then
		if edge.onewayBackward then
			local count = math.max(1, edge.lanesBackward)
			for i = 1, count do
				table.insert(lanes, RoadGraph.BuildLaneInfo(edge, -1, i, centerX, centerZ, dirX, dirZ))
			end
		else
			local count = math.max(1, edge.lanesForward)
			for i = 1, count do
				table.insert(lanes, RoadGraph.BuildLaneInfo(edge, 1, i, centerX, centerZ, dirX, dirZ))
			end
		end
		return lanes
	end

	local fwdCount = math.max(1, edge.lanesForward)
	local bwdCount = math.max(1, edge.lanesBackward)
	for i = 1, fwdCount do
		table.insert(lanes, RoadGraph.BuildLaneInfo(edge, 1, i, centerX, centerZ, dirX, dirZ))
	end
	for i = 1, bwdCount do
		table.insert(lanes, RoadGraph.BuildLaneInfo(edge, -1, i, centerX, centerZ, dirX, dirZ))
	end
	return lanes
end

function RoadGraph.ComputePolylineLengthStuds(points: { Vector3 }): number
	local total = 0
	for i = 1, #points - 1 do
		local a = points[i]
		local b = points[i + 1]
		local dx = b.X - a.X
		local dz = b.Z - a.Z
		total += math.sqrt(dx * dx + dz * dz)
	end
	return total
end

-- Retorna: closestX, closestZ, distSq, segIndex, segT, alongFraction, dirX, dirZ
function RoadGraph.ClosestPointOnPolyline(
	points: { Vector3 },
	px: number,
	pz: number
): (number, number, number, number, number, number, number, number)
	local n = #points
	if n == 0 then
		return 0, 0, math.huge, 0, 0, 0, 0, 1
	elseif n == 1 then
		local p = points[1]
		local dx = px - p.X
		local dz = pz - p.Z
		return p.X, p.Z, dx * dx + dz * dz, 1, 0, 0, 0, 1
	end

	local bestX = points[1].X
	local bestZ = points[1].Z
	local bestDistSq = math.huge
	local bestSeg = 1
	local bestT = 0
	local bestDirX = 0
	local bestDirZ = 1
	local bestAccumLen = 0
	local totalLen = 0

	for i = 1, n - 1 do
		local a = points[i]
		local b = points[i + 1]
		local sx = b.X - a.X
		local sz = b.Z - a.Z
		local segLenSq = sx * sx + sz * sz
		local segLen = math.sqrt(segLenSq)

		local t = 0
		if segLenSq > 1e-6 then
			t = math.clamp(((px - a.X) * sx + (pz - a.Z) * sz) / segLenSq, 0, 1)
		end

		local cx = a.X + sx * t
		local cz = a.Z + sz * t
		local dx = px - cx
		local dz = pz - cz
		local dSq = dx * dx + dz * dz

		if dSq < bestDistSq then
			bestDistSq = dSq
			bestX = cx
			bestZ = cz
			bestSeg = i
			bestT = t
			bestAccumLen = totalLen + segLen * t
			if segLen > 1e-4 then
				bestDirX = sx / segLen
				bestDirZ = sz / segLen
			end
		end

		totalLen += segLen
	end

	local frac = if totalLen > 1e-4 then math.clamp(bestAccumLen / totalLen, 0, 1) else 0
	return bestX, bestZ, bestDistSq, bestSeg, bestT, frac, bestDirX, bestDirZ
end

function RoadGraph.SamplePolylineAtDistance(
	points: { Vector3 },
	distStuds: number,
	reverse: boolean?
): (number, number, number, number)
	local n = #points
	if n == 0 then
		return 0, 0, 0, 1
	elseif n == 1 then
		return points[1].X, points[1].Z, 0, 1
	end

	local target = math.max(0, distStuds)
	local accum = 0

	if reverse then
		for i = n, 2, -1 do
			local a = points[i]
			local b = points[i - 1]
			local dx = b.X - a.X
			local dz = b.Z - a.Z
			local len = math.sqrt(dx * dx + dz * dz)
			if len > 1e-4 then
				if accum + len >= target then
					local t = (target - accum) / len
					return a.X + dx * t, a.Z + dz * t, dx / len, dz / len
				end
				accum += len
			end
		end
		local pLast = points[1]
		local pPrev = points[2]
		local dx = pLast.X - pPrev.X
		local dz = pLast.Z - pPrev.Z
		local len = math.sqrt(dx * dx + dz * dz)
		if len > 1e-4 then
			return pLast.X, pLast.Z, dx / len, dz / len
		end
		return pLast.X, pLast.Z, 0, 1
	end

	for i = 1, n - 1 do
		local a = points[i]
		local b = points[i + 1]
		local dx = b.X - a.X
		local dz = b.Z - a.Z
		local len = math.sqrt(dx * dx + dz * dz)
		if len > 1e-4 then
			if accum + len >= target then
				local t = (target - accum) / len
				return a.X + dx * t, a.Z + dz * t, dx / len, dz / len
			end
			accum += len
		end
	end

	local pLast = points[n]
	local pPrev = points[n - 1]
	local dx = pLast.X - pPrev.X
	local dz = pLast.Z - pPrev.Z
	local len = math.sqrt(dx * dx + dz * dz)
	if len > 1e-4 then
		return pLast.X, pLast.Z, dx / len, dz / len
	end
	return pLast.X, pLast.Z, 0, 1
end

-- ===================== Grid espacial 2D (O(1) por célula) =====================

local function packCellKey(cx: number, cz: number): number
	-- Suporta coordenadas de célula em [-1048576..1048575] sem perda de precisão em 53 bits
	return (cx + 1048576) * 2097152 + (cz + 1048576)
end

function RoadGraph.CreateSpatialGrid(cellSizeStuds: number?): SpatialGrid
	return {
		cellSizeStuds = cellSizeStuds or (40 * Config.STUDS_PER_METER),
		cells = {},
		itemCells = {},
	}
end

function RoadGraph.ClearSpatialGrid(grid: SpatialGrid)
	table.clear(grid.cells)
	table.clear(grid.itemCells)
end

function RoadGraph.RemoveFromSpatialGrid(grid: SpatialGrid, itemKey: string)
	local keys = grid.itemCells[itemKey]
	if not keys then
		return
	end
	grid.itemCells[itemKey] = nil
	for _, ck in ipairs(keys) do
		local list = grid.cells[ck]
		if list then
			local idx = table.find(list, itemKey)
			if idx then
				local last = #list
				if idx ~= last then
					list[idx] = list[last]
				end
				list[last] = nil
				if last == 1 then
					grid.cells[ck] = nil
				end
			end
		end
	end
end

function RoadGraph.InsertPointToSpatialGrid(grid: SpatialGrid, itemKey: string, xStuds: number, zStuds: number)
	RoadGraph.RemoveFromSpatialGrid(grid, itemKey)
	local inv = 1 / grid.cellSizeStuds
	local cx = math.floor(xStuds * inv)
	local cz = math.floor(zStuds * inv)
	local ck = packCellKey(cx, cz)
	local list = grid.cells[ck]
	if not list then
		list = {}
		grid.cells[ck] = list
	end
	table.insert(list, itemKey)
	grid.itemCells[itemKey] = { ck }
end

-- Rasteriza cada segmento da polilinha nas células atravessadas (supercover DDA leve).
function RoadGraph.InsertPolylineToSpatialGrid(grid: SpatialGrid, itemKey: string, points: { Vector3 })
	RoadGraph.RemoveFromSpatialGrid(grid, itemKey)
	if #points == 0 then
		return
	end

	local inv = 1 / grid.cellSizeStuds
	local seen: { [number]: boolean } = {}
	local assigned: { number } = {}

	local function addCell(cx: number, cz: number)
		local ck = packCellKey(cx, cz)
		if not seen[ck] then
			seen[ck] = true
			table.insert(assigned, ck)
			local list = grid.cells[ck]
			if not list then
				list = {}
				grid.cells[ck] = list
			end
			table.insert(list, itemKey)
		end
	end

	if #points == 1 then
		addCell(math.floor(points[1].X * inv), math.floor(points[1].Z * inv))
		grid.itemCells[itemKey] = assigned
		return
	end

	for i = 1, #points - 1 do
		local a = points[i]
		local b = points[i + 1]
		local dx = b.X - a.X
		local dz = b.Z - a.Z
		local segLen = math.sqrt(dx * dx + dz * dz)
		local steps = math.max(1, math.ceil(segLen * inv * 2.5))
		for s = 0, steps do
			local t = s / steps
			local px = a.X + dx * t
			local pz = a.Z + dz * t
			addCell(math.floor(px * inv), math.floor(pz * inv))
		end
	end

	grid.itemCells[itemKey] = assigned
end

function RoadGraph.QuerySpatialGridRadius(
	grid: SpatialGrid,
	xStuds: number,
	zStuds: number,
	radiusStuds: number
): { string }
	local inv = 1 / grid.cellSizeStuds
	local cx0 = math.floor((xStuds - radiusStuds) * inv)
	local cx1 = math.floor((xStuds + radiusStuds) * inv)
	local cz0 = math.floor((zStuds - radiusStuds) * inv)
	local cz1 = math.floor((zStuds + radiusStuds) * inv)

	local seen: { [string]: boolean } = {}
	local out: { string } = {}
	for cx = cx0, cx1 do
		for cz = cz0, cz1 do
			local list = grid.cells[packCellKey(cx, cz)]
			if list then
				for _, key in ipairs(list) do
					if not seen[key] then
						seen[key] = true
						table.insert(out, key)
					end
				end
			end
		end
	end
	return out
end

-- ===================== Consultas locais Client-Safe =====================

export type ClientRoadQuery = {
	snapshot: ClientRoadSnapshot,
	grid: SpatialGrid,
	edgesByKey: { [string]: ClientRoadEdge },
	nodesByKey: { [string]: ClientRoadNode },
	FindNearestEdge: (self: ClientRoadQuery, pos: Vector3, maxRadiusStuds: number?) -> SpatialQueryHit?,
	FindNodesInRadius: (self: ClientRoadQuery, pos: Vector3, radiusStuds: number) -> { ClientRoadNode },
}

function RoadGraph.CreateClientQuery(snapshot: ClientRoadSnapshot, cellSizeStuds: number?): ClientRoadQuery
	local grid = RoadGraph.CreateSpatialGrid(cellSizeStuds)
	local edgesByKey: { [string]: ClientRoadEdge } = {}
	local nodesByKey: { [string]: ClientRoadNode } = {}

	for _, e in ipairs(snapshot.edges) do
		edgesByKey[e.key] = e
		RoadGraph.InsertPolylineToSpatialGrid(grid, e.key, e.points)
	end
	for _, n in ipairs(snapshot.nodes) do
		nodesByKey[n.key] = n
	end

	local query = {
		snapshot = snapshot,
		grid = grid,
		edgesByKey = edgesByKey,
		nodesByKey = nodesByKey,
	} :: ClientRoadQuery

	function query:FindNearestEdge(pos: Vector3, maxRadiusStuds: number?): SpatialQueryHit?
		local radius = maxRadiusStuds or (60 * Config.STUDS_PER_METER)
		local keys = RoadGraph.QuerySpatialGridRadius(self.grid, pos.X, pos.Z, radius)
		local bestDistSq = radius * radius
		local bestHit: SpatialQueryHit? = nil

		for _, key in ipairs(keys) do
			local ce = self.edgesByKey[key]
			if ce then
				local cx, cz, dSq, segIdx, segT, frac, dirX, dirZ =
					RoadGraph.ClosestPointOnPolyline(ce.points, pos.X, pos.Z)
				if dSq < bestDistSq then
					bestDistSq = dSq
					local distS = math.sqrt(dSq)
					local syntheticEdge: RoadEdge = {
						id = 0,
						fromNode = 0,
						toNode = 0,
						points = ce.points,
						rclass = ce.rclass,
						flags = 0,
						isOneway = ce.isOneway,
						onewayBackward = ce.onewayBackward,
						allowsParking = false,
						isBridge = false,
						isRoundabout = false,
						isLink = false,
						isUnpaved = false,
						hasSidewalk = false,
						lanesForward = ce.lanesForward,
						lanesBackward = ce.lanesBackward,
						laneWidthMeters = ce.laneWidthMeters,
						speedLimitKmh = ce.speedLimitKmh,
						trafficDensity = ce.trafficDensity,
						name = ce.name,
						isCampusAnchor = nil,
					}
					bestHit = {
						edgeKey = key,
						tileUid = "client",
						edge = syntheticEdge,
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

	function query:FindNodesInRadius(pos: Vector3, radiusStuds: number): { ClientRoadNode }
		local rSq = radiusStuds * radiusStuds
		local out: { ClientRoadNode } = {}
		for _, n in pairs(self.nodesByKey) do
			local dx = n.x - pos.X
			local dz = n.z - pos.Z
			if dx * dx + dz * dz <= rSq then
				table.insert(out, n)
			end
		end
		return out
	end

	return query
end

return RoadGraph
