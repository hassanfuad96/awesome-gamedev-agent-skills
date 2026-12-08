-- Per-player server state: stamina, sprint, movement speed, short recovery debuffs and
-- session stats. The server owns Humanoid.WalkSpeed; the client only asks to sprint.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local BalanceConfig = require(Shared.Config.BalanceConfig)
local BallMath = require(Shared.Util.BallMath)

local PlayerRemote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("PlayerRemote")

local MOVE = BalanceConfig.Movement
local STAMINA = BalanceConfig.Stamina

local PlayerService = {}

type PlayerState = {
	stamina: number,
	sprintHeld: boolean,
	sprinting: boolean,
	lastDrainAt: number,
	recoverUntil: number,
}

local services
local states: { [Player]: PlayerState } = {}

local STAT_NAMES = { "Goals", "Assists", "Tackles" }

local function onPlayerAdded(player: Player)
	states[player] = {
		stamina = STAMINA.Max,
		sprintHeld = false,
		sprinting = false,
		lastDrainAt = 0,
		recoverUntil = 0,
	}
	player:SetAttribute("Stamina", STAMINA.Max)
	player:SetAttribute("Sprinting", false)

	local stats = Instance.new("Folder")
	stats.Name = "leaderstats"
	for _, statName in STAT_NAMES do
		local value = Instance.new("IntValue")
		value.Name = statName
		value.Parent = stats
	end
	stats.Parent = player
end

local function onRemote(player: Player, action: unknown, value: unknown)
	if not services.AntiExploitService.Allow(player, "PlayerRemote") then
		return
	end
	local state = states[player]
	if not state then
		return
	end
	if action == "Sprint" then
		local held = services.AntiExploitService.ReadBoolean(player, value)
		if held ~= nil then
			state.sprintHeld = held
		end
	else
		services.AntiExploitService.Reject(player, "unknown PlayerRemote action")
	end
end

function PlayerService.Init(allServices)
	services = allServices
end

function PlayerService.Start()
	Players.PlayerAdded:Connect(onPlayerAdded)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end
	Players.PlayerRemoving:Connect(function(player)
		states[player] = nil
	end)
	PlayerRemote.OnServerEvent:Connect(onRemote)
end

-- Returns root part and humanoid of a living character, or nil.
function PlayerService.GetCharacterParts(player: Player): (BasePart?, Humanoid?)
	local character = player.Character
	if not character then
		return nil, nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart")
	if not humanoid or not root or humanoid.Health <= 0 then
		return nil, nil
	end
	return root :: BasePart, humanoid
end

function PlayerService.ApplyRecovery(player: Player, seconds: number)
	local state = states[player]
	if state then
		state.recoverUntil = math.max(state.recoverUntil, Workspace:GetServerTimeNow() + seconds)
	end
end

function PlayerService.IsRecovering(player: Player): boolean
	local state = states[player]
	return state ~= nil and Workspace:GetServerTimeNow() < state.recoverUntil
end

function PlayerService.AddStat(player: Player, statName: string, amount: number)
	local stats = player:FindFirstChild("leaderstats")
	local value = stats and stats:FindFirstChild(statName)
	if value and value:IsA("IntValue") then
		value.Value += amount
	end
end

function PlayerService.ResetStats(player: Player)
	local stats = player:FindFirstChild("leaderstats")
	if not stats then
		return
	end
	for _, value in stats:GetChildren() do
		if value:IsA("IntValue") then
			value.Value = 0
		end
	end
end

-- Spend stamina for an ability. Returns false (spending nothing) if there is not enough.
function PlayerService.TrySpendStamina(player: Player, amount: number): boolean
	local state = states[player]
	if not state or state.stamina < amount then
		return false
	end
	if amount > 0 then
		state.stamina -= amount
		state.lastDrainAt = Workspace:GetServerTimeNow()
	end
	return true
end

function PlayerService.ResetStamina(player: Player)
	local state = states[player]
	if state then
		state.stamina = STAMINA.Max
		state.recoverUntil = 0
	end
end

function PlayerService.Step(dt: number)
	local now = Workspace:GetServerTimeNow()
	local frozen = services.MatchService.IsMovementFrozen()
	local carrier = services.BallService.GetCarrier()
	local abilities = services.AbilityService

	for player, state in states do
		local root, humanoid = PlayerService.GetCharacterParts(player)
		if not root or not humanoid then
			continue
		end

		local moving = BallMath.flat(root.AssemblyLinearVelocity).Magnitude > 2
		local canSprint = state.stamina > 0 and (state.sprinting or state.stamina >= STAMINA.MinToStartSprint)
		state.sprinting = state.sprintHeld and moving and canSprint and not frozen

		if state.sprinting and abilities.IsSprintFree(player) then
			state.lastDrainAt = now -- Phantom Run: sprint without draining
		elseif state.sprinting then
			state.stamina = math.max(0, state.stamina - STAMINA.SprintDrainPerSecond * dt)
			state.lastDrainAt = now
		elseif now - state.lastDrainAt >= STAMINA.RegenDelaySeconds then
			state.stamina = math.min(STAMINA.Max, state.stamina + STAMINA.RegenPerSecond * dt)
		end

		local speed = if state.sprinting then MOVE.SprintSpeed else MOVE.WalkSpeed
		if carrier == player and not abilities.IgnoresCarrySlowdown(player) then
			speed *= MOVE.CarrySpeedMultiplier
		end
		speed *= abilities.GetSpeedMultiplier(player)
		if now < state.recoverUntil then
			speed *= MOVE.RecoverySpeedMultiplier
		end
		if frozen then
			speed = 0
		end

		-- Only write on change, so replication carries real changes only.
		if math.abs(humanoid.WalkSpeed - speed) > 0.01 then
			humanoid.WalkSpeed = speed
		end
		local shownStamina = math.floor(state.stamina + 0.5)
		if player:GetAttribute("Stamina") ~= shownStamina then
			player:SetAttribute("Stamina", shownStamina)
		end
		if player:GetAttribute("Sprinting") ~= state.sprinting then
			player:SetAttribute("Sprinting", state.sprinting)
		end
	end
end

return PlayerService
