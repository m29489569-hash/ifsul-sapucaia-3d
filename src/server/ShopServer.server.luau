--!strict
-- Loja de Laços: compra por moedas e troca do laço em uso, sempre validadas no servidor.
-- O que foi comprado e o laço em uso ficam no perfil salvo (PlayerData).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local ShopCatalog = require(IFSulFolder:WaitForChild("ShopCatalog"))
local PlayerData = require(script.Parent:WaitForChild("PlayerData"))
local Remotes = require(script.Parent:WaitForChild("RemoteRegistry"))

local getStateRF = Remotes.Function("ShopGetState")
local buyRF = Remotes.Function("ShopBuyOrEquip")

local function buildState(profile: PlayerData.Profile, ok: boolean, message: string?)
	local owned: { string } = {}
	for id, has in pairs(profile.lassos) do
		if has then
			table.insert(owned, id)
		end
	end
	return { ok = ok, message = message, owned = owned, equipped = profile.equipped }
end

getStateRF.OnServerInvoke = function(player: Player)
	local profile = PlayerData.WaitFor(player, 45)
	return if profile then buildState(profile, true) else { ok = false }
end

buyRF.OnServerInvoke = function(player: Player, itemId: unknown)
	local profile = PlayerData.Get(player)
	if not profile then
		return { ok = false, message = "Seu progresso ainda está carregando." }
	end
	local item = if typeof(itemId) == "string" then ShopCatalog.GetById(itemId) else nil
	if not item then
		return buildState(profile, false, "Laço não encontrado.")
	end
	if player:GetAttribute("Lassoing") == true then
		return buildState(profile, false, "Termine a disputa antes de trocar de laço.")
	end

	local message = item.name .. " em uso!"
	if not profile.lassos[item.id] then
		local missing = item.coinPrice - PlayerData.GetCoins(player)
		if missing > 0 then
			return buildState(profile, false, string.format("Faltam %d moedas para %s.", missing, item.name))
		end
		PlayerData.AddCoins(player, -item.coinPrice)
		profile.lassos[item.id] = true
		message = item.name .. " comprado e em uso!"
	end
	profile.equipped = item.id
	player:SetAttribute("Lasso", item.id)
	return buildState(profile, true, message)
end

-- Publica o laço em uso para os outros sistemas (cor da corda e alcance)
local function publishLasso(player: Player)
	local profile = PlayerData.WaitFor(player, 60)
	if profile and player.Parent then
		player:SetAttribute("Lasso", profile.equipped)
	end
end

Players.PlayerAdded:Connect(publishLasso)
for _, player in ipairs(Players:GetPlayers()) do
	task.spawn(publishLasso, player)
end
