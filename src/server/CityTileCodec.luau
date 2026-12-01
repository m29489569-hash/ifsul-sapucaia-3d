--!strict
-- Decodificador do formato binario IFC2 (SoA + Zstd + Base64) por tile de 500m.
-- Inclui pool de Parts/WedgeParts/Models prontos do Roblox e orçamento de tempo por frame.

local EncodingService = game:GetService("EncodingService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local CityStyle = require(ReplicatedStorage:WaitForChild("IFSul"):WaitForChild("CityStyle"))

local CityTileCodec = {}

local PART_BLOCK = 1
local PART_CYLINDER = 2
local PART_WEDGE = 5

local MAT_GRASS = 3
local MAT_METAL = 6
local MAT_WOOD = 8
local MAT_NEON = 9

local CAT_GROUND = 1
local CAT_ROADS = 2

local FLAG_COLLIDE = 1
local FLAG_SHADOW = 2
local FLAG_CAN_QUERY = 4

local ROT_CYLINDER = CFrame.Angles(0, 0, math.pi * 0.5)
local TWO_PI = math.pi * 2
local TIME_CHECK_EVERY = 32

local STREET_TREE_SCALES = {
	{ tag = "s1", factor = 0.92 },
	{ tag = "s2", factor = 1.04 },
}
local PARK_TREE_SCALES = {
	{ tag = "p1", factor = 0.85 },
	{ tag = "p2", factor = 1.00 },
	{ tag = "p3", factor = 1.18 },
}

export type YieldBudget = {
	count: number,
	frameStart: number?,
	maxMs: number?,
}

-- ===================== Catálogo de modelos prontos =====================

type AssetCatalog = {
	loaded: boolean,
	primaryLamp: Model?,
	streetlights: { Model },
	streetTrees: { Model },
	parkTrees: { Model },
}

local catalog: AssetCatalog = {
	loaded = false,
	primaryLamp = nil,
	streetlights = {},
	streetTrees = {},
	parkTrees = {},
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

				counter.count += 1
				i += 2
				if counter.count >= batchLimit or (counter.count % TIME_CHECK_EVERY == 0 and frameBudgetExceeded(counter)) then
					for cid, bkt in pairs(pendingByCat) do
						if #bkt > 0 then
							flushBucketToFolder(bkt, catFolders[cid] or catFolders[4])
						end
					end
					yieldFrame(counter)
				end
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

					counter.count += 1
					i += 2
					if counter.count >= batchLimit or (counter.count % TIME_CHECK_EVERY == 0 and frameBudgetExceeded(counter)) then
						for cid, bkt in pairs(pendingByCat) do
							if #bkt > 0 then
								flushBucketToFolder(bkt, catFolders[cid] or catFolders[4])
							end
						end
						yieldFrame(counter)
					end
					continue
				end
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

		if
			counter.count >= batchLimit
			or (counter.count % TIME_CHECK_EVERY == 0 and frameBudgetExceeded(counter))
		then
			for cid, bkt in pairs(pendingByCat) do
				if #bkt > 0 then
					flushBucketToFolder(bkt, catFolders[cid] or catFolders[4])
				end
			end
			yieldFrame(counter)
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