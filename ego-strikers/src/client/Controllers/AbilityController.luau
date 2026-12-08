-- Ability and ultimate input.
--
-- PC:      Q / Z / X / V = slots 1-4 · G = EGO Awakening
-- Gamepad: L1 / R1 / D-pad left / D-pad right = slots 1-4 · R3 = Awakening
-- Touch:   slot buttons and the EGO button built by HUDController
--
-- The client checks readiness from replicated attributes so it does not send hopeless
-- requests. Movement abilities are predicted (the character moves at once); the server still
-- decides cost, cooldown and every gameplay effect.

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AbilityConfig = require(Shared.Config.AbilityConfig)
local BallMath = require(Shared.Util.BallMath)

local AbilityRemote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("AbilityRemote")
local MatchState = ReplicatedStorage:WaitForChild("MatchState")

local localPlayer = Players.LocalPlayer

local SLOT_COUNT = #AbilityConfig.Slots
local SLOT_INPUTS = {
	{ Enum.KeyCode.Q, Enum.KeyCode.ButtonL1 },
	{ Enum.KeyCode.Z, Enum.KeyCode.ButtonR1 },
	{ Enum.KeyCode.X, Enum.KeyCode.DPadLeft },
	{ Enum.KeyCode.V, Enum.KeyCode.DPadRight },
}

local AbilityController = {}

local context
local elasticoSide = 1
-- Local cooldown guard so a double tap does not predict a second dash before the
-- server's ReadyAt attribute arrives.
local localReadyAt: { number } = table.create(SLOT_COUNT, 0)

local function serverNow(): number
	return Workspace:GetServerTimeNow()
end

local function characterParts(): (BasePart?, Humanoid?)
	local character = localPlayer.Character
	if not character then
		return nil, nil
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not root or not humanoid or humanoid.Health <= 0 then
		return nil, nil
	end
	return root :: BasePart, humanoid
end

function AbilityController.GetAbilityId(slot: number): string?
	local id = localPlayer:GetAttribute(`Slot{slot}`)
	return if type(id) == "string" then id else nil
end

-- Seconds until the slot is ready (0 = ready).
function AbilityController.GetCooldownRemaining(slot: number): number
	local readyAt = localPlayer:GetAttribute(`ReadyAt{slot}`)
	local serverRemaining = if type(readyAt) == "number" then readyAt - serverNow() else 0
	local localRemaining = localReadyAt[slot] - os.clock()
	return math.max(0, serverRemaining, localRemaining)
end

-- Why the slot cannot be used right now, or nil if it can.
function AbilityController.GetBlockReason(slot: number): string?
	if not context then
		return "starting"
	end
	local id = AbilityController.GetAbilityId(slot)
	local ability = id and AbilityConfig.Abilities[id]
	if not ability then
		return "empty"
	end
	local phase = MatchState:GetAttribute("Phase")
	if phase ~= "Playing" and phase ~= "Waiting" then
		return "phase"
	end
	if not localPlayer.Team then
		return "spectator"
	end
	if AbilityController.GetCooldownRemaining(slot) > 0 then
		return "cooldown"
	end
	if ability.RequiresBall and not context.Ball.LocalPlayerHasBall() then
		return "ball"
	end
	local stamina = localPlayer:GetAttribute("Stamina") or 0
	if stamina < ability.StaminaCost then
		return "stamina"
	end
	return nil
end

function AbilityController.CanAwaken(): boolean
	return (localPlayer:GetAttribute("Ego") or 0) >= AbilityConfig.Ego.MeterMax
		and localPlayer:GetAttribute("Awakened") ~= true
		and MatchState:GetAttribute("Phase") == "Playing"
end

-- Predicted movement --------------------------------------------------------------------------

local predictors = {}

function predictors.LightningDash(root: BasePart, humanoid: Humanoid, _aim: Vector3, params)
	local direction = if humanoid.MoveDirection.Magnitude > 0.1 then humanoid.MoveDirection else root.CFrame.LookVector
	context.Input.Burst(root, direction, params.Speed, params.Seconds)
end

function predictors.QuickTurn(root: BasePart, _humanoid: Humanoid, aim: Vector3, params)
	local direction = BallMath.flatUnit(aim)
	if not direction then
		return
	end
	root.CFrame = CFrame.lookAt(root.Position, root.Position + direction)
	context.Input.Burst(root, direction, params.Speed, params.Seconds)
end

function predictors.Elastico(root: BasePart, _humanoid: Humanoid, aim: Vector3, params)
	local look = BallMath.flatUnit(root.CFrame.LookVector) or Vector3.zAxis
	local right = look:Cross(Vector3.yAxis)
	-- Step towards the side the camera is aiming; alternate when aiming straight ahead.
	local aimFlat = BallMath.flatUnit(aim)
	local side = elasticoSide
	if aimFlat and math.abs(aimFlat:Dot(right)) > 0.15 then
		side = if aimFlat:Dot(right) > 0 then 1 else -1
	else
		elasticoSide = -elasticoSide
	end
	context.Input.Burst(root, right * side, params.SideSpeed, params.Seconds)
end

-- Requests ------------------------------------------------------------------------------------

function AbilityController.UseSlot(slot: number)
	if AbilityController.GetBlockReason(slot) then
		return
	end
	local id = AbilityController.GetAbilityId(slot) :: string
	local ability = AbilityConfig.Abilities[id]
	local root, humanoid = characterParts()
	if not root or not humanoid then
		return
	end
	local aim = context.Camera.GetAimDirection()
	localReadyAt[slot] = os.clock() + 0.5 -- until the server's cooldown replicates

	if ability.Predicted and predictors[id] and MatchState:GetAttribute("Phase") ~= "Countdown" then
		predictors[id](root, humanoid, aim, ability.Params)
	end
	AbilityRemote:FireServer("Use", slot, aim)
end

function AbilityController.Awaken()
	if AbilityController.CanAwaken() then
		AbilityRemote:FireServer("Ultimate")
	end
end

local function onAction(actionName: string, state: Enum.UserInputState, _input: InputObject)
	if state ~= Enum.UserInputState.Begin then
		return Enum.ContextActionResult.Pass
	end
	if actionName == "ES_Ultimate" then
		AbilityController.Awaken()
	else
		local slot = tonumber(string.match(actionName, "^ES_Slot(%d)$"))
		if slot then
			AbilityController.UseSlot(slot)
		end
	end
	return Enum.ContextActionResult.Pass
end

function AbilityController.Start(ctx)
	context = ctx
	for slot = 1, SLOT_COUNT do
		ContextActionService:BindAction(`ES_Slot{slot}`, onAction, false, table.unpack(SLOT_INPUTS[slot]))
	end
	ContextActionService:BindAction("ES_Ultimate", onAction, false, Enum.KeyCode.G, Enum.KeyCode.ButtonR3)

	local buttons = context.HUD.GetAbilityButtons()
	for slot, button in buttons.Slots do
		button.Activated:Connect(function()
			AbilityController.UseSlot(slot)
		end)
	end
	buttons.Ego.Activated:Connect(AbilityController.Awaken)
end

return AbilityController
