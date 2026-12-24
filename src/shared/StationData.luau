--!strict
-- GERADO AUTOMATICAMENTE por tools/city/place_stations.py a partir de data/stations.json
-- NÃO edite manualmente: execute `python -m tools.city.place_stations`.

export type Station = {
	id: string,
	city: string,
	name: string,
	place: string,
	campus: boolean,
	x: number, -- metros
	z: number,
	yaw: number, -- a frente (LookVector) aponta para a rua
}

local stations: { Station } = {
	{ id = "ifsul", city = "sapucaia", name = "IFSul", place = "Câmpus Sapucaia do Sul", campus = true, x = -51.00, z = 12.00, yaw = 0.0000 },
	{ id = "sapucaia", city = "sapucaia", name = "Estação Sapucaia", place = "Centro de Sapucaia", campus = false, x = 662.67, z = 892.44, yaw = 0.7259 },
	{ id = "luiz_pasteur", city = "sapucaia", name = "Estação Luiz Pasteur", place = "Av. Luiz Pasteur", campus = false, x = -930.39, z = 1938.73, yaw = -2.7795 },
	{ id = "zoologico", city = "sapucaia", name = "Parada Zoológico", place = "Parque Zoológico", campus = false, x = -1216.63, z = -1599.31, yaw = -1.5360 },
	{ id = "tres_figueiras", city = "sapucaia", name = "Parada Três Figueiras", place = "Praça Três Figueiras", campus = false, x = 2544.12, z = 2271.64, yaw = 2.8925 },
	{ id = "sete_povos", city = "sapucaia", name = "Parada Sete Povos", place = "Praça Sete Povos", campus = false, x = 1558.25, z = 3801.39, yaw = 1.2995 },
	{ id = "americas", city = "sapucaia", name = "Parada das Américas", place = "Praça das Américas", campus = false, x = 2704.23, z = -1946.74, yaw = -1.7262 },
	{ id = "vera_schmidt", city = "sapucaia", name = "Parada Vera Schmidt", place = "Praça Vera W. Schmidt", campus = false, x = 4978.09, z = -1207.15, yaw = -3.0890 },
	{ id = "unisinos", city = "sao_leopoldo", name = "Estação Unisinos", place = "Acesso à Unisinos", campus = false, x = 1504.02, z = -3128.99, yaw = -1.1209 },
	{ id = "sao_leopoldo", city = "sao_leopoldo", name = "Estação São Leopoldo", place = "Museu do Trem", campus = false, x = 1439.25, z = -5117.75, yaw = -1.9002 },
	{ id = "imigrante", city = "sao_leopoldo", name = "Parada do Imigrante", place = "Praça do Imigrante", campus = false, x = 844.87, z = -6098.44, yaw = 1.7896 },
	{ id = "rio_dos_sinos", city = "sao_leopoldo", name = "Estação Rio dos Sinos", place = "Rio dos Sinos", campus = false, x = 1065.01, z = -7297.53, yaw = 1.4894 },
	{ id = "santo_afonso", city = "sao_leopoldo", name = "Estação Santo Afonso", place = "Santo Afonso", campus = false, x = 1431.38, z = -9275.66, yaw = 1.2330 },
	{ id = "scharlau", city = "sao_leopoldo", name = "Parada Scharlau", place = "Praça Roque Scherer", campus = false, x = -146.50, z = -9027.50, yaw = -2.3385 },
	{ id = "feitoria", city = "sao_leopoldo", name = "Parada Feitoria", place = "Museu Casa do Imigrante", campus = false, x = 4637.12, z = -6421.88, yaw = -1.5308 },
	{ id = "ouro_verde", city = "portao", name = "Parada Ouro Verde", place = "Praça do Ouro Verde", campus = false, x = -4269.27, z = -12550.14, yaw = -1.7462 },
	{ id = "chafariz", city = "portao", name = "Parada do Chafariz", place = "Praça Armando Mattes", campus = false, x = -7488.14, z = -13608.73, yaw = -0.8065 },
	{ id = "estacao_portao", city = "portao", name = "Estação Portão", place = "Praça da Estação", campus = false, x = -8339.04, z = -12420.49, yaw = -3.0969 },
	{ id = "santo_expedito", city = "portao", name = "Parada Santo Expedito", place = "Santuário de Santo Expedito", campus = false, x = -10536.67, z = -21196.47, yaw = 1.4043 },
}

return stations
