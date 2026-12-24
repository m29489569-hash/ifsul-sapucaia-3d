--!strict
-- Mostra as criaturas e as cordas de todos os jogadores a partir dos estados enviados pelo servidor.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local CreatureCatalog = require(IFSulFolder:WaitForChild("CreatureCatalog"))
local LassoMath = require(IFSulFolder:WaitForChild("LassoMath"))
local Mutations = require(IFSulFolder:WaitForChild("Mutations"))
local RoutePath = require(IFSulFolder:WaitForChild("RoutePath"))
local ShopCatalog = require(IFSulFolder:WaitForChild("ShopCatalog"))
local CreatureModels = require(script.Parent:WaitForChild("CreatureModels"))
local RunState = require(script.Parent:WaitForChild("RunState"))
local UiKit = require(script.Parent:WaitForChild("UiKit"))
local Rope = require(script.Parent:WaitForChild("Rope"))

export type State = {
	id: number,
	species: CreatureCatalog.Species,
	mode: string,
	position: Vector3,
	path: RoutePath.Path?,
	startAt: number,
	offset: number,
	speed: number,
	legend: boolean,
	mutation: string?,
	hooks: { number }, -- UserIds de quem está com a corda presa
	current: Vector3, -- posição no chão calculada no último quadro
	facing: Vector3,
	groundY: number,
	nextGroundAt: number,
	rig: CreatureModels.Rig?,
	ropes: { [number]: Rope.Rope },
	beacon: BasePart?,
}

local CreatureRenderer = {}

local SHOW_DISTANCE = 700
local HIDE_DISTANCE = 800
local LEGEND_DISTANCE = 3000
local LEGEND_SCALE = 2.6
local LEGEND_HEIGHT = 20
local ROAD_Y = 0.15

local states: { [number]: State } = {}
local folder: Folder? = nil
local started = false

function CreatureRenderer.All(): { [number]: State }
	return states
end

function CreatureRenderer.Get(id: number): State?
	return states[id]
end

-- Distância percorrida na rota neste instante
function CreatureRenderer.Traveled(s: State): number
	return s.offset + math.max(0, Workspace:GetServerTimeNow() - s.startAt) * s.speed
end

local function destroyRopes(s: State)
	for _, rope in pairs(s.ropes) do
		rope:Destroy()
	end
	table.clear(s.ropes)
end

local function destroyRig(s: State)
	destroyRopes(s)
	if s.rig then
		s.rig.model:Destroy()
		s.rig = nil
		s.beacon = nil
	end
end

local function createLabel(s: State, rig: CreatureModels.Rig)
	local color = CreatureCatalog.RarityColors[s.species.rarity]
	local gui = Instance.new("BillboardGui")
	gui.Name = "NameTag"
	gui.Size = UDim2.fromOffset(190, 40)
	gui.StudsOffsetWorldSpace = Vector3.new(0, rig.height - 1 + rig.hover, 0)
	gui.MaxDistance = if s.legend then 1200 else 240 -- sem radar, é o nome que chama a atenção
	gui.AlwaysOnTop = s.legend
	gui.LightInfluence = 0
	gui.Adornee = rig.parts[1]
	gui.Parent = rig.model
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = UiKit.Font
	label.TextSize = if s.legend then 22 else 15
	label.TextColor3 = color
	label.TextStrokeTransparency = 0.3
	label.Text = s.species.name
	local m = Mutations.Get(s.mutation)
	if m then
		label.Text = Mutations.Tag(m) .. "\n" .. s.species.name
		label.TextColor3 = m.color
		gui.MaxDistance = 420 -- vale a pena ver de longe
	end
	label.Parent = gui
	if RunState.lite == 0 and (m or CreatureCatalog.RarityRank[s.species.rarity] >= 3) then
		local highlight = Instance.new("Highlight")
		highlight.FillTransparency = 1
		highlight.OutlineColor = if m then m.color else color
		highlight.OutlineTransparency = 0.1
		highlight.DepthMode = Enum.HighlightDepthMode.Occluded
		highlight.Parent = rig.model
	end
end

-- Facho de luz que marca a lenda de longe
local function createBeacon(s: State, rig: CreatureModels.Rig)
	local beacon = Instance.new("Part")
	beacon.Name = "Beacon"
	beacon.Shape = Enum.PartType.Cylinder
	beacon.Size = Vector3.new(700, 5, 5)
	beacon.Color = CreatureCatalog.RarityColors["Lendário"]
	beacon.Material = Enum.Material.Neon
	beacon.Transparency = 0.55
	beacon.Anchored = true
	beacon.CanCollide = false
	beacon.CanQuery = false
	beacon.CanTouch = false
	beacon.CastShadow = false
	beacon.Parent = rig.model
	s.beacon = beacon
end

local function apply(data: any)
	local species = CreatureCatalog.Get(data.species)
	if not species then
		return
	end
	local previous = states[data.id]
	local s: State = {
		id = data.id,
		species = species,
		mode = data.mode,
		position = data.position,
		path = if data.points then RoutePath.New(data.points) else nil,
		startAt = data.startAt,
		offset = data.offset,
		speed = data.speed,
		legend = data.legend == true,
		mutation = data.mutation,
		hooks = data.hooks,
		current = if previous then previous.current else data.position,
		facing = if previous then previous.facing else CFrame.Angles(0, data.id * 2.4, 0).LookVector,
		groundY = if previous then previous.groundY else ROAD_Y,
		nextGroundAt = 0,
		rig = if previous then previous.rig else nil,
		ropes = if previous then previous.ropes else {},
		beacon = if previous then previous.beacon else nil,
	}
	states[data.id] = s
end

local groundParams = RaycastParams.new()
groundParams.FilterType = Enum.RaycastFilterType.Exclude
groundParams.IgnoreWater = true

local function sampleGround(s: State, now: number)
	if now < s.nextGroundAt then
		return
	end
	s.nextGroundAt = now + (if s.mode == "idle" then 1.5 else 0.12)
	local hit = Workspace:Raycast(Vector3.new(s.current.X, 3.5, s.current.Z), Vector3.new(0, -8, 0), groundParams)
	s.groundY = if hit then hit.Position.Y else ROAD_Y
end

local function updateRopes(s: State, rig: CreatureModels.Rig)
	for userId, rope in pairs(s.ropes) do
		if not table.find(s.hooks, userId) then
			rope:Destroy()
			s.ropes[userId] = nil
		end
	end
	for _, userId in ipairs(s.hooks) do
		local owner = Players:GetPlayerByUserId(userId)
		if owner then
			local rope = s.ropes[userId]
			if not rope then
				rope = Rope.New(owner, ShopCatalog.GetOrDefault(owner:GetAttribute("Lasso")).ropeColor, folder :: Folder)
				s.ropes[userId] = rope
			end
			-- Durante o arremesso a ponta viaja da mão até a criatura
			local remaining = if s.legend then 0 else (s.startAt - Workspace:GetServerTimeNow()) / LassoMath.THROW_SECONDS
			rope:Update(rig.parts[1].Position, 1 - math.clamp(remaining, 0, 1))
		end
	end
end

local function update(dt: number)
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	local eye = camera.CFrame.Position
	local now = os.clock()
	local reach = if RunState.lite >= 2 then 0.6 else 1 -- no modo leve, menos criaturas desenhadas ao longe
	for _, s in pairs(states) do
		local target = s.position
		local direction: Vector3? = nil
		if s.path and s.mode ~= "idle" then
			local distance = CreatureRenderer.Traveled(s)
			target, direction = RoutePath.Sample(s.path, distance)
			if distance >= s.path.length then
				direction = nil
			end
		end
		s.current = target
		local flatDistance = ((target - eye) * Vector3.new(1, 0, 1)).Magnitude
		local rig = s.rig
		if rig and flatDistance > (if s.legend then LEGEND_DISTANCE + 200 else HIDE_DISTANCE * reach) and s.mode ~= "fight" then
			destroyRig(s)
			rig = nil
		elseif not rig and flatDistance < (if s.legend then LEGEND_DISTANCE else SHOW_DISTANCE * reach) then
			local built = CreatureModels.Build(s.species.id, s.mutation)
			if s.legend then
				CreatureModels.Scale(built, math.min(LEGEND_SCALE, LEGEND_HEIGHT / built.height))
				createBeacon(s, built)
			end
			createLabel(s, built)
			built.model.Parent = folder
			s.rig = built
			rig = built
		end
		if rig then
			sampleGround(s, now)
			if direction then
				s.facing = s.facing:Lerp(direction, 1 - math.exp(-10 * dt))
			end
			local look = s.facing * Vector3.new(1, 0, 1)
			if look.Magnitude < 0.05 then
				look = direction or Vector3.new(0, 0, -1)
			end
			local position = Vector3.new(target.X, s.groundY, target.Z)
			local pace = if direction then math.clamp(s.speed / 55, 0.6, 1.8) else 0
			CreatureModels.Pose(rig, CFrame.lookAt(position, position + look), now + s.id * 1.7, pace)
			if s.beacon then
				s.beacon.CFrame = CFrame.new(position + Vector3.new(0, 350 + rig.height, 0)) * CFrame.Angles(0, 0, math.rad(90))
			end
			updateRopes(s, rig)
		end
	end
end

function CreatureRenderer.Start()
	if started then
		return
	end
	started = true
	local container = Instance.new("Folder")
	container.Name = "IFSul_Creatures"
	container.Parent = Workspace
	folder = container

	local function refreshExclusions()
		local list: { Instance } = { container }
		for _, player in ipairs(Players:GetPlayers()) do
			if player.Character then
				table.insert(list, player.Character)
			end
		end
		groundParams.FilterDescendantsInstances = list
	end
	refreshExclusions()
	task.spawn(function()
		while true do
			task.wait(2)
			refreshExclusions()
		end
	end)

	local sync = IFSulFolder:WaitForChild("Remotes"):WaitForChild("CreatureSync") :: RemoteEvent
	sync.OnClientEvent:Connect(function(op: string, list: any)
		if op == "set" then
			for _, data in ipairs(list) do
				apply(data)
			end
		elseif op == "hooks" then
			local s = states[list.id]
			if s then
				s.hooks = list.hooks
			end
		elseif op == "remove" then
			for _, id in ipairs(list) do
				local s = states[id]
				if s then
					destroyRig(s)
					states[id] = nil
				end
			end
		end
	end)
	RunService:BindToRenderStep("LacoCreatures", Enum.RenderPriority.Camera.Value + 2, update)
end

return CreatureRenderer
