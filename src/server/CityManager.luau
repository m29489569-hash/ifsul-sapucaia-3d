--!strict
-- Gerenciador unificado de streaming e carregamento sob demanda dos tiles das cidades (Sapucaia, São Leopoldo e Portão).

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local Workspace = game:GetService("Workspace")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local Config = require(IFSulFolder:WaitForChild("Config"))
local CityStyle = require(IFSulFolder:WaitForChild("CityStyle"))
local RoadGraph = require(IFSulFolder:WaitForChild("RoadGraph"))
local CityTileCodec = require(script.Parent:WaitForChild("CityTileCodec"))
local RoadGraphManager = require(script.Parent:WaitForChild("RoadGraphManager"))

export type TileMeta = {
	key: string,
	tx: number?,
	tz: number?,
	center_x_studs: number,
	center_z_studs: number,
	parts: number,
}

export type CityEntry = {
	name: string,
	folder: Folder,
	tilesFolder: Folder,
	tiles: { TileMeta },
	metaByKey: { [string]: TileMeta },
	loaded: { [string]: Model },
	loading: { [string]: boolean },
}

type TileLookupRef = {
	entry: CityEntry,
	meta: TileMeta,
}

type LoadCandidate = {
	ref: TileLookupRef,
	dist: number,
}

type UnloadItem = {
	entry: CityEntry,
	key: string,
	model: Model,
}

local CityManager = {}

local TILE_SIZE_M = 500
local TELEPORT_PIN_SECONDS = 15

local initialized = false
local cities: { CityEntry } = {}
local tilesByCoord: { [string]: { TileLookupRef } } = {}
local protectedUntil: { [string]: number } = {}
local streamBudget: CityTileCodec.YieldBudget = { count = 0 }

local function tileUid(cityName: string, tileKey: string): string
	return cityName .. ":" .. tileKey
end

local function parseTileCoords(meta: TileMeta): (number, number)
	if typeof(meta.tx) == "number" and typeof(meta.tz) == "number" then
		return meta.tx, meta.tz
	end
	local sx, sz = string.match(meta.key, "^(-?%d+)_(-?%d+)$")
	if sx and sz then
		return tonumber(sx) or 0, tonumber(sz) or 0
	end
	return math.floor((meta.center_x_studs * Config.METERS_PER_STUD) / TILE_SIZE_M),
		math.floor((meta.center_z_studs * Config.METERS_PER_STUD) / TILE_SIZE_M)
end

local function ensureInitialized()
	if initialized then
		return
	end
	initialized = true
	RoadGraphManager.Init()

	local cityRoot = Workspace:FindFirstChild("IFSul_City") :: Folder?
	if not cityRoot then
		cityRoot = Instance.new("Folder")
		cityRoot.Name = "IFSul_City"
		cityRoot.Parent = Workspace
	end

	local storageRoot = ServerStorage:FindFirstChild("IFSulCity")
	if not storageRoot then
		return
	end

	for _, cityStorage in ipairs(storageRoot:GetChildren()) do
		local indexVal = cityStorage:FindFirstChild("Index")
		local tilesFolder = cityStorage:FindFirstChild("Tiles")
		if indexVal and indexVal:IsA("StringValue") and tilesFolder and tilesFolder:IsA("Folder") then
			local ok, decoded = pcall(HttpService.JSONDecode, HttpService, indexVal.Value)
			if ok and type(decoded) == "table" and type(decoded.tiles) == "table" then
				if type(decoded.tile_size_m) == "number" and decoded.tile_size_m > 0 then
					TILE_SIZE_M = decoded.tile_size_m
				end

				local wsFolder = (cityRoot :: Folder):FindFirstChild(cityStorage.Name) :: Folder?
				if not wsFolder then
					wsFolder = Instance.new("Folder")
					wsFolder.Name = cityStorage.Name
					wsFolder.Parent = cityRoot
				end

				-- Tiles persistidos no place (de sessões de edição) não possuem grafo viário registrado.
				-- Remove-os para que o streaming os reconstrua com o grafo IFC3 + props de tráfego atuais.
				local loaded: { [string]: Model } = {}
				for _, child in ipairs((wsFolder :: Folder):GetChildren()) do
					if child:IsA("Model") then
						child:Destroy()
					end
				end

				local entry: CityEntry = {
					name = cityStorage.Name,
					folder = wsFolder :: Folder,
					tilesFolder = tilesFolder,
					tiles = decoded.tiles :: { TileMeta },
					metaByKey = {},
					loaded = loaded,
					loading = {},
				}
				table.insert(cities, entry)

				for _, meta in ipairs(entry.tiles) do
					entry.metaByKey[meta.key] = meta
					local tx, tz = parseTileCoords(meta)
					local coordKey = tostring(tx) .. "_" .. tostring(tz)
					local list = tilesByCoord[coordKey]
					if not list then
						list = {}
						tilesByCoord[coordKey] = list
					end
					table.insert(list, {
						entry = entry,
						meta = meta,
					})
				end
			end
		end
	end
end

local function loadSingleTile(entry: CityEntry, meta: TileMeta, budget: CityTileCodec.YieldBudget): Model?
	if entry.loaded[meta.key] then
		return entry.loaded[meta.key]
	end
	if entry.loading[meta.key] then
		while entry.loading[meta.key] do
			task.wait()
		end
		return entry.loaded[meta.key]
	end

	local tileVal = entry.tilesFolder:FindFirstChild(meta.key)
	if not (tileVal and tileVal:IsA("StringValue") and tileVal.Value ~= "") then
		return nil
	end

	entry.loading[meta.key] = true
	local ok, modelOrErr, _partCount, tileGraph =
		pcall(CityTileCodec.DecodeAndBuildTile, entry.folder, meta.key, tileVal.Value, budget)
	entry.loading[meta.key] = nil

	if ok and typeof(modelOrErr) == "Instance" and modelOrErr:IsA("Model") then
		entry.loaded[meta.key] = modelOrErr
		if type(tileGraph) == "table" then
			RoadGraphManager.RegisterTile(entry.name, meta.key, tileGraph :: RoadGraph.TileRoadGraph)
		end
		return modelOrErr
	else
		warn("[CityManager] Falha ao decodificar tile", entry.name, meta.key, modelOrErr)
		return nil
	end
end

local function minPlanarDistance(x: number, z: number, positions: { Vector3 }): number
	local best = math.huge
	for _, p in ipairs(positions) do
		local dx = p.X - x
		local dz = p.Z - z
		local d = math.sqrt(dx * dx + dz * dz)
		if d < best then
			best = d
		end
	end
	return best
end

function CityManager.Init()
	ensureInitialized()
end

function CityManager.GetCities(): { CityEntry }
	ensureInitialized()
	return cities
end

-- Executa um passo de streaming e retorna quantos tiles candidatos ficaram pendentes.
function CityManager.StepStreaming(positions: { Vector3 }): number
	ensureInitialized()
	if #cities == 0 then
		return 0
	end

	local loadR = CityStyle.LoadRadiusStuds
	local unloadR = CityStyle.UnloadRadiusStuds
	local now = os.clock()

	-- 1) Descarga: itera apenas os tiles ativos e devolve suas parts ao pool.
	local toUnload: { UnloadItem } = {}
	for _, entry in ipairs(cities) do
		for key, model in pairs(entry.loaded) do
			if not entry.loading[key] then
				local meta = entry.metaByKey[key]
				local d = if meta
					then minPlanarDistance(meta.center_x_studs, meta.center_z_studs, positions)
					else math.huge
				if d > unloadR then
					local uid = tileUid(entry.name, key)
					local pinnedUntil = protectedUntil[uid]
					if not pinnedUntil or now >= pinnedUntil then
						protectedUntil[uid] = nil
						table.insert(toUnload, { entry = entry, key = key, model = model })
					end
				end
			end
		end
	end
	for _, item in ipairs(toUnload) do
		if item.entry.loaded[item.key] == item.model then
			item.entry.loaded[item.key] = nil
			RoadGraphManager.UnregisterTile(item.entry.name, item.key)
			CityTileCodec.ReleaseModel(item.model, streamBudget)
		end
	end

	-- 2) Carga: consulta apenas as células (tx, tz) dentro do raio via grid espacial.
	local loadM = CityStyle.LoadRadiusMeters
	local mps = Config.METERS_PER_STUD
	local candidates: { LoadCandidate } = {}
	local seen: { [string]: boolean } = {}
	for _, p in ipairs(positions) do
		local xM = p.X * mps
		local zM = p.Z * mps
		local tx0 = math.floor((xM - loadM) / TILE_SIZE_M)
		local tx1 = math.floor((xM + loadM) / TILE_SIZE_M)
		local tz0 = math.floor((zM - loadM) / TILE_SIZE_M)
		local tz1 = math.floor((zM + loadM) / TILE_SIZE_M)
		for tx = tx0, tx1 do
			for tz = tz0, tz1 do
				local refs = tilesByCoord[tostring(tx) .. "_" .. tostring(tz)]
				if refs then
					for _, ref in ipairs(refs) do
						local e = ref.entry
						local key = ref.meta.key
						if not e.loaded[key] and not e.loading[key] then
							local uid = tileUid(e.name, key)
							if not seen[uid] then
								seen[uid] = true
								local d = minPlanarDistance(ref.meta.center_x_studs, ref.meta.center_z_studs, positions)
								if d <= loadR then
									table.insert(candidates, { ref = ref, dist = d })
								end
							end
						end
					end
				end
			end
		end
	end

	-- 3) Prioridade de dentro para fora + orçamento de tiles por ciclo.
	table.sort(candidates, function(a: LoadCandidate, b: LoadCandidate): boolean
		return a.dist < b.dist
	end)

	local maxPerStep = math.max(1, CityStyle.MaxTilesPerStep)
	local started = 0
	for _, c in ipairs(candidates) do
		if started >= maxPerStep then
			break
		end
		local e = c.ref.entry
		local meta = c.ref.meta
		if not e.loaded[meta.key] and not e.loading[meta.key] then
			loadSingleTile(e, meta, streamBudget)
			started += 1
		end
	end

	return math.max(0, #candidates - started)
end

function CityManager.IsValidDestinationMeters(xM: number, zM: number): (boolean, string?)
	ensureInitialized()

	if xM >= -280 and xM <= 280 and zM >= -370 and zM <= 370 then
		return true, "sapucaia"
	end

	local tx = math.floor(xM / TILE_SIZE_M)
	local tz = math.floor(zM / TILE_SIZE_M)
	local directList = tilesByCoord[tostring(tx) .. "_" .. tostring(tz)]
	if directList and #directList > 0 then
		local bestEntry = directList[1]
		for i = 2, #directList do
			if directList[i].meta.parts > bestEntry.meta.parts then
				bestEntry = directList[i]
			end
		end
		return true, bestEntry.entry.name
	end

	-- Tolerância na borda municipal (~200 m para cliques próximos ao contorno simplificado)
	local bestDist = math.huge
	local bestCity: string? = nil
	for dx = -1, 1 do
		for dz = -1, 1 do
			local refs = tilesByCoord[tostring(tx + dx) .. "_" .. tostring(tz + dz)]
			if refs then
				for _, ref in ipairs(refs) do
					local cxM = ref.meta.center_x_studs * Config.METERS_PER_STUD
					local czM = ref.meta.center_z_studs * Config.METERS_PER_STUD
					local d = math.sqrt((xM - cxM) ^ 2 + (zM - czM) ^ 2)
					if d <= 450 and d < bestDist then
						bestDist = d
						bestCity = ref.entry.name
					end
				end
			end
		end
	end

	if bestCity then
		return true, bestCity
	end
	return false, nil
end

function CityManager.EnsureAreaLoadedMeters(xM: number, zM: number)
	ensureInitialized()

	local tx = math.floor(xM / TILE_SIZE_M)
	local tz = math.floor(zM / TILE_SIZE_M)
	local pinUntil = os.clock() + TELEPORT_PIN_SECONDS
	local immediateBudget: CityTileCodec.YieldBudget = {
		count = 0,
		maxMs = CityStyle.TeleportDecodeMsPerFrame,
	}

	type Target = { refs: { TileLookupRef }, order: number }
	local targets: { Target } = {}
	for dx = -1, 1 do
		for dz = -1, 1 do
			local ntx = tx + dx
			local ntz = tz + dz
			local minX = ntx * TILE_SIZE_M
			local maxX = minX + TILE_SIZE_M
			local minZ = ntz * TILE_SIZE_M
			local maxZ = minZ + TILE_SIZE_M
			local clampX = math.clamp(xM, minX, maxX)
			local clampZ = math.clamp(zM, minZ, maxZ)
			local edgeDist = math.sqrt((xM - clampX) ^ 2 + (zM - clampZ) ^ 2)
			if edgeDist <= 150 then
				local refs = tilesByCoord[tostring(ntx) .. "_" .. tostring(ntz)]
				if refs then
					-- Tile central sempre primeiro (order = -1), vizinhos pela distância à borda.
					local order = if dx == 0 and dz == 0 then -1 else edgeDist
					table.insert(targets, { refs = refs, order = order })
				end
			end
		end
	end

	table.sort(targets, function(a: Target, b: Target): boolean
		return a.order < b.order
	end)

	-- Fixa todos antes de carregar para que o streaming não os descarregue no meio do processo.
	for _, t in ipairs(targets) do
		for _, ref in ipairs(t.refs) do
			protectedUntil[tileUid(ref.entry.name, ref.meta.key)] = pinUntil
		end
	end
	for _, t in ipairs(targets) do
		for _, ref in ipairs(t.refs) do
			loadSingleTile(ref.entry, ref.meta, immediateBudget)
		end
	end
end

local function isInsideBuildingsFolder(inst: Instance?): boolean
	local cur: Instance? = inst
	while cur and cur ~= Workspace do
		if cur.Name == "Buildings" then
			return true
		end
		cur = cur.Parent
	end
	return false
end

local function buildRaycastParams(excludeInst: Instance?): RaycastParams
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local ignore: { Instance } = {}
	if excludeInst then
		table.insert(ignore, excludeInst)
	end
	for _, p in ipairs(Players:GetPlayers()) do
		if p.Character then
			table.insert(ignore, p.Character)
		end
	end
	local campus = Workspace:FindFirstChild("IFSul_Campus")
	if campus then
		local signage = campus:FindFirstChild("Signage")
		if signage then
			table.insert(ignore, signage)
		end
	end
	local perim = Workspace:FindFirstChild("IFSul_SurvivalPerimeter")
	if perim then
		table.insert(ignore, perim)
	end
	params.FilterDescendantsInstances = ignore
	params.IgnoreWater = true
	return params
end

local function raycastGround(xStuds: number, zStuds: number, params: RaycastParams): (number?, Instance?)
	local res = Workspace:Raycast(Vector3.new(xStuds, 650, zStuds), Vector3.new(0, -1350, 0), params)
	if res then
		return res.Position.Y, res.Instance
	end
	return nil, nil
end

local function closestPointOnRoadPart(part: BasePart, xStuds: number, zStuds: number): (number, number, number)
	local localPt = part.CFrame:PointToObjectSpace(Vector3.new(xStuds, part.Position.Y, zStuds))
	local cx: number
	local cz: number
	if part:IsA("Part") and part.Shape == Enum.PartType.Cylinder then
		local radius = math.max(0.5, math.min(part.Size.Y, part.Size.Z) * 0.35)
		local r = math.sqrt(localPt.Y * localPt.Y + localPt.Z * localPt.Z)
		if r > radius and r > 1e-4 then
			local scale = radius / r
			localPt = Vector3.new(0, localPt.Y * scale, localPt.Z * scale)
		else
			localPt = Vector3.new(0, localPt.Y, localPt.Z)
		end
		local wp = part.CFrame:PointToWorldSpace(localPt)
		cx, cz = wp.X, wp.Z
	else
		local hx = math.max(0.5, part.Size.X * 0.35)
		local hz = math.max(0.5, part.Size.Z * 0.35)
		local clamped = Vector3.new(math.clamp(localPt.X, -hx, hx), 0, math.clamp(localPt.Z, -hz, hz))
		local wp = part.CFrame:PointToWorldSpace(clamped)
		cx, cz = wp.X, wp.Z
	end
	local distSq = (cx - xStuds) ^ 2 + (cz - zStuds) ^ 2
	return cx, cz, distSq
end

local function findNearestCityRoadPoint(xStuds: number, zStuds: number, maxRadiusStuds: number): (number?, number?)
	local xM = xStuds * Config.METERS_PER_STUD
	local zM = zStuds * Config.METERS_PER_STUD
	local tx = math.floor(xM / TILE_SIZE_M)
	local tz = math.floor(zM / TILE_SIZE_M)

	local bestDistSq = maxRadiusStuds * maxRadiusStuds
	local bestX: number? = nil
	local bestZ: number? = nil

	for _, categoryName in ipairs({ "Roads", "Sidewalks" }) do
		for dx = -1, 1 do
			for dz = -1, 1 do
				local refs = tilesByCoord[tostring(tx + dx) .. "_" .. tostring(tz + dz)]
				if refs then
					for _, ref in ipairs(refs) do
						local model = ref.entry.loaded[ref.meta.key]
						if model then
							local folder = model:FindFirstChild(categoryName)
							if folder then
								for _, child in ipairs(folder:GetChildren()) do
									if child:IsA("BasePart") and child.CanCollide then
										local px, pz, dSq = closestPointOnRoadPart(child, xStuds, zStuds)
										if dSq < bestDistSq then
											bestDistSq = dSq
											bestX = px
											bestZ = pz
										end
									end
								end
							end
						end
					end
				end
			end
		end
		if bestX and bestZ then
			return bestX, bestZ
		end
	end

	return nil, nil
end

function CityManager.ResolveSafeLanding(
	xM: number,
	zM: number,
	preferRoad: boolean,
	excludeInst: Instance?
): Vector3
	ensureInitialized()

	local xStuds = xM * Config.STUDS_PER_METER
	local zStuds = zM * Config.STUDS_PER_METER
	local params = buildRaycastParams(excludeInst)

	local groundY, hitInst = raycastGround(xStuds, zStuds, params)
	local hitBuilding = isInsideBuildingsFolder(hitInst)

	if hitBuilding or preferRoad or groundY == nil then
		local searchRadiusStuds = if hitBuilding then 260 * Config.STUDS_PER_METER else 95 * Config.STUDS_PER_METER
		local resolved = false
		local graphHit = RoadGraphManager.FindNearestEdgeXZ(xStuds, zStuds, searchRadiusStuds)
		if graphHit then
			local checkY, checkInst = raycastGround(graphHit.pointX, graphHit.pointZ, params)
			if not isInsideBuildingsFolder(checkInst) then
				xStuds = graphHit.pointX
				zStuds = graphHit.pointZ
				groundY = checkY
				hitBuilding = false
				resolved = true
			end
		end
		if not resolved then
			local rx, rz = findNearestCityRoadPoint(xStuds, zStuds, searchRadiusStuds)
			if rx and rz then
				local checkY, checkInst = raycastGround(rx, rz, params)
				if not isInsideBuildingsFolder(checkInst) then
					xStuds = rx
					zStuds = rz
					groundY = checkY
					hitBuilding = false
				end
			end
		end
	end

	if hitBuilding then
		-- Último recurso para não nascer preso sobre edifício do câmpus
		if math.abs(xM) <= 280 and math.abs(zM) <= 370 then
			return Config.SpawnPosition
		end
		groundY = (groundY or 0) + 1.5
	end

	return Vector3.new(xStuds, (groundY or 0.5) + 3.5, zStuds)
end

return CityManager
