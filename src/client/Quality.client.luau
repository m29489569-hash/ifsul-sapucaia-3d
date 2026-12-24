--!strict
-- Modo leve automático: se o aparelho não mantém um FPS bom, desliga efeitos caros em duas etapas.
-- Nunca volta atrás na mesma partida, para a imagem não ficar piscando entre os modos.

local Lighting = game:GetService("Lighting")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local RunState = require(script.Parent:WaitForChild("RunState"))

local WARMUP_SECONDS = 25 -- o começo é sempre pesado por causa do carregamento
local WINDOW_SECONDS = 6
local LIMITS = { 38, 28 } -- abaixo disso por três janelas seguidas, sobe para a próxima etapa

local EFFECTS = { "BloomEffect", "SunRaysEffect", "DepthOfFieldEffect" }

local function apply(level: number)
	RunState.lite = level
	for _, className in ipairs(EFFECTS) do
		local effect = Lighting:FindFirstChildOfClass(className) :: PostEffect?
		if effect and (level >= 1 or className == "DepthOfFieldEffect") then
			effect.Enabled = false
		end
	end
	if level >= 2 then
		Lighting.GlobalShadows = false
	end
end

if UserInputService.PreferredInput == Enum.PreferredInput.Touch then
	apply(0) -- desfoque de fundo não compensa em tela pequena
end

local frames, elapsed, slowWindows = 0, 0, 0
local startAt = os.clock() + WARMUP_SECONDS
local connection: RBXScriptConnection
connection = RunService.RenderStepped:Connect(function(dt: number)
	if os.clock() < startAt then
		return
	end
	-- Uma travada isolada (tile novo, app em segundo plano) não conta
	if dt < 0.5 then
		frames += 1
		elapsed += dt
	end
	if elapsed < WINDOW_SECONDS then
		return
	end
	local fps = frames / elapsed
	frames, elapsed = 0, 0
	slowWindows = if fps < LIMITS[RunState.lite + 1] then slowWindows + 1 else 0
	if slowWindows >= 3 then
		slowWindows = 0
		apply(RunState.lite + 1)
		if RunState.lite >= #LIMITS then
			connection:Disconnect()
		end
	end
end)
