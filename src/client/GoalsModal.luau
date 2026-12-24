--!strict
-- Janela de metas: missões do dia (esquerda) e renascimento (direita). Abre pelo botão Metas ou tecla J.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local IFSulFolder = ReplicatedStorage:WaitForChild("IFSul")
local MissionCatalog = require(IFSulFolder:WaitForChild("MissionCatalog"))
local RebirthRules = require(IFSulFolder:WaitForChild("RebirthRules"))
local SpeedCurve = require(IFSulFolder:WaitForChild("SpeedCurve"))

local UiKit = require(script.Parent:WaitForChild("UiKit"))

local player = Players.LocalPlayer
local remotes = IFSulFolder:WaitForChild("Remotes")
local stateRE = remotes:WaitForChild("MissionState") :: RemoteEvent
local getRF = remotes:WaitForChild("MissionGet") :: RemoteFunction
local claimRF = remotes:WaitForChild("MissionClaim") :: RemoteFunction
local rebirthRF = remotes:WaitForChild("Rebirth") :: RemoteFunction

local GREEN = UiKit.Colors.Good
local GOLD = UiKit.Colors.Gold
local PURPLE = UiKit.Colors.Special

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

local function label(parent: Instance, text: string, size: number, color: Color3?): TextLabel
	local result = make("TextLabel", {
		BackgroundTransparency = 1,
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 0),
		Font = UiKit.Font,
		TextSize = size,
		TextColor3 = color or UiKit.Colors.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextWrapped = true,
		Text = text,
	}, parent)
	if size >= 15 then
		UiKit.TextOutline(result, size / 11)
	end
	return result
end

local function card(parent: Instance, order: number): Frame
	local frame = make("Frame", {
		LayoutOrder = order,
		Size = UDim2.new(1, -4, 0, 60),
		BackgroundColor3 = UiKit.Colors.Slate:Lerp(UiKit.Colors.Well, 0.3),
	}, parent)
	UiKit.Skin(frame, 12, 3, 5)
	make("UIPadding", {
		PaddingTop = UDim.new(0, 10),
		PaddingBottom = UDim.new(0, 14),
		PaddingLeft = UDim.new(0, 12),
		PaddingRight = UDim.new(0, 12),
	}, frame)
	local layout = make("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, frame)
	-- Altura pelo conteúdo. AutomaticSize deixava sem fundo o cartão cortado pela rolagem.
	local function fit()
		frame.Size = UDim2.new(1, -4, 0, layout.AbsoluteContentSize.Y / UiKit.ScaleOf(frame) + 24)
	end
	layout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(fit)
	fit()
	return frame
end

-- Título de cartão com ícone
local function heading(parent: Instance, icon: string, text: string, size: number, color: Color3)
	local row = make("Frame", { LayoutOrder = 1, Size = UDim2.new(1, 0, 0, 28), BackgroundTransparency = 1 }, parent)
	UiKit.Image(row, icon, UDim2.fromOffset(32, 32), UDim2.fromOffset(-3, -3))
	local title = UiKit.Label(row, text, size, color)
	title.Position = UDim2.fromOffset(36, 0)
	title.Size = UDim2.new(1, -36, 1, 0)
	title.TextXAlignment = Enum.TextXAlignment.Left
	UiKit.Fit(title, size, 12)
end

local function button(parent: Instance, text: string, color: Color3): TextButton
	local b = UiKit.Button(parent, text, color, 18)
	b.Size = UDim2.new(1, 0, 0, 38)
	return b
end

local function progress(parent: Instance, order: number, ratio: number, text: string, color: Color3)
	local bar, fill, barText = UiKit.Bar(parent, color, 15)
	bar.LayoutOrder = order
	bar.Size = UDim2.new(1, 0, 0, 24)
	fill.Size = UDim2.fromScale(math.clamp(ratio, 0, 1), 1)
	fill.Visible = ratio > 0.02
	barText.Text = text
end

function GoalsModal.Init(parent: ScreenGui, openRanking: () -> ()): Controller
	local state: any = nil
	local receivedAt = 0

	local window = UiKit.Window(parent, "Goals", "Metas", UiKit.Colors.Orange, UiKit.Icons.Goals, Vector2.new(840, 560))
	local backdrop, modal, close = window.backdrop, window.content, window.close
	local rankButton = UiKit.Button(window.header, "", UiKit.Colors.Gold, 16)
	rankButton.Name = "RankButton"
	rankButton.AnchorPoint = Vector2.new(1, 0.5)
	rankButton.Position = UDim2.new(1, -66, 0.5, -3)
	rankButton.Size = UDim2.fromOffset(120, 34)
	rankButton.ZIndex = 3
	UiKit.IconText(rankButton, UiKit.Icons.Trophy, "Ranking", 16).Size = UDim2.new(1, 0, 1, -3)
	UiKit.KeyHint(rankButton, Enum.KeyCode.L, Enum.KeyCode.ButtonX)
	rankButton.Activated:Connect(openRanking)

	local function column(name: string, x: number, width: number): ScrollingFrame
		local frame = make("ScrollingFrame", {
			Name = name,
			Position = UDim2.new(x, 8, 0, 6),
			Size = UDim2.new(width, -14, 1, -12),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ScrollBarThickness = 5,
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
			CanvasSize = UDim2.new(),
			ScrollingDirection = Enum.ScrollingDirection.Y,
		}, modal)
		make("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }, frame)
		make("UIPadding", { PaddingTop = UDim.new(0, 5), PaddingBottom = UDim.new(0, 8), PaddingRight = UDim.new(0, 8), PaddingLeft = UDim.new(0, 4) }, frame)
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
			label(missionsColumn, "Carregando missões...", 14, UiKit.Colors.Soft)
			return
		end
		local top = card(missionsColumn, 0)
		heading(top, UiKit.Icons.Goals, "Missões do dia", 19, GOLD)
		local h = label(top, headerText(), 13, UiKit.Colors.Soft)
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
					if done then GREEN else UiKit.Colors.Main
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
		heading(bonus, UiKit.Icons.Trophy, "Prêmio das três missões", 17, GOLD)
		label(
			bonus,
			if state.streak > 0
				then string.format("%d moedas  •  sequência de %d %s", state.bonus, state.streak, if state.streak == 1 then "dia" else "dias")
				else string.format("%d moedas  •  volte amanhã para ganhar mais", state.bonus),
			13,
			UiKit.Colors.Soft
		).LayoutOrder = 2
		if state.bonusClaimed then
			label(bonus, "Resgatado! Novas missões amanhã.", 14, GREEN).LayoutOrder = 3
		elseif claimed == #state.missions and claimed > 0 then
			local b = button(bonus, "Resgatar prêmio", GOLD)
			b.LayoutOrder = 3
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
		heading(frame, UiKit.Icons.Rebirth, "Renascimento", 19, PURPLE:Lerp(Color3.new(1, 1, 1), 0.3))
		label(frame, string.format("Você tem %d de %d", rebirths, RebirthRules.MAX), 14).LayoutOrder = 2
		if rebirths >= RebirthRules.MAX then
			label(frame, "Você chegou ao máximo!", 15, GOLD).LayoutOrder = 3
			return
		end
		if not (confirming and ready) then
			progress(frame, 3, kmh / needKmh, string.format("%d / %d km/h", math.min(kmh, needKmh), needKmh), PURPLE)
			progress(frame, 4, species / needSpecies, string.format("%d / %d espécies", math.min(species, needSpecies), needSpecies), PURPLE)
		end
		-- O botão vem logo depois do que falta; os detalhes ficam embaixo
		local missing = {}
		if kmh < needKmh then
			table.insert(missing, string.format("%d km/h", needKmh - kmh))
		end
		if species < needSpecies then
			table.insert(missing, string.format("%d espécie%s", needSpecies - species, if needSpecies - species == 1 then "" else "s"))
		end
		if confirming and ready then
			label(
				frame,
				if rebirths == 0
					then "Atenção: a partir de agora você pode roubar capturas e também ser roubado na rua. Nas zonas seguras ninguém rouba."
					else "Sua velocidade volta ao começo.",
				15,
				if rebirths == 0 then UiKit.Colors.Gold else nil
			).LayoutOrder = 5
			local back = button(frame, "Voltar", UiKit.Colors.Slate)
			back.LayoutOrder = 8
			back.Activated:Connect(function()
				confirming = false
				renderRebirth()
			end)
		end
		label(
			frame,
			string.format("+%d%% treino  •  +%d%% moedas  •  +%d%% mutação", RebirthRules.TRAIN_BONUS * 100, RebirthRules.COIN_BONUS * 100, RebirthRules.LUCK_BONUS * 100),
			14,
			UiKit.Colors.Good
		).LayoutOrder = 9
		label(frame, "Só a velocidade recomeça. O resto fica.", 13, UiKit.Colors.Soft).LayoutOrder = 10
		local b = button(
			frame,
			if not ready then "Faltam " .. table.concat(missing, " e ") elseif confirming then "Sim, renascer!" else "Renascer!",
			if ready then PURPLE else UiKit.Colors.Dark
		)
		b.TextScaled = true
		local fit = Instance.new("UITextSizeConstraint")
		fit.MaxTextSize = if ready then 18 else 15
		fit.Parent = b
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
		backdrop.Visible = visible -- antes de montar: cartões criados com a janela oculta podem nascer sem fundo
		if visible then
			message = ""
			confirming = false
			renderMissions()
			renderRebirth()
		end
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
