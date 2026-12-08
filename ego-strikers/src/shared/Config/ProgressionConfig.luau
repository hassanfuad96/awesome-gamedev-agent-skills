-- Progression, rewards, unlocks, cosmetics and save settings. Shared by server and client.
-- Reward numbers are first drafts for playtesting.

local function freezeDeep(t)
	for _, v in t do
		if type(v) == "table" and not table.isfrozen(v) then
			freezeDeep(v)
		end
	end
	return table.freeze(t)
end

local ProgressionConfig = {
	Levels = {
		MaxLevel = 100,
		-- XP needed to go from level L to L+1 = Base + (L - 1) * Growth.
		Base = 100,
		Growth = 50,
		LevelUpCoins = 50,
	},

	Rewards = {
		-- A player must have been on a team for this long while the clock ran.
		MinSecondsPlayed = 60,
		-- Real players needed on the pitch at full time (stops solo farming).
		-- Set to 1 while testing alone in Studio.
		MinPlayersForRewards = 2,

		BaseXp = 50,
		OutcomeXp = { Win = 50, Draw = 25, Loss = 0 },
		XpPerEvent = {
			Goal = 20,
			Assist = 15,
			Tackle = 5,
			Save = 10,
			Interception = 5,
			Dribble = 3,
			ShotOnTarget = 3,
			Pass = 2,
		},
		MaxXpPerMatch = 400,

		BaseCoins = 20,
		OutcomeCoins = { Win = 20, Draw = 10, Loss = 0 },
		MvpCoins = 15,
		-- Extra coins: 1 per this many XP earned from events, capped.
		XpPerBonusCoin = 10,
		MaxBonusCoins = 40,
	},

	-- Post-match rating out of 10. Defenders and playmakers score through tackles,
	-- interceptions and passes, not only goals.
	Rating = {
		Base = 6.0,
		PerEvent = {
			Goal = 1.0,
			Assist = 0.7,
			Tackle = 0.35,
			Save = 0.5,
			Interception = 0.35,
			Dribble = 0.25,
			ShotOnTarget = 0.2,
			Pass = 0.1,
		},
		WinBonus = 0.5,
		-- Event contributions are scaled to this many minutes, so a short match isn't penalised.
		ReferenceMinutes = 5,
		Min = 3.0,
		Max = 10.0,
	},

	-- Career stat key for each gameplay event.
	StatKeys = {
		Goal = "goals",
		Assist = "assists",
		Tackle = "tackles",
		Save = "saves",
		Interception = "interceptions",
		Dribble = "dribbles",
		Pass = "passes",
		ShotOnTarget = "shotsOnTarget",
	},

	-- Abilities and ultimates not listed here are unlocked from the start.
	-- Each unlocks for free at Level, or earlier for Coins.
	Unlocks = {
		LightningDash = { Level = 3, Coins = 300 },
		PhantomRun = { Level = 4, Coins = 400 },
		CurveShot = { Level = 5, Coins = 500 },
		IronTerritory = { Level = 6, Coins = 600 },
	},

	-- Signature colour: tints your ability trails. Cost 0 = owned from the start.
	Colors = {
		Electric = { Name = "Electric Blue", Color = Color3.fromRGB(0, 140, 255), Cost = 0, Order = 1 },
		Crimson = { Name = "Crimson", Color = Color3.fromRGB(230, 40, 60), Cost = 0, Order = 2 },
		Lime = { Name = "Lime", Color = Color3.fromRGB(120, 255, 90), Cost = 0, Order = 3 },
		Gold = { Name = "Gold", Color = Color3.fromRGB(255, 200, 40), Cost = 150, Order = 4 },
		Violet = { Name = "Violet", Color = Color3.fromRGB(170, 90, 255), Cost = 150, Order = 5 },
		Phantom = { Name = "Phantom White", Color = Color3.fromRGB(235, 245, 255), Cost = 250, Order = 6 },
	},
	ShirtNumberMin = 1,
	ShirtNumberMax = 99,

	Data = {
		StoreName = "PlayerProfiles_v1",
		KeyPrefix = "Player_",
		Schema = 1,
		AutosaveSeconds = 60,
		-- A server owns a profile for this long without refreshing; must exceed the autosave.
		LeaseSeconds = 300,
		ClaimAttempts = 4,
		ClaimRetrySeconds = 4,
		RewardedMatchesKept = 20,
	},

	Leaderboards = {
		RefreshSeconds = 120,
		Size = 10,
		Boards = {
			{ Id = "Level", Store = "LB_TotalXp_v1", Title = "LEVEL", Stat = "totalXp" },
			{ Id = "Goals", Store = "LB_Goals_v1", Title = "GOALS", Stat = "goals" },
			{ Id = "Wins", Store = "LB_Wins_v1", Title = "WINS", Stat = "wins" },
		},
	},

	-- Options the player can change in the settings menu (O). "level" = whole number 0..10.
	Settings = {
		sfxVolume = { Type = "level", Label = "Effects volume", Order = 1 },
		uiVolume = { Type = "level", Label = "Menu volume", Order = 2 },
		crowdVolume = { Type = "level", Label = "Crowd volume", Order = 3 },
		cameraShake = { Type = "toggle", Label = "Camera shake", Order = 4 },
		reducedEffects = { Type = "toggle", Label = "Reduced effects", Order = 5 },
	},

	DefaultProfile = {
		schema = 1,
		totalXp = 0,
		coins = 0,
		purchased = {}, -- [abilityId] = true
		loadout = {}, -- { slots = {...}, ultimate = "..." }; empty = AbilityConfig default
		cosmetics = {
			shirtNumber = 10,
			signatureColor = "Electric",
			ownedColors = { "Electric", "Crimson", "Lime" },
		},
		stats = {
			matches = 0,
			wins = 0,
			draws = 0,
			losses = 0,
			goals = 0,
			assists = 0,
			tackles = 0,
			saves = 0,
			interceptions = 0,
			dribbles = 0,
			passes = 0,
			shotsOnTarget = 0,
			mvps = 0,
			abilityUses = {}, -- [abilityId] = count
		},
		rewardedMatches = {}, -- recent match IDs, to never reward one match twice
		-- Player options (see Settings above). Volumes are steps 0..10.
		settings = {
			sfxVolume = 8,
			uiVolume = 7,
			crowdVolume = 6,
			cameraShake = true,
			reducedEffects = false,
		},
	},
}

return freezeDeep(ProgressionConfig)
