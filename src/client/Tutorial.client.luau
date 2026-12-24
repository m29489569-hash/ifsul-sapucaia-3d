--!strict
-- Cartão do tutorial: mostra o passo atual (atributo Tutorial), aponta o botão certo do menu e permite pular.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local TutorialSteps = require(IFSulFolder:WaitForChild("TutorialSteps"))
local LassoHud = require(script.Parent:WaitForChild("LassoHud"))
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
local title = UiKit.Label(card, "", 18, UiKit.Colors.Text)
title.TextXAlignment = Enum.TextXAlignment.Left
local text = UiKit.Label(card, "", 14, UiKit.Colors.Soft)
text.TextXAlignment = Enum.TextXAlignment.Left
text.TextWrapped = true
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
	title.Visible = not short
	title.Position = UDim2.fromOffset(box + 16, 6)
	title.Size = UDim2.new(1, -box - 92, 0, 20)
	text.Position = UDim2.fromOffset(box + 14, if short then 1 else 26)
	text.Size = UDim2.new(1, -box - (if short then 78 else 92), 0, if short then 38 else 32)
	UiKit.Fit(text, if short then 13 else 14, 9)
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

local function message(id: string): string
	local input = UserInputService.PreferredInput
	local touch = input == Enum.PreferredInput.Touch
	local pad = input == Enum.PreferredInput.Gamepad
	if id == "run" then
		local how = if touch then "o direcional ou o botão AUTO" elseif pad then "o analógico ou L1" else "W A S D, ou R para correr sozinho"
		return string.format("Use %s. Quanto mais você corre, mais rápido fica!", how)
	elseif id == "catch" then
		local how = if touch then "Segure LAÇAR" elseif pad then "Segure R2" else "Segure o clique"
		return string.format("Siga a seta até uma criatura. %s, solte no verde e depois segure para puxar.", how)
	elseif id == "bank" then
		return if player:GetAttribute("Cargo") ~= nil
			then "Siga a seta da mochila até uma zona segura. Só lá a captura vira moedas."
			else "Sua captura se foi! Lace outra e leve até uma zona segura."
	elseif id == "buy" then
		return "Abra a Loja e compre o Tênis de Feira, na aba Tênis: você treina mais rápido."
	end
	return "Abra as Metas: missões todo dia e o renascimento, que deixa você mais forte."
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
		return
	end
	badgeText.Text = string.format("%d/%d", index, #TutorialSteps.List)
	title.Text = step.title
	local have = player:GetAttribute("TutorialHave")
	text.Text = message(step.id)
	if step.id == "run" and typeof(have) == "number" and have > 0 then
		title.Text = string.format("%s  %d / %d m", step.title, have, step.goal)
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
