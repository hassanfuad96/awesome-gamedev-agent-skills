local ReplicatedStorage = game:GetService("ReplicatedStorage")
local BotDifficulty = require(ReplicatedStorage:WaitForChild("Shared").Util.BotDifficulty)

local SETTINGS = {
	Level = "Normal",
	Order = { "Easy", "Normal", "Hard" },
	Levels = {
		Easy = { Bots = { TackleChance = 0.3 }, Keeper = { ReactionSeconds = 0.4 } },
		Normal = {},
		Hard = { Bots = { TackleChance = 0.8, Pressers = 3 } },
	},
}
local BOTS = table.freeze({ TackleChance = 0.6, Pressers = 2, ShootRange = 60 })
local KEEPER = table.freeze({ ReactionSeconds = 0.2, SprintSpeed = 24 })

return function(t)
	t.test("resolve applies a level's overrides and keeps the rest", function()
		local bots, keeper, used = BotDifficulty.resolve(SETTINGS, "Easy", BOTS, KEEPER)
		t.equal(used, "Easy")
		t.near(bots.TackleChance, 0.3)
		t.equal(bots.Pressers, 2)
		t.equal(bots.ShootRange, 60)
		t.near(keeper.ReactionSeconds, 0.4)
		t.equal(keeper.SprintSpeed, 24)
	end)

	t.test("resolve leaves the base tables alone", function()
		BotDifficulty.resolve(SETTINGS, "Hard", BOTS, KEEPER)
		t.near(BOTS.TackleChance, 0.6)
		t.equal(BOTS.Pressers, 2)
	end)

	t.test("a level with no overrides is the base numbers", function()
		local bots, keeper = BotDifficulty.resolve(SETTINGS, "Normal", BOTS, KEEPER)
		t.near(bots.TackleChance, 0.6)
		t.near(keeper.ReactionSeconds, 0.2)
	end)

	t.test("tally: most votes wins, bad votes are ignored", function()
		t.equal(BotDifficulty.tally(SETTINGS, { "Hard", "Hard", "Easy" }, "Normal"), "Hard")
		t.equal(BotDifficulty.tally(SETTINGS, { "Hard" }, "Normal"), "Hard")
		t.equal(BotDifficulty.tally(SETTINGS, { "Hard", "Nope", 7, "Nope" }, "Normal"), "Hard")
	end)

	t.test("tally: no votes or a tie with the current level changes nothing", function()
		t.equal(BotDifficulty.tally(SETTINGS, {}, "Normal"), "Normal")
		t.equal(BotDifficulty.tally(SETTINGS, { "Nope" }, "Hard"), "Hard")
		t.equal(BotDifficulty.tally(SETTINGS, { "Hard", "Normal" }, "Normal"), "Normal")
		t.equal(BotDifficulty.tally(SETTINGS, { "Hard", "Easy" }, "Hard"), "Hard")
	end)

	t.test("tally: a tie between other levels goes to the easier one", function()
		t.equal(BotDifficulty.tally(SETTINGS, { "Hard", "Easy" }, "Normal"), "Easy")
	end)

	t.test("an unknown level falls back to the default", function()
		local bots, _, used = BotDifficulty.resolve(SETTINGS, "Impossible", BOTS, KEEPER)
		t.equal(used, "Normal")
		t.near(bots.TackleChance, 0.6)
		local _, _, fromNil = BotDifficulty.resolve(SETTINGS, nil, BOTS, KEEPER)
		t.equal(fromNil, "Normal")
		t.falsy(BotDifficulty.isLevel(SETTINGS, 5))
		t.truthy(BotDifficulty.isLevel(SETTINGS, "Hard"))
	end)
end
