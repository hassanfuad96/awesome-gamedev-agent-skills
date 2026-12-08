-- Builds the prototype arena from GameConfig.Pitch: floor, markings, rebound walls,
-- invisible ball barriers and two goals. If Workspace already has a model named "Stadium"
-- (for example an authored art pass), it is left alone; it must then contain the parts
-- named in the README so goal detection and spawns still line up with GameConfig.

local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared.Config.GameConfig)

local P = GameConfig.Pitch

local StadiumService = {}

local GRASS = Color3.fromRGB(38, 104, 58)
local GRASS_DARK = Color3.fromRGB(33, 92, 51)
local LINE = Color3.fromRGB(235, 240, 255)
local WALL = Color3.fromRGB(18, 22, 32)
local ACCENT = Color3.fromRGB(0, 140, 255)

local function makePart(parent: Instance, name: string, size: Vector3, cframe: CFrame, props: { [string]: any }?): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Anchored = true
	part.Size = size
	part.CFrame = cframe
	part.Material = Enum.Material.SmoothPlastic
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	if props then
		for key, value in props do
			(part :: any)[key] = value
		end
	end
	part.Parent = parent -- parent last
	return part
end

-- Decorative parts: no collision, no touch, invisible to queries.
local DECOR = { CanCollide = false, CanTouch = false, CanQuery = false, CastShadow = false }

local function line(parent: Instance, name: string, from: Vector3, to: Vector3, width: number)
	local mid = (from + to) / 2
	local length = (to - from).Magnitude
	local props = table.clone(DECOR)
	props.Color = LINE
	props.Material = Enum.Material.Neon
	props.Transparency = 0.15
	makePart(parent, name, Vector3.new(width, 0.05, length + width), CFrame.lookAt(mid, to), props)
end

local function buildMarkings(parent: Instance)
	local folder = Instance.new("Folder")
	folder.Name = "Markings"
	local y = P.FloorY + 0.03
	local hx, hz = P.Length / 2, P.Width / 2
	local w = 0.4

	line(folder, "TouchLineNorth", Vector3.new(-hx, y, -hz), Vector3.new(hx, y, -hz), w)
	line(folder, "TouchLineSouth", Vector3.new(-hx, y, hz), Vector3.new(hx, y, hz), w)
	line(folder, "GoalLineWest", Vector3.new(-hx, y, -hz), Vector3.new(-hx, y, hz), w)
	line(folder, "GoalLineEast", Vector3.new(hx, y, -hz), Vector3.new(hx, y, hz), w)
	line(folder, "HalfwayLine", Vector3.new(0, y, -hz), Vector3.new(0, y, hz), w)

	local segments = 36
	for i = 1, segments do
		local a0 = (i - 1) / segments * math.pi * 2
		local a1 = i / segments * math.pi * 2
		local r = P.CenterCircleRadius
		line(
			folder,
			"CenterCircle",
			Vector3.new(math.cos(a0) * r, y, math.sin(a0) * r),
			Vector3.new(math.cos(a1) * r, y, math.sin(a1) * r),
			w
		)
	end

	-- Penalty areas, sized by the pitch preset.
	for _, side in { -1, 1 } do
		local lineX = side * hx
		local boxX = side * (hx - P.PenaltyDepth)
		local boxZ = P.PenaltyWidth / 2
		line(folder, "PenaltyArea", Vector3.new(lineX, y, -boxZ), Vector3.new(boxX, y, -boxZ), w)
		line(folder, "PenaltyArea", Vector3.new(lineX, y, boxZ), Vector3.new(boxX, y, boxZ), w)
		line(folder, "PenaltyArea", Vector3.new(boxX, y, -boxZ), Vector3.new(boxX, y, boxZ), w)
	end

	folder.Parent = parent
end

local function buildWalls(parent: Instance)
	local folder = Instance.new("Folder")
	folder.Name = "Walls"
	local hx, hz = P.Length / 2, P.Width / 2
	local t = 2 -- wall thickness
	local wallY = P.FloorY + P.WallHeight / 2
	local wallProps = { Color = WALL, Material = Enum.Material.Metal }
	local barrierProps = { Transparency = 1, CastShadow = false, CanTouch = false }
	local barrierH = P.BarrierHeight - P.WallHeight
	local barrierY = P.FloorY + P.WallHeight + barrierH / 2

	-- Side walls along the full length (plus the goal recesses).
	local fullLength = P.Length + 2 * (P.GoalDepth + t)
	for _, side in { -1, 1 } do
		local z = side * (hz + t / 2)
		makePart(folder, "SideWall", Vector3.new(fullLength, P.WallHeight, t), CFrame.new(0, wallY, z), wallProps)
		makePart(folder, "SideBarrier", Vector3.new(fullLength, barrierH, t), CFrame.new(0, barrierY, z), barrierProps)
		-- Glowing trim along the top of the wall.
		local trim = table.clone(DECOR)
		trim.Color = ACCENT
		trim.Material = Enum.Material.Neon
		makePart(folder, "WallTrim", Vector3.new(fullLength, 0.3, t + 0.1), CFrame.new(0, P.FloorY + P.WallHeight, z), trim)
	end

	-- End walls with an opening for the goal mouth.
	local endSegment = (P.Width - P.GoalWidth) / 2
	for _, side in { -1, 1 } do
		local x = side * (hx + t / 2)
		for _, zSide in { -1, 1 } do
			local z = zSide * (P.GoalWidth / 2 + endSegment / 2)
			makePart(folder, "EndWall", Vector3.new(t, P.WallHeight, endSegment), CFrame.new(x, wallY, z), wallProps)
			makePart(folder, "EndBarrier", Vector3.new(t, barrierH, endSegment), CFrame.new(x, barrierY, z), barrierProps)
		end
		-- Above the crossbar: invisible barrier from the bar to the top.
		local aboveH = P.BarrierHeight - P.GoalHeight
		makePart(
			folder,
			"GoalTopBarrier",
			Vector3.new(t, aboveH, P.GoalWidth),
			CFrame.new(x, P.FloorY + P.GoalHeight + aboveH / 2, 0),
			barrierProps
		)
	end

	-- Ceiling so lofted balls always come back down inside.
	makePart(
		folder,
		"Ceiling",
		Vector3.new(fullLength, 1, P.Width + 2 * t),
		CFrame.new(0, P.FloorY + P.BarrierHeight + 0.5, 0),
		barrierProps
	)

	folder.Parent = parent
end

local function buildGoal(parent: Instance, teamName: string, side: number)
	local goal = Instance.new("Model")
	goal.Name = `Goal_{teamName}` -- the goal this team defends
	local hx = P.Length / 2
	local postD = 0.8
	local lineX = side * (hx + postD / 2)
	local frameProps = { Color = Color3.new(1, 1, 1), Material = Enum.Material.Metal }
	local netProps = {
		Color = Color3.new(1, 1, 1),
		Material = Enum.Material.ForceField,
		Transparency = 0.35,
		CastShadow = false,
	}

	for _, zSide in { -1, 1 } do
		local post = makePart(
			goal,
			"Post",
			Vector3.new(P.GoalHeight, postD, postD),
			CFrame.new(lineX, P.FloorY + P.GoalHeight / 2, zSide * (P.GoalWidth / 2 + postD / 2))
				* CFrame.Angles(0, 0, math.rad(90)),
			frameProps
		)
		post.Shape = Enum.PartType.Cylinder
	end
	local bar = makePart(
		goal,
		"Crossbar",
		Vector3.new(P.GoalWidth + postD * 2, postD, postD),
		CFrame.new(lineX, P.FloorY + P.GoalHeight + postD / 2, 0) * CFrame.Angles(0, math.rad(90), 0),
		frameProps
	)
	bar.Shape = Enum.PartType.Cylinder

	local backX = side * (hx + P.GoalDepth)
	makePart(goal, "BackNet", Vector3.new(0.4, P.GoalHeight, P.GoalWidth), CFrame.new(backX, P.FloorY + P.GoalHeight / 2, 0), netProps)
	for _, zSide in { -1, 1 } do
		makePart(
			goal,
			"SideNet",
			Vector3.new(P.GoalDepth, P.GoalHeight, 0.4),
			CFrame.new(side * (hx + P.GoalDepth / 2), P.FloorY + P.GoalHeight / 2, zSide * P.GoalWidth / 2),
			netProps
		)
	end
	makePart(
		goal,
		"RoofNet",
		Vector3.new(P.GoalDepth, 0.4, P.GoalWidth),
		CFrame.new(side * (hx + P.GoalDepth / 2), P.FloorY + P.GoalHeight, 0),
		netProps
	)

	goal:SetAttribute("Side", side)
	goal.Parent = parent
end

local function build(): Model
	local stadium = Instance.new("Model")
	stadium.Name = "Stadium"

	-- Floor covers the pitch and the goal recesses. Striped for depth cues.
	-- About one stripe every 15 studs, and an even number so both halves match.
	local stripes = math.max(2, math.floor(P.Length / 30 + 0.5) * 2)
	local stripeLength = (P.Length + 2 * P.GoalDepth + 8) / stripes
	local floorStart = -(P.Length / 2 + P.GoalDepth + 4)
	for i = 0, stripes - 1 do
		makePart(
			stadium,
			"Floor",
			Vector3.new(stripeLength, 2, P.Width + 8),
			CFrame.new(floorStart + stripeLength * (i + 0.5), P.FloorY - 1, 0),
			{ Color = if i % 2 == 0 then GRASS else GRASS_DARK, Material = Enum.Material.Grass }
		)
	end

	buildMarkings(stadium)
	buildWalls(stadium)
	for _, team in GameConfig.Teams do
		buildGoal(stadium, team.Name, team.Side)
	end

	-- Neutral spawn; MatchService moves each character to its formation slot right away.
	local spawnLocation = Instance.new("SpawnLocation")
	spawnLocation.Name = "Spawn"
	spawnLocation.Anchored = true
	spawnLocation.Neutral = true
	spawnLocation.Duration = 0
	spawnLocation.Transparency = 1
	spawnLocation.CanCollide = false
	spawnLocation.CanQuery = false
	spawnLocation.Size = Vector3.new(4, 0.2, 4)
	spawnLocation.CFrame = CFrame.new(0, P.FloorY + 0.1, P.Width / 2 - 6)
	spawnLocation.Parent = stadium

	stadium.Parent = Workspace
	return stadium
end

function StadiumService.Init(_services) end

function StadiumService.Start()
	if not Workspace:FindFirstChild("Stadium") then
		build()
	end
end

function StadiumService.GetCenter(): Vector3
	return Vector3.new(0, P.FloorY, 0)
end

return StadiumService
