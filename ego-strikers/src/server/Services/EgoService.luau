-- The EGO meter. Other services report validated gameplay events with AddGain; this service
-- applies the gain table, the per-minute caps and the "only while the clock runs" rule.
-- The meter is replicated as the player's "Ego" attribute.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AbilityConfig = require(Shared.Config.AbilityConfig)

local EGO = AbilityConfig.Ego
local WINDOW_SECONDS = 60

local EgoService = {}

type GainRecord = { time: number, amount: number }
type EgoState = { meter: number, recent: { [string]: { GainRecord } } }

local services
local states: { [Player]: EgoState } = {}

local function publish(player: Player, state: EgoState)
	player:SetAttribute("Ego", math.floor(state.meter + 0.5))
end

local function onPlayerAdded(player: Player)
	local state = { meter = 0, recent = {} }
	states[player] = state
	publish(player, state)
end

-- How much of `event` the player earned in the last minute, after pruning old records.
local function recentTotal(state: EgoState, event: string, now: number): number
	local records = state.recent[event]
	if not records then
		return 0
	end
	local total = 0
	local kept = {}
	for _, record in records do
		if now - record.time < WINDOW_SECONDS then
			total += record.amount
			table.insert(kept, record)
		end
	end
	state.recent[event] = kept
	return total
end

function EgoService.Init(allServices)
	services = allServices
end

function EgoService.Start()
	Players.PlayerAdded:Connect(onPlayerAdded)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end
	Players.PlayerRemoving:Connect(function(player)
		states[player] = nil
	end)
end

-- Award EGO for a server-validated event. Returns the amount actually added.
function EgoService.AddGain(player: Player, event: string): number
	local state = states[player]
	local gain = EGO.Gains[event]
	if not state or not gain or player.Parent == nil then
		return 0
	end
	if services.MatchService.GetPhase() ~= "Playing" then
		return 0
	end
	if services.AbilityService.IsAwakened(player) then
		return 0 -- no recharge during Awakening
	end

	local now = Workspace:GetServerTimeNow()
	local cap = EGO.MaxGainPerMinute[event]
	if cap then
		gain = math.min(gain, cap - recentTotal(state, event, now))
		if gain <= 0 then
			return 0
		end
		local records = state.recent[event] or {}
		table.insert(records, { time = now, amount = gain })
		state.recent[event] = records
	end

	local before = state.meter
	state.meter = math.min(EGO.MeterMax, state.meter + gain)
	publish(player, state)
	return state.meter - before
end

function EgoService.IsFull(player: Player): boolean
	local state = states[player]
	return state ~= nil and state.meter >= EGO.MeterMax
end

-- Empties a full meter. Returns false (and changes nothing) if it was not full.
function EgoService.TryConsumeFull(player: Player): boolean
	local state = states[player]
	if not state or state.meter < EGO.MeterMax then
		return false
	end
	state.meter = 0
	publish(player, state)
	return true
end

function EgoService.Reset(player: Player)
	local state = states[player]
	if state then
		state.meter = 0
		table.clear(state.recent)
		publish(player, state)
	end
end

return EgoService
