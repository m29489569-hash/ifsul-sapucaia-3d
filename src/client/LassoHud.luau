--!strict
-- Interface do laço: radar, barra de força, painel de disputa, avisos e tela de captura.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local Config = require(IFSulFolder:WaitForChild("Config"))
local CreatureCatalog = require(IFSulFolder:WaitForChild("CreatureCatalog"))
local Mutations = require(IFSulFolder:WaitForChild("Mutations"))
local SpeedCurve = require(IFSulFolder:WaitForChild("SpeedCurve"))
local LassoMath = require(IFSulFolder:WaitForChild("LassoMath"))
local CreatureModels = require(script.Parent:WaitForChild("CreatureModels"))

local LassoHud = {}

local DARK = Color3.fromRGB(16, 22, 28)
local GREEN = Color3.fromRGB(86, 214, 110)
local YELLOW = Color3.fromRGB(255, 206, 70)
local RED = Color3.fromRGB(240, 70, 62)
local BLUE = Color3.fromRGB(96, 170, 255)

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

local function label(parent: Instance, size: UDim2, position: UDim2, textSize: number, font: Enum.Font): TextLabel
	local l = Instance.new("TextLabel")
	l.Size = size
	l.Position = position
	l.BackgroundTransparency = 1
	l.Font = font
	l.TextSize = textSize
	l.TextColor3 = Config.Colors.TextPrimary
	l.TextStrokeColor3 = Color3.fromRGB(8, 12, 16)
	l.TextStrokeTransparency = 0.55
	l.Text = ""
	l.Parent = parent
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
LassoHud.Gui = gui

-- ===================== Radar =====================

local radar = frame(gui, UDim2.fromOffset(290, 48), UDim2.new(0.5, 0, 0, 12), DARK, 0.22)
radar.AnchorPoint = Vector2.new(0.5, 0)
radar.Visible = false
corner(radar, 24)
local radarStroke = Instance.new("UIStroke")
radarStroke.Thickness = 1.6
radarStroke.Parent = radar
local arrow = label(radar, UDim2.fromOffset(38, 38), UDim2.fromOffset(6, 5), 40, Enum.Font.GothamBlack)
arrow.Text = "▲"
local radarName = label(radar, UDim2.new(1, -56, 0, 20), UDim2.fromOffset(48, 6), 15, Enum.Font.GothamBold)
radarName.TextXAlignment = Enum.TextXAlignment.Left
radarName.TextTruncate = Enum.TextTruncate.AtEnd
local radarInfo = label(radar, UDim2.new(1, -56, 0, 16), UDim2.fromOffset(48, 26), 13, Enum.Font.GothamSemibold)
radarInfo.TextXAlignment = Enum.TextXAlignment.Left

local hint = label(gui, UDim2.new(1, -40, 0, 24), UDim2.new(0.5, 0, 0, 66), 17, Enum.Font.GothamBold)
hint.AnchorPoint = Vector2.new(0.5, 0)
hint.TextStrokeTransparency = 0.25

function LassoHud.SetRadar(name: string?, rarity: string?, info: string?, angle: number?)
	radar.Visible = name ~= nil
	if name and rarity then
		local color = CreatureCatalog.RarityColors[rarity]
		radarStroke.Color = color
		arrow.TextColor3 = color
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
lassoButton.BackgroundColor3 = Color3.fromRGB(224, 150, 40)
lassoButton.BackgroundTransparency = 0.12
lassoButton.Font = Enum.Font.GothamBlack
lassoButton.TextSize = 17
lassoButton.TextColor3 = Color3.new(1, 1, 1)
lassoButton.Text = "LAÇAR"
lassoButton.Visible = UserInputService.TouchEnabled
lassoButton.Parent = gui
corner(lassoButton, 46)
LassoHud.Button = lassoButton

-- ===================== Barra de força =====================

local charge = frame(gui, UDim2.fromOffset(300, 24), UDim2.new(0.5, 0, 1, -128), DARK, 0.15)
charge.AnchorPoint = Vector2.new(0.5, 1)
charge.Visible = false
corner(charge, 8)
local chargeZone = frame(charge, UDim2.fromScale(0.1, 1), UDim2.new(), GREEN, 0.35)
local chargeCore = frame(charge, UDim2.fromScale(0.1, 1), UDim2.new(), GREEN)
local chargeCursor = frame(charge, UDim2.new(0, 5, 1, 10), UDim2.fromOffset(0, -5), Color3.new(1, 1, 1))
chargeCursor.AnchorPoint = Vector2.new(0.5, 0)
corner(chargeCursor, 3)
local chargeText = label(charge, UDim2.new(1, 0, 0, 20), UDim2.fromOffset(0, -30), 15, Enum.Font.GothamBold)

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

local fight = frame(gui, UDim2.fromOffset(400, 118), UDim2.new(0.5, 0, 0, 70), DARK, 0.18)
fight.AnchorPoint = Vector2.new(0.5, 0)
fight.Visible = false
corner(fight, 14)
local fightStroke = Instance.new("UIStroke")
fightStroke.Thickness = 2
fightStroke.Parent = fight
local fightScale = Instance.new("UIScale")
fightScale.Parent = fight
local fightName = label(fight, UDim2.new(1, -24, 0, 20), UDim2.fromOffset(12, 8), 16, Enum.Font.GothamBlack)
fightName.TextXAlignment = Enum.TextXAlignment.Left
fightName.TextTruncate = Enum.TextTruncate.AtEnd
local staminaBack = frame(fight, UDim2.new(1, -24, 0, 10), UDim2.fromOffset(12, 32), Color3.fromRGB(44, 54, 66))
corner(staminaBack, 5)
local staminaFill = frame(staminaBack, UDim2.fromScale(1, 1), UDim2.new(), BLUE)
corner(staminaFill, 5)
local tensionBack = frame(fight, UDim2.new(1, -24, 0, 26), UDim2.fromOffset(12, 52), Color3.fromRGB(44, 54, 66))
corner(tensionBack, 6)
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
local fightText = label(fight, UDim2.new(1, -24, 0, 24), UDim2.fromOffset(12, 86), 17, Enum.Font.GothamBlack)

function LassoHud.ShowFight(species: CreatureCatalog.Species?)
	fight.Visible = species ~= nil
	hint.Visible = species == nil
	if species then
		local color = CreatureCatalog.RarityColors[species.rarity]
		fightName.Text = species.name
		fightName.TextColor3 = color
		fightStroke.Color = color
	end
end

function LassoHud.UpdateFight(state: LassoMath.State, surgeIn: number, pulling: boolean)
	staminaFill.Size = UDim2.fromScale(state.stamina, 1)
	tensionCursor.Position = UDim2.new(math.clamp(state.tension, 0, 1), 0, 0, -4)
	local message, color = "SEGURE para puxar", Config.Colors.TextPrimary
	if surgeIn <= 0 then
		message, color = "ARRANQUE! SOLTE!", RED
	elseif surgeIn <= LassoMath.SURGE_WARNING then
		message, color = "Vai arrancar...", YELLOW
	elseif state.tension > LassoMath.SWEET_MAX then
		message, color = "Solte um pouco!", RED
	elseif state.tension < 0.2 and not pulling then
		message, color = "Corda frouxa! Puxe!", YELLOW
	elseif pulling and state.tension >= LassoMath.SWEET_MIN then
		message, color = "Isso! Mantenha no verde", GREEN
	elseif pulling then
		message, color = "Puxando...", Config.Colors.TextPrimary
	end
	fightText.Text = message
	fightText.TextColor3 = color
	tensionCursor.BackgroundColor3 = if state.tension > LassoMath.SWEET_MAX then RED else Color3.new(1, 1, 1)
	fight.Rotation = if state.tension > LassoMath.SWEET_MAX then math.sin(os.clock() * 50) * 0.8 else 0
end

-- Cabo de guerra entre jogadores: cada um precisa encher a própria barra
function LassoHud.ShowDuel(title: string?, color: Color3?)
	fight.Visible = title ~= nil
	hint.Visible = title == nil
	if title and color then
		fightName.Text = title
		fightName.TextColor3 = color
		fightStroke.Color = color
	end
end

function LassoHud.UpdateDuel(progress: number, tension: number, stunned: boolean, pulling: boolean, isVictim: boolean)
	staminaFill.Size = UDim2.fromScale(math.clamp(progress, 0, 1), 1)
	tensionCursor.Position = UDim2.new(math.clamp(tension, 0, 1), 0, 0, -4)
	local message = if isVictim then "SEGURE para se soltar e CORRA!" else "SEGURE para puxar"
	local color = Config.Colors.TextPrimary
	if stunned then
		message, color = "Escorregou! Espere...", RED
	elseif tension > LassoMath.SWEET_MAX then
		message, color = "Solte um pouco!", RED
	elseif pulling and tension >= LassoMath.SWEET_MIN then
		message, color = "Isso! Mantenha no verde", GREEN
	elseif pulling then
		message = "Puxando..."
	end
	fightText.Text = message
	fightText.TextColor3 = color
	tensionCursor.BackgroundColor3 = if stunned or tension > LassoMath.SWEET_MAX then RED else Color3.new(1, 1, 1)
	fight.Rotation = 0
end

-- ===================== Avisos =====================

local toast = label(gui, UDim2.new(1, -40, 0, 30), UDim2.new(0.5, 0, 0.32, 0), 22, Enum.Font.GothamBlack)
toast.AnchorPoint = Vector2.new(0.5, 0.5)
toast.TextTransparency = 1
toast.TextStrokeTransparency = 1
toast.ZIndex = 5
toast.TextWrapped = true
local toastToken = 0

-- Aviso e card de captura dividem o centro da tela: com o card aberto, o aviso vai para baixo dele.
-- Em telas baixas os dois ficam à direita da coluna de painéis e à esquerda do botão LAÇAR.
local PANELS_RIGHT = 232
local catchCard: Frame? = nil
local function cardScale(): number
	local size = gui.AbsoluteSize
	return if size.Y < 480 then math.min(0.68, (size.X - 222 - PANELS_RIGHT) / 306) else 1
end
local function placeOverlays()
	local size = gui.AbsoluteSize
	local short = size.Y < 480
	local centerX = if short then (PANELS_RIGHT + size.X - 10) * 0.5 else size.X * 0.5
	local y = if short then 118 else size.Y * 0.32
	local card = catchCard
	if card then
		local half = 123 * cardScale()
		local cardX = if short then (PANELS_RIGHT + size.X - 222) * 0.5 else size.X * 0.5
		local cardY = if short then 62 + half else size.Y * 0.46
		card.Position = UDim2.fromOffset(cardX, cardY)
		centerX = cardX
		y = cardY + half + (if short then 22 else 24)
	end
	toast.Position = UDim2.fromOffset(centerX, y)
	toast.Size = UDim2.fromOffset(if not short then size.X - 40 elseif card then size.X - PANELS_RIGHT - 230 else size.X - PANELS_RIGHT - 20, if short then 40 else 30)
end

function LassoHud.Toast(message: string, color: Color3?, seconds: number?)
	toastToken += 1
	local token = toastToken
	toast.Text = message
	toast.TextColor3 = color or Config.Colors.TextPrimary
	toast.TextTransparency = 0
	toast.TextStrokeTransparency = 0.25
	task.delay(seconds or 1.8, function()
		if token == toastToken then
			TweenService:Create(toast, TweenInfo.new(0.35), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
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
	catchToken += 1
	local token = catchToken
	if catchCard then
		catchCard:Destroy()
	end
	local color = CreatureCatalog.RarityColors[species.rarity]
	local card = frame(gui, UDim2.fromOffset(300, 246), UDim2.fromScale(0.5, 0.46), DARK, 0.06)
	card.AnchorPoint = Vector2.new(0.5, 0.5)
	corner(card, 16)
	local stroke = Instance.new("UIStroke")
	stroke.Color = color
	stroke.Thickness = 2.6
	stroke.Parent = card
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
	viewport.BackgroundColor3 = color:Lerp(DARK, 0.7)
	viewport.Parent = card
	corner(viewport, 12)
	local rig = CreatureModels.Portrait(viewport, species.id, false, data.mutation)
	local mutation = Mutations.Get(data.mutation)
	if mutation then
		stroke.Color = mutation.color
		stroke.Thickness = 4
	end

	if data.isNew or data.isRecord then
		local tag = label(card, UDim2.fromOffset(120, 24), UDim2.new(0.5, -60, 0, -12), 15, Enum.Font.GothamBlack)
		tag.BackgroundTransparency = 0
		tag.BackgroundColor3 = if data.isNew then Color3.fromRGB(214, 52, 60) else Color3.fromRGB(38, 116, 200)
		tag.Text = if data.isNew then "NOVA!" else "RECORDE!"
		tag.ZIndex = 3
		corner(tag, 12)
	end
	local name = label(card, UDim2.new(1, -20, 0, 26), UDim2.fromOffset(10, 138), 20, Enum.Font.GothamBlack)
	name.Text = species.name
	name.TextColor3 = color
	local detail = label(card, UDim2.new(1, -20, 0, 18), UDim2.fromOffset(10, 165), 14, Enum.Font.GothamSemibold)
	detail.Text = (if mutation then Mutations.Tag(mutation) .. "  •  " else "") .. species.rarity .. "  •  " .. CreatureCatalog.FormatMass(data.kg)
	if mutation then
		detail.TextColor3 = mutation.color
	end
	local coins = label(card, UDim2.new(1, -20, 0, 24), UDim2.fromOffset(10, 186), 19, Enum.Font.GothamBlack)
	coins.Text = string.format(if data.legend then "+%d moedas" else "Vale %d moedas", data.coins)
	coins.TextColor3 = YELLOW
	local extra = label(card, UDim2.new(1, -20, 0, 18), UDim2.fromOffset(10, 214), 13, Enum.Font.GothamBold)
	if data.legend then
		extra.Text = if data.carries then "Você liderou! Guarde a lenda logo!" else string.format("Você foi o %dº que mais ajudou", data.place)
		extra.TextColor3 = if data.carries then GREEN else Config.Colors.TextPrimary
	elseif data.isNew then
		extra.Text = string.format("Treino de corrida +%d%% para sempre", math.round(SpeedCurve.BONUS_PER_SPECIES * 100))
		extra.TextColor3 = GREEN
	else
		extra.Text = "Leve até uma zona segura"
		extra.TextColor3 = Config.Colors.TextPrimary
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
	local size = gui.AbsoluteSize
	if size.X < 10 then
		return
	end
	local short = size.Y < 480
	-- Em telas estreitas os botões do topo ocupam a esquerda: o radar vai para o canto direito (ou desce, em pé)
	local narrow = size.X < 1120
	local corner = narrow and size.X >= 600
	radar.AnchorPoint = Vector2.new(if corner then 1 else 0.5, 0)
	radar.Size = UDim2.fromOffset(if short then 236 else 290, 48)
	radar.Position = if corner then UDim2.new(1, -10, 0, 4) else UDim2.new(0.5, 0, 0, if narrow then 60 else 12)
	-- No canto direito a dica fica sob o radar, longe dos painéis da esquerda
	hint.AnchorPoint = Vector2.new(if corner then 1 else 0.5, 0)
	hint.Size = if corner then UDim2.new(0.55, 0, 0, 24) else UDim2.new(1, -40, 0, 24)
	hint.TextXAlignment = if corner then Enum.TextXAlignment.Right else Enum.TextXAlignment.Center
	hint.Position = if corner then UDim2.new(1, -14, 0, 56) else UDim2.new(0.5, 0, 0, if narrow then 112 else 66)
	hint.TextSize = if short then 14 else 17
	-- No celular o painel de disputa ocupa o lugar do radar, longe dos painéis e dos botões da esquerda
	fight.AnchorPoint = Vector2.new(if short then 1 else 0.5, 0)
	fight.Position = if short then UDim2.new(1, -10, 0, 4) else UDim2.new(0.5, 0, 0, if narrow then 64 else 70)
	fightScale.Scale = math.min(1, (size.X - 24) / 400, if short then 0.78 else 1)
	charge.Size = UDim2.fromOffset(math.clamp(size.X * 0.32, 190, 300), 24)
	charge.Position = UDim2.new(0.5, 0, 1, if short then -92 else -128)
	-- O botão de pular dos tablets é maior: o de laçar fica ao lado dele
	lassoButton.Position = if math.min(size.X, size.Y) > 500 then UDim2.new(1, -186, 1, -96) else UDim2.new(1, -120, 1, -96)
	toast.TextSize = if short then 16 else 22
	placeOverlays()
end
gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
fit()

LassoHud.Colors = { Good = GREEN, Warn = YELLOW, Bad = RED }

return LassoHud
