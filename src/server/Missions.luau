--!strict
-- Missões do dia de cada jogador: sorteio, contagem, prêmio e sequência de dias.
-- O estado vai para o cliente pelo remote MissionState.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local CreatureCatalog = require(IFSulFolder:WaitForChild("CreatureCatalog"))
local MissionCatalog = require(IFSulFolder:WaitForChild("MissionCatalog"))
local RebirthRules = require(IFSulFolder:WaitForChild("RebirthRules"))
local SafeZones = require(IFSulFolder:WaitForChild("SafeZones"))
local Cargo = require(script.Parent:WaitForChild("Cargo"))
local PlayerData = require(script.Parent:WaitForChild("PlayerData"))
local Tutorial = require(script.Parent:WaitForChild("Tutorial"))
local Remotes = require(script.Parent:WaitForChild("RemoteRegistry"))

type Profile = PlayerData.Profile

local Missions = {}

local stateRE = Remotes.Event("MissionState")

local function multiplier(profile: Profile): number
	return RebirthRules.CoinMultiplier(profile.rebirths)
end

local function streakBonus(streak: number): number
	return MissionCatalog.BONUS + MissionCatalog.STREAK_BONUS * math.min(streak, MissionCatalog.STREAK_MAX)
end

function Missions.State(profile: Profile)
	local list = {}
	for _, id in ipairs(profile.daily.picks) do
		local m = MissionCatalog.Get(id)
		if m then
			table.insert(list, {
				id = id,
				have = math.min(m.goal, math.floor(profile.daily.have[id] or 0)),
				claimed = profile.daily.claimed[id] == true,
				reward = math.round(m.reward * multiplier(profile)),
			})
		end
	end
	local _, left = MissionCatalog.Day(os.time())
	return {
		missions = list,
		bonus = math.round(streakBonus(profile.streak) * multiplier(profile)),
		bonusClaimed = profile.daily.bonus,
		streak = profile.streak,
		secondsLeft = left,
	}
end

function Missions.Publish(player: Player)
	local profile = PlayerData.Get(player)
	if profile then
		stateRE:FireClient(player, Missions.State(profile))
	end
end

-- Troca as missões na virada do dia. A sequência só continua se as três de ontem foram completadas.
function Missions.Refresh(player: Player): boolean
	local profile = PlayerData.Get(player)
	if not profile then
		return false
	end
	local day = MissionCatalog.Day(os.time())
	if profile.daily.day == day and #profile.daily.picks > 0 then
		return false
	end
	if not (profile.daily.bonus and profile.daily.day == day - 1) then
		profile.streak = 0
	end
	local cities: { [string]: boolean } = {}
	for id in pairs(profile.stations) do
		local station = SafeZones.Get(id)
		if station then
			cities[station.city] = true
		end
	end
	local picks: { string } = {}
	local left = #CreatureCatalog.List - PlayerData.CountSpecies(profile)
	for _, m in ipairs(MissionCatalog.Pick(player.UserId, day, cities, left)) do
		table.insert(picks, m.id)
	end
	profile.daily = { day = day, picks = picks, have = {}, claimed = {}, bonus = false }
	Missions.Publish(player)
	return true
end

function Missions.Track(player: Player, event: string, amount: number, context: MissionCatalog.Context?)
	Tutorial.Track(player, event, amount)
	local profile = PlayerData.Get(player)
	if not profile then
		return
	end
	local daily = profile.daily
	for _, id in ipairs(daily.picks) do
		local m = MissionCatalog.Get(id)
		if m and m.event == event and (not m.accept or m.accept(context or {})) then
			local before = daily.have[id] or 0
			if before < m.goal then
				local now = math.min(m.goal, before + amount)
				daily.have[id] = now
				-- A corrida soma poucos metros por vez: só avisa a cada 100 m
				local step = if event == "meters" then 100 else 1
				if now // step ~= before // step then
					Missions.Publish(player)
				end
				if now >= m.goal then
					Cargo.Notify(player, "mission", { text = m.text })
				end
			end
		end
	end
end

function Missions.Claim(player: Player, id: string): (boolean, string)
	local profile = PlayerData.Get(player)
	if not profile then
		return false, "Seu progresso ainda está carregando."
	end
	local daily = profile.daily
	if id == "bonus" then
		if daily.bonus or #daily.picks == 0 then
			return false, "Prêmio já resgatado."
		end
		for _, pick in ipairs(daily.picks) do
			if not daily.claimed[pick] then
				return false, "Resgate as três missões primeiro."
			end
		end
		local coins = math.round(streakBonus(profile.streak) * multiplier(profile))
		daily.bonus = true
		profile.streak += 1
		PlayerData.AddCoins(player, coins)
		Missions.Publish(player)
		return true, string.format("+%d moedas! Sequência: %d", coins, profile.streak)
	end
	local m = MissionCatalog.Get(id)
	if not m or not table.find(daily.picks, id) then
		return false, "Esta missão já mudou."
	elseif daily.claimed[id] then
		return false, "Prêmio já resgatado."
	elseif (daily.have[id] or 0) < m.goal then
		return false, "Missão ainda não concluída."
	end
	daily.claimed[id] = true
	local coins = math.round(m.reward * multiplier(profile))
	PlayerData.AddCoins(player, coins)
	Missions.Publish(player)
	return true, string.format("+%d moedas!", coins)
end

function Missions.Start()
	local function setup(player: Player)
		if PlayerData.WaitFor(player, 60) and player.Parent and not Missions.Refresh(player) then
			Missions.Publish(player)
		end
	end
	Players.PlayerAdded:Connect(setup)
	for _, player in ipairs(Players:GetPlayers()) do
		task.spawn(setup, player)
	end
	task.spawn(function()
		while true do
			task.wait(20)
			for _, player in ipairs(Players:GetPlayers()) do
				Missions.Refresh(player)
			end
		end
	end)
end

return Missions
