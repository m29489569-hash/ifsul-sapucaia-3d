--!strict
-- Mostra as criaturas e as cordas de todos os jogadores a partir dos estados enviados pelo servidor.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local CreatureCatalog = require(IFSulFolder:WaitForChild("CreatureCatalog"))
local LassoMath = require(IFSulFolder:WaitForChild("LassoMath"))
local RoutePath = require(IFSulFolder:WaitForChild("RoutePath"))
local ShopCatalog = require(IFSulFolder:WaitForChild("ShopCatalog"))
local CreatureModels = require(script.Parent:WaitForChild("CreatureModels"))

export type State = {
	id: number,
	species: CreatureCatalog.Species,
	mode: string,
	position: Vector3,
	path: RoutePath.Path?,
	startAt: number,
	offset: number,
	speed: number,
	userId: number?,
	rope: number,
	current: Vector3, -- posição no chão calculada no último quadro
	facing: Vector3,
	groundY: number,
	nextGroundAt: number,
	rig: CreatureModels.Rig?,
	ropeEnd: BasePart?,
	beam: Beam?,
}

local CreatureRenderer = {}

local SHOW_DISTANCE = 700
local HIDE_DISTANCE = 800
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

local function destroyRope(s: State)
	if s.beam then
		s.beam:Destroy()
		s.beam = nil
	end
	if s.ropeEnd then
		s.ropeEnd:Destroy()
		s.ropeEnd = nil
	end
end

local function destroyRig(s: State)
	destroyRope(s)
	if s.rig then
		s.rig.model:Destroy()
		s.rig = nil
	end
end

local function createLabel(s: State, rig: CreatureModels.Rig)
	local color = CreatureCatalog.RarityColors[s.species.rarity]
	local gui = Instance.new("BillboardGui")
	gui.Name = "NameTag"
	gui.Size = UDim2.fromOffset(190, 40)
	gui.StudsOffsetWorldSpace = Vector3.new(0, rig.height - 1 + rig.hover, 0)
	gui.MaxDistance = 170
	gui.LightInfluence = 0
	gui.Adornee = rig.parts[1]
	gui.Parent = rig.model
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBold
	label.TextSize = 15
	label.TextColor3 = color
	label.TextStrokeTransparency = 0.3
	label.Text = s.species.name
	label.Parent = gui
	if CreatureCatalog.RarityRank[s.species.rarity] >= 3 then
		local highlight = Instance.new("Highlight")
		highlight.FillTransparency = 1
		highlight.OutlineColor = color
		highlight.OutlineTransparency = 0.1
		highlight.DepthMode = Enum.HighlightDepthMode.Occluded
		highlight.Parent = rig.model
	end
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
		userId = data.userId,
		rope = data.rope or 0,
		current = if previous then previous.current else data.position,
		facing = if previous then previous.facing else CFrame.Angles(0, data.id * 2.4, 0).LookVector,
		groundY = if previous then previous.groundY else ROAD_Y,
		nextGroundAt = 0,
		rig = if previous then previous.rig else nil,
		ropeEnd = nil,
		beam = nil,
	}
	if previous then
		destroyRope(previous)
	end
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

local function handAttachment(userId: number): (Attachment?, Player?)
	local owner = Players:GetPlayerByUserId(userId)
	local character = if owner then owner.Character else nil
	if not character then
		return nil, nil
	end
	local hand = character:FindFirstChild("RightHand") or character:FindFirstChild("Right Arm")
	if not hand or not hand:IsA("BasePart") then
		return nil, nil
	end
	local grip = hand:FindFirstChild("LassoGrip")
	if grip and grip:IsA("Attachment") then
		return grip, owner
	end
	local created = Instance.new("Attachment")
	created.Name = "LassoGrip"
	created.Parent = hand
	return created, owner
end

local function updateRope(s: State, rig: CreatureModels.Rig)
	if s.mode ~= "fight" or not s.userId then
		return
	end
	local grip, owner = handAttachment(s.userId)
	if not grip or not owner then
		destroyRope(s)
		return
	end
	if not s.beam or not s.ropeEnd then
		local anchor = Instance.new("Part")
		anchor.Name = "RopeEnd"
		anchor.Size = Vector3.one * 0.2
		anchor.Transparency = 1
		anchor.Anchored = true
		anchor.CanCollide = false
		anchor.CanQuery = false
		anchor.CanTouch = false
		anchor.Parent = folder
		local tip = Instance.new("Attachment")
		tip.Parent = anchor
		local lasso = ShopCatalog.GetOrDefault(owner:GetAttribute("Lasso"))
		local beam = Instance.new("Beam")
		beam.Attachment1 = tip
		beam.Width0 = 0.22
		beam.Width1 = 0.22
		beam.FaceCamera = true
		beam.Segments = 12
		beam.Color = ColorSequence.new(lasso.ropeColor)
		beam.LightInfluence = 0.4
		beam.Transparency = NumberSequence.new(0)
		beam.Parent = anchor
		s.ropeEnd = anchor
		s.beam = beam
	end
	local beam = s.beam :: Beam
	beam.Attachment0 = grip
	-- Durante o arremesso a ponta viaja da mão até a criatura
	local remaining = (s.startAt - Workspace:GetServerTimeNow()) / LassoMath.THROW_SECONDS
	local target = rig.parts[1].Position
	local from = grip.WorldPosition
	local alpha = 1 - math.clamp(remaining, 0, 1)
	local arc = math.sin(alpha * math.pi) * 5;
	(s.ropeEnd :: BasePart).Position = from:Lerp(target, alpha) + Vector3.new(0, arc, 0)
end

local function update(dt: number)
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	local eye = camera.CFrame.Position
	local now = os.clock()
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
		if rig and flatDistance > HIDE_DISTANCE and s.mode ~= "fight" then
			destroyRig(s)
			rig = nil
		elseif not rig and flatDistance < SHOW_DISTANCE then
			local built = CreatureModels.Build(s.species.id)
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
			updateRope(s, rig)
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
	sync.OnClientEvent:Connect(function(op: string, list: { any })
		if op == "set" then
			for _, data in ipairs(list) do
				apply(data)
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
