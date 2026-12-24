--!strict
-- Corrida que evolui: mede no servidor a distância percorrida e transforma em velocidade máxima.
-- O cliente move o personagem, mas só ganha treino por deslocamentos possíveis para a sua velocidade.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local Config = require(IFSulFolder:WaitForChild("Config"))
local SpeedCurve = require(IFSulFolder:WaitForChild("SpeedCurve"))
local CollisionGroups = require(script.Parent:WaitForChild("CollisionGroups"))
local PlayerData = require(script.Parent:WaitForChild("PlayerData"))

local SAMPLE_SECONDS = 0.25

local lastPosition: { [Player]: Vector3 } = {}
local lastSampleAt: { [Player]: number } = {}

local function createTrail(character: Model)
	local root = character:WaitForChild("HumanoidRootPart", 10)
	if not root or not root:IsA("BasePart") then
		return
	end
	local top = Instance.new("Attachment")
	top.Name = "TrailTop"
	top.Position = Vector3.new(0, 0.9, 0.4)
	top.Parent = root
	local bottom = Instance.new("Attachment")
	bottom.Name = "TrailBottom"
	bottom.Position = Vector3.new(0, -1.6, 0.4)
	bottom.Parent = root

	local trail = Instance.new("Trail")
	trail.Name = "SpeedTrail"
	trail.Attachment0 = top
	trail.Attachment1 = bottom
	trail.Lifetime = 0.35
	trail.LightEmission = 0.6
	trail.FaceCamera = false
	trail.Enabled = false
	trail.Transparency = NumberSequence.new(0.6, 1)
	trail.WidthScale = NumberSequence.new(1, 0.1)
	trail.Parent = root
end

local function setupCharacter(player: Player, character: Model)
	lastPosition[player] = nil
	local function assign(inst: Instance)
		if inst:IsA("BasePart") then
			inst.CollisionGroup = CollisionGroups.Players
		end
	end
	for _, inst in ipairs(character:GetDescendants()) do
		assign(inst)
	end
	character.DescendantAdded:Connect(assign)
	createTrail(character)
end

local function refreshDerived(player: Player, profile: PlayerData.Profile)
	local maxSpeed = SpeedCurve.MaxSpeed(profile.points)
	player:SetAttribute("Points", profile.points)
	player:SetAttribute("MaxSpeed", maxSpeed)
	local stats = player:FindFirstChild("leaderstats")
	local speedStat = if stats then stats:FindFirstChild("km/h") else nil
	if speedStat and speedStat:IsA("IntValue") then
		speedStat.Value = math.floor(SpeedCurve.ToKmh(maxSpeed) + 1e-6)
	end
end

local function setupPlayer(player: Player)
	player:SetAttribute("MaxSpeed", SpeedCurve.BASE)
	player.CharacterAdded:Connect(function(character: Model)
		setupCharacter(player, character)
	end)
	if player.Character then
		task.spawn(setupCharacter, player, player.Character)
	end

	local profile = PlayerData.WaitFor(player, 60)
	if not profile or not player.Parent then
		return
	end
	local stats = Instance.new("Folder")
	stats.Name = "leaderstats"
	local speedStat = Instance.new("IntValue")
	speedStat.Name = "km/h"
	speedStat.Parent = stats
	local catchStat = Instance.new("IntValue")
	catchStat.Name = "Capturas"
	local total = 0
	for _, rec in pairs(profile.catches) do
		total += rec.count
	end
	catchStat.Value = total
	catchStat.Parent = stats
	stats.Parent = player
	player:SetAttribute("SpeciesCount", PlayerData.CountSpecies(profile))
	refreshDerived(player, profile)
end

local function sample(player: Player, now: number)
	local profile = PlayerData.Get(player)
	local character = player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	if not profile or not humanoid or not root or not root:IsA("BasePart") then
		lastPosition[player] = nil
		return
	end

	local position = root.Position
	local previous = lastPosition[player]
	local dt = now - (lastSampleAt[player] or now)
	lastPosition[player] = position
	lastSampleAt[player] = now
	if not previous or dt <= 0 or humanoid.Health <= 0 or humanoid.Sit then
		return
	end

	local delta = (position - previous) * Vector3.new(1, 0, 1)
	local speed = delta.Magnitude / dt
	local maxSpeed = SpeedCurve.MaxSpeed(profile.points)
	local towSpeed = player:GetAttribute("TowSpeed")
	local chaseSpeed = player:GetAttribute("ChaseSpeed")
	local allowed = math.max(
		maxSpeed,
		if typeof(towSpeed) == "number" then towSpeed * 1.4 else 0,
		if typeof(chaseSpeed) == "number" then chaseSpeed else 0
	)

	local trail = root:FindFirstChild("SpeedTrail")
	if trail and trail:IsA("Trail") then
		trail.Enabled = speed > 24 and speed < allowed * 2
		trail.Color = ColorSequence.new(SpeedCurve.TrailColor(maxSpeed))
	end

	-- Acima disso foi teleporte ou velocidade adulterada: não conta como treino
	if speed < 4 or speed > allowed * 1.3 + 12 then
		return
	end
	local meters = delta.Magnitude * Config.METERS_PER_STUD
	profile.meters += meters
	profile.points += meters * SpeedCurve.TrainMultiplier(PlayerData.CountSpecies(profile))
	refreshDerived(player, profile)
end

PlayerData.Start()

Players.PlayerAdded:Connect(setupPlayer)
for _, player in ipairs(Players:GetPlayers()) do
	task.spawn(setupPlayer, player)
end
Players.PlayerRemoving:Connect(function(player: Player)
	lastPosition[player] = nil
	lastSampleAt[player] = nil
end)

while true do
	task.wait(SAMPLE_SECONDS)
	local now = os.clock()
	for _, player in ipairs(Players:GetPlayers()) do
		sample(player, now)
	end
end
