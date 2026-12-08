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
local SettingsController = require(controllers.SettingsController)
local SoundController = require(controllers.SoundController)
local AnimationController = require(controllers.AnimationController)
local ResultsController = require(controllers.ResultsController)
local PerformanceController = require(controllers.PerformanceController)
local MatchmakingController = require(controllers.MatchmakingController)
local RadarController = require(controllers.RadarController)

local context = {
	HUD = HUDController,
	Camera = CameraController,
	Ball = BallController,
	Input = InputController,
	Ability = AbilityController,
	Vfx = VfxController,
	Loadout = LoadoutController,
	Profile = ProfileController,
	Settings = SettingsController,
	Sound = SoundController,
	Animation = AnimationController,
	Results = ResultsController,
	Performance = PerformanceController,
	Matchmaking = MatchmakingController,
}

-- Saved settings are read first, so effects and volumes start with the player's choices.
SettingsController.Init()

HUDController.Start(context)
CameraController.Start(context)
BallController.Start(context)
InputController.Start(context)
AbilityController.Start(context)
VfxController.Start(context)
LoadoutController.Start(context)
ProfileController.Start(context)
SettingsController.Start(context)
SoundController.Start(context)
AnimationController.Start(context)
ResultsController.Start(context)
PerformanceController.Start(context)
MatchmakingController.Start(context)
RadarController.Start(context)
