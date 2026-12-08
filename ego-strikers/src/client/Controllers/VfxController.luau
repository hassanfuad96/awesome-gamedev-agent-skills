-- Client-only effects for abilities and Awakening. Purely cosmetic: everything here is
-- created under the camera (never replicated) and cleans itself up.
-- Sounds: add Sound instances with your own asset IDs where the TODO(audio) notes are.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AbilityConfig = require(Shared.Config.AbilityConfig)
local ProgressionConfig = require(Shared.Config.ProgressionConfig)

local AbilityRemote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("AbilityRemote")

local localPlayer = Players.LocalPlayer

local VfxController = {}

local context

local function effectsFolder(): Instance
	return Workspace.CurrentCamera
end

local function rootOf(player: Player?): BasePart?
	local character = player and player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return root :: BasePart?
end

local function tween(instance: Instance, seconds: number, goal: { [string]: any }, style: Enum.EasingStyle?)
	local info = TweenInfo.new(seconds, style or Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	local t = TweenService:Create(instance, info, goal)
	t:Play()
	return t
end

local function effectPart(shape: Enum.PartType, color: Color3): Part
	local part = Instance.new("Part")
	part.Shape = shape
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.CastShadow = false
	part.Material = Enum.Material.Neon
	part.Color = color
	return part
end

-- Flat expanding ring on the ground.
local function groundRing(position: Vector3, color: Color3, fromDiameter: number, toDiameter: number, seconds: number)
	local part = effectPart(Enum.PartType.Cylinder, color)
	part.Size = Vector3.new(0.1, fromDiameter, fromDiameter)
	part.CFrame = CFrame.new(position) * CFrame.Angles(0, 0, math.rad(90))
	part.Transparency = 0.2
	part.Parent = effectsFolder()
	tween(part, seconds, { Size = Vector3.new(0.1, toDiameter, toDiameter), Transparency = 1 })
	task.delay(seconds, part.Destroy, part)
end

-- Expanding sphere.
local function shockwave(position: Vector3, color: Color3, toDiameter: number, seconds: number)
	local part = effectPart(Enum.PartType.Ball, color)
	part.Material = Enum.Material.ForceField
	part.Size = Vector3.one * 2
	part.CFrame = CFrame.new(position)
	part.Parent = effectsFolder()
	tween(part, seconds, { Size = Vector3.one * toDiameter, Transparency = 1 })
	task.delay(seconds, part.Destroy, part)
end

-- Temporary light trail on a character.
local function characterTrail(root: BasePart, color: Color3, seconds: number)
	local top = Instance.new("Attachment")
	top.Position = Vector3.new(0, 1.2, 0)
	local bottom = Instance.new("Attachment")
	bottom.Position = Vector3.new(0, -1.6, 0)
	local trail = Instance.new("Trail")
	trail.Attachment0 = top
	trail.Attachment1 = bottom
	trail.Color = ColorSequence.new(color)
	trail.LightEmission = 1
	trail.Lifetime = 0.3
	trail.Transparency = NumberSequence.new(0.2, 1)
	trail.FaceCamera = true
	-- Attachments must sit in the character to follow it; they are local-only all the same.
	top.Parent = root
	bottom.Parent = root
	trail.Parent = root
	task.delay(seconds + 0.3, function()
		trail:Destroy()
		top:Destroy()
		bottom:Destroy()
	end)
end

local function feetPosition(root: BasePart): Vector3
	return root.Position - Vector3.new(0, 2.9, 0)
end

-- Field Vision: outline everyone for the local player only.
local function fieldVision(seconds: number)
	local highlights = {}
	for _, player in Players:GetPlayers() do
		if player ~= localPlayer and player.Character then
			local teammate = player.Team ~= nil and player.Team == localPlayer.Team
			local highlight = Instance.new("Highlight")
			highlight.Adornee = player.Character
			highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
			highlight.FillTransparency = 0.75
			highlight.OutlineColor = if teammate then Color3.fromRGB(140, 255, 120) else Color3.fromRGB(255, 80, 80)
			highlight.FillColor = highlight.OutlineColor
			highlight.Parent = effectsFolder()
			table.insert(highlights, highlight)
		end
	end
	task.delay(seconds, function()
		for _, highlight in highlights do
			highlight:Destroy()
		end
	end)
end

-- Ground aura that follows an Awakened player until their Awakening ends.
local function awakeningAura(player: Player, color: Color3, diameter: number)
	local ring = effectPart(Enum.PartType.Cylinder, color)
	ring.Size = Vector3.new(0.1, diameter, diameter)
	ring.Transparency = 0.7
	ring.Parent = effectsFolder()
	local startedAt = os.clock()
	local maxSeconds = AbilityConfig.Ego.AwakeningSeconds + 0.5
	local connection
	connection = RunService.RenderStepped:Connect(function()
		local root = rootOf(player)
		local age = os.clock() - startedAt
		-- The Awakened attribute may replicate after this event, so give it a moment.
		local ended = age > maxSeconds or (age > 1 and player:GetAttribute("Awakened") ~= true)
		if player.Parent == nil or ended or not root then
			connection:Disconnect()
			ring:Destroy()
			return
		end
		ring.CFrame = CFrame.new(feetPosition(root) + Vector3.new(0, 0.08, 0)) * CFrame.Angles(0, 0, math.rad(90))
		ring.Transparency = 0.65 + 0.1 * math.sin(os.clock() * 6)
	end)
end

-- The player's chosen signature colour (a cosmetic), used for their character trails.
local function signatureColor(player: Player?, fallback: Color3): Color3
	local id = player and player:GetAttribute("SignatureColor")
	local entry = if type(id) == "string" then ProgressionConfig.Colors[id] else nil
	return if entry then entry.Color else fallback
end

-- Event handlers ------------------------------------------------------------------------------

local function onFx(abilityId: string, userId: number, data: any)
	local ability = AbilityConfig.Abilities[abilityId]
	local player = Players:GetPlayerByUserId(userId)
	local root = rootOf(player)
	if not ability or not root then
		return
	end
	local color = ability.Color
	-- TODO(audio): play the ability's sound here.

	if abilityId == "LightningDash" then
		characterTrail(root, signatureColor(player, color), ability.Params.Seconds)
		groundRing(feetPosition(root), color, 2, 10, 0.35)
	elseif abilityId == "QuickTurn" then
		groundRing(feetPosition(root), color, 2, 8, 0.3)
	elseif abilityId == "Elastico" then
		characterTrail(root, signatureColor(player, color), ability.Params.Seconds)
		groundRing(feetPosition(root), color, 3, 12, 0.4)
	elseif abilityId == "PowerShot" or abilityId == "CurveShot" then
		local ballPosition = context.Ball.GetVisualBallPosition() or root.Position
		shockwave(ballPosition, color, if abilityId == "PowerShot" then 14 else 9, 0.35)
		if player == localPlayer and abilityId == "PowerShot" then
			context.Camera.Punch(6, 0.25)
		end
	elseif abilityId == "FieldVision" then
		groundRing(feetPosition(root), color, 4, 40, 0.8)
		if player == localPlayer then
			fieldVision(if type(data) == "table" and type(data.seconds) == "number" then data.seconds else 5)
		end
	end
end

local function onAwakening(userId: number, ultimateId: string)
	local ultimate = AbilityConfig.Ultimates[ultimateId]
	local player = Players:GetPlayerByUserId(userId)
	local root = rootOf(player)
	if not ultimate or not player or not root then
		return
	end
	-- TODO(audio): Awakening sting.
	shockwave(root.Position, ultimate.Color, 24, 0.6)
	groundRing(feetPosition(root), ultimate.Color, 4, 30, 0.7)
	local auraDiameter = if ultimateId == "IronTerritory" then ultimate.Params.AuraRadius * 2 else 7
	awakeningAura(player, ultimate.Color, auraDiameter)

	if player == localPlayer then
		context.Camera.Punch(14, 0.8)
		context.HUD.ShowBanner("EGO AWAKENING", ultimate.Name, ultimate.Color, 2)
	else
		context.HUD.ShowBanner(`{player.DisplayName} AWAKENS`, ultimate.Name, ultimate.Color, 1.6)
	end
end

function VfxController.Start(ctx)
	context = ctx
	AbilityRemote.OnClientEvent:Connect(function(kind: string, a: any, b: any, c: any)
		if kind == "Fx" then
			onFx(a, b, c)
		elseif kind == "Awakening" then
			onAwakening(a, b)
		end
	end)
end

return VfxController
