--!strict
-- Rotas de fuga pelas ruas reais (grafo viário carregado) e pontos de aparição nas calçadas.

local RoadGraphManager = require(script.Parent:WaitForChild("RoadGraphManager"))

local RoadRoute = {}

local MAX_EDGES = 160
local STUDS_PER_METER = 1 / 0.28

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

-- Monta o caminho a partir de `origin`, preferindo se afastar na direção (awayX, awayZ).
-- Termina antes se chegar a uma rua sem saída ou ao limite da área carregada.
function RoadRoute.Build(origin: Vector3, awayX: number, awayZ: number, length: number, rng: Random): { Vector3 }?
	local hit = RoadGraphManager.FindNearestEdgeXZ(origin.X, origin.Z, 140)
	local current = if hit then RoadGraphManager.GetEdge(hit.edgeKey) else nil
	if not hit or not current then
		return nil
	end

	local points: { Vector3 } = { flat(origin) }
	local total = 0
	local function push(p: Vector3)
		local q = flat(p)
		local step = (q - points[#points]).Magnitude
		if step > 0.5 then
			table.insert(points, q)
			total += step
		end
	end

	push(Vector3.new(hit.pointX, 0, hit.pointZ))
	local forward = hit.dirX * awayX + hit.dirZ * awayZ >= 0
	local pts = current.edge.points
	if forward then
		for i = hit.segmentIndex + 1, #pts do
			push(pts[i])
		end
	else
		for i = hit.segmentIndex, 1, -1 do
			push(pts[i])
		end
	end
	local nodeKey = if forward then current.toNodeKey else current.fromNodeKey
	local visited: { [string]: boolean } = { [current.key] = true }

	for _ = 1, MAX_EDGES do
		if total >= length or #points < 2 then
			break
		end
		local heading = (points[#points] - points[#points - 1]).Unit
		local best: RoadGraphManager.ActiveRoadEdge? = nil
		local bestForward = true
		local bestScore = -math.huge
		for _, option in ipairs(RoadGraphManager.GetAdjacentEdges(nodeKey)) do
			local op = option.edge.points
			if not visited[option.key] and #op >= 2 then
				local goesForward = option.fromNodeKey == nodeKey
				local direction = if goesForward then op[2] - op[1] else op[#op - 1] - op[#op]
				direction = flat(direction)
				if direction.Magnitude > 0.01 then
					-- Seguir em frente vale mais; o sorteio cria curvas de vez em quando
					local straight = heading:Dot(direction.Unit)
					local score = straight + rng:NextNumber() * 1.1
					if straight > -0.7 and score > bestScore then
						best = option
						bestForward = goesForward
						bestScore = score
					end
				end
			end
		end
		if not best then
			break
		end
		visited[best.key] = true
		local op = best.edge.points
		if bestForward then
			for i = 1, #op do
				push(op[i])
			end
			nodeKey = best.toNodeKey
		else
			for i = #op, 1, -1 do
				push(op[i])
			end
			nodeKey = best.fromNodeKey
		end
	end

	return if #points >= 2 then points else nil
end

-- Sorteia um ponto na calçada de uma rua próxima. Devolve também o trecho escolhido.
function RoadRoute.RandomSidewalkSpot(
	around: Vector3,
	radius: number,
	rng: Random,
	accept: (RoadGraphManager.ActiveRoadEdge) -> boolean
): (Vector3?, RoadGraphManager.ActiveRoadEdge?)
	local hits = RoadGraphManager.FindEdgesInRadius(around, radius)
	if #hits == 0 then
		return nil, nil
	end
	local active = RoadGraphManager.GetEdge(hits[rng:NextInteger(1, #hits)].edgeKey)
	if not active or not accept(active) then
		return nil, nil
	end
	local edge = active.edge
	if #edge.points < 2 then
		return nil, nil
	end
	local i = rng:NextInteger(1, #edge.points - 1)
	local a, b = flat(edge.points[i]), flat(edge.points[i + 1])
	local direction = b - a
	if direction.Magnitude < 2 then
		return nil, nil
	end
	local unit = direction.Unit
	local halfWidth = (edge.lanesForward + edge.lanesBackward) * edge.laneWidthMeters * 0.5
	local lateral = (halfWidth + 1.2) * STUDS_PER_METER * (if rng:NextNumber() < 0.5 then -1 else 1)
	return a + direction * rng:NextNumber(0.1, 0.9) + Vector3.new(-unit.Z, 0, unit.X) * lateral, active
end

return RoadRoute
