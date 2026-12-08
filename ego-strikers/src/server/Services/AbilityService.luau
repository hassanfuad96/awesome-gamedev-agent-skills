-- Abilities, loadouts and EGO Awakening.
--
-- Client requests on AbilityRemote (all validated here):
--   "Use", slot: 1-4, aim: Vector3?     use the ability in that slot
--   "Ultimate"                          spend a full EGO meter to Awaken
--   "Equip", slot: 1-5, id: string     change a slot (5 = ultimate)
-- Server to clients on AbilityRemote:
--   "Fx", abilityId, userId, data?      play an ability's effects
--   "Awakening", userId, ultimateId     someone Awakened
--   "EquipResult", ok, reason?          reply to the requester only
--
-- Replicated per player as attributes: Slot1..Slot4, Ultimate, ReadyAt1..ReadyAt4 (server
-- time), Awakened, AwakeningEndsAt.
--
-- Movement abilities are predicted: the client moves at once, and the server only checks and
-- charges cost and cooldown. Every other effect (shots, immunity, pass bonuses, ultimates) is
-- applied here, and BallService / PlayerService ask this service for modifiers.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AbilityConfig = require(Shared.Config.AbilityConfig)
local BalanceConfig = require(Shared.Config.BalanceConfig)
local GameConfig = require(Shared.Config.GameConfig)
local BallMath = require(Shared.Util.BallMath)
local Loadout = require(Shared.Util.Loadout)

local AbilityRemote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("AbilityRemote")

local ABILITIES = AbilityConfig.Abilities
local ULTIMATES = AbilityConfig.Ultimates
local EGO = AbilityConfig.Ego
local SLOT_COUNT = Loadout.SLOT_COUNT
local ULTIMATE_SLOT = Loadout.ULTIMATE_SLOT

local AbilityService = {}

type AbilityState = {
	slots: { string },
	ultimate: string,
	readyAt: { number },
	tackleImmuneUntil: number,
	wrongFootUntil: number,
	visionUntil: number,
	awakenedUntil: number,
	aura: { Instance },
}

local services
local states: { [Player]: AbilityState } = {}
local rng = Random.new()

local function now(): number
	return Workspace:GetServerTimeNow()
end

local function publish(player: Player, state: AbilityState)
	for slot = 1, SLOT_COUNT do
		player:SetAttribute(`Slot{slot}`, state.slots[slot])
		player:SetAttribute(`ReadyAt{slot}`, state.readyAt[slot])
	end
	player:SetAttribute("Ultimate", state.ultimate)
	local awakened = state.awakenedUntil > now()
	player:SetAttribute("Awakened", awakened)
	player:SetAttribute("AwakeningEndsAt", if awakened then state.awakenedUntil else 0)
end

local function onPlayerAdded(player: Player)
	-- Phase 4: load the saved loadout from DataService instead of the default.
	local state: AbilityState = {
		slots = table.clone(AbilityConfig.DefaultLoadout.Slots),
		ultimate = AbilityConfig.DefaultLoadout.Ultimate,
		readyAt = table.create(SLOT_COUNT, 0),
		tackleImmuneUntil = 0,
		wrongFootUntil = 0,
		visionUntil = 0,
		awakenedUntil = 0,
		aura = {},
	}
	states[player] = state
	publish(player, state)
end

local function isAwakenedWith(player: Player, ultimateId: string): boolean
	local state = states[player]
	return state ~= nil and state.ultimate == ultimateId and state.awakenedUntil > now()
end

local function phaseAllowsAbilities(): boolean
	local phase = services.MatchService.GetPhase()
	return phase == "Playing" or phase == "Waiting"
end

local function teamSide(player: Player): number?
	if not player.Team then
		return nil
	end
	for _, team in GameConfig.Teams do
		if team.Name == player.Team.Name then
			return team.Side
		end
	end
	return nil
end

local function opponentsNear(player: Player, position: Vector3, radius: number): { Player }
	local found = {}
	for _, other in Players:GetPlayers() do
		if other ~= player and other.Team and other.Team ~= player.Team then
			local root = services.PlayerService.GetCharacterParts(other)
			if root and BallMath.flat(root.Position - position).Magnitude <= radius then
				table.insert(found, other)
			end
		end
	end
	return found
end

-- Awakening aura (server-side so every client sees it) ------------------------------------

local function clearAura(state: AbilityState)
	for _, instance in state.aura do
		instance:Destroy()
	end
	table.clear(state.aura)
end

local function createAura(player: Player, state: AbilityState, color: Color3)
	clearAura(state)
	local root = services.PlayerService.GetCharacterParts(player)
	if not root then
		return
	end
	local attachment = Instance.new("Attachment")
	attachment.Name = "AwakeningAura"

	local particles = Instance.new("ParticleEmitter")
	particles.Color = ColorSequence.new(color)
	particles.LightEmission = 1
	particles.Rate = 45
	particles.Lifetime = NumberRange.new(0.5, 0.9)
	particles.Speed = NumberRange.new(3, 7)
	particles.SpreadAngle = Vector2.new(180, 180)
	particles.Size = NumberSequence.new(1.4, 0)
	particles.Transparency = NumberSequence.new(0.2, 1)
	particles.Acceleration = Vector3.new(0, 8, 0)
	particles.Parent = attachment

	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = 14
	light.Brightness = 3
	light.Parent = attachment

	attachment.Parent = root
	table.insert(state.aura, attachment)
end

local function endAwakening(player: Player, state: AbilityState)
	state.awakenedUntil = 0
	clearAura(state)
	publish(player, state)
end

-- Ability effects ---------------------------------------------------------------------------
-- Each handler runs after cost and cooldown are paid. Returns optional data for the Fx event.

local handlers = {}

function handlers.LightningDash(_player, _state, _root, _aim, _params)
	return nil -- movement is predicted on the client
end

function handlers.QuickTurn(_player, state, _root, _aim, params)
	state.tackleImmuneUntil = math.max(state.tackleImmuneUntil, now() + params.ImmunitySeconds)
	return nil
end

function handlers.Elastico(player, state, root, _aim, params)
	local t = now()
	state.tackleImmuneUntil = math.max(state.tackleImmuneUntil, t + params.ImmunitySeconds)
	state.wrongFootUntil = t + params.ImmunitySeconds
	if #opponentsNear(player, root.Position, params.BeatRadius) > 0 then
		services.GameEventService.Report(player, "Dribble")
	end
	return nil
end

function handlers.PowerShot(player, _state, root, aim, params)
	local aimFlat = BallMath.flatUnit(aim) or BallMath.flatUnit(root.CFrame.LookVector) or Vector3.zAxis
	local velocity = BallMath.powerShotVelocity(
		aimFlat,
		aim.Y,
		BalanceConfig.Shot.NeutralAimPitch,
		rng:NextNumber(-1, 1),
		params
	)
	services.BallService.KickFromCarrier(player, velocity, { kind = "Shot", style = "PowerShot" })
	return nil
end

function handlers.CurveShot(player, _state, root, aim, params)
	local aimFlat = BallMath.flatUnit(aim) or BallMath.flatUnit(root.CFrame.LookVector) or Vector3.zAxis
	local side = teamSide(player)
	local goalCenter = if side
		then Vector3.new(-side * GameConfig.Pitch.Length / 2, 0, 0)
		else root.Position + aimFlat * 60
	local velocity, bendSide, acceleration = BallMath.curveShot(root.Position, aimFlat, goalCenter, params)
	services.BallService.KickFromCarrier(player, velocity, {
		kind = "Shot",
		style = "CurveShot",
		curve = { side = bendSide, acceleration = acceleration, seconds = params.CurveSeconds },
	})
	return nil
end

function handlers.FieldVision(_player, state, _root, _aim, params)
	state.visionUntil = now() + params.Seconds
	return { seconds = params.Seconds }
end

-- Requests ----------------------------------------------------------------------------------

local function useSlot(player: Player, slot: number, aim: Vector3?)
	local state = states[player]
	if not state or not phaseAllowsAbilities() or not player.Team then
		return
	end
	local id = state.slots[slot]
	local ability = id and ABILITIES[id]
	local handler = id and handlers[id]
	if not ability or not handler then
		return
	end
	local t = now()
	if t < state.readyAt[slot] then
		return
	end
	if ability.RequiresBall and services.BallService.GetCarrier() ~= player then
		return
	end
	if ability.RequiresBall and services.BallService.IsHandHeld() then
		return -- a keeper holding the ball can only throw or punt it
	end
	local root = services.PlayerService.GetCharacterParts(player)
	if not root then
		return
	end
	if not services.PlayerService.TrySpendStamina(player, ability.StaminaCost) then
		return
	end

	state.readyAt[slot] = t + ability.CooldownSeconds
	publish(player, state)
	services.ProgressionService.RecordAbilityUse(player, id)
	if ability.Predicted then
		-- The client moves itself for these; tell the movement guard how far is legitimate.
		local params = ability.Params
		local burstSpeed = params.Speed or params.SideSpeed
		if type(burstSpeed) == "number" and type(params.Seconds) == "number" then
			services.MovementGuardService.GrantBurst(player, burstSpeed * params.Seconds)
		end
	end
	local data = handler(player, state, root, aim or root.CFrame.LookVector, ability.Params)
	AbilityRemote:FireAllClients("Fx", id, player.UserId, data)
end

local function activateUltimate(player: Player)
	local state = states[player]
	if not state or services.MatchService.GetPhase() ~= "Playing" then
		return
	end
	if state.awakenedUntil > now() then
		return
	end
	if not services.PlayerService.GetCharacterParts(player) then
		return
	end
	if not services.EgoService.TryConsumeFull(player) then
		return
	end
	local ultimate = ULTIMATES[state.ultimate]
	state.awakenedUntil = now() + EGO.AwakeningSeconds
	createAura(player, state, ultimate.Color)
	publish(player, state)
	AbilityRemote:FireAllClients("Awakening", player.UserId, state.ultimate)
end

local function equip(player: Player, slot: number, id: string)
	local state = states[player]
	if not state then
		return
	end
	local function reply(ok: boolean, reason: string?)
		AbilityRemote:FireClient(player, "EquipResult", ok, reason)
	end
	if state.awakenedUntil > now() then
		return reply(false, "You cannot change your build while Awakened")
	end

	local slots = table.clone(state.slots)
	local ultimate = state.ultimate
	if slot == ULTIMATE_SLOT then
		ultimate = id
	else
		slots[slot] = id
	end
	local progression = services.ProgressionService
	local lockReason = progression.LockReason(player, id)
	if lockReason then
		return reply(false, lockReason)
	end
	local ok, reason = Loadout.validate(slots, ultimate, function(candidate)
		return progression.IsUnlocked(player, candidate)
	end)
	if not ok then
		return reply(false, reason)
	end

	if slot ~= ULTIMATE_SLOT and state.slots[slot] ~= id then
		state.readyAt[slot] = math.max(state.readyAt[slot], now() + AbilityConfig.EquipCooldownSeconds)
	end
	state.slots = slots
	state.ultimate = ultimate
	publish(player, state)
	progression.OnLoadoutChanged(player, slots, ultimate)
	reply(true, nil)
end

local function readSlot(value: unknown, maxSlot: number): number?
	if type(value) ~= "number" or value ~= value or value % 1 ~= 0 then
		return nil
	end
	if value < 1 or value > maxSlot then
		return nil
	end
	return value :: number
end

local function onRemote(player: Player, action: unknown, a: unknown, b: unknown)
	local anti = services.AntiExploitService
	if not anti.Allow(player, "AbilityRemote") then
		return
	end
	if action == "Use" then
		local slot = readSlot(a, SLOT_COUNT)
		if not slot then
			return anti.Reject(player, "bad ability slot")
		end
		local aim = if b ~= nil then anti.ReadDirection(player, b) else nil
		useSlot(player, slot, aim)
	elseif action == "Ultimate" then
		activateUltimate(player)
	elseif action == "Equip" then
		local slot = readSlot(a, ULTIMATE_SLOT)
		if not slot or type(b) ~= "string" or #b > 40 then
			return anti.Reject(player, "bad equip request")
		end
		equip(player, slot, b :: string)
	else
		anti.Reject(player, "unknown AbilityRemote action")
	end
end

-- Lifecycle ---------------------------------------------------------------------------------

function AbilityService.Init(allServices)
	services = allServices
end

function AbilityService.Start()
	Players.PlayerAdded:Connect(onPlayerAdded)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end
	Players.PlayerRemoving:Connect(function(player)
		local state = states[player]
		if state then
			clearAura(state)
		end
		states[player] = nil
	end)
	AbilityRemote.OnServerEvent:Connect(onRemote)
end

function AbilityService.Step(_dt: number)
	local t = now()
	for player, state in states do
		if state.awakenedUntil > 0 and t >= state.awakenedUntil then
			endAwakening(player, state)
		end
	end
end

-- Apply a saved loadout when the profile loads. Anything invalid or locked (for example an
-- ability removed in an update) falls back to the default loadout.
function AbilityService.ApplyLoadout(player: Player, slots: unknown, ultimate: unknown)
	local state = states[player]
	if not state or type(slots) ~= "table" or type(ultimate) ~= "string" then
		return
	end
	local progression = services.ProgressionService
	local ok = Loadout.validate(slots :: any, ultimate :: string, function(candidate)
		return progression.IsUnlocked(player, candidate)
	end)
	if not ok then
		return
	end
	state.slots = table.clone(slots :: any)
	state.ultimate = ultimate :: string
	publish(player, state)
end

-- Fresh cooldowns, no Awakening and no lingering effects (new match).
function AbilityService.ResetForMatch(player: Player)
	local state = states[player]
	if not state then
		return
	end
	for slot = 1, SLOT_COUNT do
		state.readyAt[slot] = 0
	end
	state.tackleImmuneUntil = 0
	state.wrongFootUntil = 0
	state.visionUntil = 0
	endAwakening(player, state)
end

-- Goals and full time end every Awakening.
function AbilityService.EndAllAwakenings()
	for player, state in states do
		if state.awakenedUntil > 0 then
			endAwakening(player, state)
		end
	end
end

-- Queries used by other services ------------------------------------------------------------

function AbilityService.IsAwakened(player: Player): boolean
	local state = states[player]
	return state ~= nil and state.awakenedUntil > now()
end

-- Multiplier on the player's walk/sprint speed.
function AbilityService.GetSpeedMultiplier(player: Player): number
	local multiplier = 1
	if isAwakenedWith(player, "PhantomRun") then
		multiplier *= ULTIMATES.PhantomRun.Params.SpeedMultiplier
	end
	-- Iron Territory slows opposing ball carriers inside its aura.
	if services.BallService.GetCarrier() == player then
		local root = services.PlayerService.GetCharacterParts(player)
		local iron = ULTIMATES.IronTerritory.Params
		if root then
			local slowed = false
			for _, other in opponentsNear(player, root.Position, iron.AuraRadius) do
				if isAwakenedWith(other, "IronTerritory") then
					slowed = true
					break
				end
			end
			-- An Awakened bot's Iron Territory does the same.
			local team = player.Team
			if not slowed and team and services.BotService.IsIronTerritoryNear(team.Name, root.Position) then
				slowed = true
			end
			if slowed then
				multiplier *= iron.AuraSlowMultiplier
			end
		end
	end
	return multiplier
end

-- True if a player on another team has Iron Territory active within its aura of `position`.
-- BotService uses this to slow a bot that is carrying the ball.
function AbilityService.IsIronTerritoryNear(teamName: string, position: Vector3): boolean
	local radius = ULTIMATES.IronTerritory.Params.AuraRadius
	for player in states do
		if player.Team and player.Team.Name ~= teamName and isAwakenedWith(player, "IronTerritory") then
			local root = services.PlayerService.GetCharacterParts(player)
			if root and BallMath.flat(root.Position - position).Magnitude <= radius then
				return true
			end
		end
	end
	return false
end

-- Phantom Run: sprint costs nothing and carrying the ball does not slow you down.
function AbilityService.IgnoresCarrySlowdown(player: Player): boolean
	return isAwakenedWith(player, "PhantomRun")
end

function AbilityService.IsSprintFree(player: Player): boolean
	return isAwakenedWith(player, "PhantomRun")
end

function AbilityService.IsTackleImmune(player: Player): boolean
	local state = states[player]
	if not state then
		return false
	end
	return now() < state.tackleImmuneUntil or isAwakenedWith(player, "PhantomRun")
end

-- Seconds of recovery for a defender who tackled into an Elastico, or nil.
function AbilityService.GetWrongFootSeconds(victim: Player): number?
	local state = states[victim]
	if state and now() < state.wrongFootUntil then
		return ABILITIES.Elastico.Params.WrongFootSeconds
	end
	return nil
end

-- Tackle range multiplier and cooldown override (nil = use BalanceConfig).
function AbilityService.GetTackleModifiers(player: Player): (number, number?)
	if isAwakenedWith(player, "IronTerritory") then
		local params = ULTIMATES.IronTerritory.Params
		return params.TackleRangeMultiplier, params.TackleCooldownSeconds
	end
	return 1, nil
end

-- Normal (charged) shots: horizontal speed multiplier and spread multiplier.
function AbilityService.GetShotModifiers(player: Player): (number, number)
	if isAwakenedWith(player, "PredatorStrike") then
		local params = ULTIMATES.PredatorStrike.Params
		return params.ShotSpeedMultiplier, params.SpreadMultiplier
	end
	return 1, 1
end

function AbilityService.GetPickupBonus(player: Player): number
	if isAwakenedWith(player, "PredatorStrike") then
		return ULTIMATES.PredatorStrike.Params.PickupRadiusBonus
	end
	return 0
end

-- Field Vision pass bonuses, or nil when inactive.
function AbilityService.GetPassModifiers(player: Player)
	local state = states[player]
	if state and now() < state.visionUntil then
		local params = ABILITIES.FieldVision.Params
		return {
			coneDegrees = params.PassConeDegrees,
			speedMultiplier = params.PassSpeedMultiplier,
			lead = params.ThroughBallLead,
		}
	end
	return nil
end

return AbilityService
