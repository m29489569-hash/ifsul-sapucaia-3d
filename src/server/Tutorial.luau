--!strict
-- Tutorial de iniciante: conta os passos no servidor, paga o prêmio e publica o passo atual no Player.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local TutorialSteps = require(IFSulFolder:WaitForChild("TutorialSteps"))
local Cargo = require(script.Parent:WaitForChild("Cargo"))
local PlayerData = require(script.Parent:WaitForChild("PlayerData"))
local Remotes = require(script.Parent:WaitForChild("RemoteRegistry"))

local Tutorial = {}

local actionRE = Remotes.Event("TutorialAction")
local have: { [Player]: number } = {}

local function publish(player: Player)
	local profile = PlayerData.Get(player)
	local active = profile ~= nil and profile.tutorial < TutorialSteps.DONE
	player:SetAttribute("TutorialHave", if active then math.floor(have[player] or 0) else nil)
	player:SetAttribute("Tutorial", if active and profile then profile.tutorial else nil)
end

function Tutorial.Track(player: Player, event: string, amount: number)
	local profile = PlayerData.Get(player)
	local step = if profile then TutorialSteps.List[profile.tutorial] else nil
	if not profile or not step or step.event ~= event then
		return
	end
	local before = have[player] or 0
	local now = before + amount
	have[player] = now
	if now < step.goal then
		if now // 10 ~= before // 10 then
			publish(player)
		end
		return
	end
	have[player] = 0
	profile.tutorial += 1
	PlayerData.AddCoins(player, step.reward)
	Cargo.Notify(player, "tutorial", { coins = step.reward, done = profile.tutorial >= TutorialSteps.DONE })
	publish(player)
end

function Tutorial.Start()
	-- O cliente só avisa que abriu as Metas ou que quer pular; os outros passos o servidor vê sozinho
	actionRE.OnServerEvent:Connect(function(player: Player, action: unknown)
		if action == "goals" then
			Tutorial.Track(player, "goals", 1)
		elseif action == "skip" then
			local profile = PlayerData.Get(player)
			if profile then
				profile.tutorial = math.max(profile.tutorial, TutorialSteps.DONE)
				publish(player)
			end
		end
	end)
	local function setup(player: Player)
		if PlayerData.WaitFor(player, 60) and player.Parent then
			publish(player)
		end
	end
	Players.PlayerAdded:Connect(setup)
	for _, player in ipairs(Players:GetPlayers()) do
		task.spawn(setup, player)
	end
	Players.PlayerRemoving:Connect(function(player: Player)
		have[player] = nil
	end)
end

return Tutorial
