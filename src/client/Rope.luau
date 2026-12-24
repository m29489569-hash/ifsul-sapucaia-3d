--!strict
-- Corda visual entre a mão de um jogador e um ponto do mundo.

local Rope = {}
Rope.__index = Rope

type Fields = { owner: Player, tip: Part, beam: Beam }
export type Rope = typeof(setmetatable({} :: Fields, Rope))

local function gripOf(owner: Player): Attachment?
	local character = owner.Character
	local hand = if character
		then character:FindFirstChild("RightHand") or character:FindFirstChild("Right Arm")
		else nil
	if not hand or not hand:IsA("BasePart") then
		return nil
	end
	local grip = hand:FindFirstChild("LassoGrip")
	if grip and grip:IsA("Attachment") then
		return grip
	end
	local created = Instance.new("Attachment")
	created.Name = "LassoGrip"
	created.Parent = hand
	return created
end

function Rope.New(owner: Player, color: Color3, parent: Instance): Rope
	local tip = Instance.new("Part")
	tip.Name = "RopeEnd"
	tip.Size = Vector3.one * 0.2
	tip.Transparency = 1
	tip.Anchored = true
	tip.CanCollide = false
	tip.CanQuery = false
	tip.CanTouch = false
	local attachment = Instance.new("Attachment")
	attachment.Parent = tip
	local beam = Instance.new("Beam")
	beam.Attachment1 = attachment
	beam.Width0 = 0.22
	beam.Width1 = 0.22
	beam.FaceCamera = true
	beam.Segments = 12
	beam.Color = ColorSequence.new(color)
	beam.LightInfluence = 0.4
	beam.Transparency = NumberSequence.new(0)
	beam.Parent = tip
	tip.Parent = parent
	return setmetatable({ owner = owner, tip = tip, beam = beam }, Rope)
end

-- alpha: 0 na mão, 1 no alvo (o arremesso faz um arco no caminho)
function Rope.Update(self: Rope, target: Vector3, alpha: number)
	local grip = gripOf(self.owner)
	self.beam.Attachment0 = grip
	self.beam.Enabled = grip ~= nil
	if grip then
		local arc = math.sin(alpha * math.pi) * 5
		self.tip.Position = grip.WorldPosition:Lerp(target, alpha) + Vector3.new(0, arc, 0)
	end
end

function Rope.Destroy(self: Rope)
	self.tip:Destroy()
end

return Rope
