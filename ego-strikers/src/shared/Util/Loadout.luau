-- Pure loadout rules, shared by the server (authoritative) and the loadout menu (display).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AbilityConfig = require(ReplicatedStorage:WaitForChild("Shared").Config.AbilityConfig)

local Loadout = {}

Loadout.SLOT_COUNT = #AbilityConfig.Slots
Loadout.ULTIMATE_SLOT = Loadout.SLOT_COUNT + 1

function Loadout.slotAccepts(slot: number, abilityId: string): boolean
	local slotInfo = AbilityConfig.Slots[slot]
	local ability = AbilityConfig.Abilities[abilityId]
	if not slotInfo or not ability then
		return false
	end
	return table.find(slotInfo.Categories, ability.Category) ~= nil
end

function Loadout.power(slots: { string }): number
	local total = 0
	for _, id in slots do
		local ability = AbilityConfig.Abilities[id]
		if ability then
			total += ability.Power
		end
	end
	return total
end

-- Returns true, or false and a player-facing reason.
-- isUnlocked (optional): returns whether the player owns an ability or ultimate id.
function Loadout.validate(slots: { string }, ultimate: string, isUnlocked: ((string) -> boolean)?): (boolean, string?)
	for slot = 1, Loadout.SLOT_COUNT do
		local id = slots[slot]
		if type(id) ~= "string" or not Loadout.slotAccepts(slot, id) then
			return false, `Slot {slot} cannot hold that ability`
		end
		if isUnlocked and not isUnlocked(id) then
			return false, `{AbilityConfig.Abilities[id].Name} is locked`
		end
		for other = 1, slot - 1 do
			if slots[other] == id then
				return false, "An ability can only be equipped once"
			end
		end
	end
	if type(ultimate) ~= "string" or AbilityConfig.Ultimates[ultimate] == nil then
		return false, "Unknown ultimate"
	end
	if isUnlocked and not isUnlocked(ultimate) then
		return false, `{AbilityConfig.Ultimates[ultimate].Name} is locked`
	end
	local power = Loadout.power(slots)
	if power > AbilityConfig.MaxBuildPower then
		return false, `Build power {power} is over the limit of {AbilityConfig.MaxBuildPower}`
	end
	return true, nil
end

-- Abilities that can go in a slot, in a stable order (by name).
function Loadout.optionsFor(slot: number): { string }
	local ids = {}
	for id in AbilityConfig.Abilities do
		if Loadout.slotAccepts(slot, id) then
			table.insert(ids, id)
		end
	end
	table.sort(ids, function(a, b)
		return AbilityConfig.Abilities[a].Name < AbilityConfig.Abilities[b].Name
	end)
	return ids
end

function Loadout.ultimateOptions(): { string }
	local ids = {}
	for id in AbilityConfig.Ultimates do
		table.insert(ids, id)
	end
	table.sort(ids, function(a, b)
		return AbilityConfig.Ultimates[a].Name < AbilityConfig.Ultimates[b].Name
	end)
	return ids
end

return Loadout
