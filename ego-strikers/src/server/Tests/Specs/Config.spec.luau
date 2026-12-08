-- Checks that the config files agree with each other.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared.Config.GameConfig)
local MatchmakingConfig = require(Shared.Config.MatchmakingConfig)
local KitConfig = require(Shared.Config.KitConfig)
local AbilityConfig = require(Shared.Config.AbilityConfig)
local BalanceConfig = require(Shared.Config.BalanceConfig)

return function(t)
	t.test("there is a formation slot for every player on a team", function()
		t.truthy(#GameConfig.Formation >= GameConfig.TeamSize, "add Formation slots or lower TeamSize")
	end)

	t.test("formation slots are inside their own half", function()
		for index, slot in GameConfig.Formation do
			t.truthy(slot.Depth > 0 and slot.Depth < 1, `slot {index} Depth`)
			t.truthy(math.abs(slot.Lateral) < 1, `slot {index} Lateral`)
		end
	end)

	t.test("at kickoff everyone but the kicker is outside the centre circle", function()
		local pitch = GameConfig.Pitch
		for index, slot in GameConfig.Formation do
			local x = slot.Depth * pitch.Length / 2
			local z = slot.Lateral * pitch.Width / 2
			t.truthy(math.sqrt(x * x + z * z) >= pitch.CenterCircleRadius, `slot {index} is inside the circle`)
		end
	end)

	t.test("the penalty box fits on the pitch and around the goal", function()
		local pitch = GameConfig.Pitch
		t.truthy(pitch.PenaltyWidth > pitch.GoalWidth)
		t.truthy(pitch.PenaltyWidth < pitch.Width)
		t.truthy(pitch.PenaltyDepth < pitch.Length / 2)
	end)

	t.test("every team has a kit, and every slot a different shirt number", function()
		for _, team in GameConfig.Teams do
			t.truthy(KitConfig.Teams[team.Name], `no kit for {team.Name}`)
		end
		local seen = {}
		for index = 1, GameConfig.TeamSize do
			local number = KitConfig.Numbers[index]
			t.truthy(number, `no shirt number for slot {index}`)
			t.falsy(seen[number], `shirt number {number} is used twice`)
			seen[number] = true
		end
	end)

	t.test("bot loadouts use abilities that exist and that bots know how to use", function()
		local usable = { LightningDash = true, QuickTurn = true, Elastico = true, PowerShot = true, CurveShot = true }
		for role, ids in BalanceConfig.Bots.Loadouts do
			for _, id in ids do
				t.truthy(AbilityConfig.Abilities[id], `{role}: unknown ability {id}`)
				t.truthy(usable[id], `{role}: bots cannot use {id}`)
			end
		end
	end)

	t.test("bot ultimates exist", function()
		for role, id in BalanceConfig.Bots.Ultimates do
			t.truthy(AbilityConfig.Ultimates[id], `{role}: unknown ultimate {id}`)
		end
	end)

	t.test("bot difficulty levels only override numbers that exist", function()
		local settings = BalanceConfig.BotDifficulty
		t.truthy(settings.Levels[settings.Level], "the default level is not defined")
		for _, name in settings.Order do
			t.truthy(settings.Levels[name], `Order lists {name}, which is not a level`)
		end
		for name, level in settings.Levels do
			t.truthy(table.find(settings.Order, name), `{name} is missing from Order`)
			for key in level.Bots or {} do
				t.truthy(BalanceConfig.Bots[key] ~= nil, `{name}: Bots has no {key}`)
			end
			for key in level.Keeper or {} do
				t.truthy(BalanceConfig.GoalkeeperBot[key] ~= nil, `{name}: GoalkeeperBot has no {key}`)
			end
		end
	end)

	t.test("a full match is two full teams", function()
		t.equal(MatchmakingConfig.FullSize, GameConfig.TeamSize * 2)
	end)
end
