--!strict
-- Registro das criaturas vivas. Não são Instances no servidor: cada uma é um estado com rota e horário
-- de início, e todos os clientes calculam a mesma posição a partir de GetServerTimeNow().

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local CreatureCatalog = require(IFSulFolder:WaitForChild("CreatureCatalog"))
local LassoMath = require(IFSulFolder:WaitForChild("LassoMath"))
local Mutations = require(IFSulFolder:WaitForChild("Mutations"))
local RoutePath = require(IFSulFolder:WaitForChild("RoutePath"))
local Remotes = require(script.Parent:WaitForChild("RemoteRegistry"))

export type Fight = {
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
export type Creature = {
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
	mutation: string?,
	city: string,
	fight: Fight?,
	-- Lenda do evento: aceita vários laços ao mesmo tempo e cuida deles por conta própria
	onHook: ((player: Player, root: BasePart, perfect: boolean) -> ())?,
	hooks: { number },
}

local CreatureField = {}

local FLAT = Vector3.new(1, 0, 1)
local syncRE = Remotes.Event("CreatureSync")
local nextId = 0

CreatureField.All = {} :: { [number]: Creature }

function CreatureField.Now(): number
	return Workspace:GetServerTimeNow()
end

function CreatureField.RootOf(player: Player): BasePart?
	local character = player.Character
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	if humanoid and humanoid.Health > 0 and root and root:IsA("BasePart") then
		return root
	end
	return nil
end

function CreatureField.Traveled(c: Creature, now: number): number
	return c.offset + math.max(0, now - c.startAt) * c.speed
end

function CreatureField.PositionAt(c: Creature, now: number): Vector3
	if c.path and c.mode ~= "idle" then
		return (RoutePath.Sample(c.path, CreatureField.Traveled(c, now)))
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
		legend = c.onHook ~= nil,
		mutation = c.mutation,
		hooks = if fight then { fight.player.UserId } else c.hooks,
	}
end

function CreatureField.Broadcast(c: Creature)
	syncRE:FireAllClients("set", { describe(c) })
end

-- Só a lista de quem está com a corda presa, sem reenviar a rota
function CreatureField.BroadcastHooks(c: Creature)
	syncRE:FireAllClients("hooks", { id = c.id, hooks = c.hooks })
end

function CreatureField.SendAll(player: Player)
	local list = {}
	for _, c in pairs(CreatureField.All) do
		table.insert(list, describe(c))
	end
	syncRE:FireClient(player, "set", list)
end

function CreatureField.New(
	species: CreatureCatalog.Species,
	position: Vector3,
	mass: number,
	city: string,
	mutation: string?
): Creature
	local m = Mutations.Get(mutation)
	nextId += 1
	local now = CreatureField.Now()
	local c: Creature = {
		id = nextId,
		species = species,
		mode = "idle",
		position = position * FLAT,
		path = nil,
		startAt = now,
		offset = 0,
		speed = species.flee * (if m then m.flee else 1),
		bornAt = now,
		fails = 0,
		mass = mass,
		mutation = mutation,
		city = city,
		fight = nil,
		onHook = nil,
		hooks = {},
	}
	CreatureField.All[c.id] = c
	return c
end

function CreatureField.Remove(c: Creature)
	CreatureField.All[c.id] = nil
	syncRE:FireAllClients("remove", { c.id })
end

function CreatureField.SetIdle(c: Creature, position: Vector3)
	c.mode = "idle"
	c.position = position
	c.path = nil
	c.fight = nil
end

function CreatureField.Run(c: Creature, points: { Vector3 }, now: number)
	c.path = RoutePath.New(points)
	c.position = points[1]
	c.mode = "run"
	c.startAt = now
	c.offset = 0
	c.fight = nil
	CreatureField.Broadcast(c)
end

function CreatureField.Distance(a: Vector3, b: Vector3): number
	return ((a - b) * FLAT).Magnitude
end

Players.PlayerAdded:Connect(CreatureField.SendAll)

return CreatureField
