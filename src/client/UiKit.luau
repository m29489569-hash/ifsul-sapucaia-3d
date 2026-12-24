--!strict
-- Tema de todas as telas: cores, fonte e peças no estilo dos simuladores do Roblox.
-- Adaptado do "Free Simulator UI Pack" (SpartanXGeneral, Creator Store), só a parte visual e sem os scripts dele.
-- Mudou uma cor ou o contorno aqui, todas as janelas acompanham.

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
	Shop = "rbxassetid://76720644830511",
	Goals = "rbxassetid://134875451510632",
	Speed = "rbxassetid://77099939842530",
	Map = "rbxassetid://71159256446538",
	Album = "rbxassetid://97629410614205",
}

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
		local edge = math.clamp(1 - lip / math.max(1, object.AbsoluteSize.Y), 0.5, 0.995)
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
	local image = Instance.new("ImageLabel")
	image.Name = "Icon"
	image.AnchorPoint = Vector2.new(0.5, 0.5)
	image.Position = UDim2.fromScale(0.5, 0.36)
	image.Size = UDim2.fromScale(0.84, 0.84)
	image.BackgroundTransparency = 1
	image.ScaleType = Enum.ScaleType.Fit
	image.Image = icon
	image.Parent = button
	local label = UiKit.Label(button, text, 18)
	label.Name = "Label"
	label.AnchorPoint = Vector2.new(0.5, 1)
	label.Position = UDim2.new(0.5, 0, 1, -5)
	label.Size = UDim2.new(1, 0, 0.32, 0)
	label.ZIndex = 2
	local function refresh()
		label.TextSize = math.clamp(math.round(button.AbsoluteSize.Y * 0.26), 11, 24)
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

-- Janela completa: fundo escurecido, moldura, faixa de título saliente, ícone, botão X e área de conteúdo.
-- O nome do fundo termina em "Backdrop" para o CampusHUD saber que há uma janela aberta.
function UiKit.Window(parent: ScreenGui, name: string, title: string, color: Color3, icon: string?, maxSize: Vector2): Window
	local backdrop = Instance.new("TextButton")
	backdrop.Name = name .. "Backdrop"
	backdrop.Size = UDim2.fromScale(1, 1)
	backdrop.BackgroundColor3 = Color3.new()
	backdrop.BackgroundTransparency = 0.5
	backdrop.BorderSizePixel = 0
	backdrop.Text = ""
	backdrop.AutoButtonColor = false
	backdrop.Visible = false
	backdrop.ZIndex = 20
	backdrop.Parent = parent

	local panel = Instance.new("TextButton") -- botão para o clique dentro da janela não fechá-la
	panel.Name = name
	panel.Text = ""
	panel.AutoButtonColor = false
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.BackgroundColor3 = UiKit.Colors.Window
	panel.Parent = backdrop
	UiKit.Skin(panel, 18, 5, 8)
	local limit = Instance.new("UISizeConstraint")
	limit.MaxSize = maxSize
	limit.Parent = panel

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
		local i = Instance.new("ImageLabel")
		i.Name = "TitleIcon"
		i.BackgroundTransparency = 1
		i.ScaleType = Enum.ScaleType.Fit
		i.Image = icon
		i.ZIndex = 2
		i.Parent = header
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
		local short = parent.AbsoluteSize.Y < 480
		local bar = if short then 44 else 62
		local iconSize = if short then 58 else 92
		panel.Size = if short then UDim2.new(0.94, -16, 1, -34) else UDim2.fromScale(0.9, 0.84)
		panel.Position = UDim2.new(0.5, 0, 0.5, if short then 9 else 16)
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
