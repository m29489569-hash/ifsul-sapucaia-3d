--!strict
-- Laço: mira, força do arremesso, disputa com reboque pelas ruas, radar e álbum.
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
local RoutePath = require(IFSulFolder:WaitForChild("RoutePath"))
local ShopCatalog = require(IFSulFolder:WaitForChild("ShopCatalog"))
local AlbumModal = require(script.Parent:WaitForChild("AlbumModal"))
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
local announceRE = remotes:WaitForChild("CatchAnnounce") :: RemoteEvent
local albumRF = remotes:WaitForChild("AlbumGet") :: RemoteFunction

local FLAT = Vector3.new(1, 0, 1)
local RADAR_RADIUS = 900
local CAMERA_SIDE_ANGLE = math.rad(13)
local AIM_COS = math.cos(math.rad(38))

type Fight = { id: number, params: LassoMath.Params, state: LassoMath.State, lastBump: number }

local chargeStart: number? = nil
local castPending = 0
local fight: Fight? = nil
local pulling = false
local targetId: number? = nil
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
local albumAction = action("Album", { Enum.KeyCode.C, Enum.KeyCode.DPadUp })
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
local topBar = mainHud:WaitForChild("TopLeftHud")
local mapButton = topBar:WaitForChild("MapButton") :: TextButton
local albumButton = mapButton:Clone()
albumButton.Name = "AlbumButton"
albumButton.LayoutOrder = 4
albumButton.Text = "Álbum"
albumButton.BackgroundColor3 = Color3.fromRGB(150, 84, 200)
local albumStroke = albumButton:FindFirstChildOfClass("UIStroke")
if albumStroke then
	albumStroke.Color = Color3.fromRGB(214, 160, 255)
end
albumButton.Parent = topBar
mapButton:GetPropertyChangedSignal("Size"):Connect(function()
	albumButton.Size = mapButton.Size
	albumButton.TextSize = mapButton.TextSize
end)
albumButton.Activated:Connect(album.Toggle)
albumAction.Pressed:Connect(function()
	if not UserInputService:GetFocusedTextBox() then
		album.Toggle()
	end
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

local function chooseTarget(root: BasePart, range: number): number?
	local camera = Workspace.CurrentCamera
	if not camera then
		return nil
	end
	local look = (camera.CFrame.LookVector * FLAT)
	look = if look.Magnitude > 0.01 then look.Unit else Vector3.new(0, 0, -1)
	local best: number? = nil
	local bestScore = math.huge
	for id, s in pairs(CreatureRenderer.All()) do
		if s.mode ~= "fight" then
			local offset = (s.current - root.Position) * FLAT
			local distance = offset.Magnitude
			if distance <= range and distance > 0.5 then
				local aligned = look:Dot(offset.Unit)
				if aligned > AIM_COS or distance < 25 then
					local score = distance * (2 - aligned) * (if id == targetId then 0.75 else 1)
					if score < bestScore and hasSight(root.Position, s.current) then
						best = id
						bestScore = score
					end
				end
			end
		end
	end
	return best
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
		if fight then
			pullRE:FireServer(active)
		end
	end
end

local function beginFight(id: number, params: LassoMath.Params, perfect: boolean)
	local creature = CreatureRenderer.Get(id)
	if not creature then
		return
	end
	fight = { id = id, params = params, state = LassoMath.NewState(perfect), lastBump = 0 }
	LassoHud.ShowFight(creature.species)
	hookSound:Play()
	if perfect then
		LassoHud.Toast("Arremesso perfeito!", LassoHud.Colors.Good, 1.2)
	end
	pulling = false
	setPulling(lassoAction:GetState() == true)

	RunState.tow = {
		speed = creature.species.flee,
		getTarget = function(lateral: number): Vector3?
			local s = CreatureRenderer.Get(id)
			local current = fight
			if not s or not s.path or not current then
				return nil
			end
			-- Quanto mais cansada a criatura, mais curta fica a corda
			local rope = math.max(12, s.rope * (0.4 + 0.6 * current.state.stamina))
			local along = math.max(0, CreatureRenderer.Traveled(s) - math.min(rope, s.rope))
			if along >= s.path.length - rope then
				along = math.max(0, math.min(along, s.path.length - 12))
			end
			local position, direction = RoutePath.Sample(s.path, along)
			return position + Vector3.new(-direction.Z, 0, direction.X) * lateral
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
}

resultRE.OnClientEvent:Connect(function(kind: string, data: any)
	castPending = 0
	if kind == "hooked" then
		beginFight(data.id, data.params, data.perfect)
		return
	end
	if fight then
		finishFight()
	end
	if kind == "caught" then
		totalCatches += 1
		album.Update(data.species, { count = data.count, best = data.best })
		catchSound:Play()
		LassoHud.ShowCatch(data)
	else
		failSound:Play()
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

announceRE.OnClientEvent:Connect(function(who: string, speciesId: string, kg: number)
	local species = CreatureCatalog.Get(speciesId)
	if species then
		LassoHud.Announce(
			string.format("%s laçou %s (%s)!", who, species.name, CreatureCatalog.FormatMass(kg)),
			CreatureCatalog.RarityColors[species.rarity]
		)
	end
end)

lassoAction.Pressed:Connect(function()
	if fight then
		setPulling(true)
		return
	end
	if chargeStart or os.clock() < castPending or album.IsVisible() or pointerOverButton() or not targetId then
		return
	end
	local character = player.Character
	if character and character:FindFirstChildOfClass("Tool") then
		return
	end
	chargeStart = os.clock()
end)

lassoAction.Released:Connect(function()
	if fight then
		setPulling(false)
		return
	end
	local started = chargeStart
	chargeStart = nil
	LassoHud.SetCharge(nil)
	if started and targetId then
		castPending = os.clock() + 1
		throwSound:Play()
		castRE:FireServer(targetId, LassoMath.ChargePower(os.clock() - started))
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
	local best = nil
	local bestScore = math.huge
	for _, s in pairs(CreatureRenderer.All()) do
		if s.mode ~= "fight" then
			local distance = ((s.current - root.Position) * FLAT).Magnitude
			if distance < RADAR_RADIUS then
				-- Raridade alta compensa a distância
				local score = distance / CreatureCatalog.RarityRank[s.species.rarity] ^ 1.6
				if score < bestScore then
					best = s
					bestScore = score
				end
			end
		end
	end
	if not best then
		LassoHud.SetRadar(nil)
		return
	end
	lastCreatureSeen = os.clock()
	local offset = (best.current - root.Position) * FLAT
	local localOffset = camera.CFrame:VectorToObjectSpace(offset)
	local meters = offset.Magnitude * Config.METERS_PER_STUD
	LassoHud.SetRadar(
		best.species.name,
		best.species.rarity,
		string.format("%s  •  %d m", best.species.rarity, math.round(meters)),
		math.atan2(localOffset.X, -localOffset.Z)
	)
end

local function updateHint()
	if os.clock() - lastCreatureSeen > 8 then
		LassoHud.SetHint("Nenhuma criatura por aqui. Volte para Sapucaia do Sul!")
	elseif not albumReady or totalCatches > 2 then
		LassoHud.SetHint("")
	elseif chargeStart then
		LassoHud.SetHint("")
	elseif targetId then
		LassoHud.SetHint(
			if UserInputService.TouchEnabled and not UserInputService.MouseEnabled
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
		LassoHud.UpdateFight(current.state, LassoMath.SurgeIn(current.params, current.state.time), pulling)
		LassoHud.SetRadar(nil)
		marker.Enabled = false
		targetId = nil
		return
	end

	local lasso = ShopCatalog.GetOrDefault(player:GetAttribute("Lasso"))
	if now >= nextScan then
		nextScan = now + 0.12
		if not chargeStart then
			targetId = chooseTarget(root, lasso.range)
		end
		updateRadar(root)
		updateHint()
	end
	local target = if targetId then CreatureRenderer.Get(targetId) else nil
	if target and target.mode == "fight" then
		target = nil
		targetId = nil
	end
	marker.Enabled = target ~= nil and target.rig ~= nil
	if target and target.rig then
		marker.Adornee = target.rig.model
	end

	local started = chargeStart
	if started then
		local distance = if target then ((target.current - root.Position) * FLAT).Magnitude else 0
		LassoHud.SetCharge(
			LassoMath.ChargePower(now - started),
			if target then LassoMath.TargetPower(distance, lasso.range) else nil
		)
	end
end)
