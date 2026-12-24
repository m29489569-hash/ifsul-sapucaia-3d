--!strict
-- Capturas nas costas: valem moedas só depois de guardadas em uma zona segura e, até lá, podem ser roubadas.
-- Atributos públicos no Player: Cargo ("especie,especie:mutacao"), CargoValue.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local CreatureCatalog = require(IFSulFolder:WaitForChild("CreatureCatalog"))
local Mutations = require(IFSulFolder:WaitForChild("Mutations"))
local RobberyRules = require(IFSulFolder:WaitForChild("RobberyRules"))
local ShopCatalog = require(IFSulFolder:WaitForChild("ShopCatalog"))
local PlayerData = require(script.Parent:WaitForChild("PlayerData"))
local ProfileStore = require(script.Parent:WaitForChild("ProfileStore"))
local Remotes = require(script.Parent:WaitForChild("RemoteRegistry"))

export type Item = ProfileStore.CargoItem

local Cargo = {}

local noticeRE = Remotes.Event("WorldNotice")

-- Item em disputa: fora do perfil até o roubo ser decidido, para nunca existir em dois lugares
local contested: { [Player]: Item } = {}

function Cargo.Notify(player: Player, kind: string, data: any)
	noticeRE:FireClient(player, kind, data)
end

function Cargo.List(player: Player): { Item }
	local profile = PlayerData.Get(player)
	return if profile then profile.cargo else {}
end

function Cargo.Publish(player: Player)
	local ids: { string } = {}
	local value = 0
	for _, item in ipairs(Cargo.List(player)) do
		table.insert(ids, Mutations.Encode(item.species, item.mutation))
		value += item.coins
	end
	local held = contested[player]
	if held then
		table.insert(ids, 1, Mutations.Encode(held.species, held.mutation))
		value += held.coins
	end
	player:SetAttribute("Cargo", if #ids > 0 then table.concat(ids, ",") else nil)
	player:SetAttribute("CargoValue", if #ids > 0 then value else nil)
end

function Cargo.IsFull(player: Player): boolean
	return #Cargo.List(player) + (if contested[player] then 1 else 0) >= ShopCatalog.CapacityOf(player)
end

function Cargo.Add(player: Player, item: Item): boolean
	local profile = PlayerData.Get(player)
	if not profile or Cargo.IsFull(player) then
		return false
	end
	table.insert(profile.cargo, item)
	Cargo.Publish(player)
	return true
end

local function rank(item: Item): number
	local species = CreatureCatalog.Get(item.species)
	return (if species then CreatureCatalog.RarityRank[species.rarity] else 1) * 1e6 + item.coins
end

-- Separa o item mais valioso para a disputa
function Cargo.Contest(player: Player): Item?
	local list = Cargo.List(player)
	if #list == 0 or contested[player] then
		return nil
	end
	local best = 1
	for i = 2, #list do
		if rank(list[i]) > rank(list[best]) then
			best = i
		end
	end
	local item = table.remove(list, best) :: Item
	contested[player] = item
	return item
end

-- Encerra a disputa: devolve o item ao dono ou o libera para quem roubou
function Cargo.Settle(player: Player, giveBack: boolean): Item?
	local item = contested[player]
	contested[player] = nil
	if item and giveBack then
		table.insert(Cargo.List(player), item)
	end
	Cargo.Publish(player)
	return item
end

function Cargo.TakeAll(player: Player): { Item }
	local list = Cargo.List(player)
	local items = table.clone(list)
	table.clear(list)
	Cargo.Publish(player)
	return items
end

-- Devolve quantas capturas foram guardadas
function Cargo.Bank(player: Player, place: string): number
	local items = Cargo.TakeAll(player)
	if #items == 0 then
		return 0
	end
	local sum = 0
	for _, item in ipairs(items) do
		sum += item.coins
	end
	local bonus = RobberyRules.BankBonus(#items)
	local coins = math.round(sum * bonus)
	PlayerData.AddCoins(player, coins)
	Cargo.Notify(player, "banked", { count = #items, coins = coins, bonus = bonus, place = place })
	return #items
end

return Cargo
