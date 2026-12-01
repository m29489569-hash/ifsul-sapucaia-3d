--!strict
-- Alinha visualmente as lentes dos semáforos (TrafficLight_Cantilever / TrafficLight_Pedestal, marcados com a
-- tag "IFSulTrafficLight" pelo servidor) ao estado determinístico calculado de workspace:GetServerTimeNow().
-- Não usa RemoteEvents: estado = f(relógio sincronizado, nó, grupo).

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local TrafficConfig = require(IFSulFolder:WaitForChild("TrafficConfig"))
local TrafficMath = require(IFSulFolder:WaitForChild("TrafficMath"))
local TrafficGraph = require(script.Parent:WaitForChild("TrafficGraph"))

local KIND_RED, KIND_YELLOW, KIND_GREEN = 1, 2, 3

type Lens = {
	part: BasePart,
	kind: number,
	onColor: Color3,
	offColor: Color3,
	onMaterial: Enum.Material,
	lit: boolean?,
}

type Tracked = {
	model: Model,
	lenses: { Lens },
	nodeKey: string?,
	group: number?,
	lastPos: Vector3,
	lastState: number,
	associated: boolean,
}

local TrafficSignals = {}

local tracked: { [Model]: Tracked } = {}
local OFF_DARK = Color3.fromRGB(14, 16, 18)
local ASSOC_RADIUS = 7.0

local function classify(color: Color3): number?
	local h, s, v = color:ToHSV()
	if s < 0.35 or v < 0.45 then
		return nil
	end
	if h < 0.05 or h > 0.93 then
		return KIND_RED
	elseif h >= 0.08 and h <= 0.17 then
		return KIND_YELLOW
	elseif h >= 0.25 and h <= 0.45 then
		return KIND_GREEN
	end
	return nil
end

local function collectLenses(model: Model): { Lens }
	local out: { Lens } = {}
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("BasePart") and d.Material == Enum.Material.Neon then
			local kind = classify(d.Color)
			if kind then
				table.insert(out, {
					part = d,
					kind = kind,
					onColor = d.Color,
					offColor = d.Color:Lerp(OFF_DARK, 0.88),
					onMaterial = Enum.Material.Neon,
					lit = nil,
				})
			end
		end
	end
	return out
end

-- Associa o semáforo físico ao nó/grupo do grafo (aresta explícita quando houver; senão, pela orientação).
local function associate(t: Tracked)
	local pos = t.model:GetPivot().Position
	t.lastPos = pos
	local best: any = nil
	local bestD = ASSOC_RADIUS * ASSOC_RADIUS
	for _, l in ipairs(TrafficGraph.lights) do
		local dx, dz = l.x - pos.X, l.z - pos.Z
		local d = dx * dx + dz * dz
		if d < bestD then
			bestD = d
			best = l
		end
	end
	t.associated = false
	t.nodeKey = nil
	t.group = nil
	if not best then
		return
	end

	local nodeKey: string? = best.n
	if not nodeKey then
		-- nó semaforizado mais próximo
		local nd = (35 * TrafficConfig.SPM) ^ 2
		for key, node in pairs(TrafficGraph.nodes) do
			if node.sg then
				local dx, dz = node.x - best.x, node.z - best.z
				local d = dx * dx + dz * dz
				if d < nd then
					nd = d
					nodeKey = key
				end
			end
		end
	end
	local node = if nodeKey then TrafficGraph.nodes[nodeKey] else nil
	if not (nodeKey and node and node.sg) then
		return
	end

	local group: number? = nil
	if best.e and node.sg[best.e] ~= nil then
		group = node.sg[best.e]
	else
		-- o semáforo encara o tráfego que chega: aproximação com sentido ≈ -frente do semáforo
		local fx, fz = math.sin(best.yaw), math.cos(best.yaw)
		local bestDot = -2
		for ek, g in pairs(node.sg) do
			local edge = TrafficGraph.edges[ek]
			if edge then
				local pts = edge.pts
				local n = #pts
				local a, b
				if edge.to == nodeKey then
					a, b = pts[n - 1], pts[n]
				else
					a, b = pts[2], pts[1]
				end
				local dx, dz = b.X - a.X, b.Z - a.Z
				local l = math.sqrt(dx * dx + dz * dz)
				if l > 1e-3 then
					local dot = -(dx * fx + dz * fz) / l
					if dot > bestDot then
						bestDot = dot
						group = g
					end
				end
			end
		end
	end
	if group == nil then
		return
	end
	t.nodeKey = nodeKey
	t.group = group
	t.associated = true
end

local function track(inst: Instance)
	if not inst:IsA("Model") or tracked[inst] then
		return
	end
	local t: Tracked = {
		model = inst,
		lenses = collectLenses(inst),
		nodeKey = nil,
		group = nil,
		lastPos = Vector3.zero,
		lastState = -1,
		associated = false,
	}
	tracked[inst] = t
	associate(t)
end

local function untrack(inst: Instance)
	if inst:IsA("Model") then
		tracked[inst] = nil
	end
end

local function applyState(t: Tracked, state: number)
	if t.lastState == state then
		return
	end
	t.lastState = state
	local activeKind = if state == TrafficConfig.SIGNAL_STATE_GREEN
		then KIND_GREEN
		elseif state == TrafficConfig.SIGNAL_STATE_YELLOW then KIND_YELLOW
		else KIND_RED
	for _, lens in ipairs(t.lenses) do
		local on = lens.kind == activeKind
		if lens.lit ~= on then
			lens.lit = on
			lens.part.Color = if on then lens.onColor else lens.offColor
			lens.part.Material = if on then lens.onMaterial else Enum.Material.SmoothPlastic
		end
	end
end

function TrafficSignals.Init()
	for _, inst in ipairs(CollectionService:GetTagged(TrafficConfig.TRAFFIC_LIGHT_TAG)) do
		track(inst)
	end
	CollectionService:GetInstanceAddedSignal(TrafficConfig.TRAFFIC_LIGHT_TAG):Connect(track)
	CollectionService:GetInstanceRemovedSignal(TrafficConfig.TRAFFIC_LIGHT_TAG):Connect(untrack)
end

-- Reavalia semáforos tracked (chamado a ~5 Hz pelo controlador).
function TrafficSignals.Step(camPos: Vector3)
	local now = Workspace:GetServerTimeNow()
	local maxDistSq = (420 ^ 2)
	for model, t in pairs(tracked) do
		if not model:IsDescendantOf(Workspace) then
			continue
		end
		local pos = model:GetPivot().Position
		local dx, dz = pos.X - camPos.X, pos.Z - camPos.Z
		if dx * dx + dz * dz > maxDistSq then
			continue
		end
		local mx, mz = pos.X - t.lastPos.X, pos.Z - t.lastPos.Z
		if not t.associated or mx * mx + mz * mz > 4 then
			associate(t)
			t.lastState = -1
		end
		if t.associated and t.nodeKey and t.group ~= nil then
			local state = TrafficMath.SignalState(t.nodeKey, t.group, now)
			applyState(t, state)
		end
	end
end

return TrafficSignals
