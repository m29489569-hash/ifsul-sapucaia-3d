--!strict
--[[
	SurfaceFix.luau
	Duas faces no mesmo plano com cores diferentes piscam na tela. Este passo encontra esses pares e
	faz a peça menor (o acabamento) avançar alguns centímetros sobre a maior.
]]

local SurfaceFix = {}

local CELL = 24
local SAME_PLANE = 0.012
local STEP = 0.03
local MIN_SIDE = 0.35
local MIN_AREA = 1.2
local MAX_PASSES = 4

type Item = {
	part: BasePart,
	cf: CFrame,
	size: { number },
	axes: { Vector3 },
	x0: number,
	x1: number,
	z0: number,
	z1: number,
}

local function read(part: BasePart): Item
	local cf, s = part.CFrame, part.Size
	local r, u, l = cf.RightVector, cf.UpVector, cf.LookVector
	local ex = (math.abs(r.X) * s.X + math.abs(u.X) * s.Y + math.abs(l.X) * s.Z) * 0.5
	local ez = (math.abs(r.Z) * s.X + math.abs(u.Z) * s.Y + math.abs(l.Z) * s.Z) * 0.5
	return {
		part = part,
		cf = cf,
		size = { s.X, s.Y, s.Z },
		axes = { r, u, -l },
		x0 = cf.X - ex,
		x1 = cf.X + ex,
		z0 = cf.Z - ez,
		z1 = cf.Z + ez,
	}
end

-- Avança uma face: axis 1..3 e sign +1/-1 no espaço da própria peça
local function grow(part: BasePart, axis: number, sign: number)
	local unit = if axis == 1 then Vector3.xAxis elseif axis == 2 then Vector3.yAxis else Vector3.zAxis
	local cf = part.CFrame * CFrame.new(unit * sign * STEP * 0.5)
	part.Size += unit * STEP
	part.CFrame = cf
end

type Fix = { part: BasePart, axis: number, sign: number }

local function compare(a: Item, b: Item, fixes: { [string]: Fix }, ids: { [BasePart]: number })
	if a.x1 < b.x0 or b.x1 < a.x0 or a.z1 < b.z0 or b.z1 < a.z0 then
		return
	end
	if a.part.Color == b.part.Color and a.part.Material == b.part.Material then
		return
	end
	local d = b.cf.Position - a.cf.Position
	for ia = 1, 3 do
		for ib = 1, 3 do
			local dot = a.axes[ia]:Dot(b.axes[ib])
			if math.abs(dot) > 0.99995 then
				local offset = d:Dot(a.axes[ia])
				for _, sign in { 1, -1 } do
					local gap = sign * a.size[ia] * 0.5 - (offset + sign * b.size[ib] * 0.5)
					local facesDown = sign * a.axes[ia].Y < -0.9
					if math.abs(gap) < SAME_PLANE and not facesDown then
						local area, valid = 1, true
						for ka = 1, 3 do
							if ka ~= ia then
								local half = 0
								for kb = 1, 3 do
									half += math.abs(b.axes[kb]:Dot(a.axes[ka])) * b.size[kb] * 0.5
								end
								local center = d:Dot(a.axes[ka])
								local side = math.min(a.size[ka] * 0.5, center + half)
									- math.max(-a.size[ka] * 0.5, center - half)
								valid = valid and side > MIN_SIDE
								area *= side
							end
						end
						if valid and area > MIN_AREA then
							local volumeA = a.size[1] * a.size[2] * a.size[3]
							local volumeB = b.size[1] * b.size[2] * b.size[3]
							local item, axis, localSign = a, ia, sign
							if volumeB < volumeA then
								item, axis, localSign = b, ib, if dot > 0 then sign else -sign
							end
							local key = ids[item.part] .. ":" .. axis .. ":" .. localSign
							fixes[key] = { part = item.part, axis = axis, sign = localSign }
						end
					end
				end
			end
		end
	end
end

local function pass(root: Instance): number
	local items: { Item } = {}
	local ids: { [BasePart]: number } = {}
	local grid: { [number]: { number } } = {}
	for _, inst in root:GetDescendants() do
		if inst:IsA("Part") and inst.Shape == Enum.PartType.Block and inst.Transparency < 0.95 then
			local item = read(inst)
			table.insert(items, item)
			local index = #items
			ids[inst] = index
			for x = item.x0 // CELL, item.x1 // CELL do
				for z = item.z0 // CELL, item.z1 // CELL do
					local key = x * 100000 + z
					local cell = grid[key]
					if not cell then
						cell = {}
						grid[key] = cell
					end
					table.insert(cell, index)
				end
			end
			if index % 3000 == 0 then
				task.wait()
			end
		end
	end

	local fixes: { [string]: Fix } = {}
	local work = 0
	for _, cell in grid do
		for i = 1, #cell do
			for j = i + 1, #cell do
				compare(items[cell[i]], items[cell[j]], fixes, ids)
			end
			work += #cell - i
		end
		if work > 60000 then
			work = 0
			task.wait()
		end
	end

	local count = 0
	for _, fix in fixes do
		grow(fix.part, fix.axis, fix.sign)
		count += 1
	end
	return count
end

function SurfaceFix.Apply(root: Instance): number
	local total = 0
	for _ = 1, MAX_PASSES do
		local fixed = pass(root)
		total += fixed
		if fixed == 0 then
			break
		end
	end
	return total
end

return SurfaceFix
