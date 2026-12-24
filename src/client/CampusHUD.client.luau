--!strict
-- HUD principal: moedas, menu de botões, Loja [B] e Mapa [M]. A corrida fica em RunController.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local Config = require(IFSulFolder:WaitForChild("Config"))
local ShopCatalog = require(IFSulFolder:WaitForChild("ShopCatalog"))
local TutorialSteps = require(IFSulFolder:WaitForChild("TutorialSteps"))
local CityMapModal = require(script.Parent:WaitForChild("CityMapModal"))
local UiKit = require(script.Parent:WaitForChild("UiKit"))
local remotes = IFSulFolder:WaitForChild("Remotes")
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

local topLeftScale = Instance.new("UIScale")
topLeftScale.Parent = topLeftHud
local function applyTopLeftLayout()
	local short = UiKit.IsShort(screenGui.AbsoluteSize)
	local scale = UiKit.ScaleFor(screenGui.AbsoluteSize)
	local pill = if short then Vector2.new(96, 38) else Vector2.new(158, 46)
	local cell = if short then UiKit.TouchSize(scale) else 74
	local gap = if short then 6 else 10
	topLeftScale.Scale = scale
	topLeftHud.AnchorPoint = Vector2.new(0, if short then 0 else 0.5)
	topLeftHud.Position = if short
		then UDim2.fromOffset(14 * scale, 6 * scale)
		else UDim2.new(0, 12 * scale, 0.5, 0)
	topLeftLayout.FillDirection = if short then Enum.FillDirection.Horizontal else Enum.FillDirection.Vertical
	topLeftLayout.VerticalAlignment = if short then Enum.VerticalAlignment.Center else Enum.VerticalAlignment.Top
	topLeftLayout.Padding = UDim.new(0, if short then 7 else 13)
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

-- ============================================================================
-- LOJA (MOEDAS)
-- ============================================================================
local shop = UiKit.Window(screenGui, "Shop", "Loja", UiKit.Colors.Bad, UiKit.Icons.Shop, Vector2.new(800, 560))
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
shopGridFrame.Size = UDim2.new(1, -16, 1, -88)
shopGridFrame.Position = UDim2.fromOffset(8, 48)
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
UiKit.FillGrid(shopGridFrame, shopGridLayout, 218, 178, 118)

-- Barra de status / feedback
local shopToast = UiKit.Label(shopModal, "Capture criaturas e guarde para ganhar moedas.", 15, UiKit.Colors.Soft)
shopToast.AnchorPoint = Vector2.new(0, 1)
shopToast.Position = UDim2.new(0, 10, 1, -6)
shopToast.Size = UDim2.new(1, -20, 0, 26)
shopToast.TextTruncate = Enum.TextTruncate.AtEnd


local ownedSet: { [string]: boolean } = {}
local worn: { [string]: string } = {}
local shopKind = "lasso"
local isPurchasing = false
-- No tutorial, a primeira melhoria fica marcada até ser comprada
local function isRecommended(itemId: string): boolean
	local step = TutorialSteps.List[tonumber(player:GetAttribute("Tutorial")) or 0]
	return step ~= nil and step.item == itemId
end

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
	if typeof(res.worn) == "table" then
		worn = res.worn
	end
end

local SHOP_ICONS = { lasso = UiKit.Icons.Lasso, bag = UiKit.Icons.Bag, shoes = UiKit.Icons.Speed, trail = UiKit.Icons.Trail }
local shopTabs: { [string]: TextButton } = {}
local rebuildShopGrid: () -> ()

local shopTabBar = Instance.new("Frame")
shopTabBar.Name = "Tabs"
shopTabBar.Position = UDim2.fromOffset(10, 9)
shopTabBar.Size = UDim2.new(1, -20, 0, 36)
shopTabBar.BackgroundTransparency = 1
shopTabBar.Parent = shopModal
local shopTabLayout = Instance.new("UIListLayout")
shopTabLayout.FillDirection = Enum.FillDirection.Horizontal
shopTabLayout.Padding = UDim.new(0, 6)
shopTabLayout.SortOrder = Enum.SortOrder.LayoutOrder
shopTabLayout.Parent = shopTabBar
for order, kind in ipairs(ShopCatalog.Kinds) do
	local b = UiKit.Button(shopTabBar, "", UiKit.Colors.Slate, 16)
	b.Name = kind.id
	b.LayoutOrder = order
	b.Size = UDim2.new(1 / #ShopCatalog.Kinds, -5, 1, 0)
	UiKit.IconText(b, SHOP_ICONS[kind.id], kind.name, 16).Size = UDim2.new(1, 0, 1, -3)
	shopTabs[kind.id] = b
	b.Activated:Connect(function()
		shopKind = kind.id
		shopToast.Text = ""
		shopGridFrame.CanvasPosition = Vector2.zero
		rebuildShopGrid()
	end)
end
-- No celular tudo encolhe para o botão de comprar aparecer sem rolar
local shopShort = false
local function fitShop()
	shopShort = UiKit.IsShort(screenGui.AbsoluteSize)
	shopGridFrame.Position = UDim2.fromOffset(8, if shopShort then 38 else 48)
	shopGridFrame.Size = UDim2.new(1, -16, 1, if shopShort then -64 else -88)
	shopToast.Position = UDim2.new(0, 10, 1, if shopShort then -3 else -6)
	shopToast.Size = UDim2.new(1, -20, 0, if shopShort then 22 else 26)
	shopTabBar.Position = UDim2.fromOffset(10, if shopShort then 5 else 9)
	shopTabBar.Size = UDim2.new(1, -20, 0, if shopShort then 32 else 36)
end
fitShop()
screenGui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
	fitShop()
	if shopBackdrop.Visible then
		rebuildShopGrid()
	end
end)

rebuildShopGrid = function()
	for _, child in ipairs(shopGridFrame:GetChildren()) do
		if child:IsA("Frame") then
			child:Destroy()
		end
	end

	local rawCoins = player:GetAttribute("Coins")
	local currentCoins = if typeof(rawCoins) == "number" then rawCoins else 0
	shopBalanceLbl.Text = formatCoins(currentCoins)

	for id, tabButton in pairs(shopTabs) do
		tabButton.BackgroundColor3 = if id == shopKind then UiKit.Colors.Bad else UiKit.Colors.Slate
	end
	local rebirths = tonumber(player:GetAttribute("Rebirths")) or 0
	for idx, item in ipairs(ShopCatalog.Items) do
		if item.kind ~= shopKind then
			continue
		end
		local owned = ownedSet[item.id] == true
		local equipped = ShopCatalog.Resolve(item.kind, worn[item.kind]).id == item.id
		local locked = not owned and rebirths < item.rebirths

		local card = Instance.new("Frame")
		card.Name = "Card_" .. item.id
		card.LayoutOrder = idx
		card.BackgroundColor3 = if equipped then UiKit.Shade(UiKit.Colors.Good, -0.25) else UiKit.Colors.Main:Lerp(item.accentColor, 0.45)
		card.Parent = shopGridFrame
		UiKit.Skin(card, 14, 3, 5)
		local recommended = not owned and isRecommended(item.id)
		if recommended then
			UiKit.PulseRing(card, 14)
		end

		-- Laço sobre a cor real da corda; rastro mostra as próprias cores
		local iconBox = Instance.new("Frame")
		iconBox.Size = if shopShort then UDim2.fromOffset(40, 40) else UDim2.fromOffset(48, 48)
		iconBox.Position = if shopShort then UDim2.fromOffset(9, 7) else UDim2.fromOffset(10, 10)
		iconBox.BackgroundColor3 = if item.kind == "lasso" then item.ropeColor elseif item.kind == "trail" then Color3.new(1, 1, 1) else UiKit.Colors.Dark
		iconBox.Parent = card
		UiKit.Corner(iconBox, 10)
		UiKit.Outline(iconBox, 2)

		if item.kind == "trail" then
			local gradient = Instance.new("UIGradient")
			gradient.Color = ShopCatalog.TrailSequence(item) or ColorSequence.new(Color3.fromRGB(80, 180, 255), Color3.fromRGB(196, 110, 255))
			gradient.Rotation = 45
			gradient.Parent = iconBox
		end
		UiKit.CenterIcon(iconBox, SHOP_ICONS[item.kind], if item.kind == "trail" then 0.8 else 1.1)

		local nameLbl = UiKit.Label(card, item.name, 18)
		nameLbl.Size = UDim2.new(1, -74, 0, 24)
		nameLbl.Position = UDim2.fromOffset(if shopShort then 58 else 66, if shopShort then 5 else 10)
		nameLbl.TextXAlignment = Enum.TextXAlignment.Left
		nameLbl.TextTruncate = Enum.TextTruncate.AtEnd

		local rarityLbl = UiKit.Label(
			card,
			if recommended then "Comece por este!" else item.rarity,
			15,
			if recommended then UiKit.Colors.Gold else UiKit.Shade(item.accentColor, 0.35)
		)
		rarityLbl.Size = UDim2.new(1, -74, 0, 18)
		rarityLbl.Position = UDim2.fromOffset(if shopShort then 58 else 66, if shopShort then 28 else 36)
		rarityLbl.TextXAlignment = Enum.TextXAlignment.Left

		local statsLbl = UiKit.Label(card, ShopCatalog.DescribeStats(item), 15)
		statsLbl.Size = UDim2.new(1, -20, 0, 56)
		statsLbl.Position = UDim2.fromOffset(12, 66)
		statsLbl.TextXAlignment = Enum.TextXAlignment.Left
		statsLbl.TextYAlignment = Enum.TextYAlignment.Top
		if shopShort then
			statsLbl.Text = string.gsub(statsLbl.Text, "\n", if item.kind == "shoes" then " " else " • ")
			statsLbl.Size = UDim2.new(1, -20, 0, 18)
			statsLbl.Position = UDim2.fromOffset(10, 51)
			UiKit.Fit(statsLbl, 14, 9)
		end

		local canAfford = currentCoins >= item.coinPrice
		local actionBtn = UiKit.Button(
			card,
			if equipped then "Em uso" elseif owned then "Usar" else "",
			if equipped
				then UiKit.Colors.Dark
				elseif owned then UiKit.Colors.Gold
				elseif locked then UiKit.Colors.Dark
				elseif canAfford then UiKit.Colors.Good
				else UiKit.Colors.Slate,
			18
		)
		actionBtn.Size = UDim2.new(1, -20, 0, if shopShort then 34 else 36)
		actionBtn.Position = UDim2.new(0, 10, 1, if shopShort then -42 else -46)
		if locked then
			local text = string.format("%d renascimento%s", item.rebirths, if item.rebirths == 1 then "" else "s")
			UiKit.IconText(actionBtn, UiKit.Icons.Lock, text, 15).Size = UDim2.new(1, 0, 1, -3)
		elseif not owned then
			UiKit.IconText(actionBtn, UiKit.Icons.Coin, (if recommended then "Comprar  " else "") .. formatCoins(item.coinPrice), 19).Size = UDim2.new(1, 0, 1, -3)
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
		-- No passo do tutorial a loja já abre na aba certa
		local step = TutorialSteps.List[tonumber(player:GetAttribute("Tutorial")) or 0]
		if step and step.id == "buy" then
			shopKind = "shoes"
		end
		rebuildShopGrid()
	end
end

shopBtn.Activated:Connect(function()
	setShopVisible(not shopBackdrop.Visible)
end)
cityMapController = CityMapModal.Init(screenGui, travelRF, function()
	shopBackdrop.Visible = false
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

for _, attribute in ipairs({ "Coins", "Rebirths" }) do
	player:GetAttributeChangedSignal(attribute):Connect(function()
		if shopBackdrop.Visible then
			rebuildShopGrid()
		end
	end)
end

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
	elseif input.KeyCode == Enum.KeyCode.M or input.KeyCode == Enum.KeyCode.DPadLeft then
		if cityMapController then
			cityMapController.Toggle()
		end
	end
end)
