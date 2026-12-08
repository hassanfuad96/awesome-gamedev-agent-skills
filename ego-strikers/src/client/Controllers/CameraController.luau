-- Third-person football camera.
--
-- Follow: Roblox's default camera (touch drag / right mouse to rotate, scroll or pinch to
--         zoom, limits from StarterPlayer) shifted over the shoulder after it updates.
-- BallCam: optional; keeps the ball in frame from behind the player (toggle with C).
-- Cinematic: short orbit of the goal after a score, then control returns.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared.Config.GameConfig)

local localPlayer = Players.LocalPlayer

local SHOULDER_OFFSET = CFrame.new(1.6, 0.6, 0)
local BALL_CAM_DISTANCE = 16
local BALL_CAM_HEIGHT = 7
local CINEMATIC_SECONDS = 2.6
local BIND_NAME = "EgoStrikersCamera"

local CameraController = {}

local context
local mode = "Follow" -- "Follow" | "BallCam" | "Cinematic"
local modeBeforeCinematic = "Follow"
local cinematicEndsAt = 0
local cinematicCenter = Vector3.zero
local cinematicStartAngle = 0
local ballCamCFrame: CFrame? = nil

local function rootPart(): BasePart?
	local character = localPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return root :: BasePart?
end

local function setMode(newMode: string)
	local camera = Workspace.CurrentCamera
	mode = newMode
	if newMode == "Follow" then
		camera.CameraType = Enum.CameraType.Custom
		ballCamCFrame = nil
	else
		camera.CameraType = Enum.CameraType.Scriptable
	end
end

function CameraController.ToggleBallCam()
	if mode == "Cinematic" then
		modeBeforeCinematic = if modeBeforeCinematic == "BallCam" then "Follow" else "BallCam"
		return
	end
	setMode(if mode == "BallCam" then "Follow" else "BallCam")
end

function CameraController.IsBallCam(): boolean
	return mode == "BallCam" or (mode == "Cinematic" and modeBeforeCinematic == "BallCam")
end

-- Horizontal-ish aim from where the player is looking. Used for shots and passes.
function CameraController.GetAimDirection(): Vector3
	return Workspace.CurrentCamera.CFrame.LookVector
end

function CameraController.PlayGoalCinematic(scoringTeam: string)
	-- Orbit the goal the scoring team attacked (the other team's goal).
	local side = 1
	for _, team in GameConfig.Teams do
		if team.Name ~= scoringTeam then
			side = team.Side
		end
	end
	cinematicCenter = Vector3.new(side * GameConfig.Pitch.Length / 2, GameConfig.Pitch.FloorY + 4, 0)
	cinematicStartAngle = if side > 0 then math.pi else 0
	if mode ~= "Cinematic" then
		modeBeforeCinematic = mode
	end
	cinematicEndsAt = os.clock() + CINEMATIC_SECONDS
	setMode("Cinematic")
end

-- Brief field-of-view kick (Awakening, Power Shot). Never takes control away.
local baseFieldOfView: number? = nil
local punchTween: Tween? = nil
function CameraController.Punch(degrees: number, seconds: number)
	local camera = Workspace.CurrentCamera
	baseFieldOfView = baseFieldOfView or camera.FieldOfView
	if punchTween then
		punchTween:Cancel()
	end
	camera.FieldOfView = (baseFieldOfView :: number) + degrees
	punchTween = TweenService:Create(
		camera,
		TweenInfo.new(seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ FieldOfView = baseFieldOfView }
	)
	;(punchTween :: Tween):Play()
end

-- Short positional shake (hard kicks, tackles, goals). magnitude is in studs.
-- Off when the player turns off "Camera shake" or turns on "Reduced effects".
local shakeMagnitude = 0
local shakeSeconds = 0
local shakeEndsAt = 0
local shakeRng = Random.new()
function CameraController.Shake(magnitude: number, seconds: number)
	local settings = context.Settings
	if settings.Get("cameraShake") == false or settings.Get("reducedEffects") == true then
		return
	end
	-- A stronger shake already running is kept.
	local now = os.clock()
	if now < shakeEndsAt and shakeMagnitude * (shakeEndsAt - now) / shakeSeconds > magnitude then
		return
	end
	shakeMagnitude = magnitude
	shakeSeconds = seconds
	shakeEndsAt = now + seconds
end

local function applyShake(camera: Camera)
	local remaining = shakeEndsAt - os.clock()
	if remaining <= 0 then
		return
	end
	local strength = shakeMagnitude * remaining / shakeSeconds
	camera.CFrame *= CFrame.new(
		shakeRng:NextNumber(-strength, strength),
		shakeRng:NextNumber(-strength, strength),
		0
	)
end

local function update(dt: number)
	local camera = Workspace.CurrentCamera

	if mode == "Follow" then
		-- Runs after the default camera module, so shift its result sideways.
		if camera.CameraType == Enum.CameraType.Custom and rootPart() then
			camera.CFrame = camera.CFrame * SHOULDER_OFFSET
			applyShake(camera)
		end
	elseif mode == "BallCam" then
		local root = rootPart()
		local ballPosition = context.Ball.GetVisualBallPosition()
		if root and ballPosition then
			local toBall = Vector3.new(ballPosition.X - root.Position.X, 0, ballPosition.Z - root.Position.Z)
			local direction = if toBall.Magnitude > 0.5 then toBall.Unit else root.CFrame.LookVector
			local eye = root.Position - direction * BALL_CAM_DISTANCE + Vector3.new(0, BALL_CAM_HEIGHT, 0)
			local focus = root.Position:Lerp(ballPosition, 0.5)
			local goal = CFrame.lookAt(eye, focus)
			-- Smooth so the view never snaps when the ball changes direction.
			local alpha = 1 - math.exp(-10 * dt)
			ballCamCFrame = if ballCamCFrame then ballCamCFrame:Lerp(goal, alpha) else goal
			camera.CFrame = ballCamCFrame :: CFrame
			applyShake(camera)
		end
	elseif mode == "Cinematic" then
		local remaining = cinematicEndsAt - os.clock()
		if remaining <= 0 then
			setMode(modeBeforeCinematic)
			return
		end
		local progress = 1 - remaining / CINEMATIC_SECONDS
		local angle = cinematicStartAngle + (progress - 0.5) * 1.4
		local eye = cinematicCenter + Vector3.new(math.cos(angle) * 26, 9, math.sin(angle) * 26)
		camera.CFrame = CFrame.lookAt(eye, cinematicCenter)
	end
end

function CameraController.Start(ctx)
	context = ctx
	RunService:BindToRenderStep(BIND_NAME, Enum.RenderPriority.Camera.Value + 1, update)
	localPlayer.CharacterAdded:Connect(function()
		if mode ~= "Cinematic" then
			setMode(mode)
		end
	end)
end

return CameraController
