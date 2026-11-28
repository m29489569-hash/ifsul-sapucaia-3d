--!strict
-- Configurações globais e constantes métricas do IFSul — Câmpus Sapucaia do Sul (Roblox)

local Config = {}

-- Escala métrica oficial do Roblox: 1 stud = 0,28 metros
Config.METERS_PER_STUD = 0.28
Config.STUDS_PER_METER = 1 / 0.28 -- ~3.57142857

Config.CampusName = "IFSul — Câmpus Sapucaia do Sul"
Config.Address = "Av. Copacabana, 100 — Piratini, Sapucaia do Sul/RS"
Config.GeographicLatitude = -29.8

-- Spawn na praça da entrada principal (livre do bicicletário)
Config.SpawnPosition = Vector3.new(-51.1 * Config.STUDS_PER_METER, 1.5, 11.55 * Config.STUDS_PER_METER)
Config.SpawnLookAt = Vector3.new(-20.0 * Config.STUDS_PER_METER, 1.5, 8.0 * Config.STUDS_PER_METER)

-- Paleta institucional oficial da Rede Federal / IFSul
Config.Colors = {
	IFSulGreen = Color3.fromRGB(47, 158, 65),
	IFSulRed = Color3.fromRGB(205, 25, 30),
	PanelBg = Color3.fromRGB(16, 22, 28),
	PanelBorder = Color3.fromRGB(47, 158, 65),
	TextPrimary = Color3.fromRGB(244, 246, 248),
	TextMuted = Color3.fromRGB(168, 178, 188),
}

-- Movimentação e segurança
Config.WalkSpeed = 16
Config.SprintSpeed = 28
Config.TeleportCooldown = 1.0

-- Assets de UI
Config.CoinIconAssetId = "rbxassetid://135668915528258"

-- Administradores com todos os itens da loja liberados
Config.AdminUserIds = {
	5150379521,
}

-- Iluminação Dia / Noite (PBR + pós-processamento)
Config.Lighting = {
	Day = {
		ClockTime = 14,
		Brightness = 2.4,
		Ambient = Color3.fromRGB(70, 78, 88),
		OutdoorAmbient = Color3.fromRGB(115, 125, 138),
		EnvironmentDiffuseScale = 0.85,
		EnvironmentSpecularScale = 0.9,
		ShadowSoftness = 0.25,
		ColorShift_Top = Color3.fromRGB(255, 248, 232),
		AtmosphereDensity = 0.28,
		AtmosphereColor = Color3.fromRGB(199, 218, 236),
		AtmosphereDecay = Color3.fromRGB(120, 145, 175),
		AtmosphereHaze = 1.6,
		ColorCorrection = {
			Brightness = 0.02,
			Contrast = 0.08,
			Saturation = 0.06,
			TintColor = Color3.fromRGB(255, 252, 246),
		},
		Bloom = {
			Intensity = 0.22,
			Size = 24,
			Threshold = 1.35,
		},
		SunRays = {
			Intensity = 0.08,
			Spread = 0.75,
		},
	},
	Night = {
		ClockTime = 21.5,
		Brightness = 0.65,
		Ambient = Color3.fromRGB(24, 30, 44),
		OutdoorAmbient = Color3.fromRGB(38, 48, 70),
		EnvironmentDiffuseScale = 0.45,
		EnvironmentSpecularScale = 0.6,
		ShadowSoftness = 0.35,
		ColorShift_Top = Color3.fromRGB(140, 165, 210),
		AtmosphereDensity = 0.36,
		AtmosphereColor = Color3.fromRGB(28, 38, 58),
		AtmosphereDecay = Color3.fromRGB(18, 24, 40),
		AtmosphereHaze = 2.4,
		ColorCorrection = {
			Brightness = -0.02,
			Contrast = 0.1,
			Saturation = -0.05,
			TintColor = Color3.fromRGB(228, 238, 255),
		},
		Bloom = {
			Intensity = 0.45,
			Size = 28,
			Threshold = 1.1,
		},
		SunRays = {
			Intensity = 0.02,
			Spread = 0.6,
		},
	},
}

return Config
