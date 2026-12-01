--!strict
-- Sanitiza, normaliza e replica os templates de ServerStorage.IFSul_CityAssets.ParkedCars para
-- ReplicatedStorage.IFSul.TrafficTemplates (usados pelo pool de tráfego no cliente).
--
-- Contrato de cada template normalizado:
--   * origem do modelo no centro do chão do veículo (y = 0 = base das rodas), frente = -Z;
--   * peças Anchored/Massless, sem colisão/toque/consulta; sem scripts, luzes, sons, humanoides, juntas;
--   * atributos Length / Width / Height / WheelBase / PartCount;
--   * peças emissivas leves (Neon, invisíveis por padrão): HL_L HL_R TL_L TL_R IN_FL IN_FR IN_RL IN_RR.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local Workspace = game:GetService("Workspace")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local TrafficConfig = require(IFSulFolder:WaitForChild("TrafficConfig"))

local TrafficTemplates = {}

local SCRATCH_ORIGIN = CFrame.new(0, 6000, 0)
local LAMP_PART_NAMES = { "HL_L", "HL_R", "TL_L", "TL_R", "IN_FL", "IN_FR", "IN_RL", "IN_RR" }
TrafficTemplates.LampPartNames = LAMP_PART_NAMES

local function isForbidden(inst: Instance): boolean
	return inst:IsA("LuaSourceContainer")
		or inst:IsA("Sound")
		or inst:IsA("Light")
		or inst:IsA("Constraint")
		or inst:IsA("JointInstance")
		or inst:IsA("WeldConstraint")
		or inst:IsA("Humanoid")
		or inst:IsA("Seat")
		or inst:IsA("VehicleSeat")
		or inst:IsA("ParticleEmitter")
		or inst:IsA("Fire")
		or inst:IsA("Smoke")
		or inst:IsA("Sparkles")
		or inst:IsA("Trail")
		or inst:IsA("Beam")
		or inst:IsA("BodyMover")
		or inst:IsA("ClickDetector")
		or inst:IsA("ProximityPrompt")
		or inst:IsA("ForceField")
end

local function collectParts(model: Model): { BasePart }
	local parts: { BasePart } = {}
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("BasePart") then
			table.insert(parts, d)
		end
	end
	return parts
end

local function applyPhysicalState(part: BasePart, queryable: boolean)
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = queryable
	part.Massless = true
	part.Locked = true
end

-- AABB (no espaço do pivô P) de todas as peças.
local function computeAabb(parts: { BasePart }, pivotInv: CFrame): (Vector3, Vector3)
	local mn = Vector3.new(math.huge, math.huge, math.huge)
	local mx = Vector3.new(-math.huge, -math.huge, -math.huge)
	for _, p in ipairs(parts) do
		local rel = pivotInv * p.CFrame
		local h = p.Size * 0.5
		for sx = -1, 1, 2 do
			for sy = -1, 1, 2 do
				for sz = -1, 1, 2 do
					local c = rel:PointToWorldSpace(Vector3.new(h.X * sx, h.Y * sy, h.Z * sz))
					mn = Vector3.new(math.min(mn.X, c.X), math.min(mn.Y, c.Y), math.min(mn.Z, c.Z))
					mx = Vector3.new(math.max(mx.X, c.X), math.max(mx.Y, c.Y), math.max(mx.Z, c.Z))
				end
			end
		end
	end
	return mn, mx
end

-- Heurística do eixo frontal: painel/volante ficam na frente; bancos/encostos atrás.
local function detectFrontSign(parts: { BasePart }, pivotInv: CFrame): number
	local dashSum, dashN, seatSum, seatN = 0, 0, 0, 0
	for _, p in ipairs(parts) do
		local n = string.lower(p.Name)
		local z = (pivotInv * p.CFrame).Position.Z
		if string.find(n, "dashboard") or string.find(n, "steering") or string.find(n, "speaker") then
			dashSum += z
			dashN += 1
		elseif string.find(n, "seat") or string.find(n, "headrest") then
			seatSum += z
			seatN += 1
		end
	end
	if dashN > 0 and seatN > 0 then
		return if dashSum / dashN < seatSum / seatN then -1 else 1
	end
	return -1
end

local function makeLamp(parent: Model, name: string, localPos: Vector3, size: Vector3, color: Color3)
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.Material = Enum.Material.Neon
	p.Color = color
	p.Transparency = 1
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	applyPhysicalState(p, false)
	p.CFrame = CFrame.new(localPos)
	p.Parent = parent
end

-- Raycast no eixo Z (espaço normalizado) para achar a superfície real da carroceria à altura/lateral da lanterna.
local function probeSurfaceZ(model: Model, x: number, y: number, fromFront: boolean, length: number, fallback: number): number
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { model }
	local startZ = if fromFront then -length * 0.5 - 3 else length * 0.5 + 3
	local dirZ = if fromFront then length * 0.5 else -length * 0.5
	local origin = SCRATCH_ORIGIN:PointToWorldSpace(Vector3.new(x, y, startZ))
	local res = Workspace:Raycast(origin, Vector3.new(0, 0, dirZ * 2 + (if fromFront then 3 else -3)), params)
	if res then
		local lp = SCRATCH_ORIGIN:PointToObjectSpace(res.Position)
		return lp.Z
	end
	return fallback
end

local function normalizeTemplate(template: Model): Model?
	local clone = template:Clone()
	clone.Name = template.Name

	for _, d in ipairs(clone:GetDescendants()) do
		if d.Parent and isForbidden(d) then
			d:Destroy()
		end
	end

	local parts = collectParts(clone)
	if #parts == 0 then
		clone:Destroy()
		return nil
	end
	for _, p in ipairs(parts) do
		applyPhysicalState(p, true) -- consultável apenas durante a normalização (raycast das lanternas)
	end

	local pivot = clone:GetPivot()
	local pivotInv = pivot:Inverse()
	local mn, mx = computeAabb(parts, pivotInv)
	local extent = mx - mn

	-- Eixo longitudinal: Z do pivô (padrão dos assets); se X for maior, gira 90°.
	local yawFix = if extent.X > extent.Z * 1.15 then CFrame.Angles(0, math.rad(90), 0) else CFrame.identity
	if yawFix ~= CFrame.identity then
		pivot = pivot * yawFix
		pivotInv = pivot:Inverse()
		mn, mx = computeAabb(parts, pivotInv)
		extent = mx - mn
	end

	local frontSign = detectFrontSign(parts, pivotInv)
	local center = (mn + mx) * 0.5
	local basis = pivot * CFrame.new(center.X, mn.Y, center.Z)
	if frontSign > 0 then
		basis = basis * CFrame.Angles(0, math.pi, 0)
	end
	local toLocal = basis:Inverse()

	-- Reposiciona tudo no espaço normalizado e o instala na área de trabalho temporária (raycast).
	for _, p in ipairs(parts) do
		p.CFrame = SCRATCH_ORIGIN * (toLocal * p.CFrame)
	end
	clone.WorldPivot = SCRATCH_ORIGIN
	clone.Parent = Workspace

	local length = extent.Z
	local width = extent.X
	local height = extent.Y
	local halfW = width * 0.5

	local hlY = math.clamp(height * 0.30, 1.1, 2.4)
	local tlY = math.clamp(height * 0.33, 1.2, 2.5)
	local frontZ = probeSurfaceZ(clone, halfW * 0.6, hlY, true, length, -length * 0.5)
	local rearZ = probeSurfaceZ(clone, halfW * 0.6, tlY, false, length, length * 0.5)

	-- Volta as peças da carroceria para o espaço local (origem identidade) ANTES de criar as lanternas locais.
	local inv = SCRATCH_ORIGIN:Inverse()
	for _, p in ipairs(parts) do
		p.CFrame = inv * p.CFrame
		applyPhysicalState(p, false)
	end
	clone.Parent = nil
	clone.WorldPivot = CFrame.identity

	local lampW = math.clamp(width * 0.16, 0.7, 1.4)
	local lampH = 0.38
	local lampD = 0.12
	local white = Color3.fromRGB(255, 244, 214)
	local red = Color3.fromRGB(255, 28, 28)
	local amber = Color3.fromRGB(255, 160, 20)
	local xHead = halfW * 0.62
	local xInd = halfW * 0.80

	makeLamp(clone, "HL_L", Vector3.new(-xHead, hlY, frontZ - lampD * 0.4), Vector3.new(lampW, lampH, lampD), white)
	makeLamp(clone, "HL_R", Vector3.new(xHead, hlY, frontZ - lampD * 0.4), Vector3.new(lampW, lampH, lampD), white)
	makeLamp(clone, "TL_L", Vector3.new(-xHead, tlY, rearZ + lampD * 0.4), Vector3.new(lampW, lampH, lampD), red)
	makeLamp(clone, "TL_R", Vector3.new(xHead, tlY, rearZ + lampD * 0.4), Vector3.new(lampW, lampH, lampD), red)
	makeLamp(clone, "IN_FL", Vector3.new(-xInd, hlY - 0.12, frontZ - lampD * 0.4), Vector3.new(lampW * 0.5, lampH * 0.8, lampD), amber)
	makeLamp(clone, "IN_FR", Vector3.new(xInd, hlY - 0.12, frontZ - lampD * 0.4), Vector3.new(lampW * 0.5, lampH * 0.8, lampD), amber)
	makeLamp(clone, "IN_RL", Vector3.new(-xInd, tlY + 0.28, rearZ + lampD * 0.4), Vector3.new(lampW * 0.5, lampH * 0.8, lampD), amber)
	makeLamp(clone, "IN_RR", Vector3.new(xInd, tlY + 0.28, rearZ + lampD * 0.4), Vector3.new(lampW * 0.5, lampH * 0.8, lampD), amber)

	local finalParts = collectParts(clone)

	clone:SetAttribute("Length", length)
	clone:SetAttribute("Width", width)
	clone:SetAttribute("Height", height)
	clone:SetAttribute("WheelBase", length * 0.62)
	clone:SetAttribute("PartCount", #finalParts)
	clone:SetAttribute("FrontSign", frontSign)
	clone:SetAttribute("Normalized", true)
	return clone
end

-- Executa a normalização completa e publica os templates. Idempotente.
function TrafficTemplates.Publish(): Folder?
	local existing = IFSulFolder:FindFirstChild(TrafficConfig.TEMPLATE_FOLDER_NAME)
	if existing and existing:IsA("Folder") and existing:GetAttribute("Ready") == true then
		return existing
	end
	if existing then
		existing:Destroy()
	end

	local assets = ServerStorage:FindFirstChild("IFSul_CityAssets")
	local source = if assets then assets:FindFirstChild("ParkedCars") else nil
	if not source then
		warn("[Traffic] ServerStorage.IFSul_CityAssets.ParkedCars não encontrado; tráfego desativado.")
		return nil
	end

	local folder = Instance.new("Folder")
	folder.Name = TrafficConfig.TEMPLATE_FOLDER_NAME

	local list: { Model } = {}
	for _, c in ipairs(source:GetChildren()) do
		if c:IsA("Model") then
			table.insert(list, c)
		end
	end
	table.sort(list, function(a: Model, b: Model): boolean
		return a.Name < b.Name
	end)

	for _, tmpl in ipairs(list) do
		local ok, result = pcall(normalizeTemplate, tmpl)
		if ok and result then
			result.Parent = folder
		else
			warn("[Traffic] Falha ao normalizar template", tmpl.Name, result)
		end
		task.wait()
	end

	local count = #folder:GetChildren()
	folder:SetAttribute("ExpectedCount", count)
	folder:SetAttribute("Ready", count > 0)
	folder.Parent = IFSulFolder
	return folder
end

return TrafficTemplates
