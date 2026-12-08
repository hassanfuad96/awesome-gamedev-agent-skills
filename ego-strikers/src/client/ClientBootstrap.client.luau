-- Client entry point. Controllers are presentation and input only: every gameplay result
-- (possession, shots, tackles, goals, speed) is decided by the server.

local controllers = script.Parent:WaitForChild("Controllers")

local HUDController = require(controllers.HUDController)
local CameraController = require(controllers.CameraController)
local BallController = require(controllers.BallController)
local InputController = require(controllers.InputController)
local AbilityController = require(controllers.AbilityController)
local VfxController = require(controllers.VfxController)
local LoadoutController = require(controllers.LoadoutController)
local ProfileController = require(controllers.ProfileController)

local context = {
	HUD = HUDController,
	Camera = CameraController,
	Ball = BallController,
	Input = InputController,
	Ability = AbilityController,
	Vfx = VfxController,
	Loadout = LoadoutController,
	Profile = ProfileController,
}

HUDController.Start(context)
CameraController.Start(context)
BallController.Start(context)
InputController.Start(context)
AbilityController.Start(context)
VfxController.Start(context)
LoadoutController.Start(context)
ProfileController.Start(context)
