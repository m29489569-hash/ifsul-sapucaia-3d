--!strict
-- Carrega e descarrega tiles de cidade em Workspace.IFSul_City a partir de ServerStorage.IFSulCity.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local Config = require(IFSulFolder:WaitForChild("Config"))
local CityStyle = require(IFSulFolder:WaitForChild("CityStyle"))
local CityManager = require(script.Parent:WaitForChild("CityManager"))

local function collectPlayerPositions(): { Vector3 }
	local positions: { Vector3 } = {}
	for _, player in ipairs(Players:GetPlayers()) do
		local char = player.Character
		local root = if char then char:FindFirstChild("HumanoidRootPart") else nil
		if root and root:IsA("BasePart") then
			table.insert(positions, root.Position)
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
