--!strict
-- Mapa interativo vetorial das 3 cidades (Sapucaia do Sul, São Leopoldo e Portão) com teleporte seguro.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local Config = require(IFSulFolder:WaitForChild("Config"))
local CityMapData = require(IFSulFolder:WaitForChild("CityMapData"))

export type CityMapController = {
	SetVisible: (visible: boolean) -> (),
	IsVisible: () -> boolean,
	Toggle: () -> (),
	Destroy: () -> (),
}

type SearchEntry = {
	kind: string, -- "landmark" | "street"
	city: string,
	title: string,
	subtitle: string,
	x: number,
	z: number,
	targetKey: string?,
	search: string,
	featured: boolean,
	color: Color3,
}

type SelectedTarget = {
	title: string,
	subtitle: string,
	city: string,
	x: number,
	z: number,
	preferRoad: boolean,
	targetKey: string?,
}

local CityMapModal = {}

local MIN_ZOOM = 1.0
local MAX_ZOOM = 16.0
local TERTIARY_MIN_ZOOM = 1.65

local DIACRITICS_MAP: { [string]: string } = {
	["á"] = "a", ["à"] = "a", ["â"] = "a", ["ã"] = "a", ["ä"] = "a",
	["Á"] = "a", ["À"] = "a", ["Â"] = "a", ["Ã"] = "a", ["Ä"] = "a",
	["é"] = "e", ["è"] = "e", ["ê"] = "e", ["ë"] = "e",
	["É"] = "e", ["È"] = "e", ["Ê"] = "e", ["Ë"] = "e",
	["í"] = "i", ["ì"] = "i", ["î"] = "i", ["ï"] = "i",
	["Í"] = "i", ["Ì"] = "i", ["Î"] = "i", ["Ï"] = "i",
	["ó"] = "o", ["ò"] = "o", ["ô"] = "o", ["õ"] = "o", ["ö"] = "o",
	["Ó"] = "o", ["Ò"] = "o", ["Ô"] = "o", ["Õ"] = "o", ["Ö"] = "o",
	["ú"] = "u", ["ù"] = "u", ["û"] = "u", ["ü"] = "u",
	["Ú"] = "u", ["Ù"] = "u", ["Û"] = "u", ["Ü"] = "u",
	["ç"] = "c", ["Ç"] = "c",
}

local function normalizeQuery(text: string): string
	local lowered = string.lower(text)
	for accented, plain in pairs(DIACRITICS_MAP) do
		lowered = string.gsub(lowered, accented, plain)
	end
	lowered = string.gsub(lowered, "^%s+", "")
	lowered = string.gsub(lowered, "%s+$", "")
	lowered = string.gsub(lowered, "%s+", " ")
	return lowered
end

local function formatDistance(distMeters: number): string
	if distMeters >= 1000 then
		return string.format("%.1f km", distMeters / 1000)
	end
	return string.format("%d m", math.round(distMeters))
end

local function createCorner(parent: GuiObject, radiusPx: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radiusPx)
	c.Parent = parent
end

local function createStroke(parent: GuiObject, color: Color3, thickness: number, transparency: number?)
	local s = Instance.new("UIStroke")
	s.Color = color
	s.Thickness = thickness
	s.Transparency = transparency or 0
	s.Parent = parent
end

function CityMapModal.Init(
	screenGui: ScreenGui,
	_teleportLocationRE: RemoteEvent,
	teleportCityRF: RemoteFunction,
	onOpenCallback: (() -> ())?
): CityMapController
	local player = Players.LocalPlayer
	local world = CityMapData.World

	local cityById: { [string]: CityMapData.CityMapCityInfo } = {}
	for _, c in ipairs(CityMapData.Cities) do
		cityById[c.id] = c
	end

	local function getCityColor(cityId: string): Color3
		local info = cityById[cityId]
		return if info then info.color else Config.Colors.IFSulGreen
	end

	local function getCityName(cityId: string): string
		local info = cityById[cityId]
		return if info then info.name else "Região"
	end

	local function worldToNorm(xM: number, zM: number): (number, number)
		return (xM - world.originXM) / world.spanM, (zM - world.originZM) / world.spanM
	end

	local function normToWorld(u: number, v: number): (number, number)
		return world.originXM + u * world.spanM, world.originZM + v * world.spanM
	end

	-- Backdrop e janela principal
	local backdrop = Instance.new("TextButton")
	backdrop.Name = "CityMapBackdrop"
	backdrop.Size = UDim2.fromScale(1, 1)
	backdrop.BackgroundColor3 = Color3.new(0, 0, 0)
	backdrop.BackgroundTransparency = 0.45
	backdrop.Text = ""
	backdrop.AutoButtonColor = false
	backdrop.Visible = false
	backdrop.ZIndex = 30
	backdrop.Parent = screenGui

	local modal = Instance.new("Frame")
	modal.Name = "CityMapModal"
	modal.AnchorPoint = Vector2.new(0.5, 0.5)
	modal.Position = UDim2.fromScale(0.5, 0.5)
	modal.Size = UDim2.fromScale(0.92, 0.88)
	modal.BackgroundColor3 = Config.Colors.PanelBg
	modal.BackgroundTransparency = 0.03
	modal.ZIndex = 31
	modal.Parent = backdrop
	createCorner(modal, 14)
	createStroke(modal, Config.Colors.IFSulGreen, 1.8, 0.1)

	local modalConstraint = Instance.new("UISizeConstraint")
	modalConstraint.MinSize = Vector2.new(320, 240)
	modalConstraint.MaxSize = Vector2.new(1140, 690)
	modalConstraint.Parent = modal

	-- Bloqueia cliques dentro do modal de fecharem o backdrop
	local modalBlocker = Instance.new("TextButton")
	modalBlocker.Size = UDim2.fromScale(1, 1)
	modalBlocker.BackgroundTransparency = 1
	modalBlocker.Text = ""
	modalBlocker.AutoButtonColor = false
	modalBlocker.ZIndex = 31
	modalBlocker.Parent = modal

	-- Cabeçalho
	local header = Instance.new("Frame")
	header.Name = "Header"
	header.Size = UDim2.new(1, -24, 0, 42)
	header.Position = UDim2.fromOffset(12, 10)
	header.BackgroundTransparency = 1
	header.ZIndex = 33
	header.Parent = modal

	local titleLbl = Instance.new("TextLabel")
	titleLbl.Size = UDim2.new(0, 220, 1, 0)
	titleLbl.BackgroundTransparency = 1
	titleLbl.Font = Enum.Font.GothamBlack
	titleLbl.TextSize = 17
	titleLbl.TextXAlignment = Enum.TextXAlignment.Left
	titleLbl.TextColor3 = Config.Colors.TextPrimary
	titleLbl.Text = "Mapa das 3 Cidades"
	titleLbl.ZIndex = 33
	titleLbl.Parent = header

	-- Barra de filtros rápidos por região/cidade
	local filterBar = Instance.new("ScrollingFrame")
	filterBar.Name = "CityFilters"
	filterBar.Position = UDim2.fromOffset(195, 4)
	filterBar.Size = UDim2.new(1, -238, 0, 34)
	filterBar.BackgroundTransparency = 1
	filterBar.ScrollBarThickness = 0
	filterBar.ScrollingDirection = Enum.ScrollingDirection.X
	filterBar.AutomaticCanvasSize = Enum.AutomaticSize.X
	filterBar.CanvasSize = UDim2.fromOffset(0, 0)
	filterBar.ZIndex = 33
	filterBar.Parent = header

	local filterLayout = Instance.new("UIListLayout")
	filterLayout.FillDirection = Enum.FillDirection.Horizontal
	filterLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	filterLayout.Padding = UDim.new(0, 6)
	filterLayout.SortOrder = Enum.SortOrder.LayoutOrder
	filterLayout.Parent = filterBar

	local closeBtn = Instance.new("TextButton")
	closeBtn.Name = "CloseButton"
	closeBtn.AnchorPoint = Vector2.new(1, 0.5)
	closeBtn.Position = UDim2.new(1, 0, 0.5, 0)
	closeBtn.Size = UDim2.fromOffset(32, 32)
	closeBtn.BackgroundColor3 = Color3.fromRGB(36, 46, 58)
	closeBtn.Font = Enum.Font.GothamBold
	closeBtn.TextSize = 15
	closeBtn.TextColor3 = Config.Colors.TextPrimary
	closeBtn.Text = "X"
	closeBtn.ZIndex = 34
	closeBtn.Parent = header
	createCorner(closeBtn, 8)

	-- Corpo dividido: Viewport do mapa (esquerda) + Painel de busca e destino (direita)
	local body = Instance.new("Frame")
	body.Name = "Body"
	body.Position = UDim2.fromOffset(12, 58)
	body.Size = UDim2.new(1, -24, 1, -70)
	body.BackgroundTransparency = 1
	body.ZIndex = 32
	body.Parent = modal

	local mapViewport = Instance.new("Frame")
	mapViewport.Name = "MapViewport"
	mapViewport.Position = UDim2.fromScale(0, 0)
	mapViewport.Size = UDim2.new(0.64, -8, 1, 0)
	mapViewport.BackgroundColor3 = Color3.fromRGB(11, 17, 24)
	mapViewport.ClipsDescendants = true
	mapViewport.Active = true
	mapViewport.ZIndex = 33
	mapViewport.Parent = body
	createCorner(mapViewport, 12)
	createStroke(mapViewport, Color3.fromRGB(40, 56, 74), 1.4, 0.15)

	local mapWorldCanvas = Instance.new("Frame")
	mapWorldCanvas.Name = "MapWorldCanvas"
	mapWorldCanvas.AnchorPoint = Vector2.new(0, 0)
	mapWorldCanvas.BackgroundTransparency = 1
	mapWorldCanvas.ZIndex = 34
	mapWorldCanvas.Parent = mapViewport

	local landLayer = Instance.new("Frame")
	landLayer.Name = "LandLayer"
	landLayer.Size = UDim2.fromScale(1, 1)
	landLayer.BackgroundTransparency = 1
	landLayer.ZIndex = 34

	local tertiaryLayer = Instance.new("Frame")
	tertiaryLayer.Name = "TertiaryLayer"
	tertiaryLayer.Size = UDim2.fromScale(1, 1)
	tertiaryLayer.BackgroundTransparency = 1
	tertiaryLayer.Visible = false
	tertiaryLayer.ZIndex = 35

	local secondaryLayer = Instance.new("Frame")
	secondaryLayer.Name = "SecondaryLayer"
	secondaryLayer.Size = UDim2.fromScale(1, 1)
	secondaryLayer.BackgroundTransparency = 1
	secondaryLayer.ZIndex = 36

	local primaryLayer = Instance.new("Frame")
	primaryLayer.Name = "PrimaryLayer"
	primaryLayer.Size = UDim2.fromScale(1, 1)
	primaryLayer.BackgroundTransparency = 1
	primaryLayer.ZIndex = 37

	local highwayLayer = Instance.new("Frame")
	highwayLayer.Name = "HighwayLayer"
	highwayLayer.Size = UDim2.fromScale(1, 1)
	highwayLayer.BackgroundTransparency = 1
	highwayLayer.ZIndex = 38

	local borderLayer = Instance.new("Frame")
	borderLayer.Name = "BorderLayer"
	borderLayer.Size = UDim2.fromScale(1, 1)
	borderLayer.BackgroundTransparency = 1
	borderLayer.ZIndex = 39

	local campusLayer = Instance.new("Frame")
	campusLayer.Name = "CampusLayer"
	campusLayer.Size = UDim2.fromScale(1, 1)
	campusLayer.BackgroundTransparency = 1
	campusLayer.ZIndex = 40

	local labelsLayer = Instance.new("Frame")
	labelsLayer.Name = "LabelsLayer"
	labelsLayer.Size = UDim2.fromScale(1, 1)
	labelsLayer.BackgroundTransparency = 1
	labelsLayer.ZIndex = 41

	local pinsLayer = Instance.new("Frame")
	pinsLayer.Name = "PinsLayer"
	pinsLayer.Size = UDim2.fromScale(1, 1)
	pinsLayer.BackgroundTransparency = 1
	pinsLayer.ZIndex = 42

	-- Marcador do destino selecionado
	local targetMarker = Instance.new("Frame")
	targetMarker.Name = "TargetMarker"
	targetMarker.AnchorPoint = Vector2.new(0.5, 0.5)
	targetMarker.Size = UDim2.fromOffset(18, 18)
	targetMarker.BackgroundColor3 = Config.Colors.IFSulRed
	targetMarker.Visible = false
	targetMarker.ZIndex = 44
	targetMarker.Parent = mapWorldCanvas
	createCorner(targetMarker, 99)
	createStroke(targetMarker, Color3.new(1, 1, 1), 2, 0)

	local targetRing = Instance.new("Frame")
	targetRing.AnchorPoint = Vector2.new(0.5, 0.5)
	targetRing.Position = UDim2.fromScale(0.5, 0.5)
	targetRing.Size = UDim2.fromOffset(30, 30)
	targetRing.BackgroundColor3 = Config.Colors.IFSulRed
	targetRing.BackgroundTransparency = 0.78
	targetRing.ZIndex = 43
	targetRing.Parent = targetMarker
	createCorner(targetRing, 99)

	-- Marcador do jogador atual
	local playerMarker = Instance.new("Frame")
	playerMarker.Name = "PlayerMarker"
	playerMarker.AnchorPoint = Vector2.new(0.5, 0.5)
	playerMarker.Size = UDim2.fromOffset(14, 14)
	playerMarker.BackgroundColor3 = Color3.fromRGB(44, 232, 245)
	playerMarker.ZIndex = 45
	playerMarker.Parent = mapWorldCanvas
	createCorner(playerMarker, 99)
	createStroke(playerMarker, Color3.fromRGB(10, 18, 26), 2.2, 0)

	local playerTag = Instance.new("TextLabel")
	playerTag.AnchorPoint = Vector2.new(0.5, 1)
	playerTag.Position = UDim2.new(0.5, 0, 0, -4)
	playerTag.AutomaticSize = Enum.AutomaticSize.XY
	playerTag.Size = UDim2.fromOffset(0, 16)
	playerTag.BackgroundColor3 = Color3.fromRGB(14, 24, 34)
	playerTag.BackgroundTransparency = 0.15
	playerTag.Font = Enum.Font.GothamBold
	playerTag.TextSize = 10
	playerTag.TextColor3 = Color3.fromRGB(120, 245, 255)
	playerTag.Text = "Você"
	playerTag.ZIndex = 45
	playerTag.Parent = playerMarker
	createCorner(playerTag, 4)

	local pTagPad = Instance.new("UIPadding")
	pTagPad.PaddingLeft = UDim.new(0, 5)
	pTagPad.PaddingRight = UDim.new(0, 5)
	pTagPad.PaddingTop = UDim.new(0, 1)
	pTagPad.PaddingBottom = UDim.new(0, 1)
	pTagPad.Parent = playerTag

	-- Controles flutuantes no canto do mapa (+, -, Você, 3 Cidades)
	local controlsBox = Instance.new("Frame")
	controlsBox.Name = "MapControls"
	controlsBox.AnchorPoint = Vector2.new(1, 0)
	controlsBox.Position = UDim2.new(1, -10, 0, 10)
	controlsBox.AutomaticSize = Enum.AutomaticSize.Y
	controlsBox.Size = UDim2.fromOffset(42, 0)
	controlsBox.BackgroundTransparency = 1
	controlsBox.ZIndex = 46
	controlsBox.Parent = mapViewport

	local ctrlLayout = Instance.new("UIListLayout")
	ctrlLayout.Padding = UDim.new(0, 6)
	ctrlLayout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	ctrlLayout.SortOrder = Enum.SortOrder.LayoutOrder
	ctrlLayout.Parent = controlsBox

	local function makeMapToolBtn(name: string, text: string, order: number, width: number): TextButton
		local b = Instance.new("TextButton")
		b.Name = name
		b.LayoutOrder = order
		b.Size = UDim2.fromOffset(width, 32)
		b.BackgroundColor3 = Color3.fromRGB(20, 29, 40)
		b.BackgroundTransparency = 0.08
		b.Font = Enum.Font.GothamBold
		b.TextSize = 14
		b.TextColor3 = Config.Colors.TextPrimary
		b.Text = text
		b.ZIndex = 46
		b.Parent = controlsBox
		createCorner(b, 8)
		createStroke(b, Color3.fromRGB(58, 76, 98), 1.2, 0.15)
		return b
	end

	local zoomInBtn = makeMapToolBtn("ZoomIn", "+", 1, 34)
	local zoomOutBtn = makeMapToolBtn("ZoomOut", "-", 2, 34)
	local centerPlayerBtn = makeMapToolBtn("CenterPlayer", "Você", 3, 52)
	centerPlayerBtn.TextSize = 11
	local overviewBtn = makeMapToolBtn("Overview", "Todas", 4, 52)
	overviewBtn.TextSize = 11

	-- Rosa dos ventos compacta no canto superior esquerdo do mapa
	local compass = Instance.new("TextLabel")
	compass.Position = UDim2.fromOffset(10, 10)
	compass.Size = UDim2.fromOffset(30, 30)
	compass.BackgroundColor3 = Color3.fromRGB(20, 29, 40)
	compass.BackgroundTransparency = 0.12
	compass.Font = Enum.Font.GothamBlack
	compass.TextSize = 12
	compass.TextColor3 = Color3.fromRGB(160, 210, 255)
	compass.Text = "N↑"
	compass.ZIndex = 46
	compass.Parent = mapViewport
	createCorner(compass, 8)
	createStroke(compass, Color3.fromRGB(58, 76, 98), 1.1, 0.25)

	-- Dica flutuante no topo do mapa
	local hintPill = Instance.new("TextLabel")
	hintPill.AnchorPoint = Vector2.new(0.5, 0)
	hintPill.Position = UDim2.new(0.5, 0, 0, 10)
	hintPill.AutomaticSize = Enum.AutomaticSize.X
	hintPill.Size = UDim2.fromOffset(0, 24)
	hintPill.BackgroundColor3 = Color3.fromRGB(16, 24, 34)
	hintPill.BackgroundTransparency = 0.16
	hintPill.Font = Enum.Font.Gotham
	hintPill.TextSize = 11
	hintPill.TextColor3 = Config.Colors.TextMuted
	hintPill.Text = "Clique para marcar • Duplo clique para teleportar • Arraste / Roda do mouse"
	hintPill.ZIndex = 46
	hintPill.Parent = mapViewport
	createCorner(hintPill, 99)
	local hintPad = Instance.new("UIPadding")
	hintPad.PaddingLeft = UDim.new(0, 10)
	hintPad.PaddingRight = UDim.new(0, 10)
	hintPad.Parent = hintPill

	-- Legenda e escala no rodapé do mapa
	local bottomBar = Instance.new("Frame")
	bottomBar.AnchorPoint = Vector2.new(0, 1)
	bottomBar.Position = UDim2.new(0, 10, 1, -10)
	bottomBar.Size = UDim2.new(1, -20, 0, 26)
	bottomBar.BackgroundTransparency = 1
	bottomBar.ZIndex = 46
	bottomBar.Parent = mapViewport

	local legendPill = Instance.new("Frame")
	legendPill.AutomaticSize = Enum.AutomaticSize.X
	legendPill.Size = UDim2.fromOffset(0, 24)
	legendPill.BackgroundColor3 = Color3.fromRGB(15, 22, 31)
	legendPill.BackgroundTransparency = 0.14
	legendPill.ZIndex = 46
	legendPill.Parent = bottomBar
	createCorner(legendPill, 7)

	local legLayout = Instance.new("UIListLayout")
	legLayout.FillDirection = Enum.FillDirection.Horizontal
	legLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	legLayout.Padding = UDim.new(0, 8)
	legLayout.Parent = legendPill

	local legPad = Instance.new("UIPadding")
	legPad.PaddingLeft = UDim.new(0, 8)
	legPad.PaddingRight = UDim.new(0, 10)
	legPad.Parent = legendPill

	for _, cInfo in ipairs(CityMapData.Cities) do
		local item = Instance.new("Frame")
		item.AutomaticSize = Enum.AutomaticSize.X
		item.Size = UDim2.fromOffset(0, 18)
		item.BackgroundTransparency = 1
		item.ZIndex = 47
		item.Parent = legendPill

		local il = Instance.new("UIListLayout")
		il.FillDirection = Enum.FillDirection.Horizontal
		il.VerticalAlignment = Enum.VerticalAlignment.Center
		il.Padding = UDim.new(0, 4)
		il.Parent = item

		local dot = Instance.new("Frame")
		dot.Size = UDim2.fromOffset(9, 9)
		dot.BackgroundColor3 = cInfo.borderColor
		dot.BorderSizePixel = 0
		dot.ZIndex = 47
		dot.Parent = item
		createCorner(dot, 99)

		local lbl = Instance.new("TextLabel")
		lbl.AutomaticSize = Enum.AutomaticSize.X
		lbl.Size = UDim2.fromOffset(0, 16)
		lbl.BackgroundTransparency = 1
		lbl.Font = Enum.Font.GothamSemibold
		lbl.TextSize = 10
		lbl.TextColor3 = Config.Colors.TextPrimary
		lbl.Text = cInfo.shortName
		lbl.ZIndex = 47
		lbl.Parent = item
	end

	local scaleBox = Instance.new("Frame")
	scaleBox.AnchorPoint = Vector2.new(1, 0.5)
	scaleBox.Position = UDim2.new(1, 0, 0.5, 0)
	scaleBox.Size = UDim2.fromOffset(100, 22)
	scaleBox.BackgroundColor3 = Color3.fromRGB(15, 22, 31)
	scaleBox.BackgroundTransparency = 0.14
	scaleBox.ZIndex = 46
	scaleBox.Parent = bottomBar
	createCorner(scaleBox, 6)

	local scaleBar = Instance.new("Frame")
	scaleBar.AnchorPoint = Vector2.new(0.5, 1)
	scaleBar.Position = UDim2.new(0.5, 0, 1, -4)
	scaleBar.Size = UDim2.fromOffset(60, 2)
	scaleBar.BackgroundColor3 = Color3.fromRGB(220, 232, 245)
	scaleBar.BorderSizePixel = 0
	scaleBar.ZIndex = 47
	scaleBar.Parent = scaleBox

	local scaleLbl = Instance.new("TextLabel")
	scaleLbl.Size = UDim2.new(1, 0, 1, -5)
	scaleLbl.BackgroundTransparency = 1
	scaleLbl.Font = Enum.Font.GothamBold
	scaleLbl.TextSize = 10
	scaleLbl.TextColor3 = Config.Colors.TextPrimary
	scaleLbl.Text = "5 km"
	scaleLbl.ZIndex = 47
	scaleLbl.Parent = scaleBox

	-- Painel Lateral Direito (Busca, Lista e Botão de Teleporte)
	local sidePanel = Instance.new("Frame")
	sidePanel.Name = "SidePanel"
	sidePanel.Position = UDim2.new(0.64, 4, 0, 0)
	sidePanel.Size = UDim2.new(0.36, -4, 1, 0)
	sidePanel.BackgroundColor3 = Color3.fromRGB(19, 27, 36)
	sidePanel.ZIndex = 33
	sidePanel.Parent = body
	createCorner(sidePanel, 12)
	createStroke(sidePanel, Color3.fromRGB(40, 56, 74), 1.2, 0.2)

	local searchBox = Instance.new("TextBox")
	searchBox.Name = "CitySearchBox"
	searchBox.Position = UDim2.fromOffset(10, 10)
	searchBox.Size = UDim2.new(1, -20, 0, 34)
	searchBox.BackgroundColor3 = Color3.fromRGB(26, 36, 48)
	searchBox.Font = Enum.Font.Gotham
	searchBox.TextSize = 12
	searchBox.TextColor3 = Config.Colors.TextPrimary
	searchBox.PlaceholderText = "Buscar rua, rodovia ou local..."
	searchBox.PlaceholderColor3 = Config.Colors.TextMuted
	searchBox.ClearTextOnFocus = false
	searchBox.Text = ""
	searchBox.ZIndex = 34
	searchBox.Parent = sidePanel
	createCorner(searchBox, 8)
	createStroke(searchBox, Color3.fromRGB(54, 72, 94), 1, 0.3)

	local sbPad = Instance.new("UIPadding")
	sbPad.PaddingLeft = UDim.new(0, 10)
	sbPad.PaddingRight = UDim.new(0, 10)
	sbPad.Parent = searchBox

	local listCountLbl = Instance.new("TextLabel")
	listCountLbl.Position = UDim2.fromOffset(12, 48)
	listCountLbl.Size = UDim2.new(1, -24, 0, 16)
	listCountLbl.BackgroundTransparency = 1
	listCountLbl.Font = Enum.Font.GothamSemibold
	listCountLbl.TextSize = 11
	listCountLbl.TextXAlignment = Enum.TextXAlignment.Left
	listCountLbl.TextColor3 = Config.Colors.TextMuted
	listCountLbl.Text = "Destaques das 3 cidades"
	listCountLbl.ZIndex = 34
	listCountLbl.Parent = sidePanel

	local resultsList = Instance.new("ScrollingFrame")
	resultsList.Name = "ResultsList"
	resultsList.Position = UDim2.fromOffset(10, 68)
	resultsList.Size = UDim2.new(1, -20, 1, -204)
	resultsList.BackgroundTransparency = 1
	resultsList.ClipsDescendants = true
	resultsList.ScrollBarThickness = 5
	resultsList.AutomaticCanvasSize = Enum.AutomaticSize.Y
	resultsList.CanvasSize = UDim2.fromOffset(0, 0)
	resultsList.ZIndex = 34
	resultsList.Parent = sidePanel

	local resultsLayout = Instance.new("UIListLayout")
	resultsLayout.Padding = UDim.new(0, 5)
	resultsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	resultsLayout.Parent = resultsList

	-- Card inferior com detalhes do destino selecionado + botão Teleportar
	local targetCard = Instance.new("Frame")
	targetCard.Name = "SelectedTargetCard"
	targetCard.AnchorPoint = Vector2.new(0, 1)
	targetCard.Position = UDim2.new(0, 10, 1, -10)
	targetCard.Size = UDim2.new(1, -20, 0, 112)
	targetCard.BackgroundColor3 = Color3.fromRGB(24, 34, 46)
	targetCard.ZIndex = 34
	targetCard.Parent = sidePanel
	createCorner(targetCard, 10)
	createStroke(targetCard, Config.Colors.IFSulGreen, 1.3, 0.25)

	local selCityLbl = Instance.new("TextLabel")
	selCityLbl.Position = UDim2.fromOffset(10, 8)
	selCityLbl.Size = UDim2.new(1, -20, 0, 14)
	selCityLbl.BackgroundTransparency = 1
	selCityLbl.Font = Enum.Font.GothamBold
	selCityLbl.TextSize = 10
	selCityLbl.TextXAlignment = Enum.TextXAlignment.Left
	selCityLbl.TextColor3 = Config.Colors.IFSulGreen
	selCityLbl.Text = "SAPUCAIA DO SUL"
	selCityLbl.ZIndex = 35
	selCityLbl.Parent = targetCard

	local selTitleLbl = Instance.new("TextLabel")
	selTitleLbl.Position = UDim2.fromOffset(10, 23)
	selTitleLbl.Size = UDim2.new(1, -20, 0, 18)
	selTitleLbl.BackgroundTransparency = 1
	selTitleLbl.Font = Enum.Font.GothamBold
	selTitleLbl.TextSize = 13
	selTitleLbl.TextTruncate = Enum.TextTruncate.AtEnd
	selTitleLbl.TextXAlignment = Enum.TextXAlignment.Left
	selTitleLbl.TextColor3 = Config.Colors.TextPrimary
	selTitleLbl.Text = "IFSul — Portaria Principal"
	selTitleLbl.ZIndex = 35
	selTitleLbl.Parent = targetCard

	local selMetaLbl = Instance.new("TextLabel")
	selMetaLbl.Position = UDim2.fromOffset(10, 42)
	selMetaLbl.Size = UDim2.new(1, -20, 0, 16)
	selMetaLbl.BackgroundTransparency = 1
	selMetaLbl.Font = Enum.Font.Gotham
	selMetaLbl.TextSize = 11
	selMetaLbl.TextTruncate = Enum.TextTruncate.AtEnd
	selMetaLbl.TextXAlignment = Enum.TextXAlignment.Left
	selMetaLbl.TextColor3 = Config.Colors.TextMuted
	selMetaLbl.Text = "Clique em qualquer ponto do mapa"
	selMetaLbl.ZIndex = 35
	selMetaLbl.Parent = targetCard

	local teleportBtn = Instance.new("TextButton")
	teleportBtn.Name = "TeleportButton"
	teleportBtn.AnchorPoint = Vector2.new(0, 1)
	teleportBtn.Position = UDim2.new(0, 10, 1, -8)
	teleportBtn.Size = UDim2.new(1, -20, 0, 36)
	teleportBtn.BackgroundColor3 = Config.Colors.IFSulGreen
	teleportBtn.Font = Enum.Font.GothamBold
	teleportBtn.TextSize = 14
	teleportBtn.TextColor3 = Color3.new(1, 1, 1)
	teleportBtn.Text = "Teleportar para cá"
	teleportBtn.ZIndex = 35
	teleportBtn.Parent = targetCard
	createCorner(teleportBtn, 8)

	-- Estado de câmera / seleção / teleporte
	local activeCityFilter = "all"
	local zoom = 1.0
	local centerU, centerV = worldToNorm((world.minXM + world.maxXM) * 0.5, (world.minZM + world.maxZM) * 0.5)
	local isTeleporting = false
	local selectedTarget: SelectedTarget = {
		title = "IFSul — Portaria Principal",
		subtitle = "Câmpus Sapucaia do Sul (Spawn)",
		city = "sapucaia",
		x = CityMapData.Campus.spawnM.x,
		z = CityMapData.Campus.spawnM.z,
		preferRoad = false,
		targetKey = "spawn",
	}

	local function getBaseSide(): number
		local vpSize = mapViewport.AbsoluteSize
		local minSide = math.min(vpSize.X, vpSize.Y)
		if minSide < 10 then
			return 420
		end
		return math.max(320, minSide * 1.03)
	end

	local function updateCanvasTransform()
		local vpSize = mapViewport.AbsoluteSize
		local vw, vh = vpSize.X, vpSize.Y
		if vw < 10 or vh < 10 then
			return
		end

		centerU = math.clamp(centerU, 0.08, 0.92)
		centerV = math.clamp(centerV, 0.04, 0.96)

		local baseSide = getBaseSide()
		local side = baseSide * zoom
		local left = vw * 0.5 - centerU * side
		local top = vh * 0.5 - centerV * side

		mapWorldCanvas.Size = UDim2.fromOffset(math.round(side), math.round(side))
		mapWorldCanvas.Position = UDim2.fromOffset(math.round(left), math.round(top))
		tertiaryLayer.Visible = zoom >= TERTIARY_MIN_ZOOM

		-- Atualiza barra de escala
		local metersPerPx = world.spanM / side
		local niceSteps = { 100, 200, 500, 1000, 2000, 5000, 10000 }
		local chosenM = 5000
		local chosenPx = 70
		for _, m in ipairs(niceSteps) do
			local px = m / metersPerPx
			if px >= 44 and px <= 116 then
				chosenM = m
				chosenPx = math.round(px)
				break
			elseif px < 44 then
				chosenM = m
				chosenPx = math.max(32, math.round(px))
			end
		end
		scaleBox.Size = UDim2.fromOffset(math.max(66, chosenPx + 18), 22)
		scaleBar.Size = UDim2.fromOffset(chosenPx, 2)
		scaleLbl.Text = if chosenM >= 1000 then (tostring(chosenM / 1000) .. " km") else (tostring(chosenM) .. " m")
	end

	local function focusBoxMeters(minX: number, minZ: number, maxX: number, maxZ: number, maxZoomCap: number?)
		local vpSize = mapViewport.AbsoluteSize
		local vw = math.max(320, vpSize.X)
		local vh = math.max(240, vpSize.Y)
		local baseSide = getBaseSide()

		local uSpan = math.max(0.02, (maxX - minX) / world.spanM)
		local vSpan = math.max(0.02, (maxZ - minZ) / world.spanM)
		local fitZ = math.min((vw * 0.88) / (baseSide * uSpan), (vh * 0.88) / (baseSide * vSpan))
		zoom = math.clamp(fitZ, MIN_ZOOM, maxZoomCap or MAX_ZOOM)
		centerU, centerV = worldToNorm((minX + maxX) * 0.5, (minZ + maxZ) * 0.5)
		updateCanvasTransform()
	end

	local function focusPointMeters(xM: number, zM: number, targetZoom: number?)
		if targetZoom then
			zoom = math.clamp(targetZoom, MIN_ZOOM, MAX_ZOOM)
		end
		centerU, centerV = worldToNorm(xM, zM)
		updateCanvasTransform()
	end

	local function getPlayerMeters(): (number?, number?)
		local char = player.Character
		local hrp = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
		if hrp then
			return hrp.Position.X * Config.METERS_PER_STUD, hrp.Position.Z * Config.METERS_PER_STUD
		end
		return nil, nil
	end

	local function refreshSelectedCard()
		local cColor = getCityColor(selectedTarget.city)
		selCityLbl.Text = string.upper(getCityName(selectedTarget.city))
		selCityLbl.TextColor3 = cColor
		selTitleLbl.Text = selectedTarget.title

		local px, pz = getPlayerMeters()
		local distStr = ""
		if px and pz then
			local d = math.sqrt((selectedTarget.x - px) ^ 2 + (selectedTarget.z - pz) ^ 2)
			distStr = " • " .. formatDistance(d) .. " daqui"
		end
		selMetaLbl.Text = selectedTarget.subtitle .. distStr

		local u, v = worldToNorm(selectedTarget.x, selectedTarget.z)
		targetMarker.Position = UDim2.fromScale(u, v)
		targetMarker.Visible = true
	end

	local function setSelectedTarget(target: SelectedTarget)
		selectedTarget = target
		refreshSelectedCard()
	end

	-- Índice pesquisável (Landmarks + Streets)
	local searchEntries: { SearchEntry } = {}
	for _, lm in ipairs(CityMapData.Landmarks) do
		local tKey: string? = nil
		if lm.id == "campus_portaria" then
			tKey = "spawn"
		elseif lm.id == "campus_auditorio" then
			tKey = "poi:poi_setor100_auditorio"
		elseif lm.id == "campus_biblioteca" then
			tKey = "poi:poi_biblioteca_sul"
		elseif lm.id == "campus_esportes" then
			tKey = "poi:poi_esportes"
		end
		table.insert(searchEntries, {
			kind = "landmark",
			city = lm.city,
			title = lm.title,
			subtitle = lm.subtitle,
			x = lm.x,
			z = lm.z,
			targetKey = tKey,
			search = lm.search,
			featured = true,
			color = getCityColor(lm.city),
		})
	end
	for _, st in ipairs(CityMapData.Streets) do
		table.insert(searchEntries, {
			kind = "street",
			city = st.city,
			title = st.name,
			subtitle = getCityName(st.city) .. " • " .. st.kind,
			x = st.x,
			z = st.z,
			targetKey = nil,
			search = st.search,
			featured = false,
			color = getCityColor(st.city),
		})
	end

	local function executeTeleport(target: SelectedTarget)
		if isTeleporting then
			return
		end
		isTeleporting = true
		teleportBtn.BackgroundColor3 = Color3.fromRGB(52, 68, 84)
		teleportBtn.Text = "Carregando região..."

		local payload: { [string]: any }
		if target.targetKey then
			payload = { targetKey = target.targetKey }
		else
			payload = {
				xM = target.x,
				zM = target.z,
				preferRoad = target.preferRoad,
			}
		end

		local ok, res = pcall(function()
			return teleportCityRF:InvokeServer(payload)
		end)

		isTeleporting = false
		teleportBtn.BackgroundColor3 = Config.Colors.IFSulGreen

		if ok and typeof(res) == "table" and res.ok == true then
			teleportBtn.Text = "Teleportar para cá"
			backdrop.Visible = false
		else
			local errMsg = if ok and typeof(res) == "table" and typeof(res.message) == "string"
				then res.message
				else "Não foi possível teleportar para este ponto."
			selMetaLbl.Text = errMsg
			teleportBtn.Text = "Tentar novamente"
		end
	end

	teleportBtn.MouseButton1Click:Connect(function()
		executeTeleport(selectedTarget)
	end)

	-- Reconstrução da lista lateral
	local function rebuildResultsList()
		for _, child in ipairs(resultsList:GetChildren()) do
			if child:IsA("Frame") then
				child:Destroy()
			end
		end

		local q = normalizeQuery(searchBox.Text)
		local maxShown = 65
		local shown = 0
		local totalMatched = 0

		for idx, entry in ipairs(searchEntries) do
			local cityMatch = (activeCityFilter == "all")
				or (activeCityFilter == "campus" and (entry.targetKey ~= nil or string.find(entry.search, "campus", 1, true) ~= nil))
				or (entry.city == activeCityFilter)

			if cityMatch then
				local textMatch = if q == "" then entry.featured else (string.find(entry.search, q, 1, true) ~= nil)
				if textMatch then
					totalMatched += 1
					if shown < maxShown then
						shown += 1

						local row = Instance.new("Frame")
						row.Name = "Item_" .. tostring(idx)
						row.LayoutOrder = idx
						row.Size = UDim2.new(1, -6, 0, 44)
						row.BackgroundColor3 = Color3.fromRGB(27, 37, 49)
						row.ZIndex = 35
						row.Parent = resultsList
						createCorner(row, 8)

						local bar = Instance.new("Frame")
						bar.Position = UDim2.fromOffset(4, 6)
						bar.Size = UDim2.new(0, 4, 1, -12)
						bar.BackgroundColor3 = entry.color
						bar.BorderSizePixel = 0
						bar.ZIndex = 36
						bar.Parent = row
						createCorner(bar, 2)

						local pickBtn = Instance.new("TextButton")
						pickBtn.Position = UDim2.fromOffset(12, 2)
						pickBtn.Size = UDim2.new(1, -62, 1, -4)
						pickBtn.BackgroundTransparency = 1
						pickBtn.Text = ""
						pickBtn.ZIndex = 36
						pickBtn.Parent = row

						local tLbl = Instance.new("TextLabel")
						tLbl.Position = UDim2.fromOffset(0, 3)
						tLbl.Size = UDim2.new(1, 0, 0, 17)
						tLbl.BackgroundTransparency = 1
						tLbl.Font = Enum.Font.GothamBold
						tLbl.TextSize = 12
						tLbl.TextTruncate = Enum.TextTruncate.AtEnd
						tLbl.TextXAlignment = Enum.TextXAlignment.Left
						tLbl.TextColor3 = Config.Colors.TextPrimary
						tLbl.Text = entry.title
						tLbl.ZIndex = 36
						tLbl.Parent = pickBtn

						local sLbl = Instance.new("TextLabel")
						sLbl.Position = UDim2.fromOffset(0, 21)
						sLbl.Size = UDim2.new(1, 0, 0, 14)
						sLbl.BackgroundTransparency = 1
						sLbl.Font = Enum.Font.Gotham
						sLbl.TextSize = 10
						sLbl.TextTruncate = Enum.TextTruncate.AtEnd
						sLbl.TextXAlignment = Enum.TextXAlignment.Left
						sLbl.TextColor3 = Config.Colors.TextMuted
						sLbl.Text = entry.subtitle
						sLbl.ZIndex = 36
						sLbl.Parent = pickBtn

						local goBtn = Instance.new("TextButton")
						goBtn.AnchorPoint = Vector2.new(1, 0.5)
						goBtn.Position = UDim2.new(1, -6, 0.5, 0)
						goBtn.Size = UDim2.fromOffset(42, 28)
						goBtn.BackgroundColor3 = Config.Colors.IFSulGreen
						goBtn.Font = Enum.Font.GothamBold
						goBtn.TextSize = 11
						goBtn.TextColor3 = Color3.new(1, 1, 1)
						goBtn.Text = "Ir"
						goBtn.ZIndex = 36
						goBtn.Parent = row
						createCorner(goBtn, 6)

						local targetObj: SelectedTarget = {
							title = entry.title,
							subtitle = entry.subtitle,
							city = entry.city,
							x = entry.x,
							z = entry.z,
							preferRoad = (entry.targetKey == nil),
							targetKey = entry.targetKey,
						}

						pickBtn.MouseButton1Click:Connect(function()
							setSelectedTarget(targetObj)
							focusPointMeters(entry.x, entry.z, math.max(zoom, 4.5))
						end)

						goBtn.MouseButton1Click:Connect(function()
							setSelectedTarget(targetObj)
							executeTeleport(targetObj)
						end)
					end
				end
			end
		end

		if q == "" then
			listCountLbl.Text = string.format("Destaques (%d locais)", totalMatched)
		elseif totalMatched > maxShown then
			listCountLbl.Text = string.format("Mostrando %d de %d resultados", shown, totalMatched)
		else
			listCountLbl.Text = string.format("%d resultados encontrados", totalMatched)
		end
	end

	-- Botões de filtro rápido de cidades no cabeçalho
	type FilterSpec = { id: string, label: string, color: Color3 }
	local filterSpecs: { FilterSpec } = {
		{ id = "all", label = "Todas", color = Color3.fromRGB(58, 76, 98) },
		{ id = "campus", label = "IFSul", color = Config.Colors.IFSulGreen },
		{ id = "sapucaia", label = "Sapucaia", color = getCityColor("sapucaia") },
		{ id = "sao_leopoldo", label = "São Leopoldo", color = getCityColor("sao_leopoldo") },
		{ id = "portao", label = "Portão", color = getCityColor("portao") },
	}
	local filterBtns: { [string]: TextButton } = {}

	local function updateFilterStyles()
		for _, spec in ipairs(filterSpecs) do
			local b = filterBtns[spec.id]
			if b then
				local active = (spec.id == activeCityFilter)
				b.BackgroundColor3 = if active then spec.color else Color3.fromRGB(30, 40, 52)
				b.TextColor3 = if active then Color3.new(1, 1, 1) else Config.Colors.TextMuted
			end
		end
	end

	local function applyCityFilter(filterId: string)
		activeCityFilter = filterId
		updateFilterStyles()
		rebuildResultsList()

		if filterId == "all" then
			focusBoxMeters(world.minXM, world.minZM, world.maxXM, world.maxZM, 3.0)
		elseif filterId == "campus" then
			focusPointMeters(CityMapData.Campus.centerM.x, CityMapData.Campus.centerM.z, 12.0)
		else
			local cInfo = cityById[filterId]
			if cInfo then
				focusBoxMeters(cInfo.boundsM.minX, cInfo.boundsM.minZ, cInfo.boundsM.maxX, cInfo.boundsM.maxZ, 8.0)
			end
		end
	end

	for order, spec in ipairs(filterSpecs) do
		local fb = Instance.new("TextButton")
		fb.Name = "Filter_" .. spec.id
		fb.LayoutOrder = order
		fb.AutomaticSize = Enum.AutomaticSize.X
		fb.Size = UDim2.fromOffset(0, 28)
		fb.BackgroundColor3 = Color3.fromRGB(30, 40, 52)
		fb.Font = Enum.Font.GothamBold
		fb.TextSize = 12
		fb.TextColor3 = Config.Colors.TextMuted
		fb.Text = spec.label
		fb.ZIndex = 34
		fb.Parent = filterBar
		createCorner(fb, 99)

		local fp = Instance.new("UIPadding")
		fp.PaddingLeft = UDim.new(0, 12)
		fp.PaddingRight = UDim.new(0, 12)
		fp.Parent = fb

		filterBtns[spec.id] = fb
		fb.MouseButton1Click:Connect(function()
			applyCityFilter(spec.id)
		end)
	end

	updateFilterStyles()
	rebuildResultsList()
	searchBox:GetPropertyChangedSignal("Text"):Connect(rebuildResultsList)

	-- Construção assíncrona das camadas vetoriais para nunca travar a abertura do jogo
	local function addSegment(parent: Frame, x1: number, z1: number, x2: number, z2: number, color: Color3, thicknessPx: number, zIndex: number, transparency: number?)
		local u1, v1 = worldToNorm(x1, z1)
		local u2, v2 = worldToNorm(x2, z2)
		local du = u2 - u1
		local dv = v2 - v1
		local len = math.sqrt(du * du + dv * dv)
		if len < 1e-6 then
			return
		end
		local line = Instance.new("Frame")
		line.AnchorPoint = Vector2.new(0.5, 0.5)
		line.Position = UDim2.fromScale((u1 + u2) * 0.5, (v1 + v2) * 0.5)
		line.Size = UDim2.new(len, 1, 0, thicknessPx)
		line.Rotation = math.deg(math.atan2(dv, du))
		line.BackgroundColor3 = color
		line.BackgroundTransparency = transparency or 0
		line.BorderSizePixel = 0
		line.ZIndex = zIndex
		line.Parent = parent
	end

	task.spawn(function()
		local created = 0
		local function yieldIfNeeded()
			created += 1
			if created % 280 == 0 then
				task.wait()
			end
		end

		-- 1. Massa territorial das 3 cidades (run-length tiles)
		local tileNorm = world.tileSizeM / world.spanM
		for _, cInfo in ipairs(CityMapData.Cities) do
			local runs = cInfo.tileRuns
			for i = 1, #runs, 4 do
				local txStart = runs[i]
				local tz = runs[i + 1]
				local runLen = runs[i + 2]
				local tier = runs[i + 3]

				local u0 = (txStart * world.tileSizeM - world.originXM) / world.spanM
				local v0 = (tz * world.tileSizeM - world.originZM) / world.spanM
				local block = Instance.new("Frame")
				block.Position = UDim2.fromScale(u0, v0)
				block.Size = UDim2.fromScale(runLen * tileNorm + 0.0005, tileNorm + 0.0005)
				block.BackgroundColor3 = if tier >= 2 then cInfo.urbanColor else cInfo.landColor
				block.BackgroundTransparency = if tier == 3 then 0.08 elseif tier == 2 then 0.2 else 0.42
				block.BorderSizePixel = 0
				block.ZIndex = 34
				block.Parent = landLayer
				yieldIfNeeded()
			end
		end
		landLayer.Parent = mapWorldCanvas
		task.wait()

		-- 2. Malha viária por hierarquia
		local function populateRoadLayer(layer: Frame, segs: { number }, color: Color3, thicknessPx: number, zIndex: number, transp: number)
			for i = 1, #segs, 4 do
				addSegment(layer, segs[i], segs[i + 1], segs[i + 2], segs[i + 3], color, thicknessPx, zIndex, transp)
				yieldIfNeeded()
			end
			layer.Parent = mapWorldCanvas
		end

		populateRoadLayer(tertiaryLayer, CityMapData.Roads.tertiary, Color3.fromRGB(78, 97, 118), 1, 35, 0.35)
		task.wait()
		populateRoadLayer(secondaryLayer, CityMapData.Roads.secondary, Color3.fromRGB(134, 158, 184), 1, 36, 0.2)
		task.wait()
		populateRoadLayer(primaryLayer, CityMapData.Roads.primary, Color3.fromRGB(232, 212, 134), 2, 37, 0.08)
		task.wait()
		populateRoadLayer(highwayLayer, CityMapData.Roads.highways, Color3.fromRGB(246, 166, 44), 3, 38, 0.02)
		task.wait()

		-- 3. Contornos municipais IBGE
		for _, cInfo in ipairs(CityMapData.Cities) do
			local bsegs = cInfo.boundarySegs
			for i = 1, #bsegs, 4 do
				addSegment(borderLayer, bsegs[i], bsegs[i + 1], bsegs[i + 2], bsegs[i + 3], cInfo.borderColor, 2, 39, 0.2)
				yieldIfNeeded()
			end
		end
		borderLayer.Parent = mapWorldCanvas
		task.wait()

		-- 4. Perímetro e destaque do Câmpus IFSul
		local pSegs = CityMapData.Campus.perimeterSegs
		for i = 1, #pSegs, 4 do
			addSegment(campusLayer, pSegs[i], pSegs[i + 1], pSegs[i + 2], pSegs[i + 3], Color3.fromRGB(92, 245, 128), 3, 40, 0)
		end
		local cu, cv = worldToNorm(CityMapData.Campus.centerM.x, CityMapData.Campus.centerM.z)
		local campusBadge = Instance.new("TextButton")
		campusBadge.AnchorPoint = Vector2.new(0.5, 0.5)
		campusBadge.Position = UDim2.fromScale(cu, cv)
		campusBadge.AutomaticSize = Enum.AutomaticSize.X
		campusBadge.Size = UDim2.fromOffset(0, 22)
		campusBadge.BackgroundColor3 = Config.Colors.IFSulGreen
		campusBadge.Font = Enum.Font.GothamBlack
		campusBadge.TextSize = 11
		campusBadge.TextColor3 = Color3.new(1, 1, 1)
		campusBadge.Text = "IFSul Câmpus"
		campusBadge.ZIndex = 42
		campusBadge.Parent = campusLayer
		createCorner(campusBadge, 99)
		createStroke(campusBadge, Color3.new(1, 1, 1), 1.5, 0.1)
		local cbPad = Instance.new("UIPadding")
		cbPad.PaddingLeft = UDim.new(0, 8)
		cbPad.PaddingRight = UDim.new(0, 8)
		cbPad.Parent = campusBadge

		campusBadge.MouseButton1Click:Connect(function()
			setSelectedTarget({
				title = "IFSul — Portaria Principal",
				subtitle = "Câmpus Sapucaia do Sul (Spawn)",
				city = "sapucaia",
				x = CityMapData.Campus.spawnM.x,
				z = CityMapData.Campus.spawnM.z,
				preferRoad = false,
				targetKey = "spawn",
			})
			focusPointMeters(CityMapData.Campus.centerM.x, CityMapData.Campus.centerM.z, 12.0)
		end)
		campusLayer.Parent = mapWorldCanvas

		-- 5. Rótulos das 3 cidades
		for _, cInfo in ipairs(CityMapData.Cities) do
			local lx, lz = cInfo.centerM.x, cInfo.centerM.z
			if cInfo.id == "sapucaia" then
				lx, lz = 2300, 2350
			end
			local lu, lv = worldToNorm(lx, lz)
			local lbl = Instance.new("TextLabel")
			lbl.AnchorPoint = Vector2.new(0.5, 0.5)
			lbl.Position = UDim2.fromScale(lu, lv)
			lbl.AutomaticSize = Enum.AutomaticSize.XY
			lbl.Size = UDim2.fromOffset(0, 22)
			lbl.BackgroundColor3 = Color3.fromRGB(12, 18, 26)
			lbl.BackgroundTransparency = 0.2
			lbl.Font = Enum.Font.GothamBlack
			lbl.TextSize = 12
			lbl.TextColor3 = cInfo.borderColor
			lbl.Text = string.upper(cInfo.name)
			lbl.ZIndex = 41
			lbl.Parent = labelsLayer
			createCorner(lbl, 6)
			createStroke(lbl, cInfo.borderColor, 1.1, 0.35)
			local lPad = Instance.new("UIPadding")
			lPad.PaddingLeft = UDim.new(0, 8)
			lPad.PaddingRight = UDim.new(0, 8)
			lPad.PaddingTop = UDim.new(0, 2)
			lPad.PaddingBottom = UDim.new(0, 2)
			lPad.Parent = lbl
		end
		labelsLayer.Parent = mapWorldCanvas

		-- 6. Pins clicáveis para os marcos viários das 3 cidades
		for _, lm in ipairs(CityMapData.Landmarks) do
			if lm.id ~= "campus_portaria" then
				local pu, pv = worldToNorm(lm.x, lm.z)
				local pin = Instance.new("TextButton")
				pin.Name = "Pin_" .. lm.id
				pin.AnchorPoint = Vector2.new(0.5, 0.5)
				pin.Position = UDim2.fromScale(pu, pv)
				pin.Size = UDim2.fromOffset(12, 12)
				pin.BackgroundColor3 = getCityColor(lm.city)
				pin.Text = ""
				pin.ZIndex = 42
				pin.Parent = pinsLayer
				createCorner(pin, 99)
				createStroke(pin, Color3.new(1, 1, 1), 1.5, 0.1)

				pin.MouseButton1Click:Connect(function()
					local tKey: string? = nil
					if lm.id == "campus_auditorio" then
						tKey = "poi:poi_setor100_auditorio"
					elseif lm.id == "campus_biblioteca" then
						tKey = "poi:poi_biblioteca_sul"
					elseif lm.id == "campus_esportes" then
						tKey = "poi:poi_esportes"
					end
					setSelectedTarget({
						title = lm.title,
						subtitle = lm.subtitle,
						city = lm.city,
						x = lm.x,
						z = lm.z,
						preferRoad = (tKey == nil),
						targetKey = tKey,
					})
				end)
			end
		end
		pinsLayer.Parent = mapWorldCanvas
	end)

	-- Encontra a rua/marco mais próximo de um clique livre no mapa
	local function describeClickedPoint(xM: number, zM: number): (string, string, string, boolean, number, number)
		local bestCity = "sapucaia"
		local bestCityDist = math.huge
		for _, cInfo in ipairs(CityMapData.Cities) do
			local b = cInfo.boundsM
			if xM >= b.minX and xM <= b.maxX and zM >= b.minZ and zM <= b.maxZ then
				local cx = (b.minX + b.maxX) * 0.5
				local cz = (b.minZ + b.maxZ) * 0.5
				local dc = math.sqrt((xM - cx) ^ 2 + (zM - cz) ^ 2)
				if dc < bestCityDist then
					bestCityDist = dc
					bestCity = cInfo.id
				end
			end
		end

		local bestStreet: CityMapData.CityMapStreet? = nil
		local bestStreetDist = math.huge
		for _, st in ipairs(CityMapData.Streets) do
			local d = math.sqrt((st.x - xM) ^ 2 + (st.z - zM) ^ 2)
			if d < bestStreetDist then
				bestStreetDist = d
				bestStreet = st
			end
		end

		if bestStreet and bestStreetDist <= 380 then
			bestCity = bestStreet.city
			return bestStreet.name, getCityName(bestCity) .. " • Próximo à via", bestCity, true, xM, zM
		end

		if bestStreet then
			bestCity = bestStreet.city
		end
		return string.format("Ponto (%d m, %d m)", math.round(xM), math.round(zM)),
			getCityName(bestCity) .. " • Clique livre",
			bestCity,
			true,
			xM,
			zM
	end

	-- Interação de Pan, Zoom e Clique / Duplo Clique no MapViewport
	local isDragging = false
	local dragStartScreen = Vector2.zero
	local dragLastScreen = Vector2.zero
	local lastClickAt = 0
	local lastClickPos = Vector2.zero

	local function screenPosToMeters(screenX: number, screenY: number): (number, number)
		local vpPos = mapViewport.AbsolutePosition
		local vpSize = mapViewport.AbsoluteSize
		local baseSide = getBaseSide()
		local side = baseSide * zoom
		local left = vpSize.X * 0.5 - centerU * side
		local top = vpSize.Y * 0.5 - centerV * side
		local relX = screenX - vpPos.X
		local relY = screenY - vpPos.Y
		local u = (relX - left) / side
		local v = (relY - top) / side
		return normToWorld(u, v)
	end

	local function applyZoomAroundScreenPoint(newZoom: number, screenX: number, screenY: number)
		local vpPos = mapViewport.AbsolutePosition
		local vpSize = mapViewport.AbsoluteSize
		local oldSide = getBaseSide() * zoom
		local oldLeft = vpSize.X * 0.5 - centerU * oldSide
		local oldTop = vpSize.Y * 0.5 - centerV * oldSide
		local relX = screenX - vpPos.X
		local relY = screenY - vpPos.Y
		local uAt = (relX - oldLeft) / oldSide
		local vAt = (relY - oldTop) / oldSide

		zoom = math.clamp(newZoom, MIN_ZOOM, MAX_ZOOM)
		local newSide = getBaseSide() * zoom
		local newLeft = relX - uAt * newSide
		local newTop = relY - vAt * newSide
		centerU = (vpSize.X * 0.5 - newLeft) / newSide
		centerV = (vpSize.Y * 0.5 - newTop) / newSide
		updateCanvasTransform()
	end

	mapViewport.InputBegan:Connect(function(input: InputObject)
		if not backdrop.Visible then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			isDragging = true
			dragStartScreen = Vector2.new(input.Position.X, input.Position.Y)
			dragLastScreen = dragStartScreen
		end
	end)

	mapViewport.InputChanged:Connect(function(input: InputObject)
		if not backdrop.Visible then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseWheel then
			local factor = if input.Position.Z > 0 then 1.28 else (1 / 1.28)
			applyZoomAroundScreenPoint(zoom * factor, input.Position.X, input.Position.Y)
		end
	end)

	UserInputService.InputChanged:Connect(function(input: InputObject)
		if not isDragging or not backdrop.Visible then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
			local cur = Vector2.new(input.Position.X, input.Position.Y)
			local delta = cur - dragLastScreen
			dragLastScreen = cur
			local side = getBaseSide() * zoom
			centerU -= delta.X / side
			centerV -= delta.Y / side
			updateCanvasTransform()
		end
	end)

	UserInputService.InputEnded:Connect(function(input: InputObject)
		if not isDragging then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			isDragging = false
			if not backdrop.Visible then
				return
			end
			local endPos = Vector2.new(input.Position.X, input.Position.Y)
			if (endPos - dragStartScreen).Magnitude <= 7 then
				local vpPos = mapViewport.AbsolutePosition
				local vpSize = mapViewport.AbsoluteSize
				if endPos.X >= vpPos.X and endPos.X <= vpPos.X + vpSize.X and endPos.Y >= vpPos.Y and endPos.Y <= vpPos.Y + vpSize.Y then
					local xM, zM = screenPosToMeters(endPos.X, endPos.Y)
					local title, sub, cityId, preferRoad, tx, tz = describeClickedPoint(xM, zM)
					local target: SelectedTarget = {
						title = title,
						subtitle = sub,
						city = cityId,
						x = tx,
						z = tz,
						preferRoad = preferRoad,
						targetKey = nil,
					}
					setSelectedTarget(target)

					local now = os.clock()
					if (now - lastClickAt) <= 0.36 and (endPos - lastClickPos).Magnitude <= 14 then
						lastClickAt = 0
						executeTeleport(target)
					else
						lastClickAt = now
						lastClickPos = endPos
					end
				end
			end
		end
	end)

	zoomInBtn.MouseButton1Click:Connect(function()
		local center = mapViewport.AbsolutePosition + mapViewport.AbsoluteSize * 0.5
		applyZoomAroundScreenPoint(zoom * 1.45, center.X, center.Y)
	end)

	zoomOutBtn.MouseButton1Click:Connect(function()
		local center = mapViewport.AbsolutePosition + mapViewport.AbsoluteSize * 0.5
		applyZoomAroundScreenPoint(zoom / 1.45, center.X, center.Y)
	end)

	centerPlayerBtn.MouseButton1Click:Connect(function()
		local px, pz = getPlayerMeters()
		if px and pz then
			focusPointMeters(px, pz, math.max(zoom, 6.0))
		end
	end)

	overviewBtn.MouseButton1Click:Connect(function()
		applyCityFilter("all")
	end)

	mapViewport:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		if backdrop.Visible then
			updateCanvasTransform()
		end
	end)

	-- Atualiza pino "Você" e distância quando o mapa está aberto
	local renderConn = RunService.RenderStepped:Connect(function()
		if not backdrop.Visible then
			return
		end
		local px, pz = getPlayerMeters()
		if px and pz then
			local pu, pv = worldToNorm(px, pz)
			playerMarker.Position = UDim2.fromScale(pu, pv)
			playerMarker.Visible = true
		else
			playerMarker.Visible = false
		end
	end)

	local function setVisible(visible: boolean)
		if visible and onOpenCallback then
			onOpenCallback()
		end
		backdrop.Visible = visible
		if visible then
			task.defer(function()
				if activeCityFilter == "all" and zoom <= 1.05 then
					focusBoxMeters(world.minXM, world.minZM, world.maxXM, world.maxZM, 3.0)
				else
					updateCanvasTransform()
				end
				refreshSelectedCard()
			end)
		end
	end

	closeBtn.MouseButton1Click:Connect(function()
		setVisible(false)
	end)
	backdrop.MouseButton1Click:Connect(function()
		setVisible(false)
	end)

	return {
		SetVisible = setVisible,
		IsVisible = function(): boolean
			return backdrop.Visible
		end,
		Toggle = function()
			setVisible(not backdrop.Visible)
		end,
		Destroy = function()
			renderConn:Disconnect()
			backdrop:Destroy()
		end,
	}
end

return CityMapModal
