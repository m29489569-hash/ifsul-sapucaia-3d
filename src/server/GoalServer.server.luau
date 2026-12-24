--!strict
-- Metas: resgate das missões do dia e renascimento, sempre conferidos no servidor.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local RebirthRules = require(IFSulFolder:WaitForChild("RebirthRules"))
local SpeedCurve = require(IFSulFolder:WaitForChild("SpeedCurve"))
local Missions = require(script.Parent:WaitForChild("Missions"))
local PlayerData = require(script.Parent:WaitForChild("PlayerData"))
local Remotes = require(script.Parent:WaitForChild("RemoteRegistry"))

local claimRF = Remotes.Function("MissionClaim")
local rebirthRF = Remotes.Function("Rebirth")
local missionGetRF = Remotes.Function("MissionGet")
local rebornRE = Remotes.Event("RebirthAnnounce")

claimRF.OnServerInvoke = function(player: Player, id: unknown)
	if typeof(id) ~= "string" then
		return { ok = false, message = "Missão inválida." }
	end
	local ok, message = Missions.Claim(player, id)
	return { ok = ok, message = message }
end

-- Para quando a interface termina de carregar depois do primeiro envio
missionGetRF.OnServerInvoke = function(player: Player)
	local profile = PlayerData.WaitFor(player, 45)
	return if profile and #profile.daily.picks > 0 then Missions.State(profile) else nil
end

rebirthRF.OnServerInvoke = function(player: Player)
	local profile = PlayerData.Get(player)
	if not profile then
		return { ok = false, message = "Seu progresso ainda está carregando." }
	elseif player:GetAttribute("Lassoing") == true then
		return { ok = false, message = "Termine a disputa antes." }
	end
	local kmh = SpeedCurve.ToKmh(SpeedCurve.MaxSpeed(profile.points))
	if not RebirthRules.CanRebirth(profile.rebirths, kmh, PlayerData.CountSpecies(profile)) then
		return { ok = false, message = "Você ainda não cumpriu os requisitos." }
	end
	profile.rebirths += 1
	profile.points = 0
	PlayerData.PublishProgress(player)
	Missions.Publish(player) -- os prêmios cresceram
	rebornRE:FireAllClients(player.UserId, player.DisplayName, profile.rebirths)
	return { ok = true, rebirths = profile.rebirths }
end

-- Quantas espécies e renascimentos cada um tem fica público no Player
local function setup(player: Player)
	if PlayerData.WaitFor(player, 60) and player.Parent then
		PlayerData.PublishProgress(player)
	end
end
Players.PlayerAdded:Connect(setup)
for _, player in ipairs(Players:GetPlayers()) do
	task.spawn(setup, player)
end
Missions.Start()
