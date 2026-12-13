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

export type Obstacle = { cx: number, cz: number, hx: number, hz: number, cos: number, sin: number }
export type Grid = { [number]: { Obstacle } }
export type MakeBlock = (cf: CFrame, size: Vector3, color: Color3, material: Enum.Material, shadow: boolean) -> BasePart

local function cellKey(ix: number, iz: number): number
	return ix * 100003 + iz
end

function CityYards.AddObstacle(grid: Grid, cx: number, cz: number, sx: number, sz: number, yaw: number)
	local o: Obstacle = { cx = cx, cz = cz, hx = sx * 0.5, hz = sz * 0.5, cos = math.cos(yaw), sin = math.sin(yaw) }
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
		local dx, dz = p.X - o.cx, p.Z - o.cz
		if math.abs(dx * o.cos - dz * o.sin) <= o.hx + 0.4 and math.abs(dx * o.sin + dz * o.cos) <= o.hz + 0.4 then
			return true
		end
	end
	return false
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
	local first: number? = nil
	for i = 0, steps + 1 do
		local free = i <= steps and not blocked(grid, a:Lerp(b, i / steps))
		if free then
			first = first or i
		elseif first then
			if i - 1 - first >= 2 then
				draw(a:Lerp(b, first / steps), a:Lerp(b, (i - 1) / steps))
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
		+ reach(grid, 16 * S, 4 * S, function(d)
			return at(-halfW, facade + d), at(halfW, facade + d)
		end)
	local left = -halfW
		- reach(grid, 10 * S, 3 * S, function(d)
			return at(-halfW - d, -facade), at(-halfW - d, front)
		end)
	local rightX = halfW
		+ reach(grid, 10 * S, 3 * S, function(d)
			return at(halfW + d, -facade), at(halfW + d, front)
		end)
	local back = -facade
		- reach(grid, 10 * S, 4 * S, function(d)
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

	local function frontWall(a: Vector3, b: Vector3)
		wall(a, b, forward, height, true)
		local capCF, length = between(a, b, height + 0.15, forward)
		if style == 1 then
			local count = math.max(1, math.round(length / (2 * S)))
			for i = 1, count do
				local cf = between(a:Lerp(b, (i - 1) / count), a:Lerp(b, i / count), height, forward)
				CityBuildingKit.Place(out, "muro_grade", cf, Vector3.new(length / count / (2 * S), 1, 1), nil, false, {
					ferro = Enum.Material.Metal,
				})
			end
		else
			block(capCF, Vector3.new(length, 0.3, THICK + 0.25), CAP_COLOR, Enum.Material.Concrete, false)
		end
	end

	-- Frente: portão alinhado à porta, se couber
	local width = rightX - left
	local gateWidth = math.min(3.6 * S, width * 0.75)
	local gateX = math.clamp(house.doorX, left + gateWidth * 0.5, rightX - gateWidth * 0.5)
	local gateA, gateB = at(gateX - gateWidth * 0.5, front), at(gateX + gateWidth * 0.5, front)
	if gateWidth >= 2 * S and clear(grid, gateA, gateB) then
		local gateCF = between(gateA, gateB, 0, forward)
		CityBuildingKit.Place(out, "muro_portao", gateCF, Vector3.new(gateWidth / (3.6 * S), 1, 1), nil, false, {
			ferro = Enum.Material.Metal,
			chapa = Enum.Material.Metal,
			montantes = Enum.Material.Metal,
		})
		runs(grid, at(left, front), gateA, frontWall)
		runs(grid, gateB, at(rightX, front), frontWall)

		-- Relógio de luz no muro, do lado mais comprido
		local leftLength = gateX - gateWidth * 0.5 - left
		local rightLength = rightX - gateX - gateWidth * 0.5
		if style ~= 1 and math.max(leftLength, rightLength) > 1 * S then
			local x = if leftLength > rightLength
				then gateX - gateWidth * 0.5 - 0.5 * S
				else gateX + gateWidth * 0.5 + 0.5 * S
			local p = at(x, front + THICK * 0.5)
			CityBuildingKit.Place(out, "casa_padrao_luz", CFrame.lookAt(p, p + forward), Vector3.one, nil, false)
		end
	else
		runs(grid, at(left, front), at(rightX, front), frontWall)
	end

	-- Laterais e fundos
	local function side(a: Vector3, b: Vector3, normal: Vector3)
		runs(grid, a, b, function(p, q)
			wall(p, q, normal, 1.8 * S, false)
		end)
	end
	side(at(left, front), at(left, back), -right)
	side(at(rightX, front), at(rightX, back), right)
	side(at(left, back), at(rightX, back), -forward)

	-- o terreno passa a ser ocupado: o vizinho encosta nele em vez de sobrepor
	local center = at((left + rightX) * 0.5, (front + back) * 0.5)
	local yaw = math.atan2(-right.Z, right.X)
	CityYards.AddObstacle(grid, center.X, center.Z, width, front - back, yaw)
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
