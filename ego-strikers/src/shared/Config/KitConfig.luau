-- What bots wear and look like. Everything is made from colours, simple shapes and text, so
-- no uploaded assets are needed.
--
-- Pattern: "Plain", "Stripes" (vertical), "Hoops" (horizontal) or "Sash" (diagonal band).
-- The pattern, collar and numbers are drawn on the front and back of the shirt.

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

local KitConfig = {
	-- One kit per team in GameConfig.Teams, by team name.
	Teams = table.freeze({
		Blue = table.freeze({
			Shirt = rgb(20, 100, 235),
			Trim = rgb(255, 255, 255),
			Pattern = "Stripes",
			Shorts = rgb(18, 28, 70),
			Socks = rgb(20, 100, 235),
			Number = rgb(255, 255, 255),
			KeeperShirt = rgb(250, 205, 40),
			KeeperTrim = rgb(30, 30, 36),
			KeeperShorts = rgb(30, 30, 36),
			KeeperNumber = rgb(30, 30, 36),
		}),
		Red = table.freeze({
			Shirt = rgb(215, 30, 40),
			Trim = rgb(255, 255, 255),
			Pattern = "Sash",
			Shorts = rgb(245, 245, 245),
			Socks = rgb(215, 30, 40),
			Number = rgb(255, 255, 255),
			KeeperShirt = rgb(40, 190, 110),
			KeeperTrim = rgb(20, 40, 30),
			KeeperShorts = rgb(20, 40, 30),
			KeeperNumber = rgb(255, 255, 255),
		}),
	}),

	-- Shirt number for each formation slot (see GameConfig.Formation; the last is the keeper).
	Numbers = table.freeze({ 9, 8, 11, 7, 5, 10, 6, 3, 2, 4, 1 }),

	Boots = rgb(20, 20, 24),
	Gloves = rgb(255, 255, 255),

	-- Each bot gets a skin tone, hair colour and hair style. The choice depends only on the
	-- team and slot, so a bot looks the same every match and on every server.
	SkinTones = table.freeze({
		rgb(255, 224, 196),
		rgb(240, 200, 165),
		rgb(215, 165, 120),
		rgb(165, 115, 80),
		rgb(110, 75, 55),
		rgb(75, 50, 38),
	}),
	HairColors = table.freeze({
		rgb(25, 22, 20),
		rgb(60, 40, 25),
		rgb(110, 70, 35),
		rgb(200, 165, 90),
		rgb(150, 45, 25),
		rgb(190, 190, 195),
	}),
	-- "Short", "Flat" (flat top), "Long" (covers the neck), "Headband", "Mohawk" or "Bald".
	HairStyles = table.freeze({ "Short", "Short", "Flat", "Long", "Headband", "Mohawk", "Bald" }),

	-- The classic Roblox face, which ships with every client. Replace with your own decal
	-- ids for variety; each bot picks one from the list.
	Faces = table.freeze({ "rbxasset://textures/face.png" }),

	NumberFont = Enum.Font.GothamBlack,
}

return table.freeze(KitConfig)
