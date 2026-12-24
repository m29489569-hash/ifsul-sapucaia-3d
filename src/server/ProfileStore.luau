--!strict
-- Leitura e gravação de perfis com trava de sessão: só um servidor por vez é dono do perfil,
-- então entrar rápido em outro servidor nunca sobrescreve progresso com dados antigos.
-- Não depende de Players nem do DataStore real: recebe o store pronto, o que permite testar com um falso.

local ProfileStore = {}

ProfileStore.VERSION = 1
-- Uma trava sem renovação por este tempo pertence a um servidor que caiu.
ProfileStore.LOCK_STALE_SECONDS = 300

export type CatchRecord = {
	count: number,
	best: number,
	mutations: { [string]: boolean }?, -- mutações já capturadas desta espécie
}
export type Daily = {
	day: number,
	picks: { string },
	have: { [string]: number },
	claimed: { [string]: boolean },
	bonus: boolean,
}
export type CargoItem = {
	species: string,
	kg: number,
	coins: number,
	paid: boolean, -- a vítima deste item já recebeu a compensação
	mutation: string?,
}
export type Profile = {
	version: number,
	coins: number,
	points: number, -- metros de treino acumulados (definem a velocidade máxima)
	meters: number, -- metros realmente percorridos
	catches: { [string]: CatchRecord },
	lassos: { [string]: boolean },
	equipped: string,
	cargo: { CargoItem }, -- capturas nas costas, ainda não guardadas
	stations: { [string]: boolean }, -- estações desbloqueadas
	rebirths: number,
	daily: Daily, -- missões do dia
	streak: number, -- dias seguidos completando as três
}
export type Store = {
	UpdateAsync: (self: any, key: string, fn: (any, any) -> (any, any)) -> any,
}
export type LoadStatus = "ok" | "locked" | "error"

local DEFAULT_LASSO = "corda_simples"
local HOME_STATION = "ifsul"
local MAX_CARGO = 3

local function safeNumber(v: unknown, fallback: number): number
	if typeof(v) == "number" and v == v and v >= 0 and v < 1e15 then
		return v
	end
	return fallback
end

local function sanitizeDaily(raw: any): Daily
	local src = if typeof(raw) == "table" then raw else {}
	local daily: Daily = {
		day = math.floor(safeNumber(src.day, 0)),
		picks = {},
		have = {},
		claimed = {},
		bonus = src.bonus == true,
	}
	if typeof(src.picks) == "table" then
		for _, id in ipairs(src.picks) do
			if typeof(id) == "string" and #daily.picks < 3 then
				table.insert(daily.picks, id)
				daily.have[id] = safeNumber(if typeof(src.have) == "table" then src.have[id] else nil, 0)
				daily.claimed[id] = if typeof(src.claimed) == "table" and src.claimed[id] == true then true else nil :: any
			end
		end
	end
	return daily
end

-- Sempre devolve um perfil completo, mesmo a partir de dados vazios, antigos ou corrompidos.
function ProfileStore.Sanitize(raw: any): Profile
	local src = if typeof(raw) == "table" then raw else {}
	local profile: Profile = {
		version = ProfileStore.VERSION,
		coins = math.floor(safeNumber(src.coins, 0)),
		points = safeNumber(src.points, 0),
		meters = safeNumber(src.meters, 0),
		catches = {},
		lassos = { [DEFAULT_LASSO] = true },
		equipped = DEFAULT_LASSO,
		cargo = {},
		stations = { [HOME_STATION] = true },
		rebirths = math.floor(safeNumber(src.rebirths, 0)),
		daily = sanitizeDaily(src.daily),
		streak = math.floor(safeNumber(src.streak, 0)),
	}
	if typeof(src.cargo) == "table" then
		for _, item in ipairs(src.cargo) do
			if #profile.cargo < MAX_CARGO and typeof(item) == "table" and typeof(item.species) == "string" then
				table.insert(profile.cargo, {
					species = item.species,
					kg = safeNumber(item.kg, 0),
					coins = math.floor(safeNumber(item.coins, 0)),
					paid = item.paid == true,
					mutation = if typeof(item.mutation) == "string" then item.mutation else nil,
				})
			end
		end
	end
	if typeof(src.stations) == "table" then
		for id, has in pairs(src.stations) do
			if typeof(id) == "string" and has == true then
				profile.stations[id] = true
			end
		end
	end
	if typeof(src.catches) == "table" then
		for id, rec in pairs(src.catches) do
			if typeof(id) == "string" and typeof(rec) == "table" then
				local count = math.floor(safeNumber(rec.count, 0))
				if count > 0 then
					local mutations: { [string]: boolean }? = nil
					if typeof(rec.mutations) == "table" then
						local found: { [string]: boolean } = {}
						for mutation, has in pairs(rec.mutations) do
							if typeof(mutation) == "string" and has == true then
								found[mutation] = true
							end
						end
						mutations = if next(found) then found else nil
					end
					profile.catches[id] = { count = count, best = safeNumber(rec.best, 0), mutations = mutations }
				end
			end
		end
	end
	if typeof(src.lassos) == "table" then
		for id, has in pairs(src.lassos) do
			if typeof(id) == "string" and has == true then
				profile.lassos[id] = true
			end
		end
	end
	if typeof(src.equipped) == "string" and profile.lassos[src.equipped] then
		profile.equipped = src.equipped
	end
	return profile
end

function ProfileStore.Load(store: Store, userId: number, session: string, now: number): (LoadStatus, Profile?, string?)
	local status: LoadStatus = "error"
	local loaded: Profile? = nil
	local ok, err = pcall(function()
		store:UpdateAsync("User_" .. tostring(userId), function(old: any): (any, any)
			local lock = if typeof(old) == "table" then old.lock else nil
			if
				typeof(lock) == "table"
				and lock.session ~= session
				and now - safeNumber(lock.at, 0) < ProfileStore.LOCK_STALE_SECONDS
			then
				status = "locked"
				return nil, nil
			end
			loaded = ProfileStore.Sanitize(old)
			status = "ok"
			local data = table.clone(loaded :: any)
			data.lock = { session = session, at = now }
			return data, { userId }
		end)
	end)
	if not ok then
		return "error", nil, tostring(err)
	end
	return status, if status == "ok" then loaded else nil, nil
end

-- Grava somente se esta sessão ainda for dona do perfil. release = true também solta a trava.
function ProfileStore.Save(
	store: Store,
	userId: number,
	session: string,
	now: number,
	profile: Profile,
	release: boolean
): (boolean, string?)
	local owned = false
	local ok, err = pcall(function()
		store:UpdateAsync("User_" .. tostring(userId), function(old: any): (any, any)
			local lock = if typeof(old) == "table" then old.lock else nil
			if typeof(lock) ~= "table" or lock.session ~= session then
				owned = false
				return nil, nil
			end
			owned = true
			local data = table.clone(profile :: any)
			data.lock = if release then nil else { session = session, at = now }
			return data, { userId }
		end)
	end)
	if not ok then
		return false, tostring(err)
	end
	if not owned then
		return false, "perfil pertence a outro servidor"
	end
	return true, nil
end

return ProfileStore
