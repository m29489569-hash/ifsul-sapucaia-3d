--!strict
-- HUD institucional do IFSul — Câmpus Sapucaia do Sul (Roblox)
-- Exibe contador de moedas, Buscador de Salas/POIs [G],
-- Loja de Laços [B], Mapa [M] e alternância Dia/Noite local [N]. A corrida fica em RunController.

local CollectionService = game:GetService("CollectionService")
local GuiService = game:GetService("GuiService")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local Config = require(IFSulFolder:WaitForChild("Config"))
local CampusData = require(IFSulFolder:WaitForChild("CampusData"))
local SafeZones = require(IFSulFolder:WaitForChild("SafeZones"))
local ShopCatalog = require(IFSulFolder:WaitForChild("ShopCatalog"))
local CityMapModal = require(script.Parent:WaitForChild("CityMapModal"))
local UiKit = require(script.Parent:WaitForChild("UiKit"))
local remotes = IFSulFolder:WaitForChild("Remotes")
local teleportRemote = remotes:WaitForChild("TeleportToLocation") :: RemoteEvent
local travelRF = remotes:WaitForChild("StationTravel") :: RemoteFunction
local shopGetStateRF = remotes:WaitForChild("ShopGetState") :: RemoteFunction
local shopBuyRF = remotes:WaitForChild("ShopBuyOrEquip") :: RemoteFunction
local posterObservedRE = remotes:WaitForChild("PosterObserved") :: RemoteEvent

local cityMapController: CityMapModal.CityMapController? = nil

-- Desativa o prompt localmente apenas para este jogador após observar um cartaz (o cartaz continua na parede)
posterObservedRE.OnClientEvent:Connect(function(posterName: unknown)
	if typeof(posterName) ~= "string" then
		return
	end
	local campus = Workspace:FindFirstChild("IFSul_Campus")
	local folder = campus and campus:FindFirstChild("CollectiblePosters")
	local poster = folder and folder:FindFirstChild(posterName)
	local prompt = poster and poster:FindFirstChild("CollectPrompt", true)
	if prompt and prompt:IsA("ProximityPrompt") then
		prompt.Enabled = false
	end
end)

local isTouchOnly = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

-- Remove HUD antigo se recarregado
local oldGui = playerGui:FindFirstChild("IFSulHUD")
if oldGui then
	oldGui:Destroy()
end

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "IFSulHUD"
screenGui.ResetOnSpawn = false
screenGui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.ClipToDeviceSafeArea = false -- o fundo das janelas vai até a borda da tela
screenGui.DisplayOrder = 2 -- janelas acima do radar e do velocímetro
screenGui.Parent = playerGui

-- Canto superior esquerdo: moedas e o menu de botões. Em telas altas o menu fica em duas colunas abaixo das
-- moedas; no celular, em uma fileira ao lado delas.
local topLeftHud = Instance.new("Frame")
topLeftHud.Name = "TopLeftHud"
topLeftHud.AutomaticSize = Enum.AutomaticSize.XY
topLeftHud.BackgroundTransparency = 1
topLeftHud.Parent = screenGui

local topLeftLayout = Instance.new("UIListLayout")
topLeftLayout.SortOrder = Enum.SortOrder.LayoutOrder
topLeftLayout.Parent = topLeftHud

local coinCounter = Instance.new("Frame")
coinCounter.Name = "CoinCounter"
coinCounter.LayoutOrder = 1
coinCounter.BackgroundColor3 = UiKit.Colors.Dark
coinCounter.Parent = topLeftHud
UiKit.Skin(coinCounter, 14, 3, 4)
UiKit.Shine(coinCounter, 14)
local coinScale = Instance.new("UIScale")
coinScale.Parent = coinCounter

local coinIcon = Instance.new("ImageLabel")
coinIcon.Name = "CoinIcon"
coinIcon.AnchorPoint = Vector2.new(0, 0.5)
coinIcon.BackgroundTransparency = 1
coinIcon.ScaleType = Enum.ScaleType.Fit
coinIcon.Image = Config.CoinIconAssetId
coinIcon.Parent = coinCounter

local coinLbl = UiKit.Label(coinCounter, "0", 24)
coinLbl.Name = "CoinAmount"
coinLbl.TextXAlignment = Enum.TextXAlignment.Left

local menu = Instance.new("Frame")
menu.Name = "Menu"
menu.LayoutOrder = 2
menu.BackgroundTransparency = 1
menu.Parent = topLeftHud
local menuGrid = Instance.new("UIGridLayout")
menuGrid.SortOrder = Enum.SortOrder.LayoutOrder
menuGrid.Parent = menu

local shopBtn = UiKit.MenuButton(menu, "ShopButton", "Loja", UiKit.Colors.Good, UiKit.Icons.Shop, 1)
local mapBtn = UiKit.MenuButton(menu, "MapButton", "Mapa", UiKit.Colors.Main, UiKit.Icons.Map, 2)

UiKit.KeyHint(shopBtn, Enum.KeyCode.B, Enum.KeyCode.DPadRight)
UiKit.KeyHint(mapBtn, Enum.KeyCode.M, Enum.KeyCode.DPadLeft)

-- Dia ou noite: barra com nome nas telas altas, só o ícone na fileira do celular
local timeBtn = Instance.new("TextButton")
timeBtn.Name = "TimeButton"
timeBtn.LayoutOrder = 3
timeBtn.Text = ""
timeBtn.Parent = topLeftHud
UiKit.Skin(timeBtn, 12, 3, 4)
UiKit.Shine(timeBtn, 12)
local timeIcon = UiKit.Image(timeBtn, UiKit.Icons.Moon, UDim2.new(), UDim2.new())
timeIcon.AnchorPoint = Vector2.new(0.5, 0.5)
local timeLbl = UiKit.Label(timeBtn, "", 19)
timeLbl.Position = UDim2.fromOffset(46, 0)
timeLbl.Size = UDim2.new(1, -54, 1, -3)
timeLbl.TextXAlignment = Enum.TextXAlignment.Left
UiKit.KeyHint(timeBtn, Enum.KeyCode.N, Enum.KeyCode.ButtonY)
local function refreshTimeButton(night: boolean)
	timeBtn.BackgroundColor3 = if night then UiKit.Colors.Main else UiKit.Colors.Slate
	timeIcon.Image = if night then UiKit.Icons.Sun else UiKit.Icons.Moon
	timeLbl.Text = if night then "Virar dia" else "Virar noite"
end
refreshTimeButton(false)

local topLeftScale = Instance.new("UIScale")
topLeftScale.Parent = topLeftHud
local function applyTopLeftLayout()
	local short = UiKit.IsShort(screenGui.AbsoluteSize)
	local scale = UiKit.ScaleFor(screenGui.AbsoluteSize)
	local pill = if short then Vector2.new(104, 38) else Vector2.new(158, 46)
	local cell = if short then 46 else 74
	local gap = if short then 7 else 10
	topLeftScale.Scale = scale
	topLeftHud.Position = UDim2.fromOffset((if short then 14 else 18) * scale, (if short then 6 else 12) * scale)
	topLeftLayout.FillDirection = if short then Enum.FillDirection.Horizontal else Enum.FillDirection.Vertical
	topLeftLayout.VerticalAlignment = if short then Enum.VerticalAlignment.Center else Enum.VerticalAlignment.Top
	topLeftLayout.Padding = UDim.new(0, if short then 8 else 13)
	coinCounter.Size = UDim2.fromOffset(pill.X, pill.Y)
	coinIcon.Size = UDim2.fromOffset(pill.Y * 0.8, pill.Y * 0.8)
	coinIcon.Position = UDim2.new(0, 6, 0.5, -2)
	coinLbl.Position = UDim2.fromOffset(pill.Y * 0.8 + 12, 0)
	coinLbl.Size = UDim2.new(1, -pill.Y * 0.8 - 16, 1, -4)
	coinLbl.TextSize = if short then 19 else 25
	menuGrid.CellSize = UDim2.fromOffset(cell, cell)
	menuGrid.CellPadding = UDim2.fromOffset(gap, gap)
	menuGrid.FillDirectionMaxCells = if short then 4 else 2
	menu.Size = if short then UDim2.fromOffset(cell * 4 + gap * 3, cell) else UDim2.fromOffset(cell * 2 + gap, cell * 2 + gap)
	timeBtn.Size = if short then UDim2.fromOffset(cell, cell) else UDim2.fromOffset(158, 38)
	timeIcon.Size = if short then UDim2.fromOffset(34, 34) else UDim2.fromOffset(32, 32)
	timeIcon.Position = if short then UDim2.new(0.5, 0, 0.5, -2) else UDim2.new(0, 26, 0.5, -2)
	timeLbl.Visible = not short
end
screenGui:GetPropertyChangedSignal("AbsoluteSize"):Connect(applyTopLeftLayout)
applyTopLeftLayout()

local function formatCoins(amount: number): string
	local n = math.max(0, math.floor(amount))
	if n >= 1_000_000_000 then
		return (string.format("%.1fB", n / 1_000_000_000):gsub("%.0B$", "B"))
	elseif n >= 1_000_000 then
		return (string.format("%.1fM", n / 1_000_000):gsub("%.0M$", "M"))
	elseif n >= 10_000 then
		return (string.format("%.1fK", n / 1_000):gsub("%.0K$", "K"))
	end
	local s = tostring(n)
	local formatted = string.reverse(s):gsub("(%d%d%d)", "%1."):reverse()
	return (formatted:gsub("^%.", ""))
end

local lastCoins = 0
local popInInfo = TweenInfo.new(0.09, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local popOutInfo = TweenInfo.new(0.14, Enum.EasingStyle.Back, Enum.EasingDirection.Out)

local function updateCoinsDisplay()
	local raw = player:GetAttribute("Coins")
	local value = if typeof(raw) == "number" then raw else 0
	coinLbl.Text = formatCoins(value)
	if value > lastCoins then
		local tIn = TweenService:Create(coinScale, popInInfo, { Scale = 1.12 })
		tIn:Play()
		tIn.Completed:Connect(function()
			TweenService:Create(coinScale, popOutInfo, { Scale = 1 }):Play()
		end)
	end
	lastCoins = value
end

updateCoinsDisplay()
player:GetAttributeChangedSignal("Coins"):Connect(updateCoinsDisplay)

-- Lógica de Dia / Noite LOCAL (cada jogador escolhe seu horário sem afetar outros jogadores)
local isNight = false
local lightsConn: RBXScriptConnection? = nil

local function applyLightState(desc: Instance, night: boolean)
	if desc:IsA("PointLight") then
		local alwaysOn = desc:GetAttribute("AlwaysOn") == true
		desc.Enabled = alwaysOn or night
		if alwaysOn then
			local targetB = if night then desc:GetAttribute("NightBrightness") else desc:GetAttribute("DayBrightness")
			if typeof(targetB) == "number" then
				desc.Brightness = targetB
			end
		end
	end
end

local function bindCampusLights(lightsFolder: Instance)
	if lightsConn then
		lightsConn:Disconnect()
		lightsConn = nil
	end
	for _, desc in ipairs(lightsFolder:GetDescendants()) do
		applyLightState(desc, isNight)
	end
	lightsConn = lightsFolder.DescendantAdded:Connect(function(desc: Instance)
		applyLightState(desc, isNight)
	end)
end

local function applyCityStreetLights(night: boolean)
	for _, inst in ipairs(CollectionService:GetTagged("CityStreetLight")) do
		if inst:IsA("Light") then
			inst.Enabled = night
		end
	end
end

CollectionService:GetInstanceAddedSignal("CityStreetLight"):Connect(function(inst: Instance)
	if inst:IsA("Light") then
		inst.Enabled = isNight
	end
end)

local function ensureLightsBinding()
	local campus = Workspace:FindFirstChild("IFSul_Campus")
	local lightsFolder = if campus then campus:FindFirstChild("Lights") else nil
	if lightsFolder then
		bindCampusLights(lightsFolder)
	end
	applyCityStreetLights(isNight)
end

local function applyLocalLighting(night: boolean)
	isNight = night
	refreshTimeButton(night)
	Lighting:SetAttribute("IFSulIsNight", night) -- consumido pelo sistema de tráfego (faróis/lanternas)
	local preset = if night then Config.Lighting.Night else Config.Lighting.Day
	Lighting.ClockTime = preset.ClockTime
	Lighting.Brightness = preset.Brightness
	Lighting.Ambient = preset.Ambient
	Lighting.OutdoorAmbient = preset.OutdoorAmbient
	Lighting.EnvironmentDiffuseScale = preset.EnvironmentDiffuseScale
	Lighting.EnvironmentSpecularScale = preset.EnvironmentSpecularScale
	Lighting.ShadowSoftness = preset.ShadowSoftness
	Lighting.ColorShift_Top = preset.ColorShift_Top
	Lighting.GeographicLatitude = Config.GeographicLatitude

	local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere")
	if atmosphere then
		atmosphere.Density = preset.AtmosphereDensity
		atmosphere.Color = preset.AtmosphereColor
		atmosphere.Decay = preset.AtmosphereDecay
		atmosphere.Haze = preset.AtmosphereHaze
	end

	local colorCorrection = Lighting:FindFirstChildOfClass("ColorCorrectionEffect")
	if colorCorrection then
		colorCorrection.Brightness = preset.ColorCorrection.Brightness
		colorCorrection.Contrast = preset.ColorCorrection.Contrast
		colorCorrection.Saturation = preset.ColorCorrection.Saturation
		colorCorrection.TintColor = preset.ColorCorrection.TintColor
	end

	local bloom = Lighting:FindFirstChildOfClass("BloomEffect")
	if bloom then
		bloom.Intensity = preset.Bloom.Intensity
		bloom.Size = preset.Bloom.Size
		bloom.Threshold = preset.Bloom.Threshold
	end

	local sunRays = Lighting:FindFirstChildOfClass("SunRaysEffect")
	if sunRays then
		sunRays.Intensity = preset.SunRays.Intensity
		sunRays.Spread = preset.SunRays.Spread
	end

	ensureLightsBinding()
end

ensureLightsBinding()
timeBtn.Activated:Connect(function()
	applyLocalLighting(not isNight)
end)

-- Buscador de salas e pontos do câmpus
local finder = UiKit.Window(screenGui, "RoomFinder", "Buscador de salas", UiKit.Colors.Teal, UiKit.Icons.Search, Vector2.new(500, 520))
local modalBackdrop, modal, closeBtn = finder.backdrop, finder.content, finder.close

local searchBox = Instance.new("TextBox")
searchBox.Size = UDim2.new(1, -20, 0, 38)
searchBox.Position = UDim2.fromOffset(10, 10)
searchBox.BackgroundColor3 = UiKit.Colors.Dark
searchBox.Font = UiKit.Font
searchBox.TextSize = 15
searchBox.TextColor3 = Config.Colors.TextPrimary
searchBox.PlaceholderText = "Buscar sala (ex: 112, Cantina, Biblioteca, Auditório)..."
searchBox.PlaceholderColor3 = UiKit.Colors.Soft
searchBox.ClearTextOnFocus = false
searchBox.Text = ""
searchBox.Parent = modal

local sbCorner = Instance.new("UICorner")
sbCorner.CornerRadius = UDim.new(0, 8)
sbCorner.Parent = searchBox

local countLbl = Instance.new("TextLabel")
countLbl.Size = UDim2.new(1, -24, 0, 18)
countLbl.Position = UDim2.fromOffset(12, 51)
countLbl.BackgroundTransparency = 1
countLbl.Font = UiKit.Font
countLbl.TextSize = 13
countLbl.TextXAlignment = Enum.TextXAlignment.Left
countLbl.TextColor3 = UiKit.Colors.Soft
countLbl.Text = ""
countLbl.Parent = modal

local listFrame = Instance.new("ScrollingFrame")
listFrame.Size = UDim2.new(1, -20, 1, -80)
listFrame.Position = UDim2.fromOffset(10, 72)
listFrame.BackgroundTransparency = 1
listFrame.ScrollBarThickness = 6
listFrame.AutomaticCanvasSize = Enum.AutomaticSize.Y
listFrame.CanvasSize = UDim2.fromOffset(0, 0)
listFrame.Parent = modal

local layout = Instance.new("UIListLayout")
layout.Padding = UDim.new(0, 6)
layout.Parent = listFrame

type SearchItem = {
	key: string,
	label: string,
	searchText: string,
	badgeColor: Color3,
}

local allItems: { SearchItem } = {
	{
		key = "spawn",
		label = "Portaria Principal (Spawn)",
		searchText = "portaria principal entrada spawn inicio",
		badgeColor = Config.Colors.IFSulGreen,
	},
}

for _, poi in ipairs(CampusData.POIs) do
	table.insert(allItems, {
		key = "poi:" .. poi.id,
		label = "POI • " .. poi.title,
		searchText = string.lower(poi.title .. " " .. poi.subtitle),
		badgeColor = Config.Colors.IFSulRed,
	})
end

for _, room in ipairs(CampusData.Rooms) do
	local sec = CampusData.Sectors[room.sector]
	local badge = if sec then sec.color else Config.Colors.IFSulGreen
	local aliasStr = table.concat(room.aliases, " ")
	local label = if room.code ~= "" then (room.code .. " — " .. room.name) else room.name
	table.insert(allItems, {
		key = "room:" .. room.id,
		label = label,
		searchText = string.lower(room.code .. " " .. room.name .. " " .. aliasStr .. " setor " .. room.sector),
		badgeColor = badge,
	})
end

local function setFinderVisible(visible: boolean)
	if visible and cityMapController then
		cityMapController.SetVisible(false)
	end
	modalBackdrop.Visible = visible
	if visible and not isTouchOnly then
		searchBox:CaptureFocus()
	end
end

local function rebuildList(query: string)
	for _, child in ipairs(listFrame:GetChildren()) do
		if child:IsA("TextButton") then
			child:Destroy()
		end
	end
	local q = string.lower(query)
	local shown = 0
	for _, item in ipairs(allItems) do
		if q == "" or string.find(item.searchText, q, 1, true) then
			shown += 1
			local row = Instance.new("TextButton")
			row.Size = UDim2.new(1, -10, 0, 36)
			row.BackgroundColor3 = UiKit.Colors.Slate
			row.Font = UiKit.Font
			row.TextSize = 15
			row.TextXAlignment = Enum.TextXAlignment.Left
			row.TextTruncate = Enum.TextTruncate.AtEnd
			row.TextColor3 = Config.Colors.TextPrimary
			row.Text = "   " .. item.label
			row.Parent = listFrame

			local rc = Instance.new("UICorner")
			rc.CornerRadius = UDim.new(0, 6)
			rc.Parent = row

			local bar = Instance.new("Frame")
			bar.Size = UDim2.new(0, 4, 1, -8)
			bar.Position = UDim2.fromOffset(4, 4)
			bar.BackgroundColor3 = item.badgeColor
			bar.BorderSizePixel = 0
			bar.Parent = row

			row.Activated:Connect(function()
				teleportRemote:FireServer(item.key)
				setFinderVisible(false)
			end)
		end
	end

	countLbl.Text = if shown == 1 then "1 local encontrado" else (tostring(shown) .. " locais encontrados")
end

rebuildList("")

searchBox:GetPropertyChangedSignal("Text"):Connect(function()
	rebuildList(searchBox.Text)
end)

closeBtn.Activated:Connect(function()
	setFinderVisible(false)
end)
modalBackdrop.Activated:Connect(function()
	setFinderVisible(false)
end)

-- ============================================================================
-- LOJA DE LAÇOS (MOEDAS)
-- ============================================================================
local shop = UiKit.Window(screenGui, "Shop", "Loja de Laços", UiKit.Colors.Bad, UiKit.Icons.Shop, Vector2.new(800, 560))
local shopBackdrop, shopModal, shopCloseBtn = shop.backdrop, shop.content, shop.close

local shopBalancePill = Instance.new("Frame")
shopBalancePill.AnchorPoint = Vector2.new(1, 0.5)
shopBalancePill.Position = UDim2.new(1, -66, 0.5, -3)
shopBalancePill.Size = UDim2.fromOffset(112, 32)
shopBalancePill.BackgroundColor3 = UiKit.Colors.Dark
shopBalancePill.ZIndex = 3
shopBalancePill.Parent = shop.header
UiKit.Skin(shopBalancePill, 10, 2.5, 3)

local sbCoinIcon = Instance.new("ImageLabel")
sbCoinIcon.Size = UDim2.fromOffset(24, 24)
sbCoinIcon.Position = UDim2.fromOffset(5, 3)
sbCoinIcon.BackgroundTransparency = 1
sbCoinIcon.ScaleType = Enum.ScaleType.Fit
sbCoinIcon.Image = Config.CoinIconAssetId
sbCoinIcon.Parent = shopBalancePill

local shopBalanceLbl = UiKit.Label(shopBalancePill, "0", 18)
shopBalanceLbl.Position = UDim2.fromOffset(34, 0)
shopBalanceLbl.Size = UDim2.new(1, -38, 1, -3)
shopBalanceLbl.TextXAlignment = Enum.TextXAlignment.Left

-- Grade de itens
local shopGridFrame = Instance.new("ScrollingFrame")
shopGridFrame.Size = UDim2.new(1, -16, 1, -46)
shopGridFrame.Position = UDim2.fromOffset(8, 6)
shopGridFrame.BackgroundTransparency = 1
shopGridFrame.ScrollBarThickness = 6
shopGridFrame.AutomaticCanvasSize = Enum.AutomaticSize.Y
shopGridFrame.CanvasSize = UDim2.fromOffset(0, 0)
shopGridFrame.ZIndex = 22
shopGridFrame.Parent = shopModal

local shopGridLayout = Instance.new("UIGridLayout")
shopGridLayout.CellSize = UDim2.fromOffset(230, 178)
shopGridLayout.CellPadding = UDim2.fromOffset(12, 12)
shopGridLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
shopGridLayout.SortOrder = Enum.SortOrder.LayoutOrder
shopGridLayout.Parent = shopGridFrame

local shopGridPad = Instance.new("UIPadding")
shopGridPad.PaddingTop = UDim.new(0, 5)
shopGridPad.PaddingBottom = UDim.new(0, 8)
shopGridPad.Parent = shopGridFrame
UiKit.FillGrid(shopGridFrame, shopGridLayout, 218, 178)

-- Barra de status / feedback
local shopToast = UiKit.Label(shopModal, "Capture criaturas para ganhar moedas e comprar laços melhores.", 15, UiKit.Colors.Soft)
shopToast.AnchorPoint = Vector2.new(0, 1)
shopToast.Position = UDim2.new(0, 10, 1, -6)
shopToast.Size = UDim2.new(1, -20, 0, 26)
shopToast.TextTruncate = Enum.TextTruncate.AtEnd

local ownedSet: { [string]: boolean } = {}
local equippedId = ""
local isPurchasing = false

local function setShopToast(msg: string, isOk: boolean?)
	shopToast.Text = msg
	if isOk == true then
		shopToast.TextColor3 = Color3.fromRGB(110, 235, 130)
	elseif isOk == false then
		shopToast.TextColor3 = Color3.fromRGB(252, 165, 110)
	else
		shopToast.TextColor3 = UiKit.Colors.Soft
	end
end

local function applyShopState(res: any)
	if typeof(res.owned) == "table" then
		table.clear(ownedSet)
		for _, oid in ipairs(res.owned) do
			ownedSet[oid] = true
		end
	end
	if typeof(res.equipped) == "string" then
		equippedId = res.equipped
	end
end

local rebuildShopGrid: () -> ()
rebuildShopGrid = function()
	for _, child in ipairs(shopGridFrame:GetChildren()) do
		if child:IsA("Frame") then
			child:Destroy()
		end
	end

	local rawCoins = player:GetAttribute("Coins")
	local currentCoins = if typeof(rawCoins) == "number" then rawCoins else 0
	shopBalanceLbl.Text = formatCoins(currentCoins)

	for idx, item in ipairs(ShopCatalog.Items) do
		local owned = ownedSet[item.id] == true
		local equipped = equippedId == item.id

		local card = Instance.new("Frame")
		card.Name = "Card_" .. item.id
		card.LayoutOrder = idx
		card.BackgroundColor3 = if equipped then UiKit.Shade(UiKit.Colors.Good, -0.25) else UiKit.Colors.Main:Lerp(item.accentColor, 0.45)
		card.Parent = shopGridFrame
		UiKit.Skin(card, 14, 3, 5)

		-- Laço sobre a cor real da corda
		local iconBox = Instance.new("Frame")
		iconBox.Size = UDim2.fromOffset(48, 48)
		iconBox.Position = UDim2.fromOffset(10, 10)
		iconBox.BackgroundColor3 = item.ropeColor
		iconBox.Parent = card
		UiKit.Corner(iconBox, 10)
		UiKit.Outline(iconBox, 2)

		UiKit.CenterIcon(iconBox, UiKit.Icons.Lasso, 1.1)

		local nameLbl = UiKit.Label(card, item.name, 18)
		nameLbl.Size = UDim2.new(1, -74, 0, 24)
		nameLbl.Position = UDim2.fromOffset(66, 10)
		nameLbl.TextXAlignment = Enum.TextXAlignment.Left
		nameLbl.TextTruncate = Enum.TextTruncate.AtEnd

		local rarityLbl = UiKit.Label(card, item.rarity, 15, UiKit.Shade(item.accentColor, 0.35))
		rarityLbl.Size = UDim2.new(1, -74, 0, 18)
		rarityLbl.Position = UDim2.fromOffset(66, 36)
		rarityLbl.TextXAlignment = Enum.TextXAlignment.Left

		local statsLbl = UiKit.Label(card, ShopCatalog.DescribeStats(item), 15)
		statsLbl.Size = UDim2.new(1, -20, 0, 56)
		statsLbl.Position = UDim2.fromOffset(12, 66)
		statsLbl.TextXAlignment = Enum.TextXAlignment.Left
		statsLbl.TextYAlignment = Enum.TextYAlignment.Top

		local canAfford = currentCoins >= item.coinPrice
		local actionBtn = UiKit.Button(
			card,
			if equipped then "Em uso" elseif owned then "Usar" else "",
			if equipped
				then UiKit.Colors.Dark
				elseif owned then UiKit.Colors.Gold
				elseif canAfford then UiKit.Colors.Good
				else UiKit.Colors.Slate,
			18
		)
		actionBtn.Size = UDim2.new(1, -20, 0, 36)
		actionBtn.Position = UDim2.new(0, 10, 1, -46)
		if not owned then
			UiKit.IconText(actionBtn, UiKit.Icons.Coin, formatCoins(item.coinPrice), 19).Size = UDim2.new(1, 0, 1, -3)
		end

		actionBtn.Activated:Connect(function()
			if isPurchasing or equipped then
				return
			end
			isPurchasing = true
			local ok, res = pcall(function()
				return shopBuyRF:InvokeServer(item.id)
			end)
			isPurchasing = false
			if ok and typeof(res) == "table" then
				applyShopState(res)
				setShopToast(res.message or "", res.ok == true)
				rebuildShopGrid()
			else
				setShopToast("Não foi possível concluir. Tente de novo.", false)
			end
		end)
	end
end

local function setShopVisible(visible: boolean)
	if visible and cityMapController then
		cityMapController.SetVisible(false)
	end
	shopBackdrop.Visible = visible
	if visible then
		modalBackdrop.Visible = false
		rebuildShopGrid()
	end
end

shopBtn.Activated:Connect(function()
	setShopVisible(not shopBackdrop.Visible)
end)
cityMapController = CityMapModal.Init(screenGui, travelRF, function()
	shopBackdrop.Visible = false
	modalBackdrop.Visible = false
end)
mapBtn.Activated:Connect(function()
	if cityMapController then
		cityMapController.Toggle()
	end
end)
shopCloseBtn.Activated:Connect(function()
	setShopVisible(false)
end)
shopBackdrop.Activated:Connect(function()
	setShopVisible(false)
end)

player:GetAttributeChangedSignal("Coins"):Connect(function()
	if shopBackdrop.Visible then
		rebuildShopGrid()
	end
end)

-- Carrega os laços já comprados quando o progresso salvo terminar de carregar
task.spawn(function()
	local ok, res = pcall(function()
		return shopGetStateRF:InvokeServer()
	end)
	if ok and typeof(res) == "table" then
		applyShopState(res)
		if shopBackdrop.Visible then
			rebuildShopGrid()
		end
	end
end)

-- Janela aberta esconde os painéis do jogo; uma disputa fecha as janelas para o jogador reagir
local function anyWindow(): boolean
	for _, child in screenGui:GetChildren() do
		if child:IsA("GuiObject") and child.Visible and string.find(child.Name, "Backdrop$") then
			return true
		end
	end
	return false
end
local function syncWindows()
	local open = anyWindow()
	if open and player:GetAttribute("Lassoing") then
		for _, child in screenGui:GetChildren() do
			if child:IsA("GuiObject") and string.find(child.Name, "Backdrop$") then
				child.Visible = false
			end
		end
		return
	end
	for _, name in ipairs({ "LacoHUD", "LacoWorldHUD", "LacoSpeedHUD" }) do
		local gui = playerGui:FindFirstChild(name)
		if gui and gui:IsA("ScreenGui") then
			gui.Enabled = not open
		end
	end
	topLeftHud.Visible = not open
	-- No controle, a janela aberta já começa com um botão selecionado
	if open and UserInputService.PreferredInput == Enum.PreferredInput.Gamepad then
		for _, child in screenGui:GetChildren() do
			if child:IsA("GuiObject") and child.Visible and string.find(child.Name, "Backdrop$") then
				GuiService.SelectedObject = child:FindFirstChild("CloseButton", true) :: GuiObject?
			end
		end
	elseif not open then
		GuiService.SelectedObject = nil
	end
end
local function watchWindow(child: Instance)
	if child:IsA("GuiObject") and string.find(child.Name, "Backdrop$") then
		child:GetPropertyChangedSignal("Visible"):Connect(function()
			-- Uma janela por vez: abrir outra pelo teclado fecha a anterior
			if child.Visible then
				for _, other in screenGui:GetChildren() do
					if other ~= child and other:IsA("GuiObject") and string.find(other.Name, "Backdrop$") then
						other.Visible = false
					end
				end
			end
			syncWindows()
		end)
	end
end
for _, child in screenGui:GetChildren() do
	watchWindow(child)
end
screenGui.ChildAdded:Connect(watchWindow)
player:GetAttributeChangedSignal("Lassoing"):Connect(syncWindows)

-- No câmpus, tocar no painel da zona segura abre o buscador de salas
task.spawn(function()
	local zone = playerGui:WaitForChild("LacoWorldHUD"):WaitForChild("Panels"):WaitForChild("Zone") :: TextButton
	zone.Activated:Connect(function()
		if player:GetAttribute("SafeZone") == SafeZones.HOME then
			setFinderVisible(true)
		end
	end)
end)

-- Atalhos de teclado e controle
UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	if input.KeyCode == Enum.KeyCode.Escape then
		if cityMapController and cityMapController.IsVisible() then
			cityMapController.SetVisible(false)
			return
		end
		if shopBackdrop.Visible then
			setShopVisible(false)
			return
		end
		if modalBackdrop.Visible then
			setFinderVisible(false)
			return
		end
	end
	if (input.KeyCode == Enum.KeyCode.ButtonB or input.KeyCode == Enum.KeyCode.Escape) and anyWindow() then
		for _, child in screenGui:GetChildren() do
			if child:IsA("GuiObject") and string.find(child.Name, "Backdrop$") then
				child.Visible = false
			end
		end
		return
	end
	if gameProcessed or GuiService.SelectedObject then
		return
	end
	if input.KeyCode == Enum.KeyCode.B or input.KeyCode == Enum.KeyCode.DPadRight then
		setShopVisible(not shopBackdrop.Visible)
	elseif input.KeyCode == Enum.KeyCode.G then
		setShopVisible(false)
		setFinderVisible(not modalBackdrop.Visible)
	elseif input.KeyCode == Enum.KeyCode.M or input.KeyCode == Enum.KeyCode.DPadLeft then
		if cityMapController then
			cityMapController.Toggle()
		end
	elseif input.KeyCode == Enum.KeyCode.N or input.KeyCode == Enum.KeyCode.ButtonY then
		applyLocalLighting(not isNight)
	end
end)
