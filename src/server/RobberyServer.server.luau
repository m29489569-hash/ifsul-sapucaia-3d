--!strict
-- Roubo: quem laça um jogador com capturas nas costas disputa com ele um cabo de guerra.
-- Também cuida da perseguição (velocidades parecidas), da imunidade e da carga de quem morre ou sai.
-- Atributos públicos: Lassoing, TowSpeed, ChaseSpeed, RopeTo (UserId da vítima), Immune, WantedBy (UserId da vítima).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local CreatureCatalog = require(IFSulFolder:WaitForChild("CreatureCatalog"))
local LassoMath = require(IFSulFolder:WaitForChild("LassoMath"))
local RobberyRules = require(IFSulFolder:WaitForChild("RobberyRules"))
local ShopCatalog = require(IFSulFolder:WaitForChild("ShopCatalog"))
local Cargo = require(script.Parent:WaitForChild("Cargo"))
local CreatureField = require(script.Parent:WaitForChild("CreatureField"))
local PlayerData = require(script.Parent:WaitForChild("PlayerData"))
local Remotes = require(script.Parent:WaitForChild("RemoteRegistry"))

local CAST_COOLDOWN = 0.7
local THIEF_COOLDOWN = 15 -- depois de falhar
local DEFENDED_IMMUNITY = 12
local ROBBED_IMMUNITY = 45
local WANTED_SECONDS = 60

type Match = {
	thief: Player,
	victim: Player,
	duel: RobberyRules.Duel,
	thiefPower: number,
	victimPower: number,
	reach: number,
	farSeconds: number,
	startAt: number,
	lastSync: number,
	species: string,
}

local castRE = Remotes.Event("DuelCast")
local eventRE = Remotes.Event("DuelEvent")
local stateURE = Remotes.Unreliable("DuelState")
local pullRE = Remotes.Event("LassoPull")
local resultRE = Remotes.Event("LassoResult")

local rng = Random.new()
local matchOf: { [Player]: Match } = {}
local lastCast: { [Player]: number } = {}
local blockedUntil: { [Player]: number } = {}
local immuneUntil: { [Player]: number } = {}
local wantedUntil: { [Player]: number } = {}

local function setImmune(player: Player, seconds: number)
	immuneUntil[player] = os.clock() + seconds
	player:SetAttribute("Immune", true)
end

local function speedOf(player: Player): number
	local v = player:GetAttribute("MaxSpeed")
	return if typeof(v) == "number" then v else 0
end

local function isProtected(player: Player): boolean
	return RobberyRules.IsProtected(player:GetAttribute("Rebirths"))
end

local function isRobbable(player: Player): boolean
	return player:GetAttribute("Cargo") ~= nil
		and player:GetAttribute("SafeZone") == nil
		and player:GetAttribute("Immune") == nil
		and not isProtected(player)
end

-- ===================== Disputa =====================

local function finish(match: Match, stolen: boolean, reason: string)
	local thief, victim = match.thief, match.victim
	matchOf[thief] = nil
	matchOf[victim] = nil
	for _, player in ipairs({ thief, victim }) do
		player:SetAttribute("Lassoing", nil)
		player:SetAttribute("TowSpeed", nil)
	end
	thief:SetAttribute("RopeTo", nil)

	-- O ladrão pode ter saído ou ficado sem espaço: nesse caso a captura volta para a vítima
	local canCarry = thief.Parent ~= nil and PlayerData.Get(thief) ~= nil and not Cargo.IsFull(thief)
	if stolen and canCarry then
		local item = Cargo.Settle(victim, false)
		if item then
			local consolation = 0
			if not item.paid then
				-- Paga uma vez por captura, para que dois amigos não fabriquem moedas roubando um do outro
				item.paid = true
				consolation = math.round(item.coins * RobberyRules.CONSOLATION)
				if victim.Parent then
					PlayerData.AddCoins(victim, consolation)
				end
			end
			Cargo.Add(thief, item)
			Cargo.Notify(thief, "stole", { species = item.species, mutation = item.mutation, coins = item.coins, from = victim.DisplayName })
			if victim.Parent then
				Cargo.Notify(victim, "robbed", { species = item.species, mutation = item.mutation, coins = consolation, by = thief.DisplayName })
				setImmune(victim, ROBBED_IMMUNITY)
				thief:SetAttribute("WantedBy", victim.UserId)
				wantedUntil[thief] = os.clock() + WANTED_SECONDS
			end
		end
	else
		Cargo.Settle(victim, true)
		blockedUntil[thief] = os.clock() + THIEF_COOLDOWN
		if victim.Parent then
			setImmune(victim, DEFENDED_IMMUNITY)
			Cargo.Notify(victim, "defended", { by = thief.DisplayName })
		end
		if thief.Parent then
			Cargo.Notify(thief, "lostgrip", { reason = reason, from = victim.DisplayName })
		end
	end
	for _, player in ipairs({ thief, victim }) do
		if player.Parent then
			eventRE:FireClient(player, "end", {})
		end
	end
end

local function start(thief: Player, victim: Player, distance: number)
	local item = Cargo.Contest(victim)
	if not item then
		return
	end
	local thiefLasso = ShopCatalog.GetOrDefault(thief:GetAttribute("Lasso"))
	local victimLasso = ShopCatalog.GetOrDefault(victim:GetAttribute("Lasso"))
	local match: Match = {
		thief = thief,
		victim = victim,
		duel = RobberyRules.NewDuel(rng:NextInteger(1, 9000)),
		-- O laço ajuda, mas pouco: aqui vale mais a habilidade
		thiefPower = thiefLasso.strength ^ 0.35,
		victimPower = victimLasso.strength ^ 0.35,
		reach = distance,
		farSeconds = 0,
		startAt = os.clock() + LassoMath.THROW_SECONDS,
		lastSync = 0,
		species = item.species,
	}
	matchOf[thief] = match
	matchOf[victim] = match
	thief:SetAttribute("Lassoing", true)
	victim:SetAttribute("Lassoing", true)
	thief:SetAttribute("RopeTo", victim.UserId)
	thief:SetAttribute("TowSpeed", math.min(speedOf(victim), RobberyRules.CHASE_MAX))
	Cargo.Publish(victim)
	eventRE:FireClient(thief, "start", { role = "thief", other = victim.UserId, species = item.species, mutation = item.mutation, rope = distance, seed = match.duel.seed })
	eventRE:FireClient(victim, "start", { role = "victim", other = thief.UserId, species = item.species, mutation = item.mutation, rope = distance, seed = match.duel.seed + 9 })
end

castRE.OnServerEvent:Connect(function(player: Player, targetUserId: unknown, power: unknown, castSeed: unknown, held: unknown)
	if typeof(targetUserId) ~= "number" or typeof(power) ~= "number" or power ~= power then
		return
	end
	local clock = os.clock()
	if clock - (lastCast[player] or 0) < CAST_COOLDOWN then
		return
	end
	lastCast[player] = clock

	local victim = Players:GetPlayerByUserId(targetUserId)
	local root = CreatureField.RootOf(player)
	if not victim or victim == player or not root or not PlayerData.Get(player) then
		return
	end
	local victimRoot = CreatureField.RootOf(victim)
	if not victimRoot or player:GetAttribute("Lassoing") == true then
		return
	end
	if player:GetAttribute("SafeZone") ~= nil or isProtected(player) or not isRobbable(victim) then
		resultRE:FireClient(player, "cannot", {})
		return
	end
	if clock < (blockedUntil[player] or 0) then
		resultRE:FireClient(player, "tired", { seconds = math.ceil(blockedUntil[player] - clock) })
		return
	end
	if victim:GetAttribute("Lassoing") == true then
		resultRE:FireClient(player, "busy", {})
		return
	end
	if Cargo.IsFull(player) then
		resultRE:FireClient(player, "full", {})
		return
	end
	local lasso = ShopCatalog.GetOrDefault(player:GetAttribute("Lasso"))
	local distance = CreatureField.Distance(root.Position, victimRoot.Position)
	if distance > lasso.range * 1.15 + 14 then
		resultRE:FireClient(player, "far", {})
		return
	end
	-- Os dois se movem: a tolerância é maior do que com as criaturas
	local seed = if typeof(castSeed) == "number" and castSeed == castSeed then math.floor(math.abs(castSeed)) % 900000 else nil
	local heldSeconds = if typeof(held) == "number" and held == held then math.clamp(held, 0, 15) else 0
	local difference = math.clamp(power, 0, 1) - LassoMath.TargetPowerAt(distance, lasso.range, seed, heldSeconds)
	if math.abs(difference) > LassoMath.HIT_TOLERANCE + 0.1 then
		resultRE:FireClient(player, if difference < 0 then "weak" else "strong", {})
		return
	end
	start(player, victim, distance)
end)

pullRE.OnServerEvent:Connect(function(player: Player, pulling: unknown)
	local match = matchOf[player]
	if match and typeof(pulling) == "boolean" then
		local side = if player == match.thief then match.duel.thief else match.duel.victim
		side.pulling = pulling
	end
end)

local function stepMatch(match: Match, dt: number)
	local thiefRoot = CreatureField.RootOf(match.thief)
	local victimRoot = CreatureField.RootOf(match.victim)
	if not victimRoot then
		finish(match, true, "")
		return
	elseif not thiefRoot then
		finish(match, false, "escaped")
		return
	end
	if match.victim:GetAttribute("SafeZone") ~= nil or match.thief:GetAttribute("SafeZone") ~= nil then
		finish(match, false, "zone")
		return
	end
	local distance = CreatureField.Distance(thiefRoot.Position, victimRoot.Position)
	match.farSeconds = if distance > match.reach + 90 then match.farSeconds + dt else 0
	if match.farSeconds > 2 then
		finish(match, false, "far")
		return
	end
	if os.clock() < match.startAt then
		return
	end
	local duel = match.duel
	local outcome = RobberyRules.Step(duel, dt, match.thiefPower, match.victimPower)
	if outcome then
		finish(match, outcome == "stolen", "lost")
	elseif os.clock() - match.lastSync > 0.1 then
		match.lastSync = os.clock()
		stateURE:FireClient(match.thief, duel.grip, duel.thief.tension, duel.thief.stun, duel.time, duel.seed)
		stateURE:FireClient(match.victim, duel.grip, duel.victim.tension, duel.victim.stun, duel.time, duel.seed + 9)
	end
end

RunService.Heartbeat:Connect(function(dt: number)
	for player, match in pairs(table.clone(matchOf)) do
		if player == match.thief and matchOf[player] == match then
			stepMatch(match, math.min(dt, 0.1))
		end
	end
end)

-- ===================== Perseguição =====================

local function updateChase()
	local now = os.clock()
	local players = Players:GetPlayers()
	local chase: { [Player]: number } = {}
	local roots: { [Player]: BasePart } = {}
	for _, player in ipairs(players) do
		roots[player] = CreatureField.RootOf(player) :: BasePart
		if immuneUntil[player] and now > immuneUntil[player] then
			immuneUntil[player] = nil
			player:SetAttribute("Immune", nil)
		end
		if wantedUntil[player] and (now > wantedUntil[player] or player:GetAttribute("Cargo") == nil) then
			wantedUntil[player] = nil
			player:SetAttribute("WantedBy", nil)
		end
	end

	for _, carrier in ipairs(players) do
		local root = roots[carrier]
		if root and isRobbable(carrier) then
			local pace = math.clamp(speedOf(carrier), RobberyRules.CHASE_MIN, RobberyRules.CHASE_MAX)
			for _, hunter in ipairs(players) do
				local hunterRoot = roots[hunter]
				if
					hunter ~= carrier
					and hunterRoot
					and not isProtected(hunter)
					and hunter:GetAttribute("SafeZone") == nil
					and hunter:GetAttribute("Cargo") == nil
				then
					local offset = (root.Position - hunterRoot.Position) * Vector3.new(1, 0, 1)
					local distance = offset.Magnitude
					local velocity = hunterRoot.AssemblyLinearVelocity
					-- Quem só está passando em outra direção não é afetado
					local approaching = distance < 60 or (velocity.Magnitude > 8 and velocity.Unit:Dot(offset.Unit) > 0.4)
					if distance < RobberyRules.CHASE_RADIUS and approaching then
						chase[carrier] = pace
						chase[hunter] = math.max(chase[hunter] or 0, pace * RobberyRules.HUNTER_ADVANTAGE)
					end
				end
			end
		end
	end
	for _, player in ipairs(players) do
		if player:GetAttribute("ChaseSpeed") ~= chase[player] then
			player:SetAttribute("ChaseSpeed", chase[player])
		end
	end
end

-- ===================== Entrada, morte e saída =====================

local function onDied(player: Player, character: Model)
	local match = matchOf[player]
	if match then
		finish(match, player == match.victim, "escaped")
	end
	-- As capturas se soltam ali mesmo e qualquer um pode laçá-las de novo
	local root = character:FindFirstChild("HumanoidRootPart")
	local items = Cargo.TakeAll(player)
	if #items == 0 then
		return
	end
	if root and root:IsA("BasePart") then
		for i, item in ipairs(items) do
			local species = CreatureCatalog.Get(item.species)
			if species then
				local angle = i * 2.1
				local spot = root.Position + Vector3.new(math.cos(angle), 0, math.sin(angle)) * 12
				CreatureField.Broadcast(CreatureField.New(species, spot, rng:NextNumber() ^ 2, "", item.mutation))
			end
		end
	end
	Cargo.Notify(player, "dropped", { count = #items })
end

local function setupPlayer(player: Player)
	local function onCharacter(character: Model)
		local humanoid = character:WaitForChild("Humanoid", 15)
		if humanoid and humanoid:IsA("Humanoid") then
			humanoid.Died:Once(function()
				onDied(player, character)
			end)
		end
	end
	player.CharacterAdded:Connect(onCharacter)
	if player.Character then
		task.spawn(onCharacter, player.Character)
	end
	if PlayerData.WaitFor(player, 60) and player.Parent then
		Cargo.Publish(player)
	end
end

Players.PlayerAdded:Connect(setupPlayer)
for _, player in ipairs(Players:GetPlayers()) do
	task.spawn(setupPlayer, player)
end
Players.PlayerRemoving:Connect(function(player: Player)
	local match = matchOf[player]
	if match then
		-- Sair no meio da disputa conta como derrota
		finish(match, player == match.victim, "escaped")
	end
	lastCast[player] = nil
	blockedUntil[player] = nil
	immuneUntil[player] = nil
	wantedUntil[player] = nil
end)

while true do
	task.wait(0.25)
	updateChase()
end
