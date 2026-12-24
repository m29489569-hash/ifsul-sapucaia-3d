--!strict
-- Interface do laço: radar, barra de força, painel de disputa, avisos e tela de captura.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local CreatureCatalog = require(IFSulFolder:WaitForChild("CreatureCatalog"))
local Mutations = require(IFSulFolder:WaitForChild("Mutations"))
local SpeedCurve = require(IFSulFolder:WaitForChild("SpeedCurve"))
local LassoMath = require(IFSulFolder:WaitForChild("LassoMath"))
local CreatureModels = require(script.Parent:WaitForChild("CreatureModels"))
local UiKit = require(script.Parent:WaitForChild("UiKit"))

local LassoHud = {}

local DARK = UiKit.Colors.Dark
local GREEN = UiKit.Colors.Good
local YELLOW = Color3.fromRGB(255, 212, 60)
local RED = UiKit.Colors.Bad
local BLUE = UiKit.Colors.Main

local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")

local function corner(parent: Instance, radius: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
end

local function frame(parent: Instance, size: UDim2, position: UDim2, color: Color3, transparency: number?): Frame
	local f = Instance.new("Frame")
	f.Size = size
	f.Position = position
	f.BackgroundColor3 = color
	f.BackgroundTransparency = transparency or 0
	f.BorderSizePixel = 0
	f.Parent = parent
	return f
end

local function label(parent: Instance, size: UDim2, position: UDim2, textSize: number): TextLabel
	local l = UiKit.Label(parent, "", textSize)
	l.Size = size
	l.Position = position
	return l
end

local old = playerGui:FindFirstChild("LacoHUD")
if old then
	old:Destroy()
end
local gui = Instance.new("ScreenGui")
gui.Name = "LacoHUD"
gui.ResetOnSpawn = false
gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.DisplayOrder = 1
gui.Parent = playerGui
UiKit.AutoScale(gui)
LassoHud.Gui = gui

-- ===================== Radar =====================

local radar = frame(gui, UDim2.fromOffset(290, 52), UDim2.new(0.5, 0, 0, 12), DARK)
radar.AnchorPoint = Vector2.new(0.5, 0)
radar.Visible = false
UiKit.Skin(radar, 14, 3, 4)
-- Quadro da seta, na cor da raridade
local arrowBox = frame(radar, UDim2.fromOffset(38, 38), UDim2.fromOffset(6, 5), BLUE)
corner(arrowBox, 10)
UiKit.Outline(arrowBox, 2)
local arrow = UiKit.CenterIcon(arrowBox, UiKit.Icons.Arrow, 0.8)
local radarName = label(radar, UDim2.new(1, -60, 0, 22), UDim2.fromOffset(52, 5), 18)
radarName.TextXAlignment = Enum.TextXAlignment.Left
UiKit.Fit(radarName, 18, 12)
local radarInfo = label(radar, UDim2.new(1, -60, 0, 18), UDim2.fromOffset(52, 26), 14)
radarInfo.TextXAlignment = Enum.TextXAlignment.Left
UiKit.Fit(radarInfo, 14, 10)

local hint = label(gui, UDim2.new(1, -40, 0, 24), UDim2.new(0.5, 0, 0, 66), 17)
hint.AnchorPoint = Vector2.new(0.5, 0)

function LassoHud.SetRadar(name: string?, rarity: string?, info: string?, angle: number?)
	radar.Visible = name ~= nil
	if name and rarity then
		local color = CreatureCatalog.RarityColors[rarity]
		arrowBox.BackgroundColor3 = color
		arrow.Rotation = math.deg(angle or 0)
		radarName.Text = name
		radarName.TextColor3 = color
		radarInfo.Text = info or ""
	end
end

function LassoHud.SetHint(message: string)
	hint.Text = message
end

-- ===================== Botão de toque =====================

local lassoButton = Instance.new("TextButton")
lassoButton.Name = "LassoButton"
lassoButton.AnchorPoint = Vector2.new(1, 1)
lassoButton.Size = UDim2.fromOffset(92, 92)
lassoButton.Position = UDim2.new(1, -120, 1, -96)
lassoButton.BackgroundColor3 = UiKit.Colors.Orange
lassoButton.Text = ""
lassoButton.Parent = gui
UiKit.Skin(lassoButton, 46, 3.5, 6)
UiKit.CenterIcon(lassoButton, UiKit.Icons.Lasso, 0.86)
local lassoText = label(lassoButton, UDim2.fromScale(1, 1), UDim2.new(), 21)
lassoText.Text = "LAÇAR"
LassoHud.Button = lassoButton
local function refreshTouch()
	lassoButton.Visible = UserInputService.PreferredInput == Enum.PreferredInput.Touch
end
UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(refreshTouch)
refreshTouch()

-- ===================== Barra de força =====================

local charge = frame(gui, UDim2.fromOffset(300, 24), UDim2.new(0.5, 0, 1, -128), DARK)
charge.AnchorPoint = Vector2.new(0.5, 1)
charge.Visible = false
corner(charge, 8)
UiKit.Outline(charge, 3)
local chargeZone = frame(charge, UDim2.fromScale(0.1, 1), UDim2.new(), GREEN, 0.35)
local chargeCore = frame(charge, UDim2.fromScale(0.1, 1), UDim2.new(), GREEN)
local chargeCursor = frame(charge, UDim2.new(0, 5, 1, 10), UDim2.fromOffset(0, -5), Color3.new(1, 1, 1))
chargeCursor.AnchorPoint = Vector2.new(0.5, 0)
corner(chargeCursor, 3)
UiKit.Outline(chargeCursor, 1.5)
local chargeText = label(charge, UDim2.new(1, 0, 0, 22), UDim2.fromOffset(0, -32), 19)

local function place(f: Frame, center: number, half: number)
	local lo = math.clamp(center - half, 0, 1)
	local hi = math.clamp(center + half, 0, 1)
	f.Position = UDim2.fromScale(lo, 0)
	f.Size = UDim2.fromScale(hi - lo, 1)
end

function LassoHud.SetCharge(power: number?, target: number?)
	charge.Visible = power ~= nil
	if power then
		chargeCursor.Position = UDim2.new(power, 0, 0, -5)
		chargeZone.Visible = target ~= nil
		chargeCore.Visible = target ~= nil
		if target then
			place(chargeZone, target, LassoMath.HIT_TOLERANCE)
			place(chargeCore, target, LassoMath.PERFECT_TOLERANCE)
			chargeText.Text = "Solte no verde!"
		else
			chargeText.Text = "Mire em uma criatura"
		end
	end
end

-- ===================== Disputa =====================

local fight = frame(gui, UDim2.fromOffset(400, 118), UDim2.new(0.5, 0, 0, 70), DARK)
fight.AnchorPoint = Vector2.new(0.5, 0)
fight.Visible = false
UiKit.Skin(fight, 16, 4, 5)
local fightScale = Instance.new("UIScale")
fightScale.Parent = fight
local fightName = label(fight, UDim2.new(1, -24, 0, 20), UDim2.fromOffset(12, 6), 19)
fightName.TextXAlignment = Enum.TextXAlignment.Left
UiKit.Fit(fightName, 19, 13)
local staminaBack = frame(fight, UDim2.new(1, -24, 0, 12), UDim2.fromOffset(12, 31), UiKit.Colors.Outline)
corner(staminaBack, 6)
UiKit.Outline(staminaBack, 2)
local staminaFill = frame(staminaBack, UDim2.fromScale(1, 1), UDim2.new(), BLUE)
corner(staminaFill, 5)
local tensionBack = frame(fight, UDim2.new(1, -24, 0, 26), UDim2.fromOffset(12, 52), UiKit.Colors.Outline)
corner(tensionBack, 6)
UiKit.Outline(tensionBack, 2.5)
local sweet = frame(
	tensionBack,
	UDim2.fromScale(LassoMath.SWEET_MAX - LassoMath.SWEET_MIN, 1),
	UDim2.fromScale(LassoMath.SWEET_MIN, 0),
	GREEN,
	0.55
)
sweet.ZIndex = 1
local danger = frame(tensionBack, UDim2.fromScale(1 - LassoMath.SWEET_MAX, 1), UDim2.fromScale(LassoMath.SWEET_MAX, 0), RED, 0.35)
danger.ZIndex = 1
local tensionCursor = frame(tensionBack, UDim2.new(0, 8, 1, 8), UDim2.fromOffset(0, -4), Color3.new(1, 1, 1))
tensionCursor.AnchorPoint = Vector2.new(0.5, 0)
tensionCursor.ZIndex = 3
corner(tensionCursor, 4)
UiKit.Outline(tensionCursor, 1.5)
local fightText = label(fight, UDim2.new(1, -24, 0, 24), UDim2.fromOffset(12, 84), 20)

function LassoHud.ShowFight(species: CreatureCatalog.Species?)
	fight.Visible = species ~= nil
	hint.Visible = species == nil
	if species then
		local color = CreatureCatalog.RarityColors[species.rarity]
		fightName.Text = species.name
		fightName.TextColor3 = color
	end
end

local function setTensionZone(sweetMin: number, sweetMax: number)
	sweet.Position = UDim2.fromScale(sweetMin, 0)
	sweet.Size = UDim2.fromScale(math.max(0.01, sweetMax - sweetMin), 1)
	danger.Position = UDim2.fromScale(sweetMax, 0)
	danger.Size = UDim2.fromScale(math.max(0, 1 - sweetMax), 1)
end

function LassoHud.UpdateFight(state: LassoMath.State, surgeIn: number, pulling: boolean, sweetMin: number?, sweetMax: number?)
	local lo = sweetMin or LassoMath.SWEET_MIN
	local hi = sweetMax or LassoMath.SWEET_MAX
	setTensionZone(lo, hi)
	staminaFill.Size = UDim2.fromScale(state.stamina, 1)
	tensionCursor.Position = UDim2.new(math.clamp(state.tension, 0, 1), 0, 0, -4)
	local message, color = "SEGURE para puxar", UiKit.Colors.Text
	if surgeIn <= 0 then
		message, color = "ARRANQUE! SOLTE!", RED
	elseif surgeIn <= LassoMath.SURGE_WARNING then
		message, color = "Vai arrancar...", YELLOW
	elseif state.tension > hi then
		message, color = "Solte um pouco!", RED
	elseif state.tension < 0.2 and not pulling then
		message, color = "Corda frouxa! Puxe!", YELLOW
	elseif pulling and state.tension >= lo then
		message, color = "Isso! Mantenha no verde", GREEN
	elseif pulling then
		message, color = "Puxando...", UiKit.Colors.Text
	end
	fightText.Text = message
	fightText.TextColor3 = color
	tensionCursor.BackgroundColor3 = if state.tension > hi then RED else Color3.new(1, 1, 1)
	fight.Rotation = if state.tension > hi then math.sin(os.clock() * 50) * 0.8 else 0
end

-- Cabo de guerra entre jogadores: cada um precisa encher a própria barra
function LassoHud.ShowDuel(title: string?, color: Color3?)
	fight.Visible = title ~= nil
	hint.Visible = title == nil
	if title and color then
		fightName.Text = title
		fightName.TextColor3 = color
	end
end

function LassoHud.UpdateDuel(progress: number, tension: number, stunned: boolean, pulling: boolean, isVictim: boolean, sweetMin: number?, sweetMax: number?)
	local lo = sweetMin or LassoMath.SWEET_MIN
	local hi = sweetMax or LassoMath.SWEET_MAX
	setTensionZone(lo, hi)
	staminaFill.Size = UDim2.fromScale(math.clamp(progress, 0, 1), 1)
	tensionCursor.Position = UDim2.new(math.clamp(tension, 0, 1), 0, 0, -4)
	local message = if isVictim then "SEGURE para se soltar e CORRA!" else "SEGURE para puxar"
	local color = UiKit.Colors.Text
	if stunned then
		message, color = "Escorregou! Espere...", RED
	elseif tension > hi then
		message, color = "Solte um pouco!", RED
	elseif pulling and tension >= lo then
		message, color = "Isso! Mantenha no verde", GREEN
	elseif pulling then
		message = "Puxando..."
	end
	fightText.Text = message
	fightText.TextColor3 = color
	tensionCursor.BackgroundColor3 = if stunned or tension > hi then RED else Color3.new(1, 1, 1)
	fight.Rotation = 0
end

-- ===================== Avisos =====================

local toast = label(gui, UDim2.new(1, -40, 0, 30), UDim2.new(0.5, 0, 0.32, 0), 28)
toast.AnchorPoint = Vector2.new(0.5, 0.5)
toast.TextTransparency = 1
local toastOutline = toast:FindFirstChild("TextOutline") :: UIStroke
toastOutline.Transparency = 1
toast.ZIndex = 5
toast.TextWrapped = true
local toastToken = 0

-- Aviso e card de captura dividem o centro da tela: com o card aberto, o aviso vai para baixo dele.
-- Em telas baixas os dois ficam à direita da coluna de painéis e à esquerda do botão LAÇAR.
local PANELS_RIGHT = 232
local catchCard: Frame? = nil
local tutorialOpen = false
local function cardScale(): number
	local size = UiKit.View(gui)
	return if UiKit.IsShort(gui.AbsoluteSize) then math.min(0.65, (size.X - 222 - PANELS_RIGHT) / 306) else 1
end
local function placeOverlays()
	local size = UiKit.View(gui)
	local short = UiKit.IsShort(gui.AbsoluteSize)
	local centerX = if short then (PANELS_RIGHT + size.X - 10) * 0.5 else size.X * 0.5
	local y = if short then (if tutorialOpen then 121 else 118) else size.Y * 0.32
	local card = catchCard
	if card then
		local half = 125 * cardScale()
		local cardX = if short then (PANELS_RIGHT + size.X - 222) * 0.5 else size.X * 0.5
		local cardY = if short then 62 + half else size.Y * 0.46
		card.Position = UDim2.fromOffset(cardX, cardY)
		centerX = cardX
		y = cardY + half + (if short then 16 else 26)
	end
	toast.TextSize = if not short then 28 elseif card or tutorialOpen then 15 else 17
	toast.Position = UDim2.fromOffset(centerX, y)
	toast.Size = UDim2.fromOffset(if not short then math.max(size.X - 600, 300) elseif card then size.X - PANELS_RIGHT - 230 else size.X - PANELS_RIGHT - 20, if short then 40 else 64)
end

-- O cartão do tutorial fica no lugar da dica e empurra os avisos um pouco para baixo
function LassoHud.SetTutorial(open: boolean)
	if open ~= tutorialOpen then
		tutorialOpen = open
		placeOverlays()
	end
end

function LassoHud.IsCatchOpen(): boolean
	return catchCard ~= nil
end

function LassoHud.Toast(message: string, color: Color3?, seconds: number?)
	toastToken += 1
	local token = toastToken
	toast.Text = message
	toast.TextColor3 = color or UiKit.Colors.Text
	toast.TextTransparency = 0
	toastOutline.Transparency = 0
	task.delay(seconds or 1.8, function()
		if token == toastToken then
			TweenService:Create(toast, TweenInfo.new(0.35), { TextTransparency = 1 }):Play()
			TweenService:Create(toastOutline, TweenInfo.new(0.35), { Transparency = 1 }):Play()
		end
	end)
end

-- ===================== Tela de captura =====================

local catchToken = 0

function LassoHud.ShowCatch(data: any)
	local species = CreatureCatalog.Get(data.species)
	if not species then
		return
	end
	-- Captura comum repetida não merece parar a tela: basta um aviso curto
	if not (data.isNew or data.isRecord or data.legend or data.mutation) and CreatureCatalog.RarityRank[species.rarity] < 3 then
		LassoHud.Toast(string.format("%s  •  vale %d moedas", species.name, data.coins), CreatureCatalog.RarityColors[species.rarity], 1.8)
		return
	end
	catchToken += 1
	local token = catchToken
	if catchCard then
		catchCard:Destroy()
	end
	local color = CreatureCatalog.RarityColors[species.rarity]
	local mutation = Mutations.Get(data.mutation)
	local cardColor = if mutation then mutation.color else color
	local card = frame(gui, UDim2.fromOffset(300, 250), UDim2.fromScale(0.5, 0.46), UiKit.Shade(cardColor, -0.35))
	card.AnchorPoint = Vector2.new(0.5, 0.5)
	UiKit.Skin(card, 18, 4, 7)
	local scale = Instance.new("UIScale")
	scale.Scale = 0.5
	scale.Parent = card
	catchCard = card
	local fullScale = cardScale()
	placeOverlays()
	hint.Visible = false

	local viewport = Instance.new("ViewportFrame")
	viewport.Size = UDim2.new(1, -20, 0, 122)
	viewport.Position = UDim2.fromOffset(10, 10)
	viewport.BackgroundColor3 = cardColor:Lerp(DARK, 0.3)
	viewport.Parent = card
	corner(viewport, 12)
	UiKit.Outline(viewport, 2.5)
	local rig = CreatureModels.Portrait(viewport, species.id, false, data.mutation)
	if data.isNew or data.isRecord then
		local tag = label(card, UDim2.fromOffset(130, 30), UDim2.new(0.5, -65, 0, -16), 19)
		tag.BackgroundTransparency = 0
		tag.BackgroundColor3 = if data.isNew then RED else BLUE
		tag.Text = if data.isNew then "NOVA!" else "RECORDE!"
		tag.ZIndex = 3
		corner(tag, 12)
		UiKit.Outline(tag, 3)
	end
	local name = label(card, UDim2.new(1, -20, 0, 26), UDim2.fromOffset(10, 137), 24)
	name.Text = species.name
	UiKit.Fit(name, 24, 14)
	local detail = label(card, UDim2.new(1, -20, 0, 18), UDim2.fromOffset(10, 165), 16)
	detail.Text = (if mutation then Mutations.Tag(mutation) .. "  •  " else "") .. species.rarity .. "  •  " .. CreatureCatalog.FormatMass(data.kg)
	detail.TextColor3 = UiKit.Shade(cardColor, 0.45)
	local coins = UiKit.IconText(card, UiKit.Icons.Coin, string.format(if data.legend then "+%d moedas" else "Vale %d moedas", data.coins), 23, YELLOW)
	coins.Position = UDim2.fromOffset(10, 186)
	coins.Size = UDim2.new(1, -20, 0, 26)
	local extra = label(card, UDim2.new(1, -20, 0, 18), UDim2.fromOffset(10, 214), 16)
	if data.legend then
		extra.Text = if data.carries then "Você liderou! Guarde a lenda logo!" else string.format("Você foi o %dº que mais ajudou", data.place)
		extra.TextColor3 = if data.carries then GREEN else UiKit.Colors.Text
	elseif data.isNew then
		extra.Text = string.format("Treino de corrida +%d%% para sempre", math.round(SpeedCurve.BONUS_PER_SPECIES * 100))
		extra.TextColor3 = UiKit.Shade(GREEN, 0.3)
	else
		extra.Text = "Leve até uma zona segura"
		extra.TextColor3 = UiKit.Colors.Text
	end

	TweenService:Create(scale, TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = fullScale }):Play()
	task.spawn(function()
		local start = os.clock()
		while token == catchToken and os.clock() - start < 3.4 do
			local t = os.clock() - start
			CreatureModels.Pose(rig, CFrame.Angles(0, math.sin(t * 1.6) * 0.5, 0), t, 0.5, true)
			task.wait()
		end
		if token == catchToken then
			TweenService:Create(scale, TweenInfo.new(0.2), { Scale = 0 }):Play()
			task.wait(0.22)
			if token == catchToken then
				card:Destroy()
				catchCard = nil
				hint.Visible = not fight.Visible
				placeOverlays()
			end
		end
	end)
end

-- ===================== Adaptação de tela =====================

local function fit()
	local size = UiKit.View(gui)
	if size.X < 10 then
		return
	end
	local short = UiKit.IsShort(gui.AbsoluteSize)
	-- No celular a fileira de botões ocupa o topo à esquerda: o radar vai para o canto direito (ou desce, em pé)
	local narrow = short or size.X < 600
	local corner = narrow and size.X >= 600
	radar.AnchorPoint = Vector2.new(if corner then 1 else 0.5, 0)
	radar.Size = UDim2.fromOffset(if short then 236 else 300, 52)
	radar.Position = if corner then UDim2.new(1, -10, 0, 4) else UDim2.new(0.5, 0, 0, if narrow then 60 else 12)
	-- No canto direito a dica fica sob o radar, longe dos painéis da esquerda
	hint.AnchorPoint = Vector2.new(if corner then 1 else 0.5, 0)
	hint.Size = if corner then UDim2.new(0.55, 0, 0, 24) else UDim2.new(1, -40, 0, 24)
	hint.TextXAlignment = if corner then Enum.TextXAlignment.Right else Enum.TextXAlignment.Center
	hint.Position = if corner then UDim2.new(1, -14, 0, 62) else UDim2.new(0.5, 0, 0, if narrow then 118 else 72)
	hint.TextSize = if short then 15 else 20
	-- No celular o painel de disputa ocupa o lugar do radar, longe dos painéis e dos botões da esquerda
	fight.AnchorPoint = Vector2.new(if short then 1 else 0.5, 0)
	fight.Position = if short then UDim2.new(1, -10, 0, 4) else UDim2.new(0.5, 0, 0, if narrow then 64 else 70)
	-- Até onde vai a fileira de quatro botões do topo no celular
	local menuEnd = 144 + 4 * UiKit.TouchSize(UiKit.ScaleFor(gui.AbsoluteSize))
	fightScale.Scale = if corner then math.min(0.78, (size.X - menuEnd) / 400) else math.min(1, (size.X - 24) / 400)
	charge.Size = UDim2.fromOffset(math.clamp(size.X * 0.32, 190, 300), 24)
	charge.Position = UDim2.new(0.5, 0, 1, if short then -92 else -128)
	-- O botão de pular dos tablets é maior e não acompanha a nossa escala: o de laçar fica ao lado dele
	local scale = UiKit.ScaleFor(gui.AbsoluteSize)
	lassoButton.Position = if math.min(gui.AbsoluteSize.X, gui.AbsoluteSize.Y) > 500
		then UDim2.new(1, -186 / scale, 1, -96 / scale)
		else UDim2.new(1, -120 / scale, 1, -96 / scale)
	placeOverlays()
end
gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
fit()

LassoHud.Colors = { Good = GREEN, Warn = YELLOW, Bad = RED }

return LassoHud
