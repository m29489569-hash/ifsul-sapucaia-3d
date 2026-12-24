--!strict
-- Capturas nas costas dos jogadores, etiqueta de quem pode ser roubado e a corda entre ladrão e vítima.
-- Tudo sai dos atributos públicos do Player: Cargo, Immune, MaxSpeed, SafeZone e RopeTo.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local CreatureCatalog = require(IFSulFolder:WaitForChild("CreatureCatalog"))
local Mutations = require(IFSulFolder:WaitForChild("Mutations"))
local RobberyRules = require(IFSulFolder:WaitForChild("RobberyRules"))
local ShopCatalog = require(IFSulFolder:WaitForChild("ShopCatalog"))
local CreatureModels = require(script.Parent:WaitForChild("CreatureModels"))
local UiKit = require(script.Parent:WaitForChild("UiKit"))
local Rope = require(script.Parent:WaitForChild("Rope"))

local CargoRenderer = {}

local HIDE_DISTANCE = 600
local BACK_HEIGHT = 2.7 -- altura de cada criatura carregada, em studs
local FULL_SIZE_COUNT = 3.6 -- acima disso elas encolhem, para a pilha não passar muito da cabeça

local function sizeFor(count: number): number
	return BACK_HEIGHT * math.min(1, FULL_SIZE_COUNT / math.max(1, count))
end

type Entry = {
	cargo: string,
	root: BasePart?,
	rigs: { CreatureModels.Rig },
	tag: BillboardGui?,
	label: TextLabel?,
	rope: Rope.Rope?,
}

local entries: { [Player]: Entry } = {}
local folder = Instance.new("Folder")
folder.Name = "IFSul_Cargo"

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	return if root and root:IsA("BasePart") then root else nil
end

export type Carried = { species: CreatureCatalog.Species, mutation: string?, name: string, value: number }

function CargoRenderer.CargoOf(player: Player): { Carried }
	local list: { Carried } = {}
	local value = player:GetAttribute("Cargo")
	if typeof(value) == "string" then
		for _, text in ipairs(string.split(value, ",")) do
			local id, mutation = Mutations.Decode(text)
			local species = CreatureCatalog.Get(id)
			if species then
				local m = Mutations.Get(mutation)
				table.insert(list, {
					species = species,
					mutation = mutation,
					name = Mutations.FullName(species.name, mutation),
					value = species.coins * (if m then m.value else 1),
				})
			end
		end
	end
	return list
end

-- A mais rara; entre iguais, a mais valiosa. É a mesma ordem usada pelo servidor na disputa.
function CargoRenderer.Best(player: Player): Carried?
	local best: Carried? = nil
	for _, item in ipairs(CargoRenderer.CargoOf(player)) do
		if best then
			local a, b = CreatureCatalog.RarityRank[item.species.rarity], CreatureCatalog.RarityRank[best.species.rarity]
			if a > b or (a == b and item.value > best.value) then
				best = item
			end
		else
			best = item
		end
	end
	return best
end

-- Mesmas condições que o servidor confere antes de aceitar o arremesso
function CargoRenderer.IsRobbable(player: Player): boolean
	return player:GetAttribute("Cargo") ~= nil
		and player:GetAttribute("SafeZone") == nil
		and player:GetAttribute("Immune") == nil
		and player:GetAttribute("Lassoing") ~= true
		and not RobberyRules.IsProtected(player:GetAttribute("Rebirths"))
end

local function clear(entry: Entry)
	for _, rig in ipairs(entry.rigs) do
		rig.model:Destroy()
	end
	table.clear(entry.rigs)
	if entry.tag then
		entry.tag:Destroy()
		entry.tag = nil
		entry.label = nil
	end
	entry.cargo = ""
	entry.root = nil
end

local function build(entry: Entry, player: Player, root: BasePart, cargo: string)
	clear(entry)
	entry.cargo = cargo
	entry.root = root
	local items = CargoRenderer.CargoOf(player)
	local height = sizeFor(#items)
	for _, item in ipairs(items) do
		local rig = CreatureModels.Build(item.species.id, item.mutation)
		CreatureModels.Scale(rig, height / rig.height)
		rig.model.Parent = folder
		table.insert(entry.rigs, rig)
	end
	if player == Players.LocalPlayer then
		return
	end
	local gui = Instance.new("BillboardGui")
	gui.Name = "CargoTag"
	gui.Size = UDim2.fromOffset(220, 40)
	gui.StudsOffsetWorldSpace = Vector3.new(0, 5 + #entry.rigs * height * 0.8, 0)
	gui.LightInfluence = 0
	gui.AlwaysOnTop = true
	gui.Adornee = root
	gui.Parent = folder
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = UiKit.Font
	label.TextSize = 14
	label.TextStrokeTransparency = 0.3
	label.Parent = gui
	entry.tag = gui
	entry.label = label
end

local function updateTag(entry: Entry, player: Player)
	local label, tag = entry.label, entry.tag
	local best = CargoRenderer.Best(player)
	if not label or not tag or not best then
		return
	end
	local extra = #entry.rigs - 1
	local name = best.name .. (if extra > 0 then string.format(" +%d", extra) else "")
	if RobberyRules.IsProtected(player:GetAttribute("Rebirths")) then
		label.Text = name .. "\n(iniciante protegido)"
	elseif player:GetAttribute("SafeZone") ~= nil or player:GetAttribute("Immune") ~= nil then
		label.Text = name .. "\n(protegido)"
	else
		label.Text = name
	end
	label.TextColor3 = CreatureCatalog.RarityColors[best.species.rarity]
	-- Quanto mais rara a captura, de mais longe ela é vista
	tag.MaxDistance = RobberyRules.VISIBLE_RADIUS[CreatureCatalog.RarityRank[best.species.rarity]]
	-- Quem roubou de você fica marcado de qualquer distância, para dar o troco
	if player:GetAttribute("WantedBy") == Players.LocalPlayer.UserId and player:GetAttribute("SafeZone") == nil then
		label.Text = "LADRÃO!\n" .. name
		label.TextColor3 = UiKit.Colors.Bad
		tag.MaxDistance = math.huge
	end
end

local function updateRope(entry: Entry, player: Player)
	local targetId = player:GetAttribute("RopeTo")
	local target = if typeof(targetId) == "number" then Players:GetPlayerByUserId(targetId) else nil
	local targetRoot = if target then rootOf(target) else nil
	if not targetRoot then
		if entry.rope then
			entry.rope:Destroy()
			entry.rope = nil
		end
		return
	end
	local rope = entry.rope
	if not rope then
		rope = Rope.New(player, ShopCatalog.GetOrDefault(player:GetAttribute("Lasso")).ropeColor, folder)
		entry.rope = rope
	end
	rope:Update(targetRoot.CFrame * Vector3.new(0, 0.6, 0.8), 1)
end

local function update()
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	local now = os.clock()
	for _, player in ipairs(Players:GetPlayers()) do
		local entry = entries[player]
		if not entry then
			entry = { cargo = "", root = nil, rigs = {}, tag = nil, label = nil, rope = nil }
			entries[player] = entry
		end
		local root = rootOf(player)
		local cargo = player:GetAttribute("Cargo")
		if root and typeof(cargo) == "string" and (root.Position - camera.CFrame.Position).Magnitude < 4500 then
			-- Personagem novo ou carga nova: refaz os modelos
			if entry.cargo ~= cargo or entry.root ~= root then
				build(entry, player, root, cargo)
			end
			local near = (root.Position - camera.CFrame.Position).Magnitude < HIDE_DISTANCE
			for i, rig in ipairs(entry.rigs) do
				rig.model.Parent = if near then folder else nil
				if near then
					local lift = -0.3 + (i - 1) * sizeFor(#entry.rigs) * 0.78
					CreatureModels.Pose(
						rig,
						root.CFrame * CFrame.new(0, lift, 1.5) * CFrame.Angles(math.rad(-8), 0, 0),
						now + i * 1.3,
						0.25
					)
				end
			end
			updateTag(entry, player)
		elseif entry.root then
			clear(entry)
		end
		updateRope(entry, player)
	end
end

function CargoRenderer.Start()
	folder.Parent = Workspace
	Players.PlayerRemoving:Connect(function(player: Player)
		local entry = entries[player]
		if entry then
			clear(entry)
			if entry.rope then
				entry.rope:Destroy()
			end
			entries[player] = nil
		end
	end)
	RunService:BindToRenderStep("LacoCargo", Enum.RenderPriority.Camera.Value + 2, update)
end

return CargoRenderer
