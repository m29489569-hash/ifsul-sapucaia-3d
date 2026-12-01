--!strict
-- Pool fixo de veículos (clones dos templates normalizados) com movimentação via Workspace:BulkMoveTo,
-- LOD de sombras e luzes emissivas (faróis, lanternas, freio, setas) sem PointLight por carro.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local TrafficConfig = require(IFSulFolder:WaitForChild("TrafficConfig"))
local TrafficGraph = require(script.Parent:WaitForChild("TrafficGraph"))

export type Vehicle = {
	id: number,
	active: boolean,
	model: Model,
	parts: { BasePart },
	offsets: { CFrame },
	cfBuf: { CFrame },
	lamps: { [string]: BasePart },
	lampState: number,
	tier: number, -- 1 perto, 2 médio, 3 longe
	templateName: string,
	length: number,
	width: number,
	wheelBase: number,
	-- perfil do motorista
	speedFactor: number,
	aMax: number,
	headway: number,
	profileName: string,
	-- estado da simulação
	seg: TrafficGraph.Seg?,
	prevSeg: TrafficGraph.Seg?,
	plan: { TrafficGraph.Seg },
	s: number,
	v: number,
	hint: number,
	lateral: number,
	lateralStart: number,
	laneChangeT: number,
	laneCooldown: number,
	nudge: number,
	nudgeTarget: number,
	waitTime: number,
	stoppedTime: number,
	crossing: boolean,
	noRoute: boolean,
	braking: boolean,
	signalL: boolean,
	signalR: boolean,
	pos: Vector3,
	dirX: number,
	dirZ: number,
	camDistSq: number,
	nextUpdate: number,
	nextSlow: number,
	accDt: number,
	forceGo: boolean,
	pedBlockUntil: number,
	spotLight: SpotLight?,
}

local TrafficVehicles = {}

local pool: { Vehicle } = {}
local freeList: { Vehicle } = {}
local activeFolder: Folder? = nil
local nextId = 1
local lampNames = { "HL_L", "HL_R", "TL_L", "TL_R", "IN_FL", "IN_FR", "IN_RL", "IN_RR" }

local TAIL_BRAKE = Color3.fromRGB(255, 32, 32)
local TAIL_NIGHT = Color3.fromRGB(150, 14, 14)

function TrafficVehicles.GetActiveFolder(): Folder
	if activeFolder and activeFolder.Parent then
		return activeFolder
	end
	local f = Workspace:FindFirstChild(TrafficConfig.WORKSPACE_FOLDER_NAME)
	if not (f and f:IsA("Folder")) then
		f = Instance.new("Folder")
		f.Name = TrafficConfig.WORKSPACE_FOLDER_NAME
		f.Parent = Workspace
	end
	activeFolder = f :: Folder
	return f :: Folder
end

local function createVehicle(template: Model): Vehicle
	local model = template:Clone()
	local parts: { BasePart } = {}
	local offsets: { CFrame } = {}
	local lamps: { [string]: BasePart } = {}
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("BasePart") then
			table.insert(parts, d)
			table.insert(offsets, d.CFrame)
			if table.find(lampNames, d.Name) then
				lamps[d.Name] = d
			end
		end
	end
	local v: Vehicle = {
		id = nextId,
		active = false,
		model = model,
		parts = parts,
		offsets = offsets,
		cfBuf = table.create(#parts, CFrame.identity),
		lamps = lamps,
		lampState = -1,
		tier = 0,
		templateName = template.Name,
		length = (template:GetAttribute("Length") :: number?) or 13,
		width = (template:GetAttribute("Width") :: number?) or 6.5,
		wheelBase = (template:GetAttribute("WheelBase") :: number?) or 8,
		speedFactor = 1,
		aMax = 2,
		headway = 1.3,
		profileName = "normal",
		seg = nil,
		prevSeg = nil,
		plan = {},
		s = 0,
		v = 0,
		hint = 1,
		lateral = 0,
		lateralStart = 0,
		laneChangeT = 1,
		laneCooldown = 0,
		nudge = 0,
		nudgeTarget = 0,
		waitTime = 0,
		stoppedTime = 0,
		crossing = false,
		noRoute = false,
		braking = false,
		signalL = false,
		signalR = false,
		pos = Vector3.zero,
		dirX = 0,
		dirZ = 1,
		camDistSq = 0,
		nextUpdate = 0,
		nextSlow = 0,
		accDt = 0,
		forceGo = false,
		pedBlockUntil = 0,
		spotLight = nil,
	}
	nextId += 1
	model.Name = "Traffic_" .. template.Name .. "_" .. tostring(v.id)
	return v
end

-- Constrói o pool fixo ao longo de vários frames (sem travar o carregamento do cliente).
function TrafficVehicles.BuildPool(templates: { Model }, count: number, perFrame: number)
	local built = 0
	while built < count do
		for _ = 1, perFrame do
			if built >= count then
				break
			end
			local tmpl = templates[(built % #templates) + 1]
			local v = createVehicle(tmpl)
			table.insert(pool, v)
			table.insert(freeList, v)
			built += 1
		end
		RunService.Heartbeat:Wait()
	end
end

function TrafficVehicles.GetPool(): { Vehicle }
	return pool
end

function TrafficVehicles.PoolSize(): number
	return #pool
end

function TrafficVehicles.Acquire(): Vehicle?
	local n = #freeList
	if n == 0 then
		return nil
	end
	local v = freeList[n]
	freeList[n] = nil
	return v
end

function TrafficVehicles.Release(v: Vehicle)
	if v.spotLight then
		v.spotLight.Parent = nil
		v.spotLight = nil
	end
	v.active = false
	v.model.Parent = nil
	v.seg = nil
	v.prevSeg = nil
	table.clear(v.plan)
	v.lampState = -1
	v.tier = 0
	table.insert(freeList, v)
end

-- Move todas as peças ancoradas do veículo em uma única chamada (offsets locais pré-calculados).
function TrafficVehicles.MoveTo(v: Vehicle, cf: CFrame)
	local buf = v.cfBuf
	local offsets = v.offsets
	for i = 1, #offsets do
		buf[i] = cf * offsets[i]
	end
	Workspace:BulkMoveTo(v.parts, buf, Enum.BulkMoveMode.FireCFrameChanged)
end

function TrafficVehicles.Show(v: Vehicle)
	v.active = true
	v.model.Parent = TrafficVehicles.GetActiveFolder()
end

-- LOD: sombras somente em veículos próximos.
function TrafficVehicles.SetTier(v: Vehicle, tier: number)
	if v.tier == tier then
		return
	end
	local shadow = tier == 1
	local lamps = v.lamps
	for _, p in ipairs(v.parts) do
		if not lamps[p.Name] then
			p.CastShadow = shadow
		end
	end
	v.tier = tier
end

-- Luzes emissivas: noite (faróis + lanternas), freio e setas; só escreve propriedades quando o estado muda.
function TrafficVehicles.UpdateLights(v: Vehicle, night: boolean, brake: boolean, blinkOn: boolean)
	local indL = v.signalL and blinkOn
	local indR = v.signalR and blinkOn
	local state = (if night then 1 else 0) + (if brake then 2 else 0) + (if indL then 4 else 0) + (if indR then 8 else 0)
	if state == v.lampState then
		return
	end
	v.lampState = state
	local lamps = v.lamps
	local headT = if night then 0 else 1
	for _, n in ipairs({ "HL_L", "HL_R" }) do
		local p = lamps[n]
		if p then
			p.Transparency = headT
		end
	end
	for _, n in ipairs({ "TL_L", "TL_R" }) do
		local p = lamps[n]
		if p then
			if brake then
				p.Color = TAIL_BRAKE
				p.Transparency = 0
			elseif night then
				p.Color = TAIL_NIGHT
				p.Transparency = 0.1
			else
				p.Transparency = 1
			end
		end
	end
	-- esquerda: IN_FL / IN_RL; direita: IN_FR / IN_RR
	local fl, rl = lamps["IN_FL"], lamps["IN_RL"]
	local fr, rr = lamps["IN_FR"], lamps["IN_RR"]
	local tl = if indL then 0 else 1
	local tr = if indR then 0 else 1
	if fl then
		fl.Transparency = tl
	end
	if rl then
		rl.Transparency = tl
	end
	if fr then
		fr.Transparency = tr
	end
	if rr then
		rr.Transparency = tr
	end
end

-- Poucos focos reais (SpotLight) apenas nos veículos mais próximos do jogador, à noite.
local spotPool: { SpotLight } = {}

function TrafficVehicles.AssignRealLights(candidates: { Vehicle }, enabled: boolean)
	local maxLights = TrafficConfig.MAX_REAL_LIGHTS
	if #spotPool == 0 then
		for _ = 1, maxLights do
			local l = Instance.new("SpotLight")
			l.Name = "TrafficHeadlight"
			l.Face = Enum.NormalId.Front
			l.Angle = 75
			l.Range = 38
			l.Brightness = 1.6
			l.Color = Color3.fromRGB(255, 240, 205)
			l.Shadows = false
			table.insert(spotPool, l)
		end
	end
	-- libera focos de quem saiu da seleção
	local selected: { [Vehicle]: boolean } = {}
	if enabled then
		for i = 1, math.min(maxLights, #candidates) do
			selected[candidates[i]] = true
		end
	end
	for _, v in ipairs(pool) do
		if v.spotLight and not selected[v] then
			v.spotLight.Parent = nil
			table.insert(spotPool, v.spotLight)
			v.spotLight = nil
		end
	end
	for v in pairs(selected) do
		if not v.spotLight then
			local l = table.remove(spotPool)
			local head = v.lamps["HL_L"]
			if l and head then
				l.Parent = head
				v.spotLight = l
			elseif l then
				table.insert(spotPool, l)
			end
		end
	end
end

return TrafficVehicles
