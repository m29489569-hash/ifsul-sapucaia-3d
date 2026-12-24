--!strict
-- Dono do progresso de cada jogador: carrega ao entrar, salva periodicamente, ao sair e ao fechar o servidor.
-- Atributos públicos no Player: Coins, Points, DataStatus ("loading" | "saved" | "offline").

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local SpeedCurve = require(ReplicatedStorage:WaitForChild("IFSul"):WaitForChild("SpeedCurve"))
local RankBoards = require(ReplicatedStorage:WaitForChild("IFSul"):WaitForChild("RankBoards"))
local ProfileStore = require(script.Parent:WaitForChild("ProfileStore"))

export type Profile = ProfileStore.Profile

local PlayerData = {}

local STORE_NAME = "LacoVeloz_v1"
local AUTOSAVE_SECONDS = 90
local LOAD_RETRY_SECONDS = 4
local MAX_LOAD_ATTEMPTS = 7

local SESSION = HttpService:GenerateGUID(false)

local profiles: { [Player]: Profile } = {}
local persistent: { [Player]: boolean } = {} -- false = sessão offline: joga normalmente, mas nunca grava
local releasing: { [number]: boolean } = {}
local store: ProfileStore.Store? = nil
local started = false
local closing = false

local function getCoinsAttribute(player: Player): number
	local v = player:GetAttribute("Coins")
	return if typeof(v) == "number" then v else 0
end

local function snapshot(player: Player, profile: Profile): Profile
	profile.coins = getCoinsAttribute(player)
	return profile
end

local function finishLoad(player: Player, profile: Profile, status: string)
	-- Soma moedas ganhas durante o carregamento (ex.: cartazes) para não perdê-las
	player:SetAttribute("Coins", profile.coins + getCoinsAttribute(player))
	player:SetAttribute("Points", profile.points)
	profiles[player] = profile
	persistent[player] = status == "saved"
	player:SetAttribute("DataStatus", status)
end

local function load(player: Player)
	player:SetAttribute("DataStatus", "loading")
	local userId = player.UserId
	while releasing[userId] do
		task.wait(0.2)
	end

	local activeStore = store
	local lastStatus: ProfileStore.LoadStatus = "error"
	if activeStore then
		for attempt = 1, MAX_LOAD_ATTEMPTS do
			local status, profile, err = ProfileStore.Load(activeStore, userId, SESSION, os.time())
			lastStatus = status
			if status == "ok" and profile then
				if player.Parent then
					finishLoad(player, profile, "saved")
				else
					-- Saiu durante o carregamento: solta a trava imediatamente
					ProfileStore.Save(activeStore, userId, SESSION, os.time(), profile, true)
				end
				return
			end
			if err then
				warn("[PlayerData] Falha ao carregar perfil:", err)
				-- No Studio sem acesso às APIs não adianta insistir
				if RunService:IsStudio() then
					break
				end
			end
			if not player.Parent then
				return
			end
			if attempt < MAX_LOAD_ATTEMPTS then
				task.wait(LOAD_RETRY_SECONDS)
			end
		end
	end

	if not player.Parent then
		return
	end
	if lastStatus == "locked" then
		player:Kick("Seu progresso ainda está sendo salvo em outro servidor. Entre novamente em alguns minutos.")
		return
	end
	-- Sem DataStore, a sessão vale só enquanto durar e nada é gravado por cima do progresso real
	finishLoad(player, ProfileStore.Sanitize(nil), "offline")
end

local function saveNow(player: Player, release: boolean): boolean
	local profile = profiles[player]
	local activeStore = store
	if not profile or not activeStore or not persistent[player] then
		return false
	end
	local data = snapshot(player, profile)
	local attempts = if release then 4 else 1
	for attempt = 1, attempts do
		local ok, err = ProfileStore.Save(activeStore, player.UserId, SESSION, os.time(), data, release)
		if ok then
			return true
		end
		warn("[PlayerData] Falha ao salvar perfil:", err)
		if attempt < attempts then
			task.wait(1.5)
		end
	end
	return false
end

local function release(player: Player)
	if not profiles[player] or releasing[player.UserId] then
		return
	end
	releasing[player.UserId] = true
	saveNow(player, true)
	profiles[player] = nil
	persistent[player] = nil
	releasing[player.UserId] = nil
end

function PlayerData.Get(player: Player): Profile?
	return profiles[player]
end

function PlayerData.WaitFor(player: Player, timeoutSeconds: number): Profile?
	local deadline = os.clock() + timeoutSeconds
	while not profiles[player] and player.Parent and os.clock() < deadline do
		task.wait(0.1)
	end
	return profiles[player]
end

function PlayerData.GetCoins(player: Player): number
	return getCoinsAttribute(player)
end

function PlayerData.AddCoins(player: Player, amount: number)
	player:SetAttribute("Coins", math.max(0, math.floor(getCoinsAttribute(player) + amount)))
	local profile = profiles[player]
	if profile and amount > 0 then
		profile.earned += math.floor(amount)
		local week = RankBoards.Week(os.time())
		if profile.week.id ~= week then
			profile.week = { id = week, coins = 0 }
		end
		profile.week.coins += math.floor(amount)
	end
end

function PlayerData.CountCatches(profile: Profile): number
	local total = 0
	for _, rec in pairs(profile.catches) do
		total += rec.count
	end
	return total
end

function PlayerData.CountSpecies(profile: Profile): number
	local n = 0
	for _ in pairs(profile.catches) do
		n += 1
	end
	return n
end

-- Registra uma captura no álbum. Devolve se a espécie é nova e se bateu o recorde de peso.
function PlayerData.RecordCatch(player: Player, speciesId: string, kg: number, mutation: string?): (boolean, boolean, any)
	local profile = profiles[player]
	if not profile then
		return false, false, nil
	end
	local old = profile.catches[speciesId]
	local mutations = if old then old.mutations else nil
	if mutation then
		mutations = if mutations then table.clone(mutations) else {}
		mutations[mutation] = true
	end
	local record = {
		count = (if old then old.count else 0) + 1,
		best = math.max(if old then old.best else 0, kg),
		mutations = mutations,
	}
	profile.catches[speciesId] = record
	PlayerData.PublishProgress(player)
	return old == nil, old ~= nil and kg > old.best, record
end

-- Pontos de treino e a velocidade que eles valem (muda enquanto o jogador corre)
function PlayerData.PublishSpeed(player: Player, profile: Profile)
	local maxSpeed = SpeedCurve.MaxSpeed(profile.points)
	player:SetAttribute("Points", profile.points)
	player:SetAttribute("MaxSpeed", maxSpeed)
	profile.topKmh = math.max(profile.topKmh, SpeedCurve.ToKmh(maxSpeed))
	local stats = player:FindFirstChild("leaderstats")
	local stat = if stats then stats:FindFirstChild("km/h") else nil
	if stat and stat:IsA("IntValue") then
		stat.Value = math.floor(SpeedCurve.ToKmh(maxSpeed) + 1e-6)
	end
end

-- Atributos públicos: velocidade, SpeciesCount, Rebirths e os números do placar
function PlayerData.PublishProgress(player: Player)
	local profile = profiles[player]
	if not profile then
		return
	end
	PlayerData.PublishSpeed(player, profile)
	player:SetAttribute("SpeciesCount", PlayerData.CountSpecies(profile))
	player:SetAttribute("Rebirths", profile.rebirths)
	local stats = player:FindFirstChild("leaderstats")
	if stats then
		local total = PlayerData.CountCatches(profile)
		for name, value in pairs({ Capturas = total, Renasc = profile.rebirths }) do
			local stat = stats:FindFirstChild(name)
			if stat and stat:IsA("IntValue") then
				stat.Value = value
			end
		end
	end
end

function PlayerData.Start()
	if started then
		return
	end
	started = true

	local ok, result = pcall(function()
		return DataStoreService:GetDataStore(STORE_NAME)
	end)
	if ok then
		store = result :: any
	else
		warn("[PlayerData] DataStore indisponível:", result)
	end

	Players.PlayerAdded:Connect(load)
	for _, player in ipairs(Players:GetPlayers()) do
		task.spawn(load, player)
	end
	Players.PlayerRemoving:Connect(release)

	task.spawn(function()
		while not closing do
			task.wait(AUTOSAVE_SECONDS)
			for _, player in ipairs(Players:GetPlayers()) do
				if closing then
					break
				end
				if persistent[player] and not releasing[player.UserId] then
					task.spawn(saveNow, player, false)
					task.wait(0.4)
				end
			end
		end
	end)

	game:BindToClose(function()
		closing = true
		for _, player in ipairs(Players:GetPlayers()) do
			task.spawn(release, player)
		end
		local deadline = os.clock() + 25
		while (next(releasing) ~= nil) and os.clock() < deadline do
			task.wait(0.1)
		end
	end)
end

return PlayerData
