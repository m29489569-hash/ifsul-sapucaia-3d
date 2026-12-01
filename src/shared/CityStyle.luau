--!strict
-- Constantes e estilos para geracao e streaming de tiles de cidade (Sapucaia do Sul e regiao).

local CityStyle = {}

CityStyle.METERS_PER_STUD = 0.28
CityStyle.STUDS_PER_METER = 1 / 0.28

-- Histerese de 300 m entre carga e descarga evita "piscar" de tiles na borda do raio.
CityStyle.LoadRadiusMeters = 850
CityStyle.UnloadRadiusMeters = 1150
CityStyle.LoadRadiusStuds = CityStyle.LoadRadiusMeters * CityStyle.STUDS_PER_METER
CityStyle.UnloadRadiusStuds = CityStyle.UnloadRadiusMeters * CityStyle.STUDS_PER_METER

CityStyle.CheckIntervalSeconds = 2.0
-- Intervalo curto usado enquanto ainda houver tiles candidatos pendentes (ex.: após teleporte).
CityStyle.PendingStepIntervalSeconds = 0.2
CityStyle.TileBatchYieldSize = 450

-- Orçamento por ciclo de streaming: no máximo N tiles iniciados por passo.
CityStyle.MaxTilesPerStep = 2
-- Tempo máximo (ms) de instanciação/descarga por frame antes de ceder com task.wait().
CityStyle.MaxDecodeMsPerFrame = 6
-- Orçamento maior para o carregamento imediato de destino de teleporte.
CityStyle.TeleportDecodeMsPerFrame = 12

-- Limites do pool de instâncias reutilizáveis (evita crescimento infinito de memória).
CityStyle.PoolMaxParts = 8000
CityStyle.PoolMaxWedges = 2000
CityStyle.PoolMaxProps = 4000

CityStyle.Materials = {
	[1] = Enum.Material.SmoothPlastic,
	[2] = Enum.Material.Concrete,
	[3] = Enum.Material.Grass,
	[4] = Enum.Material.Asphalt,
	[5] = Enum.Material.Slate,
	[6] = Enum.Material.Metal,
	[7] = Enum.Material.Glass,
	[8] = Enum.Material.Wood,
	[9] = Enum.Material.Neon,
	[10] = Enum.Material.Brick,
}

CityStyle.Categories = {
	[1] = "Ground",
	[2] = "Roads",
	[3] = "Sidewalks",
	[4] = "Buildings",
}

return CityStyle
