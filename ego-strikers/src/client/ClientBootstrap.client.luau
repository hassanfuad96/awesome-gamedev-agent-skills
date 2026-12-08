-- Client entry point. Controllers are presentation and input only: every gameplay result
-- (possession, shots, tackles, goals, speed) is decided by the server.

local controllers = script.Parent:WaitForChild("Controllers")

local HUDController = require(controllers.HUDController)
local CameraController = require(controllers.CameraController)
local BallController = require(controllers.BallController)
local InputController = require(controllers.InputController)

local context = {
	HUD = HUDController,
	Camera = CameraController,
	Ball = BallController,
	Input = InputController,
}

HUDController.Start(context)
CameraController.Start(context)
BallController.Start(context)
InputController.Start(context)
