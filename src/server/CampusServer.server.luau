--!strict
-- Servidor principal do IFSul — Câmpus Sapucaia do Sul (Roblox)
-- Configura iluminação/atmosfera inicial e gerencia teleporte seguro (com cooldown e suporte a Streaming).

local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local Config = require(IFSulFolder:WaitForChild("Config"))
local CampusData = require(IFSulFolder:WaitForChild("CampusData"))
local MatchMode = require(IFSulFolder:WaitForChild("MatchMode"))
local CityManager = require(script.Parent:WaitForChild("CityManager"))

-- Cria pasta de RemoteEvents em ReplicatedStorage.IFSul.Remotes
local remotes = IFSulFolder:FindFirstChild("Remotes") :: Folder?
if not remotes then
	remotes = Instance.new("Folder")
	remotes.Name = "Remotes"
	remotes.Parent = IFSulFolder
end

local function ensureRemote(name: string): RemoteEvent
	local existing = remotes:FindFirstChild(name)
	if existing and existing:IsA("RemoteEvent") then
		return existing
	end
	local re = Instance.new("RemoteEvent")
	re.Name = name
	re.Parent = remotes
	return re
end

local function ensureRemoteFunction(name: string): RemoteFunction
	local existing = remotes:FindFirstChild(name)
	if existing and existing:IsA("RemoteFunction") then
		return existing
	end
	local rf = Instance.new("RemoteFunction")
	rf.Name = name
	rf.Parent = remotes
	return rf
end

local teleportRemote = ensureRemote("TeleportToLocation")
local teleportCityRemote = ensureRemoteFunction("TeleportToCityMap")

-- Configura atmosfera e nuvens iniciais (Dia/Noite é alternado localmente em cada cliente para evitar trollagem)
local function setupInitialEnvironment()
	local day = Config.Lighting.Day
	Lighting.ClockTime = day.ClockTime
	Lighting.Brightness = day.Brightness
	Lighting.OutdoorAmbient = day.OutdoorAmbient
	Lighting.GeographicLatitude = Config.GeographicLatitude
	Lighting.GlobalShadows = true

	local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere")
	if not atmosphere then
		atmosphere = Instance.new("Atmosphere")
		atmosphere.Name = "CampusAtmosphere"
		atmosphere.Parent = Lighting
	end
	atmosphere.Density = day.AtmosphereDensity
	atmosphere.Offset = 0.25
	atmosphere.Color = day.AtmosphereColor
	atmosphere.Decay = day.AtmosphereDecay
	atmosphere.Glare = 0.15
	atmosphere.Haze = day.AtmosphereHaze

	local terrain = Workspace:FindFirstChildOfClass("Terrain")
	if terrain and not terrain:FindFirstChildOfClass("Clouds") then
		local clouds = Instance.new("Clouds")
		clouds.Cover = 0.45
		clouds.Density = 0.55
		clouds.Color = Color3.fromRGB(245, 248, 255)
		clouds.Parent = terrain
	end

	local campus = Workspace:FindFirstChild("IFSul_Campus")
	if campus then
		local lightsFolder = campus:FindFirstChild("Lights")
		if lightsFolder then
			for _, desc in ipairs(lightsFolder:GetDescendants()) do
				if desc:IsA("PointLight") then
					local alwaysOn = desc:GetAttribute("AlwaysOn") == true
					desc.Enabled = alwaysOn
					if alwaysOn then
						local dayB = desc:GetAttribute("DayBrightness")
						if typeof(dayB) == "number" then
							desc.Brightness = dayB
						end
					end
				end
			end
		end
	end
end

-- Índice rápido de destinos permitidos (evita teleporte arbitrário do cliente)
local validTargets: { [string]: Vector3 } = {
	spawn = Config.SpawnPosition,
}
for _, poi in ipairs(CampusData.POIs) do
	validTargets["poi:" .. poi.id] = poi.position + Vector3.new(0, 3, 0)
end
for _, room in ipairs(CampusData.Rooms) do
	validTargets["room:" .. room.id] = room.center + Vector3.new(0, 1.5, 0)
end

-- Cooldown por jogador para evitar spam de teleporte
local lastTeleport: { [Player]: number } = {}

Players.PlayerRemoving:Connect(function(player: Player)
	lastTeleport[player] = nil
end)

teleportRemote.OnServerEvent:Connect(function(player: Player, targetKey: unknown)
	-- Teleporte livre [G] fica desativado durante partidas do Modo Sobrevivência
	if MatchMode.IsSurvival() then
		return
	end
	if typeof(targetKey) ~= "string" then
		return
	end
	local dest = validTargets[targetKey]
	if not dest then
		return
	end

	local now = os.clock()
	local prev = lastTeleport[player]
	if prev and (now - prev) < Config.TeleportCooldown then
		return
	end
	lastTeleport[player] = now

	-- Se StreamingEnabled estiver ativo, solicita o carregamento da área antes de mover o personagem
	if Workspace.StreamingEnabled then
		pcall(function()
			player:RequestStreamAroundAsync(dest, 3)
		end)
	end

	local char = player.Character
	if not char then
		return
	end
	local hrp = char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hrp then
		return
	end

	hrp.AssemblyLinearVelocity = Vector3.zero
	hrp.AssemblyAngularVelocity = Vector3.zero
	char:PivotTo(CFrame.new(dest))
end)

local function isFiniteNumber(v: unknown): boolean
	return typeof(v) == "number" and v == v and math.abs(v) < math.huge
end

teleportCityRemote.OnServerInvoke = function(player: Player, payload: unknown)
	if MatchMode.IsSurvival() then
		return { ok = false, message = "Teleporte indisponível no Modo Sobrevivência." }
	end
	if typeof(payload) ~= "table" then
		return { ok = false, message = "Destino inválido." }
	end

	local data = payload :: { [string]: unknown }
	local now = os.clock()
	local prev = lastTeleport[player]
	if prev and (now - prev) < Config.TeleportCooldown then
		return { ok = false, message = "Aguarde um instante antes de teleportar novamente." }
	end

	local targetKey = data.targetKey
	if typeof(targetKey) == "string" then
		local dest = validTargets[targetKey]
		if not dest then
			return { ok = false, message = "Local do câmpus não encontrado." }
		end
		lastTeleport[player] = now
		if Workspace.StreamingEnabled then
			pcall(function()
				player:RequestStreamAroundAsync(dest, 4)
			end)
		end
		local char = player.Character
		local hrp = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
		if not char or not hrp then
			return { ok = false, message = "Personagem indisponível." }
		end
		hrp.AssemblyLinearVelocity = Vector3.zero
		hrp.AssemblyAngularVelocity = Vector3.zero
		char:PivotTo(CFrame.new(dest))
		return {
			ok = true,
			city = "sapucaia",
			xM = math.round(dest.X * Config.METERS_PER_STUD),
			zM = math.round(dest.Z * Config.METERS_PER_STUD),
		}
	end

	local rawX = data.xM
	local rawZ = data.zM
	if not isFiniteNumber(rawX) or not isFiniteNumber(rawZ) then
		return { ok = false, message = "Coordenadas inválidas." }
	end

	local xM = rawX :: number
	local zM = rawZ :: number
	local isValid, cityId = CityManager.IsValidDestinationMeters(xM, zM)
	if not isValid then
		return { ok = false, message = "Ponto fora da área mapeada das 3 cidades." }
	end

	lastTeleport[player] = now

	-- Garante que o tile de destino esteja construído em Workspace antes de mover o personagem
	CityManager.EnsureAreaLoadedMeters(xM, zM)

	local preferRoad = if typeof(data.preferRoad) == "boolean" then data.preferRoad else true
	local char = player.Character
	local dest = CityManager.ResolveSafeLanding(xM, zM, preferRoad, char)

	if Workspace.StreamingEnabled then
		pcall(function()
			player:RequestStreamAroundAsync(dest, 4)
		end)
	end

	char = player.Character
	local hrp = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
	if not char or not hrp then
		return { ok = false, message = "Personagem indisponível." }
	end

	hrp.AssemblyLinearVelocity = Vector3.zero
	hrp.AssemblyAngularVelocity = Vector3.zero
	char:PivotTo(CFrame.new(dest))

	return {
		ok = true,
		city = cityId or "sapucaia",
		xM = math.round(dest.X * Config.METERS_PER_STUD),
		zM = math.round(dest.Z * Config.METERS_PER_STUD),
	}
end

setupInitialEnvironment()
