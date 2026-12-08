-- Full-time results: the final score and each team's players with goals, assists and tackles.
-- Shown when the server sends "MatchEnded" and hidden when the next match begins. Player
-- numbers are read from the replicated leaderstats, so nothing here is client-reported.
-- The personal rewards card below it belongs to ProfileController.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared.Config.GameConfig)
local UiFx = require(script.Parent.Parent:WaitForChild("Util"):WaitForChild("UiFx"))

local MatchRemote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("MatchRemote")
local MatchState = ReplicatedStorage:WaitForChild("MatchState")

local localPlayer = Players.LocalPlayer

local PANEL = Color3.fromRGB(10, 12, 18)
local WHITE = Color3.fromRGB(240, 244, 255)
local MUTED = Color3.fromRGB(120, 130, 150)
local GOLD = Color3.fromRGB(255, 200, 40)
local FONT = Enum.Font.GothamBlack
local FONT_BODY = Enum.Font.GothamBold
local ROW_HEIGHT = 16
local HEADER_HEIGHT = 64
local COLUMN_HEADING = 22
local COLUMN_HEIGHT = COLUMN_HEADING + GameConfig.TeamSize * ROW_HEIGHT
local STATS = { "Goals", "Assists", "Tackles" }

local ResultsController = {}

local gui: ScreenGui
local scale: UIScale
local baseScale = 1
local titleLabel: TextLabel
local scoreLabel: TextLabel
local columns: { [string]: Frame } = {}

local function label(parent: Instance, text: string, size: UDim2, position: UDim2, font: Enum.Font?): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Size = size
	l.Position = position
	l.Font = font or FONT_BODY
	l.Text = text
	l.TextColor3 = WHITE
	l.TextScaled = true
	l.Parent = parent
	return l
end

local function statOf(player: Player, statName: string): number
	local stats = player:FindFirstChild("leaderstats")
	local value = stats and stats:FindFirstChild(statName)
	return if value and value:IsA("IntValue") then value.Value else 0
end

local function fillColumn(column: Frame, team: Team?)
	for _, child in column:GetChildren() do
		if child.Name == "Row" then
			child:Destroy()
		end
	end
	local players = if team then team:GetPlayers() else {}
	-- Best first: goals, then assists, then tackles.
	table.sort(players, function(a, b)
		for _, statName in STATS do
			local left, right = statOf(a, statName), statOf(b, statName)
			if left ~= right then
				return left > right
			end
		end
		return a.UserId < b.UserId
	end)
	for index, player in players do
		if index > GameConfig.TeamSize then
			break
		end
		local row = Instance.new("Frame")
		row.Name = "Row"
		row.BackgroundTransparency = 1
		row.Position = UDim2.fromOffset(0, COLUMN_HEADING + (index - 1) * ROW_HEIGHT)
		row.Size = UDim2.new(1, 0, 0, ROW_HEIGHT - 2)
		local name = label(row, player.DisplayName, UDim2.new(1, -96, 1, 0), UDim2.fromOffset(0, 0))
		name.TextXAlignment = Enum.TextXAlignment.Left
		name.TextColor3 = if player == localPlayer then GOLD else WHITE
		for statIndex, statName in STATS do
			label(row, tostring(statOf(player, statName)), UDim2.new(0, 28, 1, 0), UDim2.new(1, -96 + (statIndex - 1) * 32, 0, 0))
		end
		row.Parent = column
	end
end

local function build(playerGui: Instance)
	gui = Instance.new("ScreenGui")
	gui.Name = "MatchResults"
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	gui.DisplayOrder = 4
	gui.Enabled = false
	scale = Instance.new("UIScale")
	scale.Parent = gui

	local panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(0.5, 0)
	panel.Position = UDim2.fromScale(0.5, 0.04)
	panel.Size = UDim2.fromOffset(560, HEADER_HEIGHT + COLUMN_HEIGHT + 10)
	panel.BackgroundColor3 = PANEL
	panel.BackgroundTransparency = 0.08
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, 12)
	c.Parent = panel
	local s = Instance.new("UIStroke")
	s.Color = WHITE
	s.Thickness = 2
	s.Parent = panel

	titleLabel = label(panel, "", UDim2.new(1, -24, 0, 30), UDim2.fromOffset(12, 8), FONT)
	scoreLabel = label(panel, "", UDim2.new(1, -24, 0, 18), UDim2.fromOffset(12, 40))
	scoreLabel.TextColor3 = MUTED

	for index, team in GameConfig.Teams do
		local column = Instance.new("Frame")
		column.Name = team.Name
		column.BackgroundTransparency = 1
		column.Position = UDim2.fromOffset(16 + (index - 1) * 272, HEADER_HEIGHT)
		column.Size = UDim2.fromOffset(256, COLUMN_HEIGHT)
		local heading = label(column, string.upper(team.Name), UDim2.new(1, -96, 0, 18), UDim2.fromOffset(0, 0), FONT)
		heading.TextXAlignment = Enum.TextXAlignment.Left
		heading.TextColor3 = team.Color.Color
		for statIndex, short in { "G", "A", "T" } do
			local head = label(column, short, UDim2.fromOffset(28, 14), UDim2.new(1, -96 + (statIndex - 1) * 32, 0, 2))
			head.TextColor3 = MUTED
		end
		column.Parent = panel
		columns[team.Name] = column
	end

	panel.Parent = gui
	gui.Parent = playerGui

	local camera = Workspace.CurrentCamera
	local function rescale()
		local viewport = camera.ViewportSize
		baseScale = math.clamp(math.min(viewport.X / 700, viewport.Y / 520), 0.5, 1.2)
		scale.Scale = baseScale
	end
	camera:GetPropertyChangedSignal("ViewportSize"):Connect(rescale)
	rescale()
end

local function show(results: any)
	local scores = {}
	local best, bestName, tied = -1, nil, false
	for _, team in GameConfig.Teams do
		local score = if type(results[team.Name]) == "number" then results[team.Name] else 0
		table.insert(scores, tostring(score))
		if score > best then
			best, bestName, tied = score, team.Name, false
		elseif score == best then
			tied = true
		end
	end
	titleLabel.Text = if tied or not bestName then "DRAW" else `{string.upper(bestName)} WINS`
	titleLabel.TextColor3 = WHITE
	for _, team in GameConfig.Teams do
		if not tied and team.Name == bestName then
			titleLabel.TextColor3 = team.Color.Color
		end
	end
	scoreLabel.Text = `FULL TIME   {table.concat(scores, " - ")}`

	local teamService = game:GetService("Teams")
	for teamName, column in columns do
		local team = teamService:FindFirstChild(teamName)
		fillColumn(column, if team and team:IsA("Team") then team else nil)
	end
	gui.Enabled = true
	UiFx.popIn(scale, baseScale, 0.25)
end

function ResultsController.Start(_ctx)
	build(localPlayer:WaitForChild("PlayerGui"))
	MatchRemote.OnClientEvent:Connect(function(kind: string, data: any)
		if kind == "MatchEnded" and type(data) == "table" then
			show(data)
		end
	end)
	MatchState:GetAttributeChangedSignal("Phase"):Connect(function()
		if MatchState:GetAttribute("Phase") ~= "Ended" then
			gui.Enabled = false
		end
	end)
end

return ResultsController
