--!strict
-- Álbum de criaturas por região: descobertas em cores, as demais em silhueta.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local Config = require(IFSulFolder:WaitForChild("Config"))
local CreatureCatalog = require(IFSulFolder:WaitForChild("CreatureCatalog"))
local Mutations = require(IFSulFolder:WaitForChild("Mutations"))
local SpeedCurve = require(IFSulFolder:WaitForChild("SpeedCurve"))
local CreatureModels = require(script.Parent:WaitForChild("CreatureModels"))

export type CatchRecord = { count: number, best: number, mutations: { [string]: boolean }? }
export type Controller = {
	Toggle: () -> (),
	SetVisible: (boolean) -> (),
	IsVisible: () -> boolean,
	Update: (id: string, record: CatchRecord) -> (),
	SetAll: ({ [string]: CatchRecord }) -> (),
}

local AlbumModal = {}

local function corner(parent: Instance, radius: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
end

local function text(parent: Instance, size: UDim2, position: UDim2, textSize: number, font: Enum.Font, color: Color3): TextLabel
	local label = Instance.new("TextLabel")
	label.Size = size
	label.Position = position
	label.BackgroundTransparency = 1
	label.Font = font
	label.TextSize = textSize
	label.TextColor3 = color
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextWrapped = true
	label.Text = ""
	label.Parent = parent
	return label
end

function AlbumModal.Init(parent: ScreenGui): Controller
	local records: { [string]: CatchRecord } = {}

	local backdrop = Instance.new("TextButton")
	backdrop.Name = "AlbumBackdrop"
	backdrop.Size = UDim2.fromScale(1, 1)
	backdrop.BackgroundColor3 = Color3.new(0, 0, 0)
	backdrop.BackgroundTransparency = 0.5
	backdrop.Text = ""
	backdrop.AutoButtonColor = false
	backdrop.Visible = false
	backdrop.ZIndex = 20
	backdrop.Parent = parent

	local modal = Instance.new("TextButton") -- botão para que cliques no painel não fechem o álbum
	modal.Name = "Album"
	modal.Text = ""
	modal.AutoButtonColor = false
	modal.AnchorPoint = Vector2.new(0.5, 0.5)
	modal.Position = UDim2.fromScale(0.5, 0.5)
	modal.Size = UDim2.fromScale(0.92, 0.86)
	modal.BackgroundColor3 = Config.Colors.PanelBg
	modal.BackgroundTransparency = 0.04
	modal.Parent = backdrop
	corner(modal, 14)
	local limit = Instance.new("UISizeConstraint")
	limit.MaxSize = Vector2.new(900, 600)
	limit.Parent = modal
	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(224, 180, 64)
	stroke.Thickness = 1.8
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = modal

	local title = text(modal, UDim2.new(1, -80, 0, 26), UDim2.fromOffset(16, 10), 19, Enum.Font.GothamBlack, Config.Colors.TextPrimary)
	title.Text = "Álbum"
	local summary = text(modal, UDim2.new(1, -80, 0, 18), UDim2.fromOffset(16, 36), 13, Enum.Font.GothamSemibold, Config.Colors.TextMuted)

	local close = Instance.new("TextButton")
	close.Size = UDim2.fromOffset(36, 36)
	close.AnchorPoint = Vector2.new(1, 0)
	close.Position = UDim2.new(1, -12, 0, 12)
	close.BackgroundColor3 = Color3.fromRGB(38, 48, 58)
	close.Font = Enum.Font.GothamBold
	close.TextSize = 16
	close.TextColor3 = Config.Colors.TextPrimary
	close.Text = "X"
	close.Parent = modal
	corner(close, 8)

	-- Uma aba por região: só ela é montada, para não desenhar 60 modelos de uma vez
	local tab = "all"
	local tabs = Instance.new("Frame")
	tabs.Name = "Tabs"
	tabs.Position = UDim2.fromOffset(16, 58)
	tabs.Size = UDim2.new(1, -32, 0, 30)
	tabs.BackgroundTransparency = 1
	tabs.Parent = modal
	local tabLayout = Instance.new("UIListLayout")
	tabLayout.FillDirection = Enum.FillDirection.Horizontal
	tabLayout.Padding = UDim.new(0, 6)
	tabLayout.SortOrder = Enum.SortOrder.LayoutOrder
	tabLayout.Parent = tabs
	local tabButtons: { [string]: TextButton } = {}
	local rebuild: () -> ()
	for order, info in ipairs({
		{ id = "all", name = "Todo lugar" },
		{ id = "sapucaia", name = "Sapucaia" },
		{ id = "sao_leopoldo", name = "São Leopoldo" },
		{ id = "portao", name = "Portão" },
	}) do
		local b = Instance.new("TextButton")
		b.Name = info.id
		b.LayoutOrder = order
		b.Size = UDim2.new(0.25, -5, 1, 0)
		b.Font = Enum.Font.GothamBold
		b.TextSize = 13
		b.TextTruncate = Enum.TextTruncate.AtEnd
		b.TextColor3 = Config.Colors.TextPrimary
		b:SetAttribute("Label", info.name)
		b.Parent = tabs
		corner(b, 8)
		tabButtons[info.id] = b
		b.Activated:Connect(function()
			tab = info.id
			rebuild()
		end)
	end

	local grid = Instance.new("ScrollingFrame")
	grid.Size = UDim2.new(1, -24, 1, -104)
	grid.Position = UDim2.fromOffset(12, 94)
	grid.BackgroundTransparency = 1
	grid.BorderSizePixel = 0
	grid.ScrollBarThickness = 6
	grid.AutomaticCanvasSize = Enum.AutomaticSize.Y
	grid.CanvasSize = UDim2.new()
	grid.Parent = modal
	local layout = Instance.new("UIGridLayout")
	layout.CellSize = UDim2.fromOffset(162, 236)
	layout.CellPadding = UDim2.fromOffset(10, 10)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.Parent = grid
	local gridPadding = Instance.new("UIPadding")
	gridPadding.PaddingTop = UDim.new(0, 3)
	gridPadding.PaddingBottom = UDim.new(0, 8)
	gridPadding.Parent = grid

	local dirty = true
	rebuild = function()
		dirty = false
		grid.CanvasPosition = Vector2.zero
		for _, child in ipairs(grid:GetChildren()) do
			if child:IsA("Frame") then
				child:Destroy()
			end
		end
		local found = 0
		local counts: { [string]: { number } } = {}
		for order, sp in ipairs(CreatureCatalog.List) do
			local record = records[sp.id]
			local color = CreatureCatalog.RarityColors[sp.rarity]
			local count = counts[sp.city] or { 0, 0 }
			counts[sp.city] = count
			count[2] += 1
			if record then
				found += 1
				count[1] += 1
			end
			if sp.city ~= tab then
				continue
			end
			local card = Instance.new("Frame")
			card.LayoutOrder = order
			card.BackgroundColor3 = Color3.fromRGB(24, 32, 42)
			card.Parent = grid
			corner(card, 10)
			local cardStroke = Instance.new("UIStroke")
			cardStroke.Color = color
			cardStroke.Thickness = 1.3
			cardStroke.Transparency = if record then 0.1 else 0.7
			cardStroke.Parent = card

			local viewport = Instance.new("ViewportFrame")
			viewport.Size = UDim2.new(1, -12, 0, 106)
			viewport.Position = UDim2.fromOffset(6, 6)
			viewport.BackgroundColor3 = if record then color:Lerp(Color3.fromRGB(20, 28, 36), 0.72) else Color3.fromRGB(40, 50, 60)
			viewport.Parent = card
			corner(viewport, 8)
			CreatureModels.Portrait(viewport, sp.id, record == nil)

			local name = text(card, UDim2.new(1, -16, 0, 34), UDim2.fromOffset(8, 116), 14, Enum.Font.GothamBold, Config.Colors.TextPrimary)
			name.TextYAlignment = Enum.TextYAlignment.Top
			name.Text = if record then sp.name else "???"
			local rarity = text(card, UDim2.new(1, -16, 0, 14), UDim2.fromOffset(8, 150), 12, Enum.Font.GothamBold, color)
			rarity.Text = sp.rarity
			local info = text(card, UDim2.new(1, -16, 0, 64), UDim2.fromOffset(8, 167), 12, Enum.Font.Gotham, Config.Colors.TextMuted)
			info.TextYAlignment = Enum.TextYAlignment.Top
			if record then
				info.Text = string.format("%dx  •  maior %s\n%s", record.count, CreatureCatalog.FormatMass(record.best), sp.lore)
				-- Um ponto colorido por mutação já capturada
				local mutations = record.mutations
				if mutations then
					local x = -10
					for _, m in ipairs(Mutations.List) do
						if mutations[m.id] then
							local dot = Instance.new("Frame")
							dot.AnchorPoint = Vector2.new(1, 0)
							dot.Position = UDim2.new(1, x, 0, 10)
							dot.Size = UDim2.fromOffset(12, 12)
							dot.BackgroundColor3 = m.color
							dot.Parent = card
							corner(dot, 6)
							x -= 16
						end
					end
				end
			elseif sp.habitat == "campus" then
				info.Text = "Procure nas ruas em volta do IFSul."
			elseif sp.habitat == "avenue" then
				info.Text = "Procure nas avenidas e rodovias."
			else
				info.Text = if sp.city == "all" then "Pode aparecer em qualquer rua." else "Procure em qualquer rua desta cidade."
			end
		end
		summary.Text = string.format(
			"%d de %d descobertas  •  treino de corrida +%d%%",
			found,
			#CreatureCatalog.List,
			math.round((SpeedCurve.TrainMultiplier(found, 0) - 1) * 100)
		)
		for id, b in pairs(tabButtons) do
			b.BackgroundColor3 = if id == tab then Color3.fromRGB(150, 88, 200) else Color3.fromRGB(38, 48, 58)
			local count = counts[id]
			b.Text = string.format("%s %d/%d", b:GetAttribute("Label"), count[1], count[2])
		end
	end

	local function setVisible(visible: boolean)
		if visible and dirty then
			rebuild()
		end
		backdrop.Visible = visible
	end
	close.Activated:Connect(function()
		setVisible(false)
	end)
	backdrop.Activated:Connect(function()
		setVisible(false)
	end)

	return {
		Toggle = function()
			setVisible(not backdrop.Visible)
		end,
		SetVisible = setVisible,
		IsVisible = function()
			return backdrop.Visible
		end,
		Update = function(id: string, record: CatchRecord)
			records[id] = record
			dirty = true
			if backdrop.Visible then
				rebuild()
			end
		end,
		SetAll = function(all: { [string]: CatchRecord })
			records = table.clone(all)
			dirty = true
		end,
	}
end

return AlbumModal
