-- Radar and player indicator, as in a football broadcast or console football game.
--
-- Radar: a small top-down map of the pitch showing every player and bot as a dot in their
-- team colour, the ball, and you (a larger white-ringed dot). It is drawn so your team
-- always attacks to the right. Bottom-left on PC and gamepad; top-right on touch screens,
-- where the bottom-left corner belongs to the thumbstick. N shows or hides it.
--
-- Indicator: a diamond in your team colour floating over your own character, so you can
-- find yourself in a crowd of 22.
--
-- Everything here is read from replicated state (characters, Workspace.Bots, the ball); it
-- sends nothing to the server.

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Teams = game:GetService("Teams")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local GameConfig = require(ReplicatedStorage:WaitForChild("Shared").Config.GameConfig)

local PITCH = GameConfig.Pitch
-- Fits inside 216 x 140 whatever the pitch's shape.
local RADAR_FIT = math.min(216 / PITCH.Length, 140 / PITCH.Width)
local RADAR_WIDTH = math.floor(PITCH.Length * RADAR_FIT + 0.5)
local RADAR_HEIGHT = math.floor(PITCH.Width * RADAR_FIT + 0.5)
local UPDATE_SECONDS = 1 / 15
local GRASS = Color3.fromRGB(22, 70, 40)
local LINE = Color3.fromRGB(235, 245, 235)
local WHITE = Color3.fromRGB(255, 255, 255)
local BALL = Color3.fromRGB(255, 225, 70)

local RadarController = {}

local localPlayer = Players.LocalPlayer
local context
local gui: ScreenGui
local field: Frame
local dots: { Frame } = {}
local selfDot: Frame
local ballDot: Frame
local indicator: BillboardGui? = nil
local sinceUpdate = 0

local function round(frame: GuiObject)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(1, 0)
	c.Parent = frame
end

local function makeDot(size: number, color: Color3, zIndex: number): Frame
	local dot = Instance.new("Frame")
	dot.AnchorPoint = Vector2.new(0.5, 0.5)
	dot.Size = UDim2.fromOffset(size, size)
	dot.BackgroundColor3 = color
	dot.BorderSizePixel = 0
	dot.ZIndex = zIndex
	dot.Visible = false
	round(dot)
	dot.Parent = field
	return dot
end

-- A pitch marking: an outlined, unfilled rectangle or circle.
local function marking(position: UDim2, size: UDim2, circle: boolean?)
	local frame = Instance.new("Frame")
	frame.AnchorPoint = Vector2.new(0.5, 0.5)
	frame.Position = position
	frame.Size = size
	frame.BackgroundTransparency = 1
	frame.BorderSizePixel = 0
	local stroke = Instance.new("UIStroke")
	stroke.Color = LINE
	stroke.Thickness = 1
	stroke.Transparency = 0.45
	stroke.Parent = frame
	if circle then
		round(frame)
	end
	frame.Parent = field
end

local function build(playerGui: Instance)
	gui = Instance.new("ScreenGui")
	gui.Name = "Radar"
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	gui.DisplayOrder = 1

	local scale = Instance.new("UIScale")
	scale.Parent = gui
	local camera = Workspace.CurrentCamera
	local function rescale()
		local viewport = camera.ViewportSize
		scale.Scale = math.clamp(math.min(viewport.X, viewport.Y) / 720, 0.65, 1.3)
	end
	camera:GetPropertyChangedSignal("ViewportSize"):Connect(rescale)
	rescale()

	local frame = Instance.new("Frame")
	frame.Name = "Frame"
	frame.Size = UDim2.fromOffset(RADAR_WIDTH + 8, RADAR_HEIGHT + 8)
	if UserInputService.TouchEnabled then
		frame.AnchorPoint = Vector2.new(1, 0)
		frame.Position = UDim2.new(1, -12, 0, 150)
	else
		frame.AnchorPoint = Vector2.new(0, 1)
		frame.Position = UDim2.new(0, 12, 1, -12)
	end
	frame.BackgroundColor3 = Color3.fromRGB(10, 12, 18)
	frame.BackgroundTransparency = 0.25
	frame.BorderSizePixel = 0
	local frameCorner = Instance.new("UICorner")
	frameCorner.CornerRadius = UDim.new(0, 6)
	frameCorner.Parent = frame

	field = Instance.new("Frame")
	field.Name = "Pitch"
	field.Position = UDim2.fromOffset(4, 4)
	field.Size = UDim2.fromOffset(RADAR_WIDTH, RADAR_HEIGHT)
	field.BackgroundColor3 = GRASS
	field.BackgroundTransparency = 0.25
	field.BorderSizePixel = 0
	field.ClipsDescendants = true
	field.Parent = frame

	-- Markings, as fractions of the pitch so they fit any pitch size.
	marking(UDim2.fromScale(0.5, 0.5), UDim2.fromScale(1, 1))
	marking(UDim2.fromScale(0.5, 0.5), UDim2.new(0, 1, 1, 0))
	local circle = PITCH.CenterCircleRadius * 2 / PITCH.Length * RADAR_WIDTH
	marking(UDim2.fromScale(0.5, 0.5), UDim2.fromOffset(circle, circle), true)
	local boxDepth = PITCH.PenaltyDepth / PITCH.Length
	local boxWidth = PITCH.PenaltyWidth / PITCH.Width
	marking(UDim2.fromScale(boxDepth / 2, 0.5), UDim2.fromScale(boxDepth, boxWidth))
	marking(UDim2.fromScale(1 - boxDepth / 2, 0.5), UDim2.fromScale(boxDepth, boxWidth))

	ballDot = makeDot(5, BALL, 5)
	selfDot = makeDot(9, WHITE, 4)
	local ring = Instance.new("UIStroke")
	ring.Thickness = 2
	ring.Color = WHITE
	ring.Parent = selfDot

	frame.Parent = gui
	gui.Parent = playerGui
end

-- World position to a spot on the radar. `flip` turns the map so your team attacks right.
local function place(dot: Frame, position: Vector3, flip: number)
	local x = 0.5 + flip * position.X / PITCH.Length
	local y = 0.5 + flip * position.Z / PITCH.Width
	dot.Position = UDim2.fromScale(math.clamp(x, 0, 1), math.clamp(y, 0, 1))
	dot.Visible = true
end

local function teamColorOf(name: any): Color3?
	local team = if type(name) == "string" then Teams:FindFirstChild(name) else nil
	return if team and team:IsA("Team") then team.TeamColor.Color else nil
end

local function refresh()
	-- A team on side -1 defends the left of the world and already attacks right.
	local flip = 1
	local myTeam = localPlayer.Team
	for _, info in GameConfig.Teams do
		if myTeam and info.Name == myTeam.Name then
			flip = -info.Side
		end
	end

	local used = 0
	local function nextDot(color: Color3): Frame
		used += 1
		local dot = dots[used]
		if not dot then
			dot = makeDot(6, color, 2)
			dots[used] = dot
		end
		dot.BackgroundColor3 = color
		return dot
	end

	selfDot.Visible = false
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if not root or not root:IsA("BasePart") or not player.Team then
			continue
		end
		if player == localPlayer then
			selfDot.BackgroundColor3 = player.Team.TeamColor.Color
			place(selfDot, root.Position, flip)
		else
			place(nextDot(player.Team.TeamColor.Color), root.Position, flip)
		end
	end
	local botFolder = Workspace:FindFirstChild("Bots")
	if botFolder then
		for _, bot in botFolder:GetChildren() do
			local root = bot:FindFirstChild("HumanoidRootPart")
			local color = teamColorOf(bot:GetAttribute("Team"))
			if root and root:IsA("BasePart") and color then
				place(nextDot(color), root.Position, flip)
			end
		end
	end
	for index = used + 1, #dots do
		dots[index].Visible = false
	end

	local ballPosition = context.Ball.GetVisualBallPosition()
	if ballPosition then
		place(ballDot, ballPosition, flip)
	else
		ballDot.Visible = false
	end
end

-- The diamond over your own head.
local function attachIndicator(character: Model)
	if indicator then
		indicator:Destroy()
		indicator = nil
	end
	local head = character:WaitForChild("Head", 5)
	if not head or not head:IsA("BasePart") then
		return
	end
	local billboard = Instance.new("BillboardGui")
	billboard.Name = "YouIndicator"
	billboard.Size = UDim2.fromOffset(18, 18)
	billboard.StudsOffset = Vector3.new(0, 4.6, 0)
	billboard.AlwaysOnTop = true
	billboard.Adornee = head
	local diamond = Instance.new("Frame")
	diamond.AnchorPoint = Vector2.new(0.5, 0.5)
	diamond.Position = UDim2.fromScale(0.5, 0.5)
	diamond.Size = UDim2.fromScale(0.62, 0.62)
	diamond.Rotation = 45
	diamond.BorderSizePixel = 0
	diamond.BackgroundColor3 = if localPlayer.Team then localPlayer.Team.TeamColor.Color else WHITE
	local stroke = Instance.new("UIStroke")
	stroke.Color = WHITE
	stroke.Thickness = 2
	stroke.Parent = diamond
	diamond.Parent = billboard
	billboard.Parent = localPlayer:WaitForChild("PlayerGui")
	indicator = billboard
end

function RadarController.SetVisible(visible: boolean)
	gui.Enabled = visible
end

function RadarController.Start(ctx)
	context = ctx
	build(localPlayer:WaitForChild("PlayerGui"))

	RunService.RenderStepped:Connect(function(dt: number)
		sinceUpdate += dt
		if sinceUpdate >= UPDATE_SECONDS and gui.Enabled then
			sinceUpdate = 0
			refresh()
		end
	end)

	ContextActionService:BindAction("ES_Radar", function(_name, state)
		if state == Enum.UserInputState.Begin then
			RadarController.SetVisible(not gui.Enabled)
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.N)

	localPlayer.CharacterAdded:Connect(attachIndicator)
	if localPlayer.Character then
		task.spawn(attachIndicator, localPlayer.Character)
	end
	localPlayer:GetPropertyChangedSignal("Team"):Connect(function()
		if localPlayer.Character then
			task.spawn(attachIndicator, localPlayer.Character)
		end
	end)
end

return RadarController
