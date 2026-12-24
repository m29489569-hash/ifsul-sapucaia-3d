--!strict
-- Evento da lenda: a cada 10 a 15 minutos uma criatura gigante desperta perto de uma estação.
-- Todos podem laçá-la ao mesmo tempo. Quem ajuda ganha moedas; quem mais ajudou leva a lenda nas costas,
-- e aí ela pode ser roubada como qualquer outra captura.
-- Atributos no Workspace: LegendPhase ("soon" | "awake" | nil), LegendName, LegendPlace, LegendEndsAt, LegendHealth, LegendId.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local Config = require(IFSulFolder:WaitForChild("Config"))
local CreatureCatalog = require(IFSulFolder:WaitForChild("CreatureCatalog"))
local LassoMath = require(IFSulFolder:WaitForChild("LassoMath"))
local RebirthRules = require(IFSulFolder:WaitForChild("RebirthRules"))
local SafeZones = require(IFSulFolder:WaitForChild("SafeZones"))
local ShopCatalog = require(IFSulFolder:WaitForChild("ShopCatalog"))
local Cargo = require(script.Parent:WaitForChild("Cargo"))
local CityManager = require(script.Parent:WaitForChild("CityManager"))
local CreatureField = require(script.Parent:WaitForChild("CreatureField"))
local Missions = require(script.Parent:WaitForChild("Missions"))
local PlayerData = require(script.Parent:WaitForChild("PlayerData"))
local Remotes = require(script.Parent:WaitForChild("RemoteRegistry"))
local RoadRoute = require(script.Parent:WaitForChild("RoadRoute"))

local FIRST_DELAY = 240
local INTERVAL_MIN, INTERVAL_MAX = 600, 900
local WARNING_SECONDS = 60
local AWAKE_SECONDS = 150
local SPEED = 46 -- quem laça é arrastado, então até iniciantes acompanham
local POWER = 0.95
local HEALTH = 16 -- segundos de puxada ideal para um jogador sozinho
local ROUTE_LENGTH = 2600
local RETRY_SECONDS = 2.5
local HELP_POOL = 900 -- moedas para quem mais ajudou; os demais recebem proporcionalmente
local LEGENDS = {
	sapucaia = { "boitata", "dragao_plastico" },
	sao_leopoldo = { "dragao_sinos", "locomotiva" },
	portao = { "guardiao", "mula" },
} :: { [string]: { string } }

type Fight = CreatureField.Fight

local pullRE = Remotes.Event("LassoPull")
local bumpRE = Remotes.Event("LassoBump")
local resultRE = Remotes.Event("LassoResult")
local stateURE = Remotes.Unreliable("LassoState")
local announceRE = Remotes.Event("CatchAnnounce")

local rng = Random.new()
local legend: CreatureField.Creature? = nil
local fights: { [Player]: Fight } = {}
local damage: { [Player]: number } = {}
local retryAt: { [Player]: number } = {}
local totalDamage = 0
local needed = HEALTH

local function publish(phase: string?, name: string?, place: string?, endsAt: number?)
	Workspace:SetAttribute("LegendName", name)
	Workspace:SetAttribute("LegendPlace", place)
	Workspace:SetAttribute("LegendEndsAt", endsAt)
	Workspace:SetAttribute("LegendHealth", if phase then 1 else nil)
	Workspace:SetAttribute("LegendId", if legend then legend.id else nil)
	Workspace:SetAttribute("LegendPhase", phase)
end

local function refreshHooks(c: CreatureField.Creature)
	table.clear(c.hooks)
	for player in pairs(fights) do
		table.insert(c.hooks, player.UserId)
	end
	CreatureField.BroadcastHooks(c)
end

local function release(player: Player, reason: string?)
	if not fights[player] then
		return
	end
	fights[player] = nil
	retryAt[player] = os.clock() + RETRY_SECONDS
	player:SetAttribute("Lassoing", nil)
	player:SetAttribute("TowSpeed", nil)
	if reason and player.Parent then
		resultRE:FireClient(player, reason, {})
	end
	if legend then
		refreshHooks(legend)
	end
end

local function health(): number
	return math.clamp(1 - totalDamage / needed, 0, 1)
end

local function hook(player: Player, root: BasePart, perfect: boolean)
	local c = legend
	if not c or c.mode ~= "run" or fights[player] then
		resultRE:FireClient(player, "asleep", {})
		return
	end
	if os.clock() < (retryAt[player] or 0) then
		resultRE:FireClient(player, "wait", {})
		return
	end
	-- Cada participante novo deixa a lenda mais resistente, mas menos do que ele próprio ajuda
	if not damage[player] then
		damage[player] = 0
		local count = 0
		for _ in pairs(damage) do
			count += 1
		end
		local ratio = totalDamage / needed
		needed = HEALTH * count ^ 0.75
		totalDamage = ratio * needed
	end
	local lasso = ShopCatalog.GetOrDefault(player:GetAttribute("Lasso"))
	local params: LassoMath.Params = {
		power = POWER / lasso.control,
		drain = lasso.strength / needed,
		seed = rng:NextInteger(1, 900000),
		timeout = 100000,
	}
	local state = LassoMath.NewState(false)
	state.stamina = math.max(0.01, health())
	local rope = CreatureField.Distance(root.Position, CreatureField.PositionAt(c, CreatureField.Now()))
	fights[player] = {
		player = player,
		params = params,
		state = state,
		pulling = false,
		perfect = perfect,
		rope = rope,
		farSeconds = 0,
		lastBump = 0,
		lastSync = 0,
	}
	player:SetAttribute("Lassoing", true)
	player:SetAttribute("TowSpeed", SPEED)
	resultRE:FireClient(player, "hooked", { id = c.id, params = params, perfect = perfect, rope = rope, stamina = state.stamina })
	refreshHooks(c)
end

pullRE.OnServerEvent:Connect(function(player: Player, pulling: unknown)
	local fight = fights[player]
	if fight and typeof(pulling) == "boolean" then
		fight.pulling = pulling
	end
end)

bumpRE.OnServerEvent:Connect(function(player: Player)
	local fight = fights[player]
	if fight and os.clock() - fight.lastBump > 0.8 then
		fight.lastBump = os.clock()
		fight.state.tension += LassoMath.BUMP_TENSION
	end
end)

local function stepFight(c: CreatureField.Creature, fight: Fight, dt: number, now: number)
	local player = fight.player
	local root = CreatureField.RootOf(player)
	if not root then
		release(player, "escaped")
		return
	end
	local distance = CreatureField.Distance(CreatureField.PositionAt(c, now), root.Position)
	fight.farSeconds = if distance > fight.rope + 110 then fight.farSeconds + dt else 0
	if fight.farSeconds > 3 then
		release(player, "far")
		return
	end
	local state = fight.state
	fight.params.drain = ShopCatalog.GetOrDefault(player:GetAttribute("Lasso")).strength / needed
	state.stamina = 1
	local outcome = LassoMath.Step(fight.params, state, dt, fight.pulling)
	local dealt = math.max(0, 1 - state.stamina) * needed
	damage[player] = (damage[player] or 0) + dealt
	totalDamage += dealt
	state.stamina = health()
	if outcome then
		release(player, outcome)
	elseif os.clock() - fight.lastSync > 0.12 then
		fight.lastSync = os.clock()
		stateURE:FireClient(player, state.tension, state.stamina, state.time)
	end
end

local function rewardAll(c: CreatureField.Creature): { [Player]: boolean }
	local rewarded: { [Player]: boolean } = {}
	local ranking: { Player } = {}
	for player, amount in pairs(damage) do
		if player.Parent and amount > 0 and PlayerData.Get(player) then
			table.insert(ranking, player)
		end
	end
	table.sort(ranking, function(a, b)
		return damage[a] > damage[b]
	end)
	local top = ranking[1]
	if not top then
		return rewarded
	end
	local sp = c.species
	local kg = sp.massMin + (sp.massMax - sp.massMin) * rng:NextNumber(0.6, 1)
	for place, player in ipairs(ranking) do
		local profile = PlayerData.Get(player)
		local share = damage[player] / damage[top]
		if profile and share >= 0.05 then
			local coins = math.round(HELP_POOL * (0.25 + 0.75 * share) * RebirthRules.CoinMultiplier(profile.rebirths))
			local carries = false
			if place == 1 then
				local value = math.max(sp.coins, 2500)
				carries = Cargo.Add(player, { species = sp.id, kg = kg, coins = value, paid = false })
				if not carries then
					coins += value -- costas cheias: recebe na hora
				end
			end
			PlayerData.AddCoins(player, coins)
			local isNew, isRecord, record = PlayerData.RecordCatch(player, sp.id, kg)
			Missions.Track(player, "legend", 1)
			Missions.Track(player, "catch", 1, { rank = CreatureCatalog.RarityRank[sp.rarity], city = c.city })
			if isNew then
				Missions.Track(player, "species", 1)
			end
			rewarded[player] = true
			resultRE:FireClient(player, "caught", {
				species = sp.id,
				kg = kg,
				coins = coins,
				isNew = isNew,
				isRecord = isRecord,
				record = record,
				legend = true,
				place = place,
				carries = carries,
			})
		end
	end
	announceRE:FireAllClients(top.DisplayName, sp.id, kg)
	return rewarded
end

-- Estação mais perto de quem está jogando, para todos conseguirem chegar
local function chooseStation(): SafeZones.Station?
	local best: SafeZones.Station? = nil
	local bestScore = math.huge
	for _, station in ipairs(SafeZones.List) do
		local score = rng:NextNumber(0, 3500)
		local count = 0
		for _, player in ipairs(Players:GetPlayers()) do
			local root = CreatureField.RootOf(player)
			if root then
				score += CreatureField.Distance(root.Position, station.cframe.Position)
				count += 1
			end
		end
		if count > 0 and score < bestScore then
			best = station
			bestScore = score
		end
	end
	return best
end

local function routeFrom(position: Vector3, heading: Vector3): { Vector3 }?
	CityManager.EnsureAreaLoadedMeters(position.X * Config.METERS_PER_STUD, position.Z * Config.METERS_PER_STUD)
	local best: { Vector3 }? = nil
	local bestLength = 0
	-- Entre algumas rotas possíveis fica a mais longa: a lenda não deve parar em rua sem saída
	for _ = 1, 4 do
		local points = RoadRoute.Build(position, heading.X, heading.Z, ROUTE_LENGTH, rng)
		if points then
			local length = 0
			for i = 2, #points do
				length += (points[i] - points[i - 1]).Magnitude
			end
			if length > bestLength then
				best = points
				bestLength = length
			end
		end
		heading = Vector3.new(-heading.Z, 0, heading.X)
	end
	return best
end

local function runEvent(): boolean
	local station = chooseStation()
	local options = if station then LEGENDS[station.city] else nil
	local species = if options then CreatureCatalog.Get(options[rng:NextInteger(1, #options)]) else nil
	if not station or not species then
		return false
	end
	CityManager.EnsureAreaLoadedMeters(station.x, station.z)
	local angle = rng:NextNumber(0, 2 * math.pi)
	local start = station.cframe.Position + Vector3.new(math.cos(angle), 0, math.sin(angle)) * (SafeZones.RADIUS + 60)
	local firstRoute = routeFrom(start, start - station.cframe.Position)
	if not firstRoute or #firstRoute < 3 then
		return false
	end
	table.remove(firstRoute, 1) -- começa já em cima da rua

	table.clear(damage)
	table.clear(retryAt)
	totalDamage = 0
	needed = HEALTH
	local c = CreatureField.New(species, firstRoute[1], 1, station.city)
	c.speed = SPEED
	c.onHook = hook
	legend = c
	CreatureField.Broadcast(c)
	publish("soon", species.name, station.name, CreatureField.Now() + WARNING_SECONDS)
	-- Mantém o bairro carregado enquanto os jogadores chegam
	for _ = 1, WARNING_SECONDS // 10 do
		task.wait(10)
		CityManager.EnsureAreaLoadedMeters(station.x, station.z)
	end

	local endsAt = CreatureField.Now() + AWAKE_SECONDS
	publish("awake", species.name, station.name, endsAt)
	CreatureField.Run(c, firstRoute, CreatureField.Now())
	local lastArea = os.clock()
	local caught = false
	while CreatureField.Now() < endsAt and not caught do
		local dt = math.min(RunService.Heartbeat:Wait(), 0.1)
		local now = CreatureField.Now()
		for _, fight in pairs(table.clone(fights)) do
			if fights[fight.player] == fight then
				stepFight(c, fight, dt, now)
			end
		end
		local shown = math.ceil(health() * 200) / 200
		if Workspace:GetAttribute("LegendHealth") ~= shown then
			Workspace:SetAttribute("LegendHealth", shown)
		end
		caught = health() <= 0
		local path = c.path
		if path and not caught then
			local traveled = CreatureField.Traveled(c, now)
			if traveled >= path.length then
				local last = path.points[#path.points]
				local heading = last - path.points[#path.points - 1]
				local points = routeFrom(last, heading)
				if points then
					CreatureField.Run(c, points, CreatureField.Now())
				end
			elseif os.clock() - lastArea > 6 then
				lastArea = os.clock()
				local position = CreatureField.PositionAt(c, now)
				task.spawn(
					CityManager.EnsureAreaLoadedMeters,
					position.X * Config.METERS_PER_STUD,
					position.Z * Config.METERS_PER_STUD
				)
			end
		end
	end

	legend = nil
	local rewarded = if caught then rewardAll(c) else {}
	for player in pairs(table.clone(fights)) do
		release(player, if rewarded[player] then nil elseif caught then "legendover" else "legendgone")
	end
	if not caught then
		for _, player in ipairs(Players:GetPlayers()) do
			Cargo.Notify(player, "legendgone", { name = species.name })
		end
	end
	CreatureField.Remove(c)
	publish(nil, nil, nil, nil)
	return true
end

Players.PlayerRemoving:Connect(function(player: Player)
	release(player, nil)
	damage[player] = nil
	retryAt[player] = nil
end)

local wait = FIRST_DELAY
while true do
	-- LegendNow (atributo no Workspace) adianta o evento, só no Studio, para testes
	local deadline = os.clock() + wait
	while os.clock() < deadline and not (RunService:IsStudio() and Workspace:GetAttribute("LegendNow") == true) do
		task.wait(1)
	end
	Workspace:SetAttribute("LegendNow", nil)
	-- Sem jogadores ou sem rua no ponto sorteado: tenta de novo em seguida
	wait = if runEvent() then rng:NextInteger(INTERVAL_MIN, INTERVAL_MAX) else 10
end
