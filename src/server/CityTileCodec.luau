--!strict
-- Decodificador do formato binario IFC2 (SoA + Zstd + Base64) por tile de 500m.
-- Inclui pool de Parts/WedgeParts reutilizáveis e orçamento de tempo por frame.

local EncodingService = game:GetService("EncodingService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CityStyle = require(ReplicatedStorage:WaitForChild("IFSul"):WaitForChild("CityStyle"))

local CityTileCodec = {}

local PART_CYLINDER = 2
local PART_WEDGE = 5

local FLAG_COLLIDE = 1
local FLAG_SHADOW = 2
local FLAG_CAN_QUERY = 4

local ROT_CYLINDER = CFrame.Angles(0, 0, math.pi * 0.5)
local TWO_PI = math.pi * 2
local TIME_CHECK_EVERY = 32

export type YieldBudget = {
	count: number,
	frameStart: number?,
	maxMs: number?,
}

-- ===================== Pool de instâncias =====================

local partPool: { Part } = {}
local wedgePool: { WedgePart } = {}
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

local function resetPooled(part: BasePart)
	part.Parent = nil
	part:ClearAllChildren() -- remove SpecialMesh de copas de árvores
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

local function flushBucketToFolder(bucket: { BasePart }, targetFolder: Folder)
	for _, part in ipairs(bucket) do
		part.Parent = targetFolder
	end
	table.clear(bucket)
end

function CityTileCodec.GetPoolStats(): { [string]: number }
	return {
		parts = #partPool,
		wedges = #wedgePool,
		created = poolStats.created,
		reused = poolStats.reused,
		released = poolStats.released,
		discarded = poolStats.discarded,
	}
end

-- Devolve as parts de um tile ao pool (até o limite) e destrói o Model vazio.
function CityTileCodec.ReleaseModel(model: Model, budget: YieldBudget?)
	local counter: YieldBudget = budget or { count = 0 }
	counter.frameStart = os.clock()

	-- Remove do Workspace de uma vez (uma única operação de replicação).
	model.Parent = nil

	local maxParts = CityStyle.PoolMaxParts
	local maxWedges = CityStyle.PoolMaxWedges
	local descendants = model:GetDescendants()
	for i, inst in ipairs(descendants) do
		local cls = inst.ClassName
		if cls == "Part" then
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
		if i % 256 == 0 and frameBudgetExceeded(counter) then
			yieldFrame(counter)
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
	local pendingByCat: { [number]: { BasePart } } = {
		[1] = {},
		[2] = {},
		[3] = {},
		[4] = {},
	}

	local materials = CityStyle.Materials

	for i = 0, n - 1 do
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

		local isGroundGrass = catId == 1 and matId == 3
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
