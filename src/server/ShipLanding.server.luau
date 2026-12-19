-- One parked scout per pilot, rendered in that pilot's floating frame.
-- The other clients reconstruct airborne scouts from the existing pose stream.
local assets = game:GetService("ReplicatedStorage"):WaitForChild("Assets")
local ship = assets:WaitForChild("ScoutShip")
ship.PrimaryPart = ship:WaitForChild("Root")
