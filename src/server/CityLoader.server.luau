--!strict
-- Carrega e descarrega tiles de cidade em Workspace.IFSul_City a partir de ServerStorage.IFSulCity.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local Config = require(IFSulFolder:WaitForChild("Config"))
local CityStyle = require(IFSulFolder:WaitForChild("CityStyle"))
local CityManager = require(script.Parent:WaitForChild("CityManager"))

local LOOKAHEAD_MIN_SPEED = 50
local LOOKAHEAD_SECONDS = 4

local function collectPlayerPositions(): { Vector3 }
	local positions: { Vector3 } = {}
	for _, player in ipairs(Players:GetPlayers()) do
		local char = player.Character
		local root = if char then char:FindFirstChild("HumanoidRootPart") else nil
		if root and root:IsA("BasePart") then
			table.insert(positions, root.Position)
			-- Quem corre rápido também pede os tiles de onde estará daqui a alguns segundos
			local velocity = root.AssemblyLinearVelocity * Vector3.new(1, 0, 1)
			if velocity.Magnitude > LOOKAHEAD_MIN_SPEED then
				table.insert(positions, root.Position + velocity * LOOKAHEAD_SECONDS)
			end
		end
	end
	if #positions == 0 then
		table.insert(positions, Config.SpawnPosition)
	end
	return positions
end

task.spawn(function()
	CityManager.Init()
	if #CityManager.GetCities() == 0 then
		return
	end

	while true do
		local pending = CityManager.StepStreaming(collectPlayerPositions())
		-- Com tiles pendentes (ex.: após teleporte), repete em intervalo curto; caso contrário, intervalo normal.
		task.wait(if pending > 0 then CityStyle.PendingStepIntervalSeconds else CityStyle.CheckIntervalSeconds)
	end
end)
