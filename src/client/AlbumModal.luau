--!strict
-- Álbum de criaturas por região: descobertas em cores, as demais em silhueta.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local CreatureCatalog = require(IFSulFolder:WaitForChild("CreatureCatalog"))
local Mutations = require(IFSulFolder:WaitForChild("Mutations"))
local SpeedCurve = require(IFSulFolder:WaitForChild("SpeedCurve"))
local CreatureModels = require(script.Parent:WaitForChild("CreatureModels"))
local UiKit = require(script.Parent:WaitForChild("UiKit"))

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

	local window = UiKit.Window(parent, "Album", "Álbum", UiKit.Colors.Special, UiKit.Icons.Album, Vector2.new(940, 620))
	local backdrop, modal, close = window.backdrop, window.content, window.close
	local summary = text(modal, UDim2.new(1, -20, 0, 20), UDim2.fromOffset(12, 46), 15, UiKit.Font, UiKit.Colors.Soft)

	-- Uma aba por região: só ela é montada, para não desenhar 60 modelos de uma vez
	local tab = "all"
	local tabs = Instance.new("Frame")
	tabs.Name = "Tabs"
	tabs.Position = UDim2.fromOffset(10, 9)
	tabs.Size = UDim2.new(1, -20, 0, 34)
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
		local b = UiKit.Button(tabs, info.name, UiKit.Colors.Slate, 15)
		b.Name = info.id
		b.LayoutOrder = order
		b.Size = UDim2.new(0.25, -5, 1, 0)
		b.TextTruncate = Enum.TextTruncate.AtEnd
		b:SetAttribute("Label", info.name)
		tabButtons[info.id] = b
		b.Activated:Connect(function()
			tab = info.id
			rebuild()
		end)
	end

	local grid = Instance.new("ScrollingFrame")
	grid.Size = UDim2.new(1, -16, 1, -76)
	grid.Position = UDim2.fromOffset(8, 70)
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
	UiKit.FillGrid(grid, layout, 156, 236)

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
			card.BackgroundColor3 = if record then UiKit.Shade(color, -0.42) else UiKit.Colors.Slate:Lerp(UiKit.Colors.Well, 0.5)
			card.Parent = grid
			UiKit.Skin(card, 12, 3, 5)

			local viewport = Instance.new("ViewportFrame")
			viewport.Size = UDim2.new(1, -12, 0, 106)
			viewport.Position = UDim2.fromOffset(6, 6)
			viewport.BackgroundColor3 = if record then color:Lerp(UiKit.Colors.Dark, 0.45) else UiKit.Colors.Dark
			viewport.Parent = card
			corner(viewport, 8)
			CreatureModels.Portrait(viewport, sp.id, record == nil)

			local name = text(card, UDim2.new(1, -16, 0, 34), UDim2.fromOffset(8, 116), 16, UiKit.Font, UiKit.Colors.Text)
			UiKit.TextOutline(name, 1.6)
			name.TextYAlignment = Enum.TextYAlignment.Top
			name.Text = if record then sp.name else "???"
			local rarity = text(card, UDim2.new(1, -16, 0, 14), UDim2.fromOffset(8, 150), 14, UiKit.Font, color)
			UiKit.TextOutline(rarity, 1.4)
			rarity.Text = sp.rarity
			local info = text(card, UDim2.new(1, -16, 0, 64), UDim2.fromOffset(8, 167), 12, UiKit.Font, UiKit.Colors.Soft)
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
							UiKit.Outline(dot, 1.5)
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
			b.BackgroundColor3 = if id == tab then UiKit.Colors.Special else UiKit.Colors.Slate
			local count = counts[id]
			b.Text = string.format("%s %d/%d", b:GetAttribute("Label"), count[1], count[2])
		end
	end

	local function setVisible(visible: boolean)
		backdrop.Visible = visible
		if visible and dirty then
			rebuild()
		end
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
