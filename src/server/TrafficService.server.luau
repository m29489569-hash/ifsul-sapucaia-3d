--!strict
-- Serviço de tráfego (servidor): publica templates normalizados e serve snapshots do grafo viário.
-- NÃO simula veículos e NÃO replica CFrames: toda a simulação roda no cliente e os semáforos são
-- determinísticos a partir de workspace:GetServerTimeNow().

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local TrafficConfig = require(IFSulFolder:WaitForChild("TrafficConfig"))
local TrafficTemplates = require(script.Parent:WaitForChild("TrafficTemplates"))
local TrafficSnapshot = require(script.Parent:WaitForChild("TrafficSnapshot"))
local CityManager = require(script.Parent:WaitForChild("CityManager"))

local MIN_INTERVAL = 1.2
local lastRequest: { [Player]: number } = {}

local function ensureRemotesFolder(): Folder
	local remotes = IFSulFolder:FindFirstChild("Remotes")
	if remotes and remotes:IsA("Folder") then
		return remotes
	end
	local f = Instance.new("Folder")
	f.Name = "Remotes"
	f.Parent = IFSulFolder
	return f
end

local function isFiniteNumber(v: any): boolean
	return type(v) == "number" and v == v and math.abs(v) < 1e7
end

CityManager.Init()

local remotes = ensureRemotesFolder()
local existingRf = remotes:FindFirstChild(TrafficConfig.SNAPSHOT_REMOTE_NAME)
local snapshotRF: RemoteFunction
if existingRf and existingRf:IsA("RemoteFunction") then
	snapshotRF = existingRf
else
	snapshotRF = Instance.new("RemoteFunction")
	snapshotRF.Name = TrafficConfig.SNAPSHOT_REMOTE_NAME
	snapshotRF.Parent = remotes
end

-- Os templates precisam estar prontos antes de qualquer cliente tentar consumir.
task.spawn(TrafficTemplates.Publish)

snapshotRF.OnServerInvoke = function(player: Player, x: any, z: any, knownVersion: any, knownCx: any, knownCz: any): any
	if not (isFiniteNumber(x) and isFiniteNumber(z)) then
		return nil
	end
	local now = os.clock()
	local last = lastRequest[player]
	if last and now - last < MIN_INTERVAL then
		return nil
	end
	lastRequest[player] = now

	local kv = if isFiniteNumber(knownVersion) then knownVersion :: number else nil
	local kx = if isFiniteNumber(knownCx) then knownCx :: number else nil
	local kz = if isFiniteNumber(knownCz) then knownCz :: number else nil
	local snap = TrafficSnapshot.Get(x :: number, z :: number, kv, kx, kz)
	if snap == nil then
		return { unchanged = true }
	end
	return snap
end

Players.PlayerRemoving:Connect(function(player: Player)
	lastRequest[player] = nil
end)
