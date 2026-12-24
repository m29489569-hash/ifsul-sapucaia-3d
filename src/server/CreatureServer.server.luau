--!strict
-- Criaturas e disputa do laço, com o servidor como autoridade.
-- As criaturas não são Instances no servidor: cada uma é um estado (parada, fugindo ou laçada) com rota
-- e horário de início, e todos os clientes calculam a mesma posição a partir de GetServerTimeNow().

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local CreatureCatalog = require(IFSulFolder:WaitForChild("CreatureCatalog"))
local LassoMath = require(IFSulFolder:WaitForChild("LassoMath"))
local RoadGraph = require(IFSulFolder:WaitForChild("RoadGraph"))
local RoutePath = require(IFSulFolder:WaitForChild("RoutePath"))
local ShopCatalog = require(IFSulFolder:WaitForChild("ShopCatalog"))
local SpeedCurve = require(IFSulFolder:WaitForChild("SpeedCurve"))
local PlayerData = require(script.Parent:WaitForChild("PlayerData"))
local Remotes = require(script.Parent:WaitForChild("RemoteRegistry"))
local RoadRoute = require(script.Parent:WaitForChild("RoadRoute"))

local CITY_PREFIX = "sapucaia:" -- a primeira etapa acontece só em Sapucaia do Sul
local CAMPUS_PREFIX = "campus:"
local NEAR_RADIUS = 300
local SPAWN_RADIUS = 750
local MIN_PLAYER_DISTANCE = 70
local COUNT_RADIUS = 850
local TARGET_PER_PLAYER = 9
local DESPAWN_RADIUS = 1300
local MAX_AGE_SECONDS = 300
local CAST_COOLDOWN = 0.7
local MAX_FAILS = 2
local FLAT = Vector3.new(1, 0, 1)

type Fight = {
	player: Player,
	params: LassoMath.Params,
	state: LassoMath.State,
	pulling: boolean,
	perfect: boolean,
	rope: number,
	farSeconds: number,
	lastBump: number,
	lastSync: number,
}
type Creature = {
	id: number,
	species: CreatureCatalog.Species,
	mode: string, -- "idle" | "run" | "fight"
	position: Vector3,
	path: RoutePath.Path?,
	startAt: number,
	offset: number, -- distância já percorrida na rota no instante startAt
	speed: number,
	bornAt: number,
	fails: number,
	mass: number, -- 0..1 dentro da faixa da espécie
	fight: Fight?,
}

local syncRE = Remotes.Event("CreatureSync")
local castRE = Remotes.Event("LassoCast")
local pullRE = Remotes.Event("LassoPull")
local bumpRE = Remotes.Event("LassoBump")
local resultRE = Remotes.Event("LassoResult")
local stateURE = Remotes.Unreliable("LassoState")
local announceRE = Remotes.Event("CatchAnnounce")
local albumRF = Remotes.Function("AlbumGet")

local rng = Random.new()
local creatures: { [number]: Creature } = {}
local fightByPlayer: { [Player]: Creature } = {}
local lastCast: { [Player]: number } = {}
local nextId = 0

local function serverNow(): number
	return Workspace:GetServerTimeNow()
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	if humanoid and humanoid.Health > 0 and root and root:IsA("BasePart") then
		return root
	end
	return nil
end

local function traveled(c: Creature, now: number): number
	return c.offset + math.max(0, now - c.startAt) * c.speed
end

local function positionAt(c: Creature, now: number): Vector3
	if c.path and c.mode ~= "idle" then
		return (RoutePath.Sample(c.path, traveled(c, now)))
	end
	return c.position
end

local function describe(c: Creature)
	local fight = c.fight
	return {
		id = c.id,
		species = c.species.id,
		mode = c.mode,
		position = c.position,
		points = if c.path and c.mode ~= "idle" then c.path.points else nil,
		startAt = c.startAt,
		offset = c.offset,
		speed = c.speed,
		userId = if fight then fight.player.UserId else nil,
		rope = if fight then fight.rope else nil,
	}
end

local function broadcast(c: Creature)
	syncRE:FireAllClients("set", { describe(c) })
end

local function remove(c: Creature)
	creatures[c.id] = nil
	syncRE:FireAllClients("remove", { c.id })
end

local function setIdle(c: Creature, position: Vector3)
	c.mode = "idle"
	c.position = position
	c.path = nil
	c.fight = nil
end

-- ===================== Aparição =====================

local function trySpawnNear(center: Vector3, radius: number, now: number): Creature?
	local spot, active = RoadRoute.RandomSidewalkSpot(center, radius, rng, function(edge)
		local uid = edge.tileUid
		return string.sub(uid, 1, #CITY_PREFIX) == CITY_PREFIX or string.sub(uid, 1, #CAMPUS_PREFIX) == CAMPUS_PREFIX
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
	local species = CreatureCatalog.Roll(rng, active.edge.isCampusAnchor == true, isAvenue)
	nextId += 1
	local c: Creature = {
		id = nextId,
		species = species,
		mode = "idle",
		position = spot,
		path = nil,
		startAt = now,
		offset = 0,
		speed = species.flee,
		bornAt = now,
		fails = 0,
		mass = rng:NextNumber() ^ 2,
		fight = nil,
	}
	creatures[c.id] = c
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
	local spawned = 0
	for _ = 1, 8 do
		if count + spawned >= TARGET_PER_PLAYER or spawned >= 3 then
			break
		end
		-- Sempre deve haver algo por perto para quem ainda é lento
		local wantNear = near < 2
		if trySpawnNear(root.Position, if wantNear then NEAR_RADIUS else SPAWN_RADIUS, now) then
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
		if c.mode ~= "fight" then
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

local function flee(c: Creature, points: { Vector3 }, now: number)
	c.path = RoutePath.New(points)
	c.position = points[1]
	c.mode = "run"
	c.startAt = now
	c.offset = 0
	c.speed = c.species.flee
	c.fight = nil
	broadcast(c)
end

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
	local kg = sp.massMin + (sp.massMax - sp.massMin) * c.mass
	local coins = math.round(sp.coins * (1 + 0.6 * c.mass) * (if fight.perfect then 1.2 else 1))
	local record = profile.catches[sp.id]
	local isNew = record == nil
	local isRecord = record ~= nil and kg > record.best
	profile.catches[sp.id] = {
		count = (if record then record.count else 0) + 1,
		best = math.max(if record then record.best else 0, kg),
	}
	PlayerData.AddCoins(player, coins)
	player:SetAttribute("SpeciesCount", PlayerData.CountSpecies(profile))

	local stats = player:FindFirstChild("leaderstats")
	local catchStat = if stats then stats:FindFirstChild("Capturas") else nil
	if catchStat and catchStat:IsA("IntValue") then
		catchStat.Value += 1
	end

	resultRE:FireClient(player, "caught", {
		species = sp.id,
		kg = kg,
		coins = coins,
		isNew = isNew,
		isRecord = isRecord,
		count = profile.catches[sp.id].count,
		best = profile.catches[sp.id].best,
	})
	if CreatureCatalog.RarityRank[sp.rarity] >= 3 then
		announceRE:FireAllClients(player.DisplayName, sp.id, kg)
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
		flee(c, points, now)
	else
		setIdle(c, points[1])
		broadcast(c)
	end
end

local function startFight(player: Player, c: Creature, playerPosition: Vector3, perfect: boolean, now: number): boolean
	local from = playerPosition * FLAT
	local at = positionAt(c, now)
	local away = at - from
	local route = RoadRoute.Build(at, away.X, away.Z, c.species.flee * LassoMath.TIMEOUT_SECONDS * 0.8, rng)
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
	local params = LassoMath.NewParams(
		sp.power,
		sp.stamina,
		sp.flee,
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
	c.speed = sp.flee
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
	player:SetAttribute("TowSpeed", sp.flee)
	broadcast(c)
	resultRE:FireClient(player, "hooked", { id = c.id, params = params, perfect = perfect })
	return true
end

castRE.OnServerEvent:Connect(function(player: Player, id: unknown, power: unknown)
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
	if not c or c.mode == "fight" then
		resultRE:FireClient(player, "gone", {})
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
	local difference = math.clamp(power, 0, 1) - LassoMath.TargetPower(distance, lasso.range)
	if math.abs(difference) > LassoMath.HIT_TOLERANCE + 0.06 then
		resultRE:FireClient(player, if difference < 0 then "weak" else "strong", {})
		if c.mode == "idle" then
			local away = at - root.Position
			local route = RoadRoute.Build(at, away.X, away.Z, 110, rng)
			if route then
				flee(c, route, now)
			end
		end
		return
	end
	startFight(player, c, root.Position, math.abs(difference) <= LassoMath.PERFECT_TOLERANCE + 0.02, now)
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
		if c.mode == "run" and c.path and traveled(c, now) >= c.path.length then
			setIdle(c, c.path.points[#c.path.points])
			broadcast(c)
		end
	end
end)

local function sendAll(player: Player)
	local list = {}
	for _, c in pairs(creatures) do
		table.insert(list, describe(c))
	end
	syncRE:FireClient(player, "set", list)
end

Players.PlayerAdded:Connect(sendAll)
for _, player in ipairs(Players:GetPlayers()) do
	sendAll(player)
end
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
