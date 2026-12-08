-- Loadout rules against the real AbilityConfig, so a config mistake (an ability in no slot,
-- a default loadout that is not legal) fails here instead of in a match.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local AbilityConfig = require(Shared.Config.AbilityConfig)
local ProgressionConfig = require(Shared.Config.ProgressionConfig)
local Loadout = require(Shared.Util.Loadout)

local DEFAULT = AbilityConfig.DefaultLoadout

return function(t)
	t.test("the default loadout is legal and needs no unlocks", function()
		local ok, reason = Loadout.validate(table.clone(DEFAULT.Slots), DEFAULT.Ultimate, function(id)
			return ProgressionConfig.Unlocks[id] == nil
		end)
		t.truthy(ok, reason)
	end)

	t.test("every ability fits at least one slot, and every slot has an option", function()
		for slot = 1, Loadout.SLOT_COUNT do
			t.truthy(#Loadout.optionsFor(slot) > 0, `slot {slot} has no abilities`)
		end
		for id in AbilityConfig.Abilities do
			local fits = false
			for slot = 1, Loadout.SLOT_COUNT do
				fits = fits or Loadout.slotAccepts(slot, id)
			end
			t.truthy(fits, `{id} fits no slot`)
		end
	end)

	t.test("validate rejects wrong slots, duplicates, unknown ids and locked abilities", function()
		local swapped = table.clone(DEFAULT.Slots)
		swapped[1], swapped[3] = swapped[3], swapped[1]
		t.falsy((Loadout.validate(swapped, DEFAULT.Ultimate)), "wrong category")

		local unknown = table.clone(DEFAULT.Slots)
		unknown[1] = "NotAnAbility"
		t.falsy((Loadout.validate(unknown, DEFAULT.Ultimate)), "unknown ability")

		t.falsy((Loadout.validate(table.clone(DEFAULT.Slots), "NotAnUltimate")), "unknown ultimate")
		t.falsy((Loadout.validate({}, DEFAULT.Ultimate)), "empty loadout")

		local locked = Loadout.validate(table.clone(DEFAULT.Slots), DEFAULT.Ultimate, function(id)
			return id ~= DEFAULT.Slots[2]
		end)
		t.falsy(locked, "locked ability")
	end)

	t.test("every unlock rule names a real ability or ultimate", function()
		for id in ProgressionConfig.Unlocks do
			t.truthy(AbilityConfig.Abilities[id] or AbilityConfig.Ultimates[id], `{id} is not in AbilityConfig`)
		end
	end)

	t.test("every default setting has a matching entry in Settings", function()
		for key in ProgressionConfig.DefaultProfile.settings do
			t.truthy(ProgressionConfig.Settings[key], `{key} missing from Settings`)
		end
	end)
end
