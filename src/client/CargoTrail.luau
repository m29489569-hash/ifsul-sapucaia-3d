--!strict
-- Rastro no chão até o ponto de coleta mais próximo, enquanto houver captura nas costas.
-- Segue as ruas do grafo que o tráfego já recebe do servidor (TrafficGraph); onde não há grafo
-- (fora do raio recebido ou sem ruas por perto), segue em linha reta.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local RoutePath = require(IFSulFolder:WaitForChild("RoutePath"))
local SafeZones = require(IFSulFolder:WaitForChild("SafeZones"))
local RunState = require(script.Parent:WaitForChild("RunState"))
local TrafficGraph = require(script.Parent:WaitForChild("TrafficGraph"))
local UiKit = require(script.Parent:WaitForChild("UiKit"))

local CargoTrail = {}

local FLAT = Vector3.new(1, 0, 1)
local SPACING = 15 -- studs entre uma seta e outra
local COUNT = 46 -- cobre uns 690 studs, 2 s à velocidade máxima
local START = 9 -- a primeira seta nasce logo à frente do jogador
local FLOW = 26 -- velocidade com que as setas correm para o destino
local HEIGHT = 0.55
local JOIN_DISTANCE = 220 -- distância máxima até a rua para usar o grafo
local OFF_ROAD_COST = 1.6 -- cortar caminho por fora da rua "custa" mais
local REROUTE_SECONDS = 0.6
local SWITCH_RATIO = 0.85 -- só troca de estação se a nova estiver bem mais perto

local player = Players.LocalPlayer
local station: SafeZones.Station? = nil
local path: RoutePath.Path? = nil

-- ===================== Destino =====================

-- Estação atual do rastro, sem ficar alternando quando duas estão à mesma distância
function CargoTrail.Target(here: Vector3): (SafeZones.Station, number)
	local nearest, distance = SafeZones.Nearest(here)
	local current = station
	if current and current ~= nearest then
		local d = ((current.cframe.Position - here) * FLAT).Magnitude
		if distance > d * SWITCH_RATIO then
			return current, d
		end
	end
	station = nearest
	return nearest, distance
end

-- ===================== Rota =====================

type Link = { to: string, edge: TrafficGraph.Edge, forward: boolean }
type Hit = { edge: TrafficGraph.Edge, segment: number, point: Vector3, along: number, distance: number }

local links: { [string]: { Link } } = {}
local linksSequence = -1

local function refreshLinks()
	if linksSequence == TrafficGraph.sequence then
		return
	end
	linksSequence = TrafficGraph.sequence
	table.clear(links)
	local function add(from: string, link: Link)
		local list = links[from]
		if not list then
			list = {}
			links[from] = list
		end
		table.insert(list, link)
	end
	-- A pé vale a contramão
	for _, edge in pairs(TrafficGraph.edges) do
		add(edge.from, { to = edge.to, edge = edge, forward = true })
		add(edge.to, { to = edge.from, edge = edge, forward = false })
	end
end

local function nearestEdge(position: Vector3): Hit?
	local best: Hit? = nil
	local bestDistance = JOIN_DISTANCE
	local p = position * FLAT
	for _, edge in pairs(TrafficGraph.edges) do
		local along = 0
		for i = 1, #edge.pts - 1 do
			local a, b = edge.pts[i] * FLAT, edge.pts[i + 1] * FLAT
			local ab = b - a
			local length = ab.Magnitude
			if length > 0.01 then
				local t = math.clamp((p - a):Dot(ab) / (length * length), 0, 1)
				local point = a + ab * t
				local d = (p - point).Magnitude
				if d < bestDistance then
					bestDistance = d
					best = { edge = edge, segment = i, point = point, along = along + length * t, distance = d }
				end
			end
			along += length
		end
	end
	return best
end

-- Fila de prioridade mínima
type Item = { key: string, cost: number }
local function heapPush(heap: { Item }, item: Item)
	local i = #heap + 1
	heap[i] = item
	while i > 1 do
		local parent = i // 2
		if heap[parent].cost <= item.cost then
			break
		end
		heap[i] = heap[parent]
		i = parent
	end
	heap[i] = item
end
local function heapPop(heap: { Item }): Item
	local top = heap[1]
	local last = table.remove(heap) :: Item
	local n = #heap
	if n > 0 then
		local i = 1
		while true do
			local child = i * 2
			if child > n then
				break
			end
			if child < n and heap[child + 1].cost < heap[child].cost then
				child += 1
			end
			if heap[child].cost >= last.cost then
				break
			end
			heap[i] = heap[child]
			i = child
		end
		heap[i] = last
	end
	return top
end

local function findPoints(from: Vector3, goal: Vector3): { Vector3 }
	from *= FLAT
	goal *= FLAT
	local direct = { from, goal }
	refreshLinks()
	local start = nearestEdge(from)
	if not start then
		return direct
	end
	local finish = nearestEdge(goal)
	if finish and finish.edge == start.edge then
		local points = { from, start.point }
		local step = if finish.along >= start.along then 1 else -1
		local first = if step == 1 then start.segment + 1 else start.segment
		local last = if step == 1 then finish.segment else finish.segment + 1
		for i = first, last, step do
			table.insert(points, start.edge.pts[i] * FLAT)
		end
		table.insert(points, finish.point)
		table.insert(points, goal)
		return points
	end

	local cost: { [string]: number } = { [start.edge.from] = start.along }
	local previous: { [string]: { from: string, link: Link } } = {}
	local done: { [string]: boolean } = {}
	local heap: { Item } = {}
	local toEnd = math.max(0, start.edge.lengthStuds - start.along)
	cost[start.edge.to] = math.min(cost[start.edge.to] or math.huge, toEnd)
	heapPush(heap, { key = start.edge.from, cost = cost[start.edge.from] })
	heapPush(heap, { key = start.edge.to, cost = cost[start.edge.to] })

	-- Melhor saída da rua: pela rua da estação ou, com ela fora do grafo, pelo cruzamento mais bem colocado
	local bestKey: string? = nil
	local bestCost = (goal - from).Magnitude * OFF_ROAD_COST * 1.4
	local bestByEdge = false
	while #heap > 0 do
		local item = heapPop(heap)
		if item.cost >= bestCost then
			break
		end
		local key = item.key
		if not done[key] then
			done[key] = true
			for _, link in ipairs(links[key] or {}) do
				local pts = link.edge.pts
				if finish and link.edge == finish.edge then
					local along = if link.forward then finish.along else math.max(0, link.edge.lengthStuds - finish.along)
					local total = item.cost + along
					if total < bestCost then
						bestKey, bestCost, bestByEdge = key, total, true
					end
				elseif not finish then
					local at = pts[if link.forward then 1 else #pts] * FLAT
					local total = item.cost + (goal - at).Magnitude * OFF_ROAD_COST
					if total < bestCost then
						bestKey, bestCost, bestByEdge = key, total, false
					end
				end
				local nextCost = item.cost + link.edge.lengthStuds
				if not done[link.to] and nextCost < (cost[link.to] or math.huge) then
					cost[link.to] = nextCost
					previous[link.to] = { from = key, link = link }
					heapPush(heap, { key = link.to, cost = nextCost })
				end
			end
		end
	end
	if not bestKey then
		return direct
	end

	-- Volta do fim para o começo e monta a polilinha
	local chain: { Link } = {}
	local key: string = bestKey
	while previous[key] do
		table.insert(chain, 1, previous[key].link)
		key = previous[key].from
	end
	local points = { from, start.point }
	if key == start.edge.to and (key ~= start.edge.from or toEnd < start.along) then
		for i = start.segment + 1, #start.edge.pts do
			table.insert(points, start.edge.pts[i] * FLAT)
		end
	else
		for i = start.segment, 1, -1 do
			table.insert(points, start.edge.pts[i] * FLAT)
		end
	end
	for _, link in ipairs(chain) do
		local pts = link.edge.pts
		for i = 2, #pts do
			table.insert(points, pts[if link.forward then i else #pts + 1 - i] * FLAT)
		end
	end
	if bestByEdge and finish then
		local pts = finish.edge.pts
		if bestKey == finish.edge.from then
			for i = 2, finish.segment do
				table.insert(points, pts[i] * FLAT)
			end
		else
			for i = #pts - 1, finish.segment + 1, -1 do
				table.insert(points, pts[i] * FLAT)
			end
		end
		table.insert(points, finish.point)
	end
	table.insert(points, goal)
	return points
end

-- Sem pontos repetidos, que deixariam setas sem direção
local function buildPath(from: Vector3, goal: Vector3): RoutePath.Path
	local clean: { Vector3 } = {}
	for _, point in ipairs(findPoints(from, goal)) do
		if #clean == 0 or (point - clean[#clean]).Magnitude > 1 then
			table.insert(clean, point)
		end
	end
	return RoutePath.New(clean)
end

-- Quanto da rota o jogador já percorreu (procura só no trecho à frente)
local function progressOn(route: RoutePath.Path, position: Vector3): number
	local p = position * FLAT
	local best, bestDistance = 0, math.huge
	for i = 1, #route.points - 1 do
		if route.cumulative[i] > 700 then
			break
		end
		local a, b = route.points[i], route.points[i + 1]
		local ab = b - a
		local t = math.clamp((p - a):Dot(ab) / ab:Dot(ab), 0, 1)
		local d = (p - (a + ab * t)).Magnitude
		if d < bestDistance - 0.5 then
			bestDistance = d
			best = route.cumulative[i] + ab.Magnitude * t
		end
	end
	return best
end

-- ===================== Setas =====================

local folder = Instance.new("Folder")
folder.Name = "IFSul_CargoTrail"
local parts: { BasePart } = {}
local frames: { CFrame } = {}
local HIDDEN = CFrame.new(0, -500, 0)
local shownColor: Color3? = nil

local function createParts()
	for i = 1, COUNT * 2 do
		local part = Instance.new("Part")
		part.Name = "Chevron"
		part.Size = Vector3.new(1.7, 0.12, 5.4)
		part.Material = Enum.Material.Neon
		part.Transparency = 0.1
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = false
		part.CFrame = HIDDEN
		part.Parent = folder
		parts[i] = part
		frames[i] = HIDDEN
	end
end

local LEFT = CFrame.new(-1.6, 0, 0) * CFrame.Angles(0, math.rad(-42), 0)
local RIGHT = CFrame.new(1.6, 0, 0) * CFrame.Angles(0, math.rad(42), 0)

local function hide()
	path = nil
	folder.Parent = nil
end

local function draw(route: RoutePath.Path, here: Vector3)
	local from = progressOn(route, here) + START
	local count = if RunState.lite >= 2 then COUNT // 2 else COUNT
	-- Contada a partir do destino, a fileira não pula quando a rota é refeita
	local phase = (route.length - from - os.clock() * FLOW) % SPACING
	for i = 1, COUNT do
		local at = from + phase + (i - 1) * SPACING
		local a, b = HIDDEN, HIDDEN
		if i <= count and at < route.length then
			local position, direction = RoutePath.Sample(route, at)
			local base = CFrame.lookAlong(position + Vector3.new(0, HEIGHT, 0), direction)
			a, b = base * LEFT, base * RIGHT
		end
		frames[i * 2 - 1] = a
		frames[i * 2] = b
	end
	Workspace:BulkMoveTo(parts, frames, Enum.BulkMoveMode.FireCFrameChanged)
end

local nextRoute = 0
local function update()
	local character = player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	-- Durante o reboque quem guia é a criatura; em zona segura a captura já está sendo guardada
	if
		not root
		or not root:IsA("BasePart")
		or player:GetAttribute("Cargo") == nil
		or player:GetAttribute("SafeZone") ~= nil
		or RunState.tow ~= nil
	then
		if folder.Parent then
			hide()
		end
		if player:GetAttribute("Cargo") == nil then
			station = nil
		end
		return
	end
	local here = root.Position
	local now = os.clock()
	if not path or now >= nextRoute then
		nextRoute = now + REROUTE_SECONDS
		local target = CargoTrail.Target(here)
		path = buildPath(here, target.cframe.Position)
	end
	local chased = typeof(player:GetAttribute("ChaseSpeed")) == "number"
	local color = if chased then UiKit.Colors.Bad else UiKit.Colors.Good
	if color ~= shownColor then
		shownColor = color
		for _, part in ipairs(parts) do
			part.Color = color
		end
	end
	if not folder.Parent then
		folder.Parent = Workspace
	end
	draw(path :: RoutePath.Path, here)
end

function CargoTrail.Start()
	createParts()
	RunService:BindToRenderStep("LacoCargoTrail", Enum.RenderPriority.Camera.Value + 3, update)
end

return CargoTrail
