-- Server-side movement checks.
--
-- A player's character is simulated on their own device, so a cheating client can move it
-- anywhere at any speed. Every SampleSeconds this service compares how far each character
-- moved with how far the server's own WalkSpeed (plus granted bursts) allows, and checks
-- height and pitch bounds. A character that fails is put back at its last accepted position
-- and the player gets a strike. Thresholds are in SecurityConfig.
--
-- The allowance is a budget, not a per-sample limit: it fills at the allowed speed and is
-- spent by distance moved, with a small reserve, so normal lag (movement arriving in clumps)
-- is not punished.
--
-- Other services must tell the guard about movement the server causes or allows:
--   Reset(player)             after the server teleports a character (spawn, kickoff)
--   GrantBurst(player, studs) when a dash or lunge is accepted

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared.Config.GameConfig)
local SecurityConfig = require(Shared.Config.SecurityConfig)
local MovementMath = require(Shared.Util.MovementMath)

local CONFIG = SecurityConfig.Movement
local PITCH = GameConfig.Pitch

local MovementGuardService = {}

type State = {
	lastGood: Vector3?,
	budget: number,
	burst: number,
	burstUntil: number,
	graceUntil: number,
	speedMemory: number,
	speedMemoryUntil: number,
	strikes: number,
	lastStrikeDecayAt: number,
	corrections: number,
}

local services
local states: { [Player]: State } = {}
local sinceSample = 0

local function now(): number
	return Workspace:GetServerTimeNow()
end

local function newState(): State
	return {
		lastGood = nil,
		budget = CONFIG.SlackStuds,
		burst = 0,
		burstUntil = 0,
		graceUntil = now() + CONFIG.TeleportGraceSeconds,
		speedMemory = 0,
		speedMemoryUntil = 0,
		strikes = 0,
		lastStrikeDecayAt = now(),
		corrections = 0,
	}
end

-- Call after the server moves a character itself, so the jump is not treated as cheating.
function MovementGuardService.Reset(player: Player)
	local state = states[player]
	if state then
		state.lastGood = nil
		state.budget = CONFIG.SlackStuds
		state.graceUntil = now() + CONFIG.TeleportGraceSeconds
	end
end

-- Allow a one-off burst of `studs` (a dash or tackle lunge the server accepted).
function MovementGuardService.GrantBurst(player: Player, studs: number)
	local state = states[player]
	if state then
		local t = now()
		if t > state.burstUntil then
			state.burst = 0
		end
		state.burst += studs * CONFIG.BurstAllowance
		state.burstUntil = t + CONFIG.BurstMemorySeconds
	end
end

-- Total corrections this session, for tests and logs.
function MovementGuardService.GetCorrections(player: Player): number
	local state = states[player]
	return if state then state.corrections else 0
end

local function strike(player: Player, state: State, reason: string)
	state.strikes += 1
	state.corrections += 1
	if state.strikes % CONFIG.WarnEveryStrikes == 0 then
		warn(`[MovementGuard] {player.Name}: {state.strikes} strikes (latest: {reason})`)
	end
	if CONFIG.KickEnabled and state.strikes >= CONFIG.KickStrikes then
		warn(`[MovementGuard] removing {player.Name} after {state.strikes} strikes`)
		player:Kick(CONFIG.KickMessage)
	end
end

local function correct(player: Player, state: State, character: Model, root: BasePart, reason: string)
	local target = state.lastGood or Vector3.new(0, root.Position.Y, 0)
	if not MovementMath.insideBounds(target, PITCH, CONFIG.BoundsMargin, CONFIG.MaxHeightAboveFloor) then
		target = Vector3.new(0, PITCH.FloorY + 4, 0) -- centre spot
	end
	character:PivotTo(CFrame.new(target) * root.CFrame.Rotation)
	root.AssemblyLinearVelocity = Vector3.zero
	state.lastGood = target
	state.budget = CONFIG.SlackStuds
	-- The client needs a moment to receive the correction before it is judged again.
	state.graceUntil = now() + CONFIG.TeleportGraceSeconds
	strike(player, state, reason)
end

local function check(player: Player, state: State, elapsed: number)
	local t = now()
	if t - state.lastStrikeDecayAt >= CONFIG.StrikeDecaySeconds then
		state.lastStrikeDecayAt = t
		state.strikes = math.max(0, state.strikes - 1)
	end

	local root, humanoid = services.PlayerService.GetCharacterParts(player)
	local character = player.Character
	if not root or not humanoid or not character or humanoid.Health <= 0 or player.Team == nil then
		state.lastGood = nil
		return
	end
	if t < state.graceUntil then
		return
	end
	local position = root.Position
	if not state.lastGood then
		-- First sample after a spawn or a server teleport: accept where they are, if legal.
		if MovementMath.insideBounds(position, PITCH, CONFIG.BoundsMargin, CONFIG.MaxHeightAboveFloor) then
			state.lastGood = position
		else
			correct(player, state, character, root, "outside the arena")
		end
		return
	end

	-- Remember the fastest speed the server allowed recently.
	local walkSpeed = humanoid.WalkSpeed
	if walkSpeed >= state.speedMemory or t > state.speedMemoryUntil then
		state.speedMemory = walkSpeed
		state.speedMemoryUntil = t + CONFIG.SpeedMemorySeconds
	end
	local allowedSpeed = math.max(walkSpeed, state.speedMemory) * CONFIG.Tolerance
	if t > state.burstUntil then
		state.burst = 0
	end

	if not MovementMath.insideBounds(position, PITCH, CONFIG.BoundsMargin, CONFIG.MaxHeightAboveFloor) then
		correct(player, state, character, root, "outside the arena or too high")
		return
	end

	local moved = MovementMath.flatDistance(state.lastGood :: Vector3, position)
	local ok, budget, burst = MovementMath.spend(
		state.budget,
		state.burst,
		moved,
		allowedSpeed,
		elapsed,
		CONFIG.SlackStuds,
		CONFIG.BufferSeconds
	)
	if not ok then
		correct(player, state, character, root, `moved {math.floor(moved)} studs in {string.format("%.2f", elapsed)}s`)
		return
	end
	state.budget = budget
	state.burst = burst
	state.lastGood = position
end

function MovementGuardService.Init(allServices)
	services = allServices
end

function MovementGuardService.Start()
	local function onPlayerAdded(player: Player)
		states[player] = newState()
		player.CharacterAdded:Connect(function()
			MovementGuardService.Reset(player)
		end)
	end
	Players.PlayerAdded:Connect(onPlayerAdded)
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
	end
	Players.PlayerRemoving:Connect(function(player)
		states[player] = nil
	end)
end

function MovementGuardService.Step(dt: number)
	if not CONFIG.Enabled then
		return
	end
	sinceSample += dt
	if sinceSample < CONFIG.SampleSeconds then
		return
	end
	local elapsed = sinceSample
	sinceSample = 0
	for player, state in states do
		check(player, state, elapsed)
	end
end

return MovementGuardService
