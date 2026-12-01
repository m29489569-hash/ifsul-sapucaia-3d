--!strict
-- Decodificador do formato binario IFC2 (SoA + Zstd + Base64) por tile de 500m.
-- Inclui catálogo de modelos prontos do Roblox (árvores, postes, carros estacionados,
-- semáforos, pontos de ônibus, bancos/lixeiras e arbustos), pool de reutilização e orçamento por frame.

local EncodingService = game:GetService("EncodingService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local CityStyle = require(ReplicatedStorage:WaitForChild("IFSul"):WaitForChild("CityStyle"))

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

-- Orçamentos máximos por tile para os 5 novos elementos urbanos
local MAX_PARKED_CARS_PER_TILE = 12
local MAX_TRAFFIC_LIGHTS_PER_TILE = 6
local MAX_BUS_STOPS_PER_TILE = 2
local MAX_BENCHES_PER_TILE = 6
local MAX_TRASH_BINS_PER_TILE = 8
local MAX_BUSHES_PER_TILE = 40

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

local function checkYield(
	counter: YieldBudget,
	batchLimit: number,
	pendingByCat: { [number]: { Instance } },
	catFolders: { [number]: Folder }
)
	if counter.count >= batchLimit or (counter.count % TIME_CHECK_EVERY == 0 and frameBudgetExceeded(counter)) then
		for cid, bkt in pairs(pendingByCat) do
			if #bkt > 0 then
				flushBucketToFolder(bkt, catFolders[cid] or catFolders[4])
			end
		end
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

-- ===================== Decodificação =====================

function CityTileCodec.DecodeAndBuildTile(
	cityFolder: Folder,
	tileKey: string,
	b64Payload: string,
	budget: YieldBudget?
): (Model, number)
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
	if magic ~= "IFC2" then
		error("CityTileCodec: magic invalido para tile " .. tileKey .. ": " .. magic)
	end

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

	local off = 20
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

	-- Âncoras espaciais coletadas durante o Passo 1 para posicionar os 5 novos elementos urbanos sem colisões
	local buildingOBBs: { OBB2D } = {}
	local roadOBBs: { OBB2D } = {}
	local roadSegs: { RoadSegInfo } = {}
	local roadEndPts: { Point2D } = {}
	local sidewalkSegs: { RoadSegInfo } = {}
	local laneStripePts: { Point2D } = {}
	local crosswalks: { CrosswalkInfo } = {}
	local parkTreePts: { Point2D } = {}
	local occupiedSidewalkPts: { Point2D } = {}

	local i = 0
	while i < n do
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

		-- Coleta geometria de referência (vias, calçadas, faixas, edifícios)
		if catId == CAT_BUILDINGS and pType == PART_BLOCK and bit32.band(flags, FLAG_DETAIL) == 0 and sy > 3.0 then
			table.insert(buildingOBBs, makeOBB(px, pz, sx, sz, yaw))
		elseif catId == CAT_ROADS and pType == PART_BLOCK and matId == MAT_ASPHALT and bit32.band(flags, FLAG_COLLIDE) ~= 0 then
			local dirX = math.sin(yaw)
			local dirZ = math.cos(yaw)
			table.insert(roadOBBs, makeOBB(px, pz, sx, sz, yaw))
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
		elseif catId == CAT_SIDEWALKS and pType == PART_BLOCK and matId == MAT_CONCRETE and sz >= 25.0 then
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
		elseif catId == CAT_ROADS and pType == PART_BLOCK and matId == MAT_SMOOTH_PLASTIC and cr == 245 and cg == 245 and cb == 240 then
			if bit32.band(flags, FLAG_DETAIL) ~= 0 then
				-- Barra de faixa de pedestre: agrega barras próximas num único crosswalk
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

		local color = Color3.fromRGB(cr, cg, cb)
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

	-- Marca segmentos de via que possuem faixa tracejada central (vias arteriais/coletoras)
	if #laneStripePts > 0 then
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

	-- ===================== Passo 2: 5 novos elementos urbanos prontos =====================

	local crosswalkPts: { Point2D } = {}
	for _, cw in ipairs(crosswalks) do
		table.insert(crosswalkPts, { x = cw.cx, z = cw.cz })
	end

	-- Elemento 1: Carros estacionados realistas (modelos do estacionamento do câmpus)
	local parkedCars = catalog.parkedCars
	local placedCarPts: { Point2D } = {}
	if #parkedCars > 0 then
		for _, seg in ipairs(roadSegs) do
			if #placedCarPts >= MAX_PARKED_CARS_PER_TILE then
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

	-- Elemento 2: Semáforos nos cruzamentos com faixa de pedestre
	local trafCant = catalog.trafficCantilever
	local trafPed = catalog.trafficPedestal
	local placedTrafficPts: { Point2D } = {}
	if trafCant or trafPed then
		for _, cw in ipairs(crosswalks) do
			if #placedTrafficPts >= MAX_TRAFFIC_LIGHTS_PER_TILE then
				break
			end
			if nearAnyPoint(cw.cx, cw.cz, placedTrafficPts, 140.0) then
				continue
			end
			-- Encontra a via conectada a esta faixa de pedestre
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
			-- Avenidas principais recebem semáforo em ~45% dos cruzamentos; vias médias em ~15%
			if (isArterial and (h % 100) < 45) or (not isArterial and (h % 100) < 15) then
				local tmpl = if isArterial and trafCant then trafCant elseif trafPed then trafPed else trafCant
				if not tmpl then
					continue
				end

				-- Direção entrando no cruzamento (oposta ao centro do segmento de rua)
				local toSegX = bestSeg.cx - cw.cx
				local toSegZ = bestSeg.cz - cw.cz
				local dot = toSegX * bestSeg.dirX + toSegZ * bestSeg.dirZ
				local awayX = if dot >= 0 then bestSeg.dirX else -bestSeg.dirX
				local awayZ = if dot >= 0 then bestSeg.dirZ else -bestSeg.dirZ
				local intoX = -awayX
				local intoZ = -awayZ
				-- Direita de quem entra no cruzamento: (into) x (0,1,0) = (-intoZ, 0, intoX)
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

	-- Elemento 3: Pontos de ônibus ao longo das calçadas de vias principais
	local busStops = catalog.busStops
	local placedBusPts: { Point2D } = {}
	if #busStops > 0 then
		for _, sw in ipairs(sidewalkSegs) do
			if #placedBusPts >= MAX_BUS_STOPS_PER_TILE then
				break
			end
			if sw.sz < 55.0 or nearAnyPoint(sw.cx, sw.cz, placedBusPts, 420.0) then
				continue
			end
			local h = hashCoord(sw.cx, sw.cz)
			if (h % 100) >= 24 then
				continue
			end

			-- Descobre de que lado da calçada está o asfalto (testa +right vs -right)
			local testDist = sw.sx * 0.5 + 6.0
			local roadOnPlus = pointHitsAnyOBB(sw.cx + sw.rightX * testDist, sw.cz + sw.rightZ * testDist, roadOBBs, 0.5)
			local roadOnMinus = pointHitsAnyOBB(sw.cx - sw.rightX * testDist, sw.cz - sw.rightZ * testDist, roadOBBs, 0.5)
			if roadOnPlus == roadOnMinus then
				continue
			end
			local toRoadX = if roadOnPlus then sw.rightX else -sw.rightX
			local toRoadZ = if roadOnPlus then sw.rightZ else -sw.rightZ

			-- Só coloca em vias suficientemente largas / arteriais
			local adjRoad: RoadSegInfo? = nil
			for _, seg in ipairs(roadSegs) do
				local dx = seg.cx - sw.cx
				local dz = seg.cz - sw.cz
				if dx * dx + dz * dz < 1600 and (seg.hasCenterline or seg.sx >= 26.0) then
					adjRoad = seg
					break
				end
			end
			if not adjRoad then
				continue
			end

			-- Encosta o abrigo na borda externa da calçada (oposta à pista), olhando para a pista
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

	-- Elemento 4: Bancos e lixeiras urbanas nas calçadas e parques
	local benchModel = catalog.benchModel
	local trashModel = catalog.trashBinModel
	local placedBenchPts: { Point2D } = {}
	local placedTrashPts: { Point2D } = {}
	if benchModel or trashModel then
		for _, sw in ipairs(sidewalkSegs) do
			if #placedBenchPts >= MAX_BENCHES_PER_TILE and #placedTrashPts >= MAX_TRASH_BINS_PER_TILE then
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

			-- Banco de calçada
			if benchModel and #placedBenchPts < MAX_BENCHES_PER_TILE and (h % 100) < 16 and not nearAnyPoint(sw.cx, sw.cz, placedBenchPts, 130.0) then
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
			elseif trashModel and #placedTrashPts < MAX_TRASH_BINS_PER_TILE and (h % 100) >= 16 and (h % 100) < 38 and not nearAnyPoint(sw.cx, sw.cz, placedTrashPts, 90.0) then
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

	-- Elemento 5: Arbustos e folhagem baixa ao redor das árvores em áreas verdes
	local bushes = catalog.bushes
	local placedBushes = 0
	if #bushes > 0 and #parkTreePts > 0 then
		for _, tp in ipairs(parkTreePts) do
			if placedBushes >= MAX_BUSHES_PER_TILE then
				break
			end
			local h = hashCoord(tp.x, tp.z)
			if (h % 100) < 55 then
				local countForTree = if (bit32.rshift(h, 5) % 3) == 0 then 2 else 1
				for bi = 1, countForTree do
					if placedBushes >= MAX_BUSHES_PER_TILE then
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

	for cid, bkt in pairs(pendingByCat) do
		if #bkt > 0 then
			flushBucketToFolder(bkt, catFolders[cid] or catFolders[4])
		end
	end

	return model, n
end

return CityTileCodec