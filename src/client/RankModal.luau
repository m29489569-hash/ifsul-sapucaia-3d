--!strict
-- Janela de rankings: quadros por aba, no mundo todo ou só neste servidor. Abre pelo menu ou tecla L.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local RankBoards = require(IFSulFolder:WaitForChild("RankBoards"))
local UiKit = require(script.Parent:WaitForChild("UiKit"))

local player = Players.LocalPlayer
local getRF = IFSulFolder:WaitForChild("Remotes"):WaitForChild("RankGet") :: RemoteFunction

type Row = { userId: number, name: string, value: number }

local MEDALS = { Color3.fromRGB(255, 196, 40), Color3.fromRGB(190, 204, 224), Color3.fromRGB(214, 134, 74) }

local RankModal = {}

function RankModal.Init(parent: ScreenGui): { Toggle: () -> () }
	local window = UiKit.Window(parent, "Rank", "Ranking", UiKit.Colors.Gold, UiKit.Icons.Trophy, Vector2.new(640, 580))
	local content = window.content

	local current = RankBoards.List[1]
	local scope = "global"
	local token = 0
	local refresh: () -> ()

	local tabs = Instance.new("Frame")
	tabs.Name = "Tabs"
	tabs.Position = UDim2.fromOffset(10, 9)
	tabs.Size = UDim2.new(1, -20, 0, 34)
	tabs.BackgroundTransparency = 1
	tabs.Parent = content
	local tabLayout = Instance.new("UIListLayout")
	tabLayout.FillDirection = Enum.FillDirection.Horizontal
	tabLayout.Padding = UDim.new(0, 6)
	tabLayout.SortOrder = Enum.SortOrder.LayoutOrder
	tabLayout.Parent = tabs
	local tabButtons: { [string]: TextButton } = {}
	for order, board in ipairs(RankBoards.List) do
		local b = UiKit.Button(tabs, board.name, UiKit.Colors.Slate, 15)
		b.Name = board.id
		b.LayoutOrder = order
		b.Size = UDim2.new(1 / #RankBoards.List, -5, 1, 0)
		tabButtons[board.id] = b
		b.Activated:Connect(function()
			current = board
			refresh()
		end)
	end

	local title = UiKit.Label(content, "", 15, UiKit.Colors.Soft)
	title.Position = UDim2.fromOffset(12, 48)
	title.Size = UDim2.new(1, -176, 0, 30)
	title.TextXAlignment = Enum.TextXAlignment.Left
	UiKit.Fit(title, 15, 10)
	local scopeButton = UiKit.Button(content, "", UiKit.Colors.Main, 14)
	scopeButton.Name = "Scope"
	scopeButton.AnchorPoint = Vector2.new(1, 0)
	scopeButton.Position = UDim2.new(1, -10, 0, 48)
	scopeButton.Size = UDim2.fromOffset(150, 30)
	scopeButton.Activated:Connect(function()
		scope = if scope == "global" then "server" else "global"
		refresh()
	end)

	local list = Instance.new("ScrollingFrame")
	list.Name = "List"
	list.Position = UDim2.fromOffset(8, 84)
	list.Size = UDim2.new(1, -16, 1, -138)
	list.BackgroundTransparency = 1
	list.BorderSizePixel = 0
	list.ScrollBarThickness = 6
	list.AutomaticCanvasSize = Enum.AutomaticSize.Y
	list.CanvasSize = UDim2.new()
	list.Parent = content
	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 6)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = list
	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, 4)
	padding.PaddingBottom = UDim.new(0, 6)
	padding.PaddingLeft = UDim.new(0, 4)
	padding.PaddingRight = UDim.new(0, 12)
	padding.Parent = list
	local empty = UiKit.Label(content, "", 17, UiKit.Colors.Soft)
	empty.Position = UDim2.new(0, 20, 0, 100)
	empty.Size = UDim2.new(1, -40, 0, 60)
	empty.TextWrapped = true

	-- Uma linha da lista; a mesma peça serve para o rodapé com a sua posição
	local function rowFrame(target: Instance, place: string, userId: number, name: string, value: string, color: Color3): Frame
		local row = Instance.new("Frame")
		row.Size = UDim2.new(1, 0, 0, 42)
		row.BackgroundColor3 = color
		row.Parent = target
		UiKit.Skin(row, 10, 2.5, 4)
		local placeLabel = UiKit.Label(row, place, 18)
		placeLabel.Size = UDim2.new(0, 48, 1, -4)
		placeLabel.Position = UDim2.fromOffset(4, 0)
		local face = UiKit.Image(
			row,
			if userId > 0 then string.format("rbxthumb://type=AvatarHeadShot&id=%d&w=48&h=48", userId) else "",
			UDim2.fromOffset(32, 32),
			UDim2.fromOffset(54, 3)
		)
		face.BackgroundTransparency = 0
		face.BackgroundColor3 = UiKit.Colors.Dark
		UiKit.Corner(face, 16)
		local nameLabel = UiKit.Label(row, name, 17)
		nameLabel.Position = UDim2.fromOffset(96, 0)
		nameLabel.Size = UDim2.new(1, -236, 1, -4)
		nameLabel.TextXAlignment = Enum.TextXAlignment.Left
		UiKit.Fit(nameLabel, 17, 11)
		local valueLabel = UiKit.Label(row, value, 17)
		valueLabel.AnchorPoint = Vector2.new(1, 0)
		valueLabel.Position = UDim2.new(1, -10, 0, 0)
		valueLabel.Size = UDim2.new(0, 126, 1, -4)
		valueLabel.TextXAlignment = Enum.TextXAlignment.Right
		UiKit.Fit(valueLabel, 17, 11)
		return row
	end
	local footer = Instance.new("Frame")
	footer.Name = "Mine"
	footer.AnchorPoint = Vector2.new(0, 1)
	footer.Position = UDim2.new(0, 12, 1, -6)
	footer.Size = UDim2.new(1, -32, 0, 42)
	footer.BackgroundTransparency = 1
	footer.Parent = content

	refresh = function()
		token += 1
		local mine = token
		for id, b in pairs(tabButtons) do
			b.BackgroundColor3 = if id == current.id then UiKit.Colors.Gold else UiKit.Colors.Slate
		end
		title.Text = current.title
		scopeButton.Text = if scope == "global" then "Ver só o servidor" else "Ver o mundo todo"
		empty.Text = "Carregando..."
		empty.Visible = true
		for _, holder in ipairs({ list, footer }) do
			for _, child in ipairs(holder:GetChildren()) do
				if child:IsA("Frame") then
					child:Destroy()
				end
			end
		end
		local ok, data = pcall(function()
			return getRF:InvokeServer(current.id)
		end)
		if mine ~= token then
			return -- outra aba foi aberta enquanto esta carregava
		end
		if not ok or typeof(data) ~= "table" then
			empty.Text = "Não foi possível carregar. Tente de novo."
			return
		end
		-- Sem ranking mundial (ainda carregando ou fora do ar), mostra o deste servidor
		local missing = scope == "global" and data.global == nil
		local rows: { Row } = (if scope == "global" and not missing then data.global else data.server) or {}
		scopeButton.Visible = not missing
		if missing then
			title.Text = "Ranking mundial indisponível agora: só este servidor"
		end
		local place = "-"
		local shown = 0
		for i, row in ipairs(rows) do
			if row.userId == player.UserId then
				place = if row.value > 0 then i .. "º" else "-"
			end
			if row.value > 0 then
				shown += 1
				local color = if row.userId == player.UserId then UiKit.Colors.Main elseif MEDALS[i] then UiKit.Shade(MEDALS[i], -0.3) else UiKit.Colors.Slate:Lerp(UiKit.Colors.Well, 0.35)
				rowFrame(list, i .. "º", row.userId, row.name, RankBoards.Format(row.value), color).LayoutOrder = i
			end
		end
		empty.Visible = shown == 0
		empty.Text = "Ninguém pontuou ainda. Que tal estrear o quadro?"
		rowFrame(footer, place, player.UserId, "Você", RankBoards.Format(data.mine or 0) .. " " .. current.unit, UiKit.Colors.Main)
	end

	local function setVisible(visible: boolean)
		window.backdrop.Visible = visible
		if visible then
			task.spawn(refresh)
		end
	end
	window.close.Activated:Connect(function()
		setVisible(false)
	end)
	window.backdrop.Activated:Connect(function()
		setVisible(false)
	end)
	return {
		Toggle = function()
			setVisible(not window.backdrop.Visible)
		end,
	}
end

return RankModal
