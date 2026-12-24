--!strict
-- Mapa cartográfico interativo das 3 cidades (Sapucaia do Sul, São Leopoldo e Portão)
-- Renderização híbrida: Basemap 1024x1024 supersampled (Roblox Image Asset) + camadas vetoriais de alto zoom.

local ContentProvider = game:GetService("ContentProvider")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local Config = require(IFSulFolder:WaitForChild("Config"))
local CityMapData = require(IFSulFolder:WaitForChild("CityMapData"))
local SafeZones = require(IFSulFolder:WaitForChild("SafeZones"))
local Gps = require(script.Parent:WaitForChild("Gps"))

export type CityMapController = {
	SetVisible: (visible: boolean) -> (),
	IsVisible: () -> boolean,
	Toggle: () -> (),
	Destroy: () -> (),
}

type SearchEntry = {
	id: string,
	kind: string, -- "station" | "campus" | "highway" | "avenue" | "street"
	tag: string,
	city: string,
	title: string,
	subtitle: string,
	x: number,
	z: number,
	targetKey: string?,
	stationId: string?,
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
	stationId: string?, -- só estações permitem viajar; o resto vira destino do GPS
}

type PinRecord = {
	id: string,
	title: string,
	city: string,
	u: number,
	v: number,
	isCampusSub: boolean,
	priority: number,
	button: TextButton,
}

type WorldAnchorGui = {
	u: number,
	v: number,
	halfW: number,
	halfH: number,
	gui: GuiObject,
}

local CityMapModal = {}

local MIN_ZOOM = 0.82
local MAX_ZOOM = 18.0
local VECTOR_ROAD_ZOOM = 2.75
local VECTOR_TERTIARY_ZOOM = 4.2
local CAMPUS_DETAIL_ZOOM = 4.6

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

local PT_UPPER_MAP: { [string]: string } = {
	["á"] = "Á", ["à"] = "À", ["â"] = "Â", ["ã"] = "Ã", ["ä"] = "Ä",
	["é"] = "É", ["è"] = "È", ["ê"] = "Ê", ["ë"] = "Ë",
	["í"] = "Í", ["ì"] = "Ì", ["î"] = "Î", ["ï"] = "Ï",
	["ó"] = "Ó", ["ò"] = "Ò", ["ô"] = "Ô", ["õ"] = "Õ", ["ö"] = "Ö",
	["ú"] = "Ú", ["ù"] = "Ù", ["û"] = "Û", ["ü"] = "Ü",
	["ç"] = "Ç",
}

local function utf8UpperPt(text: string): string
	local res = string.upper(text)
	for low, up in pairs(PT_UPPER_MAP) do
		res = string.gsub(res, low, up)
	end
	return res
end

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

local function createStroke(parent: GuiObject, color: Color3, thickness: number, transparency: number?): UIStroke
	local s = Instance.new("UIStroke")
	s.Color = color
	s.Thickness = thickness
	s.Transparency = transparency or 0
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
	return s
end

local function createPadding(parent: GuiObject, left: number, right: number, top: number, bottom: number)
	local p = Instance.new("UIPadding")
	p.PaddingLeft = UDim.new(0, left)
	p.PaddingRight = UDim.new(0, right)
	p.PaddingTop = UDim.new(0, top)
	p.PaddingBottom = UDim.new(0, bottom)
	p.Parent = parent
end

local function addCrossIcon(parent: GuiObject, barLen: number, barThick: number, color: Color3, zIndex: number)
	for _, rot in ipairs({ 45, -45 }) do
		local bar = Instance.new("Frame")
		bar.AnchorPoint = Vector2.new(0.5, 0.5)
		bar.Position = UDim2.fromScale(0.5, 0.5)
		bar.Size = UDim2.fromOffset(barLen, barThick)
		bar.Rotation = rot
		bar.BackgroundColor3 = color
		bar.BorderSizePixel = 0
		bar.ZIndex = zIndex
		bar.Parent = parent
		createCorner(bar, 2)
	end
end

local function addSearchMagnifier(parent: GuiObject, color: Color3, zIndex: number)
	local iconHolder = Instance.new("Frame")
	iconHolder.Position = UDim2.fromOffset(10, 0)
	iconHolder.Size = UDim2.new(0, 18, 1, 0)
	iconHolder.BackgroundTransparency = 1
	iconHolder.ZIndex = zIndex
	iconHolder.Parent = parent

	local ring = Instance.new("Frame")
	ring.AnchorPoint = Vector2.new(0.5, 0.5)
	ring.Position = UDim2.new(0.5, -1, 0.5, -1)
	ring.Size = UDim2.fromOffset(10, 10)
	ring.BackgroundTransparency = 1
	ring.ZIndex = zIndex
	ring.Parent = iconHolder
	createCorner(ring, 99)
	createStroke(ring, color, 1.8, 0)

	local handle = Instance.new("Frame")
	handle.AnchorPoint = Vector2.new(0.5, 0.5)
	handle.Position = UDim2.new(0.5, 5, 0.5, 5)
	handle.Size = UDim2.fromOffset(6, 2)
	handle.Rotation = 45
	handle.BackgroundColor3 = color
	handle.BorderSizePixel = 0
	handle.ZIndex = zIndex
	handle.Parent = iconHolder
	createCorner(handle, 2)
end

local function classifyEntryTag(title: string, subtitle: string, isCampus: boolean): (string, string, Color3?)
	if isCampus then
		return "campus", "IF", Color3.fromRGB(52, 198, 92)
	end
	local low = string.lower(title .. " " .. subtitle)
	if string.find(low, "rodovia", 1, true) or string.find(low, "br-", 1, true) or string.find(low, "rs-", 1, true) or string.find(low, "ers-", 1, true) then
		return "highway", "BR", Color3.fromRGB(246, 162, 48)
	end
	if string.find(low, "avenida", 1, true) or string.find(low, "via principal", 1, true) then
		return "avenue", "AV", nil
	end
	return "street", "R", nil
end

function CityMapModal.Init(
	screenGui: ScreenGui,
	travelRF: RemoteFunction,
	onOpenCallback: (() -> ())?
): CityMapController
	local player = Players.LocalPlayer
	local world = CityMapData.World
	local basemapReady = false

	local cityById: { [string]: CityMapData.CityMapCityInfo } = {}
	for _, c in ipairs(CityMapData.Cities) do
		cityById[c.id] = c
	end

	local function getCityColor(cityId: string): Color3
		local info = cityById[cityId]
		return if info then info.color else Config.Colors.IFSulGreen
	end

	local function getCityBorderColor(cityId: string): Color3
		local info = cityById[cityId]
		return if info then info.borderColor else Color3.fromRGB(94, 234, 124)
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

	-- Backdrop translúcido escuro
	local backdrop = Instance.new("TextButton")
	backdrop.Name = "CityMapBackdrop"
	backdrop.Size = UDim2.fromScale(1, 1)
	backdrop.BackgroundColor3 = Color3.fromRGB(5, 9, 15)
	backdrop.BackgroundTransparency = 0.34
	backdrop.Text = ""
	backdrop.AutoButtonColor = false
	backdrop.Visible = false
	backdrop.ZIndex = 30
	backdrop.Parent = screenGui

	-- Janela principal do Mapa
	local modal = Instance.new("Frame")
	modal.Name = "CityMapModal"
	modal.AnchorPoint = Vector2.new(0.5, 0.5)
	modal.Position = UDim2.fromScale(0.5, 0.5)
	modal.Size = UDim2.fromScale(0.92, 0.89)
	modal.BackgroundColor3 = Color3.fromRGB(14, 21, 31)
	modal.BackgroundTransparency = 0.02
	modal.ZIndex = 31
	modal.Parent = backdrop
	createCorner(modal, 16)
	createStroke(modal, Color3.fromRGB(56, 82, 110), 1.5, 0.12)

	local modalGrad = Instance.new("UIGradient")
	modalGrad.Rotation = 90
	modalGrad.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(22, 32, 46)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(12, 18, 27)),
	})
	modalGrad.Parent = modal

	local modalConstraint = Instance.new("UISizeConstraint")
	modalConstraint.MinSize = Vector2.new(360, 260)
	modalConstraint.MaxSize = Vector2.new(1180, 710)
	modalConstraint.Parent = modal

	-- Friso superior institucional sutil
	local topAccent = Instance.new("Frame")
	topAccent.Size = UDim2.new(1, -32, 0, 2)
	topAccent.Position = UDim2.fromOffset(16, 0)
	topAccent.BackgroundColor3 = Config.Colors.IFSulGreen
	topAccent.BackgroundTransparency = 0.25
	topAccent.BorderSizePixel = 0
	topAccent.ZIndex = 33
	topAccent.Parent = modal
	local accentGrad = Instance.new("UIGradient")
	accentGrad.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.85),
		NumberSequenceKeypoint.new(0.2, 0.05),
		NumberSequenceKeypoint.new(0.8, 0.05),
		NumberSequenceKeypoint.new(1, 0.85),
	})
	accentGrad.Parent = topAccent

	-- Bloqueador para cliques internos não fecharem o modal
	local modalBlocker = Instance.new("TextButton")
	modalBlocker.Size = UDim2.fromScale(1, 1)
	modalBlocker.BackgroundTransparency = 1
	modalBlocker.Text = ""
	modalBlocker.AutoButtonColor = false
	modalBlocker.ZIndex = 31
	modalBlocker.Parent = modal

	-- Cabeçalho superior
	local header = Instance.new("Frame")
	header.Name = "Header"
	header.Size = UDim2.new(1, -28, 0, 46)
	header.Position = UDim2.fromOffset(14, 10)
	header.BackgroundTransparency = 1
	header.ZIndex = 33
	header.Parent = modal

	local titleBadge = Instance.new("Frame")
	titleBadge.Position = UDim2.fromOffset(0, 5)
	titleBadge.Size = UDim2.fromOffset(36, 36)
	titleBadge.BackgroundColor3 = Color3.fromRGB(24, 62, 42)
	titleBadge.ZIndex = 34
	titleBadge.Parent = header
	createCorner(titleBadge, 10)
	createStroke(titleBadge, Color3.fromRGB(72, 206, 108), 1.2, 0.25)

	local badgeIcon = Instance.new("TextLabel")
	badgeIcon.Size = UDim2.fromScale(1, 1)
	badgeIcon.BackgroundTransparency = 1
	badgeIcon.Font = Enum.Font.GothamBlack
	badgeIcon.TextSize = 13
	badgeIcon.TextColor3 = Color3.fromRGB(116, 245, 148)
	badgeIcon.Text = "3C"
	badgeIcon.ZIndex = 35
	badgeIcon.Parent = titleBadge

	local titleLbl = Instance.new("TextLabel")
	titleLbl.Position = UDim2.fromOffset(46, 3)
	titleLbl.Size = UDim2.fromOffset(186, 20)
	titleLbl.BackgroundTransparency = 1
	titleLbl.Font = Enum.Font.GothamBlack
	titleLbl.TextSize = 16
	titleLbl.TextXAlignment = Enum.TextXAlignment.Left
	titleLbl.TextColor3 = Color3.fromRGB(242, 247, 255)
	titleLbl.Text = "Mapa das 3 Cidades"
	titleLbl.ZIndex = 34
	titleLbl.Parent = header

	local subtitleHeaderLbl = Instance.new("TextLabel")
	subtitleHeaderLbl.Position = UDim2.fromOffset(46, 23)
	subtitleHeaderLbl.Size = UDim2.fromOffset(196, 15)
	subtitleHeaderLbl.BackgroundTransparency = 1
	subtitleHeaderLbl.Font = Enum.Font.GothamMedium
	subtitleHeaderLbl.TextSize = 10
	subtitleHeaderLbl.TextXAlignment = Enum.TextXAlignment.Left
	subtitleHeaderLbl.TextColor3 = Color3.fromRGB(134, 156, 182)
	subtitleHeaderLbl.Text = "Sapucaia • São Leopoldo • Portão"
	subtitleHeaderLbl.ZIndex = 34
	subtitleHeaderLbl.Parent = header

	-- Barra segmentada compacta de filtros regionais
	local filterTrack = Instance.new("Frame")
	filterTrack.Name = "CityFilters"
	filterTrack.Position = UDim2.fromOffset(236, 6)
	filterTrack.AutomaticSize = Enum.AutomaticSize.X
	filterTrack.Size = UDim2.fromOffset(0, 34)
	filterTrack.BackgroundColor3 = Color3.fromRGB(10, 15, 23)
	filterTrack.BackgroundTransparency = 0.12
	filterTrack.ZIndex = 34
	filterTrack.Parent = header
	createCorner(filterTrack, 99)
	createStroke(filterTrack, Color3.fromRGB(38, 55, 74), 1, 0.25)
	createPadding(filterTrack, 4, 4, 4, 4)

	local filterLayout = Instance.new("UIListLayout")
	filterLayout.FillDirection = Enum.FillDirection.Horizontal
	filterLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	filterLayout.Padding = UDim.new(0, 4)
	filterLayout.SortOrder = Enum.SortOrder.LayoutOrder
	filterLayout.Parent = filterTrack

	local keyHintLbl = Instance.new("TextLabel")
	keyHintLbl.AnchorPoint = Vector2.new(1, 0.5)
	keyHintLbl.Position = UDim2.new(1, -42, 0.5, 0)
	keyHintLbl.Size = UDim2.fromOffset(44, 24)
	keyHintLbl.BackgroundColor3 = Color3.fromRGB(18, 26, 38)
	keyHintLbl.Font = Enum.Font.GothamBold
	keyHintLbl.TextSize = 10
	keyHintLbl.TextColor3 = Color3.fromRGB(142, 166, 192)
	keyHintLbl.Text = "ESC"
	keyHintLbl.ZIndex = 34
	keyHintLbl.Parent = header
	createCorner(keyHintLbl, 6)
	createStroke(keyHintLbl, Color3.fromRGB(45, 64, 86), 1, 0.35)

	local closeBtn = Instance.new("TextButton")
	closeBtn.Name = "CloseButton"
	closeBtn.AnchorPoint = Vector2.new(1, 0.5)
	closeBtn.Position = UDim2.new(1, 0, 0.5, 0)
	closeBtn.Size = UDim2.fromOffset(34, 34)
	closeBtn.BackgroundColor3 = Color3.fromRGB(28, 39, 54)
	closeBtn.Text = ""
	closeBtn.ZIndex = 34
	closeBtn.Parent = header
	createCorner(closeBtn, 10)
	createStroke(closeBtn, Color3.fromRGB(62, 84, 108), 1, 0.25)
	addCrossIcon(closeBtn, 14, 2, Color3.fromRGB(228, 238, 250), 35)

	closeBtn.MouseEnter:Connect(function()
		closeBtn.BackgroundColor3 = Color3.fromRGB(168, 46, 54)
	end)
	closeBtn.MouseLeave:Connect(function()
		closeBtn.BackgroundColor3 = Color3.fromRGB(28, 39, 54)
	end)

	-- Corpo principal: Mapa à esquerda (65%) + Painel Lateral à direita (35%)
	local body = Instance.new("Frame")
	body.Name = "Body"
	body.Position = UDim2.fromOffset(14, 62)
	body.Size = UDim2.new(1, -28, 1, -76)
	body.BackgroundTransparency = 1
	body.ZIndex = 32
	body.Parent = modal

	local mapViewport = Instance.new("Frame")
	mapViewport.Name = "MapViewport"
	mapViewport.Position = UDim2.fromScale(0, 0)
	mapViewport.Size = UDim2.new(0.65, -8, 1, 0)
	mapViewport.BackgroundColor3 = Color3.fromRGB(11, 17, 26)
	mapViewport.ClipsDescendants = true
	mapViewport.Active = true
	mapViewport.ZIndex = 33
	mapViewport.Parent = body
	createCorner(mapViewport, 14)
	createStroke(mapViewport, Color3.fromRGB(48, 70, 94), 1.4, 0.12)

	local mapWorldCanvas = Instance.new("Frame")
	mapWorldCanvas.Name = "MapWorldCanvas"
	mapWorldCanvas.AnchorPoint = Vector2.new(0, 0)
	mapWorldCanvas.BackgroundTransparency = 1
	mapWorldCanvas.ZIndex = 34
	mapWorldCanvas.Parent = mapViewport

	-- Camada 0: Fallback suave de polígonos por scanlines enquanto o asset carrega
	local landLayer = Instance.new("Frame")
	landLayer.Name = "LandLayer"
	landLayer.Size = UDim2.fromScale(1, 1)
	landLayer.BackgroundTransparency = 1
	landLayer.Visible = true
	landLayer.ZIndex = 34

	-- Camada 1: Basemap cartográfico 1024x1024 supersampled (Roblox Image Asset)
	local basemapImg = Instance.new("ImageLabel")
	basemapImg.Name = "BasemapImage"
	basemapImg.Size = UDim2.fromScale(1, 1)
	basemapImg.BackgroundTransparency = 1
	basemapImg.ScaleType = Enum.ScaleType.Stretch
	basemapImg.ResampleMode = Enum.ResamplerMode.Default
	basemapImg.Image = if CityMapData.Basemap and typeof(CityMapData.Basemap.assetId) == "string"
		then CityMapData.Basemap.assetId
		else ""
	basemapImg.Visible = basemapImg.Image ~= ""
	basemapImg.ZIndex = 35
	basemapImg.Parent = mapWorldCanvas

	-- Camadas vetoriais de alto zoom (nitidez infinita ao aproximar)
	local tertiaryLayer = Instance.new("Frame")
	tertiaryLayer.Name = "TertiaryLayer"
	tertiaryLayer.Size = UDim2.fromScale(1, 1)
	tertiaryLayer.BackgroundTransparency = 1
	tertiaryLayer.Visible = false
	tertiaryLayer.ZIndex = 36

	local secondaryLayer = Instance.new("Frame")
	secondaryLayer.Name = "SecondaryLayer"
	secondaryLayer.Size = UDim2.fromScale(1, 1)
	secondaryLayer.BackgroundTransparency = 1
	secondaryLayer.Visible = false
	secondaryLayer.ZIndex = 37

	local primaryLayer = Instance.new("Frame")
	primaryLayer.Name = "PrimaryLayer"
	primaryLayer.Size = UDim2.fromScale(1, 1)
	primaryLayer.BackgroundTransparency = 1
	primaryLayer.Visible = false
	primaryLayer.ZIndex = 38

	local highwayLayer = Instance.new("Frame")
	highwayLayer.Name = "HighwayLayer"
	highwayLayer.Size = UDim2.fromScale(1, 1)
	highwayLayer.BackgroundTransparency = 1
	highwayLayer.Visible = false
	highwayLayer.ZIndex = 39

	local borderLayer = Instance.new("Frame")
	borderLayer.Name = "BorderLayer"
	borderLayer.Size = UDim2.fromScale(1, 1)
	borderLayer.BackgroundTransparency = 1
	borderLayer.Visible = false
	borderLayer.ZIndex = 40

	local campusLayer = Instance.new("Frame")
	campusLayer.Name = "CampusLayer"
	campusLayer.Size = UDim2.fromScale(1, 1)
	campusLayer.BackgroundTransparency = 1
	campusLayer.ZIndex = 41

	local campusDetailLayer = Instance.new("Frame")
	campusDetailLayer.Name = "CampusDetailLayer"
	campusDetailLayer.Size = UDim2.fromScale(1, 1)
	campusDetailLayer.BackgroundTransparency = 1
	campusDetailLayer.Visible = false
	campusDetailLayer.ZIndex = 41
	campusDetailLayer.Parent = campusLayer

	local shieldsLayer = Instance.new("Frame")
	shieldsLayer.Name = "ShieldsLayer"
	shieldsLayer.Size = UDim2.fromScale(1, 1)
	shieldsLayer.BackgroundTransparency = 1
	shieldsLayer.ZIndex = 42

	local labelsLayer = Instance.new("Frame")
	labelsLayer.Name = "LabelsLayer"
	labelsLayer.Size = UDim2.fromScale(1, 1)
	labelsLayer.BackgroundTransparency = 1
	labelsLayer.ZIndex = 43

	local pinsLayer = Instance.new("Frame")
	pinsLayer.Name = "PinsLayer"
	pinsLayer.Size = UDim2.fromScale(1, 1)
	pinsLayer.BackgroundTransparency = 1
	pinsLayer.ZIndex = 44

	-- Tooltip flutuante ao passar o mouse sobre pins do mapa
	local hoverTooltip = Instance.new("TextLabel")
	hoverTooltip.Name = "PinTooltip"
	hoverTooltip.AnchorPoint = Vector2.new(0.5, 1)
	hoverTooltip.AutomaticSize = Enum.AutomaticSize.XY
	hoverTooltip.Size = UDim2.fromOffset(0, 20)
	hoverTooltip.BackgroundColor3 = Color3.fromRGB(11, 17, 26)
	hoverTooltip.BackgroundTransparency = 0.08
	hoverTooltip.Font = Enum.Font.GothamBold
	hoverTooltip.TextSize = 11
	hoverTooltip.TextColor3 = Color3.fromRGB(240, 246, 255)
	hoverTooltip.Text = ""
	hoverTooltip.Visible = false
	hoverTooltip.ZIndex = 48
	hoverTooltip.Parent = mapViewport
	createCorner(hoverTooltip, 6)
	createStroke(hoverTooltip, Color3.fromRGB(82, 114, 148), 1, 0.2)
	createPadding(hoverTooltip, 8, 8, 3, 3)

	-- Marcador do destino selecionado (anel duplo)
	local targetMarker = Instance.new("Frame")
	targetMarker.Name = "TargetMarker"
	targetMarker.AnchorPoint = Vector2.new(0.5, 0.5)
	targetMarker.Size = UDim2.fromOffset(16, 16)
	targetMarker.BackgroundColor3 = Color3.fromRGB(248, 72, 82)
	targetMarker.Visible = false
	targetMarker.ZIndex = 45
	targetMarker.Parent = mapWorldCanvas
	createCorner(targetMarker, 99)
	createStroke(targetMarker, Color3.new(1, 1, 1), 2.2, 0)

	local targetCore = Instance.new("Frame")
	targetCore.AnchorPoint = Vector2.new(0.5, 0.5)
	targetCore.Position = UDim2.fromScale(0.5, 0.5)
	targetCore.Size = UDim2.fromOffset(6, 6)
	targetCore.BackgroundColor3 = Color3.new(1, 1, 1)
	targetCore.BorderSizePixel = 0
	targetCore.ZIndex = 46
	targetCore.Parent = targetMarker
	createCorner(targetCore, 99)

	local targetRing = Instance.new("Frame")
	targetRing.AnchorPoint = Vector2.new(0.5, 0.5)
	targetRing.Position = UDim2.fromScale(0.5, 0.5)
	targetRing.Size = UDim2.fromOffset(30, 30)
	targetRing.BackgroundColor3 = Color3.fromRGB(248, 72, 82)
	targetRing.BackgroundTransparency = 0.76
	targetRing.ZIndex = 44
	targetRing.Parent = targetMarker
	createCorner(targetRing, 99)
	createStroke(targetRing, Color3.fromRGB(255, 128, 136), 1.2, 0.35)

	-- Marcador em tempo real do jogador ("VOCÊ")
	local playerMarker = Instance.new("Frame")
	playerMarker.Name = "PlayerMarker"
	playerMarker.AnchorPoint = Vector2.new(0.5, 0.5)
	playerMarker.Size = UDim2.fromOffset(14, 14)
	playerMarker.BackgroundColor3 = Color3.fromRGB(36, 224, 248)
	playerMarker.ZIndex = 46
	playerMarker.Parent = mapWorldCanvas
	createCorner(playerMarker, 99)
	createStroke(playerMarker, Color3.new(1, 1, 1), 2.2, 0)

	local playerHalo = Instance.new("Frame")
	playerHalo.AnchorPoint = Vector2.new(0.5, 0.5)
	playerHalo.Position = UDim2.fromScale(0.5, 0.5)
	playerHalo.Size = UDim2.fromOffset(26, 26)
	playerHalo.BackgroundColor3 = Color3.fromRGB(36, 224, 248)
	playerHalo.BackgroundTransparency = 0.78
	playerHalo.ZIndex = 45
	playerHalo.Parent = playerMarker
	createCorner(playerHalo, 99)

	local playerTag = Instance.new("TextLabel")
	playerTag.AnchorPoint = Vector2.new(0.5, 1)
	playerTag.Position = UDim2.new(0.5, 0, 0, -5)
	playerTag.AutomaticSize = Enum.AutomaticSize.XY
	playerTag.Size = UDim2.fromOffset(0, 17)
	playerTag.BackgroundColor3 = Color3.fromRGB(10, 20, 30)
	playerTag.BackgroundTransparency = 0.08
	playerTag.Font = Enum.Font.GothamBlack
	playerTag.TextSize = 10
	playerTag.TextColor3 = Color3.fromRGB(118, 244, 255)
	playerTag.Text = "VOCÊ"
	playerTag.ZIndex = 47
	playerTag.Parent = playerMarker
	createCorner(playerTag, 5)
	createStroke(playerTag, Color3.fromRGB(36, 224, 248), 1, 0.35)
	createPadding(playerTag, 6, 6, 1, 1)

	-- Rosa dos ventos cartográfica (canto superior esquerdo)
	local compass = Instance.new("Frame")
	compass.Name = "CompassBadge"
	compass.Position = UDim2.fromOffset(12, 12)
	compass.Size = UDim2.fromOffset(38, 38)
	compass.BackgroundColor3 = Color3.fromRGB(14, 22, 33)
	compass.BackgroundTransparency = 0.1
	compass.ZIndex = 46
	compass.Parent = mapViewport
	createCorner(compass, 99)
	createStroke(compass, Color3.fromRGB(58, 84, 112), 1.2, 0.2)

	local compassArrow = Instance.new("TextLabel")
	compassArrow.Position = UDim2.fromOffset(0, 3)
	compassArrow.Size = UDim2.new(1, 0, 0, 15)
	compassArrow.BackgroundTransparency = 1
	compassArrow.Font = Enum.Font.GothamBlack
	compassArrow.TextSize = 11
	compassArrow.TextColor3 = Color3.fromRGB(248, 88, 92)
	compassArrow.Text = "▲"
	compassArrow.ZIndex = 47
	compassArrow.Parent = compass

	local compassN = Instance.new("TextLabel")
	compassN.Position = UDim2.fromOffset(0, 17)
	compassN.Size = UDim2.new(1, 0, 0, 16)
	compassN.BackgroundTransparency = 1
	compassN.Font = Enum.Font.GothamBlack
	compassN.TextSize = 11
	compassN.TextColor3 = Color3.fromRGB(220, 234, 250)
	compassN.Text = "N"
	compassN.ZIndex = 47
	compassN.Parent = compass

	-- Dock vertical uniforme de ferramentas de câmera (canto superior direito)
	local controlsDock = Instance.new("Frame")
	controlsDock.Name = "MapControls"
	controlsDock.AnchorPoint = Vector2.new(1, 0)
	controlsDock.Position = UDim2.new(1, -12, 0, 12)
	controlsDock.AutomaticSize = Enum.AutomaticSize.Y
	controlsDock.Size = UDim2.fromOffset(42, 0)
	controlsDock.BackgroundColor3 = Color3.fromRGB(13, 20, 30)
	controlsDock.BackgroundTransparency = 0.1
	controlsDock.ZIndex = 46
	controlsDock.Parent = mapViewport
	createCorner(controlsDock, 11)
	createStroke(controlsDock, Color3.fromRGB(54, 78, 104), 1.2, 0.2)
	createPadding(controlsDock, 4, 4, 4, 5)

	local ctrlLayout = Instance.new("UIListLayout")
	ctrlLayout.Padding = UDim.new(0, 4)
	ctrlLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	ctrlLayout.SortOrder = Enum.SortOrder.LayoutOrder
	ctrlLayout.Parent = controlsDock

	local function makeDockBtn(name: string, symbol: string, order: number, textSize: number): TextButton
		local b = Instance.new("TextButton")
		b.Name = name
		b.LayoutOrder = order
		b.Size = UDim2.fromOffset(34, 30)
		b.BackgroundColor3 = Color3.fromRGB(22, 33, 47)
		b.Font = Enum.Font.GothamBlack
		b.TextSize = textSize
		b.TextColor3 = Color3.fromRGB(232, 242, 255)
		b.Text = symbol
		b.ZIndex = 47
		b.Parent = controlsDock
		createCorner(b, 8)
		b.MouseEnter:Connect(function()
			b.BackgroundColor3 = Color3.fromRGB(36, 54, 76)
		end)
		b.MouseLeave:Connect(function()
			b.BackgroundColor3 = Color3.fromRGB(22, 33, 47)
		end)
		return b
	end

	local zoomInBtn = makeDockBtn("ZoomIn", "+", 1, 17)
	local zoomReadout = Instance.new("TextLabel")
	zoomReadout.LayoutOrder = 2
	zoomReadout.Size = UDim2.fromOffset(34, 16)
	zoomReadout.BackgroundTransparency = 1
	zoomReadout.Font = Enum.Font.GothamBold
	zoomReadout.TextSize = 9
	zoomReadout.TextColor3 = Color3.fromRGB(138, 164, 192)
	zoomReadout.Text = "1.0×"
	zoomReadout.ZIndex = 47
	zoomReadout.Parent = controlsDock

	local zoomOutBtn = makeDockBtn("ZoomOut", "−", 3, 17)

	local dockDiv = Instance.new("Frame")
	dockDiv.LayoutOrder = 4
	dockDiv.Size = UDim2.fromOffset(24, 1)
	dockDiv.BackgroundColor3 = Color3.fromRGB(48, 68, 90)
	dockDiv.BorderSizePixel = 0
	dockDiv.ZIndex = 47
	dockDiv.Parent = controlsDock

	local centerPlayerBtn = makeDockBtn("CenterPlayer", "◎", 5, 14)
	centerPlayerBtn.TextColor3 = Color3.fromRGB(92, 236, 255)
	local overviewBtn = makeDockBtn("Overview", "3C", 6, 10)

	-- Barra inferior do mapa: Legenda + Escala cartográfica
	local bottomBar = Instance.new("Frame")
	bottomBar.AnchorPoint = Vector2.new(0, 1)
	bottomBar.Position = UDim2.new(0, 12, 1, -10)
	bottomBar.Size = UDim2.new(1, -24, 0, 28)
	bottomBar.BackgroundTransparency = 1
	bottomBar.ZIndex = 46
	bottomBar.Parent = mapViewport

	local legendPill = Instance.new("Frame")
	legendPill.AnchorPoint = Vector2.new(0, 0.5)
	legendPill.Position = UDim2.fromScale(0, 0.5)
	legendPill.AutomaticSize = Enum.AutomaticSize.X
	legendPill.Size = UDim2.fromOffset(0, 26)
	legendPill.BackgroundColor3 = Color3.fromRGB(12, 19, 29)
	legendPill.BackgroundTransparency = 0.1
	legendPill.ZIndex = 46
	legendPill.Parent = bottomBar
	createCorner(legendPill, 8)
	createStroke(legendPill, Color3.fromRGB(44, 64, 86), 1, 0.3)
	createPadding(legendPill, 9, 10, 0, 0)

	local legLayout = Instance.new("UIListLayout")
	legLayout.FillDirection = Enum.FillDirection.Horizontal
	legLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	legLayout.Padding = UDim.new(0, 10)
	legLayout.Parent = legendPill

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
		il.Padding = UDim.new(0, 5)
		il.Parent = item

		local dot = Instance.new("Frame")
		dot.Size = UDim2.fromOffset(8, 8)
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
		lbl.TextColor3 = Color3.fromRGB(218, 230, 244)
		lbl.Text = cInfo.shortName
		lbl.ZIndex = 47
		lbl.Parent = item
	end

	-- Dica discreta no topo-esquerda ao lado da bússola
	local hintPill = Instance.new("TextLabel")
	hintPill.Position = UDim2.fromOffset(58, 17)
	hintPill.AutomaticSize = Enum.AutomaticSize.X
	hintPill.Size = UDim2.fromOffset(0, 26)
	hintPill.BackgroundColor3 = Color3.fromRGB(12, 19, 29)
	hintPill.BackgroundTransparency = 0.16
	hintPill.Font = Enum.Font.GothamMedium
	hintPill.TextSize = 10
	hintPill.TextColor3 = Color3.fromRGB(164, 186, 210)
	hintPill.Text = "Clique: escolher  •  Duplo clique: ir ou marcar no GPS  •  Scroll: zoom"
	hintPill.ZIndex = 46
	hintPill.Parent = mapViewport
	createCorner(hintPill, 8)
	createStroke(hintPill, Color3.fromRGB(42, 62, 84), 1, 0.4)
	createPadding(hintPill, 10, 10, 0, 0)

	-- Escala cartográfica com hastes laterais
	local scaleBox = Instance.new("Frame")
	scaleBox.AnchorPoint = Vector2.new(1, 0.5)
	scaleBox.Position = UDim2.new(1, 0, 0.5, 0)
	scaleBox.Size = UDim2.fromOffset(96, 26)
	scaleBox.BackgroundColor3 = Color3.fromRGB(12, 19, 29)
	scaleBox.BackgroundTransparency = 0.1
	scaleBox.ZIndex = 46
	scaleBox.Parent = bottomBar
	createCorner(scaleBox, 8)
	createStroke(scaleBox, Color3.fromRGB(44, 64, 86), 1, 0.3)

	local scaleBar = Instance.new("Frame")
	scaleBar.AnchorPoint = Vector2.new(0.5, 1)
	scaleBar.Position = UDim2.new(0.5, 0, 1, -5)
	scaleBar.Size = UDim2.fromOffset(64, 2)
	scaleBar.BackgroundColor3 = Color3.fromRGB(224, 236, 250)
	scaleBar.BorderSizePixel = 0
	scaleBar.ZIndex = 47
	scaleBar.Parent = scaleBox

	local tickL = Instance.new("Frame")
	tickL.AnchorPoint = Vector2.new(0, 1)
	tickL.Position = UDim2.fromScale(0, 1)
	tickL.Size = UDim2.fromOffset(2, 5)
	tickL.BackgroundColor3 = Color3.fromRGB(224, 236, 250)
	tickL.BorderSizePixel = 0
	tickL.ZIndex = 47
	tickL.Parent = scaleBar

	local tickR = Instance.new("Frame")
	tickR.AnchorPoint = Vector2.new(1, 1)
	tickR.Position = UDim2.fromScale(1, 1)
	tickR.Size = UDim2.fromOffset(2, 5)
	tickR.BackgroundColor3 = Color3.fromRGB(224, 236, 250)
	tickR.BorderSizePixel = 0
	tickR.ZIndex = 47
	tickR.Parent = scaleBar

	local scaleLbl = Instance.new("TextLabel")
	scaleLbl.Size = UDim2.new(1, 0, 0, 15)
	scaleLbl.Position = UDim2.fromOffset(0, 2)
	scaleLbl.BackgroundTransparency = 1
	scaleLbl.Font = Enum.Font.GothamBold
	scaleLbl.TextSize = 10
	scaleLbl.TextColor3 = Color3.fromRGB(224, 236, 250)
	scaleLbl.Text = "5 km"
	scaleLbl.ZIndex = 47
	scaleLbl.Parent = scaleBox

	-- Painel Lateral Direito (Busca + Lista categorizada + Card de Destino)
	local sidePanel = Instance.new("Frame")
	sidePanel.Name = "SidePanel"
	sidePanel.Position = UDim2.new(0.65, 4, 0, 0)
	sidePanel.Size = UDim2.new(0.35, -4, 1, 0)
	sidePanel.BackgroundColor3 = Color3.fromRGB(16, 24, 35)
	sidePanel.ZIndex = 33
	sidePanel.Parent = body
	createCorner(sidePanel, 14)
	createStroke(sidePanel, Color3.fromRGB(46, 66, 90), 1.3, 0.18)

	local searchWrap = Instance.new("Frame")
	searchWrap.Name = "SearchContainer"
	searchWrap.Position = UDim2.fromOffset(12, 12)
	searchWrap.Size = UDim2.new(1, -24, 0, 38)
	searchWrap.BackgroundColor3 = Color3.fromRGB(10, 16, 24)
	searchWrap.ZIndex = 34
	searchWrap.Parent = sidePanel
	createCorner(searchWrap, 10)
	local searchStroke = createStroke(searchWrap, Color3.fromRGB(50, 72, 96), 1.2, 0.22)
	addSearchMagnifier(searchWrap, Color3.fromRGB(122, 154, 188), 35)

	local searchBox = Instance.new("TextBox")
	searchBox.Name = "CitySearchBox"
	searchBox.Position = UDim2.fromOffset(34, 0)
	searchBox.Size = UDim2.new(1, -66, 1, 0)
	searchBox.BackgroundTransparency = 1
	searchBox.Font = Enum.Font.GothamMedium
	searchBox.TextSize = 12
	searchBox.TextXAlignment = Enum.TextXAlignment.Left
	searchBox.TextColor3 = Color3.fromRGB(238, 245, 255)
	searchBox.PlaceholderText = "Buscar rua, avenida, BR ou setor..."
	searchBox.PlaceholderColor3 = Color3.fromRGB(112, 134, 160)
	searchBox.ClearTextOnFocus = false
	searchBox.Text = ""
	searchBox.ZIndex = 35
	searchBox.Parent = searchWrap

	local clearSearchBtn = Instance.new("TextButton")
	clearSearchBtn.AnchorPoint = Vector2.new(1, 0.5)
	clearSearchBtn.Position = UDim2.new(1, -8, 0.5, 0)
	clearSearchBtn.Size = UDim2.fromOffset(22, 22)
	clearSearchBtn.BackgroundColor3 = Color3.fromRGB(30, 42, 58)
	clearSearchBtn.Text = ""
	clearSearchBtn.Visible = false
	clearSearchBtn.ZIndex = 35
	clearSearchBtn.Parent = searchWrap
	createCorner(clearSearchBtn, 99)
	addCrossIcon(clearSearchBtn, 9, 1.8, Color3.fromRGB(196, 214, 234), 36)

	searchBox.Focused:Connect(function()
		searchStroke.Color = Config.Colors.IFSulGreen
		searchStroke.Transparency = 0
	end)
	searchBox.FocusLost:Connect(function()
		searchStroke.Color = Color3.fromRGB(50, 72, 96)
		searchStroke.Transparency = 0.22
	end)
	clearSearchBtn.MouseButton1Click:Connect(function()
		searchBox.Text = ""
	end)

	-- Cabeçalho da lista de locais
	local listHeader = Instance.new("Frame")
	listHeader.Position = UDim2.fromOffset(14, 56)
	listHeader.Size = UDim2.new(1, -28, 0, 18)
	listHeader.BackgroundTransparency = 1
	listHeader.ZIndex = 34
	listHeader.Parent = sidePanel

	local listCountLbl = Instance.new("TextLabel")
	listCountLbl.Size = UDim2.new(1, -48, 1, 0)
	listCountLbl.BackgroundTransparency = 1
	listCountLbl.Font = Enum.Font.GothamBold
	listCountLbl.TextSize = 10
	listCountLbl.TextXAlignment = Enum.TextXAlignment.Left
	listCountLbl.TextColor3 = Color3.fromRGB(130, 154, 182)
	listCountLbl.Text = "DESTAQUES DA REGIÃO"
	listCountLbl.ZIndex = 34
	listHeader.Parent = sidePanel
	listCountLbl.Parent = listHeader

	local countPill = Instance.new("TextLabel")
	countPill.AnchorPoint = Vector2.new(1, 0.5)
	countPill.Position = UDim2.new(1, 0, 0.5, 0)
	countPill.AutomaticSize = Enum.AutomaticSize.X
	countPill.Size = UDim2.fromOffset(0, 16)
	countPill.BackgroundColor3 = Color3.fromRGB(24, 36, 52)
	countPill.Font = Enum.Font.GothamBold
	countPill.TextSize = 10
	countPill.TextColor3 = Color3.fromRGB(184, 208, 236)
	countPill.Text = "28"
	countPill.ZIndex = 34
	countPill.Parent = listHeader
	createCorner(countPill, 99)
	createPadding(countPill, 7, 7, 0, 0)

	local resultsList = Instance.new("ScrollingFrame")
	resultsList.Name = "ResultsList"
	resultsList.Position = UDim2.fromOffset(12, 78)
	resultsList.Size = UDim2.new(1, -24, 1, -216)
	resultsList.BackgroundTransparency = 1
	resultsList.ClipsDescendants = true
	resultsList.ScrollBarThickness = 4
	resultsList.ScrollBarImageColor3 = Color3.fromRGB(78, 108, 140)
	resultsList.AutomaticCanvasSize = Enum.AutomaticSize.Y
	resultsList.CanvasSize = UDim2.fromOffset(0, 0)
	resultsList.ZIndex = 34
	resultsList.Parent = sidePanel
	createPadding(resultsList, 0, 6, 1, 6)

	local resultsLayout = Instance.new("UIListLayout")
	resultsLayout.Padding = UDim.new(0, 6)
	resultsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	resultsLayout.Parent = resultsList

	-- Card inferior de destino selecionado + CTA de teleporte
	local targetCard = Instance.new("Frame")
	targetCard.Name = "SelectedTargetCard"
	targetCard.AnchorPoint = Vector2.new(0, 1)
	targetCard.Position = UDim2.new(0, 12, 1, -12)
	targetCard.Size = UDim2.new(1, -24, 0, 118)
	targetCard.BackgroundColor3 = Color3.fromRGB(22, 33, 47)
	targetCard.ZIndex = 34
	targetCard.Parent = sidePanel
	createCorner(targetCard, 12)
	local targetCardStroke = createStroke(targetCard, Config.Colors.IFSulGreen, 1.4, 0.2)

	local tcGrad = Instance.new("UIGradient")
	tcGrad.Rotation = 90
	tcGrad.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(28, 42, 60)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(18, 27, 39)),
	})
	tcGrad.Parent = targetCard

	local selCityPill = Instance.new("TextLabel")
	selCityPill.Position = UDim2.fromOffset(12, 10)
	selCityPill.AutomaticSize = Enum.AutomaticSize.X
	selCityPill.Size = UDim2.fromOffset(0, 18)
	selCityPill.BackgroundColor3 = Color3.fromRGB(14, 22, 32)
	selCityPill.BackgroundTransparency = 0.2
	selCityPill.Font = Enum.Font.GothamBlack
	selCityPill.TextSize = 9
	selCityPill.TextColor3 = Config.Colors.IFSulGreen
	selCityPill.Text = "● SAPUCAIA DO SUL"
	selCityPill.ZIndex = 35
	selCityPill.Parent = targetCard
	createCorner(selCityPill, 99)
	createPadding(selCityPill, 8, 8, 0, 0)

	local selDistLbl = Instance.new("TextLabel")
	selDistLbl.AnchorPoint = Vector2.new(1, 0)
	selDistLbl.Position = UDim2.new(1, -12, 0, 11)
	selDistLbl.Size = UDim2.fromOffset(92, 16)
	selDistLbl.BackgroundTransparency = 1
	selDistLbl.Font = Enum.Font.GothamBold
	selDistLbl.TextSize = 10
	selDistLbl.TextXAlignment = Enum.TextXAlignment.Right
	selDistLbl.TextColor3 = Color3.fromRGB(168, 194, 222)
	selDistLbl.Text = ""
	selDistLbl.ZIndex = 35
	selDistLbl.Parent = targetCard

	local selTitleLbl = Instance.new("TextLabel")
	selTitleLbl.Position = UDim2.fromOffset(12, 31)
	selTitleLbl.Size = UDim2.new(1, -24, 0, 20)
	selTitleLbl.BackgroundTransparency = 1
	selTitleLbl.Font = Enum.Font.GothamBlack
	selTitleLbl.TextSize = 14
	selTitleLbl.TextTruncate = Enum.TextTruncate.AtEnd
	selTitleLbl.TextXAlignment = Enum.TextXAlignment.Left
	selTitleLbl.TextColor3 = Color3.fromRGB(244, 248, 255)
	selTitleLbl.Text = "IFSul"
	selTitleLbl.ZIndex = 35
	selTitleLbl.Parent = targetCard

	local selMetaLbl = Instance.new("TextLabel")
	selMetaLbl.Position = UDim2.fromOffset(12, 51)
	selMetaLbl.Size = UDim2.new(1, -24, 0, 16)
	selMetaLbl.BackgroundTransparency = 1
	selMetaLbl.Font = Enum.Font.GothamMedium
	selMetaLbl.TextSize = 11
	selMetaLbl.TextTruncate = Enum.TextTruncate.AtEnd
	selMetaLbl.TextXAlignment = Enum.TextXAlignment.Left
	selMetaLbl.TextColor3 = Color3.fromRGB(142, 166, 192)
	selMetaLbl.Text = "Câmpus Sapucaia do Sul"
	selMetaLbl.ZIndex = 35
	selMetaLbl.Parent = targetCard

	local teleportBtn = Instance.new("TextButton")
	teleportBtn.Name = "TeleportButton"
	teleportBtn.AnchorPoint = Vector2.new(0, 1)
	teleportBtn.Position = UDim2.new(0, 12, 1, -10)
	teleportBtn.Size = UDim2.new(1, -24, 0, 38)
	teleportBtn.BackgroundColor3 = Color3.fromRGB(44, 174, 74)
	teleportBtn.Font = Enum.Font.GothamBlack
	teleportBtn.TextSize = 13
	teleportBtn.TextColor3 = Color3.new(1, 1, 1)
	teleportBtn.Text = "Marcar no GPS"
	teleportBtn.ZIndex = 35
	teleportBtn.Parent = targetCard

	-- Telas baixas (celular): some o que é decorativo e o mapa e a lista ganham o espaço
	local function fitLayout()
		local size = backdrop.AbsoluteSize
		local compact = size.Y < 480 or size.X < 800
		titleBadge.Visible = not compact
		titleLbl.Visible = not compact
		subtitleHeaderLbl.Visible = not compact
		compass.Visible = not compact
		legendPill.Visible = not compact
		listHeader.Visible = not compact
		selMetaLbl.Visible = not compact
		hintPill.Visible = not compact and not UserInputService.TouchEnabled and size.X >= 1000
		keyHintLbl.Visible = not compact and UserInputService.KeyboardEnabled and not UserInputService.TouchEnabled and size.X >= 900

		modal.Size = if compact then UDim2.fromScale(0.97, 0.97) else UDim2.fromScale(0.92, 0.89)
		header.Position = UDim2.fromOffset(14, if compact then 2 else 10)
		filterTrack.Position = UDim2.fromOffset(if compact then 0 else 236, 6)
		body.Position = UDim2.fromOffset(14, if compact then 48 else 62)
		body.Size = UDim2.new(1, -28, 1, if compact then -56 else -76)
		controlsDock.Position = UDim2.new(1, if compact then -6 else -12, 0, if compact then 6 else 12)

		searchWrap.Position = UDim2.fromOffset(if compact then 8 else 12, if compact then 8 else 12)
		searchWrap.Size = UDim2.new(1, if compact then -16 else -24, 0, if compact then 30 else 38)
		searchBox.PlaceholderText = if compact then "Buscar..." else "Buscar rua, avenida, BR ou setor..."
		targetCard.Position = UDim2.new(0, if compact then 8 else 12, 1, if compact then -8 else -12)
		targetCard.Size = UDim2.new(1, if compact then -16 else -24, 0, if compact then 92 else 118)
		teleportBtn.Position = UDim2.new(0, 12, 1, if compact then -8 else -10)
		teleportBtn.Size = UDim2.new(1, -24, 0, if compact then 32 else 38)
		selTitleLbl.Position = UDim2.fromOffset(12, if compact then 28 else 31)
		resultsList.Position = UDim2.fromOffset(if compact then 8 else 12, if compact then 44 else 78)
		resultsList.Size = UDim2.new(1, if compact then -16 else -24, 1, if compact then -150 else -216)
	end
	backdrop:GetPropertyChangedSignal("AbsoluteSize"):Connect(fitLayout)
	fitLayout()
	createCorner(teleportBtn, 9)
	createStroke(teleportBtn, Color3.fromRGB(112, 238, 138), 1, 0.45)

	-- Estado de câmera, declutter e seleção
	local activeCityFilter = "all"
	local zoom = 1.0
	local centerU, centerV = worldToNorm((world.minXM + world.maxXM) * 0.5, (world.minZM + world.maxZM) * 0.5)
	local isTeleporting = false
	local selectedTarget: SelectedTarget = {
		title = "IFSul",
		subtitle = "Câmpus Sapucaia do Sul",
		city = "sapucaia",
		x = CityMapData.Campus.spawnM.x,
		z = CityMapData.Campus.spawnM.z,
		stationId = SafeZones.HOME,
	}

	local function isUnlocked(stationId: string): boolean
		local list = player:GetAttribute("Stations")
		return typeof(list) == "string" and table.find(string.split(list, ","), stationId) ~= nil
	end

	-- Viajar exige estar em uma zona segura e já ter visitado o destino
	local function canTravel(target: SelectedTarget): boolean
		local here = player:GetAttribute("SafeZone")
		return target.stationId ~= nil and here ~= nil and here ~= target.stationId and isUnlocked(target.stationId)
	end

	local cityLabelAnchors: { WorldAnchorGui } = {}
	local shieldAnchors: { WorldAnchorGui } = {}
	local pinRecords: { PinRecord } = {}
	local campusBadgeBtn: TextButton? = nil
	local campusCu, campusCv = worldToNorm(CityMapData.Campus.centerM.x, CityMapData.Campus.centerM.z)

	local function getBaseSide(): number
		local vpSize = mapViewport.AbsoluteSize
		local minSide = math.min(vpSize.X, vpSize.Y)
		if minSide < 10 then
			return 420
		end
		return math.max(300, minSide * 0.94)
	end

	local function getPlayerMeters(): (number?, number?)
		local char = player.Character
		local hrp = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
		if hrp then
			return hrp.Position.X * Config.METERS_PER_STUD, hrp.Position.Z * Config.METERS_PER_STUD
		end
		return nil, nil
	end

	-- Oculta automaticamente escudos e pins que colidiriam com rótulos principais no zoom atual
	local function updateOverlayDeclutter(left: number, top: number, side: number)
		type Box2D = { x0: number, y0: number, x1: number, y1: number }
		local occupied: { Box2D } = {}

		local function overlaps(b: Box2D): boolean
			for _, o in ipairs(occupied) do
				if b.x0 < o.x1 and b.x1 > o.x0 and b.y0 < o.y1 and b.y1 > o.y0 then
					return true
				end
			end
			return false
		end

		local function pushPxBox(sx: number, sy: number, hw: number, hh: number)
			table.insert(occupied, { x0 = sx - hw, y0 = sy - hh, x1 = sx + hw, y1 = sy + hh })
		end

		-- 1. Reserva espaço do jogador ("VOCÊ") e do destino selecionado
		local px, pz = getPlayerMeters()
		if px and pz then
			local pu, pv = worldToNorm(px, pz)
			pushPxBox(left + pu * side, top + pv * side - 6, 24, 22)
		end
		if targetMarker.Visible then
			local tu, tv = worldToNorm(selectedTarget.x, selectedTarget.z)
			pushPxBox(left + tu * side, top + tv * side, 16, 16)
		end

		-- 2. Selo do Câmpus IFSul: posicionado abaixo do ponto central em baixo zoom (não colide com "VOCÊ" acima)
		if campusBadgeBtn then
			if zoom >= CAMPUS_DETAIL_ZOOM then
				local bu, bv = worldToNorm(-25, -165)
				campusBadgeBtn.AnchorPoint = Vector2.new(0.5, 0.5)
				campusBadgeBtn.Position = UDim2.fromScale(bu, bv)
				campusBadgeBtn.Text = "★ IFSul Câmpus"
				pushPxBox(left + bu * side, top + bv * side, 56, 15)
			else
				campusBadgeBtn.AnchorPoint = Vector2.new(0.5, 0)
				campusBadgeBtn.Position = UDim2.new(campusCu, 0, campusCv, 10)
				campusBadgeBtn.Text = if zoom >= 2.2 then "★ IFSul Câmpus" else "★ IFSul"
				pushPxBox(left + campusCu * side, top + campusCv * side + 20, 42, 13)
			end
		end

		-- 3. Títulos das 3 cidades
		local showCityTitles = zoom < 9.5
		for _, anc in ipairs(cityLabelAnchors) do
			anc.gui.Visible = false
			if showCityTitles then
				-- Desvia do jogador, do câmpus e dos outros nomes; sem espaço livre, o nome some
				for _, dy in { 0, 24, -24, 44, -44, 64 } do
					local sx, sy = left + anc.u * side, top + anc.v * side + dy
					local box: Box2D = { x0 = sx - anc.halfW, y0 = sy - anc.halfH, x1 = sx + anc.halfW, y1 = sy + anc.halfH }
					if not overlaps(box) then
						anc.gui.Position = UDim2.new(anc.u, 0, anc.v, dy)
						anc.gui.Visible = true
						table.insert(occupied, box)
						break
					end
				end
			end
		end

		-- 4. Escudos rodoviários (BR-116, RS-240, ERS-118)
		for _, sh in ipairs(shieldAnchors) do
			local sx = left + sh.u * side
			local sy = top + sh.v * side
			local box: Box2D = { x0 = sx - sh.halfW, y0 = sy - sh.halfH, x1 = sx + sh.halfW, y1 = sy + sh.halfH }
			if overlaps(box) then
				sh.gui.Visible = false
			else
				sh.gui.Visible = true
				table.insert(occupied, box)
			end
		end

		-- 5. Pins clicáveis ordenados por prioridade
		for _, rec in ipairs(pinRecords) do
			if rec.isCampusSub and zoom < CAMPUS_DETAIL_ZOOM then
				rec.button.Visible = false
			else
				local sx = left + rec.u * side
				local sy = top + rec.v * side
				local pad = if zoom >= 4.0 then 10 else 13
				local box: Box2D = { x0 = sx - pad, y0 = sy - pad, x1 = sx + pad, y1 = sy + pad }
				if overlaps(box) then
					rec.button.Visible = false
				else
					rec.button.Visible = true
					table.insert(occupied, box)
				end
			end
		end
	end

	local function updateCanvasTransform()
		local vpSize = mapViewport.AbsoluteSize
		local vw, vh = vpSize.X, vpSize.Y
		if vw < 10 or vh < 10 then
			return
		end

		centerU = math.clamp(centerU, 0.06, 0.94)
		centerV = math.clamp(centerV, 0.04, 0.96)

		local baseSide = getBaseSide()
		local side = baseSide * zoom
		local left = vw * 0.5 - centerU * side
		local top = vh * 0.5 - centerV * side

		mapWorldCanvas.Size = UDim2.fromOffset(math.round(side), math.round(side))
		mapWorldCanvas.Position = UDim2.fromOffset(math.round(left), math.round(top))
		zoomReadout.Text = string.format("%.1f×", zoom)
		hoverTooltip.Visible = false

		local showVec = (not basemapReady) or (zoom >= VECTOR_ROAD_ZOOM)
		landLayer.Visible = not basemapReady
		secondaryLayer.Visible = showVec
		primaryLayer.Visible = showVec
		highwayLayer.Visible = showVec
		borderLayer.Visible = showVec
		tertiaryLayer.Visible = (not basemapReady and zoom >= 1.6) or (zoom >= VECTOR_TERTIARY_ZOOM)
		campusDetailLayer.Visible = zoom >= CAMPUS_DETAIL_ZOOM

		updateOverlayDeclutter(left, top, side)

		-- Atualiza escala cartográfica
		local metersPerPx = world.spanM / side
		local niceSteps = { 50, 100, 200, 500, 1000, 2000, 5000, 10000 }
		local chosenM = 5000
		local chosenPx = 68
		for _, m in ipairs(niceSteps) do
			local px = m / metersPerPx
			if px >= 44 and px <= 112 then
				chosenM = m
				chosenPx = math.round(px)
				break
			elseif px < 44 then
				chosenM = m
				chosenPx = math.max(32, math.round(px))
			end
		end
		scaleBox.Size = UDim2.fromOffset(math.max(68, chosenPx + 22), 26)
		scaleBar.Size = UDim2.fromOffset(chosenPx, 2)
		scaleLbl.Text = if chosenM >= 1000 then (tostring(chosenM / 1000) .. " km") else (tostring(chosenM) .. " m")
	end

	local function onBasemapAssetReady()
		if basemapReady then
			return
		end
		if basemapImg.IsLoaded then
			basemapReady = true
			basemapImg.Visible = true
			landLayer.Visible = false
			updateCanvasTransform()
		end
	end

	basemapImg:GetPropertyChangedSignal("IsLoaded"):Connect(onBasemapAssetReady)
	if basemapImg.Image ~= "" then
		task.spawn(function()
			pcall(function()
				ContentProvider:PreloadAsync({ basemapImg })
			end)
			onBasemapAssetReady()
		end)
	end

	local function focusBoxMeters(minX: number, minZ: number, maxX: number, maxZ: number, maxZoomCap: number?)
		local vpSize = mapViewport.AbsoluteSize
		local vw = math.max(200, vpSize.X)
		local vh = math.max(140, vpSize.Y)
		local baseSide = getBaseSide()

		local uSpan = math.max(0.02, (maxX - minX) / world.spanM)
		local vSpan = math.max(0.02, (maxZ - minZ) / world.spanM)

		local safeW = math.max(180, vw - 64)
		local safeH = math.max(110, vh - 96)
		local fitZ = math.min(safeW / (baseSide * uSpan), safeH / (baseSide * vSpan))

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

	local rebuildResultsList: () -> ()

	local function refreshSelectedCard()
		local cBorder = getCityBorderColor(selectedTarget.city)
		selCityPill.Text = "● " .. utf8UpperPt(getCityName(selectedTarget.city))
		selCityPill.TextColor3 = cBorder
		targetCardStroke.Color = cBorder
		selTitleLbl.Text = selectedTarget.title
		selMetaLbl.Text = selectedTarget.subtitle
		if selectedTarget.stationId then
			selMetaLbl.Text = if not isUnlocked(selectedTarget.stationId)
				then "Bloqueada: corra até lá uma vez"
				elseif player:GetAttribute("SafeZone") == selectedTarget.stationId then "Você está aqui"
				elseif player:GetAttribute("SafeZone") == nil then "Para viajar, entre em uma estação"
				else selectedTarget.subtitle
		end
		teleportBtn.Text = if canTravel(selectedTarget) then "Viajar para cá  →" else "Marcar no GPS"

		local px, pz = getPlayerMeters()
		if px and pz then
			local d = math.sqrt((selectedTarget.x - px) ^ 2 + (selectedTarget.z - pz) ^ 2)
			selDistLbl.Text = formatDistance(d) .. " daqui"
		else
			selDistLbl.Text = ""
		end

		local u, v = worldToNorm(selectedTarget.x, selectedTarget.z)
		targetMarker.Position = UDim2.fromScale(u, v)
		targetMarker.Visible = true
	end

	-- Índice pesquisável enriquecido com tags visuais
	local searchEntries: { SearchEntry } = {}
	for _, station in ipairs(SafeZones.List) do
		table.insert(searchEntries, {
			id = "station_" .. station.id,
			kind = "station",
			tag = "S",
			city = station.city,
			title = station.name,
			subtitle = station.place,
			x = station.x,
			z = station.z,
			targetKey = if station.campus then "spawn" else nil,
			stationId = station.id,
			search = normalizeQuery("estacao parada zona segura " .. station.name .. " " .. station.place .. " " .. getCityName(station.city)),
			featured = true,
			color = Color3.fromRGB(86, 214, 110),
		})
	end
	for _, lm in ipairs(CityMapData.Landmarks) do
		if lm.id == "campus_portaria" then
			continue -- já aparece como a estação IFSul
		end
		local tKey: string? = nil
		local isCampus = false
		if lm.id == "campus_auditorio" then
			tKey = "poi:poi_setor100_auditorio"
			isCampus = true
		elseif lm.id == "campus_biblioteca" then
			tKey = "poi:poi_biblioteca_sul"
			isCampus = true
		elseif lm.id == "campus_esportes" then
			tKey = "poi:poi_esportes"
			isCampus = true
		end
		local kind, tag, overrideCol = classifyEntryTag(lm.title, lm.subtitle, isCampus)
		table.insert(searchEntries, {
			id = lm.id,
			kind = kind,
			tag = tag,
			city = lm.city,
			title = lm.title,
			subtitle = lm.subtitle,
			x = lm.x,
			z = lm.z,
			targetKey = tKey,
			search = lm.search,
			featured = true,
			color = overrideCol or getCityBorderColor(lm.city),
		})
	end
	for idx, st in ipairs(CityMapData.Streets) do
		local sub = getCityName(st.city) .. " • " .. st.kind
		local kind, tag, overrideCol = classifyEntryTag(st.name, sub, false)
		table.insert(searchEntries, {
			id = "st_" .. tostring(idx),
			kind = kind,
			tag = tag,
			city = st.city,
			title = st.name,
			subtitle = sub,
			x = st.x,
			z = st.z,
			targetKey = nil,
			search = st.search,
			featured = false,
			color = overrideCol or getCityBorderColor(st.city),
		})
	end

	local rowVisualUpdaters: { () -> () } = {}

	local function setSelectedTarget(target: SelectedTarget)
		selectedTarget = target
		refreshSelectedCard()
		for _, fn in ipairs(rowVisualUpdaters) do
			fn()
		end
		local vpSize = mapViewport.AbsoluteSize
		if vpSize.X > 10 and vpSize.Y > 10 then
			local side = getBaseSide() * zoom
			updateOverlayDeclutter(vpSize.X * 0.5 - centerU * side, vpSize.Y * 0.5 - centerV * side, side)
		end
	end

	local function executeTeleport(target: SelectedTarget)
		if isTeleporting then
			return
		end
		if not canTravel(target) then
			Gps.Set({
				title = target.title,
				position = Vector3.new(target.x, 0, target.z) * Config.STUDS_PER_METER,
			})
			backdrop.Visible = false
			return
		end
		isTeleporting = true
		teleportBtn.BackgroundColor3 = Color3.fromRGB(48, 66, 86)
		teleportBtn.Text = "Carregando região..."

		local ok, res = pcall(function()
			return travelRF:InvokeServer(target.stationId)
		end)

		isTeleporting = false
		teleportBtn.BackgroundColor3 = Color3.fromRGB(44, 174, 74)

		if ok and typeof(res) == "table" and res.ok == true then
			backdrop.Visible = false
		else
			local errMsg = if ok and typeof(res) == "table" and typeof(res.message) == "string"
				then res.message
				else "Não foi possível viajar agora."
			selMetaLbl.Text = errMsg
			teleportBtn.Text = "Tentar novamente"
		end
	end

	teleportBtn.MouseButton1Click:Connect(function()
		executeTeleport(selectedTarget)
	end)

	rebuildResultsList = function()
		table.clear(rowVisualUpdaters)
		for _, child in ipairs(resultsList:GetChildren()) do
			if child:IsA("Frame") then
				child:Destroy()
			end
		end

		local rawText = searchBox.Text
		clearSearchBtn.Visible = rawText ~= ""
		local q = normalizeQuery(rawText)
		local maxShown = 65
		local shown = 0
		local totalMatched = 0
		local px, pz = getPlayerMeters()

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
						row.Size = UDim2.new(1, 0, 0, 48)
						row.BackgroundColor3 = Color3.fromRGB(22, 32, 46)
						row.ZIndex = 35
						row.Parent = resultsList
						createCorner(row, 10)
						local rowStroke = createStroke(row, Color3.fromRGB(40, 58, 80), 1, 0.35)

						local iconBox = Instance.new("Frame")
						iconBox.AnchorPoint = Vector2.new(0, 0.5)
						iconBox.Position = UDim2.new(0, 8, 0.5, 0)
						iconBox.Size = UDim2.fromOffset(30, 30)
						iconBox.BackgroundColor3 = entry.color
						iconBox.BackgroundTransparency = 0.82
						iconBox.ZIndex = 36
						iconBox.Parent = row
						createCorner(iconBox, 8)
						createStroke(iconBox, entry.color, 1, 0.45)

						local iconTxt = Instance.new("TextLabel")
						iconTxt.Size = UDim2.fromScale(1, 1)
						iconTxt.BackgroundTransparency = 1
						iconTxt.Font = Enum.Font.GothamBlack
						iconTxt.TextSize = 10
						iconTxt.TextColor3 = entry.color
						iconTxt.Text = entry.tag
						iconTxt.ZIndex = 37
						iconTxt.Parent = iconBox

						local pickBtn = Instance.new("TextButton")
						pickBtn.Position = UDim2.fromOffset(45, 3)
						pickBtn.Size = UDim2.new(1, -98, 1, -6)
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
						tLbl.TextColor3 = Color3.fromRGB(238, 245, 255)
						tLbl.Text = entry.title
						tLbl.ZIndex = 36
						tLbl.Parent = pickBtn

						local distSuffix = ""
						if px and pz then
							local d = math.sqrt((entry.x - px) ^ 2 + (entry.z - pz) ^ 2)
							distSuffix = " • " .. formatDistance(d)
						end

						local sLbl = Instance.new("TextLabel")
						sLbl.Position = UDim2.fromOffset(0, 21)
						sLbl.Size = UDim2.new(1, 0, 0, 14)
						sLbl.BackgroundTransparency = 1
						sLbl.Font = Enum.Font.Gotham
						sLbl.TextSize = 10
						sLbl.TextTruncate = Enum.TextTruncate.AtEnd
						sLbl.TextXAlignment = Enum.TextXAlignment.Left
						sLbl.TextColor3 = Color3.fromRGB(134, 156, 182)
						sLbl.Text = entry.subtitle .. distSuffix
						sLbl.ZIndex = 36
						sLbl.Parent = pickBtn

						local goBtn = Instance.new("TextButton")
						goBtn.AnchorPoint = Vector2.new(1, 0.5)
						goBtn.Position = UDim2.new(1, -8, 0.5, 0)
						goBtn.Size = UDim2.fromOffset(40, 28)
						goBtn.BackgroundColor3 = Color3.fromRGB(28, 96, 48)
						goBtn.Font = Enum.Font.GothamBold
						goBtn.TextSize = 11
						goBtn.TextColor3 = Color3.fromRGB(224, 252, 232)
						goBtn.Text = "Ir"
						goBtn.ZIndex = 36
						goBtn.Parent = row
						createCorner(goBtn, 7)
						createStroke(goBtn, Color3.fromRGB(64, 186, 92), 1, 0.45)

						local targetObj: SelectedTarget = {
							title = entry.title,
							subtitle = entry.subtitle,
							city = entry.city,
							x = entry.x,
							z = entry.z,
							stationId = entry.stationId,
						}

						local isHovered = false
						local function syncRowStyle()
							local isSel = (math.abs(selectedTarget.x - entry.x) <= 2 and math.abs(selectedTarget.z - entry.z) <= 2 and selectedTarget.title == entry.title)
							if isSel then
								row.BackgroundColor3 = Color3.fromRGB(28, 45, 64)
								rowStroke.Color = entry.color
								rowStroke.Transparency = 0.05
								goBtn.BackgroundColor3 = Config.Colors.IFSulGreen
							elseif isHovered then
								row.BackgroundColor3 = Color3.fromRGB(26, 39, 56)
								rowStroke.Color = Color3.fromRGB(70, 98, 128)
								rowStroke.Transparency = 0.2
								goBtn.BackgroundColor3 = Color3.fromRGB(38, 138, 64)
							else
								row.BackgroundColor3 = Color3.fromRGB(22, 32, 46)
								rowStroke.Color = Color3.fromRGB(40, 58, 80)
								rowStroke.Transparency = 0.35
								goBtn.BackgroundColor3 = Color3.fromRGB(28, 96, 48)
							end
						end
						table.insert(rowVisualUpdaters, syncRowStyle)
						syncRowStyle()

						row.MouseEnter:Connect(function()
							isHovered = true
							syncRowStyle()
						end)
						row.MouseLeave:Connect(function()
							isHovered = false
							syncRowStyle()
						end)

						pickBtn.MouseButton1Click:Connect(function()
							setSelectedTarget(targetObj)
							focusPointMeters(entry.x, entry.z, if entry.targetKey then 11.0 else math.max(zoom, 4.5))
						end)

						goBtn.MouseButton1Click:Connect(function()
							setSelectedTarget(targetObj)
							executeTeleport(targetObj)
						end)
					end
				end
			end
		end

		countPill.Text = tostring(totalMatched)
		if q == "" then
			listCountLbl.Text = "DESTAQUES DA REGIÃO"
		elseif totalMatched > maxShown then
			listCountLbl.Text = string.format("MOSTRANDO %d DE %d", shown, totalMatched)
		else
			listCountLbl.Text = "RESULTADOS DA BUSCA"
		end
	end

	-- Filtros regionais no cabeçalho com indicador colorido
	type FilterSpec = { id: string, label: string, color: Color3, showDot: boolean }
	local filterSpecs: { FilterSpec } = {
		{ id = "all", label = "Todas", color = Color3.fromRGB(52, 82, 116), showDot = false },
		{ id = "campus", label = "IFSul", color = Config.Colors.IFSulGreen, showDot = true },
		{ id = "sapucaia", label = "Sapucaia", color = getCityColor("sapucaia"), showDot = true },
		{ id = "sao_leopoldo", label = "São Leopoldo", color = getCityColor("sao_leopoldo"), showDot = true },
		{ id = "portao", label = "Portão", color = getCityColor("portao"), showDot = true },
	}
	local filterBtns: { [string]: { btn: TextButton, lbl: TextLabel } } = {}

	local function updateFilterStyles()
		for _, spec in ipairs(filterSpecs) do
			local item = filterBtns[spec.id]
			if item then
				local active = (spec.id == activeCityFilter)
				item.btn.BackgroundColor3 = if active then spec.color else Color3.fromRGB(18, 27, 39)
				item.btn.BackgroundTransparency = if active then 0.06 else 0.38
				item.lbl.TextColor3 = if active then Color3.new(1, 1, 1) else Color3.fromRGB(168, 188, 212)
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
		fb.Size = UDim2.fromOffset(0, 26)
		fb.BackgroundColor3 = Color3.fromRGB(18, 27, 39)
		fb.Text = ""
		fb.ZIndex = 35
		fb.Parent = filterTrack
		createCorner(fb, 99)
		createPadding(fb, 10, 11, 0, 0)

		local fl = Instance.new("UIListLayout")
		fl.FillDirection = Enum.FillDirection.Horizontal
		fl.VerticalAlignment = Enum.VerticalAlignment.Center
		fl.Padding = UDim.new(0, 5)
		fl.Parent = fb

		if spec.showDot then
			local dot = Instance.new("Frame")
			dot.Size = UDim2.fromOffset(7, 7)
			dot.BackgroundColor3 = if spec.id == "campus" then Color3.fromRGB(122, 250, 152) else getCityBorderColor(spec.id)
			dot.BorderSizePixel = 0
			dot.ZIndex = 36
			dot.Parent = fb
			createCorner(dot, 99)
		end

		local lbl = Instance.new("TextLabel")
		lbl.AutomaticSize = Enum.AutomaticSize.X
		lbl.Size = UDim2.fromOffset(0, 20)
		lbl.BackgroundTransparency = 1
		lbl.Font = Enum.Font.GothamBold
		lbl.TextSize = 11
		lbl.TextColor3 = Color3.fromRGB(168, 188, 212)
		lbl.Text = spec.label
		lbl.ZIndex = 36
		lbl.Parent = fb

		filterBtns[spec.id] = { btn = fb, lbl = lbl }
		fb.MouseButton1Click:Connect(function()
			applyCityFilter(spec.id)
		end)
	end

	updateFilterStyles()
	rebuildResultsList()
	searchBox:GetPropertyChangedSignal("Text"):Connect(rebuildResultsList)

	local function addSegment(parent: GuiObject, x1: number, z1: number, x2: number, z2: number, color: Color3, thicknessPx: number, zIndex: number, transparency: number?)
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

	-- Construção assíncrona das camadas interativas e vetoriais
	task.spawn(function()
		onBasemapAssetReady()

		local created = 0
		local function yieldIfNeeded()
			created += 1
			if created % 320 == 0 then
				task.wait()
			end
		end

		-- 1. Selo do Câmpus IFSul + Edificações internas para alto zoom
		local bSegs = CityMapData.Campus.buildingSegs
		if bSegs then
			for i = 1, #bSegs, 4 do
				addSegment(campusDetailLayer, bSegs[i], bSegs[i + 1], bSegs[i + 2], bSegs[i + 3], Color3.fromRGB(224, 240, 228), 1.5, 41, 0.1)
			end
		end
		local pSegs = CityMapData.Campus.perimeterSegs
		for i = 1, #pSegs, 4 do
			addSegment(campusDetailLayer, pSegs[i], pSegs[i + 1], pSegs[i + 2], pSegs[i + 3], Color3.fromRGB(98, 248, 134), 2.5, 41, 0)
		end

		local campusBadge = Instance.new("TextButton")
		campusBadge.Name = "CampusBadge"
		campusBadge.AnchorPoint = Vector2.new(0.5, 0)
		campusBadge.Position = UDim2.new(campusCu, 0, campusCv, 10)
		campusBadge.AutomaticSize = Enum.AutomaticSize.X
		campusBadge.Size = UDim2.fromOffset(0, 20)
		campusBadge.BackgroundColor3 = Color3.fromRGB(22, 122, 52)
		campusBadge.Font = Enum.Font.GothamBlack
		campusBadge.TextSize = 10
		campusBadge.TextColor3 = Color3.new(1, 1, 1)
		campusBadge.Text = "★ IFSul"
		campusBadge.ZIndex = 44
		campusBadge.Parent = campusLayer
		createCorner(campusBadge, 99)
		createStroke(campusBadge, Color3.fromRGB(154, 255, 178), 1.3, 0.1)
		createPadding(campusBadge, 8, 8, 0, 0)
		campusBadgeBtn = campusBadge

		campusBadge.MouseButton1Click:Connect(function()
			setSelectedTarget({
				title = "IFSul",
				subtitle = "Câmpus Sapucaia do Sul",
				city = "sapucaia",
				x = CityMapData.Campus.spawnM.x,
				z = CityMapData.Campus.spawnM.z,
				stationId = SafeZones.HOME,
			})
			focusPointMeters(CityMapData.Campus.centerM.x, CityMapData.Campus.centerM.z, 12.0)
		end)
		campusLayer.Parent = mapWorldCanvas

		-- 2. Rótulos cartográficos das 3 cidades com acentuação maiúscula correta e halo escuro
		for _, cInfo in ipairs(CityMapData.Cities) do
			local lx, lz = cInfo.labelM.x, cInfo.labelM.z
			local lu, lv = worldToNorm(lx, lz)

			local wrap = Instance.new("Frame")
			wrap.Name = "CityLabel_" .. cInfo.id
			wrap.AnchorPoint = Vector2.new(0.5, 0.5)
			wrap.Position = UDim2.fromScale(lu, lv)
			wrap.Size = UDim2.fromOffset(136, 30)
			wrap.BackgroundTransparency = 1
			wrap.ZIndex = 43
			wrap.Parent = labelsLayer

			local mainTxt = Instance.new("TextLabel")
			mainTxt.Size = UDim2.new(1, 0, 0, 17)
			mainTxt.BackgroundTransparency = 1
			mainTxt.Font = Enum.Font.GothamBlack
			mainTxt.TextSize = 12
			mainTxt.TextColor3 = cInfo.borderColor
			mainTxt.Text = utf8UpperPt(cInfo.name)
			mainTxt.ZIndex = 43
			mainTxt.Parent = wrap

			local halo = Instance.new("UIStroke")
			halo.Color = Color3.fromRGB(7, 11, 18)
			halo.Thickness = 2.6
			halo.Transparency = 0.04
			halo.Parent = mainTxt

			local subTxt = Instance.new("TextLabel")
			subTxt.Position = UDim2.fromOffset(0, 16)
			subTxt.Size = UDim2.new(1, 0, 0, 12)
			subTxt.BackgroundTransparency = 1
			subTxt.Font = Enum.Font.GothamBold
			subTxt.TextSize = 9
			subTxt.TextColor3 = Color3.fromRGB(178, 198, 220)
			subTxt.TextTransparency = 0.18
			subTxt.Text = string.format("%.0f km²", cInfo.areaKm2)
			subTxt.ZIndex = 43
			subTxt.Parent = wrap

			local subHalo = Instance.new("UIStroke")
			subHalo.Color = Color3.fromRGB(7, 11, 18)
			subHalo.Thickness = 2.0
			subHalo.Transparency = 0.08
			subHalo.Parent = subTxt

			table.insert(cityLabelAnchors, {
				u = lu,
				v = lv,
				halfW = 60,
				halfH = 16,
				gui = wrap,
			})
		end
		labelsLayer.Parent = mapWorldCanvas

		-- 3. Escudos rodoviários (BR-116, RS-240, ERS-118)
		if CityMapData.Shields then
			for idx, sh in ipairs(CityMapData.Shields) do
				local su, sv = worldToNorm(sh.x, sh.z)
				local badge = Instance.new("TextLabel")
				badge.Name = "Shield_" .. tostring(idx)
				badge.AnchorPoint = Vector2.new(0.5, 0.5)
				badge.Position = UDim2.fromScale(su, sv)
				badge.AutomaticSize = Enum.AutomaticSize.X
				badge.Size = UDim2.fromOffset(0, 17)
				local isFed = (sh.kind == "federal")
				badge.BackgroundColor3 = if isFed then Color3.fromRGB(46, 30, 12) else Color3.fromRGB(22, 32, 44)
				badge.BackgroundTransparency = 0.06
				badge.Font = Enum.Font.GothamBlack
				badge.TextSize = 9
				badge.TextColor3 = if isFed then Color3.fromRGB(255, 196, 92) else Color3.fromRGB(226, 236, 248)
				badge.Text = sh.code
				badge.ZIndex = 42
				badge.Parent = shieldsLayer
				createCorner(badge, 5)
				createStroke(
					badge,
					if isFed then Color3.fromRGB(246, 156, 44) else Color3.fromRGB(142, 168, 198),
					1.1,
					0.15
				)
				createPadding(badge, 5, 5, 0, 0)

				table.insert(shieldAnchors, {
					u = su,
					v = sv,
					halfW = 24,
					halfH = 11,
					gui = badge,
				})
			end
		end
		shieldsLayer.Parent = mapWorldCanvas

		-- 4. Pins interativos com anel externo, miolo brilhante, tooltip e declutter automático
		for idx, station in ipairs(SafeZones.List) do
			if station.campus then
				continue -- o selo do câmpus já marca esta
			end
			local pu, pv = worldToNorm(station.x, station.z)
			local pin = Instance.new("TextButton")
			pin.Name = "Station_" .. station.id
			pin.AnchorPoint = Vector2.new(0.5, 0.5)
			pin.Position = UDim2.fromScale(pu, pv)
			pin.Size = UDim2.fromOffset(20, 20)
			pin.Font = Enum.Font.GothamBlack
			pin.TextSize = 12
			pin.TextColor3 = Color3.new(1, 1, 1)
			pin.Text = "S"
			pin.ZIndex = 46
			pin.Parent = pinsLayer
			createCorner(pin, 6)
			createStroke(pin, Color3.fromRGB(10, 16, 24), 1.4, 0.1)
			local function refresh()
				pin.BackgroundColor3 = if isUnlocked(station.id) then Config.Colors.IFSulGreen else Color3.fromRGB(104, 114, 126)
			end
			refresh()
			player:GetAttributeChangedSignal("Stations"):Connect(refresh)
			pin.MouseEnter:Connect(function()
				local center = pin.AbsolutePosition + pin.AbsoluteSize * 0.5 - mapViewport.AbsolutePosition
				hoverTooltip.Text = station.name .. (if isUnlocked(station.id) then "" else " (bloqueada)")
				hoverTooltip.Position = UDim2.fromOffset(math.round(center.X), math.round(center.Y - 14))
				hoverTooltip.Visible = true
			end)
			pin.MouseLeave:Connect(function()
				hoverTooltip.Visible = false
			end)
			pin.MouseButton1Click:Connect(function()
				setSelectedTarget({
					title = station.name,
					subtitle = station.place,
					city = station.city,
					x = station.x,
					z = station.z,
					stationId = station.id,
				})
			end)
			table.insert(pinRecords, {
				id = station.id,
				title = station.name,
				city = station.city,
				u = pu,
				v = pv,
				isCampusSub = false,
				priority = idx,
				button = pin,
			})
		end
		for idx, lm in ipairs(CityMapData.Landmarks) do
			if lm.id ~= "campus_portaria" then
				local pu, pv = worldToNorm(lm.x, lm.z)
				local isCampusSub = (lm.id == "campus_auditorio" or lm.id == "campus_biblioteca" or lm.id == "campus_esportes")
				local pCol = if isCampusSub then Color3.fromRGB(82, 236, 118) else getCityBorderColor(lm.city)

				local pin = Instance.new("TextButton")
				pin.Name = "Pin_" .. lm.id
				pin.AnchorPoint = Vector2.new(0.5, 0.5)
				pin.Position = UDim2.fromScale(pu, pv)
				pin.Size = UDim2.fromOffset(13, 13)
				pin.BackgroundColor3 = Color3.fromRGB(12, 18, 28)
				pin.Text = ""
				pin.ZIndex = 44
				pin.Parent = pinsLayer
				createCorner(pin, 99)
				local pinStroke = createStroke(pin, pCol, 2.0, 0.05)

				local core = Instance.new("Frame")
				core.AnchorPoint = Vector2.new(0.5, 0.5)
				core.Position = UDim2.fromScale(0.5, 0.5)
				core.Size = UDim2.fromOffset(5, 5)
				core.BackgroundColor3 = pCol
				core.BorderSizePixel = 0
				core.ZIndex = 45
				core.Parent = pin
				createCorner(core, 99)

				pin.MouseEnter:Connect(function()
					pin.Size = UDim2.fromOffset(17, 17)
					pinStroke.Color = Color3.new(1, 1, 1)
					hoverTooltip.Text = lm.title
					local vpPos = mapViewport.AbsolutePosition
					local pPos = pin.AbsolutePosition + pin.AbsoluteSize * 0.5
					hoverTooltip.Position = UDim2.fromOffset(math.round(pPos.X - vpPos.X), math.round(pPos.Y - vpPos.Y - 12))
					hoverTooltip.Visible = true
				end)

				pin.MouseLeave:Connect(function()
					pin.Size = UDim2.fromOffset(13, 13)
					pinStroke.Color = pCol
					hoverTooltip.Visible = false
				end)

				pin.MouseButton1Click:Connect(function()
					setSelectedTarget({
						title = lm.title,
						subtitle = lm.subtitle,
						city = lm.city,
						x = lm.x,
						z = lm.z,
					})
				end)

				table.insert(pinRecords, {
					id = lm.id,
					title = lm.title,
					city = lm.city,
					u = pu,
					v = pv,
					isCampusSub = isCampusSub,
					priority = idx,
					button = pin,
				})
			end
		end
		pinsLayer.Parent = mapWorldCanvas
		updateCanvasTransform()
		task.wait()

		-- 5. Fallback de polígonos por scanlines (usado somente se o asset não tiver carregado ainda)
		if not basemapReady then
			local bandH = (135 / world.spanM)
			for _, cInfo in ipairs(CityMapData.Cities) do
				local sl = cInfo.scanlines
				for i = 1, #sl, 3 do
					local zM = sl[i]
					local x0 = sl[i + 1]
					local x1 = sl[i + 2]
					local u0, v0 = worldToNorm(x0, zM - 67)
					local u1, _ = worldToNorm(x1, zM)
					local strip = Instance.new("Frame")
					strip.Position = UDim2.fromScale(u0, v0)
					strip.Size = UDim2.fromScale(math.max(0.0005, u1 - u0), bandH)
					strip.BackgroundColor3 = cInfo.urbanColor
					strip.BackgroundTransparency = 0.22
					strip.BorderSizePixel = 0
					strip.ZIndex = 34
					strip.Parent = landLayer
					yieldIfNeeded()
				end
			end
			landLayer.Parent = mapWorldCanvas
		end

		-- 6. Camadas vetoriais complementares para zoom elevado
		local function populateRoadLayer(layer: Frame, segs: { number }, color: Color3, thicknessPx: number, zIndex: number, transp: number)
			for i = 1, #segs, 4 do
				addSegment(layer, segs[i], segs[i + 1], segs[i + 2], segs[i + 3], color, thicknessPx, zIndex, transp)
				yieldIfNeeded()
			end
			layer.Parent = mapWorldCanvas
		end

		populateRoadLayer(highwayLayer, CityMapData.Roads.highways, Color3.fromRGB(248, 158, 42), 3, 39, 0.04)
		populateRoadLayer(primaryLayer, CityMapData.Roads.primary, Color3.fromRGB(242, 214, 126), 2, 38, 0.08)
		populateRoadLayer(secondaryLayer, CityMapData.Roads.secondary, Color3.fromRGB(148, 178, 210), 1.5, 37, 0.18)
		populateRoadLayer(tertiaryLayer, CityMapData.Roads.tertiary, Color3.fromRGB(92, 116, 142), 1, 36, 0.3)

		for _, cInfo in ipairs(CityMapData.Cities) do
			local bsegs = cInfo.boundarySegs
			for i = 1, #bsegs, 4 do
				addSegment(borderLayer, bsegs[i], bsegs[i + 1], bsegs[i + 2], bsegs[i + 3], cInfo.borderColor, 2, 40, 0.15)
				yieldIfNeeded()
			end
		end
		borderLayer.Parent = mapWorldCanvas
		onBasemapAssetReady()
		updateCanvasTransform()
	end)

	-- Identifica rua ou ponto clicado livremente no mapa
	local function describeClickedPoint(xM: number, zM: number): (string, string, string)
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
			return bestStreet.name, getCityName(bestCity) .. " • Próximo à via", bestCity
		end

		if bestStreet then
			bestCity = bestStreet.city
		end
		return string.format("Ponto (%d m, %d m)", math.round(xM), math.round(zM)),
			getCityName(bestCity) .. " • Clique livre no mapa",
			bestCity
	end

	-- Pan, Zoom centrado no cursor e Clique / Duplo Clique
	local isDragging = false
	local dragStartScreen = Vector2.zero
	local dragLastScreen = Vector2.zero
	local lastClickAt = 0
	local lastClickPos = Vector2.zero

	local function screenPosToMeters(screenX: number, screenY: number): (number, number)
		local vpPos = mapViewport.AbsolutePosition
		local vpSize = mapViewport.AbsoluteSize
		local side = getBaseSide() * zoom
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
					local title, sub, cityId = describeClickedPoint(xM, zM)
					local target: SelectedTarget = {
						title = title,
						subtitle = sub,
						city = cityId,
						x = xM,
						z = zM,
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

	local hasOpenedOnce = false
	local renderConn = RunService.RenderStepped:Connect(function()
		if not backdrop.Visible then
			return
		end
		if not basemapReady and basemapImg.IsLoaded then
			onBasemapAssetReady()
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
			onBasemapAssetReady()
			rebuildResultsList()
			task.defer(function()
				if not hasOpenedOnce then
					hasOpenedOnce = true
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
