-- Levels, rewards, ratings and unlock rules. Uses its own small tuning tables, so changing
-- ProgressionConfig for balance never breaks these tests.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Progression = require(ReplicatedStorage:WaitForChild("Shared").Util.Progression)

local LEVELS = { MaxLevel = 5, Base = 100, Growth = 50 }
local REWARDS = {
	BaseXp = 50,
	OutcomeXp = { Win = 50, Draw = 25, Loss = 0 },
	XpPerEvent = { Goal = 20, Assist = 15 },
	MaxXpPerMatch = 400,
	BaseCoins = 20,
	OutcomeCoins = { Win = 20, Draw = 10, Loss = 0 },
	MvpCoins = 15,
	XpPerBonusCoin = 10,
	MaxBonusCoins = 40,
}
local RATING = { Base = 6, PerEvent = { Goal = 1 }, WinBonus = 0.5, ReferenceMinutes = 5, Min = 3, Max = 10 }

return function(t)
	t.test("xpForLevel grows by Growth each level", function()
		t.equal(Progression.xpForLevel(1, LEVELS), 100)
		t.equal(Progression.xpForLevel(3, LEVELS), 200)
	end)

	t.test("levelFromTotalXp at level boundaries", function()
		local level, into, needed = Progression.levelFromTotalXp(0, LEVELS)
		t.equal(level, 1)
		t.equal(into, 0)
		t.equal(needed, 100)

		level, into, needed = Progression.levelFromTotalXp(99, LEVELS)
		t.equal(level, 1, "99 xp")
		t.equal(into, 99)

		level, into, needed = Progression.levelFromTotalXp(100, LEVELS)
		t.equal(level, 2, "100 xp")
		t.equal(into, 0)
		t.equal(needed, 150)

		level, into, needed = Progression.levelFromTotalXp(250, LEVELS)
		t.equal(level, 3, "250 xp")
		t.equal(needed, 200)
	end)

	t.test("levelFromTotalXp stops at MaxLevel and ignores negative XP", function()
		local level, into, needed = Progression.levelFromTotalXp(1e6, LEVELS)
		t.equal(level, 5)
		t.equal(into, 0)
		t.equal(needed, 0)
		level = Progression.levelFromTotalXp(-5, LEVELS)
		t.equal(level, 1)
	end)

	t.test("matchRewards adds outcome, events and MVP", function()
		local xp, coins = Progression.matchRewards({ Goal = 2, Assist = 1 }, "Win", true, 1, REWARDS)
		t.equal(xp, 155) -- 50 base + 50 win + 55 events
		t.equal(coins, 60) -- 20 base + 20 win + 5 bonus + 15 MVP
	end)

	t.test("matchRewards scales XP for late joiners but never below a quarter", function()
		local xp, coins = Progression.matchRewards({}, "Loss", false, 0.1, REWARDS)
		t.equal(xp, 12) -- floor(50 * 0.25)
		t.equal(coins, 20)
	end)

	t.test("matchRewards caps XP and bonus coins", function()
		local xp, coins = Progression.matchRewards({ Goal = 100 }, "Draw", false, 1, REWARDS)
		t.equal(xp, 400)
		t.equal(coins, 70) -- 20 base + 10 draw + 40 capped bonus
	end)

	t.test("rating", function()
		t.near(Progression.rating({ Goal = 2 }, 300, "Win", RATING), 8.5)
		t.near(Progression.rating({}, 300, "Loss", RATING), 6)
		t.near(Progression.rating({ Goal = 10 }, 300, "Win", RATING), 10, nil, "clamped to Max")
		-- A one-minute cameo is scaled up, but by no more than 2x.
		t.near(Progression.rating({ Goal = 1 }, 60, "Loss", RATING), 8)
	end)

	t.test("isUnlocked", function()
		local unlocks = { Dash = { Level = 3, Coins = 300 } }
		t.falsy(Progression.isUnlocked("Dash", 2, {}, unlocks))
		t.truthy(Progression.isUnlocked("Dash", 3, {}, unlocks))
		t.truthy(Progression.isUnlocked("Dash", 1, { Dash = true }, unlocks))
		t.truthy(Progression.isUnlocked("Anything", 1, {}, unlocks), "no rule means unlocked")
	end)

	t.test("reconcile fills missing keys and keeps existing values", function()
		local defaults = { a = 5, b = 2, nested = { x = 9, y = 3 }, list = { 1, 2 } }
		local data = Progression.reconcile({ a = 1, nested = { x = 1 } }, defaults)
		t.equal(data.a, 1)
		t.equal(data.b, 2)
		t.equal(data.nested.x, 1)
		t.equal(data.nested.y, 3)
		t.equal(data.list[2], 2)
		t.truthy(data.list ~= defaults.list, "defaults must be copied, not shared")
	end)

	t.test("deepCopy makes an independent copy", function()
		local original = { inner = { value = 1 } }
		local copy = Progression.deepCopy(original)
		copy.inner.value = 2
		t.equal(original.inner.value, 1)
	end)
end
