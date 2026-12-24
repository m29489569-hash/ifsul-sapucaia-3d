--!strict
-- Cartão do tutorial: mostra o passo atual (atributo Tutorial), aponta o botão certo do menu e permite pular.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local TutorialSteps = require(IFSulFolder:WaitForChild("TutorialSteps"))
local LassoHud = require(script.Parent:WaitForChild("LassoHud"))
local RunState = require(script.Parent:WaitForChild("RunState"))
local UiKit = require(script.Parent:WaitForChild("UiKit"))

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local actionRE = IFSulFolder:WaitForChild("Remotes"):WaitForChild("TutorialAction") :: RemoteEvent
local gui = LassoHud.Gui :: ScreenGui

-- ===================== Cartão =====================

local card = Instance.new("Frame")
card.Name = "TutorialCard"
card.BackgroundColor3 = UiKit.Colors.Window
card.Visible = false
card.Parent = gui
UiKit.Skin(card, 14, 3, 4)
local badge = Instance.new("Frame")
badge.BackgroundColor3 = UiKit.Colors.Gold
badge.Parent = card
UiKit.Corner(badge, 10)
UiKit.Outline(badge, 2)
local badgeText = UiKit.Label(badge, "", 16)
badgeText.Size = UDim2.fromScale(1, 1)
local glyph = UiKit.CenterIcon(badge, "", 0.86) -- botão do controle
glyph.Visible = false
local title = UiKit.Label(card, "", 18, UiKit.Colors.Text)
title.TextXAlignment = Enum.TextXAlignment.Left
local text = UiKit.Label(card, "", 14, UiKit.Colors.Soft)
text.TextXAlignment = Enum.TextXAlignment.Left
local skip = UiKit.Button(card, "Pular", UiKit.Colors.Slate, 14)
skip.Name = "Skip"
skip.AnchorPoint = Vector2.new(1, 0.5)

local function fit()
	local short = UiKit.IsShort(gui.AbsoluteSize)
	card.AnchorPoint = Vector2.new(if short then 1 else 0.5, 0)
	card.Position = if short then UDim2.new(1, -10, 0, 61) else UDim2.new(0.5, 0, 0, 74)
	card.Size = if short then UDim2.fromOffset(330, 44) else UDim2.fromOffset(440, 64)
	local box = if short then 32 else 46
	badge.Position = UDim2.fromOffset(6, if short then 4 else 7)
	badge.Size = UDim2.fromOffset(box, box)
	local width = UDim2.new(1, -box - (if short then 78 else 92), 0, if short then 19 else 24)
	title.Position = UDim2.fromOffset(box + 14, if short then 2 else 6)
	title.Size = width
	UiKit.Fit(title, if short then 15 else 19, 11)
	text.Position = UDim2.fromOffset(box + 14, if short then 20 else 30)
	text.Size = width
	UiKit.Fit(text, if short then 14 else 17, 11)
	skip.Position = UDim2.new(1, -8, 0.5, -2)
	skip.Size = UDim2.fromOffset(if short then 52 else 62, if short then 28 else 34)
end
gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
fit()
skip.Activated:Connect(function()
	actionRE:FireServer("skip")
end)

-- ===================== Seta que aponta um botão do menu =====================

-- Camada própria, por cima do menu: encosta no botão certo pelo lado (ou por baixo, no celular)
local pointerGui = Instance.new("ScreenGui")
pointerGui.Name = "TutorialPointerHUD"
pointerGui.ResetOnSpawn = false
pointerGui.IgnoreGuiInset = true
pointerGui.DisplayOrder = 60
pointerGui.Parent = playerGui
local pointer = UiKit.Image(pointerGui, UiKit.Icons.Arrow, UDim2.fromOffset(46, 46), UDim2.new())
pointer.Name = "TutorialPointer"
pointer.AnchorPoint = Vector2.new(0.5, 0.5)
pointer.ImageColor3 = UiKit.Colors.Gold
pointer.Active = false
pointer.Visible = false
local pointed: GuiObject? = nil

local function pointAt(buttonName: string?)
	local hud = playerGui:FindFirstChild("IFSulHUD")
	local menu = if hud then hud:FindFirstChild("Menu", true) else nil
	local button = if menu and buttonName then menu:FindFirstChild(buttonName) else nil
	pointed = if button and button:IsA("GuiObject") then button else nil
end

local function placePointer(now: number)
	local button = pointed
	local menu = if button then button.Parent else nil
	local hud = if menu then menu.Parent else nil
	pointer.Visible = hud ~= nil and hud:IsA("GuiObject") and hud.Visible and card.Visible -- some com o menu
	if not button or not pointer.Visible or not menu or not menu:IsA("GuiObject") then
		return
	end
	local swing = 6 * math.sin(now * 6)
	local scale = UiKit.ScaleFor(gui.AbsoluteSize)
	local center = button.AbsolutePosition + button.AbsoluteSize / 2
	local place: Vector2
	if UiKit.IsShort(gui.AbsoluteSize) then
		place = Vector2.new(center.X, menu.AbsolutePosition.Y + menu.AbsoluteSize.Y) + Vector2.new(0, 30 + swing) * scale
		pointer.Rotation = 0
	else
		place = Vector2.new(button.AbsolutePosition.X + button.AbsoluteSize.X, center.Y) + Vector2.new(20 + swing, 0) * scale
		pointer.Rotation = -90
	end
	place -= pointerGui.AbsolutePosition
	pointer.Size = UDim2.fromOffset(46 * scale, 46 * scale)
	pointer.Position = UDim2.fromOffset(place.X, place.Y)
end

-- ===================== Passos =====================

-- Uma ação curta por vez, no formato do aparelho em uso. No controle, o botão certo aparece desenhado no
-- quadro da esquerda; no toque, o botão da tela ganha um anel.
local function message(id: string): (string, Enum.KeyCode?, string?)
	local input = UserInputService.PreferredInput
	local touch = input == Enum.PreferredInput.Touch
	local pad = input == Enum.PreferredInput.Gamepad
	if id == "run" then
		if touch then
			return "Arraste o direcional ou toque AUTO", nil, "AutoButton"
		elseif pad then
			return "Analógico, ou este botão: AUTO", Enum.KeyCode.ButtonL1
		end
		return "W A S D, ou R para correr sozinho"
	elseif id == "catch" or (id == "bank" and player:GetAttribute("Cargo") == nil) then
		if not RunState.aiming then
			return if id == "bank" then "Ela fugiu! Siga a seta até outra" else "Siga a seta até uma criatura"
		elseif touch then
			return "Segure LAÇAR e solte no verde", nil, "LassoButton"
		elseif pad then
			return "Segure e solte no verde", Enum.KeyCode.ButtonR2
		end
		return "Segure o clique e solte no verde"
	elseif id == "bank" then
		return "Siga o rastro até a zona segura"
	elseif id == "buy" then
		return "Abra a Loja: ele acelera seu treino"
	end
	return "Abra: tem prêmio todo dia"
end

local ring: Frame? = nil
local ringed: string? = nil
local function ringOn(name: string?)
	if name == ringed and (not ring or ring.Parent) then
		return
	end
	if ring then
		ring:Destroy()
		ring = nil
	end
	ringed = name
	local layer = playerGui:FindFirstChild(if name == "AutoButton" then "LacoSpeedHUD" else "LacoHUD")
	local button = if name and layer then layer:FindFirstChild(name) else nil
	if button and button:IsA("GuiObject") then
		ring = UiKit.PulseRing(button, 60)
	end
end

local shownStep = 0
local function refresh()
	local value = player:GetAttribute("Tutorial")
	local index = if typeof(value) == "number" then value else 0
	local step = TutorialSteps.List[index]
	local busy = player:GetAttribute("Lassoing") == true or LassoHud.IsCatchOpen()
	card.Visible = step ~= nil and not busy
	LassoHud.SetTutorial(step ~= nil)
	if index ~= shownStep then
		shownStep = index
		pointAt(if not step then nil elseif step.id == "buy" then "ShopButton" elseif step.id == "goals" then "GoalsButton" else nil)
	end
	if not step then
		ringOn(nil)
		return
	end
	local words, key, control = message(step.id)
	text.Text = words
	ringOn(if card.Visible then control else nil)
	badgeText.Text = string.format("%d/%d", index, #TutorialSteps.List)
	badgeText.Visible = key == nil
	glyph.Visible = key ~= nil
	if key then
		glyph.Image = UserInputService:GetImageForKeyCode(key)
	end
	title.Text = step.title
	if step.id == "run" then
		local have = player:GetAttribute("TutorialHave")
		title.Text = string.format("%s  %d / %d m", step.title, if typeof(have) == "number" then have else 0, step.goal)
	end
end

local nextRefresh = 0
RunService.Heartbeat:Connect(function()
	local now = os.clock()
	placePointer(now)
	if now >= nextRefresh then
		nextRefresh = now + 0.2
		refresh()
	end
end)

-- O passo das Metas termina quando a janela é aberta
task.spawn(function()
	local backdrop = playerGui:WaitForChild("IFSulHUD"):WaitForChild("GoalsBackdrop") :: GuiObject
	backdrop:GetPropertyChangedSignal("Visible"):Connect(function()
		local step = TutorialSteps.List[shownStep]
		if backdrop.Visible and step and step.id == "goals" then
			actionRE:FireServer("goals")
		end
	end)
end)
