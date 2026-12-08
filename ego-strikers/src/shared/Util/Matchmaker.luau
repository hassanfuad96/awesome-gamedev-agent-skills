--!strict
-- Pure matchmaking rules: who gets grouped into a match, and how they are split into teams.
-- No services, so it is unit-tested.

local Matchmaker = {}

export type Entry = { userId: number, joinedAt: number }
export type Rules = {
	FullSize: number,
	MinPlayers: number,
	RelaxAfterSeconds: number,
	RequireEvenTeams: boolean,
}

-- entries must be sorted oldest first. Returns the user ids for one match, or nil if nobody
-- should be matched yet. Call again with the remaining entries to form more matches.
function Matchmaker.pick(entries: { Entry }, now: number, rules: Rules): { number }?
	local count = #entries
	local take = 0
	if count >= rules.FullSize then
		take = rules.FullSize
	elseif count >= rules.MinPlayers and now - entries[1].joinedAt >= rules.RelaxAfterSeconds then
		take = count
		if rules.RequireEvenTeams and take % 2 == 1 then
			take -= 1
		end
		if take < rules.MinPlayers then
			return nil
		end
	else
		return nil
	end
	local picked = table.create(take)
	for index = 1, take do
		picked[index] = entries[index].userId
	end
	return picked
end

-- Alternates players between the teams in queue order. Keys are user ids as strings,
-- because MemoryStore only stores string keys.
function Matchmaker.splitTeams(userIds: { number }, teamNames: { string }): { [string]: string }
	local teams: { [string]: string } = {}
	for index, userId in userIds do
		teams[tostring(userId)] = teamNames[(index - 1) % #teamNames + 1]
	end
	return teams
end

return Matchmaker
