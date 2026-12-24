--!strict
-- Laço: mira, força do arremesso, disputa com criaturas e jogadores, radar e álbum.
-- Controles: botão esquerdo / R2 / botão LAÇAR (segurar e soltar); C ou direcional para cima abre o álbum.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local Config = require(IFSulFolder:WaitForChild("Config"))
local CreatureCatalog = require(IFSulFolder:WaitForChild("CreatureCatalog"))
local LassoMath = require(IFSulFolder:WaitForChild("LassoMath"))
local Mutations = require(IFSulFolder:WaitForChild("Mutations"))
local RobberyRules = require(IFSulFolder:WaitForChild("RobberyRules"))
local RoutePath = require(IFSulFolder:WaitForChild("RoutePath"))
local ShopCatalog = require(IFSulFolder:WaitForChild("ShopCatalog"))
local TutorialSteps = require(IFSulFolder:WaitForChild("TutorialSteps"))
local AlbumModal = require(script.Parent:WaitForChild("AlbumModal"))
local GoalsModal = require(script.Parent:WaitForChild("GoalsModal"))
local Haptics = require(script.Parent:WaitForChild("Haptics"))
local RankModal = require(script.Parent:WaitForChild("RankModal"))
local UiKit = require(script.Parent:WaitForChild("UiKit"))
local CargoRenderer = require(script.Parent:WaitForChild("CargoRenderer"))
local CreatureRenderer = require(script.Parent:WaitForChild("CreatureRenderer"))
local LassoHud = require(script.Parent:WaitForChild("LassoHud"))
local RunState = require(script.Parent:WaitForChild("RunState"))
local TrafficVehicles = require(script.Parent:WaitForChild("TrafficVehicles"))

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local remotes = IFSulFolder:WaitForChild("Remotes")
local castRE = remotes:WaitForChild("LassoCast") :: RemoteEvent
local pullRE = remotes:WaitForChild("LassoPull") :: RemoteEvent
local bumpRE = remotes:WaitForChild("LassoBump") :: RemoteEvent
local resultRE = remotes:WaitForChild("LassoResult") :: RemoteEvent
local stateURE = remotes:WaitForChild("LassoState") :: UnreliableRemoteEvent
local duelCastRE = remotes:WaitForChild("DuelCast") :: RemoteEvent
local duelRE = remotes:WaitForChild("DuelEvent") :: RemoteEvent
local duelStateURE = remotes:WaitForChild("DuelState") :: UnreliableRemoteEvent
local albumRF = remotes:WaitForChild("AlbumGet") :: RemoteFunction

local FLAT = Vector3.new(1, 0, 1)
local RADAR_RADIUS = 900
local RADAR_MIN_DISTANCE = 80 / Config.METERS_PER_STUD -- 80 m em studs
local RADAR_RANK = 5 -- apenas Lendário
local RADAR_MUTATION = 7 -- Raio ou Arco-íris (valor da mutação)
local CAMERA_SIDE_ANGLE = math.rad(13)
local AIM_COS = math.cos(math.rad(38))

type Fight = { id: number, params: LassoMath.Params, state: LassoMath.State, lastBump: number }
type Duel = {
	other: Player,
	isVictim: boolean,
	side: RobberyRules.Side,
	grip: number,
	time: number,
	seed: number,
	startAt: number,
}

local chargeStart: number? = nil
local castSeed = 0
local castRng = Random.new()
local castPending = 0
local fight: Fight? = nil
local pulling = false
local duel: Duel? = nil
local targetId: number? = nil
local targetPlayer: Player? = nil

CreatureRenderer.Start()

-- ===================== Entrada =====================

local context = Instance.new("InputContext")
context.Name = "LacoInput"
local function action(name: string, keys: { Enum.KeyCode }, button: GuiButton?): InputAction
	local a = Instance.new("InputAction")
	a.Name = name
	a.Type = Enum.InputActionType.Bool
	for _, key in ipairs(keys) do
		local binding = Instance.new("InputBinding")
		binding.KeyCode = key
		binding.Parent = a
	end
	if button then
		local binding = Instance.new("InputBinding")
		binding.UIButton = button
		binding.Parent = a
	end
	a.Parent = context
	return a
end
local lassoAction = action("Lasso", { Enum.KeyCode.MouseLeftButton, Enum.KeyCode.ButtonR2 }, LassoHud.Button)
context.Parent = LassoHud.Gui -- ScreenGui sem ResetOnSpawn: os controles sobrevivem ao renascimento

local function sound(id: string, volume: number, speed: number?): Sound
	local s = Instance.new("Sound")
	s.SoundId = id
	s.Volume = volume
	s.PlaybackSpeed = speed or 1
	s.Parent = LassoHud.Gui
	return s
end
local throwSound = sound("rbxasset://sounds/swoosh.wav", 0.6)
local hookSound = sound("rbxasset://sounds/snap.mp3", 0.5, 1.2)
local catchSound = sound("rbxasset://sounds/victory.wav", 0.6)
local failSound = sound("rbxasset://sounds/snap.mp3", 0.6, 0.6)
local bumpSound = sound("rbxasset://sounds/bass.wav", 0.6)

-- O clique do mouse não deve laçar quando está sobre botões ou janelas
local function pointerOverButton(): boolean
	if UserInputService:GetFocusedTextBox() then
		return true
	end
	if UserInputService:GetLastInputType() ~= Enum.UserInputType.MouseButton1 then
		return false
	end
	local position = UserInputService:GetMouseLocation() - GuiService:GetGuiInset()
	for _, object in ipairs(playerGui:GetGuiObjectsAtPosition(position.X, position.Y)) do
		if object ~= LassoHud.Button and (object:IsA("GuiButton") or object:IsA("ScrollingFrame")) then
			return true
		end
	end
	return false
end

-- ===================== Álbum =====================

local mainHud = playerGui:WaitForChild("IFSulHUD") :: ScreenGui
local album = AlbumModal.Init(mainHud)
local menu = mainHud:WaitForChild("TopLeftHud"):WaitForChild("Menu")

local albumButton = UiKit.MenuButton(menu, "AlbumButton", "Álbum", UiKit.Colors.Special, UiKit.Icons.Album, 3)
UiKit.KeyHint(albumButton, Enum.KeyCode.C, Enum.KeyCode.DPadUp)
albumButton.Activated:Connect(album.Toggle)

local ranking = RankModal.Init(mainHud)
local goals = GoalsModal.Init(mainHud, ranking.Toggle)
local goalsButton = UiKit.MenuButton(menu, "GoalsButton", "Metas", UiKit.Colors.Orange, UiKit.Icons.Goals, 4)
UiKit.KeyHint(goalsButton, Enum.KeyCode.J, Enum.KeyCode.DPadDown)
goalsButton.Activated:Connect(goals.Toggle)
UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	if gameProcessed then
		return
	end
	-- O ranking abre também de dentro da janela Metas, onde fica o botão dele
	if input.KeyCode == Enum.KeyCode.L or input.KeyCode == Enum.KeyCode.ButtonX then
		ranking.Toggle()
		return
	end
	-- Com uma janela aberta no controle (SelectedObject), o direcional navega dentro dela
	if GuiService.SelectedObject then
		return
	end
	if input.KeyCode == Enum.KeyCode.C or input.KeyCode == Enum.KeyCode.DPadUp then
		album.Toggle()
	elseif input.KeyCode == Enum.KeyCode.J or input.KeyCode == Enum.KeyCode.DPadDown then
		goals.Toggle()
	end
end)
-- Bolinha com a quantidade de prêmios esperando
local badge = Instance.new("Frame")
badge.Name = "Badge"
badge.AnchorPoint = Vector2.new(0.5, 0.5)
badge.Position = UDim2.new(1, -4, 0, 4)
badge.Size = UDim2.fromOffset(24, 24)
badge.BackgroundColor3 = UiKit.Colors.Bad
badge.Visible = false
badge.ZIndex = 5
badge.Parent = goalsButton
UiKit.Corner(badge, 12)
UiKit.Outline(badge, 2)
local badgeText = UiKit.Label(badge, "", 16)
badgeText.Size = UDim2.fromScale(1, 1)
goals.SetOnBadge(function(count: number)
	badge.Visible = count > 0
	badgeText.Text = tostring(count)
end)

task.spawn(function()
	local ok, catches = pcall(function()
		return albumRF:InvokeServer()
	end)
	if ok and typeof(catches) == "table" then
		album.SetAll(catches)
	end
end)

-- ===================== Mira =====================

local function currentRoot(): BasePart?
	local character = player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	return if root and root:IsA("BasePart") then root else nil
end

local sightParams = RaycastParams.new()
sightParams.FilterType = Enum.RaycastFilterType.Exclude

-- Bloqueia arremessos através de prédios (grades, postes e árvores finas não contam)
local function hasSight(from: Vector3, to: Vector3): boolean
	local ignore: { Instance } = {}
	for _, other in ipairs(Players:GetPlayers()) do
		if other.Character then
			table.insert(ignore, other.Character)
		end
	end
	sightParams.FilterDescendantsInstances = ignore
	local origin = from + Vector3.new(0, 3, 0)
	local hit = Workspace:Raycast(origin, to + Vector3.new(0, 3, 0) - origin, sightParams)
	if not hit then
		return true
	end
	local cur: Instance? = hit.Instance
	while cur and cur ~= Workspace do
		if cur.Name == "Buildings" then
			return false
		end
		cur = cur.Parent
	end
	return true
end

local function rootOf(other: Player): BasePart?
	local character = other.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	return if root and root:IsA("BasePart") then root else nil
end

-- Só quem saiu da proteção de iniciante e está fora de zona segura pode roubar
local function canRob(): boolean
	return player:GetAttribute("SafeZone") == nil
		and not RobberyRules.IsProtected(player:GetAttribute("Rebirths"))
		and #CargoRenderer.CargoOf(player) < ShopCatalog.CapacityOf(player)
end

local function chooseTarget(root: BasePart, range: number): (number?, Player?)
	local camera = Workspace.CurrentCamera
	if not camera then
		return nil, nil
	end
	local look = (camera.CFrame.LookVector * FLAT)
	look = if look.Magnitude > 0.01 then look.Unit else Vector3.new(0, 0, -1)
	local best: number? = nil
	local bestPlayer: Player? = nil
	local bestScore = math.huge
	-- Quanto menor, melhor: perto e na direção da câmera; quem já está na mira tem preferência
	local function scoreOf(position: Vector3, isCurrent: boolean): number
		local offset = (position - root.Position) * FLAT
		local distance = offset.Magnitude
		if distance > range or distance <= 0.5 then
			return math.huge
		end
		local aligned = look:Dot(offset.Unit)
		if aligned <= AIM_COS and distance >= 25 then
			return math.huge
		end
		return distance * (2 - aligned) * (if isCurrent then 0.75 else 1)
	end
	for id, s in pairs(CreatureRenderer.All()) do
		if s.mode ~= "fight" and not (s.legend and s.mode == "idle") then
			-- A lenda é o alvo preferido enquanto estiver acordada
			local score = scoreOf(s.current, id == targetId) * (if s.legend then 0.3 else 1)
			if score < bestScore and hasSight(root.Position, s.current) then
				best = id
				bestScore = score
			end
		end
	end
	if canRob() then
		for _, other in ipairs(Players:GetPlayers()) do
			local otherRoot = if other ~= player and CargoRenderer.IsRobbable(other) then rootOf(other) else nil
			if otherRoot then
				local score = scoreOf(otherRoot.Position, other == targetPlayer) * 0.7
				if score < bestScore and hasSight(root.Position, otherRoot.Position) then
					best = nil
					bestPlayer = other
					bestScore = score
				end
			end
		end
	end
	return best, bestPlayer
end

-- Contorno na criatura que receberá o arremesso
local marker = Instance.new("Highlight")
marker.Name = "LassoTarget"
marker.FillColor = Color3.fromRGB(255, 226, 90)
marker.FillTransparency = 0.72
marker.OutlineColor = Color3.fromRGB(255, 226, 90)
marker.OutlineTransparency = 0
marker.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
marker.Enabled = false
marker.Parent = Workspace:WaitForChild("IFSul_Creatures")

-- ===================== Disputa =====================

local function setPulling(active: boolean)
	if pulling ~= active then
		pulling = active
		if fight or duel then
			pullRE:FireServer(active)
		end
	end
end

local function beginFight(id: number, params: LassoMath.Params, perfect: boolean, ropeLength: number)
	local creature = CreatureRenderer.Get(id)
	if not creature then
		return
	end
	fight = { id = id, params = params, state = LassoMath.NewState(perfect), lastBump = 0 }
	-- Com vários laços na mesma lenda, cada jogador corre em uma faixa
	local lane = if creature.legend then (player.UserId % 7 - 3) * 3 else 0
	LassoHud.ShowFight(creature.species)
	hookSound:Play()
	Haptics.Play("tap")
	if perfect then
		LassoHud.Toast("Arremesso perfeito!", LassoHud.Colors.Good, 1.2)
	end
	pulling = false
	setPulling(lassoAction:GetState() == true)

	RunState.tow = {
		speed = creature.speed,
		getTarget = function(lateral: number): Vector3?
			local s = CreatureRenderer.Get(id)
			local current = fight
			if not s or not s.path or not current then
				return nil
			end
			-- Quanto mais cansada a criatura, mais curta fica a corda
			local rope = math.max(12, ropeLength * (0.4 + 0.6 * current.state.stamina))
			local along = math.max(0, CreatureRenderer.Traveled(s) - math.min(rope, ropeLength))
			if along >= s.path.length - rope then
				along = math.max(0, math.min(along, s.path.length - 12))
			end
			local position, direction = RoutePath.Sample(s.path, along)
			return position + Vector3.new(-direction.Z, 0, direction.X) * (lateral + lane)
		end,
	}
end

local function finishFight()
	fight = nil
	pulling = false
	RunState.tow = nil
	LassoHud.ShowFight(nil)
end

local RESULT_MESSAGES: { [string]: string } = {
	snapped = "A corda arrebentou! Solte quando a tensão subir.",
	escaped = "Escapou! Não deixe a corda frouxa.",
	far = "Longe demais!",
	weak = "Faltou força!",
	strong = "Passou do ponto!",
	gone = "Essa já foi!",
	full = "Costas cheias! Guarde em uma zona segura.",
	cannot = "Esse jogador está protegido.",
	tired = "Recupere o fôlego antes de roubar de novo.",
	busy = "Ele já está em uma disputa.",
	asleep = "A lenda ainda dorme...",
	wait = "Espere um instante para laçar de novo.",
	legendover = "A lenda foi laçada!",
	legendgone = "A lenda escapou!",
}

resultRE.OnClientEvent:Connect(function(kind: string, data: any)
	castPending = 0
	if kind == "hooked" then
		beginFight(data.id, data.params, data.perfect, data.rope)
		return
	end
	if fight then
		finishFight()
	end
	if kind == "caught" then
		album.Update(data.species, data.record)
		catchSound:Play()
		Haptics.Play("good")
		LassoHud.ShowCatch(data)
	else
		failSound:Play()
		if kind == "snapped" then
			Haptics.Play("hit")
		end
		LassoHud.Toast(RESULT_MESSAGES[kind] or "Não foi dessa vez.", LassoHud.Colors.Warn, 2.2)
	end
end)

stateURE.OnClientEvent:Connect(function(tension: number, stamina: number, t: number)
	local current = fight
	if current then
		-- Aproxima a previsão local do valor oficial sem trancos
		current.state.tension += (tension - current.state.tension) * 0.2
		current.state.stamina += (stamina - current.state.stamina) * 0.3
		current.state.time += (t - current.state.time) * 0.2
	end
end)

-- ===================== Roubo =====================

local function beginDuel(data: any)
	local other = Players:GetPlayerByUserId(data.other)
	if not other then
		return
	end
	local isVictim = data.role == "victim"
	local reach = math.clamp(data.rope, 12, 60)
	chargeStart = nil
	LassoHud.SetCharge(nil)
	castPending = 0
	duel = {
		other = other,
		isVictim = isVictim,
		side = { tension = 0.35, stun = 0, pulling = false },
		grip = RobberyRules.START_GRIP,
		time = 0,
		seed = if typeof(data.seed) == "number" then data.seed else 0,
		startAt = os.clock() + LassoMath.THROW_SECONDS,
	}
	local species = CreatureCatalog.Get(data.species)
	local name = if species then Mutations.FullName(species.name, data.mutation) else "captura"
	LassoHud.ShowDuel(
		if isVictim
			then string.format("%s quer roubar %s!", other.DisplayName, name)
			else string.format("Roubando %s de %s", name, other.DisplayName),
		if isVictim then LassoHud.Colors.Bad else LassoHud.Colors.Warn
	)
	hookSound:Play()
	pulling = false
	setPulling(lassoAction:GetState() == true)
	if isVictim then
		bumpSound:Play()
		Haptics.Play("hit")
		return -- a vítima continua livre para correr até uma zona segura
	end
	RunState.tow = {
		speed = math.clamp(tonumber(other:GetAttribute("MaxSpeed")) or 0, RobberyRules.CHASE_MIN, RobberyRules.CHASE_MAX),
		getTarget = function(lateral: number): Vector3?
			local otherRoot = rootOf(other)
			local root = currentRoot()
			if not otherRoot or not root then
				return nil
			end
			local offset = (root.Position - otherRoot.Position) * FLAT
			local direction = if offset.Magnitude > 0.5 then offset.Unit else Vector3.new(0, 0, 1)
			return otherRoot.Position
				+ direction * math.min(offset.Magnitude, reach)
				+ Vector3.new(direction.Z, 0, -direction.X) * lateral
		end,
	}
end

duelRE.OnClientEvent:Connect(function(kind: string, data: any)
	if kind == "start" then
		beginDuel(data)
	elseif duel then
		duel = nil
		pulling = false
		RunState.tow = nil
		LassoHud.ShowDuel(nil)
	end
end)

duelStateURE.OnClientEvent:Connect(function(grip: number, tension: number, stun: number, t: number, seed: number)
	local current = duel
	if current then
		current.grip = grip
		current.side.tension += (tension - current.side.tension) * 0.25
		current.side.stun = stun
		current.time = t
		current.seed = seed
	end
end)

lassoAction.Pressed:Connect(function()
	if fight or duel then
		setPulling(true)
		return
	end
	if chargeStart or os.clock() < castPending or not mainHud.TopLeftHud.Visible or pointerOverButton() or not (targetId or targetPlayer) then
		return
	end
	local character = player.Character
	if character and character:FindFirstChildOfClass("Tool") then
		return
	end
	local target = if targetId then CreatureRenderer.Get(targetId) else nil
	if target and not target.legend and #CargoRenderer.CargoOf(player) >= ShopCatalog.CapacityOf(player) then
		LassoHud.Toast(RESULT_MESSAGES.full, LassoHud.Colors.Warn, 2)
		return
	end
	castSeed = castRng:NextInteger(1, 899999)
	chargeStart = os.clock()
end)

lassoAction.Released:Connect(function()
	if fight or duel then
		setPulling(false)
		return
	end
	local started = chargeStart
	chargeStart = nil
	LassoHud.SetCharge(nil)
	if started and (targetId or targetPlayer) then
		castPending = os.clock() + 1
		throwSound:Play()
		local held = os.clock() - started
		local power = LassoMath.ChargePower(held)
		if targetPlayer then
			duelCastRE:FireServer(targetPlayer.UserId, power, castSeed, held)
		else
			castRE:FireServer(targetId, power, castSeed, held)
		end
	end
end)

-- Batidas nos carros durante o reboque aumentam a tensão
local function checkTraffic(root: BasePart, current: Fight, now: number)
	if now - current.lastBump < 1 then
		return
	end
	for _, vehicle in ipairs(TrafficVehicles.GetPool()) do
		if vehicle.active then
			local offset = root.Position - vehicle.pos
			local along = math.abs(offset.X * vehicle.dirX + offset.Z * vehicle.dirZ)
			local across = math.abs(-offset.X * vehicle.dirZ + offset.Z * vehicle.dirX)
			if along < vehicle.length * 0.5 + 1.2 and across < vehicle.width * 0.5 + 1 and math.abs(offset.Y) < 7 then
				current.lastBump = now
				current.state.tension += LassoMath.BUMP_TENSION
				bumpRE:FireServer()
				bumpSound:Play()
				Haptics.Play("hit")
				LassoHud.Toast("Bateu! Desvie dos carros", LassoHud.Colors.Bad, 1)
				return
			end
		end
	end
end

-- ===================== Radar =====================

local lastCreatureSeen = os.clock()
local guidedCreatureId: number? = nil
local guidePart: BasePart? = nil
local guideStartAttachment: Attachment? = nil
local guideEndpoint: Part? = nil
local guideCoreBeam: Beam? = nil
local guideGlowBeam: Beam? = nil
local guideFolder: Folder? = nil
local guideParts: { BasePart } = {}
local guideFrames: { CFrame } = {}

local GUIDE_SPACING = 8
local GUIDE_MAX_CHEVRONS = 8
local GUIDE_FLOW = 10
local GUIDE_HIDDEN = CFrame.new(0, -500, 0)
local GUIDE_CHEVRON_ANGLE = math.rad(36)
local GUIDE_CHEVRON_LEN = 0.9
local GUIDE_CHEVRON_DX = (GUIDE_CHEVRON_LEN * 0.5) * math.sin(GUIDE_CHEVRON_ANGLE)
local GUIDE_CHEVRON_DZ = (GUIDE_CHEVRON_LEN * 0.5) * math.cos(GUIDE_CHEVRON_ANGLE)
local GUIDE_LEFT = CFrame.new(-GUIDE_CHEVRON_DX, 0, GUIDE_CHEVRON_DZ) * CFrame.Angles(0, -GUIDE_CHEVRON_ANGLE, 0)
local GUIDE_RIGHT = CFrame.new(GUIDE_CHEVRON_DX, 0, GUIDE_CHEVRON_DZ) * CFrame.Angles(0, GUIDE_CHEVRON_ANGLE, 0)
local GUIDE_GOLD = Color3.fromRGB(255, 196, 36)
local GUIDE_BRIGHT = Color3.fromRGB(255, 224, 72)
local GUIDE_CREAM = Color3.fromRGB(255, 250, 200)

local function clearTutorialGuide()
	if guideCoreBeam then
		guideCoreBeam:Destroy()
		guideCoreBeam = nil
	end
	if guideGlowBeam then
		guideGlowBeam:Destroy()
		guideGlowBeam = nil
	end
	if guideStartAttachment then
		guideStartAttachment:Destroy()
		guideStartAttachment = nil
	end
	if guideEndpoint then
		guideEndpoint:Destroy()
		guideEndpoint = nil
	end
	if guideFolder then
		guideFolder.Parent = nil
	end
	guidePart = nil
end

local function guideAnchorOf(root: BasePart): (BasePart, Vector3)
	local character = root.Parent
	local lowerTorso = if character then character:FindFirstChild("LowerTorso") else nil
	if lowerTorso and lowerTorso:IsA("BasePart") then
		return lowerTorso, Vector3.new(0, 0.25, -0.35)
	end
	local torso = if character then character:FindFirstChild("Torso") else nil
	if torso and torso:IsA("BasePart") then
		return torso, Vector3.new(0, -0.3, -0.45)
	end
	return root, Vector3.new(0, -0.35, -0.45)
end

local function ensureTutorialGuide(root: BasePart)
	local anchorPart, anchorOffset = guideAnchorOf(root)
	if guidePart == anchorPart and guideStartAttachment and guideStartAttachment.Parent == anchorPart and guideCoreBeam and guideGlowBeam and guideEndpoint then
		guideStartAttachment.Position = anchorOffset
		return
	end
	clearTutorialGuide()

	local startAttachment = Instance.new("Attachment")
	startAttachment.Name = "TutorialGuideStart"
	startAttachment.Position = anchorOffset
	startAttachment.Parent = anchorPart

	local endpoint = Instance.new("Part")
	endpoint.Name = "TutorialGuideEndpoint"
	endpoint.Size = Vector3.new(0.15, 0.15, 0.15)
	endpoint.Transparency = 1
	endpoint.Anchored = true
	endpoint.CanCollide = false
	endpoint.CanTouch = false
	endpoint.CanQuery = false
	endpoint.CastShadow = false
	endpoint.Parent = Workspace

	local endAttachment = Instance.new("Attachment")
	endAttachment.Name = "TutorialGuideEnd"
	endAttachment.Parent = endpoint

	-- Halo externo dourado com pontas suaves
	local glow = Instance.new("Beam")
	glow.Name = "TutorialGuideGlow"
	glow.Attachment0 = startAttachment
	glow.Attachment1 = endAttachment
	glow.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, GUIDE_GOLD),
		ColorSequenceKeypoint.new(0.5, GUIDE_CREAM),
		ColorSequenceKeypoint.new(1, GUIDE_GOLD),
	})
	glow.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.12, 0.65),
		NumberSequenceKeypoint.new(0.88, 0.65),
		NumberSequenceKeypoint.new(1, 1),
	})
	glow.Width0 = 0.9
	glow.Width1 = 0.65
	glow.Segments = 16
	glow.FaceCamera = true
	glow.LightEmission = 1
	glow.LightInfluence = 0
	glow.ZOffset = -0.05
	glow.Parent = endpoint

	-- Feixe central fino e brilhante
	local core = Instance.new("Beam")
	core.Name = "TutorialGuideCore"
	core.Attachment0 = startAttachment
	core.Attachment1 = endAttachment
	core.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, GUIDE_BRIGHT),
		ColorSequenceKeypoint.new(0.5, GUIDE_CREAM),
		ColorSequenceKeypoint.new(1, GUIDE_GOLD),
	})
	core.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.95),
		NumberSequenceKeypoint.new(0.08, 0.12),
		NumberSequenceKeypoint.new(0.92, 0.1),
		NumberSequenceKeypoint.new(1, 0.95),
	})
	core.Width0 = 0.24
	core.Width1 = 0.16
	core.Segments = 16
	core.FaceCamera = true
	core.LightEmission = 0.85
	core.LightInfluence = 0
	core.Parent = endpoint

	-- Pool de chevrons neon que deslizam da barriga até a criatura
	if not guideFolder then
		local folder = Instance.new("Folder")
		folder.Name = "IFSul_TutorialGuide"
		for i = 1, GUIDE_MAX_CHEVRONS * 2 do
			local part = Instance.new("Part")
			part.Name = "GuideChevron"
			part.Size = Vector3.new(0.24, 0.14, GUIDE_CHEVRON_LEN)
			part.Color = GUIDE_BRIGHT
			part.Material = Enum.Material.Neon
			part.Transparency = 0.15
			part.Anchored = true
			part.CanCollide = false
			part.CanQuery = false
			part.CanTouch = false
			part.CastShadow = false
			part.CFrame = GUIDE_HIDDEN
			part.Parent = folder
			guideParts[i] = part
			guideFrames[i] = GUIDE_HIDDEN
		end
		guideFolder = folder
	end

	guidePart = anchorPart
	guideStartAttachment = startAttachment
	guideEndpoint = endpoint
	guideCoreBeam = core
	guideGlowBeam = glow
end

-- No tutorial o jogador segue a linha até a criatura; o radar com seta fica reservado às raras fora dele.
local function tutorialActive(): boolean
	local index = player:GetAttribute("Tutorial")
	return typeof(index) == "number" and TutorialSteps.List[index] ~= nil
end

local function needsGuide(): boolean
	local index = player:GetAttribute("Tutorial")
	local step = if typeof(index) == "number" then TutorialSteps.List[index] else nil
	return step ~= nil
		and (step.id == "run" or step.id == "catch" or (step.id == "bank" and player:GetAttribute("Cargo") == nil))
end

-- Fora dele, só aponta criaturas muito raras
local function updateRadar(root: BasePart)
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	local bestScore = math.huge
	local position: Vector3? = nil
	local bestId: number? = nil
	local title, rarity, detail = "", "Comum", ""
	local guided = needsGuide()
	local inTutorial = tutorialActive()
	for _, s in pairs(CreatureRenderer.All()) do
		if s.mode ~= "fight" and not s.legend then -- a lenda tem painel próprio
			local distance = ((s.current - root.Position) * FLAT).Magnitude
			if distance < RADAR_RADIUS then
				lastCreatureSeen = os.clock()
				local m = Mutations.Get(s.mutation)
				local rank = CreatureCatalog.RarityRank[s.species.rarity]
				local veryRare = rank >= RADAR_RANK or (m ~= nil and m.value >= RADAR_MUTATION)
				-- Raridade alta compensa a distância; mutação vale por duas raridades a mais
				local score = distance / (rank + (if m then 2 else 0)) ^ 1.6
				if (guided or (veryRare and distance >= RADAR_MIN_DISTANCE)) and score < bestScore then
					bestScore = score
					position = s.current
					bestId = s.id
					title, rarity = s.species.name, s.species.rarity
					detail = if m then Mutations.Tag(m) .. "  •  " .. s.species.rarity else s.species.rarity
				end
			end
		end
	end
	if not position then
		guidedCreatureId = nil
		LassoHud.SetRadar(nil)
		return
	end
	if guided then
		guidedCreatureId = bestId
		LassoHud.SetRadar(nil)
	elseif inTutorial then
		guidedCreatureId = nil
		LassoHud.SetRadar(nil)
	else
		guidedCreatureId = nil
		local offset = (position - root.Position) * FLAT
		local localOffset = camera.CFrame:VectorToObjectSpace(offset)
		LassoHud.SetRadar(
			title,
			rarity,
			string.format("%s  •  %d m", detail, math.round(offset.Magnitude * Config.METERS_PER_STUD)),
			math.atan2(localOffset.X, -localOffset.Z)
		)
	end
end

local function updateTutorialGuide(root: BasePart)
	local id = guidedCreatureId
	if not tutorialActive() or not needsGuide() or not id then
		clearTutorialGuide()
		return
	end
	local target = CreatureRenderer.Get(id)
	if not target or target.mode == "fight" then
		clearTutorialGuide()
		return
	end
	ensureTutorialGuide(root)
	local height = if target.rig then math.clamp(target.rig.height * 0.52, 1.1, 5.5) else 2.0
	local endPos = target.current + Vector3.new(0, height, 0)
	local endpoint = guideEndpoint
	local startAtt = guideStartAttachment
	if endpoint then
		endpoint.Position = endPos
	end
	local now = os.clock()
	if guideGlowBeam then
		local pulse = math.sin(now * 4) * 0.1
		guideGlowBeam.Width0 = 0.9 + pulse
		guideGlowBeam.Width1 = 0.65 + pulse * 0.7
	end
	local folder = guideFolder
	if folder and startAtt then
		if not folder.Parent then
			folder.Parent = Workspace
		end
		local startPos = startAtt.WorldPosition
		local delta = endPos - startPos
		local length = delta.Magnitude
		local phase = (now * GUIDE_FLOW) % GUIDE_SPACING
		local dir = if length > 0.1 then delta / length else Vector3.new(0, 0, -1)
		for i = 1, GUIDE_MAX_CHEVRONS do
			local dist = phase + (i - 1) * GUIDE_SPACING
			local a, b = GUIDE_HIDDEN, GUIDE_HIDDEN
			local alpha = 1
			if length > 7 and dist > 2.2 and dist < length - 2.2 then
				local base = CFrame.lookAlong(startPos + dir * dist, dir)
				a, b = base * GUIDE_LEFT, base * GUIDE_RIGHT
				local t = dist / length
				local fade = math.min(t / 0.15, (1 - t) / 0.15, 1)
				alpha = 1 - 0.88 * fade
			end
			guideFrames[i * 2 - 1] = a
			guideFrames[i * 2] = b
			guideParts[i * 2 - 1].Transparency = alpha
			guideParts[i * 2].Transparency = alpha
		end
		Workspace:BulkMoveTo(guideParts, guideFrames, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

local function updateHint()
	-- Fora do tutorial, só aparece quando não há nada para fazer por perto
	LassoHud.SetHint(if os.clock() - lastCreatureSeen > 8 then "Nenhuma criatura por aqui. Volte para uma rua!" else "")
end

-- Gira a câmera suavemente para manter a criatura à frente durante a disputa
local function followCreature(root: BasePart, creaturePosition: Vector3, dt: number)
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	local look = camera.CFrame.LookVector
	local wanted = creaturePosition - root.Position
	if (wanted * FLAT).Magnitude < 4 then
		return
	end
	-- Um pouco de lado, para o próprio personagem não encobrir a criatura
	local difference = math.atan2(wanted.X, wanted.Z) + CAMERA_SIDE_ANGLE - math.atan2(look.X, look.Z)
	difference = (difference + math.pi) % (2 * math.pi) - math.pi
	local pivot = CFrame.new(root.Position)
	camera.CFrame = pivot * CFrame.Angles(0, difference * (1 - math.exp(-3 * dt)), 0) * pivot:Inverse() * camera.CFrame
end

local nextScan = 0
local surging = false
RunService:BindToRenderStep("LacoLasso", Enum.RenderPriority.Camera.Value + 3, function(dt: number)
	local root = currentRoot()
	local now = os.clock()
	if not root then
		RunState.aiming = false
		marker.Enabled = false
		clearTutorialGuide()
		return
	end

	local current = fight
	if current then
		clearTutorialGuide()
		local creature = CreatureRenderer.Get(current.id)
		if creature then
			followCreature(root, creature.current, dt)
		end
		if creature and Workspace:GetServerTimeNow() >= creature.startAt then
			-- O resultado vem do servidor; aqui só limitamos a previsão
			LassoMath.Step(current.params, current.state, math.min(dt, 0.1), pulling)
			current.state.stamina = math.max(0.01, current.state.stamina)
			checkTraffic(root, current, now)
		end
		local surgeIn = LassoMath.SurgeIn(current.params, current.state.time)
		-- Vibra no começo de cada arranque: é a hora de soltar
		if surgeIn <= 0 and not surging then
			Haptics.Play("tap")
		end
		surging = surgeIn <= 0
		local sweetMin, sweetMax = LassoMath.SweetZone(current.params.seed, current.state.time)
		LassoHud.UpdateFight(current.state, surgeIn, pulling, sweetMin, sweetMax)
		LassoHud.SetRadar(nil)
		marker.Enabled = false
		targetId = nil
		targetPlayer = nil
		return
	end

	local match = duel
	if match then
		clearTutorialGuide()
		local otherRoot = rootOf(match.other)
		if otherRoot and not match.isVictim then
			followCreature(root, otherRoot.Position, dt)
		end
		if now >= match.startAt then
			match.side.pulling = pulling
			match.time += dt
			RobberyRules.StepSide(match.side, match.seed, match.time, math.min(dt, 0.1))
		end
		local sweetMin, sweetMax = LassoMath.SweetZone(match.seed, match.time)
		LassoHud.UpdateDuel(
			if match.isVictim then 1 - match.grip else match.grip,
			match.side.tension,
			match.side.stun > 0,
			pulling,
			match.isVictim,
			sweetMin,
			sweetMax
		)
		LassoHud.SetRadar(nil)
		marker.Enabled = false
		targetId = nil
		targetPlayer = nil
		return
	end

	local lasso = ShopCatalog.GetOrDefault(player:GetAttribute("Lasso"))
	if now >= nextScan then
		nextScan = now + 0.12
		if not chargeStart then
			targetId, targetPlayer = chooseTarget(root, lasso.range)
		end
		updateRadar(root)
		updateHint()
	end
	updateTutorialGuide(root)
	local target = if targetId then CreatureRenderer.Get(targetId) else nil
	if target and target.mode == "fight" then
		target = nil
		targetId = nil
	end
	local prey = if targetPlayer then rootOf(targetPlayer) else nil
	local adornee: Instance? = if prey then prey.Parent elseif target and target.rig then target.rig.model else nil
	marker.Enabled = adornee ~= nil
	RunState.aiming = adornee ~= nil
	marker.Adornee = adornee

	local started = chargeStart
	if started then
		local held = now - started
		local position = if prey then prey.Position elseif target then target.current else nil
		LassoHud.SetCharge(
			LassoMath.ChargePower(held),
			if position then LassoMath.TargetPowerAt(((position - root.Position) * FLAT).Magnitude, lasso.range, castSeed, held) else nil
		)
	end
end)
