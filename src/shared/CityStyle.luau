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

-- Limites e parâmetros de decodificação IFC2 / IFC3
CityStyle.InvalidGraphIndex = 0xFFFF
CityStyle.GraphDecodeYieldStep = 32
CityStyle.MaxParkedCarsPerTile = 16
CityStyle.MaxTrafficLightsPerTile = 12
CityStyle.LegacyMaxParkedCarsPerTile = 12
CityStyle.LegacyMaxTrafficLightsPerTile = 6
CityStyle.MaxBusStopsPerTile = 2
CityStyle.MaxBenchesPerTile = 6
CityStyle.MaxTrashBinsPerTile = 8
CityStyle.MaxBushesPerTile = 40

-- Enums e bitflags do grafo viário IFC3 (espelhados em tools/city/codec.py)
CityStyle.RoadControlType = {
	Uncontrolled = 0,
	Priority = 1,
	Signalized = 2,
	Roundabout = 3,
	TileBorder = 4,
}

CityStyle.RoadControlTypeNames = {
	[0] = "uncontrolled",
	[1] = "priority",
	[2] = "signalized",
	[3] = "roundabout",
	[4] = "tile_border",
}

CityStyle.RoadClass = {
	Unknown = 0,
	Motorway = 1,
	Trunk = 2,
	Primary = 3,
	Secondary = 4,
	Tertiary = 5,
	Residential = 6,
	LivingStreet = 7,
	Unclassified = 8,
	Service = 9,
	Track = 10,
}

CityStyle.RoadClassNames = {
	[0] = "unknown",
	[1] = "motorway",
	[2] = "trunk",
	[3] = "primary",
	[4] = "secondary",
	[5] = "tertiary",
	[6] = "residential",
	[7] = "living_street",
	[8] = "unclassified",
	[9] = "service",
	[10] = "track",
}

CityStyle.RoadEdgeFlags = {
	IsOneway = 1,
	OnewayBackward = 2,
	AllowsParking = 4,
	IsBridge = 8,
	IsRoundabout = 16,
	IsLink = 32,
	IsUnpaved = 64,
	HasSidewalk = 128,
}

CityStyle.TurnRestrictionFlags = {
	IsProhibited = 1,
	FromBackward = 2,
	ToBackward = 4,
	MotorVehicleOnly = 8,
}

CityStyle.CrosswalkFlags = {
	HasStopLine = 1,
	HasZebra = 2,
}

CityStyle.ParkedSlotFlags = {
	SideLeft = 1,
	IsParallel = 2,
}

CityStyle.TrafficLightFlags = {
	IsCantilever = 1,
}

return CityStyle
