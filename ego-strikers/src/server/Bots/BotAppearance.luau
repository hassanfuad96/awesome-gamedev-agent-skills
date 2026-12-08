-- Dresses a bot: kit colours, shirt pattern and numbers, a face and hair.
-- Works on the R15 rig and on the block-figure fallback (it skips parts that are missing).
-- Everything is built from colours, parts and text; see KitConfig.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KitConfig = require(ReplicatedStorage:WaitForChild("Shared").Config.KitConfig)

local BotAppearance = {}

local PIXELS_PER_STUD = 50
local DEFAULT_KIT = KitConfig.Teams.Blue

export type Look = {
	number: number,
	shirt: Color3,
	trim: Color3,
	shorts: Color3,
	socks: Color3,
	numberColor: Color3,
	pattern: string,
	skin: Color3,
	hairColor: Color3,
	hairStyle: string,
	face: string,
	keeper: boolean,
}

-- The same bot always looks the same: the choice is seeded by team and slot.
function BotAppearance.lookFor(teamName: string, slotIndex: number, keeper: boolean): Look
	local kit = KitConfig.Teams[teamName] or DEFAULT_KIT
	local seed = slotIndex * 7919
	for i = 1, #teamName do
		seed += string.byte(teamName, i) * 31 * i
	end
	local rng = Random.new(seed)
	local function pick(list)
		return list[rng:NextInteger(1, #list)]
	end
	return {
		number = KitConfig.Numbers[slotIndex] or slotIndex,
		shirt = if keeper then kit.KeeperShirt else kit.Shirt,
		trim = if keeper then kit.KeeperTrim else kit.Trim,
		shorts = if keeper then kit.KeeperShorts else kit.Shorts,
		socks = if keeper then kit.KeeperShirt else kit.Socks,
		numberColor = if keeper then kit.KeeperNumber else kit.Number,
		pattern = if keeper then "Plain" else kit.Pattern,
		skin = pick(KitConfig.SkinTones),
		hairColor = pick(KitConfig.HairColors),
		hairStyle = pick(KitConfig.HairStyles),
		face = pick(KitConfig.Faces),
		keeper = keeper,
	}
end

local function paint(model: Model, names: { string }, color: Color3)
	for _, name in names do
		local part = model:FindFirstChild(name)
		if part and part:IsA("BasePart") then
			part.Color = color
			part.Material = Enum.Material.SmoothPlastic
		end
	end
end

local function band(parent: Instance, color: Color3, position: UDim2, size: UDim2, rotation: number?)
	local frame = Instance.new("Frame")
	frame.BorderSizePixel = 0
	frame.BackgroundColor3 = color
	frame.AnchorPoint = Vector2.new(0.5, 0.5)
	frame.Position = position
	frame.Size = size
	frame.Rotation = rotation or 0
	frame.Parent = parent
end

-- One side of the shirt: pattern, collar and number, drawn on a SurfaceGui.
local function shirtPanel(torso: BasePart, face: Enum.NormalId, look: Look)
	local gui = Instance.new("SurfaceGui")
	gui.Name = if face == Enum.NormalId.Front then "KitFront" else "KitBack"
	gui.Face = face
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = PIXELS_PER_STUD
	gui.LightInfluence = 1
	gui.ZOffset = 1
	gui.ResetOnSpawn = false

	local canvas = Instance.new("Frame")
	canvas.Size = UDim2.fromScale(1, 1)
	canvas.BackgroundTransparency = 1
	canvas.ClipsDescendants = true
	canvas.Parent = gui

	if look.pattern == "Stripes" then
		for _, x in { 0.2, 0.5, 0.8 } do
			band(canvas, look.trim, UDim2.fromScale(x, 0.5), UDim2.fromScale(0.13, 1))
		end
	elseif look.pattern == "Hoops" then
		for _, y in { 0.3, 0.62 } do
			band(canvas, look.trim, UDim2.fromScale(0.5, y), UDim2.fromScale(1, 0.14))
		end
	elseif look.pattern == "Sash" then
		-- Runs shoulder to hip, mirrored on the back so it wraps around the body.
		local angle = if face == Enum.NormalId.Front then 40 else -40
		band(canvas, look.trim, UDim2.fromScale(0.5, 0.5), UDim2.fromScale(0.24, 1.8), angle)
	end
	band(canvas, look.trim, UDim2.fromScale(0.5, 0.03), UDim2.fromScale(0.5, 0.07)) -- collar

	local number = Instance.new("TextLabel")
	number.BackgroundTransparency = 1
	number.Font = KitConfig.NumberFont
	number.Text = tostring(look.number)
	number.TextColor3 = look.numberColor
	number.TextScaled = true
	number.TextStrokeColor3 = Color3.fromRGB(15, 15, 20)
	number.TextStrokeTransparency = 0.25
	number.AnchorPoint = Vector2.new(0.5, 0.5)
	if face == Enum.NormalId.Back then
		number.Position = UDim2.fromScale(0.5, 0.52)
		number.Size = UDim2.fromScale(0.8, 0.62)
	else
		number.Position = UDim2.fromScale(0.5, 0.36)
		number.Size = UDim2.fromScale(0.4, 0.3)
	end
	number.Parent = canvas

	gui.Adornee = torso
	gui.Parent = torso
end

local function hairPiece(head: BasePart, name: string, color: Color3, size: Vector3, offset: Vector3)
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.Color = color
	part.Material = Enum.Material.SmoothPlastic
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.Massless = true
	part.CFrame = head.CFrame * CFrame.new(offset)
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = head
	weld.Part1 = part
	weld.Parent = part
	part.Parent = head
end

-- Hair is a few blocks welded to the head, sized from the head so it fits any rig.
-- The character faces -Z, so +Z is the back of the head.
local function addHair(head: BasePart, look: Look)
	local s = head.Size
	local w, d = s.X * 1.06, s.Z * 1.06
	local style = look.hairStyle
	if style == "Bald" then
		return
	end
	if style == "Mohawk" then
		hairPiece(head, "Hair", look.hairColor, Vector3.new(s.X * 0.22, s.Y * 0.42, d), Vector3.new(0, s.Y * 0.52, 0))
		return
	end
	local capHeight = if style == "Flat" then s.Y * 0.48 else s.Y * 0.3
	local capY = s.Y / 2 - s.Y * 0.12 + capHeight / 2
	-- The cap sits a little back so it does not cover the face.
	hairPiece(head, "Hair", look.hairColor, Vector3.new(w, capHeight, d * 0.92), Vector3.new(0, capY, s.Z * 0.06))
	if style == "Long" then
		hairPiece(head, "HairBack", look.hairColor, Vector3.new(w, s.Y * 0.85, s.Z * 0.28), Vector3.new(0, -s.Y * 0.05, s.Z * 0.45))
	elseif style == "Headband" then
		hairPiece(head, "Headband", look.trim, Vector3.new(w * 1.03, s.Y * 0.12, d * 1.03), Vector3.new(0, s.Y * 0.3, 0))
	end
end

local function addFace(head: BasePart, look: Look)
	local decal = head:FindFirstChild("face") or head:FindFirstChildOfClass("Decal")
	if not decal or not decal:IsA("Decal") then
		decal = Instance.new("Decal")
		decal.Name = "face"
		decal.Parent = head
	end
	local face = decal :: Decal
	face.Face = Enum.NormalId.Front
	face.Texture = look.face
end

-- Dress `model`. Safe on any rig: missing parts are skipped.
function BotAppearance.apply(model: Model, look: Look)
	local skinParts = { "Head", "LeftLowerArm", "RightLowerArm", "LeftHand", "RightHand" }
	paint(model, skinParts, look.skin)
	paint(model, { "UpperTorso", "Torso", "LeftUpperArm", "RightUpperArm", "LeftArm", "RightArm" }, look.shirt)
	paint(model, { "LowerTorso", "LeftUpperLeg", "RightUpperLeg", "LeftLeg", "RightLeg" }, look.shorts)
	paint(model, { "LeftLowerLeg", "RightLowerLeg" }, look.socks)
	paint(model, { "LeftFoot", "RightFoot" }, KitConfig.Boots)
	if look.keeper then
		-- Long sleeves and gloves.
		paint(model, { "LeftLowerArm", "RightLowerArm" }, look.shirt)
		paint(model, { "LeftHand", "RightHand", "LeftGlove", "RightGlove" }, KitConfig.Gloves)
	else
		paint(model, { "LeftGlove", "RightGlove" }, look.skin) -- the block figure's hands
	end

	local torso = model:FindFirstChild("UpperTorso") or model:FindFirstChild("Torso")
	if torso and torso:IsA("BasePart") then
		shirtPanel(torso, Enum.NormalId.Front, look)
		shirtPanel(torso, Enum.NormalId.Back, look)
	end
	local head = model:FindFirstChild("Head")
	if head and head:IsA("BasePart") then
		addFace(head, look)
		addHair(head, look)
	end
	model:SetAttribute("ShirtNumber", look.number)
end

return BotAppearance
