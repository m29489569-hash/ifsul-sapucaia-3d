--!strict
-- Polilinha com comprimento acumulado: usada para as rotas de fuga das criaturas.

local RoutePath = {}

export type Path = {
	points: { Vector3 },
	cumulative: { number },
	length: number,
}

function RoutePath.New(points: { Vector3 }): Path
	local cumulative = { 0 }
	for i = 2, #points do
		cumulative[i] = cumulative[i - 1] + (points[i] - points[i - 1]).Magnitude
	end
	return { points = points, cumulative = cumulative, length = cumulative[#cumulative] }
end

-- Posição e direção (unitária) a uma distância do início
function RoutePath.Sample(path: Path, distance: number): (Vector3, Vector3)
	local pts = path.points
	local cum = path.cumulative
	if #pts == 1 then
		return pts[1], Vector3.new(0, 0, -1)
	end
	local d = math.clamp(distance, 0, path.length)
	local lo, hi = 1, #pts - 1
	while lo < hi do
		local mid = (lo + hi) // 2
		if cum[mid + 1] < d then
			lo = mid + 1
		else
			hi = mid
		end
	end
	local a, b = pts[lo], pts[lo + 1]
	local segment = cum[lo + 1] - cum[lo]
	if segment < 1e-3 then
		return a, Vector3.new(0, 0, -1)
	end
	return a:Lerp(b, (d - cum[lo]) / segment), (b - a) / segment
end

return RoutePath
