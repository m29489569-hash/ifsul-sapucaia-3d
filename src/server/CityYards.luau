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
local TILE_MARGIN = 12 * S -- vias do tile vizinho não estão na grade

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
	local list = grid[cellKey(math.floor(p.X / CELL), math.floor(p.Z / CELL))]
	if not list then
		return false
	end
	for _, o in list do
		local dx, dz = p.X - o.cx, p.Z - o.cz
		if math.abs(dx * o.cos - dz * o.sin) <= o.hx + 0.6 and math.abs(dx * o.sin + dz * o.cos) <= o.hz + 0.6 then
			return true
		end
	end
	return false
end

local function clear(grid: Grid, a: Vector3, b: Vector3): boolean
	local steps = math.max(1, math.ceil((b - a).Magnitude / 3))
	for i = 0, steps do
		if blocked(grid, a:Lerp(b, i / steps)) then
			return false
		end
	end
	return true
end

-- a -> b no chão; out: normal para fora do terreno (frente das malhas).
local function between(a: Vector3, b: Vector3, y: number, out: Vector3): (CFrame, number)
	local mid = (a + b) * 0.5 + Vector3.new(0, y, 0)
	return CFrame.lookAt(mid, mid + out), (b - a).Magnitude
end

local function dressYard(house: CityBuildingKit.House, grid: Grid, block: MakeBlock, out: { Instance })
	local body, seed = house.body, house.seed
	local pos = body.cframe.Position
	for _, v in { pos.X, pos.Z } do
		local local_ = v % TILE
		if local_ < TILE_MARGIN or local_ > TILE - TILE_MARGIN then
			return
		end
	end
	if seed % 6 == 0 then
		return -- algumas casas dão direto para o gramado
	end

	local ground = pos.Y - body.size.Y * 0.5
	local forward = body.cframe.ZVector * house.side
	local right = body.cframe.XVector
	local base = Vector3.new(pos.X, ground, pos.Z)
	local function at(x: number, z: number): Vector3
		return base + right * x + forward * z
	end

	local facade = body.size.Z * 0.5
	local halfW, front = 0, 0
	for _, margin in { 0.9 * S, 0 } do
		for _, setback in { 4 * S, 3 * S, 2 * S, 1.3 * S } do
			local hw, z = body.size.X * 0.5 + margin, facade + setback
			if clear(grid, at(-hw, z), at(hw, z)) and clear(grid, at(0, facade + 2), at(0, z)) then
				halfW, front = hw, z
				break
			end
		end
		if front > 0 then
			break
		end
	end
	if front == 0 or halfW * 2 < 3.5 * S then
		return
	end

	local style = bit32.rshift(seed, 5) % 3
	local color = if style == 2 then BRICK_COLOR else WALL_COLORS[bit32.rshift(seed, 7) % #WALL_COLORS + 1]
	local material = if style == 2 then Enum.Material.Brick else Enum.Material.Concrete
	local height = if style == 1 then 0.8 * S else 2 * S

	local function wall(a: Vector3, b: Vector3, normal: Vector3, h: number, shadow: boolean)
		local cf, length = between(a, b, h * 0.5, normal)
		if length > 0.5 then
			block(cf, Vector3.new(length, h, THICK), color, material, shadow)
		end
	end

	-- Portão alinhado à porta, limitado à frente do terreno
	local gateWidth = math.min(3.6 * S, halfW * 1.5)
	local gateX = math.clamp(house.doorX, -halfW + gateWidth * 0.5, halfW - gateWidth * 0.5)
	local gateCF = between(at(gateX - gateWidth * 0.5, front), at(gateX + gateWidth * 0.5, front), 0, forward)
	CityBuildingKit.Place(out, "muro_portao", gateCF, Vector3.new(gateWidth / (3.6 * S), 1, 1), nil, false, {
		ferro = Enum.Material.Metal,
		chapa = Enum.Material.Metal,
		montantes = Enum.Material.Metal,
	})

	for _, segment in { { -halfW, gateX - gateWidth * 0.5 }, { gateX + gateWidth * 0.5, halfW } } do
		local x0, x1 = segment[1], segment[2]
		if x1 - x0 < 1 then
			continue
		end
		local a, b = at(x0, front), at(x1, front)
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

	-- Relógio de luz no muro, do lado mais comprido
	if style ~= 1 then
		local leftLength = gateX - gateWidth * 0.5 + halfW
		local rightLength = halfW - gateX - gateWidth * 0.5
		if math.max(leftLength, rightLength) > 1 * S then
			local x = if leftLength > rightLength
				then gateX - gateWidth * 0.5 - 0.5 * S
				else gateX + gateWidth * 0.5 + 0.5 * S
			local p = at(x, front + THICK * 0.5)
			CityBuildingKit.Place(out, "casa_padrao_luz", CFrame.lookAt(p, p + forward), Vector3.one, nil, false)
		end
	end

	-- Divisas laterais até o meio da casa (só quando há folga ao redor dela)
	if halfW > body.size.X * 0.5 then
		for _, sign in { -1, 1 } do
			local a, b = at(halfW * sign, front), at(halfW * sign, -facade * 0.5)
			if clear(grid, a, b) then
				wall(a, b, right * sign, 1.8 * S, false)
			end
		end
	end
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
