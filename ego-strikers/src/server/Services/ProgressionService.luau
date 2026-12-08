-- Progression on top of the saved profile: XP and levels, coins, career stats, match rewards,
-- ability unlocks and basic customization.
--
-- Match ledger: MatchService calls BeginMatch / FinishMatch. During the match, events and
-- time played are counted per UserId (not per Player object), so leaving and rejoining the
-- same match neither resets nor duplicates anything. At full time each eligible player is
-- rewarded once: the match ID is stored in the profile together with the rewards, and a
-- match ID already in the profile is never rewarded again.
--
-- Client requests on ProfileRemote (all validated here):
--   "UnlockAbility", id      spend coins to unlock an ability or ultimate early
--   "BuyColor", colorId      buy a signature colour
--   "SetColor", colorId      equip an owned colour
--   "SetNumber", n           shirt number
-- Server to the requesting client: "Result", ok, message.
-- Match rewards arrive on MatchRemote as "Rewards", summary.
--
-- Replicated per player as attributes: Level, LevelXP, LevelXPNeeded, Coins, ShirtNumber,
-- SignatureColor, and JSON strings OwnedColors, Purchased, Stats. DataStatus is set by
-- DataService ("Loading", "Saved", "NotSaving").

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AbilityConfig = require(Shared.Config.AbilityConfig)
local GameConfig = require(Shared.Config.GameConfig)
local ProgressionConfig = require(Shared.Config.ProgressionConfig)
local Progression = require(Shared.Util.Progression)

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local ProfileRemote = Remotes:WaitForChild("ProfileRemote")
local MatchRemote = Remotes:WaitForChild("MatchRemote")

local LEVELS = ProgressionConfig.Levels
local REWARDS = ProgressionConfig.Rewards
local UNLOCKS = ProgressionConfig.Unlocks
local COLORS = ProgressionConfig.Colors

local ProgressionService = {}

type Entry = {
	userId: number,
	teamName: string?,
	seconds: number,
	events: { [string]: number },
	abilityUses: { [string]: number },
}
type Match = { id: string, entries: { [number]: Entry } }

local services
local currentMatch: Match? = nil

local function levelOf(data): number
	return (Progression.levelFromTotalXp(data.totalXp, LEVELS))
end

local function displayName(id: string): string
	local def = AbilityConfig.Abilities[id] or AbilityConfig.Ultimates[id]
	return if def then def.Name else id
end

local function publish(player: Player, data)
	local level, into, needed = Progression.levelFromTotalXp(data.totalXp, LEVELS)
	player:SetAttribute("Level", level)
	player:SetAttribute("LevelXP", into)
	player:SetAttribute("LevelXPNeeded", needed)
	player:SetAttribute("Coins", data.coins)
	player:SetAttribute("ShirtNumber", data.cosmetics.shirtNumber)
	player:SetAttribute("SignatureColor", data.cosmetics.signatureColor)
	player:SetAttribute("OwnedColors", HttpService:JSONEncode(data.cosmetics.ownedColors))
	player:SetAttribute("Purchased", HttpService:JSONEncode(data.purchased))
	player:SetAttribute("Stats", HttpService:JSONEncode(data.stats))
	player:SetAttribute("Settings", HttpService:JSONEncode(data.settings))
end

-- Loaded data is untrusted in shape: repair anything out of range before using it.
local function sanitize(data)
	data.totalXp = math.max(0, math.floor(tonumber(data.totalXp) or 0))
	data.coins = math.max(0, math.floor(tonumber(data.coins) or 0))
	local cosmetics = data.cosmetics
	local number = math.floor(tonumber(cosmetics.shirtNumber) or 10)
	cosmetics.shirtNumber = math.clamp(number, ProgressionConfig.ShirtNumberMin, ProgressionConfig.ShirtNumberMax)
	local owned = {}
	for _, id in cosmetics.ownedColors do
		if COLORS[id] and not table.find(owned, id) then
			table.insert(owned, id)
		end
	end
	for id, color in COLORS do
		if color.Cost == 0 and not table.find(owned, id) then
			table.insert(owned, id)
		end
	end
	cosmetics.ownedColors = owned
	if not table.find(owned, cosmetics.signatureColor) then
		cosmetics.signatureColor = ProgressionConfig.DefaultProfile.cosmetics.signatureColor
	end
	-- Settings: keep only known keys with values of the right kind.
	local settings = {}
	local stored = if type(data.settings) == "table" then data.settings else {}
	for key, spec in ProgressionConfig.Settings do
		local value = stored[key]
		local default = ProgressionConfig.DefaultProfile.settings[key]
		if spec.Type == "level" then
			settings[key] = math.clamp(math.floor(tonumber(value) or default), 0, 10)
		else
			settings[key] = if type(value) == "boolean" then value else default
		end
	end
	data.settings = settings
end

local function onProfileLoaded(player: Player, profile)
	sanitize(profile.data)
	publish(player, profile.data)
	local loadout = profile.data.loadout
	services.AbilityService.ApplyLoadout(player, loadout.slots, loadout.ultimate)
end

-- Match ledger ------------------------------------------------------------------------------

local function entryFor(player: Player): Entry?
	local match = currentMatch
	if not match then
		return nil
	end
	local entry = match.entries[player.UserId]
	if not entry then
		entry = { userId = player.UserId, teamName = nil, seconds = 0, events = {}, abilityUses = {} }
		match.entries[player.UserId] = entry
	end
	return entry
end

function ProgressionService.BeginMatch()
	currentMatch = { id = HttpService:GenerateGUID(false), entries = {} }
end

function ProgressionService.AbandonMatch()
	currentMatch = nil
end

function ProgressionService.RecordEvent(player: Player, event: string)
	local entry = entryFor(player)
	if entry and ProgressionConfig.StatKeys[event] then
		entry.events[event] = (entry.events[event] or 0) + 1
	end
end

-- This match's recorded events for a player ({ Goal = 2, ... }), or nil outside a match.
-- Kept by user id, so it survives a disconnect and rejoin.
function ProgressionService.GetMatchEvents(player: Player): { [string]: number }?
	local match = currentMatch
	local entry = match and match.entries[player.UserId]
	return if entry then table.clone(entry.events) else nil
end

function ProgressionService.RecordAbilityUse(player: Player, abilityId: string)
	if services.MatchService.GetPhase() ~= "Playing" then
		return
	end
	local entry = entryFor(player)
	if entry then
		entry.abilityUses[abilityId] = (entry.abilityUses[abilityId] or 0) + 1
	end
end

local function outcomeFor(teamName: string?, scores: { [string]: number }): string
	if not teamName or scores[teamName] == nil then
		return "Loss"
	end
	local mine = scores[teamName]
	local best = -math.huge
	for name, score in scores do
		if name ~= teamName then
			best = math.max(best, score)
		end
	end
	return if mine > best then "Win" elseif mine == best then "Draw" else "Loss"
end

-- Applies one player's rewards to their profile. Returns the summary sent to the client.
local function grant(player: Player, profile, match: Match, entry: Entry, outcome: string, rating: number, isMvp: boolean)
	local data = profile.data
	local levelBefore = levelOf(data)
	local fraction = entry.seconds / GameConfig.MatchSeconds
	local xp, coins = Progression.matchRewards(entry.events, outcome, isMvp, fraction, REWARDS)

	-- Mark the match first; it is saved in the same write as the rewards.
	table.insert(data.rewardedMatches, match.id)
	while #data.rewardedMatches > ProgressionConfig.Data.RewardedMatchesKept do
		table.remove(data.rewardedMatches, 1)
	end

	data.totalXp += xp
	local levelAfter = levelOf(data)
	local levelUpCoins = (levelAfter - levelBefore) * LEVELS.LevelUpCoins
	data.coins += coins + levelUpCoins

	local stats = data.stats
	stats.matches += 1
	if outcome == "Win" then
		stats.wins += 1
	elseif outcome == "Draw" then
		stats.draws += 1
	else
		stats.losses += 1
	end
	if isMvp then
		stats.mvps += 1
	end
	for event, count in entry.events do
		local key = ProgressionConfig.StatKeys[event]
		if key then
			stats[key] = (stats[key] or 0) + count
		end
	end
	for abilityId, count in entry.abilityUses do
		stats.abilityUses[abilityId] = (stats.abilityUses[abilityId] or 0) + count
	end

	local unlocked = {}
	for id, rule in UNLOCKS do
		if rule.Level > levelBefore and rule.Level <= levelAfter and not data.purchased[id] then
			table.insert(unlocked, displayName(id))
		end
	end
	table.sort(unlocked)

	publish(player, data)
	services.DataService.SaveSoon(player)
	if profile.persistent then
		services.LeaderboardService.Submit(player.UserId, data)
	end

	return {
		eligible = true,
		outcome = outcome,
		rating = rating,
		mvp = isMvp,
		xp = xp,
		coins = coins,
		levelBefore = levelBefore,
		levelAfter = levelAfter,
		levelUpCoins = levelUpCoins,
		unlocked = unlocked,
		events = entry.events,
		saved = profile.persistent,
	}
end

-- Full time. scores: { [teamName] = goals }.
function ProgressionService.FinishMatch(scores: { [string]: number })
	local match = currentMatch
	currentMatch = nil
	if not match then
		return
	end

	local onPitch = 0
	for _, player in Players:GetPlayers() do
		if player.Team then
			onPitch += 1
		end
	end
	local enoughPlayers = onPitch >= REWARDS.MinPlayersForRewards

	-- Work out who is eligible and their rating, then the MVP among them.
	local candidates = {}
	for _, player in Players:GetPlayers() do
		local entry = match.entries[player.UserId]
		local profile = services.DataService.GetProfile(player)
		if not entry or not profile then
			continue
		end
		local reason = nil
		if table.find(profile.data.rewardedMatches, match.id) then
			reason = "Already rewarded for this match."
		elseif not enoughPlayers then
			reason = `Rewards need at least {REWARDS.MinPlayersForRewards} players in the match.`
		elseif entry.seconds < REWARDS.MinSecondsPlayed then
			reason = `Play at least {REWARDS.MinSecondsPlayed} seconds of a match to earn rewards.`
		end
		local outcome = outcomeFor(entry.teamName, scores)
		table.insert(candidates, {
			player = player,
			profile = profile,
			entry = entry,
			reason = reason,
			outcome = outcome,
			rating = Progression.rating(entry.events, entry.seconds, outcome, ProgressionConfig.Rating),
		})
	end

	local mvp = nil
	for _, candidate in candidates do
		if not candidate.reason and (not mvp or candidate.rating > mvp.rating) then
			mvp = candidate
		end
	end

	for _, candidate in candidates do
		local summary
		if candidate.reason then
			summary = {
				eligible = false,
				reason = candidate.reason,
				outcome = candidate.outcome,
				rating = candidate.rating,
				events = candidate.entry.events,
			}
		else
			summary = grant(
				candidate.player,
				candidate.profile,
				match,
				candidate.entry,
				candidate.outcome,
				candidate.rating,
				candidate == mvp
			)
		end
		MatchRemote:FireClient(candidate.player, "Rewards", summary)
	end
end

-- Unlocks, shop and cosmetics ---------------------------------------------------------------

function ProgressionService.IsUnlocked(player: Player, id: string): boolean
	local profile = services.DataService.GetProfile(player)
	if not profile then
		return UNLOCKS[id] == nil -- profile still loading: only the starting set
	end
	return Progression.isUnlocked(id, levelOf(profile.data), profile.data.purchased, UNLOCKS)
end

-- Why an id is locked, for messages. nil if unlocked or unknown.
function ProgressionService.LockReason(player: Player, id: string): string?
	local rule = UNLOCKS[id]
	if not rule or ProgressionService.IsUnlocked(player, id) then
		return nil
	end
	return `{displayName(id)} unlocks at level {rule.Level}, or for {rule.Coins} coins in the shop.`
end

-- AbilityService reports every accepted loadout change so it is saved with the profile.
function ProgressionService.OnLoadoutChanged(player: Player, slots: { string }, ultimate: string)
	local profile = services.DataService.GetProfile(player)
	if profile then
		profile.data.loadout = { slots = table.clone(slots), ultimate = ultimate }
	end
end

local function reply(player: Player, ok: boolean, message: string)
	ProfileRemote:FireClient(player, "Result", ok, message)
end

local function unlockAbility(player: Player, profile, id: string)
	local rule = UNLOCKS[id]
	local data = profile.data
	if not rule or not (AbilityConfig.Abilities[id] or AbilityConfig.Ultimates[id]) then
		return reply(player, false, "That cannot be unlocked.")
	end
	if Progression.isUnlocked(id, levelOf(data), data.purchased, UNLOCKS) then
		return reply(player, false, `{displayName(id)} is already unlocked.`)
	end
	if data.coins < rule.Coins then
		return reply(player, false, `You need {rule.Coins - data.coins} more coins.`)
	end
	data.coins -= rule.Coins
	data.purchased[id] = true
	publish(player, data)
	services.DataService.SaveSoon(player)
	reply(player, true, `Unlocked {displayName(id)}. Equip it in the loadout menu.`)
end

local function buyColor(player: Player, profile, id: string)
	local color = COLORS[id]
	local cosmetics = profile.data.cosmetics
	if not color then
		return reply(player, false, "Unknown colour.")
	end
	if table.find(cosmetics.ownedColors, id) then
		return reply(player, false, `You already own {color.Name}.`)
	end
	if profile.data.coins < color.Cost then
		return reply(player, false, `You need {color.Cost - profile.data.coins} more coins.`)
	end
	profile.data.coins -= color.Cost
	table.insert(cosmetics.ownedColors, id)
	cosmetics.signatureColor = id
	publish(player, profile.data)
	services.DataService.SaveSoon(player)
	reply(player, true, `Bought and equipped {color.Name}.`)
end

local function setColor(player: Player, profile, id: string)
	local cosmetics = profile.data.cosmetics
	if not COLORS[id] or not table.find(cosmetics.ownedColors, id) then
		return reply(player, false, "You do not own that colour.")
	end
	cosmetics.signatureColor = id
	publish(player, profile.data)
	reply(player, true, `Signature colour: {COLORS[id].Name}.`)
end

local function setNumber(player: Player, profile, value: number)
	if value % 1 ~= 0 or value < ProgressionConfig.ShirtNumberMin or value > ProgressionConfig.ShirtNumberMax then
		return reply(player, false, "Pick a shirt number from 1 to 99.")
	end
	profile.data.cosmetics.shirtNumber = value
	publish(player, profile.data)
	reply(player, true, `Shirt number {value}.`)
end

-- Settings are presentation-only, so they are stored as sent once the type checks pass.
local function setSetting(player: Player, profile, key: unknown, value: unknown)
	local spec = if type(key) == "string" then ProgressionConfig.Settings[key] else nil
	if not spec then
		return services.AntiExploitService.Reject(player, "unknown setting")
	end
	if spec.Type == "level" then
		if type(value) ~= "number" or value ~= value or value % 1 ~= 0 or value < 0 or value > 10 then
			return services.AntiExploitService.Reject(player, "bad setting value")
		end
	elseif type(value) ~= "boolean" then
		return services.AntiExploitService.Reject(player, "bad setting value")
	end
	profile.data.settings[key :: string] = value
	publish(player, profile.data)
end

local function onRemote(player: Player, action: unknown, value: unknown, extra: unknown)
	local anti = services.AntiExploitService
	if not anti.Allow(player, "ProfileRemote") then
		return
	end
	local profile = services.DataService.GetProfile(player)
	if not profile then
		return reply(player, false, "Your profile is still loading.")
	end
	if action == "SetSetting" then
		return setSetting(player, profile, value, extra)
	end
	if action == "SetNumber" then
		if type(value) ~= "number" or value ~= value then
			return anti.Reject(player, "bad shirt number")
		end
		return setNumber(player, profile, value :: number)
	end
	if type(value) ~= "string" or #value > 40 then
		return anti.Reject(player, "bad ProfileRemote payload")
	end
	local id = value :: string
	if action == "UnlockAbility" then
		unlockAbility(player, profile, id)
	elseif action == "BuyColor" then
		buyColor(player, profile, id)
	elseif action == "SetColor" then
		setColor(player, profile, id)
	else
		anti.Reject(player, "unknown ProfileRemote action")
	end
end

-- Lifecycle ---------------------------------------------------------------------------------

function ProgressionService.Init(allServices)
	services = allServices
end

function ProgressionService.Start()
	services.DataService.OnLoaded(onProfileLoaded)
	ProfileRemote.OnServerEvent:Connect(onRemote)
end

-- Count time on the pitch while the clock runs.
function ProgressionService.Step(dt: number)
	if not currentMatch or services.MatchService.GetPhase() ~= "Playing" then
		return
	end
	for _, player in Players:GetPlayers() do
		if player.Team then
			local entry = entryFor(player)
			if entry then
				entry.seconds += dt
				entry.teamName = player.Team.Name
			end
		end
	end
end

return ProgressionService
