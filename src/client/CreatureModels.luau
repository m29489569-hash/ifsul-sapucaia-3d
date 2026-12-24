--!strict
-- Modelos das criaturas, montados por código (frente = -Z, origem no chão) e animados por pose.
-- As 10 primeiras estão aqui; as outras 50 ficam em CreatureDesigns.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Mutations = require(ReplicatedStorage:WaitForChild("IFSul"):WaitForChild("Mutations"))
local createDesigns = require(script.Parent:WaitForChild("CreatureDesigns"))

export type Limb = { kind: string, pivot: Vector3, phase: number, index: number }
export type Rig = {
	model: Model,
	parts: { BasePart },
	offsets: { CFrame },
	limbs: { Limb | false },
	height: number,
	hover: number,
	stride: number,
	scale: number,
	rainbow: { number }?, -- tom de cada peça da mutação arco-íris
}

local CreatureModels = {}

local rgb = Color3.fromRGB
local v3 = Vector3.new
local BLACK = rgb(24, 22, 26)
local WHITE = rgb(246, 244, 238)

type Builder = {
	rig: Rig,
	E: (size: Vector3, pos: Vector3, color: Color3, limb: Limb?, rot: Vector3?, material: Enum.Material?) -> BasePart,
	B: (size: Vector3, pos: Vector3, color: Color3, limb: Limb?, rot: Vector3?, material: Enum.Material?) -> BasePart,
	-- Cilindro: size.X é o comprimento, deitado no eixo X
	C: (size: Vector3, pos: Vector3, color: Color3, limb: Limb?, rot: Vector3?, material: Enum.Material?) -> BasePart,
}

local function newBuilder(name: string, height: number): Builder
	local model = Instance.new("Model")
	model.Name = name
	local rig: Rig = {
		model = model,
		parts = {},
		offsets = {},
		limbs = {},
		height = height,
		hover = 0,
		stride = 9,
		scale = 1,
	}
	local function add(
		shape: string,
		size: Vector3,
		pos: Vector3,
		color: Color3,
		limb: Limb?,
		rot: Vector3?,
		material: Enum.Material?
	): BasePart
		local part = Instance.new("Part")
		part.Size = size
		part.Color = color
		part.Material = material or Enum.Material.SmoothPlastic
		part.Anchored = true
		part.CanCollide = false
		part.CanTouch = false
		part.CanQuery = false
		part.TopSurface = Enum.SurfaceType.Smooth
		part.BottomSurface = Enum.SurfaceType.Smooth
		if shape == "cylinder" then
			part.Shape = Enum.PartType.Cylinder
		elseif shape == "ball" then
			local mesh = Instance.new("SpecialMesh")
			mesh.MeshType = Enum.MeshType.Sphere
			mesh.Parent = part
		end
		part.Parent = model
		local r = rot or Vector3.zero
		table.insert(rig.parts, part)
		table.insert(
			rig.offsets,
			CFrame.new(pos) * CFrame.Angles(math.rad(r.X), math.rad(r.Y), math.rad(r.Z))
		)
		table.insert(rig.limbs, limb or false)
		return part
	end
	return {
		rig = rig,
		E = function(size, pos, color, limb, rot, material)
			return add("ball", size, pos, color, limb, rot, material)
		end,
		B = function(size, pos, color, limb, rot, material)
			return add("block", size, pos, color, limb, rot, material)
		end,
		C = function(size, pos, color, limb, rot, material)
			return add("cylinder", size, pos, color, limb, rot, material)
		end,
	}
end

local function limb(kind: string, pivot: Vector3, phase: number?, index: number?): Limb
	return { kind = kind, pivot = pivot, phase = phase or 0, index = index or 0 }
end

local function eyes(b: Builder, x: number, y: number, z: number, size: number, iris: Color3?, l: Limb?)
	for _, side in ipairs({ -1, 1 }) do
		b.E(v3(size, size * 1.1, size * 0.6), v3(x * side, y, z), iris or WHITE, l)
		b.E(v3(size * 0.55, size * 0.65, size * 0.4), v3(x * side, y, z - size * 0.22), BLACK, l)
	end
end

-- Quatro patas com trote diagonal
local function fourLegs(b: Builder, size: Vector3, x: number, zFront: number, zBack: number, color: Color3)
	for _, side in ipairs({ -1, 1 }) do
		b.B(size, v3(x * side, size.Y / 2, zFront), color, limb("leg", v3(x * side, size.Y, zFront), if side < 0 then 0 else math.pi))
		b.B(size, v3(x * side, size.Y / 2, zBack), color, limb("leg", v3(x * side, size.Y, zBack), if side < 0 then math.pi else 0))
	end
end

local function birdLegs(b: Builder, height: number, x: number, color: Color3)
	for _, side in ipairs({ -1, 1 }) do
		local l = limb("leg", v3(x * side, height, 0), if side < 0 then 0 else math.pi)
		b.B(v3(0.16, height, 0.16), v3(x * side, height / 2, 0), color, l)
		b.B(v3(0.4, 0.1, 0.6), v3(x * side, 0.05, -0.15), color, l)
	end
end

local function wings(b: Builder, size: Vector3, x: number, y: number, z: number, color: Color3, tip: Color3?)
	for _, side in ipairs({ -1, 1 }) do
		local l = limb("wing", v3(x * side * 0.85, y + size.Y * 0.4, z), 0, side)
		b.E(size, v3(x * side, y, z), color, l)
		if tip then
			b.E(v3(size.X * 1.05, size.Y * 0.6, size.Z * 0.6), v3(x * side, y - size.Y * 0.1, z + size.Z * 0.32), tip, l)
		end
	end
end

local builders: { [string]: () -> Rig } = {}

function builders.caramelo(): Rig
	local b = newBuilder("Caramelo", 5)
	local fur, light = rgb(214, 148, 74), rgb(240, 196, 134)
	b.E(v3(2, 1.9, 3.7), v3(0, 2.2, 0), fur)
	b.E(v3(1.6, 1.6, 1.8), v3(0, 2, -1), light)
	b.E(v3(1.8, 1.7, 1.7), v3(0, 3.5, -2), fur)
	b.E(v3(0.9, 0.75, 1.2), v3(0, 3.15, -2.9), light)
	b.E(v3(0.42, 0.34, 0.34), v3(0, 3.4, -3.45), BLACK)
	b.E(v3(0.5, 0.12, 0.6), v3(0.1, 2.85, -3.2), rgb(236, 110, 120))
	eyes(b, 0.42, 3.8, -2.68, 0.42)
	b.E(v3(0.4, 1.1, 0.7), v3(-0.9, 3.6, -1.9), rgb(168, 104, 46), nil, v3(0, 0, -16))
	b.E(v3(0.4, 1.1, 0.7), v3(0.9, 3.6, -1.9), rgb(168, 104, 46), nil, v3(0, 0, 16))
	-- Lenço gaúcho
	b.E(v3(1.7, 0.55, 1.6), v3(0, 2.75, -1.5), rgb(206, 34, 40), nil, v3(24, 0, 0))
	b.B(v3(0.8, 0.8, 0.12), v3(0, 2.2, -2.05), rgb(206, 34, 40), nil, v3(0, 0, 45))
	fourLegs(b, v3(0.55, 1.6, 0.55), 0.6, -1.1, 1.15, fur)
	b.E(v3(0.42, 0.42, 1.7), v3(0, 3.2, 2.1), fur, limb("tail", v3(0, 2.7, 1.5)), v3(38, 0, 0))
	return b.rig
end

function builders.pombo(): Rig
	local b = newBuilder("Pombo", 4)
	local gray = rgb(136, 146, 162)
	b.E(v3(1.7, 1.7, 2.5), v3(0, 1.8, 0), gray)
	b.E(v3(1.2, 1.4, 1.2), v3(0, 2.6, -0.85), rgb(58, 128, 112))
	b.E(v3(1.1, 0.7, 1.1), v3(0, 2.35, -0.95), rgb(120, 76, 150))
	b.E(v3(1.1, 1.05, 1.1), v3(0, 3.35, -1.1), rgb(106, 118, 138))
	b.E(v3(0.32, 0.3, 0.75), v3(0, 3.2, -1.8), rgb(60, 56, 60))
	b.E(v3(0.4, 0.22, 0.3), v3(0, 3.4, -1.62), WHITE)
	eyes(b, 0.45, 3.5, -1.42, 0.34, rgb(255, 140, 50))
	wings(b, v3(0.4, 1.3, 2.2), 0.9, 1.95, 0.25, rgb(158, 168, 184), rgb(56, 58, 68))
	b.B(v3(1, 0.16, 1.2), v3(0, 1.7, 1.6), rgb(70, 76, 90), nil, v3(8, 0, 0))
	birdLegs(b, 0.95, 0.38, rgb(226, 104, 104))
	return b.rig
end

function builders.quero_quero(): Rig
	local b = newBuilder("QueroQuero", 5)
	local back = rgb(146, 134, 118)
	b.E(v3(1.6, 1.6, 2.6), v3(0, 2.6, 0), back)
	b.E(v3(1.4, 1.2, 2), v3(0, 2.25, 0.1), WHITE)
	b.E(v3(1.3, 1.25, 1), v3(0, 2.75, -0.95), BLACK)
	b.E(v3(1.1, 1.1, 1.15), v3(0, 3.9, -1.15), rgb(156, 150, 146))
	b.E(v3(0.95, 0.5, 0.5), v3(0, 3.6, -1.6), BLACK)
	b.E(v3(0.3, 0.28, 0.9), v3(0, 3.85, -2), rgb(230, 90, 84))
	b.B(v3(0.12, 0.12, 1.3), v3(0, 4.65, -0.6), BLACK, nil, v3(32, 0, 0))
	eyes(b, 0.45, 4.1, -1.5, 0.36, rgb(236, 50, 50))
	-- Sobrancelhas de bravo
	b.B(v3(0.5, 0.12, 0.12), v3(-0.42, 4.35, -1.66), BLACK, nil, v3(0, 0, -26))
	b.B(v3(0.5, 0.12, 0.12), v3(0.42, 4.35, -1.66), BLACK, nil, v3(0, 0, 26))
	wings(b, v3(0.4, 1.2, 2.2), 0.85, 2.7, 0.3, rgb(120, 112, 98), BLACK)
	b.B(v3(0.9, 0.14, 0.9), v3(0, 2.6, 1.5), BLACK)
	birdLegs(b, 1.8, 0.36, rgb(226, 78, 74))
	return b.rig
end

function builders.capivara(): Rig
	local b = newBuilder("Capivara", 5.4)
	local fur, dark = rgb(150, 102, 62), rgb(104, 68, 42)
	b.E(v3(3, 2.8, 4.8), v3(0, 2.4, 0.1), fur)
	b.E(v3(1.9, 1.9, 2.3), v3(0, 3.4, -2.4), fur)
	b.B(v3(1.4, 1.2, 1.1), v3(0, 3.2, -3.4), dark)
	b.E(v3(0.28, 0.24, 0.2), v3(-0.32, 3.5, -3.96), BLACK)
	b.E(v3(0.28, 0.24, 0.2), v3(0.32, 3.5, -3.96), BLACK)
	eyes(b, 0.72, 3.95, -2.98, 0.36)
	b.E(v3(0.5, 0.55, 0.3), v3(-0.62, 4.35, -1.9), dark)
	b.E(v3(0.5, 0.55, 0.3), v3(0.62, 4.35, -1.9), dark)
	-- Mochila do IFSul
	b.B(v3(1.9, 1.9, 1.2), v3(0, 4.4, 0.8), rgb(47, 158, 65))
	b.B(v3(1.4, 0.8, 0.3), v3(0, 4.05, 1.52), rgb(36, 122, 50))
	b.B(v3(0.36, 0.36, 0.12), v3(0, 4.9, 1.44), rgb(205, 25, 30))
	b.B(v3(0.28, 1.7, 1.5), v3(-0.8, 3.7, -0.3), rgb(30, 98, 42), nil, v3(-28, 0, 0))
	b.B(v3(0.28, 1.7, 1.5), v3(0.8, 3.7, -0.3), rgb(30, 98, 42), nil, v3(-28, 0, 0))
	fourLegs(b, v3(0.75, 1.3, 0.75), 0.85, -1.4, 1.5, dark)
	return b.rig
end

function builders.gamba(): Rig
	local b = newBuilder("Gamba", 4)
	local fur = rgb(116, 114, 124)
	b.E(v3(1.8, 1.7, 3.1), v3(0, 1.9, 0), fur)
	b.E(v3(1.4, 1.3, 1.7), v3(0, 2.7, -1.8), WHITE)
	b.E(v3(0.6, 0.55, 0.9), v3(0, 2.5, -2.6), WHITE)
	b.E(v3(0.32, 0.28, 0.28), v3(0, 2.6, -3.02), rgb(240, 130, 150))
	b.E(v3(1.46, 0.5, 1.1), v3(0, 2.95, -2.08), BLACK)
	eyes(b, 0.36, 2.98, -2.5, 0.36)
	b.E(v3(0.65, 0.7, 0.2), v3(-0.62, 3.45, -1.6), BLACK)
	b.E(v3(0.65, 0.7, 0.2), v3(0.62, 3.45, -1.6), BLACK)
	-- Capa de herói
	b.B(v3(1.7, 0.12, 2.6), v3(0, 3, 0.7), rgb(214, 36, 48), limb("cape", v3(0, 2.9, -0.7)), v3(-6, 0, 0), Enum.Material.Fabric)
	fourLegs(b, v3(0.45, 1.2, 0.45), 0.55, -0.95, 1, rgb(58, 56, 64))
	b.E(v3(0.28, 0.28, 2.8), v3(0, 1.9, 2.7), rgb(232, 168, 168), limb("tail", v3(0, 1.9, 1.4)), v3(10, 0, 0))
	return b.rig
end

function builders.graxaim(): Rig
	local b = newBuilder("Graxaim", 5)
	local fur, gray, dark = rgb(202, 142, 86), rgb(140, 128, 120), rgb(66, 52, 48)
	b.E(v3(1.6, 1.6, 3.5), v3(0, 2.5, 0), fur)
	b.E(v3(1.3, 0.9, 3.1), v3(0, 3, 0.1), gray)
	b.E(v3(1.2, 1.4, 1.1), v3(0, 2.4, -1.4), WHITE)
	b.E(v3(1.5, 1.35, 1.4), v3(0, 3.8, -1.95), fur)
	b.E(v3(0.65, 0.55, 1.4), v3(0, 3.5, -2.9), WHITE)
	b.E(v3(0.32, 0.28, 0.28), v3(0, 3.6, -3.56), BLACK)
	eyes(b, 0.4, 4, -2.5, 0.36, rgb(255, 206, 90))
	b.E(v3(0.6, 1.3, 0.3), v3(-0.5, 4.75, -1.75), dark, nil, v3(0, 0, 12))
	b.E(v3(0.6, 1.3, 0.3), v3(0.5, 4.75, -1.75), dark, nil, v3(0, 0, -12))
	fourLegs(b, v3(0.42, 2, 0.42), 0.5, -1.15, 1.2, dark)
	local tail = limb("tail", v3(0, 2.7, 1.5))
	b.E(v3(1, 1, 2.6), v3(0, 2.8, 2.7), fur, tail, v3(8, 0, 0))
	b.E(v3(0.75, 0.75, 1), v3(0, 3, 3.8), dark, tail)
	return b.rig
end

function builders.coruja(): Rig
	local b = newBuilder("Coruja", 5)
	local brown, cream = rgb(124, 84, 54), rgb(238, 216, 176)
	b.E(v3(2.2, 2.8, 2), v3(0, 2, 0), brown)
	b.E(v3(1.6, 2, 0.9), v3(0, 1.8, -0.66), cream)
	b.E(v3(2.2, 1.8, 1.9), v3(0, 3.8, -0.1), brown)
	for _, side in ipairs({ -1, 1 }) do
		b.E(v3(1.05, 1.1, 0.3), v3(0.5 * side, 3.9, -0.92), cream)
		-- Óculos: aro, lente clara e pupila
		b.E(v3(0.86, 0.86, 0.22), v3(0.5 * side, 3.95, -1.08), rgb(40, 34, 40))
		b.E(v3(0.7, 0.7, 0.24), v3(0.5 * side, 3.95, -1.12), rgb(255, 214, 80))
		b.E(v3(0.34, 0.38, 0.2), v3(0.5 * side, 3.95, -1.24), BLACK)
		b.E(v3(0.35, 0.9, 0.35), v3(0.75 * side, 4.75, -0.1), rgb(92, 60, 38), nil, v3(0, 0, -20 * side))
	end
	b.B(v3(0.3, 0.1, 0.1), v3(0, 3.98, -1.16), rgb(40, 34, 40))
	b.E(v3(0.3, 0.5, 0.35), v3(0, 3.55, -1.1), rgb(240, 160, 40))
	wings(b, v3(0.5, 2, 1.7), 1.15, 2.1, 0.1, rgb(100, 66, 42), rgb(76, 50, 32))
	-- Livro
	b.B(v3(1.3, 1, 0.3), v3(0, 0.9, -1.25), rgb(176, 32, 44), nil, v3(14, 0, 0))
	b.B(v3(1.2, 0.9, 0.18), v3(0.05, 0.94, -1.25), WHITE, nil, v3(14, 0, 0))
	b.rig.hover = 2.2
	return b.rig
end

function builders.joao_de_barro(): Rig
	local b = newBuilder("JoaoDeBarro", 4.4)
	local rust = rgb(178, 98, 50)
	b.E(v3(1.7, 1.7, 2.4), v3(0, 1.9, 0), rust)
	b.E(v3(1.4, 1.4, 1.4), v3(0, 1.8, -0.6), rgb(232, 200, 160))
	b.E(v3(1.4, 1.3, 1.3), v3(0, 3.1, -0.9), rust)
	b.E(v3(0.9, 0.5, 0.7), v3(0, 2.65, -1.25), WHITE)
	b.E(v3(0.28, 0.28, 0.9), v3(0, 3, -1.8), rgb(80, 62, 52))
	eyes(b, 0.42, 3.2, -1.42, 0.36)
	-- Capacete de obra
	b.E(v3(1.5, 1.1, 1.5), v3(0, 3.65, -0.85), rgb(255, 204, 30))
	b.E(v3(1.6, 0.16, 2), v3(0, 3.56, -1.1), rgb(240, 184, 20))
	wings(b, v3(0.4, 1.3, 2), 0.9, 2, 0.25, rgb(140, 74, 38))
	b.B(v3(0.9, 0.14, 1.3), v3(0, 2, 1.6), rgb(196, 86, 40), nil, v3(14, 0, 0))
	birdLegs(b, 1, 0.36, rgb(110, 84, 70))
	-- Tijolo carregado nas costas
	b.B(v3(0.9, 0.5, 0.6), v3(0, 2.95, 0.4), rgb(196, 84, 56), nil, nil, Enum.Material.Brick)
	return b.rig
end

function builders.lobisomem(): Rig
	local b = newBuilder("Lobisomem", 9)
	local fur, dark = rgb(84, 78, 92), rgb(56, 52, 64)
	b.E(v3(3.1, 3.6, 2.2), v3(0, 5.2, 0), fur)
	b.E(v3(3.3, 2, 2.4), v3(0, 5.3, 0), rgb(255, 122, 30))
	b.E(v3(3.34, 0.32, 2.44), v3(0, 5.3, 0), rgb(224, 255, 90), nil, nil, Enum.Material.Neon)
	b.E(v3(2, 1.9, 1.9), v3(0, 7.5, -0.5), fur)
	b.E(v3(1, 0.8, 1.5), v3(0, 7.15, -1.6), dark)
	b.E(v3(0.42, 0.34, 0.34), v3(0, 7.4, -2.3), BLACK)
	for _, side in ipairs({ -1, 1 }) do
		b.E(v3(0.44, 0.3, 0.24), v3(0.46 * side, 7.8, -1.36), rgb(255, 226, 60), nil, v3(0, 0, 18 * side), Enum.Material.Neon)
		b.E(v3(0.6, 1.5, 0.4), v3(0.7 * side, 8.6, -0.3), dark, nil, v3(0, 0, -14 * side))
		b.B(v3(0.16, 0.36, 0.16), v3(0.26 * side, 6.75, -2.05), WHITE)
		local arm = limb("arm", v3(1.8 * side, 6.4, 0), if side < 0 then math.pi else 0)
		b.E(v3(1, 2, 1), v3(1.85 * side, 5.6, 0), fur, arm)
		b.E(v3(0.9, 2, 0.9), v3(1.9 * side, 4.1, -0.3), fur, arm)
		b.E(v3(0.9, 0.7, 1), v3(1.9 * side, 3.1, -0.5), dark, arm)
		local leg = limb("leg", v3(0.75 * side, 3.6, 0), if side < 0 then 0 else math.pi)
		b.B(v3(1.1, 2.2, 1.1), v3(0.75 * side, 2.7, 0), rgb(52, 78, 128), leg, nil, Enum.Material.Fabric)
		b.B(v3(0.8, 1.6, 0.8), v3(0.75 * side, 0.95, 0.1), fur, leg)
		b.E(v3(1, 0.5, 1.6), v3(0.75 * side, 0.25, -0.3), dark, leg)
	end
	b.E(v3(0.8, 0.8, 2.2), v3(0, 3.6, 1.7), dark, limb("tail", v3(0, 3.8, 0.9)), v3(-24, 0, 0))
	b.rig.stride = 7
	return b.rig
end

function builders.boitata(): Rig
	local b = newBuilder("Boitata", 7)
	local neon = Enum.Material.Neon
	local head = limb("snake", Vector3.zero, 0, 0)
	b.E(v3(2.8, 2.2, 3.4), v3(0, 3.4, -3.6), rgb(196, 40, 8), head, nil, neon)
	b.E(v3(2, 1, 1.8), v3(0, 2.7, -4.8), rgb(226, 96, 14), head, nil, neon)
	for _, side in ipairs({ -1, 1 }) do
		b.E(v3(0.95, 1.05, 0.6), v3(0.75 * side, 4, -4.8), rgb(255, 252, 220), head, nil, neon)
		b.E(v3(0.34, 0.8, 0.4), v3(0.75 * side, 4, -5.04), BLACK, head)
		b.E(v3(0.5, 2, 0.6), v3(0.9 * side, 5, -3), rgb(236, 140, 20), head, v3(-34, 0, -20 * side), neon)
	end
	local segments = 11
	for i = 1, segments do
		local k = i / segments
		local width = 2.3 * (1 - k * 0.72)
		local z = -2.4 + i * 1.35
		local color = rgb(196, 40, 8):Lerp(rgb(236, 130, 20), k)
		local l = limb("snake", Vector3.zero, 0, i)
		local segment = b.E(v3(width, width, 2.1), v3(0, 2.2 - k * 0.9, z), color, l, nil, neon)
		b.E(v3(width * 0.3, width * 0.9, width * 0.5), v3(0, 2.2 - k * 0.9 + width * 0.65, z), rgb(240, 150, 30), l, v3(-24, 0, 0), neon)
		if i % 4 == 1 then
			local fire = Instance.new("Fire")
			fire.Size = 5 * (1 - k * 0.5)
			fire.Heat = 7
			fire.Color = rgb(255, 130, 30)
			fire.SecondaryColor = rgb(255, 60, 20)
			fire.Parent = segment
		end
	end
	local light = Instance.new("PointLight")
	light.Color = rgb(255, 140, 50)
	light.Brightness = 3
	light.Range = 26
	light.Parent = b.rig.parts[1]
	b.rig.hover = 0.6
	return b.rig
end

for id, build in
	pairs(createDesigns({
		newBuilder = newBuilder,
		limb = limb,
		eyes = eyes,
		fourLegs = fourLegs,
		birdLegs = birdLegs,
		wings = wings,
	}))
do
	builders[id] = build
end

function CreatureModels.Has(id: string): boolean
	return builders[id] ~= nil
end

-- Pinta e redimensiona conforme a mutação. Olhos e detalhes pretos continuam pretos.
local function applyMutation(rig: Rig, id: string)
	local m = Mutations.Get(id)
	if not m then
		return
	end
	if id == "ouro" or id == "raio" or id == "arco_iris" then
		local hues: { number } = {}
		for i, part in ipairs(rig.parts) do
			local dark = part.Color.R + part.Color.G + part.Color.B < 0.4
			if dark then
				hues[i] = -1
				continue
			end
			local _, _, value = part.Color:ToHSV()
			hues[i] = (rig.offsets[i].Position.Z * 0.09 + rig.offsets[i].Position.Y * 0.05) % 1
			if id == "ouro" then
				part.Color = rgb(255, 196, 38):Lerp(rgb(255, 240, 150), value * 0.5)
				part.Material = Enum.Material.Metal
				part.Reflectance = 0.25
			elseif id == "raio" then
				part.Color = rgb(28, 96, 190):Lerp(rgb(170, 244, 255), value)
				part.Material = if i % 3 == 0 then Enum.Material.Neon else Enum.Material.SmoothPlastic
			end
		end
		if id == "arco_iris" then
			rig.rainbow = hues
		end
		local sparkles = Instance.new("ParticleEmitter")
		sparkles.Color = ColorSequence.new(m.color)
		sparkles.LightEmission = 1
		sparkles.Size = NumberSequence.new(0.5, 0)
		sparkles.Lifetime = NumberRange.new(0.5, 1)
		sparkles.Rate = 14
		sparkles.Speed = NumberRange.new(2, 5)
		sparkles.SpreadAngle = Vector2.new(180, 180)
		sparkles.Parent = rig.parts[1]
		local light = Instance.new("PointLight")
		light.Color = m.color
		light.Brightness = 2
		light.Range = 16
		light.Parent = rig.parts[1]
	end
	if m.scale ~= 1 then
		CreatureModels.Scale(rig, m.scale)
	end
end

function CreatureModels.Build(id: string, mutation: string?): Rig
	local builder = builders[id] or builders.caramelo
	local rig = builder()
	if mutation then
		applyMutation(rig, mutation)
	end
	return rig
end

-- Redimensiona um rig recém-criado (carga nas costas e lendas)
function CreatureModels.Scale(rig: Rig, factor: number)
	local scaled: { [Limb]: Limb } = {}
	for i, part in ipairs(rig.parts) do
		part.Size *= factor
		local offset = rig.offsets[i]
		rig.offsets[i] = offset.Rotation + offset.Position * factor
		local l = rig.limbs[i]
		if l then
			local copy = scaled[l]
			if not copy then
				copy = table.clone(l)
				copy.pivot = l.pivot * factor
				scaled[l] = copy
			end
			rig.limbs[i] = copy
		end
		for _, effect in ipairs(part:GetChildren()) do
			if effect:IsA("Fire") then
				effect.Size *= factor
			elseif effect:IsA("PointLight") then
				effect.Range = math.min(60, effect.Range * factor)
			end
		end
	end
	rig.height *= factor
	rig.hover *= factor
	rig.scale *= factor
end

local function limbCFrame(l: Limb, t: number, pace: number, stride: number, scale: number): CFrame
	local pivot = CFrame.new(l.pivot)
	if l.kind == "leg" then
		return pivot * CFrame.Angles(math.sin(t * stride * (0.6 + pace) + l.phase) * 0.75 * math.min(1, pace * 1.6), 0, 0) * pivot:Inverse()
	elseif l.kind == "arm" then
		return pivot * CFrame.Angles(math.sin(t * stride * (0.6 + pace) + l.phase) * 0.9 * math.min(1, pace * 1.6), 0, 0) * pivot:Inverse()
	elseif l.kind == "wing" then
		local flap = if pace > 0.05 then 0.75 + math.sin(t * 24) * 0.75 else math.max(0, math.sin(t * 1.7) - 0.85) * 3
		return pivot * CFrame.Angles(0, 0, flap * l.index) * pivot:Inverse()
	elseif l.kind == "tail" then
		return pivot * CFrame.Angles(0, math.sin(t * (if pace > 0.05 then 12 else 6)) * 0.4, 0) * pivot:Inverse()
	elseif l.kind == "wheel" then
		return pivot * CFrame.Angles(-t * 14 * math.min(1.4, pace), 0, 0) * pivot:Inverse()
	elseif l.kind == "bellows" then
		return CFrame.new(math.sin(t * 5) * 0.22 * l.index * scale, 0, 0)
	elseif l.kind == "jaw" then
		return pivot * CFrame.Angles(math.max(0, math.sin(t * 7)) * -0.5, 0, 0) * pivot:Inverse()
	elseif l.kind == "cape" then
		return pivot * CFrame.Angles(0.25 * pace + math.sin(t * 9) * 0.08, 0, 0) * pivot:Inverse()
	elseif l.kind == "snake" then
		local sway = math.sin(t * 5 - l.index * 0.65)
		return CFrame.new(sway * (0.35 + l.index * 0.09) * scale, math.sin(t * 3.4 - l.index * 0.5) * 0.3 * scale, 0)
	end
	return CFrame.identity
end

-- pace: 0 parada, ~1 em fuga. direct = true para ViewportFrame (fora do Workspace).
function CreatureModels.Pose(rig: Rig, root: CFrame, t: number, pace: number, direct: boolean?)
	local bob = if pace > 0.05
		then math.abs(math.sin(t * rig.stride * (0.6 + pace))) * 0.35
		else math.sin(t * 2.2) * 0.06
	local base = root * CFrame.new(0, bob * rig.scale + rig.hover * (1 + math.sin(t * 2.6) * 0.12), 0)
	local rainbow = rig.rainbow
	if rainbow then
		for i, part in ipairs(rig.parts) do
			if rainbow[i] >= 0 then
				part.Color = Color3.fromHSV((rainbow[i] + t * 0.35) % 1, 0.75, 1)
			end
		end
	end
	local frames = table.create(#rig.parts) :: { CFrame }
	for i, offset in ipairs(rig.offsets) do
		local l = rig.limbs[i]
		frames[i] = if l then base * limbCFrame(l, t, pace, rig.stride, rig.scale) * offset else base * offset
	end
	if direct then
		for i, part in ipairs(rig.parts) do
			part.CFrame = frames[i]
		end
	else
		Workspace:BulkMoveTo(rig.parts, frames, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

-- Coloca a criatura em um ViewportFrame (álbum e tela de captura)
function CreatureModels.Portrait(viewport: ViewportFrame, id: string, silhouette: boolean, mutation: string?): Rig
	local rig = CreatureModels.Build(id, mutation)
	for _, part in ipairs(rig.parts) do
		if silhouette then
			part.Color = rgb(12, 16, 20)
			part.Material = Enum.Material.SmoothPlastic
		end
		for _, child in ipairs(part:GetChildren()) do
			if not child:IsA("SpecialMesh") then
				child:Destroy()
			end
		end
	end
	CreatureModels.Pose(rig, CFrame.identity, 0, 0, true)
	rig.model.Parent = viewport
	local center, size = rig.model:GetBoundingBox()
	local camera = Instance.new("Camera")
	camera.FieldOfView = 35
	local reach = math.max(size.Y, size.X, size.Z * 0.72) * 0.5 / math.tan(math.rad(17.5)) + size.Z * 0.3
	camera.CFrame = CFrame.lookAt(center.Position + v3(-0.62, 0.32, -0.95).Unit * reach, center.Position)
	camera.Parent = viewport
	viewport.CurrentCamera = camera
	viewport.Ambient = rgb(170, 175, 185)
	viewport.LightColor = rgb(255, 250, 240)
	viewport.LightDirection = v3(0.5, -1, 0.7)
	return rig
end

return CreatureModels
