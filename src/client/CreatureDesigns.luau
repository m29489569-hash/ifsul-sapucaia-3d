--!strict
-- As 50 criaturas da etapa das três cidades, montadas a partir de moldes (bicho de quatro patas,
-- ave, bípede, objeto com pernas, veículo e serpente) mais os detalhes de cada uma.
-- Recebe as peças básicas de CreatureModels e devolve um construtor por espécie.

local rgb = Color3.fromRGB
local v3 = Vector3.new
local BLACK = rgb(24, 22, 26)
local WHITE = rgb(246, 244, 238)
local GOLD = rgb(240, 186, 52)
local NEON = Enum.Material.Neon
local METAL = Enum.Material.Metal

return function(kit: any): { [string]: () -> any }
	local limb, eyes, newBuilder = kit.limb, kit.eyes, kit.newBuilder
	local D: { [string]: () -> any } = {}

	-- ===================== Moldes =====================

	type Anchor = { head: Vector3, hs: number, by: number, top: number, w: number, h: number, l: number }

	local function quad(b: any, o: any): Anchor
		local w, h, l = o.w or 1.8, o.h or 1.7, o.l or 3.2
		local leg, legW = o.leg or 1.4, o.legW or 0.5
		local hs, neck = o.head or 1.6, o.neck or 0
		local by = leg + h * 0.42
		local hy, hz = by + h * 0.35 + neck + hs * 0.15, -l * 0.5 - hs * 0.2
		local fur = o.fur
		b.E(v3(w, h, l), v3(0, by, 0), fur, nil, nil, o.mat)
		if o.belly then
			b.E(v3(w * 0.84, h * 0.84, l * 0.86), v3(0, by - h * 0.14, 0), o.belly)
		end
		if neck > 0.4 then
			local len = neck + hs * 0.5 + h * 0.4
			b.E(v3(w * 0.52, len, w * 0.6), v3(0, by + h * 0.2 + neck * 0.5, hz * 0.84), fur, nil, v3(-6, 0, 0), o.mat)
		end
		if not o.headless then
			local muzzle = o.muzzle or o.belly or fur
			local snout = o.snout or hs * 0.6
			b.E(v3(hs, hs * 0.95, hs), v3(0, hy, hz), o.headColor or fur, nil, nil, o.mat)
			b.E(v3(hs * 0.58, hs * 0.48, snout), v3(0, hy - hs * 0.16, hz - hs * 0.42), muzzle)
			b.E(v3(hs * 0.24, hs * 0.18, hs * 0.18), v3(0, hy - hs * 0.06, hz - hs * 0.42 - snout * 0.48), o.nose or BLACK)
			eyes(b, hs * 0.27, hy + hs * 0.15, hz - hs * 0.4, hs * 0.24, o.iris)
			local ear, ec = o.ears, o.earColor or fur
			for _, s in ipairs({ -1, 1 }) do
				if ear == "point" then
					b.E(v3(hs * 0.32, hs * 0.66, hs * 0.18), v3(hs * 0.31 * s, hy + hs * 0.55, hz + hs * 0.1), ec, nil, v3(0, 0, -12 * s))
				elseif ear == "round" then
					b.E(v3(hs * 0.4, hs * 0.4, hs * 0.16), v3(hs * 0.42 * s, hy + hs * 0.42, hz + hs * 0.05), ec)
				elseif ear == "flop" then
					b.E(v3(hs * 0.22, hs * 0.78, hs * 0.42), v3(hs * 0.52 * s, hy - hs * 0.02, hz + hs * 0.08), ec, nil, v3(0, 0, 14 * s))
				elseif ear == "side" then
					b.E(v3(hs * 0.55, hs * 0.24, hs * 0.18), v3(hs * 0.66 * s, hy + hs * 0.2, hz + hs * 0.15), ec, nil, v3(0, 0, -14 * s))
				end
				if o.horns then
					local size = o.hornSize or 0.6
					b.E(v3(hs * 0.18, hs * size, hs * 0.18), v3(hs * (o.hornX or 0.3) * s, hy + (if o.hornX then hs * 0.5 else hs * 0.5 + hs * size * 0.35), hz + hs * 0.1), o.horns, nil, v3(o.hornTilt or 0, 0, -(o.hornOut or 14) * s))
				end
			end
		end
		kit.fourLegs(b, v3(legW, leg, legW), w * 0.32, -l * 0.3, l * 0.32, o.legs or fur)
		local tail = o.tail
		if tail then
			local tl = limb("tail", v3(0, by + h * 0.15, l * 0.46))
			local tc = o.tailColor or fur
			if tail == "bush" then
				b.E(v3(0.8, 0.8, 1.9), v3(0, by + h * 0.25, l * 0.5 + 0.7), tc, tl, v3(18, 0, 0))
			elseif tail == "stub" then
				b.E(v3(0.55, 0.55, 0.6), v3(0, by + h * 0.25, l * 0.5 + 0.1), tc, tl)
			else -- fina, com ou sem tufo
				b.E(v3(0.24, 0.24, 1.7), v3(0, by + h * 0.15, l * 0.5 + 0.6), tc, tl, v3(24, 0, 0))
				if tail == "tuft" then
					b.E(v3(0.5, 0.5, 0.8), v3(0, by + h * 0.15 + 0.4, l * 0.5 + 1.5), o.tuft or BLACK, tl, v3(24, 0, 0))
				end
			end
		end
		b.rig.height = hy + hs * 0.5 + (if o.ears or o.horns then hs * 0.5 else 0)
		return { head = v3(0, hy, hz), hs = hs, by = by, top = by + h * 0.5, w = w, h = h, l = l }
	end

	-- Faixas que acompanham a curvatura do corpo
	local function stripes(b: any, a: Anchor, color: Color3, list: { number }, thick: number?)
		for _, k in ipairs(list) do
			local f = math.sqrt(1 - k * k) * 1.02
			b.E(v3(a.w * f, a.h * f, thick or 0.24), v3(0, a.by, k * a.l * 0.5), color)
		end
	end

	local function spots(b: any, a: Anchor, color: Color3, size: number, list: { { number } })
		for _, p in ipairs(list) do
			local x, y, z = p[1], p[2], p[3]
			local side = math.sqrt(math.max(0, 1 - y * y - z * z))
			b.E(v3(size, size, size), v3(x * a.w * 0.5 * side * 0.86, a.by + y * a.h * 0.43, z * a.l * 0.5), color)
		end
	end
	local PATCHES = { { 1, 0.3, -0.35 }, { 1, -0.1, 0.25 }, { -1, 0.35, 0.05 }, { -1, -0.05, -0.5 }, { -1, 0.1, 0.55 }, { 1, 0.45, 0.6 } }

	local function bird(b: any, o: any): Anchor
		local w, h, l = o.w or 1.6, o.h or 1.7, o.l or 2.4
		local leg, neck, hs = o.leg or 1, o.neck or 0, o.head or 1.15
		local by = leg + h * 0.45
		local hy, hz = by + h * 0.55 + neck + hs * 0.2, -l * 0.38
		b.E(v3(w, h, l), v3(0, by, 0), o.body)
		b.E(v3(w * 0.8, h * 0.82, l * 0.7), v3(0, by - h * 0.08, -l * 0.14), o.belly or o.body)
		if neck > 0.2 then
			b.E(v3(hs * 0.55, neck + h * 0.6, hs * 0.55), v3(0, by + h * 0.4 + neck * 0.45, hz * 0.95), o.neckColor or o.belly or o.body)
		end
		b.E(v3(hs, hs, hs), v3(0, hy, hz), o.headColor or o.body)
		local bk = o.beakSize or v3(0.32, 0.3, 0.8)
		b.E(bk, v3(0, hy - hs * 0.08, hz - hs * 0.4 - bk.Z * 0.3), o.beak or GOLD)
		eyes(b, hs * 0.38, hy + hs * 0.14, hz - hs * 0.28, hs * 0.3, o.iris)
		kit.wings(b, v3(0.4, h * 0.76, l * 0.85), w * 0.52, by + 0.1, l * 0.1, o.wing or o.body, o.tip)
		if o.tail ~= false then
			b.B(v3(w * 0.55, 0.16, o.tailLen or 1.1), v3(0, by + h * 0.05, l * 0.5 + (o.tailLen or 1.1) * 0.35), o.tailColor or o.tip or o.body, nil, v3(12, 0, 0))
		end
		kit.birdLegs(b, leg, w * 0.23, o.legs or GOLD)
		b.rig.height = hy + hs * 0.6
		return { head = v3(0, hy, hz), hs = hs, by = by, top = by + h * 0.5, w = w, h = h, l = l }
	end

	local function comb(b: any, a: Anchor, size: number)
		for i = -1, 1 do
			b.E(v3(0.2, size * (1 - math.abs(i) * 0.25), 0.42), a.head + v3(0, a.hs * 0.5 + size * 0.2, i * 0.3), rgb(216, 38, 40))
		end
		b.E(v3(0.24, size * 0.8, 0.2), a.head + v3(0, -a.hs * 0.5, -a.hs * 0.42), rgb(216, 38, 40))
	end

	local function biped(b: any, o: any): Anchor
		local w, torso, leg = o.w or 2, o.torso or 2.4, o.leg or 1.6
		local depth = o.depth or w * 0.72
		local hs = o.head or 1.7
		local by = leg + torso * 0.5
		local hy = leg + torso + hs * 0.36
		local make = if o.square then b.B else b.E
		make(v3(w, torso, depth), v3(0, by, 0), o.body, nil, nil, o.mat)
		make(v3(hs, hs * 0.95, hs), v3(0, hy, 0), o.headColor or o.body, nil, nil, o.mat)
		if o.belly then
			b.E(v3(w * 0.7, torso * 0.75, 0.6), v3(0, by - 0.1, -depth * 0.36), o.belly)
		end
		eyes(b, hs * 0.26, hy + hs * 0.12, -hs * 0.44, hs * (o.eye or 0.26), o.iris)
		for _, s in ipairs({ -1, 1 }) do
			local arm = limb("arm", v3(w * 0.55 * s, leg + torso * 0.82, 0), if s < 0 then math.pi else 0)
			local aw = o.armW or 0.6
			make(v3(aw, torso * 0.85, aw), v3(w * 0.6 * s, leg + torso * 0.46, 0), o.arms or o.body, arm, nil, o.mat)
			b.E(v3(aw * 1.15, aw * 1.15, aw * 1.15), v3(w * 0.6 * s, leg + torso * 0.04, 0), o.hands or o.arms or o.body, arm)
			local l = limb("leg", v3(w * 0.25 * s, leg, 0), if s < 0 then 0 else math.pi)
			b.B(v3(o.legW or 0.7, leg, o.legW or 0.7), v3(w * 0.25 * s, leg * 0.5, 0), o.legs or o.body, l)
			b.E(v3((o.legW or 0.7) * 1.2, 0.5, 1.2), v3(w * 0.25 * s, 0.25, -0.2), o.feet or o.legs or o.body, l)
		end
		b.rig.height = hy + hs * 0.6
		return { head = v3(0, hy, 0), hs = hs, by = by, top = leg + torso, w = w, h = torso, l = depth }
	end

	-- Pernas, braços e rosto para objetos que resolveram fugir
	local function living(b: any, o: any)
		local leg, x = o.leg or 1, o.x or 0.5
		for _, s in ipairs({ -1, 1 }) do
			local l = limb("leg", v3(x * s, leg, 0), if s < 0 then 0 else math.pi)
			b.B(v3(0.26, leg, 0.26), v3(x * s, leg * 0.5, 0), o.color or BLACK, l)
			b.E(v3(0.6, 0.42, 1), v3(x * s, 0.21, -0.2), o.shoes or WHITE, l)
			if o.arms then
				local arm = limb("arm", v3(o.arms * s, o.armY, 0), if s < 0 then math.pi else 0)
				b.B(v3(0.22, 1.3, 0.22), v3((o.arms + 0.1) * s, o.armY - 0.6, 0), o.color or BLACK, arm)
				b.E(v3(0.5, 0.5, 0.5), v3((o.arms + 0.1) * s, o.armY - 1.3, 0), o.gloves or WHITE, arm)
			end
		end
		eyes(b, o.eyeX or 0.36, o.eyeY, o.eyeZ, o.eye or 0.52)
		b.E(v3((o.eyeX or 0.36) * 1.5, 0.16, 0.12), v3(0, o.eyeY - (o.eye or 0.52) * 1.05, o.eyeZ), BLACK)
	end

	local function wheel(b: any, x: number, r: number, z: number, thick: number, color: Color3?, hub: Color3?)
		for _, s in ipairs({ -1, 1 }) do
			local l = limb("wheel", v3(x * s, r, z))
			b.C(v3(thick, r * 2, r * 2), v3(x * s, r, z), color or rgb(38, 38, 42), l)
			b.C(v3(thick + 0.08, r, r), v3(x * s, r, z), hub or rgb(196, 198, 204), l)
			b.B(v3(thick + 0.12, r * 1.5, r * 0.2), v3(x * s, r, z), rgb(120, 122, 130), l)
		end
	end

	local function serpent(b: any, o: any)
		local head = limb("snake", Vector3.zero, 0, 0)
		b.E(v3(2.8, 2.2, 3.4), v3(0, 3.4, -3.6), o.main, head, nil, o.mat)
		b.E(v3(2, 1, 1.8), v3(0, 2.7, -4.8), o.light, head, nil, o.mat)
		for _, s in ipairs({ -1, 1 }) do
			b.E(v3(0.95, 1.05, 0.6), v3(0.75 * s, 4, -4.8), o.eye, head, nil, NEON)
			b.E(v3(0.34, 0.8, 0.4), v3(0.75 * s, 4, -5.04), BLACK, head)
			b.E(v3(0.4, 2.2, 0.5), v3(0.9 * s, 5.1, -2.8), o.horn, head, v3(-34, 0, -20 * s))
			if o.whisker then
				b.E(v3(0.16, 0.16, 2.6), v3(1.3 * s, 2.7, -4.6), o.whisker, head, v3(10, 40 * s, 0))
			end
		end
		for i = 1, 11 do
			local k = i / 11
			local width = 2.3 * (1 - k * 0.72)
			local z = -2.4 + i * 1.35
			local y = 2.2 - k * 0.9
			local l = limb("snake", Vector3.zero, 0, i)
			b.E(v3(width, width, 2.1), v3(0, y, z), if i % 2 == 0 then o.main else o.alt, l, nil, o.mat)
			b.E(v3(width * 0.66, width * 0.5, 1.8), v3(0, y - width * 0.3, z), o.light, l, nil, o.mat)
			b.E(v3(width * 0.2, width * 0.8, width * 0.6), v3(0, y + width * 0.6, z), o.fin, l, v3(-24, 0, 0), o.finMat)
		end
		b.rig.height = 7
		b.rig.hover = 0.6
	end

	-- ===================== Nas três cidades =====================

	function D.gato_telhado()
		local b = newBuilder("Gato", 4)
		local a = quad(b, { fur = rgb(70, 72, 84), belly = rgb(214, 214, 220), w = 1.4, h = 1.4, l = 2.6, leg = 1.3, legW = 0.38, head = 1.5, snout = 0.6, nose = rgb(240, 140, 150), iris = rgb(150, 230, 90), ears = "point", legs = WHITE })
		b.E(v3(0.26, 1.7, 0.26), v3(0, a.by + 1, 1.5), rgb(70, 72, 84), limb("tail", v3(0, a.by, 1.2)), v3(-14, 0, 0))
		-- Telha na cabeça
		b.B(v3(1.3, 0.2, 1.1), a.head + v3(0, 0.78, 0.05), rgb(190, 84, 52), nil, v3(0, 0, 8))
		return b.rig
	end

	function D.bem_te_vi()
		local b = newBuilder("BemTeVi", 4)
		local a = bird(b, { body = rgb(132, 96, 60), belly = rgb(252, 216, 40), headColor = BLACK, wing = rgb(118, 84, 52), tip = rgb(176, 112, 60), beak = BLACK, beakSize = v3(0.34, 0.34, 0.9), legs = BLACK })
		b.E(v3(1.2, 0.3, 1.18), a.head + v3(0, 0.3, 0), WHITE)
		b.E(v3(0.5, 0.36, 0.7), a.head + v3(0, 0.56, 0), rgb(252, 216, 40))
		-- Megafone
		b.C(v3(1.1, 0.8, 0.8), a.head + v3(0.7, -0.5, -0.9), rgb(222, 50, 50), nil, v3(0, 80, 0))
		return b.rig
	end

	function D.cuia()
		local b = newBuilder("Cuia", 5)
		b.E(v3(2.5, 2.7, 2.5), v3(0, 2.4, 0), rgb(120, 70, 36))
		b.E(v3(1.9, 1.5, 1.9), v3(0, 3.6, 0), rgb(120, 70, 36))
		b.C(v3(0.4, 2.1, 2.1), v3(0, 4.15, 0), rgb(206, 210, 216), nil, v3(0, 0, 90), METAL)
		b.E(v3(1.8, 0.8, 1.8), v3(0, 4.3, 0), rgb(94, 156, 52))
		-- Bomba
		b.C(v3(2.4, 0.2, 0.2), v3(0.5, 5.1, 0.2), rgb(224, 226, 230), nil, v3(0, 0, 68), METAL)
		living(b, { eyeY = 2.8, eyeZ = -1.12, x = 0.55, arms = 1.2, armY = 2.7 })
		b.rig.height = 6
		return b.rig
	end

	-- ===================== Sapucaia do Sul =====================

	function D.cone()
		local b = newBuilder("Cone", 5)
		local orange = rgb(255, 112, 30)
		b.B(v3(2.6, 0.3, 2.6), v3(0, 1.1, 0), orange)
		for i, r in ipairs({ 2, 1.72, 1.44, 1.14, 0.84, 0.56 }) do
			b.C(v3(0.62, r, r), v3(0, 0.95 + i * 0.6, 0), if i == 2 or i == 4 then WHITE else orange, nil, v3(0, 0, 90))
		end
		living(b, { eyeY = 2.95, eyeZ = -0.78, eyeX = 0.32, eye = 0.46, x = 0.6 })
		b.rig.height = 4.9
		return b.rig
	end

	function D.sapo()
		local b = newBuilder("Sapo", 3)
		local green = rgb(98, 142, 58)
		b.E(v3(2.6, 1.7, 2.6), v3(0, 1.1, 0), green)
		b.E(v3(2.2, 1.1, 2), v3(0, 0.85, -0.4), rgb(222, 214, 150))
		b.E(v3(2, 0.2, 0.3), v3(0, 1.15, -1.22), rgb(70, 60, 40))
		for _, s in ipairs({ -1, 1 }) do
			b.E(v3(0.8, 0.8, 0.8), v3(0.7 * s, 2, -0.6), green)
			b.E(v3(0.5, 0.55, 0.3), v3(0.7 * s, 2.05, -0.92), rgb(250, 206, 60))
			b.E(v3(0.36, 0.14, 0.2), v3(0.7 * s, 2.05, -1.05), BLACK)
			b.E(v3(1, 0.9, 1.5), v3(1.2 * s, 0.6, 0.6), rgb(80, 122, 48), limb("leg", v3(1.2 * s, 0.9, 0.8)))
			b.E(v3(0.4, 0.9, 0.4), v3(0.95 * s, 0.4, -0.9), green, limb("leg", v3(0.95 * s, 0.8, -0.9), math.pi))
			b.E(v3(0.4, 0.3, 0.4), v3(0.6 * s, 1.85, 0.4), rgb(74, 110, 44))
		end
		-- Guarda-chuva
		b.C(v3(2, 0.12, 0.12), v3(0.2, 2.9, 0.4), rgb(90, 90, 96), nil, v3(0, 0, 90))
		b.E(v3(2.8, 1, 2.8), v3(0.2, 3.9, 0.4), rgb(40, 120, 220))
		b.rig.height = 4.4
		b.rig.stride = 6
		return b.rig
	end

	function D.galinha()
		local b = newBuilder("Galinha", 4)
		local a = bird(b, { body = WHITE, w = 2, h = 1.9, l = 2.6, head = 1.1, leg = 0.9, neck = 0.3, beakSize = v3(0.34, 0.3, 0.55), tip = rgb(230, 226, 214), tailColor = rgb(230, 226, 214) })
		comb(b, a, 0.55)
		-- Colete refletivo
		b.E(v3(2.08, 1.3, 1.5), v3(0, a.by, 0.1), rgb(255, 122, 30))
		b.E(v3(2.12, 0.3, 1.56), v3(0, a.by, 0.1), rgb(226, 255, 90), nil, nil, NEON)
		return b.rig
	end

	function D.ratao()
		local b = newBuilder("Ratao", 4)
		local a = quad(b, { fur = rgb(120, 84, 56), belly = rgb(150, 112, 78), w = 2.1, h = 1.8, l = 3.2, leg = 0.8, head = 1.5, muzzle = rgb(206, 190, 170), ears = "round", earColor = rgb(94, 64, 44), tail = "thin", tailColor = rgb(190, 150, 130) })
		b.B(v3(0.44, 0.5, 0.12), a.head + v3(0, -0.6, -1.04), rgb(255, 150, 40))
		-- Touca de banho
		b.E(v3(1.6, 1, 1.6), a.head + v3(0, 0.5, 0.1), rgb(90, 200, 236))
		return b.rig
	end

	function D.teiu()
		local b = newBuilder("Teiu", 3)
		local a = quad(b, { fur = rgb(62, 66, 60), belly = rgb(214, 206, 170), w = 1.5, h = 1.1, l = 3.4, leg = 0.8, legW = 0.4, head = 1.2, snout = 1.1, iris = GOLD })
		stripes(b, a, rgb(220, 212, 170), { -0.5, -0.05, 0.4 }, 0.2)
		for i = 1, 4 do
			local w = 0.95 - i * 0.18
			b.E(v3(w, w, 1.3), v3(0, a.by - 0.05 * i, 1.4 + i * 0.85), if i % 2 == 0 then rgb(214, 206, 170) else rgb(62, 66, 60), limb("tail", v3(0, a.by, 1.4)))
		end
		b.E(v3(0.1, 0.06, 0.8), a.head + v3(0, -0.3, -1.3), rgb(230, 60, 90))
		-- Óculos de sol
		b.B(v3(1.1, 0.3, 0.14), a.head + v3(0, 0.2, -0.62), BLACK)
		b.rig.height = 3
		return b.rig
	end

	function D.arara()
		local b = newBuilder("Arara", 5)
		local a = bird(b, { body = rgb(30, 110, 214), belly = rgb(250, 196, 30), wing = rgb(24, 92, 190), tip = rgb(20, 66, 150), w = 1.5, h = 2.1, l = 1.9, head = 1.35, beak = BLACK, beakSize = v3(0.5, 0.8, 0.7), tailLen = 2.2, legs = rgb(70, 66, 70) })
		b.E(v3(1.1, 0.7, 0.5), a.head + v3(0, -0.05, -0.5), WHITE)
		-- Algema aberta na perna e mapa da fuga
		b.C(v3(0.16, 0.6, 0.6), v3(0.34, 0.5, 0), rgb(190, 194, 200), nil, v3(0, 0, 90), METAL)
		b.B(v3(1.1, 0.8, 0.08), v3(0, a.by - 0.3, -1.05), rgb(240, 226, 180), nil, v3(12, 0, 4))
		b.B(v3(0.5, 0.1, 0.1), v3(0.05, a.by - 0.3, -1.1), rgb(214, 40, 40), nil, v3(12, 0, 40))
		return b.rig
	end

	function D.lixeira()
		local b = newBuilder("Lixeira", 5)
		b.C(v3(2.6, 2.2, 2.2), v3(0, 2.4, 0), rgb(38, 130, 66), nil, v3(0, 0, 90))
		b.C(v3(0.2, 2.3, 2.3), v3(0, 1.5, 0), rgb(28, 98, 50), nil, v3(0, 0, 90))
		b.C(v3(0.3, 2.5, 2.5), v3(0, 4.1, 0.35), rgb(28, 98, 50), limb("jaw", v3(0, 3.8, 1.1)), v3(-20, 0, 90))
		b.B(v3(1.7, 0.4, 0.3), v3(0, 3.7, -0.9), WHITE)
		b.E(v3(0.9, 0.2, 1.4), v3(0, 3.7, -1.2), rgb(236, 90, 110))
		b.E(v3(0.7, 0.3, 0.5), v3(0.5, 3.95, 0.1), rgb(250, 214, 60))
		living(b, { eyeY = 3, eyeZ = -1.1, x = 0.55, arms = 1.2, armY = 2.9 })
		b.B(v3(0.7, 0.7, 0.1), v3(0, 1.75, -1.1), WHITE, nil, v3(0, 0, 45))
		b.rig.height = 5
		return b.rig
	end

	function D.robo()
		local b = newBuilder("Robo", 6)
		local steel = rgb(196, 204, 214)
		local a = biped(b, { body = steel, headColor = rgb(222, 228, 234), arms = rgb(120, 130, 142), legs = rgb(120, 130, 142), hands = rgb(47, 158, 65), square = true, w = 2, torso = 2.1, leg = 1.3, head = 1.8, eye = 0.001 })
		b.B(v3(1.5, 0.9, 0.12), a.head + v3(0, 0.05, -0.92), rgb(20, 30, 40))
		for _, s in ipairs({ -1, 1 }) do
			b.B(v3(0.34, 0.42, 0.1), a.head + v3(0.4 * s, 0.1, -0.98), rgb(90, 255, 150), nil, nil, NEON)
		end
		b.B(v3(0.5, 0.1, 0.1), a.head + v3(0, -0.25, -0.98), rgb(90, 255, 150), nil, nil, NEON)
		b.C(v3(0.8, 0.12, 0.12), a.head + v3(0, 1.25, 0), rgb(90, 96, 104), nil, v3(0, 0, 90))
		b.E(v3(0.4, 0.4, 0.4), a.head + v3(0, 1.7, 0), rgb(230, 40, 44), nil, nil, NEON)
		b.B(v3(1.2, 0.8, 0.1), v3(0, a.by, -0.74), rgb(47, 158, 65))
		b.B(v3(0.26, 0.26, 0.12), v3(-0.3, a.by + 0.12, -0.8), rgb(205, 25, 30))
		return b.rig
	end

	function D.macaco()
		local b = newBuilder("Macaco", 6)
		local fur = rgb(96, 66, 44)
		local a = biped(b, { body = fur, belly = rgb(206, 166, 120), arms = fur, hands = rgb(206, 166, 120), legs = fur, w = 1.7, torso = 1.9, leg = 1.1, head = 1.7, armW = 0.45, legW = 0.5 })
		b.E(v3(1.3, 1, 0.5), a.head + v3(0, -0.2, -0.68), rgb(226, 186, 140))
		eyes(b, 0.34, a.head.Y + 0.2, -0.86, 0.36)
		for _, s in ipairs({ -1, 1 }) do
			b.E(v3(0.6, 0.6, 0.2), a.head + v3(0.9 * s, 0.1, 0), rgb(206, 166, 120))
		end
		b.E(v3(1.3, 0.5, 1.3), a.head + v3(0, 0.75, 0.05), BLACK)
		b.E(v3(0.26, 0.26, 2.4), v3(0, 1.6, 1.4), fur, limb("tail", v3(0, 1.4, 0.4)), v3(40, 0, 0))
		-- Chaveiro
		b.C(v3(0.12, 1, 1), v3(-1.1, 1, -0.5), GOLD, nil, v3(0, 90, 0), METAL)
		b.B(v3(0.16, 0.9, 0.1), v3(-1.1, 0.4, -0.6), GOLD, nil, v3(0, 0, 12), METAL)
		return b.rig
	end

	function D.girafa()
		local b = newBuilder("Girafa", 10)
		local a = quad(b, { fur = rgb(246, 200, 104), belly = rgb(252, 230, 176), w = 1.9, h = 1.9, l = 3, leg = 3, legW = 0.46, neck = 3.4, head = 1.35, snout = 1.1, ears = "side", horns = rgb(120, 78, 44), hornSize = 0.5, hornOut = 4, tail = "tuft" })
		spots(b, a, rgb(178, 108, 48), 0.72, PATCHES)
		for i = 0, 3 do
			b.E(v3(1.06, 0.5, 0.6), v3(0, a.by + 1.6 + i * 0.85, -a.l * 0.5 - 0.05), rgb(178, 108, 48))
		end
		-- Binóculo pendurado
		b.C(v3(0.7, 0.4, 0.4), v3(-0.24, a.by + 1, -2.1), BLACK, nil, v3(0, 90, 0))
		b.C(v3(0.7, 0.4, 0.4), v3(0.24, a.by + 1, -2.1), BLACK, nil, v3(0, 90, 0))
		return b.rig
	end

	function D.zebra()
		local b = newBuilder("Zebra", 6)
		local a = quad(b, { fur = WHITE, w = 1.9, h = 1.9, l = 3.5, leg = 2, neck = 1, head = 1.5, snout = 1.2, muzzle = rgb(60, 56, 60), ears = "point", tail = "tuft", legs = rgb(236, 234, 228) })
		stripes(b, a, BLACK, { -0.7, -0.42, -0.14, 0.14, 0.42, 0.7 }, 0.4)
		for i = 0, 2 do
			b.E(v3(1.06, 0.26, 1.2), v3(0, a.by + 0.95 + i * 0.5, -1.72), BLACK)
		end
		b.B(v3(0.3, 1.8, 0.9), v3(0, a.head.Y + 0.1, -1.2), BLACK, nil, v3(-14, 0, 0))
		-- Placa de pare
		b.C(v3(0.14, 1.3, 1.3), v3(0, a.top + 1.2, 0.8), rgb(214, 36, 40), nil, v3(0, 90, 0))
		b.C(v3(1, 0.14, 0.14), v3(0, a.top + 0.3, 0.8), rgb(170, 174, 180), nil, v3(0, 0, 90))
		return b.rig
	end

	function D.leao()
		local b = newBuilder("Leao", 6)
		local a = quad(b, { fur = rgb(226, 166, 84), belly = rgb(244, 208, 146), w = 2.4, h = 2.2, l = 4, leg = 1.7, legW = 0.75, head = 2, tail = "tuft", tuft = rgb(120, 62, 28), iris = GOLD })
		local mane = rgb(146, 78, 34)
		b.E(v3(3.5, 3.5, 1.3), a.head + v3(0, 0, 0.55), mane)
		b.E(v3(3, 3, 1.8), a.head + v3(0, -0.2, 1.1), rgb(120, 62, 28))
		for _, s in ipairs({ -1, 1 }) do
			b.E(v3(0.6, 0.6, 0.3), a.head + v3(1 * s, 1.1, 0), rgb(226, 166, 84))
		end
		-- Camisa florida e chapéu de praia
		stripes(b, a, rgb(36, 160, 190), { -0.2 }, 2.4)
		spots(b, a, rgb(255, 120, 170), 0.6, { { 1, 0.5, -0.2 }, { -1, 0.4, 0 }, { 1, 0, 0.1 }, { -1, 0, -0.4 } })
		b.C(v3(0.16, 3, 3), a.head + v3(0, 1.45, 0.3), rgb(240, 218, 160), nil, v3(0, 0, 90))
		b.E(v3(1.7, 1.4, 1.7), a.head + v3(0, 1.6, 0.3), rgb(240, 218, 160))
		b.rig.height = a.head.Y + 2.6
		return b.rig
	end

	function D.hipopotamo()
		local b = newBuilder("Hipopotamo", 6)
		local gray = rgb(134, 122, 142)
		local a = quad(b, { fur = gray, belly = rgb(196, 164, 172), w = 3.4, h = 3, l = 4.6, leg = 1.2, legW = 1, head = 2.3, snout = 2, muzzle = rgb(164, 142, 156), ears = "round", tail = "stub" })
		b.E(v3(2.2, 1.5, 1.9), a.head + v3(0, -0.4, -1.3), rgb(164, 142, 156))
		for _, s in ipairs({ -1, 1 }) do
			b.E(v3(0.3, 0.3, 0.2), a.head + v3(0.5 * s, 0.1, -2.1), rgb(90, 74, 90))
			b.B(v3(0.3, 0.5, 0.3), a.head + v3(0.6 * s, -1.1, -1.9), WHITE)
		end
		-- Boia de piscina
		stripes(b, a, rgb(255, 84, 90), { 0.12 }, 1)
		b.E(v3(3.9, 3.5, 1.1), v3(0, a.by, 0.3), rgb(255, 84, 90))
		b.E(v3(3.96, 3.56, 0.4), v3(0, a.by, 0.3), WHITE)
		return b.rig
	end

	function D.vagao()
		local b = newBuilder("Vagao", 6)
		local blue = rgb(70, 110, 168)
		b.B(v3(3, 3.4, 8), v3(0, 3, 0), blue, nil, nil, Enum.Material.Metal)
		b.B(v3(2.6, 0.5, 7.8), v3(0, 4.9, 0), rgb(208, 214, 222))
		b.B(v3(3.06, 0.4, 8.04), v3(0, 2.2, 0), rgb(236, 240, 244))
		for i = -1, 1 do
			b.B(v3(3.1, 1.1, 1.7), v3(0, 3.7, i * 2.3), rgb(170, 250, 220), nil, nil, NEON)
		end
		b.B(v3(2.4, 1.2, 0.1), v3(0, 3.8, -4.02), rgb(20, 30, 40))
		for _, s in ipairs({ -1, 1 }) do
			b.E(v3(0.7, 0.8, 0.2), v3(0.6 * s, 3.85, -4.08), rgb(170, 250, 220), nil, nil, NEON)
			b.E(v3(0.6, 0.6, 0.3), v3(1 * s, 2.2, -4), rgb(255, 240, 170), nil, nil, NEON)
		end
		b.B(v3(1.6, 0.4, 0.12), v3(0, 2.9, -4.05), BLACK)
		for _, z in ipairs({ -2.8, -1.6, 1.6, 2.8 }) do
			wheel(b, 1.2, 0.65, z, 0.3)
		end
		b.rig.height = 5.6
		b.rig.hover = 0.5
		return b.rig
	end

	function D.dragao_plastico()
		local b = newBuilder("DragaoPlastico", 9)
		local green, light = rgb(60, 206, 96), rgb(250, 222, 70)
		local a = quad(b, { fur = green, belly = light, w = 2.8, h = 2.6, l = 4.4, leg = 2, legW = 0.9, neck = 1.8, head = 2.2, snout = 1.9, muzzle = green, horns = light, hornSize = 0.7, hornTilt = -30, iris = rgb(255, 120, 60), legs = rgb(44, 168, 78) })
		for _, s in ipairs({ -1, 1 }) do
			local w = limb("wing", v3(1.2 * s, a.top - 0.2, 0.2), 0, s)
			b.E(v3(0.3, 3.6, 3), v3(1.7 * s, a.top + 1.2, 0.6), rgb(255, 92, 92), w, v3(20, 0, -34 * s))
			b.E(v3(0.4, 4, 0.5), v3(1.7 * s, a.top + 1.4, -0.6), green, w, v3(10, 0, -34 * s))
			b.B(v3(0.26, 0.5, 0.26), a.head + v3(0.4 * s, -0.75, -1.6), WHITE)
		end
		for i = 1, 5 do
			local w = 1.7 - i * 0.26
			b.E(v3(w, w, 1.6), v3(0, a.by - 0.1 * i, 1.9 + i * 0.95), if i % 2 == 0 then light else green, limb("tail", v3(0, a.by, 2)))
		end
		for i = -2, 2 do
			b.E(v3(0.3, 1, 0.8), v3(0, a.top + 0.2 - math.abs(i) * 0.12, i * 0.85), light, nil, v3(-20, 0, 0))
		end
		-- Pino de encaixe, como brinquedo de montar
		for _, z in ipairs({ -0.9, 0, 0.9 }) do
			b.C(v3(0.3, 0.6, 0.6), v3(0.6, a.top + 0.05, z), rgb(44, 168, 78), nil, v3(0, 0, 90))
			b.C(v3(0.3, 0.6, 0.6), v3(-0.6, a.top + 0.05, z), rgb(44, 168, 78), nil, v3(0, 0, 90))
		end
		local flame = b.E(v3(0.8, 0.8, 1.6), a.head + v3(0, -0.45, -2.9), rgb(255, 150, 40), nil, nil, NEON)
		local fire = Instance.new("Fire")
		fire.Size = 4
		fire.Heat = 4
		fire.Parent = flame
		b.rig.height = a.head.Y + 2
		return b.rig
	end

	-- ===================== São Leopoldo =====================

	function D.cuco()
		local b = newBuilder("Cuco", 4)
		local a = bird(b, { body = rgb(96, 146, 196), belly = WHITE, wing = rgb(70, 112, 160), tip = rgb(50, 84, 126), head = 1.2 })
		-- Casinha do relógio nas costas
		b.B(v3(1.5, 1.3, 0.9), v3(0, a.top + 0.45, 0.8), rgb(128, 78, 42), nil, nil, Enum.Material.Wood)
		for _, s in ipairs({ -1, 1 }) do
			b.B(v3(1.3, 0.2, 1.1), v3(0.45 * s, a.top + 1.35, 0.8), rgb(92, 52, 28), nil, v3(0, 0, -38 * s))
		end
		b.C(v3(0.1, 0.9, 0.9), v3(0, a.top + 0.45, 1.27), WHITE, nil, v3(0, 90, 0))
		b.B(v3(0.08, 0.4, 0.06), v3(0, a.top + 0.6, 1.34), BLACK)
		b.rig.height = a.top + 1.9
		return b.rig
	end

	function D.pretzel()
		local b = newBuilder("Pretzel", 5)
		local dough = rgb(178, 98, 40)
		for i = 0, 13 do
			local t = i / 14 * 2 * math.pi
			b.E(v3(0.85, 0.85, 0.75), v3(math.cos(t) * 1.5, 2.9 + math.sin(t) * 1.25, 0), dough)
		end
		for _, s in ipairs({ -1, 1 }) do
			b.E(v3(0.65, 2.3, 0.65), v3(0.42 * s, 2.7, -0.12 * s), rgb(194, 112, 50), nil, v3(0, 0, 34 * s))
			for _, p in ipairs({ { 1.4, 3.4 }, { 1.45, 2.4 }, { 0.8, 4 } }) do
				b.B(v3(0.16, 0.16, 0.16), v3(p[1] * s, p[2], -0.42), WHITE)
			end
		end
		living(b, { eyeY = 3.6, eyeZ = -0.45, eyeX = 0.34, eye = 0.5, leg = 1.5, x = 0.6 })
		b.rig.height = 4.7
		return b.rig
	end

	function D.salsicha()
		local b = newBuilder("Salsicha", 3.6)
		local a = quad(b, { fur = rgb(142, 74, 36), belly = rgb(204, 132, 74), w = 1.4, h = 1.3, l = 6, leg = 0.8, legW = 0.42, head = 1.4, snout = 1.1, ears = "flop", earColor = rgb(98, 48, 24), tail = "thin" })
		-- Roupinha com faixa amarela, como um cachorro-quente
		b.E(v3(1.7, 1.2, 4.2), v3(0, a.by - 0.25, 0.1), rgb(232, 186, 112))
		b.E(v3(0.24, 0.3, 3.6), v3(0, a.top - 0.02, 0.1), rgb(252, 204, 40))
		return b.rig
	end

	function D.pato()
		local b = newBuilder("Pato", 4)
		local a = bird(b, { body = rgb(126, 100, 76), belly = rgb(214, 204, 188), headColor = rgb(28, 120, 74), wing = rgb(104, 82, 62), tip = rgb(56, 96, 190), beak = rgb(250, 190, 50), beakSize = v3(0.6, 0.24, 0.9), w = 1.8, l = 2.9, leg = 0.8, neck = 0.4, legs = rgb(255, 140, 40) })
		b.E(v3(0.9, 0.22, 0.9), a.head + v3(0, -0.62, 0), WHITE)
		-- Remo
		local oar = limb("arm", v3(1.1, a.by, 0))
		b.C(v3(3.4, 0.16, 0.16), v3(1.25, a.by, 0), rgb(176, 120, 66), oar, v3(0, 90, 24))
		b.B(v3(0.14, 0.7, 1), v3(1.25, a.by - 0.75, 1.7), rgb(214, 60, 50), oar, v3(24, 0, 0))
		return b.rig
	end

	function D.dourado()
		local b = newBuilder("Dourado", 4)
		local gold = rgb(246, 178, 34)
		local sway = limb("tail", v3(0, 2, 0.6))
		b.E(v3(1.4, 2.2, 4.4), v3(0, 2, 0), gold, nil, nil, METAL)
		b.E(v3(1.2, 1.2, 3.4), v3(0, 1.6, -0.2), rgb(255, 222, 120))
		b.E(v3(1.2, 1.5, 1.5), v3(0, 2, -1.7), rgb(226, 146, 24))
		for _, s in ipairs({ -1, 1 }) do
			b.E(v3(0.3, 1.5, 1.1), v3(0, 2 + 0.55 * s, 2.6), rgb(232, 70, 40), sway, v3(-34 * s, 0, 0))
			b.E(v3(0.16, 0.6, 1.2), v3(0.75 * s, 1.6, -0.6), rgb(232, 70, 40), limb("wing", v3(0.6 * s, 1.8, -0.6), 0, s))
		end
		b.E(v3(0.2, 1, 1.6), v3(0, 3.1, 0.2), rgb(232, 70, 40), nil, v3(-10, 0, 0))
		eyes(b, 0.52, 2.35, -1.85, 0.44)
		b.B(v3(0.7, 0.12, 0.2), v3(0, 1.6, -2.4), BLACK)
		b.rig.height = 4
		b.rig.hover = 1.2
		return b.rig
	end

	function D.tartaruga()
		local b = newBuilder("Tartaruga", 4)
		local skin = rgb(110, 164, 82)
		b.E(v3(3, 2, 3.5), v3(0, 2, 0), rgb(98, 70, 40))
		b.E(v3(3.1, 0.7, 3.6), v3(0, 1.6, 0), rgb(222, 192, 120))
		for _, p in ipairs({ { 0, 2.9, 0, 1.3 }, { 0.85, 2.55, -0.8, 1 }, { -0.85, 2.55, -0.8, 1 }, { 0.85, 2.55, 0.8, 1 }, { -0.85, 2.55, 0.8, 1 } }) do
			b.E(v3(p[4], 0.4, p[4]), v3(p[1], p[2], p[3]), rgb(140, 104, 58), nil, v3(0, 0, -p[1] * 24))
		end
		b.E(v3(0.8, 0.8, 1.2), v3(0, 2, -1.8), skin)
		b.E(v3(1.3, 1.2, 1.3), v3(0, 2.5, -2.5), skin)
		eyes(b, 0.36, 2.75, -2.95, 0.36)
		-- Capacete
		b.E(v3(1.4, 0.8, 1.4), v3(0, 3, -2.45), rgb(236, 56, 60))
		for _, z in ipairs({ -1.1, 1.1 }) do
			for _, s in ipairs({ -1, 1 }) do
				b.B(v3(0.6, 0.8, 0.6), v3(1.05 * s, 1, z), skin)
				b.B(v3(0.5, 0.3, 1.3), v3(1.05 * s, 0.6, z - 0.1), rgb(240, 240, 244))
			end
			for _, dz in ipairs({ -0.45, 0.35 }) do
				wheel(b, 1.05, 0.24, z + dz, 0.34, rgb(255, 170, 40), rgb(250, 240, 220))
			end
		end
		b.rig.height = 3.8
		return b.rig
	end

	function D.garca()
		local b = newBuilder("Garca", 7)
		local a = bird(b, { body = WHITE, w = 1.3, h = 1.4, l = 2.5, leg = 2.9, neck = 2, head = 0.95, beak = rgb(250, 190, 50), beakSize = v3(0.22, 0.22, 1.4), legs = rgb(60, 58, 60), wing = rgb(236, 238, 240) })
		-- Cartola e gravata-borboleta
		b.C(v3(0.1, 1.3, 1.3), a.head + v3(0, 0.48, 0), BLACK, nil, v3(0, 0, 90))
		b.C(v3(0.9, 0.85, 0.85), a.head + v3(0, 0.9, 0), BLACK, nil, v3(0, 0, 90))
		for _, s in ipairs({ -1, 1 }) do
			b.E(v3(0.5, 0.36, 0.2), a.head + v3(0.25 * s, -0.95, -0.4), rgb(206, 34, 48))
		end
		b.rig.height = a.head.Y + 1.5
		return b.rig
	end

	function D.cuca()
		local b = newBuilder("Cuca", 4)
		b.B(v3(3, 1.2, 2), v3(0, 1.9, 0), rgb(226, 176, 104))
		b.B(v3(3.04, 0.3, 2.04), v3(0, 1.35, 0), rgb(186, 126, 62))
		b.E(v3(3, 0.7, 2), v3(0, 2.5, 0), rgb(244, 214, 156))
		for i, p in ipairs({ { -1, 0.4 }, { -0.4, -0.4 }, { 0.2, 0.5 }, { 0.8, -0.2 }, { 1.1, 0.5 }, { -1.1, -0.4 }, { 0.4, 0 } }) do
			b.E(v3(0.5, 0.5, 0.5), v3(p[1], 2.8, p[2]), if i % 2 == 0 then rgb(96, 40, 120) else rgb(122, 52, 146))
		end
		living(b, { eyeY = 2.1, eyeZ = -1.02, x = 0.8, arms = 1.5, armY = 2.1 })
		b.rig.height = 3.4
		return b.rig
	end

	function D.ourico()
		local b = newBuilder("Ourico", 4)
		local a = quad(b, { fur = rgb(120, 88, 62), belly = rgb(222, 192, 150), w = 2, h = 1.8, l = 2.8, leg = 0.8, head = 1.4, headColor = rgb(222, 192, 150), snout = 0.9, ears = "round" })
		for ring = 0, 3 do
			for i = -2, 2 do
				local ang = i * 32
				local x = math.sin(math.rad(ang)) * 1
				b.E(v3(0.24, 1.3, 0.24), v3(x, a.by + 0.5 + math.cos(math.rad(ang)) * 0.75, -0.7 + ring * 0.6), if (i + ring) % 2 == 0 then rgb(66, 46, 34) else rgb(236, 220, 190), nil, v3(30, 0, -ang))
			end
		end
		-- Capelo de formatura
		b.B(v3(1.7, 0.14, 1.7), a.head + v3(0, 0.78, 0), BLACK, nil, v3(0, 45, 0))
		b.C(v3(0.4, 1.1, 1.1), a.head + v3(0, 0.6, 0), BLACK, nil, v3(0, 0, 90))
		b.B(v3(0.1, 0.8, 0.1), a.head + v3(0.8, 0.4, -0.3), GOLD)
		b.rig.height = 4
		return b.rig
	end

	function D.lontra()
		local b = newBuilder("Lontra", 4)
		local fur = rgb(112, 76, 50)
		-- Prancha
		b.E(v3(1.8, 0.3, 6), v3(0, 0.6, 0), rgb(250, 230, 120))
		b.E(v3(0.4, 0.34, 5.6), v3(0, 0.62, 0), rgb(230, 70, 90))
		b.E(v3(0.16, 1, 0.8), v3(0, 0.2, 2.2), rgb(40, 60, 90), nil, v3(-20, 0, 0))
		b.E(v3(1.5, 1.4, 2.8), v3(0, 2.1, 0.5), fur)
		b.E(v3(1.2, 1, 2.2), v3(0, 1.9, 0.2), rgb(214, 182, 140))
		b.E(v3(1.4, 1.3, 1.4), v3(0, 3.2, -1), fur)
		b.E(v3(0.9, 0.6, 0.7), v3(0, 2.95, -1.6), rgb(214, 182, 140))
		b.E(v3(0.34, 0.26, 0.24), v3(0, 3.1, -1.95), BLACK)
		eyes(b, 0.38, 3.4, -1.5, 0.34)
		for _, s in ipairs({ -1, 1 }) do
			b.E(v3(0.4, 0.4, 0.16), v3(0.62 * s, 3.65, -0.9), fur)
			b.E(v3(0.4, 1.2, 0.4), v3(0.85 * s, 1.5, -0.5), fur, nil, v3(0, 0, 30 * s))
			b.E(v3(0.5, 0.9, 0.6), v3(0.5 * s, 1.1, 1.2), fur)
		end
		b.E(v3(0.6, 0.5, 2.2), v3(0, 1.9, 2.6), fur, limb("tail", v3(0, 1.9, 1.7)))
		b.E(v3(1.44, 0.24, 1.44), v3(0, 3.62, -1), rgb(230, 70, 90))
		b.rig.height = 4
		b.rig.hover = 0.6
		return b.rig
	end

	function D.javali()
		local b = newBuilder("Javali", 5)
		local a = quad(b, { fur = rgb(76, 62, 56), w = 2.6, h = 2.5, l = 4.2, leg = 1.2, legW = 0.6, head = 2, snout = 1.6, muzzle = rgb(120, 92, 82), nose = rgb(190, 130, 126), ears = "point", tail = "thin" })
		for i = 0, 5 do
			b.E(v3(0.3, 1, 0.7), v3(0, a.top + 0.15, -1.6 + i * 0.6), rgb(40, 32, 30), nil, v3(-26, 0, 0))
		end
		for _, s in ipairs({ -1, 1 }) do
			b.E(v3(0.26, 1, 0.26), a.head + v3(0.62 * s, -0.3, -1.4), WHITE, nil, v3(-20, 0, -14 * s))
			-- Placas de aço
			b.E(v3(0.5, 1.7, 2.6), v3(1.15 * s, a.by, 0.3), rgb(150, 158, 170), nil, nil, METAL)
			for _, z in ipairs({ -0.5, 0.3, 1.1 }) do
				b.E(v3(0.2, 0.2, 0.2), v3(1.42 * s, a.by + 0.2, z), GOLD, nil, nil, METAL)
			end
		end
		b.B(v3(1.4, 0.9, 0.3), a.head + v3(0, 0.6, -0.75), rgb(150, 158, 170), nil, v3(24, 0, 0), METAL)
		return b.rig
	end

	function D.gaita()
		local b = newBuilder("Gaita", 5)
		local red = rgb(196, 30, 40)
		for i = 0, 6 do
			b.B(v3(0.26, 2.2, 1.5), v3(-0.9 + i * 0.3, 2.8, 0), if i % 2 == 0 then rgb(30, 30, 36) else rgb(226, 220, 206), limb("bellows", v3(0, 2.8, 0), 0, (i - 3) / 3))
		end
		for _, s in ipairs({ -1, 1 }) do
			local side = limb("bellows", v3(0, 2.8, 0), 0, s * 1.3)
			b.B(v3(0.8, 2.6, 1.8), v3(1.4 * s, 2.8, 0), red, side)
			b.B(v3(0.84, 0.2, 1.84), v3(1.4 * s, 4, 0), GOLD, side)
			b.B(v3(0.84, 0.2, 1.84), v3(1.4 * s, 1.6, 0), GOLD, side)
			for i = 0, 4 do
				if s > 0 then
					b.B(v3(0.4, 0.34, 0.2), v3(1.9, 2 + i * 0.4, -0.6), WHITE, side)
				else
					b.E(v3(0.2, 0.2, 0.2), v3(-1.82, 2 + i * 0.4, -0.5), WHITE, side)
				end
			end
		end
		living(b, { eyeY = 3.3, eyeZ = -0.82, eyeX = 0.4, x = 0.7, leg = 1.5 })
		b.rig.height = 4.4
		return b.rig
	end

	function D.cavalo_fantasma()
		local b = newBuilder("CavaloFantasma", 8)
		local pale, glow = rgb(196, 226, 240), rgb(120, 220, 255)
		local a = quad(b, { fur = pale, w = 2, h = 2.1, l = 4.2, leg = 2.6, legW = 0.55, neck = 1.6, head = 1.6, snout = 1.7, ears = "point", iris = glow, legs = rgb(150, 200, 226) })
		for i = 0, 4 do
			b.E(v3(0.4, 1.3, 1), v3(0, a.head.Y + 0.6 - i * 0.75, -2 + i * 0.32), glow, limb("cape", v3(0, a.head.Y - i * 0.7, -2)), v3(-30, 0, 0), NEON)
		end
		b.E(v3(0.7, 0.8, 2.8), v3(0, a.by + 0.2, 3), glow, limb("tail", v3(0, a.by + 0.4, 2)), v3(20, 0, 0), NEON)
		for _, x in ipairs({ -1, 1 }) do
			for _, z in ipairs({ -1.26, 1.34 }) do
				b.E(v3(0.9, 0.5, 0.9), v3(0.64 * x, 0.2, z), glow, nil, nil, NEON)
			end
		end
		for _, part in ipairs(b.rig.parts) do
			part.Transparency = math.max(part.Transparency, 0.25)
		end
		b.rig.hover = 0.8
		b.rig.height = a.head.Y + 1.6
		return b.rig
	end

	function D.urso()
		local b = newBuilder("Urso", 8)
		local fur = rgb(120, 78, 48)
		local a = biped(b, { body = fur, belly = WHITE, arms = fur, legs = fur, hands = rgb(90, 56, 34), w = 3, torso = 3.4, leg = 1.6, head = 2.4, armW = 1, legW = 1.1 })
		b.E(v3(1.2, 0.9, 0.9), a.head + v3(0, -0.35, -1.05), rgb(196, 150, 104))
		b.E(v3(0.5, 0.36, 0.3), a.head + v3(0, -0.12, -1.5), BLACK)
		for _, s in ipairs({ -1, 1 }) do
			b.E(v3(0.8, 0.8, 0.4), a.head + v3(0.95 * s, 0.8, 0), fur)
		end
		-- Chapéu de cozinheiro e pão debaixo do braço
		b.C(v3(0.7, 1.7, 1.7), a.head + v3(0, 1.25, 0), WHITE, nil, v3(0, 0, 90))
		b.E(v3(2.4, 1.4, 2.4), a.head + v3(0, 2, 0), WHITE)
		b.E(v3(0.7, 0.7, 3.2), v3(1.75, a.by - 0.6, -0.4), rgb(214, 146, 70))
		b.B(v3(0.24, 0.8, 0.1), v3(0, a.by + 0.6, -1.3), rgb(214, 40, 48))
		b.rig.height = a.head.Y + 2.8
		b.rig.stride = 6
		return b.rig
	end

	function D.locomotiva()
		local b = newBuilder("Locomotiva", 7)
		local dark, red = rgb(40, 44, 52), rgb(190, 36, 40)
		b.C(v3(5, 2.6, 2.6), v3(0, 3, -1), dark, nil, v3(0, 90, 0), METAL)
		for _, z in ipairs({ -2.8, -1.2, 0.4 }) do
			b.C(v3(0.26, 2.72, 2.72), v3(0, 3, z), GOLD, nil, v3(0, 90, 0), METAL)
		end
		b.B(v3(3, 3.4, 2.4), v3(0, 3.5, 2.4), red)
		b.B(v3(3.5, 0.3, 3), v3(0, 5.35, 2.4), dark)
		b.B(v3(3.06, 1.1, 1.2), v3(0, 4.2, 2.4), rgb(255, 226, 140), nil, nil, NEON)
		b.B(v3(2.9, 0.5, 7), v3(0, 1.5, 0.2), red)
		b.C(v3(1.5, 0.8, 0.8), v3(0, 4.9, -2.6), dark, nil, v3(0, 0, 90), METAL)
		b.C(v3(0.4, 1.3, 1.3), v3(0, 5.7, -2.6), GOLD, nil, v3(0, 0, 90), METAL)
		b.E(v3(0.9, 0.9, 0.9), v3(0, 4.5, -0.6), GOLD, nil, nil, METAL)
		-- Rosto na caldeira
		b.C(v3(0.2, 2.3, 2.3), v3(0, 3, -3.6), rgb(110, 116, 126), nil, v3(0, 90, 0), METAL)
		eyes(b, 0.55, 3.4, -3.72, 0.74)
		b.B(v3(1.2, 0.2, 0.14), v3(0, 2.4, -3.74), BLACK)
		b.B(v3(2.8, 0.9, 0.7), v3(0, 0.9, -3.8), red, nil, v3(-30, 0, 0))
		for _, z in ipairs({ -2.2, -0.4, 1.4 }) do
			wheel(b, 1.45, 0.95, z, 0.34, rgb(60, 62, 70), red)
		end
		local smoke = Instance.new("Smoke")
		smoke.Size = 1.2
		smoke.RiseVelocity = 7
		smoke.Opacity = 0.25
		smoke.Parent = b.rig.parts[10]
		b.rig.height = 6.2
		return b.rig
	end

	function D.dragao_sinos()
		local b = newBuilder("SerpenteDoSinos", 7)
		serpent(b, { main = rgb(24, 116, 168), alt = rgb(34, 146, 176), light = rgb(166, 236, 226), eye = rgb(255, 236, 120), horn = rgb(236, 226, 190), fin = rgb(70, 230, 220), finMat = NEON, whisker = rgb(236, 226, 190) })
		return b.rig
	end

	-- ===================== Portão =====================

	function D.ovelha()
		local b = newBuilder("Ovelha", 5)
		local wool = rgb(246, 242, 230)
		local a = quad(b, { fur = wool, w = 2.4, h = 2.2, l = 3.4, leg = 1.2, legs = rgb(60, 54, 54), head = 1.4, headColor = rgb(70, 62, 62), muzzle = rgb(84, 74, 74), ears = "side", earColor = rgb(70, 62, 62) })
		for i, p in ipairs({ { 0.8, 0.7, -1 }, { -0.8, 0.8, -0.6 }, { 0.6, 1, 0.3 }, { -0.7, 0.9, 0.8 }, { 0.9, 0.4, 1 }, { -1.1, 0.1, 0 }, { 1.1, 0, 0 }, { 0, 1.1, -0.4 }, { 0, 0.9, 1.3 } }) do
			b.E(v3(1.3, 1.2, 1.3), v3(p[1], a.by + p[2] * 0.8, p[3]), if i % 2 == 0 then wool else rgb(232, 226, 210))
		end
		for _, p in ipairs({ { 0, 0.7, 0 }, { 0.4, 0.95, 0.2 }, { -0.4, 0.9, 0.1 }, { 0.1, 1.3, 0.1 } }) do
			b.E(v3(0.9, 0.9, 0.9), a.head + v3(p[1], p[2], p[3]), wool)
		end
		b.B(v3(1, 0.24, 0.1), a.head + v3(0.3, 1.25, -0.35), rgb(236, 90, 150), nil, v3(0, 0, 30))
		b.rig.height = a.head.Y + 1.6
		return b.rig
	end

	function D.porco()
		local b = newBuilder("Porco", 4)
		local pink = rgb(242, 160, 166)
		local a = quad(b, { fur = pink, w = 2.6, h = 2.3, l = 3.6, leg = 0.9, legW = 0.6, legs = rgb(110, 74, 48), head = 1.9, muzzle = rgb(252, 186, 190), nose = rgb(222, 120, 132), ears = "flop", earColor = rgb(226, 134, 144), tail = "stub" })
		b.C(v3(0.3, 0.9, 0.9), a.head + v3(0, -0.28, -1.36), rgb(226, 134, 144), nil, v3(0, 90, 0))
		for _, s in ipairs({ -1, 1 }) do
			b.E(v3(0.16, 0.26, 0.1), a.head + v3(0.18 * s, -0.28, -1.53), rgb(130, 60, 70))
		end
		b.E(v3(2.5, 1.2, 3.5), v3(0, a.by - 0.62, 0), rgb(110, 74, 48))
		spots(b, a, rgb(110, 74, 48), 0.6, { { 1, 0.4, -0.4 }, { -1, 0.3, 0.3 }, { 1, 0.2, 0.5 } })
		return b.rig
	end

	function D.galo()
		local b = newBuilder("Galo", 5)
		local a = bird(b, { body = rgb(176, 62, 26), belly = rgb(40, 60, 44), neckColor = rgb(246, 172, 40), headColor = rgb(246, 172, 40), wing = rgb(150, 48, 22), tip = rgb(24, 90, 76), w = 1.8, h = 1.9, l = 2.5, neck = 0.8, leg = 1.2, tail = false })
		comb(b, a, 0.8)
		for i = -2, 2 do
			b.E(v3(0.3, 2.4, 0.7), v3(i * 0.2, a.by + 1.2 - math.abs(i) * 0.15, 1.7), if i % 2 == 0 then rgb(20, 96, 84) else rgb(30, 50, 110), limb("tail", v3(0, a.by, 1)), v3(36 + i * 8, 0, 0))
		end
		-- Despertador no pescoço
		b.C(v3(0.4, 1.1, 1.1), v3(0, a.by + 0.4, -1.45), rgb(222, 40, 48), nil, v3(0, 90, 0))
		b.C(v3(0.44, 0.84, 0.84), v3(0, a.by + 0.4, -1.45), WHITE, nil, v3(0, 90, 0))
		b.B(v3(0.08, 0.34, 0.06), v3(0, a.by + 0.52, -1.69), BLACK)
		return b.rig
	end

	function D.bergamota()
		local b = newBuilder("Bergamota", 4)
		b.E(v3(2.9, 2.5, 2.9), v3(0, 2.3, 0), rgb(255, 146, 30))
		b.E(v3(1.2, 0.5, 1.2), v3(0, 3.5, 0), rgb(240, 124, 20))
		b.C(v3(0.5, 0.2, 0.2), v3(0, 3.9, 0), rgb(96, 70, 40), nil, v3(0, 0, 90))
		b.E(v3(1.3, 0.16, 0.7), v3(0.7, 4, 0), rgb(66, 150, 60), nil, v3(0, 20, 16))
		b.E(v3(1.1, 0.16, 0.6), v3(-0.6, 3.95, 0.2), rgb(84, 172, 72), nil, v3(0, -30, -14))
		living(b, { eyeY = 2.6, eyeZ = -1.36, x = 0.6, arms = 1.4, armY = 2.4 })
		b.rig.height = 4.3
		b.rig.stride = 11
		return b.rig
	end

	function D.vaca()
		local b = newBuilder("Vaca", 6)
		local a = quad(b, { fur = WHITE, w = 2.6, h = 2.4, l = 4.4, leg = 1.7, legW = 0.6, head = 1.8, snout = 1, muzzle = rgb(244, 176, 178), nose = rgb(210, 120, 130), ears = "side", earColor = BLACK, horns = rgb(196, 178, 140), hornSize = 0.34, hornOut = 52, hornX = 0.4, tail = "tuft" })
		spots(b, a, BLACK, 1.25, PATCHES)
		b.E(v3(1.2, 0.7, 1), v3(0, a.by - 1.1, 0.9), rgb(244, 176, 178))
		b.C(v3(0.5, 0.7, 0.7), a.head + v3(0, -1.15, 0.1), GOLD, nil, v3(0, 0, 90), METAL)
		-- Óculos de quem dá conselho
		for _, s in ipairs({ -1, 1 }) do
			b.C(v3(0.08, 0.8, 0.8), a.head + v3(0.46 * s, 0.26, -0.98), rgb(60, 40, 40), nil, v3(0, 90, 0))
			b.C(v3(0.1, 0.64, 0.64), a.head + v3(0.46 * s, 0.26, -1), WHITE, nil, v3(0, 90, 0))
			b.E(v3(0.24, 0.28, 0.1), a.head + v3(0.46 * s, 0.26, -1.08), BLACK)
		end
		return b.rig
	end

	function D.tatu()
		local b = newBuilder("Tatu", 3.6)
		local shell = rgb(168, 132, 104)
		local a = quad(b, { fur = shell, belly = rgb(226, 196, 166), w = 2.1, h = 1.9, l = 3.2, leg = 0.7, head = 1.2, headColor = rgb(196, 158, 126), snout = 1.3, ears = "point", earColor = rgb(214, 170, 140), tail = "thin" })
		stripes(b, a, rgb(122, 92, 70), { -0.5, -0.25, 0, 0.25, 0.5 }, 0.16)
		-- Capacete com lanterna
		b.E(v3(1.4, 0.9, 1.4), a.head + v3(0, 0.45, 0.1), rgb(255, 200, 40))
		b.C(v3(0.3, 0.44, 0.44), a.head + v3(0, 0.5, -0.65), rgb(255, 250, 210), nil, v3(0, 90, 0), NEON)
		return b.rig
	end

	function D.bota()
		local b = newBuilder("Bota", 5)
		local leather = rgb(122, 68, 34)
		b.C(v3(2.8, 1.7, 1.7), v3(0, 3.1, 0.5), leather, nil, v3(0, 0, 90), Enum.Material.Leather)
		b.E(v3(1.7, 1.4, 3), v3(0, 1.7, -0.5), leather)
		b.B(v3(1.7, 0.3, 3.1), v3(0, 1.1, -0.4), rgb(60, 36, 22))
		b.B(v3(1.5, 0.6, 0.9), v3(0, 0.9, 0.8), rgb(60, 36, 22))
		b.C(v3(0.3, 1.9, 1.9), v3(0, 4.4, 0.5), rgb(176, 112, 62), nil, v3(0, 0, 90))
		b.C(v3(0.2, 1.4, 1.4), v3(0, 4.5, 0.5), BLACK, nil, v3(0, 0, 90))
		-- Espora
		b.C(v3(0.1, 0.8, 0.8), v3(0, 1.6, 1.7), rgb(220, 222, 228), limb("wheel", v3(0, 1.6, 1.7)), nil, METAL)
		b.B(v3(0.12, 0.9, 0.14), v3(0, 1.6, 1.7), GOLD, limb("wheel", v3(0, 1.6, 1.7)), nil, METAL)
		living(b, { eyeY = 3.5, eyeZ = -0.36, eyeX = 0.36, x = 0.5, leg = 0.95, color = rgb(60, 36, 22), shoes = rgb(60, 36, 22) })
		b.rig.height = 4.9
		return b.rig
	end

	function D.cabrito()
		local b = newBuilder("Cabrito", 5)
		local a = quad(b, { fur = rgb(236, 226, 210), w = 1.6, h = 1.6, l = 2.9, leg = 1.7, legW = 0.4, neck = 0.5, head = 1.3, snout = 0.9, ears = "side", horns = rgb(110, 86, 62), hornSize = 0.75, hornTilt = 30, hornOut = 8, tail = "stub", legs = rgb(120, 90, 64) })
		b.E(v3(0.3, 0.8, 0.3), a.head + v3(0, -0.8, -0.7), rgb(250, 246, 236))
		stripes(b, a, rgb(120, 90, 64), { 0.35 }, 0.9)
		-- Corda de escalada
		b.E(v3(1.72, 1.72, 0.3), v3(0, a.by, -0.4), rgb(240, 80, 40))
		b.E(v3(1.72, 1.72, 0.3), v3(0, a.by, 0), rgb(40, 140, 230))
		return b.rig
	end

	function D.seriema()
		local b = newBuilder("Seriema", 7)
		local a = bird(b, { body = rgb(172, 152, 126), belly = rgb(214, 200, 178), w = 1.4, h = 1.6, l = 2.6, leg = 2.7, neck = 1.5, head = 1, beak = rgb(226, 70, 40), beakSize = v3(0.3, 0.32, 0.8), legs = rgb(226, 90, 60), tip = rgb(90, 76, 62), tailLen = 1.7 })
		for i = -1, 1 do
			b.E(v3(0.1, 0.8, 0.14), a.head + v3(i * 0.16, 0.7, -0.4), rgb(120, 100, 80), nil, v3(24, 0, -i * 16))
		end
		-- Quepe e radar de velocidade
		b.C(v3(0.3, 1.2, 1.2), a.head + v3(0, 0.5, 0), rgb(30, 50, 100), nil, v3(0, 0, 90))
		b.B(v3(1, 0.1, 0.5), a.head + v3(0, 0.4, -0.7), BLACK)
		b.B(v3(0.6, 0.6, 1), v3(0.95, a.by + 0.2, -1.1), rgb(40, 44, 50))
		b.C(v3(0.2, 0.5, 0.5), v3(0.95, a.by + 0.2, -1.65), rgb(255, 80, 60), nil, v3(0, 90, 0), NEON)
		b.rig.height = a.head.Y + 1.2
		return b.rig
	end

	function D.espantalho()
		local b = newBuilder("Espantalho", 7)
		local straw = rgb(230, 192, 96)
		local a = biped(b, { body = rgb(176, 52, 46), headColor = rgb(224, 190, 134), arms = rgb(176, 52, 46), hands = straw, legs = rgb(66, 92, 140), feet = straw, w = 1.8, torso = 2.4, leg = 2, head = 1.7, armW = 0.6, legW = 0.6 })
		for i = -1, 1 do
			b.B(v3(1.84, 0.14, 1.36), v3(0, a.by + i * 0.7, 0), rgb(240, 200, 90))
		end
		b.B(v3(1, 0.1, 0.1), a.head + v3(0, -0.36, -0.78), BLACK)
		b.E(v3(0.3, 0.3, 0.5), a.head + v3(0, -0.08, -0.9), rgb(236, 120, 40))
		-- Chapéu de palha e corvo
		b.C(v3(0.16, 2.8, 2.8), a.head + v3(0, 0.62, 0), straw, nil, v3(0, 0, 90))
		b.E(v3(1.5, 1.6, 1.5), a.head + v3(0, 0.9, 0), straw)
		b.E(v3(0.6, 0.6, 0.9), v3(1.2, a.top + 0.5, 0), BLACK)
		b.E(v3(0.5, 0.5, 0.5), v3(1.2, a.top + 0.95, -0.35), BLACK)
		b.E(v3(0.14, 0.14, 0.4), v3(1.2, a.top + 0.92, -0.7), GOLD)
		for _, s in ipairs({ -1, 1 }) do
			b.E(v3(0.7, 0.4, 0.7), v3(0.5 * s, a.top + 0.05, -0.2), straw)
		end
		b.rig.height = a.head.Y + 1.7
		return b.rig
	end

	function D.trator()
		local b = newBuilder("Trator", 6)
		local red = rgb(206, 44, 38)
		b.B(v3(1.7, 1.5, 3), v3(0, 2.4, -1.5), red)
		b.B(v3(1.3, 0.2, 2.8), v3(0, 3.2, -1.5), rgb(168, 32, 30))
		b.B(v3(2.2, 0.8, 2), v3(0, 2, 1), rgb(60, 62, 68))
		b.B(v3(1.2, 0.4, 1), v3(0, 2.7, 1.2), BLACK)
		b.B(v3(1.2, 1, 0.3), v3(0, 3.3, 1.7), BLACK)
		for _, x in ipairs({ -1, 1 }) do
			for _, z in ipairs({ 0.2, 1.9 }) do
				b.B(v3(0.16, 2.6, 0.16), v3(x, 4, z), rgb(60, 62, 68))
			end
		end
		b.B(v3(2.6, 0.2, 2.6), v3(0, 5.3, 1), red)
		b.C(v3(1.6, 0.3, 0.3), v3(0.5, 4, -1.4), rgb(90, 92, 98), nil, v3(0, 0, 90), METAL)
		-- Focinho com grade e dentes
		b.B(v3(1.4, 1, 0.14), v3(0, 2.2, -3.02), BLACK)
		for i = -2, 2 do
			b.B(v3(0.2, 0.44, 0.1), v3(i * 0.28, 2, -3.1), WHITE)
		end
		eyes(b, 0.46, 3, -3.02, 0.62, rgb(255, 230, 110))
		wheel(b, 1.45, 1.5, 1.2, 0.8, rgb(36, 36, 40), rgb(250, 200, 40))
		wheel(b, 1.05, 0.85, -2.2, 0.5, rgb(36, 36, 40), rgb(250, 200, 40))
		b.rig.height = 5.4
		return b.rig
	end

	function D.guara()
		local b = newBuilder("Guara", 7)
		local a = quad(b, { fur = rgb(206, 96, 42), belly = rgb(224, 130, 72), w = 1.6, h = 1.6, l = 3.2, leg = 3.1, legW = 0.38, legs = BLACK, neck = 0.6, head = 1.5, snout = 1.3, muzzle = rgb(60, 44, 40), ears = "point", tail = "bush", tailColor = WHITE, iris = GOLD })
		b.E(v3(0.7, 1.2, 1.4), v3(0, a.top + 0.3, -1.2), BLACK, nil, v3(-20, 0, 0))
		b.E(v3(0.9, 1.1, 0.5), v3(0, a.by + 0.4, -1.75), WHITE)
		return b.rig
	end

	function D.touro()
		local b = newBuilder("Touro", 7)
		local steel = rgb(120, 60, 40)
		local a = quad(b, { fur = steel, mat = METAL, w = 3, h = 2.8, l = 4.6, leg = 1.8, legW = 0.8, legs = rgb(130, 134, 142), head = 2.1, snout = 1.3, muzzle = rgb(170, 174, 182), horns = rgb(240, 236, 220), hornSize = 0.85, hornOut = 66, hornX = 0.62, iris = rgb(255, 60, 40), tail = "tuft" })
		for _, s in ipairs({ -1, 1 }) do
			for _, z in ipairs({ -1.3, 0, 1.3 }) do
				b.E(v3(0.26, 0.26, 0.26), v3(1.36 * s, a.by + 0.3, z), rgb(210, 212, 218), nil, nil, METAL)
			end
		end
		b.C(v3(0.12, 0.9, 0.9), a.head + v3(0, -0.8, -1.5), GOLD, nil, v3(0, 90, 0), METAL)
		-- Sela e engrenagem
		b.E(v3(3.1, 1, 1.9), v3(0, a.top - 0.25, 0.1), rgb(196, 134, 76))
		b.E(v3(1, 0.9, 0.5), v3(0, a.top + 0.5, -0.7), rgb(150, 94, 48))
		local gear = limb("wheel", v3(1.55, a.by - 0.2, 0.9))
		b.C(v3(0.2, 1.3, 1.3), v3(1.55, a.by - 0.2, 0.9), GOLD, gear, nil, METAL)
		b.B(v3(0.24, 1.6, 0.3), v3(1.55, a.by - 0.2, 0.9), GOLD, gear, nil, METAL)
		b.B(v3(0.24, 0.3, 1.6), v3(1.55, a.by - 0.2, 0.9), GOLD, gear, nil, METAL)
		return b.rig
	end

	function D.mula()
		local b = newBuilder("Mula", 7)
		local a = quad(b, { fur = rgb(74, 48, 36), w = 2.1, h = 2.1, l = 4.2, leg = 2.5, legW = 0.55, neck = 1.4, headless = true, tail = "thin", legs = rgb(54, 34, 26) })
		local neck = v3(0, a.head.Y - 0.5, -2.3)
		b.C(v3(0.3, 1.3, 1.3), neck, GOLD, nil, v3(0, 0, 90), METAL)
		b.E(v3(1.6, 1.8, 1.6), neck + v3(0, 0.8, 0), rgb(255, 120, 20), nil, nil, NEON)
		local core = b.E(v3(1, 1.8, 1), neck + v3(0, 1.5, 0), rgb(255, 214, 80), nil, nil, NEON)
		local fire = Instance.new("Fire")
		fire.Size = 7
		fire.Heat = 12
		fire.Color = rgb(255, 130, 30)
		fire.SecondaryColor = rgb(255, 60, 20)
		fire.Parent = core
		b.E(v3(0.7, 0.8, 2), v3(0, a.by + 0.3, 3), rgb(255, 120, 20), limb("tail", v3(0, a.by, 2)), v3(24, 0, 0), NEON)
		for _, x in ipairs({ -1, 1 }) do
			for _, z in ipairs({ -1.26, 1.34 }) do
				b.B(v3(0.7, 0.3, 0.8), v3(0.67 * x, 0.15, z), rgb(200, 204, 212), nil, nil, METAL)
			end
		end
		b.rig.height = neck.Y + 2.6
		return b.rig
	end

	function D.onca()
		local b = newBuilder("Onca", 5)
		local a = quad(b, { fur = rgb(238, 172, 66), belly = rgb(252, 234, 200), w = 2, h = 1.9, l = 4.2, leg = 1.6, legW = 0.62, head = 1.8, ears = "round", iris = rgb(170, 240, 110), tail = "thin" })
		spots(b, a, rgb(50, 34, 24), 0.62, PATCHES)
		spots(b, a, rgb(204, 128, 44), 0.4, PATCHES)
		spots(b, a, rgb(50, 34, 24), 0.46, { { 1, 0.7, -0.1 }, { -1, 0.72, 0.3 }, { 1, 0.05, -0.6 }, { -1, 0, 0.2 }, { 1, 0.6, 0.35 }, { -1, 0.62, -0.5 } })
		for _, s in ipairs({ -1, 1 }) do
			b.B(v3(0.14, 0.34, 0.14), a.head + v3(0.24 * s, -0.6, -1.1), WHITE)
			b.E(v3(0.26, 0.26, 0.2), a.head + v3(0.45 * s, 0.6, -0.55), rgb(50, 34, 24))
		end
		for i = 0, 2 do
			b.E(v3(0.32, 0.32, 0.3), v3(0, a.by + 0.4 + i * 0.22, 2.5 + i * 0.45), rgb(50, 34, 24), limb("tail", v3(0, a.by + 0.3, 1.9)))
		end
		return b.rig
	end

	function D.guardiao()
		local b = newBuilder("Guardiao", 9)
		local stone, moss, glow = rgb(140, 134, 126), rgb(92, 128, 70), rgb(255, 206, 80)
		local a = biped(b, { body = stone, headColor = rgb(156, 150, 142), arms = rgb(124, 118, 112), hands = rgb(104, 98, 94), legs = rgb(116, 110, 104), square = true, mat = Enum.Material.Slate, w = 3.6, torso = 3.8, depth = 2, leg = 1.7, head = 1.9, armW = 1.2, legW = 1.2, eye = 0.001 })
		-- O portão no peito
		for _, s in ipairs({ -1, 1 }) do
			b.B(v3(1.1, 2.4, 0.2), v3(0.58 * s, a.by - 0.2, -1.04), rgb(104, 62, 34), nil, nil, Enum.Material.Wood)
			b.B(v3(1.14, 0.2, 0.26), v3(0.58 * s, a.by + 0.5, -1.05), rgb(60, 60, 66), nil, nil, METAL)
			b.B(v3(1.14, 0.2, 0.26), v3(0.58 * s, a.by - 0.9, -1.05), rgb(60, 60, 66), nil, nil, METAL)
			b.C(v3(0.1, 0.34, 0.34), v3(0.2 * s, a.by - 0.2, -1.2), GOLD, nil, v3(0, 90, 0), METAL)
			b.B(v3(0.5, 0.24, 0.14), a.head + v3(0.42 * s, 0.12, -0.98), glow, nil, v3(0, 0, -14 * s), NEON)
			-- Torres nos ombros
			b.B(v3(1.5, 1.4, 1.7), v3(2 * s, a.top + 0.3, 0), stone, nil, nil, Enum.Material.Slate)
			for _, dx in ipairs({ -0.5, 0.5 }) do
				b.B(v3(0.44, 0.5, 1.7), v3(2 * s + dx, a.top + 1.2, 0), stone, nil, nil, Enum.Material.Slate)
			end
			b.E(v3(1.4, 0.4, 1.4), v3(2 * s, a.top + 0.95, 0.2), moss)
		end
		b.B(v3(0.12, 2.4, 0.24), v3(0, a.by - 0.2, -1.05), glow, nil, nil, NEON)
		for _, x in ipairs({ -0.7, 0, 0.7 }) do
			b.B(v3(0.4, 0.5, 1.9), a.head + v3(x, 1.1, 0), rgb(156, 150, 142), nil, nil, Enum.Material.Slate)
		end
		local light = Instance.new("PointLight")
		light.Color = glow
		light.Brightness = 2
		light.Range = 18
		light.Parent = b.rig.parts[1]
		b.rig.height = a.head.Y + 1.7
		b.rig.stride = 5
		return b.rig
	end

	return D
end
