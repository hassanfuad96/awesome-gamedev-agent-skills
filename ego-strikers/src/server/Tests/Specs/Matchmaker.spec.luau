-- Who gets grouped into a match, and how they are split into teams.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Matchmaker = require(ReplicatedStorage:WaitForChild("Shared").Util.Matchmaker)

local RULES = { FullSize = 4, MinPlayers = 2, RelaxAfterSeconds = 30, RequireEvenTeams = true }

-- n players who joined one second apart, starting at time `first`.
local function entries(n: number, first: number)
	local list = {}
	for index = 1, n do
		list[index] = { userId = 100 + index, joinedAt = first + index - 1 }
	end
	return list
end

return function(t)
	t.test("a full queue makes a match at once, oldest players first", function()
		local picked = Matchmaker.pick(entries(6, 1000), 1000, RULES)
		t.truthy(picked)
		t.equal(#(picked :: { number }), 4)
		t.equal((picked :: { number })[1], 101)
		t.equal((picked :: { number })[4], 104)
	end)

	t.test("a short queue waits until the oldest player has waited long enough", function()
		t.equal(Matchmaker.pick(entries(3, 1000), 1010, RULES), nil)
		local picked = Matchmaker.pick(entries(2, 1000), 1030, RULES)
		t.equal(#(picked :: { number }), 2)
	end)

	t.test("an odd short queue leaves the newest player waiting", function()
		local picked = Matchmaker.pick(entries(3, 1000), 1040, RULES)
		t.equal(#(picked :: { number }), 2)
		t.equal((picked :: { number })[2], 102)
	end)

	t.test("one player alone is never matched", function()
		t.equal(Matchmaker.pick(entries(1, 1000), 5000, RULES), nil)
		t.equal(Matchmaker.pick({}, 5000, RULES), nil)
	end)

	t.test("odd teams are allowed when RequireEvenTeams is off", function()
		local rules = table.clone(RULES)
		rules.RequireEvenTeams = false
		local picked = Matchmaker.pick(entries(3, 1000), 1040, rules)
		t.equal(#(picked :: { number }), 3)
	end)

	t.test("splitTeams alternates and uses string keys", function()
		local teams = Matchmaker.splitTeams({ 11, 12, 13, 14 }, { "Blue", "Red" })
		t.equal(teams["11"], "Blue")
		t.equal(teams["12"], "Red")
		t.equal(teams["13"], "Blue")
		t.equal(teams["14"], "Red")
	end)
end
