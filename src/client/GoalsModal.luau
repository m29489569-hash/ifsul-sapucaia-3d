--!strict
-- Janela de metas: missões do dia (esquerda) e renascimento (direita). Abre pelo botão Metas ou tecla J.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local Config = require(IFSulFolder:WaitForChild("Config"))
local MissionCatalog = require(IFSulFolder:WaitForChild("MissionCatalog"))
local RebirthRules = require(IFSulFolder:WaitForChild("RebirthRules"))
local SpeedCurve = require(IFSulFolder:WaitForChild("SpeedCurve"))

local player = Players.LocalPlayer
local remotes = IFSulFolder:WaitForChild("Remotes")
local stateRE = remotes:WaitForChild("MissionState") :: RemoteEvent
local getRF = remotes:WaitForChild("MissionGet") :: RemoteFunction
local claimRF = remotes:WaitForChild("MissionClaim") :: RemoteFunction
local rebirthRF = remotes:WaitForChild("Rebirth") :: RemoteFunction

local GREEN = Color3.fromRGB(70, 190, 96)
local GRAY = Color3.fromRGB(58, 70, 84)
local GOLD = Color3.fromRGB(255, 200, 40)
local PURPLE = Color3.fromRGB(150, 92, 240)
local CARD = Color3.fromRGB(26, 36, 48)

export type Controller = {
	Toggle: () -> (),
	SetVisible: (boolean) -> (),
	IsVisible: () -> boolean,
	SetOnBadge: ((count: number) -> ()) -> (),
}

local GoalsModal = {}

local function make(className: string, props: { [string]: any }, parent: Instance): any
	local inst = Instance.new(className :: any) :: any
	for key, value in pairs(props) do
		inst[key] = value
	end
	inst.Parent = parent
	return inst
end

local function corner(parent: Instance, radius: number)
	make("UICorner", { CornerRadius = UDim.new(0, radius) }, parent)
end

local function label(parent: Instance, text: string, size: number, color: Color3?, font: Enum.Font?): TextLabel
	return make("TextLabel", {
		BackgroundTransparency = 1,
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 0),
		Font = font or Enum.Font.GothamBold,
		TextSize = size,
		TextColor3 = color or Config.Colors.TextPrimary,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextWrapped = true,
		Text = text,
	}, parent)
end

local function button(parent: Instance, text: string, color: Color3): TextButton
	local b = make("TextButton", {
		Size = UDim2.new(1, 0, 0, 36),
		BackgroundColor3 = color,
		Font = Enum.Font.GothamBlack,
		TextSize = 15,
		TextColor3 = Color3.new(1, 1, 1),
		Text = text,
	}, parent)
	corner(b, 10)
	return b
end

local function card(parent: Instance, order: number): Frame
	local frame = make("Frame", {
		LayoutOrder = order,
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, -4, 0, 0),
		BackgroundColor3 = CARD,
	}, parent)
	corner(frame, 12)
	make("UIPadding", {
		PaddingTop = UDim.new(0, 10),
		PaddingBottom = UDim.new(0, 10),
		PaddingLeft = UDim.new(0, 12),
		PaddingRight = UDim.new(0, 12),
	}, frame)
	make("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, frame)
	return frame
end

local function progress(parent: Instance, order: number, ratio: number, text: string, color: Color3)
	local bar = make("Frame", { LayoutOrder = order, Size = UDim2.new(1, 0, 0, 20), BackgroundColor3 = Color3.fromRGB(12, 18, 26) }, parent)
	corner(bar, 10)
	local fill = make("Frame", { Size = UDim2.fromScale(math.clamp(ratio, 0, 1), 1), BackgroundColor3 = color, Visible = ratio > 0.02 }, bar)
	corner(fill, 10)
	make("TextLabel", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = Color3.new(1, 1, 1),
		TextStrokeTransparency = 0.5,
		ZIndex = 2,
		Text = text,
	}, bar)
end

function GoalsModal.Init(parent: ScreenGui): Controller
	local state: any = nil
	local receivedAt = 0

	local backdrop = make("TextButton", {
		Name = "GoalsBackdrop",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.5,
		Text = "",
		AutoButtonColor = false,
		Visible = false,
		ZIndex = 20,
	}, parent)
	local modal = make("TextButton", {
		Name = "Goals",
		Text = "",
		AutoButtonColor = false,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.94, 0.88),
		BackgroundColor3 = Config.Colors.PanelBg,
		BackgroundTransparency = 0.04,
	}, backdrop)
	corner(modal, 14)
	make("UISizeConstraint", { MaxSize = Vector2.new(820, 520) }, modal)
	make("UIStroke", { Color = GOLD, Thickness = 1.8, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, modal)
	make("TextLabel", {
		Name = "Title",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(16, 10),
		Size = UDim2.new(1, -80, 0, 34),
		Font = Enum.Font.GothamBlack,
		TextSize = 20,
		TextColor3 = Config.Colors.TextPrimary,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "Metas",
	}, modal)
	local close = make("TextButton", {
		Name = "CloseButton",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -12, 0, 10),
		Size = UDim2.fromOffset(36, 36),
		BackgroundColor3 = Color3.fromRGB(38, 48, 58),
		Font = Enum.Font.GothamBold,
		TextSize = 16,
		TextColor3 = Config.Colors.TextPrimary,
		Text = "X",
	}, modal)
	corner(close, 8)

	local function column(name: string, x: number, width: number): ScrollingFrame
		local frame = make("ScrollingFrame", {
			Name = name,
			Position = UDim2.new(x, 12, 0, 54),
			Size = UDim2.new(width, -18, 1, -66),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ScrollBarThickness = 5,
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
			CanvasSize = UDim2.new(),
			ScrollingDirection = Enum.ScrollingDirection.Y,
		}, modal)
		make("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }, frame)
		make("UIPadding", { PaddingTop = UDim.new(0, 2), PaddingBottom = UDim.new(0, 6), PaddingRight = UDim.new(0, 8), PaddingLeft = UDim.new(0, 2) }, frame)
		return frame
	end
	local missionsColumn = column("Missions", 0, 0.56)
	local rebirthColumn = column("Rebirth", 0.56, 0.44)

	local onBadge: (count: number) -> () = function() end
	local busy = false
	local message = ""
	local renderMissions: () -> ()
	local renderRebirth: () -> ()

	local function clear(frame: ScrollingFrame)
		for _, child in ipairs(frame:GetChildren()) do
			if child:IsA("GuiObject") then
				child:Destroy()
			end
		end
	end

	local function claim(id: string)
		if busy then
			return
		end
		busy = true
		local ok, res = pcall(function()
			return claimRF:InvokeServer(id)
		end)
		busy = false
		message = if ok and typeof(res) == "table" then res.message else "Não foi possível resgatar. Tente de novo."
		renderMissions()
	end

	local header: TextLabel? = nil
	local function headerText(): string
		local left = math.max(0, state.secondsLeft - (os.clock() - receivedAt))
		return string.format("Trocam em %dh %02dmin", left // 3600, left % 3600 // 60)
	end

	renderMissions = function()
		clear(missionsColumn)
		header = nil
		if not state then
			label(missionsColumn, "Carregando missões...", 14, Config.Colors.TextMuted)
			return
		end
		local top = card(missionsColumn, 0)
		label(top, "Missões do dia", 18, GOLD, Enum.Font.GothamBlack).LayoutOrder = 1
		local h = label(top, headerText(), 13, Config.Colors.TextMuted)
		h.LayoutOrder = 2
		header = h
		if message ~= "" then
			label(top, message, 14, GREEN).LayoutOrder = 3
		end
		local claimed = 0
		for i, entry in ipairs(state.missions) do
			local m = MissionCatalog.Get(entry.id)
			if m then
				local frame = card(missionsColumn, i)
				label(frame, m.text, 15).LayoutOrder = 1
				local done = entry.have >= m.goal
				progress(
					frame,
					2,
					entry.have / m.goal,
					if m.event == "meters" then string.format("%.1f / %d km", entry.have / 1000, m.goal / 1000) else string.format("%d / %d", entry.have, m.goal),
					if done then GREEN else Color3.fromRGB(60, 140, 230)
				)
				if entry.claimed then
					claimed += 1
					label(frame, "Resgatada", 14, GREEN).LayoutOrder = 3
				elseif done then
					local b = button(frame, string.format("Resgatar %d moedas", entry.reward), GREEN)
					b.LayoutOrder = 3
					b.Activated:Connect(function()
						claim(entry.id)
					end)
				else
					label(frame, string.format("Prêmio: %d moedas", entry.reward), 13, GOLD).LayoutOrder = 3
				end
			end
		end
		local bonus = card(missionsColumn, 10)
		label(bonus, "Prêmio das três missões", 15, GOLD).LayoutOrder = 1
		label(
			bonus,
			if state.streak > 0
				then string.format("%d moedas  •  sequência de %d %s", state.bonus, state.streak, if state.streak == 1 then "dia" else "dias")
				else string.format("%d moedas  •  volte amanhã para ganhar mais", state.bonus),
			13,
			Config.Colors.TextMuted
		).LayoutOrder = 2
		if state.bonusClaimed then
			label(bonus, "Resgatado! Novas missões amanhã.", 14, GREEN).LayoutOrder = 3
		elseif claimed == #state.missions and claimed > 0 then
			local b = button(bonus, "Resgatar prêmio", GOLD)
			b.LayoutOrder = 3
			b.TextColor3 = Color3.fromRGB(60, 40, 0)
			b.Activated:Connect(function()
				claim("bonus")
			end)
		else
			progress(bonus, 3, claimed / math.max(1, #state.missions), string.format("%d / %d", claimed, #state.missions), GOLD)
		end
	end

	local function readRebirth(): (number, number, number)
		local rebirths = tonumber(player:GetAttribute("Rebirths")) or 0
		local kmh = math.floor(SpeedCurve.ToKmh(tonumber(player:GetAttribute("MaxSpeed")) or SpeedCurve.BASE) + 1e-6)
		local species = tonumber(player:GetAttribute("SpeciesCount")) or 0
		return rebirths, kmh, species
	end

	local confirming = false
	local lastRebirth = ""
	renderRebirth = function()
		clear(rebirthColumn)
		local rebirths, kmh, species = readRebirth()
		local needKmh, needSpecies = RebirthRules.Requirement(rebirths)
		local ready = RebirthRules.CanRebirth(rebirths, kmh, species)
		local frame = card(rebirthColumn, 1)
		label(frame, "Renascimento", 18, PURPLE:Lerp(Color3.new(1, 1, 1), 0.3), Enum.Font.GothamBlack).LayoutOrder = 1
		label(frame, string.format("Você tem %d de %d", rebirths, RebirthRules.MAX), 14).LayoutOrder = 2
		if rebirths >= RebirthRules.MAX then
			label(frame, "Você chegou ao máximo!", 15, GOLD).LayoutOrder = 3
			return
		end
		progress(frame, 3, kmh / needKmh, string.format("%d / %d km/h", math.min(kmh, needKmh), needKmh), PURPLE)
		progress(frame, 4, species / needSpecies, string.format("%d / %d espécies", math.min(species, needSpecies), needSpecies), PURPLE)
		label(
			frame,
			string.format(
				"Ganha para sempre:\n+%d%% de treino\n+%d%% de moedas\n+%d%% de chance de mutação%s",
				RebirthRules.TRAIN_BONUS * 100,
				RebirthRules.COIN_BONUS * 100,
				RebirthRules.LUCK_BONUS * 100,
				if rebirths == 0 then "\nLibera roubar e ser roubado" else ""
			),
			13,
			Config.Colors.TextMuted
		).LayoutOrder = 5
		label(frame, "Só a velocidade volta ao começo. Moedas, laços, álbum e estações ficam.", 12, Config.Colors.TextMuted).LayoutOrder = 6
		local b = button(frame, if not ready then "Ainda não" elseif confirming then "Toque de novo para confirmar" else "Renascer!", if ready then PURPLE else GRAY)
		b.LayoutOrder = 7
		b.AutoButtonColor = ready
		b.Activated:Connect(function()
			if not ready or busy then
				return
			end
			if not confirming then
				confirming = true
				renderRebirth()
				return
			end
			confirming = false
			busy = true
			pcall(function()
				rebirthRF:InvokeServer()
			end)
			busy = false
			renderRebirth()
		end)
	end

	local function updateBadge()
		local count = 0
		if state then
			local claimed = 0
			for _, entry in ipairs(state.missions) do
				local m = MissionCatalog.Get(entry.id)
				if entry.claimed then
					claimed += 1
				elseif m and entry.have >= m.goal then
					count += 1
				end
			end
			if claimed == #state.missions and claimed > 0 and not state.bonusClaimed then
				count += 1
			end
		end
		if RebirthRules.CanRebirth(readRebirth()) then
			count += 1
		end
		onBadge(count)
	end

	local function receive(data: any)
		state = data
		receivedAt = os.clock()
		if backdrop.Visible then
			renderMissions()
		end
		updateBadge()
	end

	local function progressChanged()
		-- A velocidade muda a cada passo: só redesenha quando um número visível muda
		local rebirths, kmh, species = readRebirth()
		local key = rebirths .. ":" .. kmh .. ":" .. species
		if key ~= lastRebirth then
			lastRebirth = key
			updateBadge()
			if backdrop.Visible then
				renderRebirth()
			end
		end
	end

	local function setVisible(visible: boolean)
		if visible then
			message = ""
			confirming = false
			renderMissions()
			renderRebirth()
		end
		backdrop.Visible = visible
	end
	close.Activated:Connect(function()
		setVisible(false)
	end)
	backdrop.Activated:Connect(function()
		setVisible(false)
	end)

	local controller: Controller = {
		Toggle = function()
			setVisible(not backdrop.Visible)
		end,
		SetVisible = setVisible,
		IsVisible = function()
			return backdrop.Visible
		end,
		SetOnBadge = function(callback)
			onBadge = callback
			updateBadge()
		end,
	}

	stateRE.OnClientEvent:Connect(receive)
	for _, attribute in ipairs({ "MaxSpeed", "SpeciesCount", "Rebirths" }) do
		player:GetAttributeChangedSignal(attribute):Connect(progressChanged)
	end
	task.spawn(function()
		local ok, data = pcall(function()
			return getRF:InvokeServer()
		end)
		if ok and data and not state then
			receive(data)
		end
		while true do
			task.wait(20)
			if backdrop.Visible and header and state then
				header.Text = headerText()
			end
		end
	end)
	return controller
end

return GoalsModal
