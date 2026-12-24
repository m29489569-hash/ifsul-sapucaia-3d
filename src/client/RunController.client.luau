--!strict
-- Corrida: aceleração com embalo até a velocidade máxima treinada, reboque do laço, câmera e velocímetro.
-- Shift (segurar) anda devagar, útil dentro dos prédios.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local SpeedCurve = require(IFSulFolder:WaitForChild("SpeedCurve"))
local RunState = require(script.Parent:WaitForChild("RunState"))
local UiKit = require(script.Parent:WaitForChild("UiKit"))

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local FLAT = Vector3.new(1, 0, 1)

-- A corrida e os painéis precisam de tela larga
playerGui.ScreenOrientation = Enum.ScreenOrientation.LandscapeSensor

-- ===================== Entrada =====================

local inputContext = Instance.new("InputContext")
inputContext.Name = "LacoRunInput"
local walkAction = Instance.new("InputAction")
walkAction.Name = "Walk"
walkAction.Type = Enum.InputActionType.Bool
walkAction.Parent = inputContext
for _, key in ipairs({ Enum.KeyCode.LeftShift, Enum.KeyCode.RightShift, Enum.KeyCode.ButtonL2 }) do
	local binding = Instance.new("InputBinding")
	binding.KeyCode = key
	binding.Parent = walkAction
end

local autoAction = Instance.new("InputAction")
autoAction.Name = "AutoRun"
autoAction.Type = Enum.InputActionType.Bool
autoAction.Parent = inputContext
for _, key in ipairs({ Enum.KeyCode.R, Enum.KeyCode.ButtonL1 }) do
	local binding = Instance.new("InputBinding")
	binding.KeyCode = key
	binding.Parent = autoAction
end

local controls: any = nil
task.spawn(function()
	local module = player:WaitForChild("PlayerScripts"):WaitForChild("PlayerModule", 20)
	if module then
		controls = (require(module) :: any):GetControls()
	end
end)

-- ===================== Velocímetro =====================

local oldGui = playerGui:FindFirstChild("LacoSpeedHUD")
if oldGui then
	oldGui:Destroy()
end
local gui = Instance.new("ScreenGui")
gui.Name = "LacoSpeedHUD"
gui.ResetOnSpawn = false
gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = playerGui
UiKit.AutoScale(gui)
inputContext.Parent = gui -- dentro do ScreenGui sem ResetOnSpawn para sobreviver ao renascimento

local panel = Instance.new("Frame")
panel.Name = "Speedometer"
panel.AnchorPoint = Vector2.new(0.5, 1)
panel.Position = UDim2.new(0.5, 0, 1, -14)
panel.Size = UDim2.fromOffset(320, 74)
panel.BackgroundTransparency = 1
panel.Parent = gui

local panelScale = Instance.new("UIScale")
panelScale.Parent = panel
local function fitPanel()
	local short = UiKit.IsShort(gui.AbsoluteSize)
	panelScale.Scale = if short then 0.75 else 1
	panel.Position = UDim2.new(0.5, 0, 1, if short then -4 else -14)
end
gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(fitPanel)
fitPanel()

local speedLabel = UiKit.Label(panel, "", 38)
speedLabel.Size = UDim2.new(1, 0, 0, 40)
local bar, fill, maxLabel = UiKit.Bar(panel, UiKit.Colors.Good, 15)
bar.Size = UDim2.new(1, 0, 0, 26)
bar.Position = UDim2.fromOffset(0, 45)
local shoe = UiKit.Image(bar, UiKit.Icons.Speed, UDim2.fromOffset(56, 56), UDim2.new(0, -30, 0.5, -31))
shoe.ZIndex = 3

local popup = UiKit.Label(panel, "", 32)
popup.Size = UDim2.new(2, 0, 0, 34)
popup.Position = UDim2.new(-0.5, 0, 0, -40)
popup.TextTransparency = 1
local popupOutline = popup:FindFirstChild("TextOutline") :: UIStroke
popupOutline.Transparency = 1

local levelSound = Instance.new("Sound")
levelSound.SoundId = "rbxasset://sounds/electronicpingshort.wav"
levelSound.Volume = 0.5
levelSound.PlaybackSpeed = 1.3
levelSound.Parent = gui

local function showLevelUp(kmh: number, color: Color3)
	popup.Text = string.format("%d km/h!", kmh)
	popup.TextColor3 = color
	popup.TextTransparency = 0
	popupOutline.Transparency = 0
	popup.Position = UDim2.new(-0.5, 0, 0, -30)
	TweenService:Create(popup, TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
		Position = UDim2.new(-0.5, 0, 0, -46),
	}):Play()
	local fade = TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.In, 0, false, 1.4)
	TweenService:Create(popup, fade, { TextTransparency = 1 }):Play()
	TweenService:Create(popupOutline, fade, { Transparency = 1 }):Play()
	levelSound:Play()
end

local lastMilestone: number? = nil
local function refreshTraining()
	local points = player:GetAttribute("Points")
	if typeof(points) ~= "number" then
		return
	end
	local maxSpeed = SpeedCurve.MaxSpeed(points)
	local current, nextKmh, progress = SpeedCurve.Milestone(points)
	local color = SpeedCurve.TrailColor(maxSpeed)
	fill.Size = UDim2.fromScale(progress, 1)
	fill.BackgroundColor3 = color
	maxLabel.Text = string.format("Máxima %d km/h  •  próximo %d", math.floor(SpeedCurve.ToKmh(maxSpeed) + 1e-6), nextKmh)
	if lastMilestone and current > lastMilestone then
		showLevelUp(current, color)
	end
	if player:GetAttribute("DataStatus") ~= "loading" then
		lastMilestone = current
	end
end
player:GetAttributeChangedSignal("Points"):Connect(refreshTraining)
refreshTraining()

local offlineLabel = Instance.new("TextLabel")
offlineLabel.Name = "OfflineNotice"
offlineLabel.AnchorPoint = Vector2.new(1, 1)
offlineLabel.Position = UDim2.new(1, -12, 1, -8)
offlineLabel.Size = UDim2.fromOffset(330, 18)
offlineLabel.BackgroundTransparency = 1
offlineLabel.Font = UiKit.Font
offlineLabel.TextSize = 13
offlineLabel.TextXAlignment = Enum.TextXAlignment.Right
offlineLabel.TextColor3 = Color3.fromRGB(255, 196, 90)
offlineLabel.TextStrokeTransparency = 0.5
offlineLabel.Text = "O progresso desta sessão não será salvo"
offlineLabel.Visible = false
offlineLabel.Parent = gui
-- No celular o canto direito é do botão de pular: o aviso fica ao lado do velocímetro
local function fitOffline()
	local short = UiKit.IsShort(gui.AbsoluteSize)
	offlineLabel.AnchorPoint = Vector2.new(if short then 0 else 1, 1)
	offlineLabel.Position = if short then UDim2.new(0.5, 128, 1, -4) else UDim2.new(1, -12, 1, -8)
	offlineLabel.Size = UDim2.fromOffset(if short then 112 else 330, if short then 24 else 18)
	offlineLabel.TextSize = if short then 10 else 13
	offlineLabel.TextWrapped = short
	offlineLabel.TextXAlignment = if short then Enum.TextXAlignment.Left else Enum.TextXAlignment.Right
end
gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(fitOffline)
fitOffline()
local function refreshDataStatus()
	offlineLabel.Visible = player:GetAttribute("DataStatus") == "offline"
end
player:GetAttributeChangedSignal("DataStatus"):Connect(refreshDataStatus)
refreshDataStatus()

-- ===================== Corrida automática =====================

-- Corre para onde a câmera olha, sem precisar segurar o direcional. No toque fica acima do botão de pular.
local autoButton = Instance.new("TextButton")
autoButton.Name = "AutoButton"
autoButton.AnchorPoint = Vector2.new(0.5, 0.5)
autoButton.Size = UDim2.fromOffset(58, 58)
autoButton.Text = ""
autoButton.Parent = gui
UiKit.Skin(autoButton, 29, 3, 4)
UiKit.CenterIcon(autoButton, UiKit.Icons.Speed, 0.74).Position = UDim2.fromScale(0.5, 0.38)
local autoText = UiKit.Label(autoButton, "AUTO", 14)
autoText.AnchorPoint = Vector2.new(0.5, 1)
autoText.Position = UDim2.new(0.5, 0, 1, -6)
autoText.Size = UDim2.new(1, 0, 0, 14)

local function setAuto(on: boolean)
	RunState.auto = on
	autoButton.BackgroundColor3 = if on then UiKit.Colors.Good else UiKit.Colors.Slate
end
setAuto(false)
local function fitAuto()
	-- O botão de pular do Roblox tem dois tamanhos e não acompanha a nossa escala
	local size = gui.AbsoluteSize
	local scale = UiKit.ScaleFor(size)
	autoButton.Position = if math.min(size.X, size.Y) > 500
		then UDim2.new(1, -110 / scale, 1, -250 / scale)
		else UDim2.new(1, -60 / scale, 1, -128 / scale)
	autoButton.Visible = UserInputService.PreferredInput == Enum.PreferredInput.Touch
end
gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(fitAuto)
UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(fitAuto)
fitAuto()
autoButton.Activated:Connect(function()
	setAuto(not RunState.auto)
end)
autoAction.Pressed:Connect(function()
	if not UserInputService:GetFocusedTextBox() then
		setAuto(not RunState.auto)
	end
end)

-- ===================== Chão de segurança =====================

-- Em alta velocidade o próximo quarteirão pode ainda não ter chegado: este piso invisível evita a queda no vazio.
local safetyFloor = Instance.new("Part")
safetyFloor.Name = "LacoSafetyFloor"
safetyFloor.Size = Vector3.new(1200, 4, 1200)
safetyFloor.Anchored = true
safetyFloor.Transparency = 1
safetyFloor.CanQuery = false
safetyFloor.CanTouch = false
safetyFloor.CastShadow = false
safetyFloor.Parent = Workspace

-- ===================== Movimento =====================

local cruise = 0
local heading = Vector3.zero
local blockedFor = 0
local lateral = 0

local function maxRunSpeed(): number
	-- Na perseguição, quem carrega e quem caça correm em velocidades parecidas
	local chase = player:GetAttribute("ChaseSpeed")
	if typeof(chase) == "number" then
		return chase
	end
	local v = player:GetAttribute("MaxSpeed")
	return if typeof(v) == "number" then v else SpeedCurve.BASE
end

local function towStep(humanoid: Humanoid, root: BasePart, tow: RunState.Tow, dt: number)
	local steer = 0
	if controls then
		steer = controls:GetMoveVector().X
	end
	lateral += (steer * 11 - lateral) * (1 - math.exp(-5 * dt))
	local target = tow.getTarget(lateral)
	if not target then
		return
	end
	local offset = (target - root.Position) * FLAT
	local distance = offset.Magnitude
	humanoid.WalkSpeed = math.clamp(tow.speed * 0.6 + distance * 6, 0, tow.speed * 1.35 + 14)
	humanoid:Move(if distance > 1.2 then offset.Unit else Vector3.zero, false)
end

local function runStep(humanoid: Humanoid, root: BasePart, dt: number)
	local direction = humanoid.MoveDirection * FLAT
	local camera = Workspace.CurrentCamera
	if RunState.auto and camera then
		local look = camera.CFrame.LookVector * FLAT
		look = if look.Magnitude > 0.05 then look.Unit else heading
		if direction.Magnitude < 0.1 then
			direction = look
			humanoid:Move(look, false)
		elseif look:Dot(direction.Unit) < -0.6 then
			setAuto(false) -- puxou para trás: quer parar
		end
	end
	if direction.Magnitude < 0.1 then
		cruise = 0
		heading = Vector3.zero
		blockedFor = 0
		humanoid.WalkSpeed = SpeedCurve.BASE * 0.8
		return
	end
	direction = direction.Unit
	local top = if walkAction:GetState() then SpeedCurve.WALK else maxRunSpeed()
	cruise = math.max(cruise, math.min(top, SpeedCurve.BASE * 0.8))

	-- Curvas fechadas gastam embalo
	if heading.Magnitude > 0.5 then
		local turn = 1 - heading:Dot(direction)
		if turn > 0.05 and cruise > 40 then
			cruise = math.max(40, cruise * math.exp(-turn * 5 * dt))
		end
	end
	heading = if heading.Magnitude > 0.5 then heading:Lerp(direction, 1 - math.exp(-9 * dt)) else direction

	-- Bateu em algo: perde o embalo em vez de voltar disparado
	local actual = (root.AssemblyLinearVelocity * FLAT).Magnitude
	blockedFor = if actual < cruise * 0.35 then blockedFor + dt else 0
	if blockedFor > 0.3 then
		cruise = math.max(SpeedCurve.BASE * 0.8, actual)
		blockedFor = 0
	end

	if cruise < top then
		cruise = math.min(top, cruise + (14 + top * 0.42) * dt)
	else
		cruise = math.max(top, cruise - 240 * dt)
	end
	humanoid.WalkSpeed = cruise
end

RunService:BindToRenderStep("LacoRun", Enum.RenderPriority.Character.Value + 1, function(dt: number)
	local character = player.Character
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	if not humanoid or humanoid.Health <= 0 or not root or not root:IsA("BasePart") then
		RunState.speed = 0
		if RunState.auto then
			setAuto(false)
		end
		return
	end
	safetyFloor.Position = Vector3.new(root.Position.X, -2.6, root.Position.Z)

	local tow = RunState.tow
	if tow then
		cruise = math.min(maxRunSpeed(), tow.speed)
		towStep(humanoid, root, tow, dt)
	else
		lateral = 0
		runStep(humanoid, root, dt)
	end

	RunState.speed = (root.AssemblyLinearVelocity * FLAT).Magnitude
	-- Quanto mais rápido, mais alto o pulo: em boa velocidade dá para saltar muros e casas
	humanoid.UseJumpPower = false
	humanoid.JumpHeight = 7.2 + 24 * math.clamp(RunState.speed / SpeedCurve.CAP, 0, 1) ^ 0.8
	speedLabel.Text = string.format("%d km/h", math.floor(SpeedCurve.ToKmh(RunState.speed) + 0.5))

	local camera = Workspace.CurrentCamera
	if camera then
		local wanted = 70 + 26 * math.clamp(RunState.speed / SpeedCurve.CAP, 0, 1) ^ 0.6
		camera.FieldOfView += (wanted - camera.FieldOfView) * (1 - math.exp(-4 * dt))
	end
end)
