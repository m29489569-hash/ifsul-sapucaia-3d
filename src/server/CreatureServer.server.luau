--!strict
-- Criaturas comuns: aparição, arremesso, disputa e captura, com o servidor como autoridade.
-- O estado de cada criatura fica em CreatureField; a lenda do evento fica em LegendServer.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local Config = require(IFSulFolder:WaitForChild("Config"))
local CreatureCatalog = require(IFSulFolder:WaitForChild("CreatureCatalog"))
local LassoMath = require(IFSulFolder:WaitForChild("LassoMath"))
local Mutations = require(IFSulFolder:WaitForChild("Mutations"))
local RebirthRules = require(IFSulFolder:WaitForChild("RebirthRules"))
local RoadGraph = require(IFSulFolder:WaitForChild("RoadGraph"))
local RoutePath = require(IFSulFolder:WaitForChild("RoutePath"))
local SafeZones = require(IFSulFolder:WaitForChild("SafeZones"))
local ShopCatalog = require(IFSulFolder:WaitForChild("ShopCatalog"))
local SpeedCurve = require(IFSulFolder:WaitForChild("SpeedCurve"))
local Cargo = require(script.Parent:WaitForChild("Cargo"))
local CreatureField = require(script.Parent:WaitForChild("CreatureField"))
local Missions = require(script.Parent:WaitForChild("Missions"))
local PlayerData = require(script.Parent:WaitForChild("PlayerData"))
local Remotes = require(script.Parent:WaitForChild("RemoteRegistry"))
local RoadGraphManager = require(script.Parent:WaitForChild("RoadGraphManager"))
local RoadRoute = require(script.Parent:WaitForChild("RoadRoute"))

type Creature = CreatureField.Creature
type Fight = CreatureField.Fight

local NEAR_RADIUS = 300
local SPAWN_RADIUS = 750
local MIN_PLAYER_DISTANCE = 70
local COUNT_RADIUS = 850
local TARGET_PER_PLAYER = 9
local DESPAWN_RADIUS = 1300
local MAX_AGE_SECONDS = 300
local CAST_COOLDOWN = 0.7
local MAX_FAILS = 2
local RARE_MUTATION_VALUE = 7 -- Raio e Arco-íris (não aparecem perto do câmpus)
local FLAT = Vector3.new(1, 0, 1)
local CAMPUS_STATION = SafeZones.Get(SafeZones.HOME)
local CAMPUS_CENTER = if CAMPUS_STATION then CAMPUS_STATION.cframe.Position else Vector3.new()

local castRE = Remotes.Event("LassoCast")
local pullRE = Remotes.Event("LassoPull")
local bumpRE = Remotes.Event("LassoBump")
local resultRE = Remotes.Event("LassoResult")
local stateURE = Remotes.Unreliable("LassoState")
local announceRE = Remotes.Event("CatchAnnounce")
local albumRF = Remotes.Function("AlbumGet")

local rng = Random.new()
local creatures = CreatureField.All
local fightByPlayer: { [Player]: Creature } = {}
local lastCast: { [Player]: number } = {}

local serverNow = CreatureField.Now
local rootOf = CreatureField.RootOf
local traveled = CreatureField.Traveled
local positionAt = CreatureField.PositionAt
local broadcast = CreatureField.Broadcast
local remove = CreatureField.Remove
local setIdle = CreatureField.SetIdle

-- ===================== Aparição =====================

-- As ruas do grafo levam a cidade no identificador do tile ("portao:12_-30"); as do câmpus são de Sapucaia
local function cityOf(edge: RoadGraphManager.ActiveRoadEdge): string?
	local prefix = string.match(edge.tileUid, "^([%w_]+):")
	return if prefix == "campus" then "sapucaia" else prefix
end

local function trySpawnNear(center: Vector3, radius: number, luck: number): Creature?
	local spot, active = RoadRoute.RandomSidewalkSpot(center, radius, rng, function(edge)
		return cityOf(edge) ~= nil
	end)
	if not spot or not active or ((spot - center) * FLAT).Magnitude > radius then
		return nil
	end
	for _, player in ipairs(Players:GetPlayers()) do
		local root = rootOf(player)
		if root and ((root.Position - spot) * FLAT).Magnitude < MIN_PLAYER_DISTANCE then
			return nil
		end
	end
	local rclass = active.edge.rclass
	local isAvenue = rclass >= RoadGraph.ROAD_CLASS_IDS.motorway and rclass <= RoadGraph.ROAD_CLASS_IDS.secondary
	local city = cityOf(active) or "sapucaia"
	local campusMeters = ((spot - CAMPUS_CENTER) * FLAT).Magnitude * Config.METERS_PER_STUD
	local species = CreatureCatalog.Roll(rng, city, active.edge.isCampusAnchor == true, isAvenue, campusMeters)
	local maxMutation = if campusMeters < CreatureCatalog.CAMPUS_MID_METERS then RARE_MUTATION_VALUE else nil
	local c = CreatureField.New(species, spot, rng:NextNumber() ^ 2, city, Mutations.Roll(rng, luck, maxMutation))
	broadcast(c)
	return c
end

local function populate(player: Player)
	local root = rootOf(player)
	if not root then
		return
	end
	local now = serverNow()
	local count, near = 0, 0
	for _, c in pairs(creatures) do
		local d = ((positionAt(c, now) - root.Position) * FLAT).Magnitude
		if d < COUNT_RADIUS then
			count += 1
			if d < NEAR_RADIUS then
				near += 1
			end
		end
	end
	local profile = PlayerData.Get(player)
	local luck = RebirthRules.Luck(if profile then profile.rebirths else 0)
	local spawned = 0
	for _ = 1, 8 do
		if count + spawned >= TARGET_PER_PLAYER or spawned >= 3 then
			break
		end
		-- Sempre deve haver algo por perto para quem ainda é lento
		local wantNear = near < 2
		if trySpawnNear(root.Position, if wantNear then NEAR_RADIUS else SPAWN_RADIUS, luck) then
			spawned += 1
			if wantNear then
				near += 1
			end
		end
	end
end

local function cleanup()
	local now = serverNow()
	local positions: { Vector3 } = {}
	for _, player in ipairs(Players:GetPlayers()) do
		local root = rootOf(player)
		if root then
			table.insert(positions, root.Position)
		end
	end
	for _, c in pairs(creatures) do
		if c.mode ~= "fight" and not c.onHook then
			local position = positionAt(c, now)
			local nearest = math.huge
			for _, p in ipairs(positions) do
				nearest = math.min(nearest, ((p - position) * FLAT).Magnitude)
			end
			if nearest > DESPAWN_RADIUS or (now - c.bornAt > MAX_AGE_SECONDS and nearest > 200) then
				remove(c)
			end
		end
	end
end

-- ===================== Disputa =====================

local function endFight(c: Creature)
	local fight = c.fight
	if fight then
		fightByPlayer[fight.player] = nil
		fight.player:SetAttribute("Lassoing", nil)
		fight.player:SetAttribute("TowSpeed", nil)
	end
	c.fight = nil
end

local function rewardCatch(c: Creature, fight: Fight)
	local player = fight.player
	local profile = PlayerData.Get(player)
	if not profile then
		return
	end
	local sp = c.species
	local m = Mutations.Get(c.mutation)
	local kg = (sp.massMin + (sp.massMax - sp.massMin) * c.mass) * (if m then m.mass else 1)
	local coins = math.round(
		sp.coins
			* (1 + 0.6 * c.mass)
			* (if fight.perfect then 1.2 else 1)
			* (if m then m.value else 1)
			* RebirthRules.CoinMultiplier(profile.rebirths)
	)
	local isNew, isRecord, record = PlayerData.RecordCatch(player, sp.id, kg, c.mutation)
	Cargo.Add(player, { species = sp.id, kg = kg, coins = coins, paid = false, mutation = c.mutation })

	resultRE:FireClient(player, "caught", {
		species = sp.id,
		mutation = c.mutation,
		kg = kg,
		coins = coins,
		isNew = isNew,
		isRecord = isRecord,
		record = record,
	})
	-- O servidor inteiro só fica sabendo do que é excepcional
	if CreatureCatalog.RarityRank[sp.rarity] >= 5 or (m and m.value >= 7) then
		announceRE:FireAllClients(player.DisplayName, sp.id, kg, c.mutation)
	end

	Missions.Track(player, "catch", 1, {
		rank = CreatureCatalog.RarityRank[sp.rarity],
		city = c.city,
		mutation = c.mutation,
	})
	if fight.perfect then
		Missions.Track(player, "perfect", 1)
	end
	if isNew then
		Missions.Track(player, "species", 1)
	end
end

local function failFight(c: Creature, fight: Fight, reason: string, now: number)
	local distance = traveled(c, now)
	local path = c.path
	endFight(c)
	if fight.player.Parent then
		resultRE:FireClient(fight.player, reason, { species = c.species.id })
	end
	c.fails += 1
	if c.fails >= MAX_FAILS or not path then
		remove(c)
		return
	end
	-- Continua fugindo mais um pouco pela mesma rota e depois para, dando uma segunda chance
	local points = { (RoutePath.Sample(path, distance)) }
	for d = 20, 140, 20 do
		if distance + d < path.length then
			table.insert(points, (RoutePath.Sample(path, distance + d)))
		end
	end
	if #points >= 2 then
		CreatureField.Run(c, points, now)
	else
		setIdle(c, points[1])
		broadcast(c)
	end
end

local function startFight(player: Player, c: Creature, playerPosition: Vector3, perfect: boolean, now: number): boolean
	local m = Mutations.Get(c.mutation)
	local flee = c.species.flee * (if m then m.flee else 1)
	local from = playerPosition * FLAT
	local at = positionAt(c, now)
	local away = at - from
	local route = RoadRoute.Build(at, away.X, away.Z, flee * LassoMath.TIMEOUT_SECONDS * 0.8, rng)
	local points = { from }
	if away.Magnitude < 1 then
		at += Vector3.new(1, 0, 0)
	end
	if route then
		table.move(route, 1, #route, 2, points)
	else
		table.insert(points, at) -- sem rua por perto: a disputa acontece parada
	end

	local lasso = ShopCatalog.GetOrDefault(player:GetAttribute("Lasso"))
	local profile = PlayerData.Get(player)
	local playerSpeed = SpeedCurve.MaxSpeed(if profile then profile.points else 0)
	local sp = c.species
	-- A primeira captura da vida é mais fácil: serve para aprender a segurar e soltar
	local first = profile ~= nil and next(profile.catches) == nil
	local params = LassoMath.NewParams(
		sp.power * (if m then m.power else 1) * (if first then 0.65 else 1),
		sp.stamina * (if first then 0.75 else 1),
		flee,
		playerSpeed,
		lasso.strength,
		lasso.control,
		rng:NextInteger(1, 900000)
	)
	local rope = (at - from).Magnitude
	c.mode = "fight"
	c.path = RoutePath.New(points)
	c.startAt = now + LassoMath.THROW_SECONDS
	c.offset = rope
	c.speed = flee
	c.fight = {
		player = player,
		params = params,
		state = LassoMath.NewState(perfect),
		pulling = false,
		perfect = perfect,
		rope = rope,
		farSeconds = 0,
		lastBump = 0,
		lastSync = 0,
	}
	fightByPlayer[player] = c
	player:SetAttribute("Lassoing", true)
	player:SetAttribute("TowSpeed", flee)
	broadcast(c)
	resultRE:FireClient(player, "hooked", { id = c.id, params = params, perfect = perfect, rope = rope })
	return true
end

castRE.OnServerEvent:Connect(function(player: Player, id: unknown, power: unknown, castSeed: unknown, held: unknown)
	if typeof(id) ~= "number" or typeof(power) ~= "number" or power ~= power then
		return
	end
	local clock = os.clock()
	if clock - (lastCast[player] or 0) < CAST_COOLDOWN then
		return
	end
	lastCast[player] = clock

	local c = creatures[id]
	local root = rootOf(player)
	if not root or fightByPlayer[player] or not PlayerData.Get(player) then
		return
	end
	if player:GetAttribute("Lassoing") == true then
		return
	end
	if not c or c.mode == "fight" then
		resultRE:FireClient(player, "gone", {})
		return
	end
	if not c.onHook and Cargo.IsFull(player) then
		resultRE:FireClient(player, "full", {})
		return
	end
	local now = serverNow()
	local lasso = ShopCatalog.GetOrDefault(player:GetAttribute("Lasso"))
	local at = positionAt(c, now)
	local distance = ((at - root.Position) * FLAT).Magnitude
	if distance > lasso.range * 1.12 + 8 then
		resultRE:FireClient(player, "far", {})
		return
	end
	-- Folga extra para compensar a latência entre a posição vista e a posição no servidor
	local seed = if typeof(castSeed) == "number" and castSeed == castSeed then math.floor(math.abs(castSeed)) % 900000 else nil
	local heldSeconds = if typeof(held) == "number" and held == held then math.clamp(held, 0, 15) else 0
	local targetPower = LassoMath.TargetPowerAt(distance, lasso.range, seed, heldSeconds)
	local difference = math.clamp(power, 0, 1) - targetPower
	if math.abs(difference) > LassoMath.HIT_TOLERANCE + 0.06 then
		resultRE:FireClient(player, if difference < 0 then "weak" else "strong", {})
		if c.mode == "idle" and not c.onHook then
			local away = at - root.Position
			local route = RoadRoute.Build(at, away.X, away.Z, 110, rng)
			if route then
				CreatureField.Run(c, route, now)
			end
		end
		return
	end
	local perfect = math.abs(difference) <= LassoMath.PERFECT_TOLERANCE + 0.02
	if c.onHook then
		c.onHook(player, root, perfect)
	else
		startFight(player, c, root.Position, perfect, now)
	end
end)

pullRE.OnServerEvent:Connect(function(player: Player, pulling: unknown)
	local c = fightByPlayer[player]
	if c and c.fight and typeof(pulling) == "boolean" then
		c.fight.pulling = pulling
	end
end)

bumpRE.OnServerEvent:Connect(function(player: Player)
	local c = fightByPlayer[player]
	local fight = if c then c.fight else nil
	local clock = os.clock()
	if fight and clock - fight.lastBump > 0.8 then
		fight.lastBump = clock
		fight.state.tension += LassoMath.BUMP_TENSION
	end
end)

albumRF.OnServerInvoke = function(player: Player)
	local profile = PlayerData.WaitFor(player, 45)
	return if profile then profile.catches else {}
end

local function stepFight(c: Creature, fight: Fight, dt: number, now: number)
	local player = fight.player
	local root = rootOf(player)
	if not root then
		failFight(c, fight, "escaped", now)
		return
	end
	if now < c.startAt then
		return
	end
	local distance = ((positionAt(c, now) - root.Position) * FLAT).Magnitude
	fight.farSeconds = if distance > fight.rope + 90 then fight.farSeconds + dt else 0
	if fight.farSeconds > 2.5 then
		failFight(c, fight, "far", now)
		return
	end

	local outcome = LassoMath.Step(fight.params, fight.state, dt, fight.pulling)
	if outcome == "caught" then
		endFight(c)
		rewardCatch(c, fight)
		remove(c)
	elseif outcome then
		failFight(c, fight, outcome, now)
	elseif os.clock() - fight.lastSync > 0.12 then
		fight.lastSync = os.clock()
		stateURE:FireClient(player, fight.state.tension, fight.state.stamina, fight.state.time)
	end
end

RunService.Heartbeat:Connect(function(dt: number)
	local now = serverNow()
	local step = math.min(dt, 0.1)
	for _, c in pairs(table.clone(fightByPlayer)) do
		if c.fight then
			stepFight(c, c.fight, step, now)
		end
	end
	for _, c in pairs(creatures) do
		if c.mode == "run" and not c.onHook and c.path and traveled(c, now) >= c.path.length then
			setIdle(c, c.path.points[#c.path.points])
			broadcast(c)
		end
	end
end)

Players.PlayerRemoving:Connect(function(player: Player)
	local c = fightByPlayer[player]
	if c and c.fight then
		failFight(c, c.fight, "escaped", serverNow())
	end
	lastCast[player] = nil
end)

while true do
	task.wait(1.5)
	cleanup()
	for _, player in ipairs(Players:GetPlayers()) do
		populate(player)
	end
end
