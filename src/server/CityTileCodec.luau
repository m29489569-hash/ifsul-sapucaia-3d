--!strict
-- Decodificador dos formatos binários IFC2 (legado) e IFC3 (SoA + grafo viário + metadados explícitos, Zstd + Base64)
-- por tile de 500m. Inclui catálogo de modelos prontos do Roblox, pool de reutilização e orçamento por frame.

local CollectionService = game:GetService("CollectionService")
local EncodingService = game:GetService("EncodingService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local CityStyle = require(IFSulFolder:WaitForChild("CityStyle"))
local CollisionGroups = require(script.Parent:WaitForChild("CollisionGroups"))
local RoadGraph = require(IFSulFolder:WaitForChild("RoadGraph"))
local CityBuildingKit = require(script.Parent:WaitForChild("CityBuildingKit"))
local CityYards = require(script.Parent:WaitForChild("CityYards"))
local SafeZones = require(game:GetService("ReplicatedStorage"):WaitForChild("IFSul"):WaitForChild("SafeZones"))

local CityTileCodec = {}

local PART_BLOCK = 1
local PART_CYLINDER = 2
local PART_WEDGE = 5

local MAT_SMOOTH_PLASTIC = 1
local MAT_CONCRETE = 2
local MAT_GRASS = 3
local MAT_ASPHALT = 4
local MAT_METAL = 6
local MAT_WOOD = 8
local MAT_NEON = 9

local CAT_GROUND = 1
local CAT_ROADS = 2
local CAT_SIDEWALKS = 3
local CAT_BUILDINGS = 4

local FLAG_COLLIDE = 1
local FLAG_SHADOW = 2
local FLAG_CAN_QUERY = 4
local FLAG_DETAIL = 8

local ROT_CYLINDER = CFrame.Angles(0, 0, math.pi * 0.5)
local TWO_PI = math.pi * 2
local TIME_CHECK_EVERY = 32
local HEADER_SIZE = 20
local GRAPH_HEADER_SIZE = 16
local PART_STRIDE_BYTES = 21

local STREET_TREE_SCALES = {
	{ tag = "s1", factor = 0.92 },
	{ tag = "s2", factor = 1.04 },
}
local PARK_TREE_SCALES = {
	{ tag = "p1", factor = 0.85 },
	{ tag = "p2", factor = 1.00 },
	{ tag = "p3", factor = 1.18 },
}
local BUSH_SCALES = {
	{ tag = "b1", factor = 0.85 },
	{ tag = "b2", factor = 1.05 },
}

export type YieldBudget = {
	count: number,
	frameStart: number?,
	maxMs: number?,
}

export type TileRoadGraph = RoadGraph.TileRoadGraph

type OBB2D = {
	cx: number,
	cz: number,
	hx: number,
	hz: number,
	cosY: number,
	sinY: number,
}

type RoadSegInfo = {
	cx: number,
	cz: number,
	sx: number,
	sz: number,
	yaw: number,
	dirX: number,
	dirZ: number,
	rightX: number,
	rightZ: number,
	hasCenterline: boolean,
}

type CrosswalkInfo = {
	cx: number,
	cz: number,
	yaw: number,
	width: number,
}

type Point2D = {
	x: number,
	z: number,
}

-- ===================== Catálogo de modelos prontos =====================

type AssetCatalog = {
	loaded: boolean,
	primaryLamp: Model?,
	streetlights: { Model },
	streetTrees: { Model },
	parkTrees: { Model },
	parkedCars: { Model },
	trafficCantilever: Model?,
	trafficPedestal: Model?,
	busStops: { Model },
	benchModel: Model?,
	trashBinModel: Model?,
	bushes: { Model },
}

local catalog: AssetCatalog = {
	loaded = false,
	primaryLamp = nil,
	streetlights = {},
	streetTrees = {},
	parkTrees = {},
	parkedCars = {},
	trafficCantilever = nil,
	trafficPedestal = nil,
	busStops = {},
	benchModel = nil,
	trashBinModel = nil,
	bushes = {},
}

local function loadSortedModels(folder: Instance?): { Model }
	local list: { Model } = {}
	if not folder then
		return list
	end
	for _, child in ipairs(folder:GetChildren()) do
		if child:IsA("Model") then
			table.insert(list, child)
		end
	end
	table.sort(list, function(a: Model, b: Model): boolean
		return a.Name < b.Name
	end)
	return list
end

local function ensureAssetCatalog()
	if catalog.loaded then
		return
	end
	catalog.loaded = true

	local root = ServerStorage:FindFirstChild("IFSul_CityAssets")
	if not root then
		return
	end

	catalog.streetlights = loadSortedModels(root:FindFirstChild("Streetlights"))
	for _, m in ipairs(catalog.streetlights) do
		if m.Name == "Streetlight_Curved" then
			catalog.primaryLamp = m
			break
		end
	end
	if not catalog.primaryLamp and #catalog.streetlights > 0 then
		catalog.primaryLamp = catalog.streetlights[1]
	end

	catalog.streetTrees = loadSortedModels(root:FindFirstChild("StreetTrees"))
	catalog.parkTrees = loadSortedModels(root:FindFirstChild("ParkTrees"))
	catalog.parkedCars = loadSortedModels(root:FindFirstChild("ParkedCars"))

	local trafFolder = root:FindFirstChild("TrafficLights")
	if trafFolder then
		local cant = trafFolder:FindFirstChild("TrafficLight_Cantilever")
		local ped = trafFolder:FindFirstChild("TrafficLight_Pedestal")
		catalog.trafficCantilever = if cant and cant:IsA("Model") then cant else nil
		catalog.trafficPedestal = if ped and ped:IsA("Model") then ped else nil
	end

	catalog.busStops = loadSortedModels(root:FindFirstChild("BusStops"))

	local furnFolder = root:FindFirstChild("StreetFurniture")
	if furnFolder then
		local bench = furnFolder:FindFirstChild("StreetBench_Wood")
		local bin = furnFolder:FindFirstChild("StreetTrash_Bin")
		catalog.benchModel = if bench and bench:IsA("Model") then bench else nil
		catalog.trashBinModel = if bin and bin:IsA("Model") then bin else nil
	end

	catalog.bushes = loadSortedModels(root:FindFirstChild("Bushes"))
end

-- ===================== Pool de instâncias =====================

local partPool: { Part } = {}
local wedgePool: { WedgePart } = {}
local propPool: { [string]: { Model } } = {}
local propPoolCount = 0
local poolStats = { created = 0, reused = 0, released = 0, discarded = 0 }

local function newPart(): Part
	local p = Instance.new("Part")
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Anchored = true
	p.CanTouch = false
	poolStats.created += 1
	return p
end

local function newWedge(): WedgePart
	local w = Instance.new("WedgePart")
	w.Anchored = true
	w.CanTouch = false
	poolStats.created += 1
	return w
end

local function acquirePart(): Part
	local n = #partPool
	if n > 0 then
		local p = partPool[n]
		partPool[n] = nil
		poolStats.reused += 1
		return p
	end
	return newPart()
end

local function acquireWedge(): WedgePart
	local n = #wedgePool
	if n > 0 then
		local w = wedgePool[n]
		wedgePool[n] = nil
		poolStats.reused += 1
		return w
	end
	return newWedge()
end

local function acquireProp(template: Model, scaleFactor: number, scaleTag: string): Model
	local poolKey = template.Name .. "@" .. scaleTag
	local bucket = propPool[poolKey]
	if bucket and #bucket > 0 then
		local m = bucket[#bucket]
		bucket[#bucket] = nil
		propPoolCount -= 1
		poolStats.reused += 1
		return m
	end

	local m = template:Clone()
	for _, inst in ipairs(m:GetDescendants()) do
		if inst:IsA("BasePart") then
			inst.CollisionGroup = CollisionGroups.CityProps
		end
	end
	if math.abs(scaleFactor - 1) > 0.01 then
		m:ScaleTo(m:GetScale() * scaleFactor)
	end
	m:SetAttribute("IFSulPropPoolKey", poolKey)
	poolStats.created += 1
	return m
end

local function resetPooled(part: BasePart)
	part.Parent = nil
	if #part:GetChildren() > 0 then
		part:ClearAllChildren()
	end
	part.Reflectance = 0
	part.Transparency = 0
	part.CanCollide = true
	part.CanQuery = true
	part.CastShadow = true
	part.Anchored = true
	part.CanTouch = false
	if part:IsA("Part") then
		part.Shape = Enum.PartType.Block
	end
end

-- Hash determinístico rápido por coordenada em décimos de stud (evita flicker ao recarregar tile).
local function hashCoord(px: number, pz: number): number
	local ix = math.abs(math.round(px * 10))
	local iz = math.abs(math.round(pz * 10))
	local h = bit32.bxor(ix * 2654435761, iz * 2246822519)
	h = bit32.bxor(h, bit32.rshift(h, 16))
	h = bit32.band(h, 0xFFFF) * 374761393 + bit32.rshift(h, 16) * 668265263
	h = bit32.bxor(h, bit32.rshift(h, 13))
	return bit32.band(h, 0x7FFFFFFF)
end

-- ===================== Geometria auxiliar 2D =====================

local function makeOBB(cx: number, cz: number, sx: number, sz: number, yaw: number): OBB2D
	return {
		cx = cx,
		cz = cz,
		hx = sx * 0.5,
		hz = sz * 0.5,
		cosY = math.cos(yaw),
		sinY = math.sin(yaw),
	}
end

local function pointInOBB(px: number, pz: number, obb: OBB2D, margin: number): boolean
	local dx = px - obb.cx
	local dz = pz - obb.cz
	-- Rotação inversa (-yaw) alinha local +Z com (sinY, cosY) e local +X com (cosY, -sinY)
	local lx = dx * obb.cosY - dz * obb.sinY
	local lz = dx * obb.sinY + dz * obb.cosY
	return math.abs(lx) <= (obb.hx + margin) and math.abs(lz) <= (obb.hz + margin)
end

local function pointHitsAnyOBB(px: number, pz: number, list: { OBB2D }, margin: number): boolean
	for _, obb in ipairs(list) do
		if pointInOBB(px, pz, obb, margin) then
			return true
		end
	end
	return false
end

local function nearAnyPoint(px: number, pz: number, pts: { Point2D }, minDist: number): boolean
	local minSq = minDist * minDist
	for _, pt in ipairs(pts) do
		local dx = px - pt.x
		local dz = pz - pt.z
		if (dx * dx + dz * dz) < minSq then
			return true
		end
	end
	return false
end

local function pointToPolylineDistSq(px: number, pz: number, points: { Vector3 }): number
	local count = #points
	if count == 0 then
		return math.huge
	end
	if count == 1 then
		local dx = px - points[1].X
		local dz = pz - points[1].Z
		return dx * dx + dz * dz
	end

	local bestSq = math.huge
	for i = 1, count - 1 do
		local a = points[i]
		local b = points[i + 1]
		local abx = b.X - a.X
		local abz = b.Z - a.Z
		local lenSq = abx * abx + abz * abz
		local t = if lenSq > 1e-6 then math.clamp(((px - a.X) * abx + (pz - a.Z) * abz) / lenSq, 0, 1) else 0
		local cx = a.X + abx * t
		local cz = a.Z + abz * t
		local dx = px - cx
		local dz = pz - cz
		local dSq = dx * dx + dz * dz
		if dSq < bestSq then
			bestSq = dSq
		end
	end
	return bestSq
end

-- ===================== Orçamento por frame =====================

local function frameBudgetExceeded(counter: YieldBudget): boolean
	local start = counter.frameStart
	if not start then
		counter.frameStart = os.clock()
		return false
	end
	local maxMs = counter.maxMs or CityStyle.MaxDecodeMsPerFrame
	return (os.clock() - start) * 1000 >= maxMs
end

local function yieldFrame(counter: YieldBudget)
	counter.count = 0
	task.wait()
	counter.frameStart = os.clock()
end

local function flushBucketToFolder(bucket: { Instance }, targetFolder: Folder)
	for _, inst in ipairs(bucket) do
		inst.Parent = targetFolder
	end
	table.clear(bucket)
end

local function flushAllPending(pendingByCat: { [number]: { Instance } }?, catFolders: { [number]: Folder }?)
	if not pendingByCat or not catFolders then
		return
	end
	for cid, bkt in pairs(pendingByCat) do
		if #bkt > 0 then
			flushBucketToFolder(bkt, catFolders[cid] or catFolders[4])
		end
	end
end

local function checkYield(
	counter: YieldBudget,
	batchLimit: number,
	pendingByCat: { [number]: { Instance } },
	catFolders: { [number]: Folder }
)
	if counter.count >= batchLimit or (counter.count % TIME_CHECK_EVERY == 0 and frameBudgetExceeded(counter)) then
		flushAllPending(pendingByCat, catFolders)
		yieldFrame(counter)
	end
end

local function maybeYieldGraph(
	counter: YieldBudget,
	pendingByCat: { [number]: { Instance } }?,
	catFolders: { [number]: Folder }?
)
	counter.count += 1
	local yieldStep = CityStyle.GraphDecodeYieldStep
	if counter.count % yieldStep == 0 and frameBudgetExceeded(counter) then
		flushAllPending(pendingByCat, catFolders)
		yieldFrame(counter)
	end
end

function CityTileCodec.GetPoolStats(): { [string]: number }
	return {
		parts = #partPool,
		wedges = #wedgePool,
		props = propPoolCount,
		created = poolStats.created,
		reused = poolStats.reused,
		released = poolStats.released,
		discarded = poolStats.discarded,
	}
end

-- Devolve as parts e modelos prontos de um tile ao pool (até o limite) e destrói o Model vazio.
function CityTileCodec.ReleaseModel(model: Model, budget: YieldBudget?)
	local counter: YieldBudget = budget or { count = 0 }
	counter.frameStart = os.clock()

	-- Remove do Workspace de uma vez (uma única operação de replicação).
	model.Parent = nil

	local maxParts = CityStyle.PoolMaxParts
	local maxWedges = CityStyle.PoolMaxWedges
	local maxProps = CityStyle.PoolMaxProps
	local processed = 0

	for _, folder in ipairs(model:GetChildren()) do
		local children = folder:GetChildren()
		for _, inst in ipairs(children) do
			local cls = inst.ClassName
			if cls == "Model" then
				local poolKey = inst:GetAttribute("IFSulPropPoolKey")
				if typeof(poolKey) == "string" and propPoolCount < maxProps then
					inst.Parent = nil
					local bucket = propPool[poolKey]
					if not bucket then
						bucket = {}
						propPool[poolKey] = bucket
					end
					table.insert(bucket, inst :: Model)
					propPoolCount += 1
					poolStats.released += 1
				else
					poolStats.discarded += 1
				end
			elseif cls == "MeshPart" then
				if CityBuildingKit.Release(inst) then
					poolStats.released += 1
				else
					poolStats.discarded += 1
				end
			elseif cls == "Part" then
				if #partPool < maxParts then
					local p = inst :: Part
					resetPooled(p)
					table.insert(partPool, p)
					poolStats.released += 1
				else
					poolStats.discarded += 1
				end
			elseif cls == "WedgePart" then
				if #wedgePool < maxWedges then
					local w = inst :: WedgePart
					resetPooled(w)
					table.insert(wedgePool, w)
					poolStats.released += 1
				else
					poolStats.discarded += 1
				end
			end
			processed += 1
			if processed % 256 == 0 and frameBudgetExceeded(counter) then
				yieldFrame(counter)
			end
		end
	end

	model:Destroy()
end

-- ===================== Decodificação do grafo viário IFC3 =====================

local function toReqLuaIndex(rawIdx: number): number
	if rawIdx == CityStyle.InvalidGraphIndex then
		return 0
	end
	return rawIdx + 1
end

local function toOptLuaIndex(rawIdx: number): number?
	if rawIdx == CityStyle.InvalidGraphIndex then
		return nil
	end
	return rawIdx + 1
end

local function decodeRoadGraph(
	buf: buffer,
	graphOff: number,
	tx: number,
	tz: number,
	ox: number,
	oz: number,
	counter: YieldBudget,
	pendingByCat: { [number]: { Instance } }?,
	catFolders: { [number]: Folder }?
): TileRoadGraph?
	local bufLen = buffer.len(buf)
	if bufLen < graphOff + GRAPH_HEADER_SIZE then
		return nil
	end

	local nNodes = buffer.readu16(buf, graphOff)
	local nEdges = buffer.readu16(buf, graphOff + 2)
	local nNodeEdges = buffer.readu16(buf, graphOff + 4)
	local nEdgePts = buffer.readu16(buf, graphOff + 6)
	local nTurns = buffer.readu16(buf, graphOff + 8)
	local nCws = buffer.readu16(buf, graphOff + 10)
	local nParked = buffer.readu16(buf, graphOff + 12)
	local nLights = buffer.readu16(buf, graphOff + 14)

	local expectedSize = graphOff
		+ GRAPH_HEADER_SIZE
		+ 12 * nNodes
		+ 2 * nNodeEdges
		+ 20 * nEdges
		+ 4 * nEdgePts
		+ 7 * nTurns
		+ 13 * nCws
		+ 9 * nParked
		+ 11 * nLights
	if bufLen < expectedSize then
		error(string.format("CityTileCodec: IFC3 graph truncado (%d < %d)", bufLen, expectedSize))
	end

	local off = graphOff + GRAPH_HEADER_SIZE

	-- 2A. Nodes (12 * nNodes)
	local nodeIdOff = off; off += nNodes * 4
	local nodeXOff = off; off += nNodes * 2
	local nodeZOff = off; off += nNodes * 2
	local nodeCtrlOff = off; off += nNodes
	local nodeEdgeStartOff = off; off += nNodes * 2
	local nodeEdgeCountOff = off; off += nNodes

	-- 2B. Node->Edge Adj (2 * nNodeEdges)
	local nodeEdgeAdjOff = off; off += nNodeEdges * 2

	-- 2C. Edges (20 * nEdges)
	local edgeIdOff = off; off += nEdges * 4
	local edgeFromOff = off; off += nEdges * 2
	local edgeToOff = off; off += nEdges * 2
	local edgePtStartOff = off; off += nEdges * 2
	local edgePtCountOff = off; off += nEdges * 2
	local edgeRclassOff = off; off += nEdges
	local edgeFlagsOff = off; off += nEdges
	local edgeLanesFwdOff = off; off += nEdges
	local edgeLanesBwdOff = off; off += nEdges
	local edgeLaneWidthOff = off; off += nEdges * 2
	local edgeSpeedOff = off; off += nEdges
	local edgeDensityOff = off; off += nEdges

	-- 2D. Edge Points (4 * nEdgePts)
	local ptXOff = off; off += nEdgePts * 2
	local ptZOff = off; off += nEdgePts * 2

	-- 2E. Turn Restrictions (7 * nTurns)
	local turnViaOff = off; off += nTurns * 2
	local turnFromOff = off; off += nTurns * 2
	local turnToOff = off; off += nTurns * 2
	local turnFlagsOff = off; off += nTurns

	-- 2F. Crosswalks (13 * nCws)
	local cwXOff = off; off += nCws * 2
	local cwZOff = off; off += nCws * 2
	local cwYawOff = off; off += nCws * 2
	local cwWidthOff = off; off += nCws * 2
	local cwNodeOff = off; off += nCws * 2
	local cwEdgeOff = off; off += nCws * 2
	local cwFlagsOff = off; off += nCws

	-- 2G. Parked Slots (9 * nParked)
	local parkXOff = off; off += nParked * 2
	local parkZOff = off; off += nParked * 2
	local parkYawOff = off; off += nParked * 2
	local parkEdgeOff = off; off += nParked * 2
	local parkFlagsOff = off; off += nParked

	-- 2H. Traffic Lights (11 * nLights)
	local tlXOff = off; off += nLights * 2
	local tlZOff = off; off += nLights * 2
	local tlYawOff = off; off += nLights * 2
	local tlNodeOff = off; off += nLights * 2
	local tlEdgeOff = off; off += nLights * 2
	local tlFlagsOff = off; off += nLights

	local nodes: { RoadGraph.TileRoadNode } = table.create(nNodes)
	for i = 0, nNodes - 1 do
		local i2 = i * 2
		local edgeStart = buffer.readu16(buf, nodeEdgeStartOff + i2)
		local edgeCount = buffer.readu8(buf, nodeEdgeCountOff + i)
		local edgeIndices: { number } = table.create(edgeCount)
		for k = 0, edgeCount - 1 do
			local adjIdx = edgeStart + k
			if adjIdx < nNodeEdges then
				local rawEdge = buffer.readu16(buf, nodeEdgeAdjOff + adjIdx * 2)
				if rawEdge ~= CityStyle.InvalidGraphIndex then
					table.insert(edgeIndices, rawEdge + 1)
				end
			end
		end

		nodes[i + 1] = {
			id = buffer.readu32(buf, nodeIdOff + i * 4),
			x = ox + buffer.readi16(buf, nodeXOff + i2) / 20,
			z = oz + buffer.readi16(buf, nodeZOff + i2) / 20,
			controlType = buffer.readu8(buf, nodeCtrlOff + i),
			edgeIndices = edgeIndices,
		}
		maybeYieldGraph(counter, pendingByCat, catFolders)
	end

	local edgeFlagsEnum = CityStyle.RoadEdgeFlags
	local edges: { RoadGraph.TileRoadEdge } = table.create(nEdges)
	for i = 0, nEdges - 1 do
		local i2 = i * 2
		local ptStart = buffer.readu16(buf, edgePtStartOff + i2)
		local ptCount = buffer.readu16(buf, edgePtCountOff + i2)
		local points: { Vector3 } = table.create(ptCount)
		for k = 0, ptCount - 1 do
			local pIdx = ptStart + k
			if pIdx < nEdgePts then
				local p2 = pIdx * 2
				local px = ox + buffer.readi16(buf, ptXOff + p2) / 20
				local pz = oz + buffer.readi16(buf, ptZOff + p2) / 20
				table.insert(points, Vector3.new(px, 0, pz))
			end
			maybeYieldGraph(counter, pendingByCat, catFolders)
		end

		local flags = buffer.readu8(buf, edgeFlagsOff + i)
		edges[i + 1] = {
			id = buffer.readu32(buf, edgeIdOff + i * 4),
			fromNode = toReqLuaIndex(buffer.readu16(buf, edgeFromOff + i2)),
			toNode = toReqLuaIndex(buffer.readu16(buf, edgeToOff + i2)),
			points = points,
			rclass = buffer.readu8(buf, edgeRclassOff + i),
			flags = flags,
			isOneway = bit32.band(flags, edgeFlagsEnum.IsOneway) ~= 0,
			onewayBackward = bit32.band(flags, edgeFlagsEnum.OnewayBackward) ~= 0,
			allowsParking = bit32.band(flags, edgeFlagsEnum.AllowsParking) ~= 0,
			isBridge = bit32.band(flags, edgeFlagsEnum.IsBridge) ~= 0,
			isRoundabout = bit32.band(flags, edgeFlagsEnum.IsRoundabout) ~= 0,
			isLink = bit32.band(flags, edgeFlagsEnum.IsLink) ~= 0,
			isUnpaved = bit32.band(flags, edgeFlagsEnum.IsUnpaved) ~= 0,
			hasSidewalk = bit32.band(flags, edgeFlagsEnum.HasSidewalk) ~= 0,
			lanesForward = buffer.readu8(buf, edgeLanesFwdOff + i),
			lanesBackward = buffer.readu8(buf, edgeLanesBwdOff + i),
			laneWidthMeters = buffer.readu16(buf, edgeLaneWidthOff + i2) / 100,
			speedLimitKmh = buffer.readu8(buf, edgeSpeedOff + i),
			trafficDensity = buffer.readu8(buf, edgeDensityOff + i),
		}
		maybeYieldGraph(counter, pendingByCat, catFolders)
	end

	local turnFlagsEnum = CityStyle.TurnRestrictionFlags
	local turnRestrictions: { RoadGraph.TileTurnRestriction } = table.create(nTurns)
	for i = 0, nTurns - 1 do
		local i2 = i * 2
		local flags = buffer.readu8(buf, turnFlagsOff + i)
		turnRestrictions[i + 1] = {
			viaNode = toReqLuaIndex(buffer.readu16(buf, turnViaOff + i2)),
			fromEdge = toReqLuaIndex(buffer.readu16(buf, turnFromOff + i2)),
			toEdge = toReqLuaIndex(buffer.readu16(buf, turnToOff + i2)),
			flags = flags,
			isProhibited = bit32.band(flags, turnFlagsEnum.IsProhibited) ~= 0,
			fromBackward = bit32.band(flags, turnFlagsEnum.FromBackward) ~= 0,
			toBackward = bit32.band(flags, turnFlagsEnum.ToBackward) ~= 0,
			motorVehicleOnly = bit32.band(flags, turnFlagsEnum.MotorVehicleOnly) ~= 0,
		}
		maybeYieldGraph(counter, pendingByCat, catFolders)
	end

	local cwFlagsEnum = CityStyle.CrosswalkFlags
	local crosswalks: { RoadGraph.TileCrosswalk } = table.create(nCws)
	for i = 0, nCws - 1 do
		local i2 = i * 2
		local flags = buffer.readu8(buf, cwFlagsOff + i)
		crosswalks[i + 1] = {
			x = ox + buffer.readi16(buf, cwXOff + i2) / 20,
			z = oz + buffer.readi16(buf, cwZOff + i2) / 20,
			yaw = (buffer.readu16(buf, cwYawOff + i2) / 65536) * TWO_PI,
			widthMeters = buffer.readu16(buf, cwWidthOff + i2) / 100,
			nodeIndex = toOptLuaIndex(buffer.readu16(buf, cwNodeOff + i2)),
			edgeIndex = toOptLuaIndex(buffer.readu16(buf, cwEdgeOff + i2)),
			flags = flags,
			hasStopLine = bit32.band(flags, cwFlagsEnum.HasStopLine) ~= 0,
			hasZebra = bit32.band(flags, cwFlagsEnum.HasZebra) ~= 0,
		}
		maybeYieldGraph(counter, pendingByCat, catFolders)
	end

	local parkFlagsEnum = CityStyle.ParkedSlotFlags
	local parkedSlots: { RoadGraph.TileParkedSlot } = table.create(nParked)
	for i = 0, nParked - 1 do
		local i2 = i * 2
		local flags = buffer.readu8(buf, parkFlagsOff + i)
		parkedSlots[i + 1] = {
			x = ox + buffer.readi16(buf, parkXOff + i2) / 20,
			z = oz + buffer.readi16(buf, parkZOff + i2) / 20,
			yaw = (buffer.readu16(buf, parkYawOff + i2) / 65536) * TWO_PI,
			edgeIndex = toOptLuaIndex(buffer.readu16(buf, parkEdgeOff + i2)),
			flags = flags,
			sideLeft = bit32.band(flags, parkFlagsEnum.SideLeft) ~= 0,
			isParallel = bit32.band(flags, parkFlagsEnum.IsParallel) ~= 0,
		}
		maybeYieldGraph(counter, pendingByCat, catFolders)
	end

	local tlFlagsEnum = CityStyle.TrafficLightFlags
	local trafficLights: { RoadGraph.TileTrafficLight } = table.create(nLights)
	for i = 0, nLights - 1 do
		local i2 = i * 2
		local flags = buffer.readu8(buf, tlFlagsOff + i)
		trafficLights[i + 1] = {
			x = ox + buffer.readi16(buf, tlXOff + i2) / 20,
			z = oz + buffer.readi16(buf, tlZOff + i2) / 20,
			yaw = (buffer.readu16(buf, tlYawOff + i2) / 65536) * TWO_PI,
			nodeIndex = toOptLuaIndex(buffer.readu16(buf, tlNodeOff + i2)),
			edgeIndex = toOptLuaIndex(buffer.readu16(buf, tlEdgeOff + i2)),
			flags = flags,
			isCantilever = bit32.band(flags, tlFlagsEnum.IsCantilever) ~= 0,
		}
		maybeYieldGraph(counter, pendingByCat, catFolders)
	end

	return {
		tx = tx,
		tz = tz,
		originXStuds = ox,
		originZStuds = oz,
		nodes = nodes,
		edges = edges,
		turnRestrictions = turnRestrictions,
		crosswalks = crosswalks,
		parkedSlots = parkedSlots,
		trafficLights = trafficLights,
	}
end

-- ===================== Posicionamento de props urbanos (IFC3 direto vs IFC2 legado) =====================

local function placeIFC3ParkedCars(
	parkedSlots: { RoadGraph.TileParkedSlot },
	pendingByCat: { [number]: { Instance } },
	catFolders: { [number]: Folder },
	counter: YieldBudget,
	batchLimit: number
)
	local parkedCars = catalog.parkedCars
	if #parkedCars == 0 or #parkedSlots == 0 then
		return
	end
	local maxCars = CityStyle.MaxParkedCarsPerTile
	local placed = 0
	for _, slot in ipairs(parkedSlots) do
		if placed >= maxCars then
			break
		end
		local h = hashCoord(slot.x, slot.z)
		local tmpl = parkedCars[(h % #parkedCars) + 1]
		local car = acquireProp(tmpl, 1.0, "std")
		local pos = Vector3.new(slot.x, 0.11, slot.z)
		local fwd = Vector3.new(math.sin(slot.yaw), 0, math.cos(slot.yaw))
		car:PivotTo(CFrame.lookAt(pos, pos + fwd))
		table.insert(pendingByCat[CAT_ROADS], car)
		placed += 1
		counter.count += 1
		checkYield(counter, batchLimit, pendingByCat, catFolders)
	end
end

local function placeIFC3TrafficLights(
	trafficLights: { RoadGraph.TileTrafficLight },
	occupiedSidewalkPts: { Point2D },
	pendingByCat: { [number]: { Instance } },
	catFolders: { [number]: Folder },
	counter: YieldBudget,
	batchLimit: number
)
	local trafCant = catalog.trafficCantilever
	local trafPed = catalog.trafficPedestal
	if (not trafCant and not trafPed) or #trafficLights == 0 then
		return
	end
	local maxLights = CityStyle.MaxTrafficLightsPerTile
	local placed = 0
	for _, spot in ipairs(trafficLights) do
		if placed >= maxLights then
			break
		end
		local tmpl: Model? = if spot.isCantilever then (trafCant or trafPed) else (trafPed or trafCant)
		if tmpl then
			local tl = acquireProp(tmpl, 1.0, "std")
			if not CollectionService:HasTag(tl, "IFSulTrafficLight") then
				CollectionService:AddTag(tl, "IFSulTrafficLight")
			end
			local pos = Vector3.new(spot.x, 0.22, spot.z)
			local fwd = Vector3.new(math.sin(spot.yaw), 0, math.cos(spot.yaw))
			tl:PivotTo(CFrame.lookAt(pos, pos + fwd))
			table.insert(pendingByCat[CAT_ROADS], tl)
			table.insert(occupiedSidewalkPts, { x = spot.x, z = spot.z })
			placed += 1
			counter.count += 1
			checkYield(counter, batchLimit, pendingByCat, catFolders)
		end
	end
end

local function placeLegacyParkedCars(
	roadSegs: { RoadSegInfo },
	roadEndPts: { Point2D },
	crosswalkPts: { Point2D },
	buildingOBBs: { OBB2D },
	pendingByCat: { [number]: { Instance } },
	catFolders: { [number]: Folder },
	counter: YieldBudget,
	batchLimit: number
)
	local parkedCars = catalog.parkedCars
	if #parkedCars == 0 then
		return
	end
	local maxCars = CityStyle.LegacyMaxParkedCarsPerTile
	local placedCarPts: { Point2D } = {}
	for _, seg in ipairs(roadSegs) do
		if #placedCarPts >= maxCars then
			break
		end
		if seg.sx >= 24.0 and seg.sz >= 95.0 then
			local h = hashCoord(seg.cx, seg.cz)
			if (h % 100) < 58 then
				local sideSign = if (bit32.rshift(h, 4) % 2) == 0 then 1 else -1
				local maxS = math.min(seg.sz * 0.26, seg.sz * 0.5 - 26.0)
				if maxS >= 2.0 then
					local frac = ((bit32.rshift(h, 8) % 100) / 50.0) - 1.0
					local sOff = frac * maxS
					local lat = (seg.sx * 0.5 - 3.9) * sideSign
					local carX = seg.cx + seg.dirX * sOff + seg.rightX * lat
					local carZ = seg.cz + seg.dirZ * sOff + seg.rightZ * lat

					if
						not nearAnyPoint(carX, carZ, roadEndPts, 24.0)
						and not nearAnyPoint(carX, carZ, crosswalkPts, 22.0)
						and not nearAnyPoint(carX, carZ, placedCarPts, 22.0)
						and not pointHitsAnyOBB(carX, carZ, buildingOBBs, 4.5)
					then
						local tmpl = parkedCars[(bit32.rshift(h, 14) % #parkedCars) + 1]
						local car = acquireProp(tmpl, 1.0, "std")
						-- Mão direita: lateral +right enfrenta +dir; lateral -right enfrenta -dir
						local fwd = Vector3.new(seg.dirX * sideSign, 0, seg.dirZ * sideSign)
						local pos = Vector3.new(carX, 0.11, carZ)
						car:PivotTo(CFrame.lookAt(pos, pos + fwd))
						table.insert(pendingByCat[CAT_ROADS], car)
						table.insert(placedCarPts, { x = carX, z = carZ })
						counter.count += 1
						checkYield(counter, batchLimit, pendingByCat, catFolders)
					end
				end
			end
		end
	end
end

local function placeLegacyTrafficLights(
	crosswalks: { CrosswalkInfo },
	roadSegs: { RoadSegInfo },
	roadOBBs: { OBB2D },
	buildingOBBs: { OBB2D },
	occupiedSidewalkPts: { Point2D },
	pendingByCat: { [number]: { Instance } },
	catFolders: { [number]: Folder },
	counter: YieldBudget,
	batchLimit: number
)
	local trafCant = catalog.trafficCantilever
	local trafPed = catalog.trafficPedestal
	if not trafCant and not trafPed then
		return
	end
	local maxLights = CityStyle.LegacyMaxTrafficLightsPerTile
	local placedTrafficPts: { Point2D } = {}
	for _, cw in ipairs(crosswalks) do
		if #placedTrafficPts >= maxLights then
			break
		end
		if nearAnyPoint(cw.cx, cw.cz, placedTrafficPts, 140.0) then
			continue
		end

		local bestSeg: RoadSegInfo? = nil
		local bestDistSq = 1600.0 -- <= 40 studs
		for _, seg in ipairs(roadSegs) do
			local dx = seg.cx - cw.cx
			local dz = seg.cz - cw.cz
			local dSq = dx * dx + dz * dz
			if dSq < bestDistSq and seg.sx >= 24.0 then
				bestDistSq = dSq
				bestSeg = seg
			end
		end
		if not bestSeg then
			continue
		end

		local h = hashCoord(cw.cx, cw.cz)
		local isArterial = bestSeg.hasCenterline or bestSeg.sx >= 27.0
		if (isArterial and (h % 100) < 45) or (not isArterial and (h % 100) < 15) then
			local tmpl = if isArterial and trafCant then trafCant elseif trafPed then trafPed else trafCant
			if not tmpl then
				continue
			end

			local toSegX = bestSeg.cx - cw.cx
			local toSegZ = bestSeg.cz - cw.cz
			local dot = toSegX * bestSeg.dirX + toSegZ * bestSeg.dirZ
			local awayX = if dot >= 0 then bestSeg.dirX else -bestSeg.dirX
			local awayZ = if dot >= 0 then bestSeg.dirZ else -bestSeg.dirZ
			local intoX = -awayX
			local intoZ = -awayZ
			local rightX = -intoZ
			local rightZ = intoX

			local px = cw.cx + rightX * (bestSeg.sx * 0.5 + 2.8) + awayX * 4.5
			local pz = cw.cz + rightZ * (bestSeg.sx * 0.5 + 2.8) + awayZ * 4.5

			if
				not pointHitsAnyOBB(px, pz, roadOBBs, 1.5)
				and not pointHitsAnyOBB(px, pz, buildingOBBs, 2.5)
				and not nearAnyPoint(px, pz, occupiedSidewalkPts, 5.0)
			then
				local tl = acquireProp(tmpl, 1.0, "std")
				if not CollectionService:HasTag(tl, "IFSulTrafficLight") then
					CollectionService:AddTag(tl, "IFSulTrafficLight")
				end
				local pos = Vector3.new(px, 0.22, pz)
				tl:PivotTo(CFrame.lookAt(pos, pos + Vector3.new(intoX, 0, intoZ)))
				table.insert(pendingByCat[CAT_ROADS], tl)
				table.insert(placedTrafficPts, { x = px, z = pz })
				table.insert(occupiedSidewalkPts, { x = px, z = pz })
				counter.count += 1
				checkYield(counter, batchLimit, pendingByCat, catFolders)
			end
		end
	end
end

local function hasAdjacentArterialRoad(
	cx: number,
	cz: number,
	roadGraph: TileRoadGraph?,
	roadSegs: { RoadSegInfo }
): boolean
	if roadGraph then
		local rc = CityStyle.RoadClass
		for _, edge in ipairs(roadGraph.edges) do
			if not edge.isBridge and not edge.isRoundabout and not edge.isLink then
				local totalLanes = edge.lanesForward + edge.lanesBackward
				local isArterial = (edge.rclass >= rc.Primary and edge.rclass <= rc.Tertiary)
					or (totalLanes >= 2 and totalLanes * edge.laneWidthMeters >= 7.2)
				if isArterial and pointToPolylineDistSq(cx, cz, edge.points) < 1600.0 then
					return true
				end
			end
		end
		return false
	end

	for _, seg in ipairs(roadSegs) do
		local dx = seg.cx - cx
		local dz = seg.cz - cz
		if dx * dx + dz * dz < 1600.0 and (seg.hasCenterline or seg.sx >= 26.0) then
			return true
		end
	end
	return false
end

local function placeSidewalkFurnitureAndBushes(
	roadGraph: TileRoadGraph?,
	roadSegs: { RoadSegInfo },
	sidewalkSegs: { RoadSegInfo },
	roadOBBs: { OBB2D },
	buildingOBBs: { OBB2D },
	crosswalkPts: { Point2D },
	occupiedSidewalkPts: { Point2D },
	parkTreePts: { Point2D },
	pendingByCat: { [number]: { Instance } },
	catFolders: { [number]: Folder },
	counter: YieldBudget,
	batchLimit: number
)
	-- Pontos de ônibus ao longo das calçadas de vias principais
	local busStops = catalog.busStops
	local maxBusStops = CityStyle.MaxBusStopsPerTile
	local placedBusPts: { Point2D } = {}
	if #busStops > 0 then
		for _, sw in ipairs(sidewalkSegs) do
			if #placedBusPts >= maxBusStops then
				break
			end
			if sw.sz < 55.0 or nearAnyPoint(sw.cx, sw.cz, placedBusPts, 420.0) then
				continue
			end
			local h = hashCoord(sw.cx, sw.cz)
			if (h % 100) >= 24 then
				continue
			end

			local testDist = sw.sx * 0.5 + 6.0
			local roadOnPlus = pointHitsAnyOBB(sw.cx + sw.rightX * testDist, sw.cz + sw.rightZ * testDist, roadOBBs, 0.5)
			local roadOnMinus = pointHitsAnyOBB(sw.cx - sw.rightX * testDist, sw.cz - sw.rightZ * testDist, roadOBBs, 0.5)
			if roadOnPlus == roadOnMinus then
				continue
			end
			local toRoadX = if roadOnPlus then sw.rightX else -sw.rightX
			local toRoadZ = if roadOnPlus then sw.rightZ else -sw.rightZ

			if not hasAdjacentArterialRoad(sw.cx, sw.cz, roadGraph, roadSegs) then
				continue
			end

			local px = sw.cx - toRoadX * 0.5
			local pz = sw.cz - toRoadZ * 0.5
			if
				not pointHitsAnyOBB(px, pz, roadOBBs, 2.5)
				and not pointHitsAnyOBB(px, pz, buildingOBBs, 4.2)
				and not nearAnyPoint(px, pz, occupiedSidewalkPts, 12.0)
				and not nearAnyPoint(px, pz, crosswalkPts, 24.0)
			then
				local tmpl = busStops[(bit32.rshift(h, 6) % #busStops) + 1]
				local bs = acquireProp(tmpl, 1.0, "std")
				local pos = Vector3.new(px, 0.22, pz)
				bs:PivotTo(CFrame.lookAt(pos, pos + Vector3.new(toRoadX, 0, toRoadZ)))
				table.insert(pendingByCat[CAT_SIDEWALKS], bs)
				table.insert(placedBusPts, { x = px, z = pz })
				table.insert(occupiedSidewalkPts, { x = px, z = pz })
				counter.count += 1
				checkYield(counter, batchLimit, pendingByCat, catFolders)
			end
		end
	end

	-- Bancos e lixeiras urbanas nas calçadas
	local benchModel = catalog.benchModel
	local trashModel = catalog.trashBinModel
	local maxBenches = CityStyle.MaxBenchesPerTile
	local maxTrashBins = CityStyle.MaxTrashBinsPerTile
	local placedBenchPts: { Point2D } = {}
	local placedTrashPts: { Point2D } = {}
	if benchModel or trashModel then
		for _, sw in ipairs(sidewalkSegs) do
			if #placedBenchPts >= maxBenches and #placedTrashPts >= maxTrashBins then
				break
			end
			if sw.sz < 36.0 then
				continue
			end
			local h = hashCoord(sw.cx + 1.3, sw.cz - 1.7)
			local testDist = sw.sx * 0.5 + 5.5
			local roadOnPlus = pointHitsAnyOBB(sw.cx + sw.rightX * testDist, sw.cz + sw.rightZ * testDist, roadOBBs, 0.5)
			local roadOnMinus = pointHitsAnyOBB(sw.cx - sw.rightX * testDist, sw.cz - sw.rightZ * testDist, roadOBBs, 0.5)
			if roadOnPlus == roadOnMinus then
				continue
			end
			local toRoadX = if roadOnPlus then sw.rightX else -sw.rightX
			local toRoadZ = if roadOnPlus then sw.rightZ else -sw.rightZ

			if benchModel and #placedBenchPts < maxBenches and (h % 100) < 16 and not nearAnyPoint(sw.cx, sw.cz, placedBenchPts, 130.0) then
				local px = sw.cx - toRoadX * 1.4
				local pz = sw.cz - toRoadZ * 1.4
				if
					not pointHitsAnyOBB(px, pz, roadOBBs, 1.8)
					and not pointHitsAnyOBB(px, pz, buildingOBBs, 2.8)
					and not nearAnyPoint(px, pz, occupiedSidewalkPts, 8.0)
				then
					local bench = acquireProp(benchModel, 1.0, "std")
					local pos = Vector3.new(px, 0.22, pz)
					bench:PivotTo(CFrame.lookAt(pos, pos + Vector3.new(toRoadX, 0, toRoadZ)))
					table.insert(pendingByCat[CAT_SIDEWALKS], bench)
					table.insert(placedBenchPts, { x = px, z = pz })
					table.insert(occupiedSidewalkPts, { x = px, z = pz })
					counter.count += 1
					checkYield(counter, batchLimit, pendingByCat, catFolders)
				end
			elseif trashModel and #placedTrashPts < maxTrashBins and (h % 100) >= 16 and (h % 100) < 38 and not nearAnyPoint(sw.cx, sw.cz, placedTrashPts, 90.0) then
				local px = sw.cx + sw.dirX * (sw.sz * 0.28) + toRoadX * 1.6
				local pz = sw.cz + sw.dirZ * (sw.sz * 0.28) + toRoadZ * 1.6
				if
					not pointHitsAnyOBB(px, pz, roadOBBs, 1.0)
					and not pointHitsAnyOBB(px, pz, buildingOBBs, 2.0)
					and not nearAnyPoint(px, pz, occupiedSidewalkPts, 5.0)
				then
					local bin = acquireProp(trashModel, 1.0, "std")
					bin:PivotTo(CFrame.new(px, 0.22, pz) * CFrame.Angles(0, sw.yaw, 0))
					table.insert(pendingByCat[CAT_SIDEWALKS], bin)
					table.insert(placedTrashPts, { x = px, z = pz })
					table.insert(occupiedSidewalkPts, { x = px, z = pz })
					counter.count += 1
					checkYield(counter, batchLimit, pendingByCat, catFolders)
				end
			end
		end
	end

	-- Arbustos e folhagem baixa ao redor das árvores em áreas verdes
	local bushes = catalog.bushes
	local maxBushes = CityStyle.MaxBushesPerTile
	local placedBushes = 0
	if #bushes > 0 and #parkTreePts > 0 then
		for _, tp in ipairs(parkTreePts) do
			if placedBushes >= maxBushes then
				break
			end
			local h = hashCoord(tp.x, tp.z)
			if (h % 100) < 55 then
				local countForTree = if (bit32.rshift(h, 5) % 3) == 0 then 2 else 1
				for bi = 1, countForTree do
					if placedBushes >= maxBushes then
						break
					end
					local subH = hashCoord(tp.x + bi * 3.7, tp.z - bi * 2.9)
					local ang = ((subH % 360) / 180) * math.pi
					local dist = 6.0 + (bit32.rshift(subH, 9) % 40) * 0.1
					local bx = tp.x + math.cos(ang) * dist
					local bz = tp.z + math.sin(ang) * dist

					if
						not pointHitsAnyOBB(bx, bz, roadOBBs, 3.0)
						and not pointHitsAnyOBB(bx, bz, buildingOBBs, 2.5)
					then
						local tmpl = bushes[(bit32.rshift(subH, 3) % #bushes) + 1]
						local sc = BUSH_SCALES[(bit32.rshift(subH, 12) % #BUSH_SCALES) + 1]
						local bushYaw = ((bit32.rshift(subH, 15) % 360) / 180) * math.pi
						local bush = acquireProp(tmpl, sc.factor, sc.tag)
						bush:PivotTo(CFrame.new(bx, 0, bz) * CFrame.Angles(0, bushYaw, 0))
						table.insert(pendingByCat[CAT_GROUND], bush)
						placedBushes += 1
						counter.count += 1
						checkYield(counter, batchLimit, pendingByCat, catFolders)
					end
				end
			end
		end
	end
end

-- ===================== Fachadas com o kit de malhas =====================

-- Fachada (+1/-1 no Z local) mais próxima de uma via já decodificada; empate ou sem vias: pelo hash.
local function streetSide(cf: CFrame, depth: number, roadOBBs: { OBB2D }, seed: number): number
	local reach = depth * 0.5 + 12
	for step = 0, 5 do
		local offset = cf.ZVector * (reach + step * 10)
		local plus = pointHitsAnyOBB(cf.X + offset.X, cf.Z + offset.Z, roadOBBs, 2)
		local minus = pointHitsAnyOBB(cf.X - offset.X, cf.Z - offset.Z, roadOBBs, 2)
		if plus ~= minus then
			return if plus then 1 else -1
		end
	end
	return if seed % 2 == 0 then 1 else -1
end

-- ===================== API pública de decodificação =====================

function CityTileCodec.DecodeRoadGraph(b64Payload: string, budget: YieldBudget?): TileRoadGraph?
	local comp = EncodingService:Base64Decode(buffer.fromstring(b64Payload))
	local buf = EncodingService:DecompressBuffer(comp, Enum.CompressionAlgorithm.Zstd)

	local magic = buffer.readstring(buf, 0, 4)
	if magic == "IFC2" then
		return nil
	end
	if magic ~= "IFC3" then
		error("CityTileCodec: magic invalido: " .. magic)
	end

	local tx = buffer.readi16(buf, 4)
	local tz = buffer.readi16(buf, 6)
	local ox = buffer.readf32(buf, 8)
	local oz = buffer.readf32(buf, 12)
	local n = buffer.readu32(buf, 16)

	local counter: YieldBudget = budget or { count = 0 }
	if not counter.frameStart then
		counter.frameStart = os.clock()
	end

	return decodeRoadGraph(buf, HEADER_SIZE + n * PART_STRIDE_BYTES, tx, tz, ox, oz, counter, nil, nil)
end

function CityTileCodec.DecodeAndBuildTile(
	cityFolder: Folder,
	tileKey: string,
	b64Payload: string,
	budget: YieldBudget?
): (Model, number, TileRoadGraph?)
	ensureAssetCatalog()

	local existing = cityFolder:FindFirstChild(tileKey)
	if existing and existing:IsA("Model") then
		CityTileCodec.ReleaseModel(existing, budget)
	elseif existing then
		existing:Destroy()
	end

	local comp = EncodingService:Base64Decode(buffer.fromstring(b64Payload))
	local buf = EncodingService:DecompressBuffer(comp, Enum.CompressionAlgorithm.Zstd)

	local magic = buffer.readstring(buf, 0, 4)
	local isIFC3 = magic == "IFC3"
	if magic ~= "IFC2" and not isIFC3 then
		error("CityTileCodec: magic invalido para tile " .. tileKey .. ": " .. magic)
	end

	local tx = buffer.readi16(buf, 4)
	local tz = buffer.readi16(buf, 6)
	local ox = buffer.readf32(buf, 8)
	local oz = buffer.readf32(buf, 12)
	local n = buffer.readu32(buf, 16)

	local model = Instance.new("Model")
	model.Name = tileKey
	-- Default permite streaming granular (StreamingEnabled) em vez de replicar o tile inteiro de uma vez.
	model.ModelStreamingMode = Enum.ModelStreamingMode.Default

	local catFolders: { [number]: Folder } = {}
	for cid, cname in pairs(CityStyle.Categories) do
		local f = Instance.new("Folder")
		f.Name = cname
		f.Parent = model
		catFolders[cid] = f
	end
	model.Parent = cityFolder

	local off = HEADER_SIZE
	local tOff = off; off += n
	local mOff = off; off += n
	local cOff = off; off += n
	local fOff = off; off += n
	local rOff = off; off += n
	local gOff = off; off += n
	local bOff = off; off += n

	local pxOff = off; off += n * 2
	local pyOff = off; off += n * 2
	local pzOff = off; off += n * 2
	local sxOff = off; off += n * 2
	local syOff = off; off += n * 2
	local szOff = off; off += n * 2
	local yawOff = off; off += n * 2
	local graphOff = off

	local counter: YieldBudget = budget or { count = 0 }
	counter.frameStart = os.clock()
	local batchLimit = CityStyle.TileBatchYieldSize
	local pendingByCat: { [number]: { Instance } } = {
		[1] = {},
		[2] = {},
		[3] = {},
		[4] = {},
	}

	local materials = CityStyle.Materials
	local primaryLamp = catalog.primaryLamp
	local streetTrees = catalog.streetTrees
	local parkTrees = catalog.parkTrees
	local hasStreetTrees = #streetTrees > 0
	local hasParkTrees = #parkTrees > 0

	local needFurnitureAnchors = (#catalog.busStops > 0 or catalog.benchModel ~= nil or catalog.trashBinModel ~= nil)
	local needBushAnchors = (#catalog.bushes > 0)
	local hasKit = CityBuildingKit.IsAvailable()
	local collectOBBs = (not isIFC3) or needFurnitureAnchors or needBushAnchors or hasKit
	local replaced: { [number]: boolean } = {}
	local recolor: { [number]: Color3 } = {}
	local houses: { CityBuildingKit.House } = {}
	local yardGrid: CityYards.Grid = {}
	local plantedTrees: { { model: Model, x: number, z: number } } = {}
	if hasKit then
		CityYards.AddCampus(yardGrid)
	end

	local function makeBlock(cf: CFrame, size: Vector3, color: Color3, material: Enum.Material, shadow: boolean): BasePart
		local p = acquirePart()
		p.CanCollide = true
		p.CanQuery = true
		p.CastShadow = shadow
		p.Material = material
		p.Color = color
		p.Size = size
		p.CFrame = cf
		table.insert(pendingByCat[CAT_BUILDINGS], p)
		counter.count += 1
		return p
	end

	local function makeSign(cf: CFrame, size: Vector3, text: string, color: Color3)
		local plate = makeBlock(cf, size, color, Enum.Material.SmoothPlastic, false)
		plate.CanCollide = false
		local gui = Instance.new("SurfaceGui")
		gui.Face = Enum.NormalId.Front
		gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
		gui.PixelsPerStud = 20
		gui.MaxDistance = 350
		gui.LightInfluence = 1
		local label = Instance.new("TextLabel")
		label.Size = UDim2.fromScale(0.92, 0.8)
		label.Position = UDim2.fromScale(0.04, 0.1)
		label.BackgroundTransparency = 1
		label.Font = Enum.Font.GothamBlack
		label.TextScaled = true
		label.TextColor3 = Color3.new(1, 1, 1)
		label.Text = text
		label.Parent = gui
		gui.Parent = plate
	end
	local collectSidewalks = (not isIFC3) or needFurnitureAnchors

	local buildingOBBs: { OBB2D } = {}
	local roadOBBs: { OBB2D } = {}
	local roadSegs: { RoadSegInfo } = {}
	local roadEndPts: { Point2D } = {}
	local sidewalkSegs: { RoadSegInfo } = {}
	local laneStripePts: { Point2D } = {}
	local crosswalks: { CrosswalkInfo } = {}
	local parkTreePts: { Point2D } = {}
	local occupiedSidewalkPts: { Point2D } = {}
	-- Os abrigos das estações ficam na calçada: nada do tile pode nascer em cima deles
	local tileStuds = 500 * CityStyle.STUDS_PER_METER
	local stations = SafeZones.InSquare(tx * tileStuds, tz * tileStuds, tileStuds)
	for _, station in ipairs(stations) do
		local yaw = math.atan2(-station.cframe.LookVector.X, -station.cframe.LookVector.Z)
		CityYards.AddObstacle(yardGrid, station.cframe.X, station.cframe.Z, SafeZones.LENGTH + 4, SafeZones.DEPTH + 4, yaw, "solid")
		for along = -SafeZones.LENGTH * 0.5, SafeZones.LENGTH * 0.5, 8 do
			local spot = station.cframe * Vector3.new(along, 0, 0)
			table.insert(occupiedSidewalkPts, { x = spot.X, z = spot.Z })
		end
	end

	local function readDetail(j: number): CityBuildingKit.Detail
		local o2 = j * 2
		return {
			index = j,
			isWedge = buffer.readu8(buf, tOff + j) == PART_WEDGE,
			material = materials[buffer.readu8(buf, mOff + j)] or Enum.Material.SmoothPlastic,
			color = Color3.fromRGB(buffer.readu8(buf, rOff + j), buffer.readu8(buf, gOff + j), buffer.readu8(buf, bOff + j)),
			position = Vector3.new(
				ox + buffer.readi16(buf, pxOff + o2) / 20,
				buffer.readi16(buf, pyOff + o2) / 100,
				oz + buffer.readi16(buf, pzOff + o2) / 20
			),
			size = Vector3.new(
				buffer.readu16(buf, sxOff + o2) / 20,
				buffer.readu16(buf, syOff + o2) / 100,
				buffer.readu16(buf, szOff + o2) / 20
			),
		}
	end

	-- Um prédio é o corpo (colide) seguido dos seus detalhes (não colidem).
	local function dressBuilding(bodyIndex: number)
		local info = readDetail(bodyIndex)
		local yaw = (buffer.readu16(buf, yawOff + bodyIndex * 2) / 65536) * TWO_PI
		local body: CityBuildingKit.Body = {
			index = bodyIndex,
			cframe = CFrame.new(info.position) * CFrame.Angles(0, yaw, 0),
			size = info.size,
			color = info.color,
			material = info.material,
		}
		local details: { CityBuildingKit.Detail } = {}
		local j = bodyIndex + 1
		while j < n and buffer.readu8(buf, cOff + j) == CAT_BUILDINGS and bit32.band(buffer.readu8(buf, fOff + j), FLAG_COLLIDE) == 0 do
			table.insert(details, readDetail(j))
			j += 1
		end
		local seed = hashCoord(info.position.X, info.position.Z)
		local meshes: { Instance } = {}
		local skip = CityBuildingKit.Dress(body, details, seed, function()
			return streetSide(body.cframe, info.size.Z, roadOBBs, seed)
		end, meshes, houses, recolor, makeSign)
		for index in skip do
			replaced[index] = true
		end
		for _, mesh in meshes do
			table.insert(pendingByCat[CAT_BUILDINGS], mesh)
			counter.count += 1
		end
	end

	local i = 0
	while i < n do
		if replaced[i] then
			i += 1
			continue
		end
		local pType = buffer.readu8(buf, tOff + i)
		local matId = buffer.readu8(buf, mOff + i)
		local catId = buffer.readu8(buf, cOff + i)
		local flags = buffer.readu8(buf, fOff + i)
		local cr = buffer.readu8(buf, rOff + i)
		local cg = buffer.readu8(buf, gOff + i)
		local cb = buffer.readu8(buf, bOff + i)

		local o2 = i * 2
		local px = ox + buffer.readi16(buf, pxOff + o2) / 20
		local py = buffer.readi16(buf, pyOff + o2) / 100
		local pz = oz + buffer.readi16(buf, pzOff + o2) / 20
		local sx = buffer.readu16(buf, sxOff + o2) / 20
		local sy = buffer.readu16(buf, syOff + o2) / 100
		local sz = buffer.readu16(buf, szOff + o2) / 20
		local yaw = (buffer.readu16(buf, yawOff + o2) / 65536) * TWO_PI

		if
			#stations > 0
			and (catId == CAT_GROUND or catId == CAT_ROADS)
			and matId ~= MAT_ASPHALT
			and sx < 40
			and sz < 40
			and SafeZones.HitsShelter(stations, px, pz, 4)
		then
			i += 1
			continue
		end

		if hasKit and catId == CAT_BUILDINGS and pType == PART_BLOCK and bit32.band(flags, FLAG_COLLIDE) ~= 0 then
			-- o câmpus já tem esta casa: descarta o prédio do tile e os seus detalhes
			if sy > 3 and CityYards.OverlapsCampusHouse(px, pz, sx, sz, yaw) then
				i += 1
				while i < n and buffer.readu8(buf, cOff + i) == CAT_BUILDINGS and bit32.band(buffer.readu8(buf, fOff + i), FLAG_COLLIDE) == 0 do
					i += 1
				end
				continue
			end
			dressBuilding(i)
		end

		-- o que um muro não pode atravessar: vias, calçadas e paredes
		if
			hasKit
			and bit32.band(flags, FLAG_COLLIDE) ~= 0
			and (
				((catId == CAT_ROADS or catId == CAT_SIDEWALKS) and matId ~= MAT_METAL and sy < 2)
				or (catId == CAT_BUILDINGS and sy > 3)
			)
		then
			CityYards.AddObstacle(yardGrid, px, pz, sx, sz, yaw, if catId == CAT_BUILDINGS then "solid" else "paved")
		end

		-- 1) Par de poste (cilindro metálico + luminária neon) -> modelo pronto do Roblox
		if primaryLamp and catId == CAT_ROADS and matId == MAT_METAL and pType == PART_CYLINDER and (i + 1) < n then
			local j = i + 1
			local pType2 = buffer.readu8(buf, tOff + j)
			local matId2 = buffer.readu8(buf, mOff + j)
			local catId2 = buffer.readu8(buf, cOff + j)
			local cr2 = buffer.readu8(buf, rOff + j)
			local cg2 = buffer.readu8(buf, gOff + j)
			local cb2 = buffer.readu8(buf, bOff + j)
			if catId2 == CAT_ROADS and matId2 == MAT_NEON and pType2 == PART_BLOCK and cr2 == 255 and cg2 == 235 and cb2 == 190 then
				local j2 = j * 2
				local px2 = ox + buffer.readi16(buf, pxOff + j2) / 20
				local pz2 = oz + buffer.readi16(buf, pzOff + j2) / 20
				local yaw2 = (buffer.readu16(buf, yawOff + j2) / 65536) * TWO_PI

				local baseY = math.max(0, py - sy * 0.5)
				local dx = px2 - px
				local dz = pz2 - pz
				local lampCF: CFrame
				if dx * dx + dz * dz > 1e-4 then
					lampCF = CFrame.lookAt(Vector3.new(px, baseY, pz), Vector3.new(px2, baseY, pz2))
				else
					lampCF = CFrame.new(px, baseY, pz) * CFrame.Angles(0, yaw2, 0)
				end

				local lamp = acquireProp(primaryLamp, 1.0, "std")
				lamp:PivotTo(lampCF)
				table.insert(pendingByCat[CAT_ROADS], lamp)
				table.insert(occupiedSidewalkPts, { x = px, z = pz })

				counter.count += 1
				i += 2
				checkYield(counter, batchLimit, pendingByCat, catFolders)
				continue
			end
		end

		-- 2) Par de árvore (tronco madeira + copa grama) -> modelo pronto do Roblox
		if (hasStreetTrees or hasParkTrees) and catId == CAT_GROUND and matId == MAT_WOOD and pType == PART_CYLINDER and (i + 1) < n then
			local j = i + 1
			local matId2 = buffer.readu8(buf, mOff + j)
			local catId2 = buffer.readu8(buf, cOff + j)
			if catId2 == CAT_GROUND and matId2 == MAT_GRASS then
				local j2 = j * 2
				local px2 = ox + buffer.readi16(buf, pxOff + j2) / 20
				local pz2 = oz + buffer.readi16(buf, pzOff + j2) / 20
				if math.abs(px2 - px) < 0.5 and math.abs(pz2 - pz) < 0.5 then
					local sx2 = buffer.readu16(buf, sxOff + j2) / 20
					local isStreetTree = sx2 < 10.2
					local poolList = if isStreetTree and hasStreetTrees
						then streetTrees
						elseif hasParkTrees then parkTrees
						else streetTrees

					local h = hashCoord(px, pz)
					local tmpl = poolList[(h % #poolList) + 1]
					local scaleChoices = if isStreetTree then STREET_TREE_SCALES else PARK_TREE_SCALES
					local scaleChoice = scaleChoices[(bit32.rshift(h, 6) % #scaleChoices) + 1]
					local treeYaw = ((bit32.rshift(h, 12) % 360) / 180) * math.pi
					local baseY = math.max(0, py - sy * 0.5)

					local tree = acquireProp(tmpl, scaleChoice.factor, scaleChoice.tag)
					tree:PivotTo(CFrame.new(px, baseY, pz) * CFrame.Angles(0, treeYaw, 0))
					table.insert(pendingByCat[CAT_GROUND], tree)
					table.insert(plantedTrees, { model = tree, x = px, z = pz })

					if isStreetTree then
						table.insert(occupiedSidewalkPts, { x = px, z = pz })
					else
						table.insert(parkTreePts, { x = px, z = pz })
					end

					counter.count += 1
					i += 2
					checkYield(counter, batchLimit, pendingByCat, catFolders)
					continue
				end
			end
		end

		-- Coleta geometria auxiliar: em IFC3 evitamos heurísticas de vias/faixas/crosswalks (já explícitas no grafo)
		if collectOBBs and catId == CAT_BUILDINGS and pType == PART_BLOCK and bit32.band(flags, FLAG_DETAIL) == 0 and sy > 3.0 then
			table.insert(buildingOBBs, makeOBB(px, pz, sx, sz, yaw))
		elseif catId == CAT_ROADS and pType == PART_BLOCK and matId == MAT_ASPHALT and bit32.band(flags, FLAG_COLLIDE) ~= 0 then
			if collectOBBs then
				table.insert(roadOBBs, makeOBB(px, pz, sx, sz, yaw))
			end
			if not isIFC3 then
				local dirX = math.sin(yaw)
				local dirZ = math.cos(yaw)
				table.insert(roadSegs, {
					cx = px,
					cz = pz,
					sx = sx,
					sz = sz,
					yaw = yaw,
					dirX = dirX,
					dirZ = dirZ,
					rightX = -dirZ,
					rightZ = dirX,
					hasCenterline = false,
				})
				local halfLen = sz * 0.5
				table.insert(roadEndPts, { x = px - dirX * halfLen, z = pz - dirZ * halfLen })
				table.insert(roadEndPts, { x = px + dirX * halfLen, z = pz + dirZ * halfLen })
			end
		elseif collectSidewalks and catId == CAT_SIDEWALKS and pType == PART_BLOCK and matId == MAT_CONCRETE and sz >= 25.0 then
			local dirX = math.sin(yaw)
			local dirZ = math.cos(yaw)
			table.insert(sidewalkSegs, {
				cx = px,
				cz = pz,
				sx = sx,
				sz = sz,
				yaw = yaw,
				dirX = dirX,
				dirZ = dirZ,
				rightX = -dirZ,
				rightZ = dirX,
				hasCenterline = false,
			})
		elseif (not isIFC3) and catId == CAT_ROADS and pType == PART_BLOCK and matId == MAT_SMOOTH_PLASTIC and cr == 245 and cg == 245 and cb == 240 then
			if bit32.band(flags, FLAG_DETAIL) ~= 0 then
				local merged = false
				for _, cw in ipairs(crosswalks) do
					local dx = px - cw.cx
					local dz = pz - cw.cz
					if dx * dx + dz * dz < 900 then -- < 30 studs
						merged = true
						break
					end
				end
				if not merged then
					table.insert(crosswalks, { cx = px, cz = pz, yaw = yaw, width = 24.0 })
				end
			elseif flags == 0 then
				table.insert(laneStripePts, { x = px, z = pz })
			end
		end

		-- 3) Demais elementos (vias, calçadas, faixas, edifícios, gramado)
		local isGroundGrass = catId == CAT_GROUND and matId == MAT_GRASS
		local isTreeCanopy = isGroundGrass and sx < 40 and sz < 40 and pType ~= PART_WEDGE

		local part: BasePart
		if pType == PART_WEDGE then
			part = acquireWedge()
		else
			local p = acquirePart()
			p.Shape = if pType == PART_CYLINDER and not isTreeCanopy
				then Enum.PartType.Cylinder
				else Enum.PartType.Block
			part = p
		end

		part.Anchored = true
		part.CanCollide = if isTreeCanopy then false else bit32.band(flags, FLAG_COLLIDE) ~= 0
		part.CanTouch = false
		part.CanQuery = bit32.band(flags, FLAG_CAN_QUERY) ~= 0
		part.CastShadow = bit32.band(flags, FLAG_SHADOW) ~= 0
		part.Material = materials[matId] or Enum.Material.SmoothPlastic
		part.Reflectance = if matId == 7 then 0.18 else 0

		local color = recolor[i] or Color3.fromRGB(cr, cg, cb)
		if isGroundGrass and sx >= 40 then
			color = color:Lerp(Color3.fromRGB(92, 126, 62), 0.25)
		end
		part.Color = color

		local cf = CFrame.new(px, py, pz) * CFrame.Angles(0, yaw, 0)
		if isTreeCanopy then
			part.Size = Vector3.new(sx, sy, sz)
			part.CFrame = cf
			local mesh = Instance.new("SpecialMesh")
			mesh.MeshType = Enum.MeshType.Sphere
			mesh.Scale = Vector3.new(1.12, 0.9, 1.12)
			mesh.Parent = part
		elseif pType == PART_CYLINDER then
			part.Size = Vector3.new(sy, sx, sz)
			part.CFrame = cf * ROT_CYLINDER
		else
			part.Size = Vector3.new(sx, sy, sz)
			part.CFrame = cf
		end

		local bucket = pendingByCat[catId] or pendingByCat[4]
		table.insert(bucket, part)
		counter.count += 1
		i += 1

		checkYield(counter, batchLimit, pendingByCat, catFolders)
	end

	-- Muros e portões, agora que todos os obstáculos do tile são conhecidos
	local yardMeshes: { Instance } = {}
	CityYards.Build(houses, yardGrid, makeBlock, yardMeshes, function()
		for _, mesh in yardMeshes do
			table.insert(pendingByCat[CAT_BUILDINGS], mesh)
			counter.count += 1
		end
		table.clear(yardMeshes)
		checkYield(counter, batchLimit, pendingByCat, catFolders)
	end)
	for _, tree in plantedTrees do
		if CityYards.HitsWall(yardGrid, tree.x, tree.z, 0.9) then
			-- ainda pode estar na fila de entrega: sai dela antes de ser destruída
			local queue = pendingByCat[CAT_GROUND]
			local at = table.find(queue, tree.model)
			if at then
				table.remove(queue, at)
			end
			tree.model:Destroy()
		end
	end

	-- Passo 1B: decodifica grafo viário IFC3 (se presente) sob o mesmo orçamento de frame
	local roadGraph: TileRoadGraph? = nil
	if isIFC3 then
		roadGraph = decodeRoadGraph(buf, graphOff, tx, tz, ox, oz, counter, pendingByCat, catFolders)
	elseif #laneStripePts > 0 then
		-- Legado IFC2: detecta vias com faixa tracejada central via OBB
		for _, seg in ipairs(roadSegs) do
			if seg.sx >= 24.0 then
				local segOBB = makeOBB(seg.cx, seg.cz, seg.sx, seg.sz, seg.yaw)
				for _, sp in ipairs(laneStripePts) do
					if pointInOBB(sp.x, sp.z, segOBB, 1.0) then
						seg.hasCenterline = true
						break
					end
				end
			end
		end
	end

	-- Passo 2: posicionamento de veículos estacionados, semáforos e mobiliário urbano
	local crosswalkPts: { Point2D } = {}
	if roadGraph then
		for _, cw in ipairs(roadGraph.crosswalks) do
			table.insert(crosswalkPts, { x = cw.x, z = cw.z })
		end
		placeIFC3ParkedCars(roadGraph.parkedSlots, pendingByCat, catFolders, counter, batchLimit)
		placeIFC3TrafficLights(roadGraph.trafficLights, occupiedSidewalkPts, pendingByCat, catFolders, counter, batchLimit)
	else
		for _, cw in ipairs(crosswalks) do
			table.insert(crosswalkPts, { x = cw.cx, z = cw.cz })
		end
		placeLegacyParkedCars(roadSegs, roadEndPts, crosswalkPts, buildingOBBs, pendingByCat, catFolders, counter, batchLimit)
		placeLegacyTrafficLights(
			crosswalks,
			roadSegs,
			roadOBBs,
			buildingOBBs,
			occupiedSidewalkPts,
			pendingByCat,
			catFolders,
			counter,
			batchLimit
		)
	end

	placeSidewalkFurnitureAndBushes(
		roadGraph,
		roadSegs,
		sidewalkSegs,
		roadOBBs,
		buildingOBBs,
		crosswalkPts,
		occupiedSidewalkPts,
		parkTreePts,
		pendingByCat,
		catFolders,
		counter,
		batchLimit
	)

	flushAllPending(pendingByCat, catFolders)
	model:SetAttribute("IFSulReady", true)

	return model, n, roadGraph
end

return CityTileCodec
