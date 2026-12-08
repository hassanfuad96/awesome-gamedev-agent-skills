-- Cross-server matchmaking and rejoining. What this server does depends on its role:
--
--   Lobby (public server)
--     Players ask to queue on MatchmakingRemote. The queue is a MemoryStore sorted map shared
--     by all servers. One lobby server at a time holds the "leader" lock; it groups queued
--     players (Matchmaker.pick), reserves a private server for the match, records the roster
--     and gives each player an assignment. Every lobby server checks for assignments for its
--     own queued players and teleports them.
--
--   Match (reserved server)
--     Reads its roster (who is expected, on which team), tells MatchService when everyone has
--     arrived, and after the match sends everyone back to the lobby.
--
--   Standalone (Studio, private servers, or matchmaking disabled)
--     Does nothing; MatchService starts matches by itself.
--
-- Rejoining: an assignment lasts for the whole match. A player who disconnects and comes back
-- to a lobby server is offered "rejoin" and teleported to the same match with their team,
-- match events and rewards ledger intact (those are keyed by user id on the match server).
--
-- Replicated state: player attribute "QueueState" ("Idle", "Queued", "Found", "Rejoin") and
-- "QueuedAt" (server time); MatchState attributes "ServerRole" and "QueueSize".
-- Every MemoryStore and teleport call is wrapped in pcall; a failure is retried next tick.

local HttpService = game:GetService("HttpService")
local MemoryStoreService = game:GetService("MemoryStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TeleportService = game:GetService("TeleportService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared.Config.GameConfig)
local MatchmakingConfig = require(Shared.Config.MatchmakingConfig)
local Matchmaker = require(Shared.Util.Matchmaker)

local MatchmakingRemote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("MatchmakingRemote")
local MatchState = ReplicatedStorage:WaitForChild("MatchState")

local CONFIG = MatchmakingConfig
local STORES = CONFIG.Stores

local MatchmakingService = {}

local services
local role = "Standalone"
local serverId = game.JobId

local queueMap: MemoryStoreSortedMap
local lockMap: MemoryStoreHashMap
local assignMap: MemoryStoreHashMap
local matchMap: MemoryStoreHashMap

-- Lobby state
type Queued = { joinedAt: number, refreshedAt: number, missing: boolean }
local queued: { [Player]: Queued } = {}
local teleporting: { [Player]: boolean } = {}

-- Match state
local roster: { matchId: string, teams: { [string]: string } }? = nil
local rosterLoaded = false
local firstArrivalAt: number? = nil
local returning = false

local function determineRole(): string
	if not CONFIG.Enabled or RunService:IsStudio() then
		return "Standalone"
	end
	if game.PrivateServerId ~= "" then
		-- Reserved servers have no owner; private (VIP) servers do.
		return if game.PrivateServerOwnerId == 0 then "Match" else "Standalone"
	end
	return "Lobby"
end

function MatchmakingService.GetRole(): string
	return role
end

local function setState(player: Player, state: string)
	if player.Parent then
		player:SetAttribute("QueueState", state)
	end
end

local function tell(player: Player, message: string)
	if player.Parent then
		MatchmakingRemote:FireClient(player, "Status", message)
	end
end

-- Shared ------------------------------------------------------------------------------------

local function sendToLobby(players: { Player })
	if #players == 0 then
		return
	end
	local ok, err = pcall(function()
		TeleportService:TeleportAsync(game.PlaceId, players)
	end)
	if not ok then
		warn(`[Matchmaking] return to lobby failed: {err}`)
	end
end

-- Lobby: queue ------------------------------------------------------------------------------

local function readAssignment(userId: number): any
	local ok, value = pcall(function()
		return assignMap:GetAsync(tostring(userId))
	end)
	if ok and type(value) == "table" and type(value.code) == "string" then
		return value
	end
	return nil
end

local function teleportToMatch(player: Player, assignment: any)
	if teleporting[player] then
		return
	end
	teleporting[player] = true
	queued[player] = nil
	setState(player, "Found")
	local options = Instance.new("TeleportOptions")
	options.ReservedServerAccessCode = assignment.code
	local ok, err = pcall(function()
		TeleportService:TeleportAsync(game.PlaceId, { player }, options)
	end)
	if not ok then
		warn(`[Matchmaking] teleport failed for {player.Name}: {err}`)
		teleporting[player] = nil
		-- The match still exists: let them try again with the rejoin button.
		setState(player, "Rejoin")
		tell(player, "Could not join the match. Press REJOIN to try again.")
	end
end

local function removeFromQueue(player: Player)
	if queued[player] then
		queued[player] = nil
		local key = tostring(player.UserId)
		task.spawn(function()
			pcall(function()
				queueMap:RemoveAsync(key)
			end)
		end)
	end
end

local function requestQueue(player: Player)
	if queued[player] or teleporting[player] then
		return
	end
	-- A match in progress comes first: go back to it instead of starting another.
	local assignment = readAssignment(player.UserId)
	if assignment then
		return teleportToMatch(player, assignment)
	end
	local t = os.time()
	local ok = pcall(function()
		queueMap:SetAsync(tostring(player.UserId), { joinedAt = t, server = serverId }, CONFIG.EntryTtlSeconds, t)
	end)
	if not ok then
		return tell(player, "Matchmaking is unavailable right now. Try again in a moment.")
	end
	if player.Parent == nil then
		pcall(function()
			queueMap:RemoveAsync(tostring(player.UserId))
		end)
		return
	end
	queued[player] = { joinedAt = t, refreshedAt = t, missing = false }
	player:SetAttribute("QueuedAt", Workspace:GetServerTimeNow())
	setState(player, "Queued")
end

local function requestCancel(player: Player)
	if queued[player] then
		removeFromQueue(player)
		setState(player, "Idle")
	end
end

local function requestRejoin(player: Player)
	local assignment = readAssignment(player.UserId)
	if assignment then
		teleportToMatch(player, assignment)
	else
		setState(player, "Idle")
		tell(player, "That match has finished.")
	end
end

local function requestAbandon(player: Player)
	if player:GetAttribute("QueueState") ~= "Rejoin" then
		return
	end
	pcall(function()
		assignMap:RemoveAsync(tostring(player.UserId))
	end)
	setState(player, "Idle")
end

-- Keeps a queue entry alive, but never recreates one the matchmaker has already taken.
local function refreshEntry(player: Player, entry: Queued)
	local stillQueued = false
	local ok = pcall(function()
		queueMap:UpdateAsync(tostring(player.UserId), function(old, sortKey)
			if old == nil then
				stillQueued = false
				return nil
			end
			stillQueued = true
			return old, sortKey
		end, CONFIG.EntryTtlSeconds)
	end)
	if ok then
		entry.refreshedAt = os.time()
		return stillQueued
	end
	return true -- unknown: keep waiting, the next tick tries again
end

local function serveLocalPlayers()
	local t = os.time()
	for player, entry in queued do
		if player.Parent == nil then
			queued[player] = nil
			continue
		end
		local assignment = readAssignment(player.UserId)
		if assignment then
			task.spawn(teleportToMatch, player, assignment)
		elseif t - entry.joinedAt >= CONFIG.MaxQueueSeconds then
			removeFromQueue(player)
			setState(player, "Idle")
			tell(player, "No match was found. Please queue again.")
		elseif entry.missing then
			-- The entry vanished without an assignment (it expired, or a write failed):
			-- put the player back with their original waiting time.
			local key = tostring(player.UserId)
			local ok = pcall(function()
				queueMap:SetAsync(key, { joinedAt = entry.joinedAt, server = serverId }, CONFIG.EntryTtlSeconds, entry.joinedAt)
			end)
			if ok then
				entry.missing = false
				entry.refreshedAt = t
			end
		elseif t - entry.refreshedAt >= CONFIG.EntryRefreshSeconds then
			entry.missing = not refreshEntry(player, entry)
		end
	end
end

-- Lobby: leader -----------------------------------------------------------------------------

-- Returns whether this server is the leader, and the last known queue size.
local function claimLeadership(): (boolean, number)
	local t = os.time()
	local size = 0
	local mine = false
	local ok = pcall(function()
		lockMap:UpdateAsync("Leader", function(old)
			mine = false
			if type(old) == "table" then
				size = if type(old.queueSize) == "number" then old.queueSize else 0
				if old.owner ~= serverId and type(old.expiresAt) == "number" and old.expiresAt > t then
					return nil -- another server leads
				end
			end
			mine = true
			return { owner = serverId, expiresAt = t + CONFIG.LeaderLockSeconds, queueSize = size }
		end, CONFIG.LeaderLockSeconds * 4)
	end)
	return ok and mine, size
end

local function publishQueueSize(size: number)
	pcall(function()
		lockMap:UpdateAsync("Leader", function(old)
			if type(old) ~= "table" or old.owner ~= serverId then
				return nil
			end
			old.queueSize = size
			return old
		end, CONFIG.LeaderLockSeconds * 4)
	end)
end

local function createMatch(userIds: { number }): boolean
	local ok, code, privateServerId = pcall(function()
		return TeleportService:ReserveServer(game.PlaceId)
	end)
	if not ok or type(code) ~= "string" or type(privateServerId) ~= "string" then
		warn(`[Matchmaking] could not reserve a server: {code}`)
		return false
	end
	local teamNames = {}
	for _, team in GameConfig.Teams do
		table.insert(teamNames, team.Name)
	end
	local matchId = HttpService:GenerateGUID(false)
	local record = { matchId = matchId, teams = Matchmaker.splitTeams(userIds, teamNames), createdAt = os.time() }
	local saved = pcall(function()
		matchMap:SetAsync(privateServerId, record, CONFIG.ActiveMatchTtlSeconds)
	end)
	if not saved then
		return false -- players stay in the queue and are matched on a later tick
	end
	for _, userId in userIds do
		local key = tostring(userId)
		-- Assignment first, then leave the queue: a failure in between leaves the player
		-- queued with an assignment, which their lobby server still acts on.
		pcall(function()
			assignMap:SetAsync(key, { code = code, serverId = privateServerId, matchId = matchId }, CONFIG.ActiveMatchTtlSeconds)
		end)
		pcall(function()
			queueMap:RemoveAsync(key)
		end)
	end
	return true
end

local function formMatches(): number
	local ok, items = pcall(function()
		return queueMap:GetRangeAsync(Enum.SortDirection.Ascending, 100)
	end)
	if not ok or type(items) ~= "table" then
		return 0
	end
	local entries = {}
	for _, item in items do
		local userId = tonumber(item.key)
		local value = item.value
		if userId and type(value) == "table" and type(value.joinedAt) == "number" then
			table.insert(entries, { userId = userId, joinedAt = value.joinedAt })
		end
	end
	table.sort(entries, function(a, b)
		return a.joinedAt < b.joinedAt
	end)

	local rules = {
		FullSize = CONFIG.FullSize,
		MinPlayers = CONFIG.MinPlayers,
		RelaxAfterSeconds = CONFIG.RelaxAfterSeconds,
		RequireEvenTeams = CONFIG.RequireEvenTeams,
	}
	for _ = 1, CONFIG.MaxMatchesPerTick do
		local picked = Matchmaker.pick(entries, os.time(), rules)
		if not picked or not createMatch(picked) then
			break
		end
		for _ = 1, #picked do
			table.remove(entries, 1)
		end
	end
	return #entries
end

local function lobbyLoop()
	while true do
		local isLeader, size = claimLeadership()
		serveLocalPlayers()
		if isLeader then
			size = formMatches()
			publishQueueSize(size)
		end
		if MatchState:GetAttribute("QueueSize") ~= size then
			MatchState:SetAttribute("QueueSize", size)
		end
		task.wait(CONFIG.TickSeconds)
	end
end

local function onRemote(player: Player, action: unknown)
	if not services.AntiExploitService.Allow(player, "MatchmakingRemote") then
		return
	end
	if role ~= "Lobby" then
		return tell(player, "Matchmaking is not available in this server.")
	end
	if action == "Queue" then
		requestQueue(player)
	elseif action == "Cancel" then
		requestCancel(player)
	elseif action == "Rejoin" then
		requestRejoin(player)
	elseif action == "Abandon" then
		requestAbandon(player)
	else
		services.AntiExploitService.Reject(player, "unknown MatchmakingRemote action")
	end
end

-- Match server ------------------------------------------------------------------------------

local function loadRoster()
	for _ = 1, 5 do
		local ok, value = pcall(function()
			return matchMap:GetAsync(game.PrivateServerId)
		end)
		if ok and type(value) == "table" and type(value.teams) == "table" then
			roster = { matchId = tostring(value.matchId), teams = value.teams }
			break
		end
		task.wait(1.5)
	end
	if not roster then
		warn("[Matchmaking] no roster found for this match server; teams will be balanced on arrival")
	end
	rosterLoaded = true
end

-- Yields until the roster has been read (or reading has given up). Match role only.
function MatchmakingService.WaitForRoster()
	while role == "Match" and not rosterLoaded do
		task.wait(0.2)
	end
end

-- The team the matchmaker gave this player, or nil (no roster, or not on it).
function MatchmakingService.GetAssignedTeam(player: Player): string?
	return if roster then roster.teams[tostring(player.UserId)] else nil
end

-- False for someone who reached a match server without being on its roster, or after the
-- match has finished.
function MatchmakingService.IsExpected(player: Player): boolean
	if role ~= "Match" then
		return true
	end
	if returning then
		return false
	end
	return roster == nil or roster.teams[tostring(player.UserId)] ~= nil
end

function MatchmakingService.SendToLobby(player: Player)
	task.spawn(sendToLobby, { player })
end

-- Match role: true once the match may start (everyone arrived, or the wait is over).
function MatchmakingService.IsReadyToStart(presentUserIds: { number }): boolean
	if not rosterLoaded or #presentUserIds == 0 then
		return false
	end
	firstArrivalAt = firstArrivalAt or os.clock()
	if os.clock() - (firstArrivalAt :: number) >= CONFIG.ArrivalTimeoutSeconds then
		return true
	end
	if not roster then
		return false
	end
	local present = {}
	for _, userId in presentUserIds do
		present[tostring(userId)] = true
	end
	for key in roster.teams do
		if not present[key] then
			return false
		end
	end
	return true
end

-- Match role: forget the match (so nobody is offered a rejoin) and send everyone home.
-- Keeps retrying while players remain.
function MatchmakingService.FinishMatch()
	if returning then
		return
	end
	returning = true
	task.spawn(function()
		if roster then
			for key in roster.teams do
				pcall(function()
					assignMap:RemoveAsync(key)
				end)
			end
		end
		pcall(function()
			matchMap:RemoveAsync(game.PrivateServerId)
		end)
		while #Players:GetPlayers() > 0 do
			sendToLobby(Players:GetPlayers())
			task.wait(CONFIG.ReturnRetrySeconds)
		end
	end)
end

-- Lifecycle ---------------------------------------------------------------------------------

function MatchmakingService.Init(allServices)
	services = allServices
	role = determineRole()
end

function MatchmakingService.Start()
	MatchState:SetAttribute("ServerRole", role)
	MatchState:SetAttribute("QueueSize", 0)
	MatchmakingRemote.OnServerEvent:Connect(onRemote)

	if role ~= "Standalone" then
		queueMap = MemoryStoreService:GetSortedMap(STORES.Queue)
		lockMap = MemoryStoreService:GetHashMap(STORES.Lock)
		assignMap = MemoryStoreService:GetHashMap(STORES.Assignments)
		matchMap = MemoryStoreService:GetHashMap(STORES.Matches)
	end

	local function onPlayerAdded(player: Player)
		player:SetAttribute("QueueState", "Idle")
		if role == "Lobby" then
			-- Offer a way back into a match they dropped out of.
			if readAssignment(player.UserId) then
				setState(player, "Rejoin")
			end
		end
	end
	Players.PlayerAdded:Connect(onPlayerAdded)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end

	if role == "Standalone" then
		return
	end

	if role == "Lobby" then
		Players.PlayerRemoving:Connect(function(player)
			removeFromQueue(player)
			teleporting[player] = nil
		end)
		TeleportService.TeleportInitFailed:Connect(function(player)
			if teleporting[player] then
				teleporting[player] = nil
				setState(player, "Rejoin")
				tell(player, "Could not join the match. Press REJOIN to try again.")
			end
		end)
		task.spawn(lobbyLoop)
	else
		task.spawn(loadRoster)
	end
end

return MatchmakingService
