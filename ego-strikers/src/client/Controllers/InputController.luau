-- Turns PC, gamepad and touch input into requests to the server.
--
-- PC:      hold LMB or F = charge shot, release = shoot · E = pass · R = tackle
--          (a goalkeeper in their own box dives with R, and throws / punts from the hands)
--          hold Left Shift = sprint · C = ball cam
-- Gamepad: R2 shoot · X pass · B tackle · L2 sprint · Y ball cam
-- Touch:   on-screen buttons built by HUDController (sprint is a toggle)
-- Abilities, ultimate and loadout keys are bound by AbilityController / LoadoutController.

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local BalanceConfig = require(Shared.Config.BalanceConfig)
local GameConfig = require(Shared.Config.GameConfig)
local BallMath = require(Shared.Util.BallMath)

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local BallRemote = Remotes:WaitForChild("BallRemote")
local PlayerRemote = Remotes:WaitForChild("PlayerRemote")
local MatchState = ReplicatedStorage:WaitForChild("MatchState")

local SHOT = BalanceConfig.Shot
local TACKLE = BalanceConfig.Tackle
local KEEPER = BalanceConfig.Goalkeeper
local HEADER = BalanceConfig.Header

local localPlayer = Players.LocalPlayer

local InputController = {}

local context
local charging = false
local chargeStartedAt = 0
local sprintKeyHeld = false
local sprintToggled = false
local sprintSent = false
local tackleReadyAt = 0

local function rootPart(): BasePart?
	local character = localPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return root :: BasePart?
end

-- True if the local player is a goalkeeper standing in their own penalty area.
-- Used for the dive and for HUD hints; the server makes its own check.
function InputController.IsKeeperInOwnBox(): boolean
	local root = rootPart()
	local team = localPlayer.Team
	if not root or not team or localPlayer:GetAttribute("Goalkeeper") ~= true then
		return false
	end
	for _, info in GameConfig.Teams do
		if info.Name == team.Name then
			return BallMath.insidePenaltyArea(root.Position, info.Side, GameConfig.Pitch)
		end
	end
	return false
end

-- Client-side estimate for the HUD only; the server measures the real charge.
function InputController.GetChargeAlpha(): number?
	if not charging then
		return nil
	end
	return math.clamp((os.clock() - chargeStartedAt) / SHOT.MaxChargeSeconds, SHOT.QuickShotCharge, 1)
end

function InputController.IsSprintToggled(): boolean
	return sprintToggled
end

-- A header is asked for when the ball is loose, in the air and near the local player's
-- head. The reach here is generous; the server makes the real check.
local headerReadyAt = 0

local function tryHeader(action: string)
	if not HEADER.Enabled or os.clock() < headerReadyAt then
		return
	end
	local root = rootPart()
	local ball = context.Ball.GetBall()
	if not root or not ball then
		return
	end
	if (ball:GetAttribute("CarrierUserId") or 0) ~= 0 or (ball:GetAttribute("CarrierBot") or "") ~= "" then
		return
	end
	local head = root.Position + Vector3.new(0, HEADER.HeadHeight, 0)
	if ball.Position.Y < root.Position.Y or (ball.Position - head).Magnitude > HEADER.Reach + 3 then
		return
	end
	headerReadyAt = os.clock() + HEADER.CooldownSeconds
	BallRemote:FireServer(action, context.Camera.GetAimDirection())
end

local function jump()
	local character = localPlayer.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.Jump = true
	end
end

local function beginShoot()
	if not charging and not context.Ball.LocalPlayerHasBall() then
		tryHeader("Shoot")
		return
	end
	if charging then
		return
	end
	charging = true
	chargeStartedAt = os.clock()
	BallRemote:FireServer("ChargeStart")
end

local function releaseShoot()
	if not charging then
		return
	end
	charging = false
	BallRemote:FireServer("Shoot", context.Camera.GetAimDirection())
end

local function pass()
	if context.Ball.LocalPlayerHasBall() then
		charging = false
		BallRemote:FireServer("Pass", context.Camera.GetAimDirection())
	else
		tryHeader("Pass")
	end
end

-- Short horizontal burst of the local character. Used by the tackle lunge and by the
-- predicted movement abilities (Dash, Quick Turn, Elastico).
function InputController.Burst(root: BasePart, direction: Vector3, speed: number, seconds: number)
	local flatDirection = BallMath.flatUnit(direction)
	if not flatDirection then
		return
	end
	local attachment = Instance.new("Attachment")
	attachment.Name = "BurstAttachment"
	attachment.Parent = root
	local velocity = Instance.new("LinearVelocity")
	velocity.Name = "Burst"
	velocity.Attachment0 = attachment
	velocity.RelativeTo = Enum.ActuatorRelativeTo.World
	velocity.VelocityConstraintMode = Enum.VelocityConstraintMode.Plane
	velocity.PrimaryTangentAxis = Vector3.xAxis
	velocity.SecondaryTangentAxis = Vector3.zAxis
	velocity.PlaneVelocity = Vector2.new(flatDirection.X, flatDirection.Z) * speed
	velocity.MaxForce = root.AssemblyMass * 2000
	velocity.Parent = root
	task.delay(seconds, function()
		velocity:Destroy()
		attachment:Destroy()
	end)
end

local function tackle()
	local now = os.clock()
	if now < tackleReadyAt or context.Ball.LocalPlayerHasBall() then
		return
	end
	local root = rootPart()
	local phase = MatchState:GetAttribute("Phase")
	if InputController.IsKeeperInOwnBox() then
		-- Goalkeeper dive: towards where the ball is about to be.
		tackleReadyAt = now + KEEPER.DiveCooldownSeconds
		local ball = context.Ball.GetBall()
		if root and ball and phase ~= "Countdown" then
			local target = ball.Position + ball.AssemblyLinearVelocity * KEEPER.DiveLookAheadSeconds
			local direction = BallMath.flatUnit(target - root.Position) or root.CFrame.LookVector
			InputController.Burst(root, direction, KEEPER.DiveSpeed, KEEPER.DiveSeconds)
		end
		BallRemote:FireServer("Tackle")
		return
	end
	tackleReadyAt = now + TACKLE.CooldownSeconds
	if root and phase ~= "Countdown" then
		-- Immediate feel; the server decides if it won the ball.
		InputController.Burst(root, root.CFrame.LookVector, TACKLE.LungeSpeed, TACKLE.LungeSeconds)
	end
	BallRemote:FireServer("Tackle")
end

local function syncSprint()
	local wanted = sprintKeyHeld or sprintToggled
	if wanted ~= sprintSent then
		sprintSent = wanted
		PlayerRemote:FireServer("Sprint", wanted)
	end
end

function InputController.ToggleSprint()
	sprintToggled = not sprintToggled
	syncSprint()
end

local function onAction(actionName: string, state: Enum.UserInputState, _input: InputObject)
	local began = state == Enum.UserInputState.Begin
	local ended = state == Enum.UserInputState.End or state == Enum.UserInputState.Cancel

	if actionName == "ES_Shoot" then
		if began then
			beginShoot()
		elseif ended then
			releaseShoot()
		end
	elseif actionName == "ES_Pass" and began then
		pass()
	elseif actionName == "ES_Tackle" and began then
		tackle()
	elseif actionName == "ES_Sprint" then
		if began then
			sprintKeyHeld = true
		elseif ended then
			sprintKeyHeld = false
		end
		syncSprint()
	elseif actionName == "ES_BallCam" and began then
		context.Camera.ToggleBallCam()
	end
	return Enum.ContextActionResult.Pass
end

-- Hold-style touch button: tracks the exact touch so sliding off the button still releases.
function InputController.BindHoldButton(button: GuiButton, onDown: () -> (), onUp: () -> ())
	local activeInput: InputObject? = nil
	button.InputBegan:Connect(function(input)
		local kind = input.UserInputType
		if activeInput == nil and (kind == Enum.UserInputType.Touch or kind == Enum.UserInputType.MouseButton1) then
			activeInput = input
			onDown()
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if input == activeInput then
			activeInput = nil
			onUp()
		end
	end)
end

local function bindTapButton(button: GuiButton, onTap: () -> ())
	button.Activated:Connect(onTap)
end

function InputController.Start(ctx)
	context = ctx

	ContextActionService:BindAction("ES_Shoot", onAction, false, Enum.UserInputType.MouseButton1, Enum.KeyCode.F, Enum.KeyCode.ButtonR2)
	ContextActionService:BindAction("ES_Pass", onAction, false, Enum.KeyCode.E, Enum.KeyCode.ButtonX)
	ContextActionService:BindAction("ES_Tackle", onAction, false, Enum.KeyCode.R, Enum.KeyCode.ButtonB)
	ContextActionService:BindAction("ES_Sprint", onAction, false, Enum.KeyCode.LeftShift, Enum.KeyCode.ButtonL2)
	ContextActionService:BindAction("ES_BallCam", onAction, false, Enum.KeyCode.C, Enum.KeyCode.ButtonY)

	local buttons = context.HUD.GetTouchButtons()
	if buttons then
		InputController.BindHoldButton(buttons.Shoot, beginShoot, releaseShoot)
		bindTapButton(buttons.Pass, pass)
		bindTapButton(buttons.Tackle, tackle)
		bindTapButton(buttons.Sprint, InputController.ToggleSprint)
		bindTapButton(buttons.Jump, jump)
		-- Roblox's own jump button sits under these buttons, so it is hidden.
		task.spawn(function()
			local touchGui = localPlayer:WaitForChild("PlayerGui"):WaitForChild("TouchGui", 15)
			local frame = touchGui and touchGui:WaitForChild("TouchControlFrame", 15)
			local jumpButton = frame and frame:WaitForChild("JumpButton", 15)
			if jumpButton and jumpButton:IsA("GuiObject") then
				jumpButton.Visible = false
				jumpButton:GetPropertyChangedSignal("Visible"):Connect(function()
					if jumpButton.Visible then
						jumpButton.Visible = false
					end
				end)
			end
		end)
		bindTapButton(buttons.BallCam, context.Camera.ToggleBallCam)
	end

	-- Losing the ball mid-charge cancels the charge; respawning clears sprint.
	game:GetService("RunService").Heartbeat:Connect(function()
		if charging and not context.Ball.LocalPlayerHasBall() then
			charging = false
		end
	end)
	localPlayer.CharacterAdded:Connect(function()
		charging = false
		sprintSent = not (sprintKeyHeld or sprintToggled) -- force a resend
		syncSprint()
	end)
end

return InputController
