--!strict
-- Muros, portões, grades e padrão de luz na frente das casas da cidade. Roda depois que o tile
-- inteiro foi lido, para que nenhum muro invada via, calçada, árvore ou outra construção.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CityStyle = require(ReplicatedStorage:WaitForChild("IFSul"):WaitForChild("CityStyle"))
local CityBuildingKit = require(script.Parent:WaitForChild("CityBuildingKit"))

local CityYards = {}

local S = CityStyle.STUDS_PER_METER
local CELL = 32
local TILE = 500 * S
local TILE_MARGIN = 6 * S

local THICK = 0.18 * S

local WALL_COLORS = {
	Color3.fromRGB(236, 232, 222),
	Color3.fromRGB(240, 214, 140),
	Color3.fromRGB(226, 160, 122),
	Color3.fromRGB(168, 200, 168),
	Color3.fromRGB(160, 190, 214),
	Color3.fromRGB(170, 170, 166), -- chapisco
}
local CAP_COLOR = Color3.fromRGB(150, 140, 128)
local BRICK_COLOR = Color3.fromRGB(172, 92, 66)

export type Kind = "solid" | "paved" | "wall"
export type Obstacle = { cx: number, cz: number, hx: number, hz: number, cos: number, sin: number, kind: Kind }
export type Grid = { [number]: { Obstacle } }
export type MakeBlock = (cf: CFrame, size: Vector3, color: Color3, material: Enum.Material, shadow: boolean) -> BasePart

local function cellKey(ix: number, iz: number): number
	return ix * 100003 + iz
end

function CityYards.AddObstacle(grid: Grid, cx: number, cz: number, sx: number, sz: number, yaw: number, kind: Kind?)
	local o: Obstacle = {
		cx = cx,
		cz = cz,
		hx = sx * 0.5,
		hz = sz * 0.5,
		cos = math.cos(yaw),
		sin = math.sin(yaw),
		kind = kind or "solid",
	}
	local ex = math.abs(o.cos) * o.hx + math.abs(o.sin) * o.hz + 2
	local ez = math.abs(o.sin) * o.hx + math.abs(o.cos) * o.hz + 2
	for ix = math.floor((cx - ex) / CELL), math.floor((cx + ex) / CELL) do
		for iz = math.floor((cz - ez) / CELL), math.floor((cz + ez) / CELL) do
			local key = cellKey(ix, iz)
			local list = grid[key]
			if not list then
				list = {}
				grid[key] = list
			end
			table.insert(list, o)
		end
	end
end

-- ===================== Câmpus =====================
-- Os tiles da cidade não trazem as ruas nem as construções do câmpus: sem isto, muros e prédios
-- da cidade atravessam a Av. Copacabana e se sobrepõem às casas vizinhas.

type Rect = { cx: number, cz: number, sx: number, sz: number, yaw: number, kind: Kind, house: boolean }

local campusRects: { Rect }? = nil

local function campus(): { Rect }
	if campusRects then
		return campusRects
	end
	local rects: { Rect } = {}
	local root = workspace:FindFirstChild("IFSul_Campus")
	if not root then
		return rects
	end
	local props = root:FindFirstChild("Props")
	local dressed = props and props:FindFirstChild("CasasVizinhas")
	for _, inst in root:GetDescendants() do
		if not inst:IsA("BasePart") or not inst.CanCollide or (dressed and inst:IsDescendantOf(dressed)) then
			continue
		end
		local size = inst.Size
		local paved = size.Y < 2 and (inst.Material == Enum.Material.Asphalt or inst.Material == Enum.Material.Concrete)
		if paved or (size.Y > 3 and math.max(size.X, size.Z) < 500) then
			local _, yaw, _ = inst.CFrame:ToEulerAnglesYXZ()
			table.insert(rects, {
				cx = inst.Position.X,
				cz = inst.Position.Z,
				sx = size.X,
				sz = size.Z,
				yaw = yaw,
				kind = if paved then "paved" else "solid",
				house = inst.Parent == props
					and inst.Material == Enum.Material.SmoothPlastic
					and size.Y > 3 * S
					and math.min(size.X, size.Z) > 3 * S,
			})
		end
	end
	campusRects = rects
	return rects
end

function CityYards.AddCampus(grid: Grid)
	for _, r in campus() do
		CityYards.AddObstacle(grid, r.cx, r.cz, r.sx, r.sz, r.yaw, r.kind)
	end
end

-- O prédio do tile invade uma casa vizinha do câmpus? (teorema do eixo separador, com folga para encostar)
function CityYards.OverlapsCampusHouse(cx: number, cz: number, sx: number, sz: number, yaw: number): boolean
	for _, r in campus() do
		if not r.house then
			continue
		end
		local dx, dz = r.cx - cx, r.cz - cz
		local separated = false
		for _, a in { yaw, yaw + math.pi / 2, r.yaw, r.yaw + math.pi / 2 } do
			local ux, uz = math.cos(a), -math.sin(a)
			local function radius(w: number, d: number, angle: number): number
				local t = a - angle
				return (math.abs(math.cos(t)) * w + math.abs(math.sin(t)) * d) * 0.5
			end
			if math.abs(dx * ux + dz * uz) > radius(sx, sz, yaw) + radius(r.sx, r.sz, r.yaw) - 1.5 then
				separated = true
				break
			end
		end
		if not separated then
			return true
		end
	end
	return false
end

local function blocked(grid: Grid, p: Vector3): boolean
	-- vias do tile vizinho não estão na grade: a borda do tile conta como obstáculo
	for _, v in { p.X % TILE, p.Z % TILE } do
		if v < TILE_MARGIN or v > TILE - TILE_MARGIN then
			return true
		end
	end
	local list = grid[cellKey(math.floor(p.X / CELL), math.floor(p.Z / CELL))]
	if not list then
		return false
	end
	for _, o in list do
		if o.kind == "wall" then
			continue
		end
		local dx, dz = p.X - o.cx, p.Z - o.cz
		if math.abs(dx * o.cos - dz * o.sin) <= o.hx + 0.4 and math.abs(dx * o.sin + dz * o.cos) <= o.hz + 0.4 then
			return true
		end
	end
	return false
end

-- Via ou calçada no ponto.
local function paved(grid: Grid, p: Vector3): boolean
	local list = grid[cellKey(math.floor(p.X / CELL), math.floor(p.Z / CELL))]
	for _, o in list or {} do
		local dx, dz = p.X - o.cx, p.Z - o.cz
		if o.kind == "paved" and math.abs(dx * o.cos - dz * o.sin) <= o.hx and math.abs(dx * o.sin + dz * o.cos) <= o.hz then
			return true
		end
	end
	return false
end

-- Já existe um muro paralelo (direção dir) encostado neste ponto. Muros que cruzam não contam.
local function walled(grid: Grid, p: Vector3, dir: Vector3): boolean
	local list = grid[cellKey(math.floor(p.X / CELL), math.floor(p.Z / CELL))]
	for _, o in list or {} do
		-- o eixo X local do muro é (cos, -sin)
		if o.kind == "wall" and math.abs(dir.X * o.cos - dir.Z * o.sin) > 0.9 then
			local dx, dz = p.X - o.cx, p.Z - o.cz
			if math.abs(dx * o.cos - dz * o.sin) <= o.hx - 0.5 and math.abs(dx * o.sin + dz * o.cos) <= 3 then
				return true
			end
		end
	end
	return false
end

-- Há rua ou calçada logo à frente deste ponto da divisa.
local function facesStreet(grid: Grid, p: Vector3, normal: Vector3): boolean
	for d = 1, 6 do
		if paved(grid, p + normal * d) then
			return true
		end
	end
	return false
end

local function addWall(grid: Grid, a: Vector3, b: Vector3)
	local mid, d = (a + b) * 0.5, b - a
	CityYards.AddObstacle(grid, mid.X, mid.Z, d.Magnitude + 1, THICK, math.atan2(-d.Z, d.X), "wall")
end

local function clear(grid: Grid, a: Vector3, b: Vector3): boolean
	local steps = math.max(1, math.ceil((b - a).Magnitude / 2))
	for i = 0, steps do
		if blocked(grid, a:Lerp(b, i / steps)) then
			return false
		end
	end
	return true
end

-- Até onde o terreno avança a partir de uma face: para na calçada, rua ou construção encontrada
-- dentro de search; sem nada por perto, fica com a folga padrão.
local function reach(grid: Grid, search: number, default: number, edge: (number) -> (Vector3, Vector3)): number
	local d = 0
	while d < search do
		if not clear(grid, edge(d + 1)) then
			return d
		end
		d += 1
	end
	return default
end

-- a -> b no chão; out: normal para fora do terreno (frente das malhas).
local function between(a: Vector3, b: Vector3, y: number, out: Vector3): (CFrame, number)
	local mid = (a + b) * 0.5 + Vector3.new(0, y, 0)
	return CFrame.lookAt(mid, mid + out), (b - a).Magnitude
end

-- Trechos livres de uma divisa: onde já há parede ou o muro do vizinho, não se repete.
local function runs(grid: Grid, a: Vector3, b: Vector3, draw: (Vector3, Vector3) -> ())
	local steps = math.max(1, math.ceil((b - a).Magnitude))
	local dir = (b - a).Unit
	local first: number? = nil
	for i = 0, steps + 1 do
		local p = a:Lerp(b, i / steps)
		local free = i <= steps and not blocked(grid, p) and not walled(grid, p, dir)
		if free then
			first = first or i
		elseif first then
			if i - 1 - first >= 2 then
				local p0, p1 = a:Lerp(b, first / steps), a:Lerp(b, (i - 1) / steps)
				draw(p0, p1)
				addWall(grid, p0, p1)
			end
			first = nil
		end
	end
end

local function dressYard(house: CityBuildingKit.House, grid: Grid, block: MakeBlock, out: { Instance })
	local body, seed = house.body, house.seed
	local pos = body.cframe.Position
	local ground = pos.Y - body.size.Y * 0.5
	local forward = body.cframe.ZVector * house.side
	local right = body.cframe.XVector
	local base = Vector3.new(pos.X, ground, pos.Z)
	local function at(x: number, z: number): Vector3
		return base + right * x + forward * z
	end

	-- O terreno: retângulo que cresce da casa até a calçada em cada direção
	local halfW, facade = body.size.X * 0.5, body.size.Z * 0.5
	local front = facade
		+ reach(grid, 14 * S, 4 * S, function(d)
			return at(-halfW, facade + d), at(halfW, facade + d)
		end)
	local left = -halfW
		- reach(grid, 14 * S, 3 * S, function(d)
			return at(-halfW - d, -facade), at(-halfW - d, front)
		end)
	local rightX = halfW
		+ reach(grid, 14 * S, 3 * S, function(d)
			return at(halfW + d, -facade), at(halfW + d, front)
		end)
	local back = -facade
		- reach(grid, 14 * S, 4 * S, function(d)
			return at(left, -facade - d), at(rightX, -facade - d)
		end)

	local style = bit32.rshift(seed, 5) % 3
	local color = if style == 2 then BRICK_COLOR else WALL_COLORS[bit32.rshift(seed, 7) % #WALL_COLORS + 1]
	local material = if style == 2 then Enum.Material.Brick else Enum.Material.Concrete
	local height = if style == 1 then 0.8 * S else 2 * S

	local function wall(a: Vector3, b: Vector3, normal: Vector3, h: number, shadow: boolean)
		local cf, length = between(a, b, h * 0.5, normal)
		block(cf, Vector3.new(length, h, THICK), color, material, shadow)
	end

	local function frontWall(a: Vector3, b: Vector3, normal: Vector3)
		wall(a, b, normal, height, true)
		local capCF, length = between(a, b, height + 0.15, normal)
		if style == 1 then
			local count = math.max(1, math.round(length / (2 * S)))
			for i = 1, count do
				local cf = between(a:Lerp(b, (i - 1) / count), a:Lerp(b, i / count), height, normal)
				CityBuildingKit.Place(out, "muro_grade", cf, Vector3.new(length / count / (2 * S), 1, 1), nil, false, {
					ferro = Enum.Material.Metal,
				})
			end
		else
			block(capCF, Vector3.new(length, 0.3, THICK + 0.25), CAP_COLOR, Enum.Material.Concrete, false)
		end
	end

	-- As quatro divisas; u é a posição da porta projetada em cada uma (0..1)
	local width = rightX - left
	local doorU = math.clamp((house.doorX - left) / width, 0, 1)
	local edges = {
		{ a = at(left, front), b = at(rightX, front), normal = forward, u = doorU },
		{ a = at(left, back), b = at(left, front), normal = -right, u = 0.5 },
		{ a = at(rightX, front), b = at(rightX, back), normal = right, u = 0.5 },
		{ a = at(rightX, back), b = at(left, back), normal = -forward, u = 1 - doorU },
	}

	-- Quanto de cada divisa dá para a rua; o portão vai na que mais dá (empate: a da porta)
	local scores: { number } = {}
	local best: number? = nil
	for i, edge in edges do
		local hits = 0
		for k = 1, 7 do
			if facesStreet(grid, edge.a:Lerp(edge.b, (k - 0.5) / 7), edge.normal) then
				hits += 1
			end
		end
		scores[i] = hits / 7
		if scores[i] >= 0.4 and (not best or scores[i] > scores[best]) then
			best = i
		end
	end

	for i, edge in edges do
		local a, b, normal = edge.a, edge.b, edge.normal
		if scores[i] < 0.4 then
			-- divisa com vizinho ou fundos: muro cego
			runs(grid, a, b, function(p, q)
				wall(p, q, normal, 1.8 * S, false)
			end)
			continue
		end
		local function street(p: Vector3, q: Vector3)
			frontWall(p, q, normal)
		end
		local length = (b - a).Magnitude
		local gateWidth = math.min(3.6 * S, length * 0.75)
		if i ~= best or gateWidth < 2 * S then
			runs(grid, a, b, street)
			continue
		end

		local dir = (b - a).Unit
		local half = gateWidth * 0.5
		local wanted = math.clamp(length * edge.u, half, length - half)
		local center: number? = nil
		-- se o lugar preferido estiver ocupado, procura o vão livre mais próximo
		for step = 0, math.ceil(length / S) do
			for _, sign in { 1, -1 } do
				local t = wanted + step * S * sign
				local p, q = a + dir * (t - half), a + dir * (t + half)
				if
					not center
					and t >= half
					and t <= length - half
					and facesStreet(grid, a + dir * t, normal)
					and clear(grid, p, q)
					and not walled(grid, a + dir * t, dir)
				then
					center = t
				end
			end
			if center then
				break
			end
		end
		if not center then
			runs(grid, a, b, street)
			continue
		end

		local gateA, gateB = a + dir * (center - half), a + dir * (center + half)
		local gateCF = between(gateA, gateB, 0, normal)
		CityBuildingKit.Place(out, "muro_portao", gateCF, Vector3.new(gateWidth / (3.6 * S), 1, 1), nil, false, {
			ferro = Enum.Material.Metal,
			chapa = Enum.Material.Metal,
			montantes = Enum.Material.Metal,
		})
		addWall(grid, gateA, gateB)
		runs(grid, a, gateA, street)
		runs(grid, gateB, b, street)

		-- Relógio de luz no muro, do lado mais comprido
		local before, after = center - half, length - center - half
		if style ~= 1 and math.max(before, after) > 1 * S then
			local t = if before > after then center - half - 0.5 * S else center + half + 0.5 * S
			local p = a + dir * t + normal * (THICK * 0.5)
			CityBuildingKit.Place(out, "casa_padrao_luz", CFrame.lookAt(p, p + normal), Vector3.one, nil, false)
		end
	end

	-- o terreno passa a ser ocupado: o vizinho encosta nele em vez de sobrepor
	local center = at((left + rightX) * 0.5, (front + back) * 0.5)
	local yaw = math.atan2(-right.Z, right.X)
	CityYards.AddObstacle(grid, center.X, center.Z, width, front - back, yaw)
end

-- Há um muro sobre este ponto (árvores do tile são plantadas antes de existir a divisa).
function CityYards.HitsWall(grid: Grid, x: number, z: number, margin: number): boolean
	for _, o in grid[cellKey(math.floor(x / CELL), math.floor(z / CELL))] or {} do
		if o.kind == "wall" then
			local dx, dz = x - o.cx, z - o.cz
			if math.abs(dx * o.cos - dz * o.sin) <= o.hx + margin and math.abs(dx * o.sin + dz * o.cos) <= o.hz + margin then
				return true
			end
		end
	end
	return false
end

function CityYards.Build(
	houses: { CityBuildingKit.House },
	grid: Grid,
	block: MakeBlock,
	out: { Instance },
	step: () -> ()
)
	for _, house in houses do
		dressYard(house, grid, block, out)
		step()
	end
end

return CityYards
