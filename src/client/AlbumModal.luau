--!strict
-- Álbum de criaturas: descobertas em cores, as demais em silhueta.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local Config = require(IFSulFolder:WaitForChild("Config"))
local CreatureCatalog = require(IFSulFolder:WaitForChild("CreatureCatalog"))
local SpeedCurve = require(IFSulFolder:WaitForChild("SpeedCurve"))
local CreatureModels = require(script.Parent:WaitForChild("CreatureModels"))

export type CatchRecord = { count: number, best: number }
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
	title.Text = "Álbum de Sapucaia"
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

	local grid = Instance.new("ScrollingFrame")
	grid.Size = UDim2.new(1, -24, 1, -76)
	grid.Position = UDim2.fromOffset(12, 66)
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
	local function rebuild()
		dirty = false
		for _, child in ipairs(grid:GetChildren()) do
			if child:IsA("Frame") then
				child:Destroy()
			end
		end
		local found = 0
		for order, sp in ipairs(CreatureCatalog.List) do
			local record = records[sp.id]
			local color = CreatureCatalog.RarityColors[sp.rarity]
			if record then
				found += 1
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
			elseif sp.habitat == "campus" then
				info.Text = "Procure nas ruas em volta do IFSul."
			elseif sp.habitat == "avenue" then
				info.Text = "Procure nas avenidas e rodovias."
			else
				info.Text = "Pode aparecer em qualquer rua."
			end
		end
		summary.Text = string.format(
			"%d de %d descobertas  •  treino de corrida +%d%%",
			found,
			#CreatureCatalog.List,
			math.round((SpeedCurve.TrainMultiplier(found) - 1) * 100)
		)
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
