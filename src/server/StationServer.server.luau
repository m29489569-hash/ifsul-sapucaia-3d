--!strict
-- Estações: monta os abrigos, reconhece quem está em zona segura, guarda as capturas,
-- desbloqueia estações visitadas e teleporta para elas (de qualquer lugar, sem captura nas costas).
-- Atributos públicos no Player: SafeZone (id da estação), Stations ("id,id").

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local Config = require(IFSulFolder:WaitForChild("Config"))
local RobberyRules = require(IFSulFolder:WaitForChild("RobberyRules"))
local SafeZones = require(IFSulFolder:WaitForChild("SafeZones"))
local Cargo = require(script.Parent:WaitForChild("Cargo"))
local CityManager = require(script.Parent:WaitForChild("CityManager"))
local CreatureField = require(script.Parent:WaitForChild("CreatureField"))
local Missions = require(script.Parent:WaitForChild("Missions"))
local PlayerData = require(script.Parent:WaitForChild("PlayerData"))
local Remotes = require(script.Parent:WaitForChild("RemoteRegistry"))

local TRAVEL_COOLDOWN = 4 -- cada viagem carrega um bairro inteiro

local travelRF = Remotes.Function("StationTravel")

-- ===================== Abrigos =====================

local GREEN = Config.Colors.IFSulGreen
local DARK = Color3.fromRGB(38, 44, 52)
local CONCRETE = Color3.fromRGB(188, 188, 184)

local function buildStation(station: SafeZones.Station, parent: Instance)
	local model = Instance.new("Model")
	model.Name = station.id

	local function block(size: Vector3, offset: Vector3, color: Color3, material: Enum.Material, solid: boolean): Part
		local part = Instance.new("Part")
		part.Size = size
		part.CFrame = station.cframe * CFrame.new(offset)
		part.Color = color
		part.Material = material
		part.Anchored = true
		part.CanCollide = solid
		part.CanTouch = false
		part.TopSurface = Enum.SurfaceType.Smooth
		part.BottomSurface = Enum.SurfaceType.Smooth
		part.Parent = model
		return part
	end
	local function sign(part: Part, face: Enum.NormalId, title: string, subtitle: string)
		local gui = Instance.new("SurfaceGui")
		gui.Face = face
		gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
		gui.PixelsPerStud = 30
		gui.LightInfluence = 0.2
		gui.Parent = part
		for i, text in ipairs({ title, subtitle }) do
			local label = Instance.new("TextLabel")
			label.BackgroundTransparency = 1
			label.Size = UDim2.fromScale(0.94, if i == 1 then 0.6 else 0.3)
			label.Position = UDim2.fromScale(0.03, if i == 1 then 0.06 else 0.64)
			label.Font = Enum.Font.FredokaOne
			label.TextScaled = true
			label.TextColor3 = Color3.new(1, 1, 1)
			label.Text = text
			label.Parent = gui
		end
	end

	local L, D = SafeZones.LENGTH, SafeZones.DEPTH
	local glass = Color3.fromRGB(176, 216, 226)
	block(Vector3.new(L, 1, D), Vector3.new(0, 0, 0), CONCRETE, Enum.Material.Concrete, true)
	block(Vector3.new(L, 0.1, 1.2), Vector3.new(0, 0.52, -D / 2 + 0.8), Color3.fromRGB(250, 204, 40), Enum.Material.SmoothPlastic, false)
	for _, x in ipairs({ -L / 2 + 2, -L / 6, L / 6, L / 2 - 2 }) do
		block(Vector3.new(0.7, 12, 0.7), Vector3.new(x, 6.5, D / 2 - 1.4), DARK, Enum.Material.Metal, true)
	end
	local pane = block(Vector3.new(L - 5, 7.5, 0.3), Vector3.new(0, 5.5, D / 2 - 1.4), glass, Enum.Material.Glass, true)
	pane.Transparency = 0.55
	block(Vector3.new(L + 2, 0.9, D), Vector3.new(0, 12.9, -0.4), Color3.fromRGB(238, 240, 240), Enum.Material.SmoothPlastic, true)
	-- Filete só nas bordas: uma chapa inteira de néon tomava a tela de quem está debaixo do abrigo
	for _, side in ipairs({ -1, 1 }) do
		block(Vector3.new(L + 2.4, 0.4, 0.3), Vector3.new(0, 12.9, -0.4 + side * (D / 2 + 0.15)), GREEN, Enum.Material.Neon, false)
	end
	for _, x in ipairs({ -9, 9 }) do
		block(Vector3.new(11, 0.5, 2.4), Vector3.new(x, 2.4, D / 2 - 3.2), Color3.fromRGB(150, 98, 56), Enum.Material.Wood, true)
		block(Vector3.new(9, 1.8, 0.6), Vector3.new(x, 1.3, D / 2 - 3.2), DARK, Enum.Material.Metal, true)
	end
	local board = block(Vector3.new(L - 8, 3.4, 0.5), Vector3.new(0, 15, -D / 2 + 0.6), GREEN, Enum.Material.SmoothPlastic, false)
	sign(board, Enum.NormalId.Front, station.name, "ZONA SEGURA")
	sign(board, Enum.NormalId.Back, station.name, station.place)

	-- Totem com facho de luz: referência para achar a estação de longe
	local totem = block(Vector3.new(3.4, 15, 1.2), Vector3.new(L / 2 - 2.2, 8, -D / 2 + 2.2), GREEN, Enum.Material.SmoothPlastic, true)
	sign(totem, Enum.NormalId.Front, "S", station.name)
	local beam = block(Vector3.new(260, 2.4, 2.4), Vector3.new(L / 2 - 2.2, 146, -D / 2 + 2.2), GREEN, Enum.Material.Neon, false)
	beam.Shape = Enum.PartType.Cylinder
	beam.CFrame = beam.CFrame * CFrame.Angles(0, 0, math.rad(90))
	beam.Transparency = 0.6
	beam.CastShadow = false
	beam.CanQuery = false
	beam:AddTag("StationBeam") -- cada cliente engrossa o feixe com a distância

	-- Borda da zona: 48 marcadores baixos no chão
	for i = 1, 48 do
		local angle = i / 48 * 2 * math.pi
		local mark = block(Vector3.new(4.6, 0.3, 0.5), Vector3.zero, GREEN, Enum.Material.Neon, false)
		mark.CFrame = CFrame.new(station.cframe.Position)
			* CFrame.Angles(0, angle, 0)
			* CFrame.new(0, 0.35, -SafeZones.RADIUS)
		mark.CanQuery = false
		mark.CastShadow = false
		mark.Transparency = 0.25
	end

	local light = Instance.new("PointLight")
	light.Range = 34
	light.Brightness = 0.8
	light.Color = Color3.fromRGB(226, 255, 232)
	light.Parent = pane
	model.Parent = parent
end

local folder = Workspace:FindFirstChild("IFSul_Stations")
if folder then
	folder:Destroy()
end
local stationsFolder = Instance.new("Folder")
stationsFolder.Name = "IFSul_Stations"
stationsFolder.Parent = Workspace
for _, station in ipairs(SafeZones.List) do
	if not station.campus then
		buildStation(station, stationsFolder)
	end
end

-- ===================== Presença =====================

local lastTravel: { [Player]: number } = {}
local lastStation: { [Player]: string } = {}

local function publishStations(player: Player, profile: PlayerData.Profile)
	local ids: { string } = {}
	for id in pairs(profile.stations) do
		table.insert(ids, id)
	end
	table.sort(ids)
	player:SetAttribute("Stations", table.concat(ids, ","))
end

local function update(player: Player)
	local profile = PlayerData.Get(player)
	local root = CreatureField.RootOf(player)
	local station = if root then SafeZones.At(root.Position) else nil
	local id = if station then station.id else nil
	if player:GetAttribute("SafeZone") ~= id then
		player:SetAttribute("SafeZone", id)
	end
	if not profile or not station then
		return
	end
	if lastStation[player] ~= station.id then
		if lastStation[player] then
			Missions.Track(player, "station", 1)
		end
		lastStation[player] = station.id
	end
	if not profile.stations[station.id] then
		profile.stations[station.id] = true
		publishStations(player, profile)
		PlayerData.AddCoins(player, RobberyRules.STATION_REWARD)
		Cargo.Notify(player, "station", { name = station.name, coins = RobberyRules.STATION_REWARD })
	end
	-- Durante uma disputa o item ainda não está decidido
	if #profile.cargo > 0 and player:GetAttribute("Lassoing") ~= true then
		local count = Cargo.Bank(player, station.name)
		Missions.Track(player, "bank", 1, { count = count })
	end
end

-- ===================== Viagem =====================

travelRF.OnServerInvoke = function(player: Player, stationId: unknown)
	local profile = PlayerData.Get(player)
	local target = if typeof(stationId) == "string" then SafeZones.Get(stationId) else nil
	if not profile or not target then
		return { ok = false, message = "Estação não encontrada." }
	end
	local function refusal(): string?
		if player:GetAttribute("Lassoing") == true then
			return "Termine a disputa antes de viajar."
		elseif player:GetAttribute("Cargo") ~= nil then
			return "Guarde a criatura antes de viajar."
		elseif not profile.stations[target.id] then
			return "Corra até lá uma vez para desbloquear."
		elseif player:GetAttribute("SafeZone") == target.id then
			return "Você já está aqui."
		end
		return nil
	end
	local message = refusal()
	if message then
		return { ok = false, message = message }
	end
	local now = os.clock()
	if now - (lastTravel[player] or -math.huge) < TRAVEL_COOLDOWN then
		return { ok = false, message = "Aguarde um instante para viajar de novo." }
	end
	lastTravel[player] = now

	-- O bairro de destino precisa existir antes de o jogador chegar
	if not target.campus then
		CityManager.EnsureAreaLoadedMeters(target.x, target.z)
	end
	local arrival = SafeZones.Arrival(target)
	pcall(function()
		player:RequestStreamAroundAsync(arrival.Position, 4)
	end)

	-- O carregamento demora: confere tudo outra vez antes de mover
	message = refusal()
	local root = CreatureField.RootOf(player)
	if message or not root or not player.Character then
		return { ok = false, message = message or "Personagem indisponível." }
	end
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	player.Character:PivotTo(arrival)
	return { ok = true }
end

local function setupPlayer(player: Player)
	local profile = PlayerData.WaitFor(player, 60)
	if profile and player.Parent then
		publishStations(player, profile)
	end
end
Players.PlayerAdded:Connect(setupPlayer)
for _, player in ipairs(Players:GetPlayers()) do
	task.spawn(setupPlayer, player)
end
Players.PlayerRemoving:Connect(function(player: Player)
	lastTravel[player] = nil
	lastStation[player] = nil
end)

while true do
	task.wait(0.2)
	for _, player in ipairs(Players:GetPlayers()) do
		update(player)
	end
end
