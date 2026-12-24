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
local castPending = 0
local fight: Fight? = nil
local pulling = false
local duel: Duel? = nil
local targetId: number? = nil
local targetPlayer: Player? = nil
local totalCatches = 0
local albumReady = false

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

local goals = GoalsModal.Init(mainHud)
local ranking = RankModal.Init(mainHud)
local goalsButton = UiKit.MenuButton(menu, "GoalsButton", "Metas", UiKit.Colors.Orange, UiKit.Icons.Goals, 4)
UiKit.KeyHint(goalsButton, Enum.KeyCode.J, Enum.KeyCode.DPadDown)
goalsButton.Activated:Connect(goals.Toggle)
UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	-- Com uma janela aberta no controle (SelectedObject), o direcional navega dentro dela
	if gameProcessed or GuiService.SelectedObject then
		return
	end
	if input.KeyCode == Enum.KeyCode.C or input.KeyCode == Enum.KeyCode.DPadUp then
		album.Toggle()
	elseif input.KeyCode == Enum.KeyCode.J or input.KeyCode == Enum.KeyCode.DPadDown then
		goals.Toggle()
	elseif input.KeyCode == Enum.KeyCode.L or input.KeyCode == Enum.KeyCode.ButtonX then
		ranking.Toggle()
	end
end)
local rankButton = UiKit.MenuButton(menu, "RankButton", "Ranking", UiKit.Colors.Gold, UiKit.Icons.Trophy, 5)
UiKit.KeyHint(rankButton, Enum.KeyCode.L, Enum.KeyCode.ButtonX)
rankButton.Activated:Connect(ranking.Toggle)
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
		for _, record in pairs(catches) do
			totalCatches += record.count
		end
	end
	albumReady = true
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
		totalCatches += 1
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
		seed = 0,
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
		local power = LassoMath.ChargePower(os.clock() - started)
		if targetPlayer then
			duelCastRE:FireServer(targetPlayer.UserId, power)
		else
			castRE:FireServer(targetId, power)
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

local function updateRadar(root: BasePart)
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	local bestScore = math.huge
	local position: Vector3? = nil
	local title, rarity, detail = "", "Comum", ""
	for _, s in pairs(CreatureRenderer.All()) do
		if s.mode ~= "fight" and not s.legend then -- a lenda tem painel próprio
			local distance = ((s.current - root.Position) * FLAT).Magnitude
			if distance < RADAR_RADIUS then
				-- Raridade alta compensa a distância
				-- Mutação vale por duas raridades a mais
				local m = Mutations.Get(s.mutation)
				local score = distance / (CreatureCatalog.RarityRank[s.species.rarity] + (if m then 2 else 0)) ^ 1.6
				if score < bestScore then
					bestScore = score
					position = s.current
					title, rarity = s.species.name, s.species.rarity
					detail = if m then Mutations.Tag(m) .. "  •  " .. s.species.rarity else s.species.rarity
				end
			end
		end
	end
	if canRob() then
		for _, other in ipairs(Players:GetPlayers()) do
			local otherRoot = if other ~= player and CargoRenderer.IsRobbable(other) then rootOf(other) else nil
			local best = CargoRenderer.Best(other)
			if otherRoot and best then
				local rank = CreatureCatalog.RarityRank[best.species.rarity]
				local distance = ((otherRoot.Position - root.Position) * FLAT).Magnitude
				-- Quem roubou de você aparece sempre, para dar o troco
				local isThief = other:GetAttribute("WantedBy") == player.UserId
				if isThief or distance < RobberyRules.VISIBLE_RADIUS[rank] then
					local score = if isThief then -1 else distance / (rank + 1) ^ 1.6
					if score < bestScore then
						bestScore = score
						position = otherRoot.Position
						title = (if isThief then "Ladrão: " else "Roube: ") .. other.DisplayName
						rarity, detail = best.species.rarity, best.name
					end
				end
			end
		end
	end
	if not position then
		LassoHud.SetRadar(nil)
		return
	end
	lastCreatureSeen = os.clock()
	local offset = (position - root.Position) * FLAT
	local localOffset = camera.CFrame:VectorToObjectSpace(offset)
	LassoHud.SetRadar(
		title,
		rarity,
		string.format("%s  •  %d m", detail, math.round(offset.Magnitude * Config.METERS_PER_STUD)),
		math.atan2(localOffset.X, -localOffset.Z)
	)
end

local function updateHint()
	if os.clock() - lastCreatureSeen > 8 then
		LassoHud.SetHint("Nenhuma criatura por aqui. Volte para uma rua!")
	elseif not albumReady or totalCatches > 2 or player:GetAttribute("Tutorial") ~= nil then
		LassoHud.SetHint("")
	elseif chargeStart then
		LassoHud.SetHint("")
	elseif player:GetAttribute("Cargo") ~= nil and player:GetAttribute("SafeZone") == nil then
		LassoHud.SetHint("Siga o rastro verde e guarde a captura!")
	elseif targetId then
		LassoHud.SetHint(
			if UserInputService.PreferredInput == Enum.PreferredInput.Touch
				then "Segure LAÇAR e solte no verde"
				else "Segure o clique e solte no verde"
		)
	else
		LassoHud.SetHint("Siga a seta. Quanto mais você corre, mais rápido fica!")
	end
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
		marker.Enabled = false
		return
	end

	local current = fight
	if current then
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
		LassoHud.UpdateFight(current.state, surgeIn, pulling)
		LassoHud.SetRadar(nil)
		marker.Enabled = false
		targetId = nil
		targetPlayer = nil
		return
	end

	local match = duel
	if match then
		local otherRoot = rootOf(match.other)
		if otherRoot and not match.isVictim then
			followCreature(root, otherRoot.Position, dt)
		end
		if now >= match.startAt then
			match.side.pulling = pulling
			match.time += dt
			RobberyRules.StepSide(match.side, match.seed, match.time, math.min(dt, 0.1))
		end
		LassoHud.UpdateDuel(
			if match.isVictim then 1 - match.grip else match.grip,
			match.side.tension,
			match.side.stun > 0,
			pulling,
			match.isVictim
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
	local target = if targetId then CreatureRenderer.Get(targetId) else nil
	if target and target.mode == "fight" then
		target = nil
		targetId = nil
	end
	local prey = if targetPlayer then rootOf(targetPlayer) else nil
	local adornee: Instance? = if prey then prey.Parent elseif target and target.rig then target.rig.model else nil
	marker.Enabled = adornee ~= nil
	marker.Adornee = adornee

	local started = chargeStart
	if started then
		local position = if prey then prey.Position elseif target then target.current else nil
		LassoHud.SetCharge(
			LassoMath.ChargePower(now - started),
			if position then LassoMath.TargetPower(((position - root.Position) * FLAT).Magnitude, lasso.range) else nil
		)
	end
end)
