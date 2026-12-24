--!strict
-- Painéis à esquerda (carga nas costas, GPS e lenda) e avisos de guardar, roubar e desbloquear.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local Config = require(IFSulFolder:WaitForChild("Config"))
local CreatureCatalog = require(IFSulFolder:WaitForChild("CreatureCatalog"))
local Mutations = require(IFSulFolder:WaitForChild("Mutations"))
local RobberyRules = require(IFSulFolder:WaitForChild("RobberyRules"))
local ShopCatalog = require(IFSulFolder:WaitForChild("ShopCatalog"))
local CargoRenderer = require(script.Parent:WaitForChild("CargoRenderer"))
local CargoTrail = require(script.Parent:WaitForChild("CargoTrail"))
local CreatureRenderer = require(script.Parent:WaitForChild("CreatureRenderer"))
local Haptics = require(script.Parent:WaitForChild("Haptics"))
local Gps = require(script.Parent:WaitForChild("Gps"))
local LassoHud = require(script.Parent:WaitForChild("LassoHud"))
local UiKit = require(script.Parent:WaitForChild("UiKit"))

local player = Players.LocalPlayer
local remotes = IFSulFolder:WaitForChild("Remotes")
local noticeRE = remotes:WaitForChild("WorldNotice") :: RemoteEvent
local announceRE = remotes:WaitForChild("CatchAnnounce") :: RemoteEvent

local rebornRE = remotes:WaitForChild("RebirthAnnounce") :: RemoteEvent

local FLAT = Vector3.new(1, 0, 1)
local GREEN = LassoHud.Colors.Good
local YELLOW = LassoHud.Colors.Warn
local RED = LassoHud.Colors.Bad
local BLUE = Color3.fromRGB(96, 170, 255)
local PURPLE = Color3.fromRGB(190, 130, 255)
local GOLD = CreatureCatalog.RarityColors["Lendário"]
local ARRIVED = 45

-- ===================== Painéis =====================

local gui = Instance.new("ScreenGui")
gui.Name = "LacoWorldHUD"
gui.ResetOnSpawn = false
gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = player:WaitForChild("PlayerGui")
UiKit.AutoScale(gui)

local column = Instance.new("Frame")
column.Name = "Panels"
column.BackgroundTransparency = 1
column.Size = UDim2.fromOffset(268, 260)
column.Parent = gui
local layout = Instance.new("UIListLayout")
layout.Padding = UDim.new(0, 6)
layout.SortOrder = Enum.SortOrder.LayoutOrder
layout.Parent = column
local columnScale = Instance.new("UIScale")
columnScale.Parent = column

type Panel = {
	frame: TextButton,
	arrow: ImageLabel, -- só nos painéis que apontam para um lugar
	title: TextLabel,
	info: TextLabel,
	box: Frame,
	bar: Frame,
}

local function newPanel(name: string, order: number, icon: string, points: boolean): Panel
	local frame = Instance.new("TextButton")
	frame.Name = name
	frame.LayoutOrder = order
	frame.Size = UDim2.new(1, 0, 0, 46)
	frame.BackgroundColor3 = UiKit.Colors.Dark
	frame.AutoButtonColor = false
	frame.Text = ""
	frame.Visible = false
	frame.Parent = column
	UiKit.Skin(frame, 12, 3, 4)
	local function text(parent: Instance, size: UDim2, position: UDim2, textSize: number): TextLabel
		local label = UiKit.Label(parent, "", textSize)
		label.Size = size
		label.Position = position
		label.TextXAlignment = Enum.TextXAlignment.Left
		UiKit.Fit(label, textSize, 10)
		return label
	end
	local box = Instance.new("Frame") -- quadro do ícone, na cor do painel
	box.Size = UDim2.fromOffset(32, 32)
	box.Position = UDim2.fromOffset(6, 5)
	box.Parent = frame
	UiKit.Corner(box, 9)
	UiKit.Outline(box, 2)
	UiKit.CenterIcon(box, icon, 0.95)
	local arrow = UiKit.Image(frame, UiKit.Icons.Arrow, UDim2.fromOffset(24, 24), UDim2.new(1, -31, 0, 9))
	arrow.Visible = points
	local textWidth = if points then -84 else -54
	local title = text(frame, UDim2.new(1, textWidth, 0, 20), UDim2.fromOffset(46, 4), 16)
	local info = text(frame, UDim2.new(1, textWidth, 0, 16), UDim2.fromOffset(46, 23), 13)
	info.TextColor3 = UiKit.Colors.Soft
	local bar = Instance.new("Frame")
	bar.AnchorPoint = Vector2.new(0, 1)
	bar.Position = UDim2.new(0, 12, 1, -2)
	bar.BorderSizePixel = 0
	bar.Visible = false
	bar.Parent = frame
	return { frame = frame, arrow = arrow, title = title, info = info, box = box, bar = bar }
end

local legendPanel = newPanel("Legend", 1, UiKit.Icons.Legend, true)
local cargoPanel = newPanel("Cargo", 2, UiKit.Icons.Bag, false) -- quem aponta o caminho é o rastro no chão
local newsPanel = newPanel("News", 3, UiKit.Icons.News, false)
local gpsPanel = newPanel("Gps", 5, UiKit.Icons.Pin, true)
-- Em telas baixas só cabem três painéis acima do direcional: ficam os primeiros desta lista
local PRIORITY = { legendPanel, cargoPanel, newsPanel, gpsPanel }
local maxPanels = #PRIORITY

local function show(panel: Panel, title: string, info: string, color: Color3)
	panel.frame.Visible = true
	panel.title.Text = title
	panel.info.Text = info
	panel.box.BackgroundColor3 = color
end

local function fit()
	local short = UiKit.IsShort(gui.AbsoluteSize)
	columnScale.Scale = if short then 0.78 else 1
	if short then
		column.AnchorPoint = Vector2.new(0, 0)
		column.Position = UDim2.fromOffset(18, 60)
		layout.VerticalAlignment = Enum.VerticalAlignment.Top
		maxPanels = 3
		return
	end
	local view = UiKit.View(gui)
	-- Em telas altas o bloco de moedas + botões fica no meio da esquerda (meia altura ≈ 109);
	-- com toque (tablet) os avisos sobem para cima dele para ficar livres do direcional
	if UserInputService.TouchEnabled then
		column.AnchorPoint = Vector2.new(0, 1)
		column.Position = UDim2.new(0, 12, 0.5, -121)
		layout.VerticalAlignment = Enum.VerticalAlignment.Bottom
		maxPanels = math.clamp((view.Y * 0.5 - 121 - 12) // 52, 2, #PRIORITY)
	else
		column.AnchorPoint = Vector2.new(0, 0)
		column.Position = UDim2.new(0, 12, 0.5, 121)
		layout.VerticalAlignment = Enum.VerticalAlignment.Top
		maxPanels = math.clamp((view.Y * 0.5 - 121 - 16) // 52, 2, #PRIORITY)
	end
end
gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
fit()

-- ===================== GPS =====================

local beacon = Instance.new("Part")
beacon.Name = "GpsBeacon"
beacon.Shape = Enum.PartType.Cylinder
beacon.Size = Vector3.new(600, 4, 4)
beacon.Color = BLUE
beacon.Material = Enum.Material.Neon
beacon.Transparency = 0.55
beacon.Anchored = true
beacon.CanCollide = false
beacon.CanQuery = false
beacon.CanTouch = false
beacon.CastShadow = false

Gps.Changed:Connect(function()
	local mark = Gps.Get()
	beacon.Parent = if mark then Workspace else nil
	if mark then
		beacon.CFrame = CFrame.new(mark.position + Vector3.new(0, 300, 0)) * CFrame.Angles(0, 0, math.rad(90))
	end
end)
gpsPanel.frame.Activated:Connect(function()
	Gps.Set(nil)
end)

-- ===================== Avisos =====================

local function sound(id: string, volume: number, speed: number): Sound
	local s = Instance.new("Sound")
	s.SoundId = id
	s.Volume = volume
	s.PlaybackSpeed = speed
	s.Parent = gui
	return s
end
local goodSound = sound("rbxasset://sounds/electronicpingshort.wav", 0.6, 1)
local badSound = sound("rbxasset://sounds/bass.wav", 0.7, 0.8)

local function nameOf(data: any): string
	local species = CreatureCatalog.Get(data.species)
	return if species then Mutations.FullName(species.name, data.mutation) else "a captura"
end

local NOTICES: { [string]: (data: any) -> (string, Color3, number) } = {
	banked = function(data)
		local bonus = if data.bonus > 1 then string.format(" (bônus +%d%%)", math.round((data.bonus - 1) * 100)) else ""
		return string.format("Guardado! +%d moedas%s", data.coins, bonus), GREEN, 2.6
	end,
	station = function(data)
		return string.format("%s desbloqueada! +%d moedas", data.name, data.coins), GREEN, 3.2
	end,
	stole = function(data)
		return string.format("Você roubou %s! Corra para guardar!", nameOf(data)), YELLOW, 3.2
	end,
	robbed = function(data)
		return string.format("%s roubou %s! Vá atrás!", data.by, nameOf(data)), RED, 3.6
	end,
	defended = function(data)
		return string.format("Você se soltou de %s!", data.by), GREEN, 2.6
	end,
	lostgrip = function(data)
		return if data.reason == "zone" then "Chegou à zona segura. Escapou!" else string.format("%s se soltou!", data.from), YELLOW, 2.6
	end,
	dropped = function(data)
		return if data.count == 1 then "Sua captura fugiu!" else string.format("Suas %d capturas fugiram!", data.count), RED, 3
	end,
	legendgone = function(data)
		return string.format("%s voltou para a escuridão...", data.name), GOLD, 3
	end,
	mission = function(data)
		return string.format("Missão concluída: %s!", data.text), GREEN, 3
	end,
	tutorial = function(data)
		return if data.done then string.format("Tutorial completo! +%d moedas. Boa caçada!", data.coins) else string.format("Muito bem! +%d moedas", data.coins), GREEN, 2.6
	end,
}

noticeRE.OnClientEvent:Connect(function(kind: string, data: any)
	local build = NOTICES[kind]
	if build then
		local message, color, seconds = build(data)
		LassoHud.Toast(message, color, seconds)
		if color == RED then
			badSound:Play()
			Haptics.Play("hit")
		elseif color == GREEN then
			goodSound:Play()
			Haptics.Play("good")
		end
	end
end)

Workspace:GetAttributeChangedSignal("LegendPhase"):Connect(function()
	local phase = Workspace:GetAttribute("LegendPhase")
	local name = tostring(Workspace:GetAttribute("LegendName"))
	if phase == "soon" then
		LassoHud.Toast(name .. " vai despertar em 1 minuto!", GOLD, 4)
		goodSound:Play()
	elseif phase == "awake" then
		LassoHud.Toast(name .. " despertou! Todos ao laço!", GOLD, 4)
		badSound:Play()
	end
end)

local newsUntil = 0
announceRE.OnClientEvent:Connect(function(who: string, speciesId: string, kg: number, mutation: string?)
	local species = CreatureCatalog.Get(speciesId)
	if species then
		show(
			newsPanel,
			who .. " laçou",
			string.format("%s  •  %s", Mutations.FullName(species.name, mutation), CreatureCatalog.FormatMass(kg)),
			CreatureCatalog.RarityColors[species.rarity]
		)
		newsUntil = os.clock() + 6
	end
end)

rebornRE.OnClientEvent:Connect(function(rebirths: number)
	if rebirths == 1 then
		LassoHud.Toast("Renasceu! Agora você pode roubar, e também ser roubado!", PURPLE, 6)
	else
		LassoHud.Toast(string.format("Renascimento %d! Treino mais rápido para sempre!", rebirths), PURPLE, 4)
	end
	goodSound:Play()
end)

-- ===================== Atualização =====================

local function distanceText(studs: number): string
	local meters = studs * Config.METERS_PER_STUD
	return if meters >= 1000 then (string.format("%.1f km", meters / 1000):gsub("%.", ",")) else string.format("%d m", math.round(meters))
end

local function point(panel: Panel, from: Vector3, to: Vector3)
	local camera = Workspace.CurrentCamera
	if camera then
		local offset = camera.CFrame:VectorToObjectSpace((to - from) * FLAT)
		panel.arrow.Rotation = math.deg(math.atan2(offset.X, -offset.Z))
	end
end

local function refresh(root: BasePart)
	local here = root.Position

	local cargo = CargoRenderer.CargoOf(player)
	local best = CargoRenderer.Best(player)
	if best and player:GetAttribute("SafeZone") == nil then
		local station, distance = CargoTrail.Target(here)
		local value = player:GetAttribute("CargoValue")
		local chased = typeof(player:GetAttribute("ChaseSpeed")) == "number"
		show(
			cargoPanel,
			string.format("%s  •  %s", station.name, distanceText(distance)),
			string.format(
				"%s %d/%d  •  vale %d moedas",
				if chased then "PERSEGUIDO!" else "Costas",
				#cargo,
				ShopCatalog.CapacityOf(player),
				math.round((if typeof(value) == "number" then value else 0) * RobberyRules.BankBonus(#cargo))
			),
			if chased then RED else GREEN
		)
	else
		cargoPanel.frame.Visible = false
	end

	local mark = Gps.Get()
	if mark then
		local distance = ((mark.position - here) * FLAT).Magnitude
		if distance < ARRIVED then
			Gps.Set(nil)
			LassoHud.Toast("Você chegou!", GREEN, 1.8)
			gpsPanel.frame.Visible = false
		else
			show(gpsPanel, mark.title, distanceText(distance) .. "  •  toque para cancelar", BLUE)
			point(gpsPanel, here, mark.position)
		end
	else
		gpsPanel.frame.Visible = false
	end

	local phase = Workspace:GetAttribute("LegendPhase")
	local legendId = Workspace:GetAttribute("LegendId")
	local endsAt = Workspace:GetAttribute("LegendEndsAt")
	local legend = if typeof(legendId) == "number" then CreatureRenderer.Get(legendId) else nil
	if phase and legend and typeof(endsAt) == "number" then
		local left = math.max(0, math.ceil(endsAt - Workspace:GetServerTimeNow()))
		local clock = string.format("%d:%02d", left // 60, left % 60)
		local distance = ((legend.current - here) * FLAT).Magnitude
		show(
			legendPanel,
			string.format("%s  •  %s", legend.species.name, distanceText(distance)),
			if phase == "soon"
				then string.format("Desperta em %s  •  %s", clock, tostring(Workspace:GetAttribute("LegendPlace")))
				else "Escapa em " .. clock,
			UiKit.Colors.Special
		)
		point(legendPanel, here, legend.current)
		local health = Workspace:GetAttribute("LegendHealth")
		legendPanel.bar.Visible = phase == "awake"
		legendPanel.bar.BackgroundColor3 = GOLD
		local ratio = if typeof(health) == "number" then health else 1
		legendPanel.bar.Size = UDim2.new(ratio, -24 * ratio, 0, 3)
	else
		legendPanel.frame.Visible = false
	end

	if os.clock() > newsUntil then
		newsPanel.frame.Visible = false
	end
	local shown = 0
	for _, panel in ipairs(PRIORITY) do
		if panel.frame.Visible then
			shown += 1
			panel.frame.Visible = shown <= maxPanels
		end
	end
end

-- O feixe das estações engrossa com a distância para continuar visível de longe
local function widenBeams(here: Vector3)
	for _, beam in ipairs(CollectionService:GetTagged("StationBeam")) do
		if beam:IsA("BasePart") then
			local distance = ((beam.Position - here) * FLAT).Magnitude
			local width = math.round(math.clamp(distance * 0.02, 2.4, 16))
			if math.abs(beam.Size.Y - width) >= 1 then
				beam.Size = Vector3.new(beam.Size.X, width, width)
			end
		end
	end
end

local nextRefresh = 0
local nextBeams = 0
RunService:BindToRenderStep("LacoWorldHud", Enum.RenderPriority.Camera.Value + 4, function()
	local now = os.clock()
	if now < nextRefresh then
		return
	end
	nextRefresh = now + 0.05
	local character = player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	if root and root:IsA("BasePart") then
		refresh(root)
		if now >= nextBeams then
			nextBeams = now + 0.5
			widenBeams(root.Position)
		end
	end
end)

CargoRenderer.Start()
CargoTrail.Start()
