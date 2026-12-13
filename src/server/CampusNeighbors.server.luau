--!strict
-- As casas vizinhas do câmpus vêm do CampusBuilder como bloco + laje. Em execução, recebem o mesmo
-- kit das casas da cidade: porta, janelas, telhado, muro e portão. O place salvo não muda.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CityStyle = require(ReplicatedStorage:WaitForChild("IFSul"):WaitForChild("CityStyle"))
local CityBuildingKit = require(script.Parent:WaitForChild("CityBuildingKit"))
local CityYards = require(script.Parent:WaitForChild("CityYards"))

local S = CityStyle.STUDS_PER_METER
local ROOF_COLORS = {
	Color3.fromRGB(168, 88, 62),
	Color3.fromRGB(144, 76, 56),
	Color3.fromRGB(118, 120, 122),
}

local campus = workspace:WaitForChild("IFSul_Campus", 30)
if not campus or not CityBuildingKit.IsAvailable() then
	return
end
local props = campus:WaitForChild("Props")

local function yawOf(part: BasePart): number
	local _, yaw, _ = part.CFrame:ToEulerAnglesYXZ()
	return yaw
end

-- A laje da casa vizinha: concreto de 0,9 m que sobra 0,7 m além do bloco logo abaixo dela
local slabs: { BasePart } = {}
local bodies: { BasePart } = {}
for _, inst in props:GetChildren() do
	if inst:IsA("Part") then
		if inst.Material == Enum.Material.Concrete and math.abs(inst.Size.Y - 0.9 * S) < 0.05 then
			table.insert(slabs, inst)
		elseif inst.Material == Enum.Material.SmoothPlastic and inst.Size.Y > 3 * S then
			table.insert(bodies, inst)
		end
	end
end

local pairsFound: { { body: BasePart, slab: BasePart } } = {}
for _, slab in slabs do
	for _, body in bodies do
		local d = body.Position - slab.Position
		if math.abs(d.X) < 0.5 and math.abs(d.Z) < 0.5 and math.abs(slab.Size.X - body.Size.X - 0.7 * S) < 0.1 then
			table.insert(pairsFound, { body = body, slab = slab })
			break
		end
	end
end

local grid: CityYards.Grid = {}
local streets: { BasePart } = {}
for _, inst in campus:GetDescendants() do
	if not inst:IsA("BasePart") or not inst.CanCollide or table.find(slabs, inst) then
		continue
	end
	local paved = inst.Material == Enum.Material.Asphalt or inst.Material == Enum.Material.Concrete
	local flat = inst.Size.Y < 2
	if (paved and flat) or (inst.Size.Y > 3 and math.max(inst.Size.X, inst.Size.Z) < 500) then
		local kind: CityYards.Kind = if paved and flat then "paved" else "solid"
		CityYards.AddObstacle(grid, inst.Position.X, inst.Position.Z, inst.Size.X, inst.Size.Z, yawOf(inst), kind)
	end
	if inst.Material == Enum.Material.Asphalt and flat then
		table.insert(streets, inst)
	end
end

local function streetDistance(p: Vector3): number
	local best = math.huge
	for _, street in streets do
		local l = street.CFrame:PointToObjectSpace(p)
		local dx = math.max(0, math.abs(l.X) - street.Size.X * 0.5)
		local dz = math.max(0, math.abs(l.Z) - street.Size.Z * 0.5)
		best = math.min(best, dx * dx + dz * dz)
	end
	return best
end

local folder = Instance.new("Folder")
folder.Name = "CasasVizinhas"

local out: { Instance } = {}
local houses: { CityBuildingKit.House } = {}

for i, pair in pairsFound do
	local block, slab = pair.body, pair.slab
	local cf, size = block.CFrame, block.Size
	local side = if streetDistance(cf.Position + cf.ZVector * size.Z) <= streetDistance(cf.Position - cf.ZVector * size.Z)
		then 1
		else -1
	local seed = bit32.band(math.floor(math.abs(cf.X * 73.1 + cf.Z * 19.7) * 10), 0x7FFFFFFF)
	local ground = cf.Y - size.Y * 0.5

	-- mesma forma dos detalhes de um tile, para reaproveitar a montagem das casas da cidade
	local details: { CityBuildingKit.Detail } = {}
	local function detail(isWedge: boolean, material: Enum.Material, color: Color3, position: Vector3, s: Vector3)
		table.insert(details, {
			index = #details + 1,
			isWedge = isWedge,
			material = material,
			color = color,
			position = position,
			size = s,
		})
	end
	local function onFace(x: number, y: number, face: number): Vector3
		local p = cf:PointToWorldSpace(Vector3.new(x, 0, face * (size.Z * 0.5 + 0.15)))
		return Vector3.new(p.X, ground + y, p.Z)
	end

	local doorX = size.X * (if seed % 2 == 0 then 0.22 else -0.22)
	detail(false, Enum.Material.Wood, Color3.fromRGB(112, 72, 44), onFace(doorX, 3.75, side), Vector3.new(3.4, 7.5, 0.3))
	for _, window in { { -doorX, side }, { 0, -side } } do
		local position = onFace(window[1], 5.5, window[2])
		detail(false, Enum.Material.Glass, Color3.fromRGB(42, 62, 82), position, Vector3.new(4.3, 3.7, 0.3))
	end
	detail(
		true,
		Enum.Material.Slate,
		ROOF_COLORS[seed % #ROOF_COLORS + 1],
		cf.Position + Vector3.new(0, size.Y, 0),
		Vector3.new(size.X + 0.8, 1.4 * S, size.Z * 0.5 + 0.28 * S)
	)

	local body: CityBuildingKit.Body = {
		index = 0,
		cframe = cf,
		size = size,
		color = block.Color,
		material = block.Material,
	}
	local recolor: { [number]: Color3 } = {}
	CityBuildingKit.Dress(body, details, seed, function()
		return side
	end, out, houses, recolor, function() end)
	if recolor[0] then
		block.Color = recolor[0]
	end
	slab:Destroy()
	if i % 10 == 0 then
		task.wait()
	end
end

-- As ruas da cidade também passam ao lado dessas casas: espera os tiles delas antes de murar
local TILE = 500 * S
local function addCityStreets()
	local cities = game:GetService("ServerStorage"):FindFirstChild("IFSulCity")
	if not cities then
		return
	end
	local keys: { [string]: boolean } = {}
	for _, house in houses do
		local p = house.body.cframe.Position
		for _, dx in { -20 * S, 20 * S } do
			for _, dz in { -20 * S, 20 * S } do
				keys[`{math.floor((p.X + dx) / TILE)}_{math.floor((p.Z + dz) / TILE)}`] = true
			end
		end
	end
	local deadline = os.clock() + 90
	for _, city in cities:GetChildren() do
		local tiles = city:FindFirstChild("Tiles")
		for key in keys do
			if not tiles or not tiles:FindFirstChild(key) then
				continue
			end
			local model: Instance? = nil
			repeat
				local folder = workspace:FindFirstChild("IFSul_City")
				local loaded = folder and folder:FindFirstChild(city.Name)
				model = loaded and loaded:FindFirstChild(key)
				if model and model:GetAttribute("IFSulReady") then
					break
				end
				task.wait(0.5)
			until os.clock() > deadline
			if not model then
				continue
			end
			for _, name in { "Roads", "Sidewalks" } do
				local category = model:FindFirstChild(name)
				for _, part in if category then category:GetChildren() else {} do
					if part:IsA("Part") and part.CanCollide and part.Size.Y < 2 and part.Material ~= Enum.Material.Metal then
						CityYards.AddObstacle(grid, part.Position.X, part.Position.Z, part.Size.X, part.Size.Z, yawOf(part), "paved")
					end
				end
			end
			-- os muros e prédios da cidade já montados também limitam os terrenos daqui
			local buildings = model:FindFirstChild("Buildings")
			for _, part in if buildings then buildings:GetChildren() else {} do
				if part:IsA("Part") and part.CanCollide and part.Size.Y > 2 then
					CityYards.AddObstacle(grid, part.Position.X, part.Position.Z, part.Size.X, part.Size.Z, yawOf(part))
				end
			end
		end
	end
end

-- casas já aparecem vestidas enquanto os muros esperam as ruas
for _, inst in out do
	inst.Parent = folder
end
table.clear(out)
folder.Parent = props
addCityStreets()

CityYards.Build(houses, grid, function(cf, size, color, material, shadow): BasePart
	local part = Instance.new("Part")
	part.Anchored = true
	part.CanTouch = false
	part.CastShadow = shadow
	part.Material = material
	part.Color = color
	part.Size = size
	part.CFrame = cf
	part.Parent = folder
	return part
end, out, function() end)

for _, inst in out do
	inst.Parent = folder
end
