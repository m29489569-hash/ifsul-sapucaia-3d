--!strict
-- Servidor principal do IFSul — Câmpus Sapucaia do Sul (Roblox)
-- Configura a iluminação e a atmosfera (sempre de dia).

local Lighting = game:GetService("Lighting")
local MaterialService = game:GetService("MaterialService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local Config = require(IFSulFolder:WaitForChild("Config"))

-- Configura atmosfera, iluminação PBR, pós-processamento e nuvens
local function setupInitialEnvironment()
	pcall(function()
		MaterialService.Use2022Materials = true
	end)

	local day = Config.Lighting.Day
	Lighting.ClockTime = day.ClockTime
	Lighting.Brightness = day.Brightness
	Lighting.Ambient = day.Ambient
	Lighting.OutdoorAmbient = day.OutdoorAmbient
	Lighting.EnvironmentDiffuseScale = day.EnvironmentDiffuseScale
	Lighting.EnvironmentSpecularScale = day.EnvironmentSpecularScale
	Lighting.ShadowSoftness = day.ShadowSoftness
	Lighting.ColorShift_Top = day.ColorShift_Top
	Lighting.GeographicLatitude = Config.GeographicLatitude
	Lighting.GlobalShadows = true

	local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere")
	if not atmosphere then
		atmosphere = Instance.new("Atmosphere")
		atmosphere.Name = "CampusAtmosphere"
		atmosphere.Parent = Lighting
	end
	atmosphere.Density = day.AtmosphereDensity
	atmosphere.Offset = 0.25
	atmosphere.Color = day.AtmosphereColor
	atmosphere.Decay = day.AtmosphereDecay
	atmosphere.Glare = 0.15
	atmosphere.Haze = day.AtmosphereHaze

	local colorCorrection = Lighting:FindFirstChildOfClass("ColorCorrectionEffect")
	if not colorCorrection then
		colorCorrection = Instance.new("ColorCorrectionEffect")
		colorCorrection.Name = "CampusColorCorrection"
		colorCorrection.Parent = Lighting
	end
	colorCorrection.Enabled = true
	colorCorrection.Brightness = day.ColorCorrection.Brightness
	colorCorrection.Contrast = day.ColorCorrection.Contrast
	colorCorrection.Saturation = day.ColorCorrection.Saturation
	colorCorrection.TintColor = day.ColorCorrection.TintColor

	local bloom = Lighting:FindFirstChildOfClass("BloomEffect")
	if not bloom then
		bloom = Instance.new("BloomEffect")
		bloom.Name = "CampusBloom"
		bloom.Parent = Lighting
	end
	bloom.Enabled = true
	bloom.Intensity = day.Bloom.Intensity
	bloom.Size = day.Bloom.Size
	bloom.Threshold = day.Bloom.Threshold

	local sunRays = Lighting:FindFirstChildOfClass("SunRaysEffect")
	if not sunRays then
		sunRays = Instance.new("SunRaysEffect")
		sunRays.Name = "CampusSunRays"
		sunRays.Parent = Lighting
	end
	sunRays.Enabled = true
	sunRays.Intensity = day.SunRays.Intensity
	sunRays.Spread = day.SunRays.Spread

	local depthOfField = Lighting:FindFirstChildOfClass("DepthOfFieldEffect")
	if not depthOfField then
		depthOfField = Instance.new("DepthOfFieldEffect")
		depthOfField.Name = "CampusDepthOfField"
		depthOfField.Parent = Lighting
	end
	depthOfField.Enabled = true
	depthOfField.FarIntensity = 0.12
	depthOfField.FocusDistance = 240
	depthOfField.InFocusRadius = 180
	depthOfField.NearIntensity = 0

	local terrain = Workspace:FindFirstChildOfClass("Terrain")
	if terrain and not terrain:FindFirstChildOfClass("Clouds") then
		local clouds = Instance.new("Clouds")
		clouds.Cover = 0.45
		clouds.Density = 0.55
		clouds.Color = Color3.fromRGB(245, 248, 255)
		clouds.Parent = terrain
	end

	local campus = Workspace:FindFirstChild("IFSul_Campus")
	if campus then
		local lightsFolder = campus:FindFirstChild("Lights")
		if lightsFolder then
			for _, desc in ipairs(lightsFolder:GetDescendants()) do
				if desc:IsA("PointLight") then
					local alwaysOn = desc:GetAttribute("AlwaysOn") == true
					desc.Enabled = alwaysOn
					if alwaysOn then
						local dayB = desc:GetAttribute("DayBrightness")
						if typeof(dayB) == "number" then
							desc.Brightness = dayB
						end
					end
				end
			end
		end
	end
end

setupInitialEnvironment()
