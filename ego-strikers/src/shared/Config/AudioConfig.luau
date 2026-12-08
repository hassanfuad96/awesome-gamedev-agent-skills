-- Sound table. Every Id below is a STAND-IN: a sound file that ships inside the Roblox client
-- (rbxasset://sounds/...), pitched to fit. They let the game make noise without uploading
-- anything. Replace each Id with your own asset ("rbxassetid://123") before release.
-- An empty Id means "no sound": SoundController skips it.
--
-- Group: which volume slider controls it ("Sfx", "Ui" or "Crowd").
-- Speed: playback speed (pitch). Spatial: play at a position in the world (falls off with
-- distance) instead of at full volume for everyone.

local function sound(id: string, group: string, volume: number, speed: number?, spatial: boolean?)
	return table.freeze({ Id = id, Group = group, Volume = volume, Speed = speed or 1, Spatial = spatial == true })
end

local AudioConfig = {
	-- Distance (studs) at which spatial sounds start to fade, and where they are silent.
	RollOffMin = 25,
	RollOffMax = 170,
	-- Random pitch change on each play, so repeats do not sound identical.
	PitchJitter = 0.06,

	Sounds = table.freeze({
		-- Ball
		KickSoft = sound("rbxasset://sounds/collide.wav", "Sfx", 0.5, 1.5, true),
		KickHard = sound("rbxasset://sounds/collide.wav", "Sfx", 0.9, 0.9, true),
		KickPower = sound("rbxasset://sounds/Rocket shot.wav", "Sfx", 0.7, 1.2, true),
		BallTouch = sound("rbxasset://sounds/collide.wav", "Sfx", 0.25, 1.9, true),
		BallBounce = sound("rbxasset://sounds/collide.wav", "Sfx", 0.3, 1.3, true),

		KeeperCatch = sound("rbxasset://sounds/collide.wav", "Sfx", 0.7, 1.1, true),
		KeeperParry = sound("rbxasset://sounds/collide.wav", "Sfx", 0.9, 0.8, true),

		-- Players
		TackleSlide = sound("rbxasset://sounds/swordlunge.wav", "Sfx", 0.5, 0.8, true),
		TackleHit = sound("rbxasset://sounds/collide.wav", "Sfx", 0.8, 0.7, true),
		Dash = sound("rbxasset://sounds/swordslash.wav", "Sfx", 0.5, 1.3, true),
		Skill = sound("rbxasset://sounds/swordslash.wav", "Sfx", 0.4, 1.7, true),
		Vision = sound("rbxasset://sounds/electronicpingshort.wav", "Sfx", 0.5, 0.7, true),

		-- EGO
		EgoFull = sound("rbxasset://sounds/electronicpingshort.wav", "Sfx", 0.6, 1.5),
		Awakening = sound("rbxasset://sounds/unsheath.wav", "Sfx", 0.9, 0.6),
		AwakeningBass = sound("rbxasset://sounds/bass.wav", "Sfx", 0.8, 0.8),

		-- Match
		CountdownTick = sound("rbxasset://sounds/electronicpingshort.wav", "Sfx", 0.5, 1),
		Kickoff = sound("rbxasset://sounds/electronicpingshort.wav", "Sfx", 0.8, 2),
		Goal = sound("rbxasset://sounds/victory.wav", "Crowd", 0.9, 1),
		FullTime = sound("rbxasset://sounds/electronicpingshort.wav", "Sfx", 0.8, 0.5),
		Rewards = sound("rbxasset://sounds/victory.wav", "Ui", 0.6, 1.3),
		-- Looping crowd bed. Empty until you add your own ambience asset.
		CrowdLoop = sound("", "Crowd", 0.35, 1),

		-- Menus
		UiClick = sound("rbxasset://sounds/clickfast.wav", "Ui", 0.6, 1),
		UiOpen = sound("rbxasset://sounds/switch.wav", "Ui", 0.5, 1.2),
		UiClose = sound("rbxasset://sounds/switch.wav", "Ui", 0.5, 0.9),
		UiError = sound("rbxasset://sounds/electronicpingshort.wav", "Ui", 0.5, 0.45),
	}),
}

return table.freeze(AudioConfig)
