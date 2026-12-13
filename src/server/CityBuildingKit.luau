--!strict
-- Troca as cunhas e caixas de porta/janela dos prédios da cidade pelas malhas do kit Sculta
-- (ServerStorage.ScultaModelos, gerado por tools/sculta/). Sem os modelos, o tile sai só com Parts.
-- O corpo do prédio continua sendo a Part do tile: cor, material e colisão não mudam.

local ServerStorage = game:GetService("ServerStorage")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CityStyle = require(ReplicatedStorage:WaitForChild("IFSul"):WaitForChild("CityStyle"))

local CityBuildingKit = {}

local S = CityStyle.STUDS_PER_METER

export type Detail = {
	index: number,
	isWedge: boolean,
	material: Enum.Material,
	color: Color3,
	position: Vector3,
	size: Vector3,
}

export type House = { body: Body, side: number, doorX: number, seed: number }

export type Body = {
	index: number,
	cframe: CFrame,
	size: Vector3,
	color: Color3,
	material: Enum.Material,
}

type Piece = { source: MeshPart, offset: Vector3 }
type Template = { pieces: { [string]: Piece }, min: Vector3, max: Vector3 }

local NAMES = {
	"casa_telhado_duas_aguas",
	"casa_telhado_quatro_aguas",
	"casa_janela",
	"casa_janela_veneziana",
	"casa_porta",
	"casa_chamine",
	"comercio_porta_enrolar",
	"comercio_toldo",
	"telhado_caixa_dagua",
	"predio_ar_condicionado",
	"muro_portao",
	"muro_grade",
	"casa_antena",
	"casa_padrao_luz",
}

-- Cores vivas de reboco pintado, comuns nas casas brasileiras
local HOUSE_COLORS = {
	Color3.fromRGB(247, 205, 92),
	Color3.fromRGB(236, 138, 104),
	Color3.fromRGB(122, 188, 172),
	Color3.fromRGB(126, 170, 220),
	Color3.fromRGB(176, 206, 120),
	Color3.fromRGB(232, 160, 178),
	Color3.fromRGB(244, 240, 228),
	Color3.fromRGB(240, 170, 80),
}
local SHOP_NAMES = {
	"MERCADINHO",
	"PADARIA",
	"AÇOUGUE",
	"FARMÁCIA",
	"LANCHERIA",
	"FERRAGEM",
	"SALÃO DE BELEZA",
	"AGROPECUÁRIA",
	"MINIMERCADO",
	"BAZAR E PAPELARIA",
}

local AWNING_COLORS = {
	Color3.fromRGB(178, 42, 36),
	Color3.fromRGB(32, 96, 168),
	Color3.fromRGB(36, 122, 70),
	Color3.fromRGB(214, 140, 30),
}
local SHUTTER_COLORS = {
	Color3.fromRGB(76, 108, 88),
	Color3.fromRGB(74, 98, 132),
	Color3.fromRGB(128, 74, 52),
	Color3.fromRGB(226, 224, 216),
}

local templates: { [string]: Template }? = nil
local loaded = false
local pool: { [string]: { MeshPart } } = {}
local pooled = 0
local POOL_MAX = CityStyle.PoolMaxParts

local function readTemplate(model: Instance): Template?
	local pieces: { [string]: Piece } = {}
	local lo = Vector3.one * math.huge
	local hi = -lo
	for _, d in model:GetDescendants() do
		if d:IsA("MeshPart") then
			-- o pivô do modelo importado é a origem do script Sculta
			local offset = d.Position
			pieces[d.Name] = { source = d, offset = offset }
			lo = lo:Min(offset - d.Size * 0.5)
			hi = hi:Max(offset + d.Size * 0.5)
		end
	end
	if next(pieces) == nil then
		return nil
	end
	return { pieces = pieces, min = lo, max = hi }
end

local function load(): { [string]: Template }?
	if loaded then
		return templates
	end
	loaded = true
	local folder = ServerStorage:FindFirstChild("ScultaModelos")
	local found: { [string]: Template } = {}
	for _, name in NAMES do
		local model = if folder then folder:FindFirstChild(name) else nil
		local template = if model then readTemplate(model) else nil
		if not template then
			warn(("[IFSul] Kit de construções ausente (%s): prédios só com Parts."):format(name))
			return nil
		end
		found[name] = template
	end
	templates = found
	return templates
end

function CityBuildingKit.IsAvailable(): boolean
	return load() ~= nil
end

-- cf: origem da peça (frente em -Z). scale: por eixo do modelo. tints: cor por nome de parte.
function CityBuildingKit.Place(
	out: { Instance },
	name: string,
	cf: CFrame,
	scale: Vector3,
	tints: { [string]: Color3 }?,
	shadow: boolean,
	materials: { [string]: Enum.Material }?
)
	local template = (templates :: { [string]: Template })[name]
	for partName, piece in template.pieces do
		local key = name .. "/" .. partName
		local bucket = pool[key]
		local mesh: MeshPart
		if bucket and #bucket > 0 then
			mesh = table.remove(bucket) :: MeshPart
			pooled -= 1
		else
			mesh = piece.source:Clone()
			mesh.Anchored = true
			mesh.CanCollide = false
			mesh.CanTouch = false
			mesh.CanQuery = false
			mesh:SetAttribute("IFSulMeshKey", key)
		end
		mesh.Size = piece.source.Size * scale
		mesh.CFrame = cf * CFrame.new(piece.offset * scale)
		mesh.Color = if tints and tints[partName] then tints[partName] else piece.source.Color
		mesh.Material = if materials and materials[partName] then materials[partName] else Enum.Material.SmoothPlastic
		mesh.Reflectance = if partName == "vidro" then 0.18 else 0
		mesh.CastShadow = shadow
		table.insert(out, mesh)
	end
end

function CityBuildingKit.Release(inst: Instance): boolean
	local key = inst:GetAttribute("IFSulMeshKey")
	if typeof(key) ~= "string" or pooled >= POOL_MAX or not inst:IsA("MeshPart") then
		return false
	end
	inst.Parent = nil
	local bucket = pool[key]
	if not bucket then
		bucket = {}
		pool[key] = bucket
	end
	table.insert(bucket, inst)
	pooled += 1
	return true
end

local function size(name: string): Vector3
	local template = (templates :: { [string]: Template })[name]
	return template.max - template.min
end

-- Face da parede (frente do modelo para fora). side = +1/-1 ao longo do Z local do corpo.
local function onWall(body: Body, x: number, baseY: number, side: number): CFrame
	local position = body.cframe:PointToWorldSpace(Vector3.new(x, baseY - body.cframe.Y, side * body.size.Z * 0.5))
	return CFrame.lookAt(position, position + body.cframe.ZVector * side)
end

-- Substitui os detalhes de um prédio. Devolve os índices das Parts do tile que não devem ser criadas
-- e acrescenta as malhas em out. frontSide só é consultado para prédios sem porta própria.
function CityBuildingKit.Dress(
	body: Body,
	details: { Detail },
	seed: number,
	frontSide: () -> number,
	out: { Instance },
	houses: { House },
	recolor: { [number]: Color3 },
	sign: (cf: CFrame, size: Vector3, text: string, color: Color3) -> ()
): { [number]: boolean }
	local skip: { [number]: boolean } = {}
	if not load() then
		return skip
	end
	local place = CityBuildingKit.Place

	local width, height, depth = body.size.X, body.size.Y, body.size.Z
	local top = body.cframe.Y + height * 0.5

	local wedge: Detail? = nil
	local cap: Detail? = nil
	local glass: { Detail } = {}
	for _, d in details do
		if d.isWedge then
			wedge = d
			skip[d.index] = true
		elseif d.position.Y > top then
			cap = d
		elseif d.material == Enum.Material.Glass then
			table.insert(glass, d)
		end
	end

	if wedge then
		-- Casa: porta e janelas nas posições do tile, telhado no lugar das duas cunhas
		if body.material ~= Enum.Material.Brick then
			body.color = HOUSE_COLORS[bit32.rshift(seed, 9) % #HOUSE_COLORS + 1]
			recolor[body.index] = body.color
			-- barrado: faixa baixa em tom mais escuro da própria parede
			for _, d in details do
				if not d.isWedge and d.size.Z > 1 and d.position.Y < body.cframe.Y then
					recolor[d.index] = body.color:Lerp(Color3.fromRGB(96, 52, 40), 0.55)
				end
			end
		end
		local house: House? = nil
		for _, d in details do
			local localPos = body.cframe:PointToObjectSpace(d.position)
			-- só peças finas na fachada (rodapé e lajes envolvem o corpo inteiro)
			if d.isWedge or d.size.Z > 1 then
				continue
			end
			local side = if localPos.Z >= 0 then 1 else -1
			local baseY = d.position.Y - d.size.Y * 0.5
			local cf = onWall(body, localPos.X, baseY, side)
			if d.material == Enum.Material.Wood then
				place(out, "casa_porta", cf, Vector3.new(d.size.X / (0.97 * S), d.size.Y / (2.1 * S), 1), { folha = d.color }, false)
				skip[d.index] = true
				house = { body = body, side = side, doorX = localPos.X, seed = seed }
			elseif d.material == Enum.Material.Glass then
				if bit32.rshift(seed, 3) % 3 == 0 then
					place(out, "casa_janela_veneziana", cf, Vector3.new(d.size.X / (1.3 * S), d.size.Y / (1.14 * S), 1), {
						veneziana = SHUTTER_COLORS[seed % #SHUTTER_COLORS + 1],
					}, false)
				else
					place(out, "casa_janela", cf, Vector3.new(d.size.X / (1.34 * S), d.size.Y / (1.14 * S), 1), nil, false)
				end
				skip[d.index] = true
			end
		end

		local name = if seed % 3 == 0 then "casa_telhado_quatro_aguas" else "casa_telhado_duas_aguas"
		local native = size(name)
		local scale = Vector3.new(wedge.size.X / native.X, wedge.size.Y / native.Y, wedge.size.Z * 2 / native.Z)
		place(out, name, body.cframe * CFrame.new(0, height * 0.5, 0), scale, {
			telhas = wedge.color,
			oitao = body.color,
		}, true, { oitao = body.material, telhas = Enum.Material.Slate })

		if seed % 5 == 1 and width > 5 * S then
			local x = width * (if seed % 2 == 0 then 0.28 else -0.28)
			place(out, "casa_chamine", body.cframe * CFrame.new(x, height * 0.5, depth * 0.18), Vector3.one, nil, true, {
				tijolo = Enum.Material.Brick,
			})
		end
		if not house then
			local side = frontSide()
			local ground = body.cframe.Y - height * 0.5
			local doorX = width * (if seed % 2 == 0 then 0.22 else -0.22)
			local doorHeight = math.min(2.1 * S, height * 0.72)
			place(out, "casa_porta", onWall(body, doorX, ground, side), Vector3.new(1, doorHeight / (2.1 * S), 1), nil, false)
			place(out, "casa_janela", onWall(body, -doorX, ground + doorHeight - 1.1 * S, side), Vector3.one, nil, false)
			house = { body = body, side = side, doorX = doorX, seed = seed }
		end
		table.insert(houses, house :: House)
		if seed % 4 == 1 then
			local x = width * 0.5 * (if seed % 8 == 1 then 1 else -1)
			local p = body.cframe:PointToWorldSpace(Vector3.new(x, height * 0.5 - 1 * S, 0))
			place(out, "casa_antena", CFrame.lookAt(p, p + body.cframe.XVector * math.sign(x)), Vector3.one, nil, false)
		end
		return skip
	end

	-- Comércio, prédio baixo e galpão: corpos pequenos demais ficam como estão
	if width < 4 * S then
		return skip
	end
	local side = frontSide()
	local warehouse = cap ~= nil and cap.material == Enum.Material.Metal
	local ground = body.cframe.Y - height * 0.5

	-- Casa de laje: o tile traz só o bloco e a cobertura, então porta e janelas saem daqui
	if not warehouse and #glass == 0 and height <= 6 * S then
		if body.material ~= Enum.Material.Brick then
			recolor[body.index] = HOUSE_COLORS[bit32.rshift(seed, 9) % #HOUSE_COLORS + 1]
		end
		local doorX = width * (if seed % 2 == 0 then 0.22 else -0.22)
		local doorHeight = math.min(2.1 * S, height * 0.75)
		place(out, "casa_porta", onWall(body, doorX, ground, side), Vector3.new(1, doorHeight / (2.1 * S), 1), nil, false)
		local windowY = ground + math.max(0.5 * S, doorHeight - 1.1 * S)
		place(out, "casa_janela", onWall(body, -doorX, windowY, side), Vector3.one, nil, false)
		if width > 6 * S then
			place(out, "casa_janela", onWall(body, 0, windowY, -side), Vector3.one, nil, false)
		end
		if cap and seed % 2 == 0 then
			local y = cap.position.Y + cap.size.Y * 0.5 - body.cframe.Y
			place(out, "telhado_caixa_dagua", body.cframe * CFrame.new(-doorX, y, -side * depth * 0.2), Vector3.one, nil, true)
		end
		table.insert(houses, { body = body, side = side, doorX = doorX, seed = seed })
		return skip
	end

	local doorWidth = math.min(width * 0.45, (if warehouse then 4.5 else 3.2) * S)
	local doorHeight = math.min(height * 0.7, (if warehouse then 4 else 2.5) * S)
	local nativeDoor = size("comercio_porta_enrolar")
	local doorX = if seed % 2 == 0 then width * 0.18 else -width * 0.18
	place(
		out,
		"comercio_porta_enrolar",
		onWall(body, doorX, ground, side),
		Vector3.new(doorWidth / nativeDoor.X, doorHeight / nativeDoor.Y, 1),
		nil,
		false,
		{ laminas = Enum.Material.Metal }
	)

	if not warehouse then
		if seed % 4 ~= 0 then
			local awningScale = (doorWidth + 0.6 * S) / size("comercio_toldo").X
			place(out, "comercio_toldo", onWall(body, doorX, ground + doorHeight, side), Vector3.new(awningScale, 1, 1), {
				lona = AWNING_COLORS[seed % #AWNING_COLORS + 1],
			}, true)
		end

		local signY = ground + doorHeight + 1.05 * S
		if seed % 3 ~= 2 and signY + 0.5 * S < ground + height then
			local signSize = Vector3.new(math.min(width * 0.7, 5 * S), 0.8 * S, 0.5)
			sign(
				onWall(body, doorX * 0.5, signY, side) * CFrame.new(0, 0, -0.4),
				signSize,
				SHOP_NAMES[bit32.rshift(seed, 4) % #SHOP_NAMES + 1],
				AWNING_COLORS[bit32.rshift(seed, 2) % #AWNING_COLORS + 1]
			)
		end

		for i, d in glass do
			-- uma condensadora sob a faixa de vidro de alguns pavimentos superiores
			local baseY = d.position.Y - d.size.Y * 0.5 - 0.75 * S
			if baseY > ground + 2.8 * S and (seed + i * 7) % 3 ~= 0 then
				local x = width * (((seed + i * 13) % 7) / 10 - 0.3)
				place(out, "predio_ar_condicionado", onWall(body, x, baseY, side), Vector3.one, nil, false)
			end
		end

		if cap and seed % 3 ~= 0 then
			local y = cap.position.Y + cap.size.Y * 0.5 - body.cframe.Y
			local x = width * (((seed % 5) - 2) / 10)
			place(out, "telhado_caixa_dagua", body.cframe * CFrame.new(x, y, -side * depth * 0.2), Vector3.one, nil, true)
		end
	end

	return skip
end

return CityBuildingKit
