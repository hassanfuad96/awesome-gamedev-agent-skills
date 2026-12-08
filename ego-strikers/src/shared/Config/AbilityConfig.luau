-- Ability and EGO data for Phase 3. Nothing reads this yet: it fixes the data shape so
-- AbilityService can be built against it. Effects and numbers are first drafts.

local function freezeMap(map)
	for _, entry in map do
		table.freeze(entry)
	end
	return table.freeze(map)
end

local AbilityConfig = {
	Slots = table.freeze({
		{ Slot = 1, Categories = table.freeze({ "Movement" }) },
		{ Slot = 2, Categories = table.freeze({ "Dribbling" }) },
		{ Slot = 3, Categories = table.freeze({ "Shooting" }) },
		{ Slot = 4, Categories = table.freeze({ "Vision", "Defence" }) },
	}),

	-- Total power cost a loadout may spend across slots 1-4.
	MaxBuildPower = 10,

	Abilities = freezeMap({
		LightningDash = {
			Name = "Lightning Dash",
			Category = "Movement",
			Power = 3,
			CooldownSeconds = 6,
			StaminaCost = 15,
			RequiresBall = false,
		},
		QuickTurn = {
			Name = "Quick Turn",
			Category = "Movement",
			Power = 2,
			CooldownSeconds = 4,
			StaminaCost = 8,
			RequiresBall = false,
		},
		Elastico = {
			Name = "Elastico",
			Category = "Dribbling",
			Power = 3,
			CooldownSeconds = 7,
			StaminaCost = 12,
			RequiresBall = true,
		},
		PowerShot = {
			Name = "Power Shot",
			Category = "Shooting",
			Power = 3,
			CooldownSeconds = 10,
			StaminaCost = 10,
			RequiresBall = true,
		},
		CurveShot = {
			Name = "Curve Shot",
			Category = "Shooting",
			Power = 3,
			CooldownSeconds = 10,
			StaminaCost = 10,
			RequiresBall = true,
		},
		FieldVision = {
			Name = "Field Vision",
			Category = "Vision",
			Power = 2,
			CooldownSeconds = 12,
			StaminaCost = 0,
			RequiresBall = false,
		},
	}),

	Ego = table.freeze({
		MeterMax = 100,
		AwakeningSeconds = 8,
		-- Gains are awarded by the server from validated events only.
		Gains = table.freeze({
			Dribble = 5,
			Pass = 3,
			Interception = 6,
			ShotOnTarget = 5,
			Assist = 12,
			Goal = 20,
		}),
		-- Cap per event type per rolling minute, to stop farming.
		MaxGainPerMinute = table.freeze({
			Dribble = 20,
			Pass = 15,
			Interception = 30,
			ShotOnTarget = 20,
		}),
	}),
}

return table.freeze(AbilityConfig)
