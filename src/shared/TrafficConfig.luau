--!strict
-- Constantes do sistema de tráfego urbano cinemático (100% simulado no cliente).
-- Todas as grandezas "M"/"MPS" estão em metros e são convertidas para studs via Config.STUDS_PER_METER.

local Config = require(script.Parent:WaitForChild("Config"))

local SPM = Config.STUDS_PER_METER

export type DriverProfile = {
	name: string,
	weight: number,
	speedMin: number, -- fração do limite de velocidade
	speedMax: number,
	accelMps2: number,
	headwaySec: number,
}

local TrafficConfig = {}

TrafficConfig.SPM = SPM

-- ===================== Contratos de rede / hierarquia =====================
TrafficConfig.TEMPLATE_FOLDER_NAME = "TrafficTemplates" -- ReplicatedStorage.IFSul.TrafficTemplates
TrafficConfig.SNAPSHOT_REMOTE_NAME = "TrafficGetSnapshot" -- RemoteFunction em IFSul.Remotes (apenas grafo, nunca veículos)
TrafficConfig.WORKSPACE_FOLDER_NAME = "IFSul_Traffic"
TrafficConfig.TRAFFIC_LIGHT_TAG = "IFSulTrafficLight"

-- ===================== Geometria base =====================
-- Altura da face superior do asfalto (mesmo piso usado pelos ParkedCars em CityTileCodec).
TrafficConfig.ROAD_SURFACE_Y = 0.11

TrafficConfig.SNAPSHOT_RADIUS_M = 520
TrafficConfig.SNAPSHOT_REFRESH_DIST_M = 150
TrafficConfig.SNAPSHOT_POLL_SECONDS = 4

-- ===================== LOD / alcance (metros) =====================
TrafficConfig.NEAR_RANGE_M = 100 -- atualização por frame
TrafficConfig.MEDIUM_RANGE_M = 260 -- 15-20 Hz
TrafficConfig.DESPAWN_RANGE_M = 340 -- acima disso: retorno imediato ao pool
TrafficConfig.SPAWN_MIN_RANGE_M = 120
TrafficConfig.SPAWN_MAX_RANGE_M = 290
TrafficConfig.SPAWN_VISIBLE_MIN_RANGE_M = 185 -- dentro do campo de visão só nasce além disto
TrafficConfig.MEDIUM_HZ = 16
TrafficConfig.FAR_HZ = 8
TrafficConfig.LIGHT_FOCUS_RANGE_M = 45 -- raio dos poucos focos de luz reais (máx. MAX_REAL_LIGHTS)
TrafficConfig.MAX_REAL_LIGHTS = 3

-- ===================== Pool / regulador de frametime =====================
TrafficConfig.POOL_SIZE_DESKTOP = 64
TrafficConfig.POOL_SIZE_MOBILE = 36
TrafficConfig.MIN_ACTIVE_VEHICLES = 14
TrafficConfig.FRAMETIME_HIGH = 0.020 -- reduz teto acima de ~20 ms
TrafficConfig.FRAMETIME_LOW = 0.0175 -- recupera abaixo disto
TrafficConfig.SPAWNS_PER_FRAME = 2

-- ===================== Dinâmica longitudinal (IDM simplificado) =====================
TrafficConfig.DECEL_COMFORT_MPS2 = 3.0
TrafficConfig.DECEL_MAX_MPS2 = 9.0
TrafficConfig.MIN_GAP_M = 2.5
TrafficConfig.LEADER_LOOKAHEAD_M = 70
TrafficConfig.STOP_LINE_SETBACK_M = 6.5
TrafficConfig.SIGNAL_LOOKAHEAD_M = 90
TrafficConfig.PARKED_SLOT_HALF_WIDTH_M = 1.05
TrafficConfig.CAR_HALF_WIDTH_M = 0.95
TrafficConfig.PLAYER_BRAKE_LOOKAHEAD_M = 48
TrafficConfig.PLAYER_LANE_MARGIN_M = 1.5

-- Tolerâncias anti-deadlock (segundos parado na linha de retenção)
TrafficConfig.YIELD_FORCE_SECONDS = 6
TrafficConfig.BOX_FORCE_SECONDS = 14
TrafficConfig.STUCK_RECYCLE_SECONDS = 45

TrafficConfig.LANE_CHANGE_SECONDS = 2.4
TrafficConfig.LANE_CHANGE_COOLDOWN = 8
TrafficConfig.CONNECTOR_SAMPLES = 8

-- ===================== Sinalização semafórica determinística =====================
TrafficConfig.SIGNAL_GREEN_SEC = 20
TrafficConfig.SIGNAL_YELLOW_SEC = 3.5
TrafficConfig.SIGNAL_ALL_RED_SEC = 2
TrafficConfig.SIGNAL_STATE_GREEN = 0
TrafficConfig.SIGNAL_STATE_YELLOW = 1
TrafficConfig.SIGNAL_STATE_RED = 2

-- ===================== Perfis de motorista =====================
TrafficConfig.DriverProfiles = {
	{ name = "prudent", weight = 0.30, speedMin = 0.85, speedMax = 0.95, accelMps2 = 1.6, headwaySec = 1.7 },
	{ name = "normal", weight = 0.50, speedMin = 0.98, speedMax = 1.02, accelMps2 = 2.0, headwaySec = 1.3 },
	{ name = "hurried", weight = 0.20, speedMin = 1.05, speedMax = 1.12, accelMps2 = 2.6, headwaySec = 1.0 },
} :: { DriverProfile }

-- ===================== Densidade por hierarquia viária =====================
-- Peso relativo de spawn por classe (RoadGraph.RCLASS_*): intenso / moderado / leve / eventual.
TrafficConfig.ClassWeight = {
	[0] = 0.08, -- unknown
	[1] = 1.0, -- motorway
	[2] = 1.0, -- trunk
	[3] = 1.0, -- primary
	[4] = 0.55, -- secondary
	[5] = 0.40, -- tertiary
	[6] = 0.12, -- residential
	[7] = 0.05, -- living_street
	[8] = 0.14, -- unclassified
	[9] = 0.04, -- service
	[10] = 0.02, -- track
} :: { [number]: number }
TrafficConfig.ARTERIAL_NAME_PATTERN = "Copacabana"
TrafficConfig.ARTERIAL_WEIGHT = 1.0

-- Fator por horário (ClockTime 0..24): mais carros de dia, menos de madrugada/noite.
TrafficConfig.HourlyDensity = {
	{ 0, 0.30 },
	{ 5, 0.30 },
	{ 7, 0.85 },
	{ 9, 1.00 },
	{ 16, 0.95 },
	{ 18, 1.00 },
	{ 20, 0.75 },
	{ 22, 0.55 },
	{ 24, 0.30 },
} :: { { number } }

return TrafficConfig
