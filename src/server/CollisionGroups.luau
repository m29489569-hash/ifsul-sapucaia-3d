--!strict
-- Grupos de colisão da corrida: jogadores não trombam entre si nem no mobiliário urbano
-- (postes, árvores, bancos, carros estacionados). Prédios, muros e chão continuam sólidos.

local PhysicsService = game:GetService("PhysicsService")

local CollisionGroups = {
	Players = "LacoPlayers",
	CityProps = "LacoCityProps",
}

PhysicsService:RegisterCollisionGroup(CollisionGroups.Players)
PhysicsService:RegisterCollisionGroup(CollisionGroups.CityProps)
PhysicsService:CollisionGroupSetCollidable(CollisionGroups.Players, CollisionGroups.Players, false)
PhysicsService:CollisionGroupSetCollidable(CollisionGroups.Players, CollisionGroups.CityProps, false)

return CollisionGroups
