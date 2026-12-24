--!strict
-- Zonas seguras: o câmpus do IFSul e um círculo em volta de cada estação. Dentro delas ninguém rouba,
-- as capturas são guardadas e é possível viajar. Servidor e cliente usam a mesma conta.

local CityMapData = require(script.Parent:WaitForChild("CityMapData"))
local Config = require(script.Parent:WaitForChild("Config"))
local StationData = require(script.Parent:WaitForChild("StationData"))

export type Station = {
	id: string,
	city: string,
	name: string,
	place: string,
	campus: boolean,
	x: number, -- metros
	z: number,
	cframe: CFrame, -- centro no chão; LookVector aponta para a rua
}

local SafeZones = {}

local S = Config.STUDS_PER_METER
local CELL = 1000 -- studs

SafeZones.RADIUS = 80
SafeZones.LENGTH = 40
SafeZones.DEPTH = 16
SafeZones.HOME = "ifsul" -- sempre desbloqueada

SafeZones.List = {} :: { Station }
local byId: { [string]: Station } = {}
local grid: { [string]: { Station } } = {}

for _, raw in ipairs(StationData) do
	local position = Vector3.new(raw.x * S, 0, raw.z * S)
	local station: Station = {
		id = raw.id,
		city = raw.city,
		name = raw.name,
		place = raw.place,
		campus = raw.campus,
		x = raw.x,
		z = raw.z,
		cframe = CFrame.new(position) * CFrame.Angles(0, raw.yaw, 0),
	}
	table.insert(SafeZones.List, station)
	byId[station.id] = station
	if not station.campus then
		for ix = (position.X - SafeZones.RADIUS) // CELL, (position.X + SafeZones.RADIUS) // CELL do
			for iz = (position.Z - SafeZones.RADIUS) // CELL, (position.Z + SafeZones.RADIUS) // CELL do
				local key = ix .. "_" .. iz
				grid[key] = grid[key] or {}
				table.insert(grid[key], station)
			end
		end
	end
end

function SafeZones.Get(id: string): Station?
	return byId[id]
end

-- Contagem de cruzamentos com o contorno do terreno do câmpus
local function insideCampus(xM: number, zM: number): boolean
	if xM < -100 or xM > 90 or zM < -170 or zM > 170 then
		return false
	end
	local segs = CityMapData.Campus.perimeterSegs
	local inside = false
	for i = 1, #segs, 4 do
		local ax, az, bx, bz = segs[i], segs[i + 1], segs[i + 2], segs[i + 3]
		if (az > zM) ~= (bz > zM) and xM < (bx - ax) * (zM - az) / (bz - az) + ax then
			inside = not inside
		end
	end
	return inside
end

function SafeZones.At(position: Vector3): Station?
	local list = grid[(position.X // CELL) .. "_" .. (position.Z // CELL)]
	if list then
		for _, station in ipairs(list) do
			local dx = position.X - station.cframe.X
			local dz = position.Z - station.cframe.Z
			if dx * dx + dz * dz <= SafeZones.RADIUS ^ 2 then
				return station
			end
		end
	end
	return if insideCampus(position.X / S, position.Z / S) then byId[SafeZones.HOME] else nil
end

function SafeZones.Nearest(position: Vector3): (Station, number)
	local best = SafeZones.List[1]
	local bestDistance = math.huge
	for _, station in ipairs(SafeZones.List) do
		local d = ((station.cframe.Position - position) * Vector3.new(1, 0, 1)).Magnitude
		if d < bestDistance then
			best = station
			bestDistance = d
		end
	end
	return best, bestDistance
end

-- Onde o jogador desembarca, olhando para a rua
function SafeZones.Arrival(station: Station): CFrame
	if station.campus then
		return CFrame.lookAt(Config.SpawnPosition + Vector3.new(0, 2.5, 0), Config.SpawnLookAt + Vector3.new(0, 2.5, 0))
	end
	return station.cframe * CFrame.new(0, 4, -SafeZones.DEPTH * 0.5 + 3)
end

-- Estações cujo abrigo pode tocar o quadrado (minX, minZ, tamanho), em studs
function SafeZones.InSquare(minX: number, minZ: number, size: number): { Station }
	local found: { Station } = {}
	for _, station in ipairs(SafeZones.List) do
		local x, z = station.cframe.X, station.cframe.Z
		if not station.campus and x > minX - 30 and x < minX + size + 30 and z > minZ - 30 and z < minZ + size + 30 then
			table.insert(found, station)
		end
	end
	return found
end

-- Verdadeiro se o ponto cai sobre o abrigo de uma das estações da lista
function SafeZones.HitsShelter(list: { Station }, x: number, z: number, margin: number): boolean
	for _, station in ipairs(list) do
		local p = station.cframe:PointToObjectSpace(Vector3.new(x, 0, z))
		if math.abs(p.X) < SafeZones.LENGTH * 0.5 + margin and math.abs(p.Z) < SafeZones.DEPTH * 0.5 + margin then
			return true
		end
	end
	return false
end

return SafeZones
