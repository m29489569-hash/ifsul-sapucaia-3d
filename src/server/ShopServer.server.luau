--!strict
-- Loja: compra por moedas e troca do item em uso, sempre validadas no servidor.
-- O que foi comprado e o que está em uso ficam no perfil salvo (PlayerData).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local ShopCatalog = require(IFSulFolder:WaitForChild("ShopCatalog"))
local Missions = require(script.Parent:WaitForChild("Missions"))
local PlayerData = require(script.Parent:WaitForChild("PlayerData"))
local Remotes = require(script.Parent:WaitForChild("RemoteRegistry"))
local Tutorial = require(script.Parent:WaitForChild("Tutorial"))

local getStateRF = Remotes.Function("ShopGetState")
local buyRF = Remotes.Function("ShopBuyOrEquip")

local function buildState(profile: PlayerData.Profile, ok: boolean, message: string?)
	local owned: { string } = {}
	for id, has in pairs(profile.items) do
		if has then
			table.insert(owned, id)
		end
	end
	return { ok = ok, message = message, owned = owned, worn = table.clone(profile.worn) }
end

getStateRF.OnServerInvoke = function(player: Player)
	local profile = PlayerData.WaitFor(player, 45)
	return if profile then buildState(profile, true) else { ok = false }
end

-- Publica o que está em uso para os outros sistemas (corda, carga, treino e rastro)
local function publish(player: Player, profile: PlayerData.Profile)
	for _, kind in ipairs(ShopCatalog.Kinds) do
		player:SetAttribute(kind.attribute, ShopCatalog.Resolve(kind.id, profile.worn[kind.id]).id)
	end
end

buyRF.OnServerInvoke = function(player: Player, itemId: unknown)
	local profile = PlayerData.Get(player)
	if not profile then
		return { ok = false, message = "Seu progresso ainda está carregando." }
	end
	local item = if typeof(itemId) == "string" then ShopCatalog.GetById(itemId) else nil
	if not item then
		return buildState(profile, false, "Item não encontrado.")
	end
	if player:GetAttribute("Lassoing") == true then
		return buildState(profile, false, "Termine a disputa antes de trocar.")
	end
	if item.kind == "bag" and item.capacity < #profile.cargo then
		return buildState(profile, false, "Guarde suas capturas antes de usar uma mochila menor.")
	end

	local message = item.name .. " em uso!"
	local bought = false
	if not profile.items[item.id] then
		if profile.rebirths < item.rebirths then
			return buildState(profile, false, string.format("%s exige %d renascimento%s.", item.name, item.rebirths, if item.rebirths == 1 then "" else "s"))
		end
		local missing = item.coinPrice - PlayerData.GetCoins(player)
		if missing > 0 then
			return buildState(profile, false, string.format("Faltam %d moedas para %s.", missing, item.name))
		end
		PlayerData.AddCoins(player, -item.coinPrice)
		profile.items[item.id] = true
		bought = true
		message = string.format("Equipado: %s! %s.", item.name, (string.gsub(ShopCatalog.DescribeStats(item), "\n", " ")))
	end
	profile.worn[item.kind] = item.id
	publish(player, profile)
	if bought then
		Missions.Track(player, "buy", 1)
	end
	return buildState(profile, true, message)
end

local function setup(player: Player)
	local profile = PlayerData.WaitFor(player, 60)
	if profile and player.Parent then
		publish(player, profile)
	end
end
Players.PlayerAdded:Connect(setup)
for _, player in ipairs(Players:GetPlayers()) do
	task.spawn(setup, player)
end
Tutorial.Start()
