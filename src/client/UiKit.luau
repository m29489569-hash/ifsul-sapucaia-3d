--!strict
-- Tema de todas as telas: cores, fonte e peças no estilo dos simuladores do Roblox.
-- Adaptado do "Free Simulator UI Pack" (SpartanXGeneral, Creator Store), só a parte visual e sem os scripts dele.
-- Mudou uma cor ou o contorno aqui, todas as janelas acompanham.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage:WaitForChild("IFSul"):WaitForChild("Config"))

local UiKit = {}

local rgb = Color3.fromRGB
local WHITE = Color3.new(1, 1, 1)

UiKit.Font = Enum.Font.FredokaOne

UiKit.Colors = {
	Window = rgb(52, 92, 214),
	Outline = rgb(16, 18, 38),
	Text = WHITE,
	Soft = rgb(206, 218, 250), -- texto secundário
	Main = rgb(48, 156, 255),
	Good = rgb(74, 214, 92),
	Bad = rgb(255, 70, 84),
	Gold = rgb(255, 184, 28),
	Special = rgb(148, 88, 255),
	Orange = rgb(255, 130, 44),
	Teal = rgb(34, 206, 206),
	Slate = rgb(92, 116, 178),
	Well = rgb(33, 52, 119), -- área rebaixada dentro das janelas
	Dark = rgb(25, 37, 84), -- pílulas e barras vazias
}

UiKit.Icons = {
	Coin = Config.CoinIconAssetId,
	Shop = "rbxassetid://82702531536098",
	Goals = "rbxassetid://101898351030841",
	Speed = "rbxassetid://93231968890834",
	Map = "rbxassetid://71159256446538",
	Album = "rbxassetid://97629410614205",
	Lasso = "rbxassetid://107345746432813",
	Bag = "rbxassetid://113160993563399",
	Safe = "rbxassetid://124990431816505",
	Pin = "rbxassetid://95663748243868",
	Legend = "rbxassetid://13464738822",
	News = "rbxassetid://100822383229306",
	Rebirth = "rbxassetid://85824278593592",
	Trophy = "rbxassetid://118495685195424",
	Lock = "rbxassetid://104072252623210",
	Globe = "rbxassetid://131723927591789",
	Center = "rbxassetid://77685586438234",
	Trail = "rbxassetid://104685763320595",
	Arrow = "rbxassetid://16704091749", -- aponta para cima
}

-- ===================== Tamanho de tela =====================

-- Celular deitado: layout próprio, com os botões em fileira
function UiKit.IsShort(size: Vector2): boolean
	return size.Y < 480
end

-- As telas são desenhadas para uma área de 1000 x 750 (ou 680 x 330 no celular) e crescem ou encolhem daí.
function UiKit.ScaleFor(size: Vector2): number
	if size.X < 10 or size.Y < 10 then
		return 1
	elseif UiKit.IsShort(size) then
		return math.clamp(math.min(size.X / 680, size.Y / 330), 0.85, 1.25)
	end
	local ratio = math.min(size.X / 1000, size.Y / 750)
	return if ratio > 1 then math.min(1 + (ratio - 1) * 0.85, 3) else math.max(ratio, 0.8)
end

-- Lado de um botão de toque (Offset) para nunca passar de 44 px reais para menos nas telas baixas
function UiKit.TouchSize(scale: number): number
	return math.max(45, math.ceil(44 / scale))
end

-- Escala da tela onde o objeto está; divida medidas Absolute* por ela antes de usar em Offset
function UiKit.ScaleOf(object: Instance): number
	local layer = object:FindFirstAncestorWhichIsA("LayerCollector")
	return if layer then UiKit.ScaleFor(layer.AbsoluteSize) else 1
end

-- Escala um ScreenGui inteiro. Todo Offset dentro dele passa a valer na área de desenho (UiKit.View).
function UiKit.AutoScale(gui: ScreenGui)
	local scale = Instance.new("UIScale")
	scale.Parent = gui
	local function fit()
		scale.Scale = UiKit.ScaleFor(gui.AbsoluteSize)
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	fit()
end

function UiKit.View(gui: ScreenGui): Vector2
	return gui.AbsoluteSize / UiKit.ScaleFor(gui.AbsoluteSize)
end

-- Amplia o conteúdo mantendo o lugar ocupado: a parte em Scale do tamanho é compensada
function UiKit.Zoom(object: GuiObject, scale: number, size: UDim2)
	local zoom = object:FindFirstChildOfClass("UIScale") or Instance.new("UIScale")
	zoom.Scale = scale
	zoom.Parent = object
	object.Size = UDim2.new(size.X.Scale / scale, size.X.Offset, size.Y.Scale / scale, size.Y.Offset)
end

-- ===================== Peças =====================

function UiKit.Image(parent: Instance, icon: string, size: UDim2, position: UDim2): ImageLabel
	local image = Instance.new("ImageLabel")
	image.Name = "Icon"
	image.BackgroundTransparency = 1
	image.ScaleType = Enum.ScaleType.Fit
	image.Image = icon
	image.Size = size
	image.Position = position
	image.Parent = parent
	return image
end

-- Grade que ocupa a largura toda: tantas colunas quantas couberem, esticadas para não sobrar espaço dos lados
function UiKit.FillGrid(area: ScrollingFrame, layout: UIGridLayout, minWidth: number, height: number, shortHeight: number?)
	local function fit()
		local layer = area:FindFirstAncestorWhichIsA("LayerCollector")
		local tall = if shortHeight and layer and UiKit.IsShort(layer.AbsoluteSize) then shortHeight else height
		local gap = layout.CellPadding.X.Offset
		local width = area.AbsoluteWindowSize.X / UiKit.ScaleOf(area) - 14 -- folga para contorno e barra de rolagem
		if width > minWidth then
			local columns = (width + gap) // (minWidth + gap)
			layout.CellSize = UDim2.fromOffset(math.floor((width - gap * (columns - 1)) / columns), tall)
		end
	end
	area:GetPropertyChangedSignal("AbsoluteWindowSize"):Connect(fit)
	fit()
end

-- Ícone centralizado, em fração do tamanho do pai
function UiKit.CenterIcon(parent: Instance, icon: string, fraction: number): ImageLabel
	local image = UiKit.Image(parent, icon, UDim2.fromScale(fraction, fraction), UDim2.fromScale(0.5, 0.5))
	image.AnchorPoint = Vector2.new(0.5, 0.5)
	return image
end

function UiKit.Shade(color: Color3, amount: number): Color3
	return color:Lerp(if amount < 0 then Color3.new() else WHITE, math.abs(amount))
end

function UiKit.Corner(parent: Instance, radius: number): UICorner
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
	return c
end

function UiKit.Outline(parent: Instance, thickness: number, color: Color3?): UIStroke
	local s = Instance.new("UIStroke")
	s.Name = "Outline"
	s.Thickness = thickness
	s.Color = color or UiKit.Colors.Outline
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
	return s
end

-- Contorno escuro das letras, a marca desse estilo
function UiKit.TextOutline(label: Instance, thickness: number): UIStroke
	local s = Instance.new("UIStroke")
	s.Name = "TextOutline"
	s.Thickness = thickness
	s.Color = UiKit.Colors.Outline
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	s.Parent = label
	return s
end

-- Dá volume a qualquer botão ou painel sem mexer no texto nem na cor dele: cantos, contorno e a borda
-- inferior mais escura. O código continua mudando só BackgroundColor3.
function UiKit.Skin(object: GuiObject, radius: number, outline: number, lip: number)
	UiKit.Corner(object, radius)
	UiKit.Outline(object, outline)
	object.BorderSizePixel = 0
	local gradient = Instance.new("UIGradient")
	gradient.Rotation = 90
	gradient.Parent = object
	local function refresh()
		local edge = math.clamp(1 - lip * UiKit.ScaleOf(object) / math.max(1, object.AbsoluteSize.Y), 0.5, 0.995)
		gradient.Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, WHITE),
			ColorSequenceKeypoint.new(edge - 0.002, rgb(226, 226, 238)),
			ColorSequenceKeypoint.new(edge, rgb(142, 142, 156)),
			ColorSequenceKeypoint.new(1, rgb(142, 142, 156)),
		})
	end
	object:GetPropertyChangedSignal("AbsoluteSize"):Connect(refresh)
	refresh()
end

-- Brilho na metade de cima
function UiKit.Shine(parent: GuiObject, radius: number)
	local shine = Instance.new("Frame")
	shine.Name = "Shine"
	shine.Size = UDim2.new(1, -8, 0.4, 0)
	shine.Position = UDim2.fromOffset(4, 4)
	shine.BackgroundColor3 = WHITE
	shine.ZIndex = 0
	shine.Parent = parent
	UiKit.Corner(shine, math.max(2, radius - 4))
	local gradient = Instance.new("UIGradient")
	gradient.Rotation = 90
	gradient.Transparency = NumberSequence.new(0.62, 0.9)
	gradient.Parent = shine
end

-- Texto solto com contorno
function UiKit.Label(parent: Instance, text: string, size: number, color: Color3?): TextLabel
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Font = UiKit.Font
	label.TextSize = size
	label.TextColor3 = color or UiKit.Colors.Text
	label.Text = text
	label.Parent = parent
	UiKit.TextOutline(label, math.clamp(size / 10, 1, 4))
	return label
end

-- Encolhe a letra em vez de cortar o texto com reticências
function UiKit.Fit(label: TextLabel, maxSize: number, minSize: number)
	label.TextTruncate = Enum.TextTruncate.AtEnd
	label.TextScaled = true
	local limit = label:FindFirstChildOfClass("UITextSizeConstraint") or Instance.new("UITextSizeConstraint")
	limit.MaxTextSize = maxSize
	limit.MinTextSize = minSize
	limit.Parent = label
end

-- Botão comum: o contorno das letras cresce com o tamanho delas
function UiKit.Button(parent: Instance, text: string, color: Color3, textSize: number): TextButton
	local button = Instance.new("TextButton")
	button.BackgroundColor3 = color
	button.Font = UiKit.Font
	button.TextSize = textSize
	button.TextColor3 = WHITE
	button.Text = text
	button.Parent = parent
	UiKit.Skin(button, 10, 2.5, 4)
	UiKit.TextOutline(button, math.clamp(textSize / 10, 1, 4))
	return button
end

-- Ícone e texto lado a lado, centralizados no pai (preço, prêmio, valor da captura)
function UiKit.IconText(parent: Instance, icon: string, text: string, size: number, color: Color3?): (Frame, TextLabel)
	local row = Instance.new("Frame")
	row.Name = "IconText"
	row.BackgroundTransparency = 1
	row.Size = UDim2.fromScale(1, 1)
	row.Parent = parent
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 5)
	layout.Parent = row
	UiKit.Image(row, icon, UDim2.fromOffset(size * 1.3, size * 1.3), UDim2.new()).LayoutOrder = 1
	local label = UiKit.Label(row, text, size, color)
	label.LayoutOrder = 2
	label.AutomaticSize = Enum.AutomaticSize.X
	label.Size = UDim2.new(0, 0, 1, 0)
	return row, label
end

-- Tecla do atalho no canto do botão: letra no teclado, desenho do botão no controle, nada no toque
function UiKit.KeyHint(button: GuiObject, key: Enum.KeyCode, pad: Enum.KeyCode)
	local tag = Instance.new("Frame")
	tag.Name = "KeyHint"
	tag.AnchorPoint = Vector2.new(0.5, 0.5)
	tag.Position = UDim2.fromOffset(6, 6)
	tag.Size = UDim2.fromOffset(20, 20)
	tag.BackgroundColor3 = WHITE
	tag.ZIndex = 4
	tag.Parent = button
	UiKit.Corner(tag, 6)
	UiKit.Outline(tag, 2)
	local letter = Instance.new("TextLabel")
	letter.BackgroundTransparency = 1
	letter.Size = UDim2.fromScale(1, 1)
	letter.Font = UiKit.Font
	letter.TextSize = 14
	letter.TextColor3 = UiKit.Colors.Outline
	letter.Text = key.Name
	letter.Parent = tag
	local image = UiKit.CenterIcon(tag, "", 0.86)
	local function refresh()
		local preferred = UserInputService.PreferredInput
		local gamepad = preferred == Enum.PreferredInput.Gamepad
		tag.Visible = preferred ~= Enum.PreferredInput.Touch
		tag.BackgroundColor3 = if gamepad then UiKit.Colors.Outline else WHITE
		tag.Size = UDim2.fromOffset(if gamepad then 30 else 20, if gamepad then 30 else 20)
		letter.Visible = not gamepad
		image.Visible = gamepad
		if gamepad then
			image.Image = UserInputService:GetImageForKeyCode(pad)
		end
	end
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(refresh)
	refresh()
end

-- Anel dourado pulsando em volta de um botão: "é aqui". Some junto com o que for devolvido (Destroy).
function UiKit.PulseRing(target: GuiObject, radius: number): Frame
	local ring = Instance.new("Frame")
	ring.Name = "PulseRing"
	ring.AnchorPoint = Vector2.new(0.5, 0.5)
	ring.Position = UDim2.fromScale(0.5, 0.5)
	ring.Size = UDim2.new(1, 4, 1, 4)
	ring.BackgroundTransparency = 1
	ring.ZIndex = 6
	ring.Parent = target
	UiKit.Corner(ring, radius + 2)
	local stroke = Instance.new("UIStroke")
	stroke.Color = UiKit.Colors.Gold
	stroke.Thickness = 4
	stroke.Parent = ring
	TweenService:Create(stroke, TweenInfo.new(0.55, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), { Transparency = 0.75 }):Play()
	return ring
end

-- Botão quadrado do menu lateral: ícone saindo por cima e o nome embaixo. O tamanho vem do UIGridLayout.
function UiKit.MenuButton(parent: Instance, name: string, text: string, color: Color3, icon: string, order: number): TextButton
	local button = Instance.new("TextButton")
	button.Name = name
	button.LayoutOrder = order
	button.BackgroundColor3 = color
	button.Text = ""
	button.Parent = parent
	UiKit.Skin(button, 14, 3, 5)
	UiKit.Shine(button, 14)
	local image = UiKit.CenterIcon(button, icon, 0.8)
	image.Position = UDim2.fromScale(0.5, 0.36)
	local label = UiKit.Label(button, text, 18)
	label.Name = "Label"
	label.AnchorPoint = Vector2.new(0.5, 1)
	label.Position = UDim2.new(0.5, 0, 1, -5)
	label.Size = UDim2.new(1, 0, 0.32, 0)
	label.ZIndex = 2
	local function refresh()
		label.TextSize = math.clamp(math.round(button.AbsoluteSize.Y / UiKit.ScaleOf(button) * 0.26), 11, 24)
	end
	button:GetPropertyChangedSignal("AbsoluteSize"):Connect(refresh)
	refresh()
	return button
end

-- Barra de progresso; devolve o preenchimento (Size em escala) e o texto
function UiKit.Bar(parent: Instance, color: Color3, textSize: number): (Frame, Frame, TextLabel)
	local bar = Instance.new("Frame")
	bar.BackgroundColor3 = UiKit.Colors.Dark
	bar.BorderSizePixel = 0
	bar.Parent = parent
	UiKit.Corner(bar, 100)
	UiKit.Outline(bar, 2.5)
	local fill = Instance.new("Frame")
	fill.BackgroundColor3 = color
	fill.BorderSizePixel = 0
	fill.Size = UDim2.fromScale(0, 1)
	fill.Parent = bar
	UiKit.Corner(fill, 100)
	local gradient = Instance.new("UIGradient")
	gradient.Rotation = 90
	gradient.Color = ColorSequence.new(WHITE, rgb(206, 206, 220))
	gradient.Parent = fill
	local label = UiKit.Label(bar, "", textSize)
	label.Size = UDim2.fromScale(1, 1)
	label.ZIndex = 2
	return bar, fill, label
end

export type Window = {
	backdrop: TextButton,
	panel: TextButton,
	header: Frame,
	title: TextLabel,
	close: TextButton,
	content: Frame, -- área rebaixada: o conteúdo vai aqui
}

-- Escurece a tela inteira, inclusive a faixa ao lado do recorte dos celulares
function UiKit.DimScreen(backdrop: GuiObject, transparency: number)
	backdrop.BackgroundTransparency = 1
	local shade = Instance.new("Frame")
	shade.Name = "Shade"
	shade.AnchorPoint = Vector2.new(0.5, 0.5)
	shade.Position = UDim2.fromScale(0.5, 0.5)
	shade.Size = UDim2.new(1, 600, 1, 600)
	shade.BackgroundColor3 = Color3.new()
	shade.BackgroundTransparency = transparency
	shade.BorderSizePixel = 0
	shade.ZIndex = 0
	shade.Parent = backdrop
end

-- Janela completa: fundo escurecido, moldura, faixa de título saliente, ícone, botão X e área de conteúdo.
-- O nome do fundo termina em "Backdrop" para o CampusHUD saber que há uma janela aberta.
function UiKit.Window(parent: ScreenGui, name: string, title: string, color: Color3, icon: string?, maxSize: Vector2): Window
	local backdrop = Instance.new("TextButton")
	backdrop.Name = name .. "Backdrop"
	backdrop.Size = UDim2.fromScale(1, 1)
	UiKit.DimScreen(backdrop, 0.5)
	backdrop.Text = ""
	backdrop.AutoButtonColor = false
	backdrop.Selectable = false
	backdrop.Visible = false
	backdrop.ZIndex = 20
	backdrop.Parent = parent

	local panel = Instance.new("TextButton") -- botão para o clique dentro da janela não fechá-la
	panel.Name = name
	panel.Text = ""
	panel.AutoButtonColor = false
	panel.Selectable = false
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.BackgroundColor3 = UiKit.Colors.Window
	panel.Parent = backdrop
	UiKit.Skin(panel, 18, 5, 8)
	local panelScale = Instance.new("UIScale")
	panelScale.Parent = panel

	local header = Instance.new("Frame")
	header.Name = "Header"
	header.BackgroundColor3 = color
	header.ZIndex = 3
	header.Parent = panel
	UiKit.Skin(header, 16, 5, 7)
	UiKit.Shine(header, 16)

	local titleLabel = UiKit.Label(header, title, 34)
	titleLabel.Name = "Title"
	titleLabel.TextXAlignment = Enum.TextXAlignment.Left
	titleLabel.TextTruncate = Enum.TextTruncate.AtEnd

	local image: ImageLabel? = nil
	if icon then
		local i = UiKit.Image(header, icon, UDim2.new(), UDim2.new())
		i.Name = "TitleIcon"
		i.ZIndex = 2
		image = i
	end

	local close = UiKit.Button(header, "X", UiKit.Colors.Bad, 24)
	close.Name = "CloseButton"
	close.AnchorPoint = Vector2.new(1, 0.5)
	close.ZIndex = 3

	local content = Instance.new("Frame")
	content.Name = "Content"
	content.BackgroundColor3 = UiKit.Colors.Well
	content.BorderSizePixel = 0
	content.Parent = panel
	UiKit.Corner(content, 12)
	UiKit.Outline(content, 2.5)

	local function fit()
		local short = UiKit.IsShort(parent.AbsoluteSize)
		local view = UiKit.View(parent)
		local scale = UiKit.ScaleFor(parent.AbsoluteSize)
		panelScale.Scale = scale
		local bar = if short then 44 else 62
		local iconSize = if short then 58 else 92
		local room = if short then Vector2.new(view.X * 0.94 - 16, view.Y - 34) else Vector2.new(view.X * 0.9, view.Y * 0.84)
		panel.Size = UDim2.fromOffset(math.min(room.X, maxSize.X), math.min(room.Y, maxSize.Y))
		panel.Position = UDim2.new(0.5, 0, 0.5, (if short then 9 else 16) * scale)
		header.Position = UDim2.fromOffset(-10, if short then -12 else -22)
		header.Size = UDim2.new(1, 20, 0, bar)
		local left = if image then iconSize + 4 else 20
		titleLabel.Position = UDim2.fromOffset(left, 0)
		titleLabel.Size = UDim2.new(1, -left - bar - 6, 1, -6)
		titleLabel.TextSize = if short then 24 else 34
		if image then
			image.Size = UDim2.fromOffset(iconSize, iconSize)
			image.Position = UDim2.new(0, -8, 0.5, -iconSize * 0.62)
		end
		close.Size = UDim2.fromOffset(bar - 14, bar - 14)
		close.Position = UDim2.new(1, -8, 0.5, -3)
		local top = if short then 40 else 50
		content.Position = UDim2.fromOffset(12, top)
		content.Size = UDim2.new(1, -24, 1, -top - 20)
	end
	parent:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	fit()

	return { backdrop = backdrop, panel = panel, header = header, title = titleLabel, close = close, content = content }
end

return UiKit
