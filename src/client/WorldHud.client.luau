--!strict
-- Painéis à esquerda (zona segura, carga nas costas, GPS e lenda) e avisos de guardar, roubar e desbloquear.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local Config = require(IFSulFolder:WaitForChild("Config"))
local CreatureCatalog = require(IFSulFolder:WaitForChild("CreatureCatalog"))
local Mutations = require(IFSulFolder:WaitForChild("Mutations"))
local RobberyRules = require(IFSulFolder:WaitForChild("RobberyRules"))
local SafeZones = require(IFSulFolder:WaitForChild("SafeZones"))
local CargoRenderer = require(script.Parent:WaitForChild("CargoRenderer"))
local CreatureRenderer = require(script.Parent:WaitForChild("CreatureRenderer"))
local Gps = require(script.Parent:WaitForChild("Gps"))
local LassoHud = require(script.Parent:WaitForChild("LassoHud"))

local player = Players.LocalPlayer
local remotes = IFSulFolder:WaitForChild("Remotes")
local noticeRE = remotes:WaitForChild("WorldNotice") :: RemoteEvent
local announceRE = remotes:WaitForChild("CatchAnnounce") :: RemoteEvent

local rebornRE = remotes:WaitForChild("RebirthAnnounce") :: RemoteEvent

local FLAT = Vector3.new(1, 0, 1)
local DARK = Color3.fromRGB(16, 22, 28)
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

local column = Instance.new("Frame")
column.Name = "Panels"
column.BackgroundTransparency = 1
column.Size = UDim2.fromOffset(268, 200)
column.Parent = gui
local layout = Instance.new("UIListLayout")
layout.Padding = UDim.new(0, 6)
layout.SortOrder = Enum.SortOrder.LayoutOrder
layout.Parent = column
local columnScale = Instance.new("UIScale")
columnScale.Parent = column

type Panel = {
	frame: TextButton,
	arrow: TextLabel,
	title: TextLabel,
	info: TextLabel,
	stroke: UIStroke,
	bar: Frame,
}

local function newPanel(name: string, order: number): Panel
	local frame = Instance.new("TextButton")
	frame.Name = name
	frame.LayoutOrder = order
	frame.Size = UDim2.new(1, 0, 0, 44)
	frame.BackgroundColor3 = DARK
	frame.BackgroundTransparency = 0.22
	frame.AutoButtonColor = false
	frame.Text = ""
	frame.Visible = false
	frame.Parent = column
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 12)
	corner.Parent = frame
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 1.6
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = frame
	local function text(size: UDim2, position: UDim2, textSize: number, font: Enum.Font): TextLabel
		local label = Instance.new("TextLabel")
		label.Size = size
		label.Position = position
		label.BackgroundTransparency = 1
		label.Font = font
		label.TextSize = textSize
		label.TextColor3 = Config.Colors.TextPrimary
		label.TextXAlignment = Enum.TextXAlignment.Left
		label.TextTruncate = Enum.TextTruncate.AtEnd
		label.Text = ""
		label.Parent = frame
		return label
	end
	local arrow = text(UDim2.fromOffset(30, 30), UDim2.fromOffset(7, 7), 28, Enum.Font.GothamBlack)
	arrow.TextXAlignment = Enum.TextXAlignment.Center
	arrow.TextTruncate = Enum.TextTruncate.None
	arrow.Text = "▲"
	local title = text(UDim2.new(1, -52, 0, 18), UDim2.fromOffset(44, 5), 14, Enum.Font.GothamBold)
	local info = text(UDim2.new(1, -52, 0, 15), UDim2.fromOffset(44, 23), 12, Enum.Font.GothamSemibold)
	info.TextColor3 = Config.Colors.TextMuted
	local bar = Instance.new("Frame")
	bar.AnchorPoint = Vector2.new(0, 1)
	bar.Position = UDim2.new(0, 12, 1, -2)
	bar.BorderSizePixel = 0
	bar.Visible = false
	bar.Parent = frame
	return { frame = frame, arrow = arrow, title = title, info = info, stroke = stroke, bar = bar }
end

local legendPanel = newPanel("Legend", 1)
local cargoPanel = newPanel("Cargo", 2)
local newsPanel = newPanel("News", 3)
local zonePanel = newPanel("Zone", 4)
local gpsPanel = newPanel("Gps", 5)
newsPanel.arrow.Text = "!"
-- Em telas baixas só cabem três painéis acima do direcional: ficam os primeiros desta lista
local PRIORITY = { legendPanel, cargoPanel, newsPanel, gpsPanel, zonePanel }
local maxPanels = #PRIORITY
zonePanel.arrow.Text = "S"

local function show(panel: Panel, title: string, info: string, color: Color3)
	panel.frame.Visible = true
	panel.title.Text = title
	panel.title.TextColor3 = color
	panel.info.Text = info
	panel.stroke.Color = color
	panel.arrow.TextColor3 = color
end

local function fit()
	local size = gui.AbsoluteSize
	local short = size.Y < 480
	columnScale.Scale = if short then 0.78 else 1
	column.Position = UDim2.fromOffset(16, if short then 54 else 70)
	maxPanels = if short then 3 else #PRIORITY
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
	finder = function()
		return "O buscador só funciona dentro do câmpus", YELLOW, 2.4
	end,
}

noticeRE.OnClientEvent:Connect(function(kind: string, data: any)
	local build = NOTICES[kind]
	if build then
		local message, color, seconds = build(data)
		LassoHud.Toast(message, color, seconds)
		if color == RED then
			badSound:Play()
		elseif color == GREEN then
			goodSound:Play()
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

rebornRE.OnClientEvent:Connect(function(userId: number, who: string, rebirths: number)
	if userId == player.UserId then
		LassoHud.Toast(string.format("Renascimento %d! Treino mais rápido para sempre!", rebirths), PURPLE, 4)
		goodSound:Play()
	else
		show(newsPanel, who, string.format("Chegou ao renascimento %d", rebirths), PURPLE)
		newsUntil = os.clock() + 6
	end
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

	local zoneId = player:GetAttribute("SafeZone")
	local zone = if typeof(zoneId) == "string" then SafeZones.Get(zoneId) else nil
	if zone then
		show(zonePanel, zone.name, "Zona segura  •  viaje pelo Mapa", GREEN)
	else
		zonePanel.frame.Visible = false
	end

	local cargo = CargoRenderer.CargoOf(player)
	local best = CargoRenderer.Best(player)
	if best and not zone then
		local station, distance = SafeZones.Nearest(here)
		local value = player:GetAttribute("CargoValue")
		local chased = typeof(player:GetAttribute("ChaseSpeed")) == "number"
		show(
			cargoPanel,
			string.format("%s  •  %s", station.name, distanceText(distance)),
			string.format(
				"%s %d/%d  •  vale %d moedas",
				if chased then "PERSEGUIDO!" else "Costas",
				#cargo,
				RobberyRules.MAX_CARGO,
				math.round((if typeof(value) == "number" then value else 0) * RobberyRules.BankBonus(#cargo))
			),
			if chased then RED else GREEN
		)
		point(cargoPanel, here, station.cframe.Position)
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
			GOLD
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

local nextRefresh = 0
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
	end
end)

CargoRenderer.Start()
