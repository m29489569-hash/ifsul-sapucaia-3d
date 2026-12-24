--!strict
-- Rankings: grava os números de cada jogador em OrderedDataStores e lê os 50 melhores de cada quadro.
-- As chaves são tostring(UserId), o formato que a lista de jogadores do Roblox também aceita.
-- Sem acesso aos DataStores (Studio), só o ranking deste servidor aparece.

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserService = game:GetService("UserService")
local Workspace = game:GetService("Workspace")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local RankBoards = require(IFSulFolder:WaitForChild("RankBoards"))
local PlayerData = require(script.Parent:WaitForChild("PlayerData"))
local Remotes = require(script.Parent:WaitForChild("RemoteRegistry"))

local WRITE_SECONDS = 90
local READ_SECONDS = 75
local TOP = 50

export type Row = { userId: number, name: string, value: number }

local getRF = Remotes.Function("RankGet")

local global: { [string]: { Row } } = {} -- só existe depois da primeira leitura com sucesso
local latest: { [Player]: { [string]: number } } = {}
local written: { [Player]: { [string]: number } } = {}
local names: { [number]: string } = {}
local warned = false

local function valuesOf(profile: PlayerData.Profile): { [string]: number }
	local week = RankBoards.Week(os.time())
	return {
		week = if profile.week.id == week then profile.week.coins else 0,
		speed = math.floor(profile.topKmh + 1e-6),
		catches = PlayerData.CountCatches(profile),
		rebirths = profile.rebirths,
	}
end

local function storeOf(boardId: string): OrderedDataStore?
	local name = if boardId == "week" then "Rank_week_" .. RankBoards.Week(os.time()) else "Rank_" .. boardId
	local ok, store = pcall(function()
		return DataStoreService:GetOrderedDataStore(name)
	end)
	return if ok then store else nil
end

local function report(err: any)
	if not warned then
		warned = true
		warn("[Ranking] Ranking global indisponível:", err)
	end
end

-- ===================== Gravação =====================

local function write(player: Player, values: { [string]: number })
	if player.UserId <= 0 or player:GetAttribute("DataStatus") ~= "saved" then
		return -- sessão sem salvamento não entra no ranking
	end
	local done = written[player] or {}
	written[player] = done
	for _, board in ipairs(RankBoards.List) do
		local value = values[board.id]
		-- O nome do quadro da semana muda junto com ela: zero nunca precisa ser gravado
		if value > 0 and done[board.id] ~= value then
			local store = storeOf(board.id)
			local ok, err = pcall(function()
				assert(store):SetAsync(tostring(player.UserId), value)
			end)
			if ok then
				done[board.id] = value
			else
				report(err)
			end
		end
	end
end

-- ===================== Leitura =====================

local function loadNames(rows: { Row })
	local missing: { number } = {}
	for _, row in ipairs(rows) do
		if not names[row.userId] then
			table.insert(missing, row.userId)
		end
	end
	if #missing > 0 then
		local ok, infos = pcall(function()
			return UserService:GetUserInfosByUserIdsAsync(missing)
		end)
		if ok then
			for _, info in ipairs(infos) do
				names[info.Id] = info.DisplayName
			end
		end
	end
	for _, row in ipairs(rows) do
		row.name = names[row.userId] or "Jogador"
	end
end

local function read(boardId: string)
	local store = storeOf(boardId)
	local ok, result = pcall(function()
		return assert(store):GetSortedAsync(false, TOP):GetCurrentPage()
	end)
	if not ok then
		report(result)
		return
	end
	local rows: { Row } = {}
	for _, entry in ipairs(result) do
		local userId = tonumber(entry.key)
		if userId then
			table.insert(rows, { userId = userId, name = "", value = entry.value })
		end
	end
	loadNames(rows)
	global[boardId] = rows
end

local function serverRows(boardId: string): { Row }
	local rows: { Row } = {}
	for player, values in pairs(latest) do
		table.insert(rows, { userId = player.UserId, name = player.DisplayName, value = values[boardId] })
	end
	table.sort(rows, function(a, b)
		return if a.value == b.value then a.userId < b.userId else a.value > b.value
	end)
	return rows
end

getRF.OnServerInvoke = function(player: Player, boardId: unknown)
	for _, board in ipairs(RankBoards.List) do
		if board.id == boardId then
			local mine = latest[player]
			return {
				global = global[board.id],
				server = serverRows(board.id),
				mine = if mine then mine[board.id] else 0,
			}
		end
	end
	return nil
end

-- ===================== Painel no câmpus =====================

local function buildBoard(): (TextLabel, { { place: TextLabel, name: TextLabel, value: TextLabel } })
	local old = Workspace:FindFirstChild("IFSul_RankBoard")
	if old then
		old:Destroy()
	end
	local model = Instance.new("Model")
	model.Name = "IFSul_RankBoard"
	local ground = Vector3.new(-172, 0.1, 68)
	local facing = CFrame.lookAt(ground, Vector3.new(-196, 0.1, 43))
	local function part(size: Vector3, offset: CFrame, color: Color3, material: Enum.Material): Part
		local p = Instance.new("Part")
		p.Size = size
		p.CFrame = facing * offset
		p.Color = color
		p.Material = material
		p.Anchored = true
		p.TopSurface = Enum.SurfaceType.Smooth
		p.BottomSurface = Enum.SurfaceType.Smooth
		p.Parent = model
		return p
	end
	local steel = Color3.fromRGB(70, 78, 92)
	part(Vector3.new(0.8, 14, 0.8), CFrame.new(-7, 7, 0.2), steel, Enum.Material.Metal)
	part(Vector3.new(0.8, 14, 0.8), CFrame.new(7, 7, 0.2), steel, Enum.Material.Metal)
	part(Vector3.new(16.6, 11.6, 0.5), CFrame.new(0, 8.6, 0), Color3.fromRGB(16, 18, 38), Enum.Material.SmoothPlastic)
	local screen = part(Vector3.new(16, 11, 0.2), CFrame.new(0, 8.6, -0.3), Color3.fromRGB(33, 52, 119), Enum.Material.SmoothPlastic)
	screen.CanCollide = false

	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 40
	gui.LightInfluence = 0.2
	gui.MaxDistance = 220
	gui.Parent = screen
	local function label(size: UDim2, position: UDim2, textSize: number, align: Enum.TextXAlignment, color: Color3): TextLabel
		local l = Instance.new("TextLabel")
		l.Size = size
		l.Position = position
		l.BackgroundTransparency = 1
		l.Font = Enum.Font.FredokaOne
		l.TextSize = textSize
		l.TextColor3 = color
		l.TextXAlignment = align
		l.TextTruncate = Enum.TextTruncate.AtEnd
		l.Text = ""
		l.Parent = gui
		return l
	end
	local white = Color3.new(1, 1, 1)
	local title = label(UDim2.new(1, -30, 0, 60), UDim2.fromOffset(15, 6), 38, Enum.TextXAlignment.Center, Color3.fromRGB(255, 184, 28))
	title.TextScaled = true
	local limit = Instance.new("UITextSizeConstraint")
	limit.MaxTextSize = 38
	limit.Parent = title
	local rows = {}
	local medal = { Color3.fromRGB(255, 206, 50), Color3.fromRGB(206, 216, 230), Color3.fromRGB(222, 146, 84) }
	for i = 1, 8 do
		local y = 72 + (i - 1) * 45
		local color = medal[i] or white
		table.insert(rows, {
			place = label(UDim2.fromOffset(60, 44), UDim2.fromOffset(14, y), 34, Enum.TextXAlignment.Left, color),
			name = label(UDim2.fromOffset(350, 44), UDim2.fromOffset(80, y), 32, Enum.TextXAlignment.Left, color),
			value = label(UDim2.fromOffset(186, 44), UDim2.fromOffset(440, y), 32, Enum.TextXAlignment.Right, color),
		})
	end
	model.Parent = Workspace
	return title, rows
end

local boardTitle, boardRows = buildBoard()
local shownBoard = 0
local function refreshBoard()
	shownBoard = shownBoard % #RankBoards.List + 1
	local board = RankBoards.List[shownBoard]
	local list = global[board.id]
	local isGlobal = list ~= nil and #list > 0
	local rows = if isGlobal and list then list else serverRows(board.id)
	boardTitle.Text = board.title .. (if isGlobal then "" else " (servidor)")
	for i, line in ipairs(boardRows) do
		local row = rows[i]
		local visible = row ~= nil and row.value > 0
		line.place.Text = if visible then i .. "º" else ""
		line.name.Text = if visible then row.name else ""
		line.value.Text = if visible then RankBoards.Format(row.value) else ""
	end
end

-- ===================== Ciclos =====================

Players.PlayerRemoving:Connect(function(player: Player)
	local values = latest[player]
	latest[player] = nil
	if values then
		write(player, values)
	end
	written[player] = nil
end)

task.spawn(function()
	while true do
		for _, player in ipairs(Players:GetPlayers()) do
			local profile = PlayerData.Get(player)
			if profile then
				latest[player] = valuesOf(profile)
			end
		end
		task.wait(4)
	end
end)
task.spawn(function()
	while true do
		task.wait(12)
		refreshBoard()
	end
end)
task.spawn(function()
	while true do
		task.wait(WRITE_SECONDS)
		for player, values in pairs(table.clone(latest)) do
			if player.Parent then
				write(player, values)
				task.wait(0.5)
			end
		end
	end
end)
task.wait(6)
while true do
	for _, board in ipairs(RankBoards.List) do
		read(board.id)
		task.wait(1)
	end
	if warned and next(global) == nil then
		break -- sem DataStore neste servidor: não adianta insistir
	end
	task.wait(READ_SECONDS)
end
