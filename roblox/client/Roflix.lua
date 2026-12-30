--!strict
-- the menu. VideoPlayer, SoundSynth, Ui and Tile all go inside this one
local AssetService = game:GetService("AssetService")
local EncodingService = game:GetService("EncodingService")
local GuiService = game:GetService("GuiService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")
local UserInputService = game:GetService("UserInputService")

local FrameDecoder = require(ReplicatedStorage:WaitForChild("FrameDecoder"))
local Ui = require(script:WaitForChild("Ui"))
local createPlayer = require(script:WaitForChild("VideoPlayer"))
local remote = ReplicatedStorage:WaitForChild("Roflix") :: RemoteFunction

local MARGIN = 64
local CARD = Vector2.new(352, 198)
local CARD_GAP = 14
local ROW_HEIGHT = 296
local REFRESH_EVERY = 20 -- seconds, new movies just show up
local ART_SIZE = { card = Vector2.new(384, 216), hero = Vector2.new(1024, 576) }
local ART_AT_ONCE = 4

type Movie = {
	id: string,
	title: string,
	year: number?,
	description: string,
	genre: string,
	seconds: number,
	addedAt: number,
}

local function ask(action: string, id: string?, extra: any, tile: number?): (any, string?)
	while true do
		local ok, result, problem = pcall(remote.InvokeServer, remote, action, id, extra, tile)
		if ok and problem == "slow down" then
			task.wait(0.5)
			continue
		end
		return if ok then result else nil, if ok then problem else "failed"
	end
end

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui") :: PlayerGui
playerGui.ScreenOrientation = Enum.ScreenOrientation.LandscapeSensor
StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.All, false)

local gui = Ui.make("ScreenGui", playerGui, {
	Name = "Roflix",
	ResetOnSpawn = false,
	ScreenInsets = Enum.ScreenInsets.None,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
})
-- theres still a whole 3d world back there
Ui.make("Frame", gui, { Name = "Back", Size = UDim2.fromScale(1, 1), BackgroundColor3 = Ui.BACK })

local movies: { Movie } = {}
local progress: { [string]: { seconds: number, at: number } } = {} -- how far u got, by movie id
local layout: (number, number) -> ()
local root = Ui.root(gui, function(width, height)
	layout(width, height)
end)

local home = Ui.make("ScrollingFrame", root, {
	Name = "Home",
	Size = UDim2.fromScale(1, 1),
	BackgroundTransparency = 1,
	ScrollBarThickness = 0,
	ScrollBarImageTransparency = 1, -- 0 thickness still draws a lil line somehow
	ScrollingDirection = Enum.ScrollingDirection.Y,
	Visible = false,
})
local hero = Ui.make("ImageLabel", home, {
	Name = "Hero",
	BackgroundColor3 = Ui.BACK,
	ScaleType = Enum.ScaleType.Crop,
	ClipsDescendants = true,
})
Ui.fade(hero, Color3.new(0, 0, 0), 0, 0.15, 1, { Size = UDim2.fromScale(0.65, 1) })
Ui.fade(hero, Ui.BACK, 90, 1, 0, {
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.fromScale(0, 1),
	Size = UDim2.fromScale(1, 0.45),
})
local heroText = Ui.make("Frame", hero, {
	Name = "Text",
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.new(0, MARGIN, 1, -120),
	Size = UDim2.new(0.5, 0, 0, 0),
	AutomaticSize = Enum.AutomaticSize.Y,
	BackgroundTransparency = 1,
})
Ui.make("UISizeConstraint", heroText, { MinSize = Vector2.new(520, 0), MaxSize = Vector2.new(820, 1000) })
Ui.make("UIListLayout", heroText, { Padding = UDim.new(0, 18), SortOrder = Enum.SortOrder.LayoutOrder })
local heroTitle = Ui.text(heroText, "", 84, {
	Name = "Title",
	FontFace = Ui.BOLD,
	LayoutOrder = 1,
	Size = UDim2.fromScale(1, 0),
	AutomaticSize = Enum.AutomaticSize.Y,
	TextWrapped = true,
	LineHeight = 0.95,
	TextTruncate = Enum.TextTruncate.None,
})
local heroMeta = Ui.text(heroText, "", 26, {
	Name = "Meta",
	LayoutOrder = 2,
	Size = UDim2.new(1, 0, 0, 30),
	TextColor3 = Ui.GREY,
})
local heroAbout = Ui.text(heroText, "", 27, {
	Name = "About",
	LayoutOrder = 3,
	Size = UDim2.fromScale(1, 0),
	AutomaticSize = Enum.AutomaticSize.Y,
	TextWrapped = true,
	TextYAlignment = Enum.TextYAlignment.Top,
})
-- 3 lines, the rest is in more info
Ui.make("UISizeConstraint", heroAbout, { MaxSize = Vector2.new(math.huge, 96) })
local heroButtons = Ui.make("Frame", heroText, {
	Name = "Buttons",
	LayoutOrder = 4,
	Size = UDim2.new(1, 0, 0, 60),
	BackgroundTransparency = 1,
})
Ui.make("UIListLayout", heroButtons, {
	FillDirection = Enum.FillDirection.Horizontal,
	Padding = UDim.new(0, 16),
	SortOrder = Enum.SortOrder.LayoutOrder,
})
local heroPlay = Ui.button(heroButtons, "play-large", "Play", true, { Name = "Play", LayoutOrder = 1 })
local heroInfo = Ui.button(heroButtons, "circle-i", "More Info", false, { Name = "Info", LayoutOrder = 2 })

local rows = Ui.make("Frame", home, { Name = "Rows", BackgroundTransparency = 1 })

-- stays on top while u scroll, goes dark once theres stuff behind it
local nav = Ui.make("Frame", root, { Name = "Nav", BackgroundColor3 = Ui.BACK, BackgroundTransparency = 1 })
Ui.fade(nav, Color3.new(0, 0, 0), 90, 0.35, 1, { Size = UDim2.fromScale(1, 1.4) })
local logo = Ui.text(nav, "ROFLIX", 54, {
	Name = "Logo",
	FontFace = Font.new("rbxasset://fonts/families/Oswald.json", Enum.FontWeight.Bold),
	TextColor3 = Ui.RED,
	AnchorPoint = Vector2.new(0, 0.5),
	Size = UDim2.fromOffset(200, 60),
	TextTruncate = Enum.TextTruncate.None,
})
local avatar = Ui.make("ImageLabel", nav, {
	Name = "Avatar",
	AnchorPoint = Vector2.new(1, 0.5),
	Size = UDim2.fromOffset(46, 46),
	BackgroundColor3 = Color3.fromRGB(60, 60, 60),
	Image = `rbxthumb://type=AvatarHeadShot&id={localPlayer.UserId}&w=150&h=150`,
})
Ui.make("UICorner", avatar, { CornerRadius = UDim.new(0, 6) })

local spinner = Ui.spinner(root)
local notice = Ui.text(root, "", 32, {
	Name = "Notice",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromScale(0.8, 0.3),
	TextXAlignment = Enum.TextXAlignment.Center,
	TextWrapped = true,
})

function layout(width: number, height: number)
	-- on short screens the text still needs somewhere to go
	local heroHeight = math.max(height * 0.8, 620)
	hero.Size = UDim2.fromOffset(width, heroHeight)
	rows.Position = UDim2.fromOffset(0, heroHeight - 84)
	local rowCount = #rows:GetChildren()
	rows.Size = UDim2.fromOffset(width, rowCount * ROW_HEIGHT)
	home.CanvasSize = UDim2.fromOffset(0, heroHeight - 84 + rowCount * ROW_HEIGHT + 40)

	-- robloxs own menu button sits in the top left corner, start next to it
	local scale = gui.AbsoluteSize.Y / height
	local inset = GuiService.TopbarInset
	local navHeight = math.max(inset.Height / scale, 72)
	nav.Size = UDim2.fromOffset(width, navHeight)
	logo.Position = UDim2.new(0, math.max(inset.Min.X / scale + 12, MARGIN), 0.5, 0)
	avatar.Position = UDim2.new(1, -MARGIN, 0.5, 0)
end
GuiService:GetPropertyChangedSignal("TopbarInset"):Connect(function()
	layout(root.Size.X.Offset, root.Size.Y.Offset)
end)
home:GetPropertyChangedSignal("CanvasPosition"):Connect(function()
	nav.BackgroundTransparency = 1 - math.clamp(home.CanvasPosition.Y / 200, 0, 1)
end)

-- pictures come from the server in the same format as the video, just 1 frame long
local art: { [string]: EditableImage } = {}
local featured: Movie? = nil -- the one in the big spot
local artLoading = 0
local dropHero: (Movie) -> ()
local function setArt(label: ImageLabel | ImageButton, movie: Movie, size: "card" | "hero")
	task.spawn(function()
		local key = `{movie.id}/{size}`
		if not art[key] then
			while artLoading >= ART_AT_ONCE do
				task.wait(0.05)
			end
			artLoading += 1
			local data = ask("art", movie.id, size)
			artLoading -= 1
			local pixels = ART_SIZE[size]
			local image = if data and not art[key] then AssetService:CreateEditableImage({ Size = pixels }) else nil
			if image then
				local decoder = FrameDecoder.new(pixels.X, pixels.Y)
				decoder:decode(EncodingService:DecompressBuffer(data, Enum.CompressionAlgorithm.Zstd), 0, true, 0, pixels.Y)
				-- fails if Allow Mesh / Image APIs is off, u just get the plain card then
				if pcall(image.WritePixelsBuffer, image, Vector2.zero, pixels, decoder.pixels) then
					art[key] = image
				end
			end
		end
		if not label.Parent and size == "hero" then
			dropHero(movie) -- closed before it even loaded
		elseif art[key] and label.Parent then
			label.ImageContent = Content.fromObject(art[key])
		end
	end)
end

-- the big ones are 2 mb each and roblox only gives u so much, so throw it away once its closed
function dropHero(movie: Movie)
	local key = `{movie.id}/hero`
	if art[key] and not (featured and featured.id == movie.id) then
		art[key]:Destroy()
		art[key] = nil
	end
end

local function describe(movie: Movie): string
	local parts = { movie.genre, Ui.length(movie.seconds) }
	if movie.year then
		table.insert(parts, 1, tostring(movie.year))
	end
	return table.concat(parts, "  •  ")
end

local function progressBar(parent: Instance, movie: Movie, props: { [string]: any })
	local saved = progress[movie.id]
	if saved then
		local track = Ui.make("Frame", parent, { Name = "Progress", BackgroundColor3 = Color3.fromRGB(90, 90, 90) })
		for name, value in props do
			track[name] = value
		end
		Ui.make("Frame", track, {
			Size = UDim2.fromScale(math.clamp(saved.seconds / movie.seconds, 0.02, 1), 1),
			BackgroundColor3 = Ui.RED,
		})
	end
end

local render: () -> ()
local player = createPlayer(playerGui, ask, function(movie, seconds, finished)
	if finished then
		progress[movie.id] = nil
	elseif seconds > 3 then
		progress[movie.id] = { seconds = seconds, at = os.clock() }
	end
	gui.Enabled = true
	render()
end)

local function play(movie: Movie, fromStart: boolean?)
	local saved = progress[movie.id]
	-- no point drawing the menu behind a fullscreen video
	gui.Enabled = false
	player.open(movie, if saved and not fromStart then saved.seconds else 0)
end

local function showDetails(movie: Movie)
	local shade = Ui.make("TextButton", root, {
		Name = "Details",
		Text = "",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 1,
		Selectable = false,
	})
	local height = math.min(root.Size.Y.Offset - 60, 760)
	local panel = Ui.make("CanvasGroup", shade, {
		Name = "Panel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.53),
		Size = UDim2.fromOffset(860, height),
		BackgroundColor3 = Color3.fromRGB(24, 24, 24),
		GroupTransparency = 1,
		Active = true, -- so clicking the panel doesnt count as clicking next to it
	})
	Ui.make("UICorner", panel, { CornerRadius = UDim.new(0, 12) })
	local picture = Ui.make("ImageLabel", panel, {
		Name = "Picture",
		Size = UDim2.new(1, 0, 0, height - 260),
		BackgroundColor3 = Color3.fromRGB(40, 40, 40),
		ScaleType = Enum.ScaleType.Crop,
	})
	setArt(picture, movie, "hero")
	picture.Destroying:Connect(function()
		dropHero(movie)
	end)
	Ui.fade(picture, Color3.fromRGB(24, 24, 24), 90, 1, 0, {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.fromScale(1, 0.7),
	})
	Ui.text(picture, movie.title, 56, {
		Name = "Title",
		FontFace = Ui.BOLD,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 48, 1, -92),
		Size = UDim2.new(1, -96, 0, 124),
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Bottom,
	})
	local buttons = Ui.make("Frame", picture, {
		Name = "Buttons",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 48, 1, -14),
		Size = UDim2.new(1, -96, 0, 60),
		BackgroundTransparency = 1,
	})
	Ui.make("UIListLayout", buttons, {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 16),
		SortOrder = Enum.SortOrder.LayoutOrder,
	})
	local saved = progress[movie.id]
	local playButton = Ui.button(buttons, "play-large", if saved then "Resume" else "Play", true, { Name = "Play", LayoutOrder = 1 })
	playButton.Activated:Connect(function()
		shade:Destroy()
		play(movie)
	end)
	if saved then
		Ui.button(buttons, "arrow-rotate-left", "Start Over", false, { Name = "StartOver", LayoutOrder = 2 }).Activated:Connect(function()
			shade:Destroy()
			play(movie, true)
		end)
	end
	progressBar(panel, movie, { Position = UDim2.new(0, 48, 0, height - 244), Size = UDim2.new(1, -96, 0, 5) })
	Ui.text(panel, describe(movie), 25, {
		Name = "Meta",
		Position = UDim2.new(0, 48, 0, height - 218),
		Size = UDim2.new(1, -96, 0, 30),
		TextColor3 = Ui.GREY,
	})
	Ui.text(panel, if movie.description ~= "" then movie.description else "No description.", 26, {
		Name = "About",
		Position = UDim2.new(0, 48, 0, height - 176),
		Size = UDim2.new(1, -96, 0, 150),
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
	})
	local closeButton = Ui.make("TextButton", panel, {
		Name = "Close",
		Text = "",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -20, 0, 20),
		Size = UDim2.fromOffset(60, 60),
		BackgroundColor3 = Color3.fromRGB(24, 24, 24),
	})
	Ui.make("UICorner", closeButton, { CornerRadius = UDim.new(1, 0) })
	Ui.icon(closeButton, "x-large", 30, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5) })

	local function hide()
		shade:Destroy()
	end
	closeButton.Activated:Connect(hide)
	shade.Activated:Connect(hide)
	Ui.tween(shade, { BackgroundTransparency = 0.3 })
	Ui.tween(panel, { GroupTransparency = 0, Position = UDim2.fromScale(0.5, 0.5) })
	if UserInputService.PreferredInput == Enum.PreferredInput.Gamepad then
		GuiService.SelectedObject = playButton
	end
end

local function addCard(parent: Instance, movie: Movie, order: number)
	-- the holder keeps its size, else growing the card would push the others around
	local holder = Ui.make("Frame", parent, {
		Name = movie.id,
		LayoutOrder = order,
		Size = UDim2.fromOffset(CARD.X, CARD.Y),
		BackgroundTransparency = 1,
	})
	local card = Ui.make("ImageButton", holder, {
		Name = "Card",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(42, 42, 42),
		ScaleType = Enum.ScaleType.Crop,
	})
	Ui.make("UICorner", card, { CornerRadius = UDim.new(0, 8) })
	local fade = Ui.fade(card, Color3.new(0, 0, 0), 90, 1, 0.1, {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.fromScale(1, 0.55),
	})
	Ui.make("UICorner", fade, { CornerRadius = UDim.new(0, 8) })
	Ui.text(card, movie.title, 27, {
		Name = "Title",
		FontFace = Ui.BOLD,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 16, 1, -18),
		Size = UDim2.new(1, -32, 0, 30),
	})
	progressBar(card, movie, { AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 16, 1, -9), Size = UDim2.new(1, -32, 0, 5) })
	Ui.grow(card, card, 1.06)
	card.Activated:Connect(function()
		showDetails(movie)
	end)
	setArt(card, movie, "card")
end

local function addRow(name: string, list: { Movie }, order: number)
	local row = Ui.make("Frame", rows, {
		Name = name,
		Position = UDim2.fromOffset(0, (order - 1) * ROW_HEIGHT),
		Size = UDim2.new(1, 0, 0, ROW_HEIGHT),
		BackgroundTransparency = 1,
	})
	Ui.text(row, name, 32, {
		Name = "Heading",
		FontFace = Ui.BOLD,
		Position = UDim2.fromOffset(MARGIN, 0),
		Size = UDim2.new(1, -MARGIN * 2, 0, 40),
	})
	-- a bit taller than the cards, else the top gets cut off when they grow
	local width = #list * (CARD.X + CARD_GAP) - CARD_GAP
	local strip = Ui.make("ScrollingFrame", row, {
		Name = "Strip",
		Position = UDim2.fromOffset(0, 42),
		Size = UDim2.new(1, 0, 0, CARD.Y + 24),
		CanvasSize = UDim2.fromOffset(width + MARGIN * 2, 0),
		BackgroundTransparency = 1,
		ScrollBarThickness = 0,
		ScrollBarImageTransparency = 1, -- 0 thickness still draws a lil line somehow
		ScrollingDirection = Enum.ScrollingDirection.X,
		Selectable = false,
		-- with a mouse the wheel should move the page, not get stuck on whatever row its over
		ScrollingEnabled = UserInputService.PreferredInput == Enum.PreferredInput.Touch,
	})
	Ui.make("UIPadding", strip, { PaddingLeft = UDim.new(0, MARGIN), PaddingTop = UDim.new(0, 12) })
	Ui.make("UIListLayout", strip, {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, CARD_GAP),
		SortOrder = Enum.SortOrder.LayoutOrder,
	})
	for i, movie in list do
		addCard(strip, movie, i)
	end

	-- arrows for mouse people, only if theres something to scroll to
	for _, side in { -1, 1 } do
		local arrow = Ui.make("TextButton", row, {
			Name = if side < 0 then "Left" else "Right",
			Text = "",
			AnchorPoint = Vector2.new(if side < 0 then 0 else 1, 0),
			Position = UDim2.new(if side < 0 then 0 else 1, 0, 0, 54),
			Size = UDim2.fromOffset(MARGIN - 8, CARD.Y),
			BackgroundColor3 = Color3.new(0, 0, 0),
			BackgroundTransparency = 0.4,
			Selectable = false,
		})
		Ui.icon(arrow, if side < 0 then "chevron-large-left" else "chevron-large-right", 40, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
		})
		local function limit(): number
			return math.max(strip.AbsoluteCanvasSize.X - strip.AbsoluteWindowSize.X, 0)
		end
		local function refresh()
			local x = strip.CanvasPosition.X
			arrow.Visible = if side < 0 then x > 4 else x < limit() - 4
		end
		arrow.Activated:Connect(function()
			local x = strip.CanvasPosition.X + side * strip.AbsoluteWindowSize.X * 0.8
			Ui.tween(strip, { CanvasPosition = Vector2.new(math.clamp(x, 0, limit()), 0) }, 0.35)
		end)
		strip:GetPropertyChangedSignal("CanvasPosition"):Connect(refresh)
		strip:GetPropertyChangedSignal("AbsoluteWindowSize"):Connect(refresh)
		strip:GetPropertyChangedSignal("AbsoluteCanvasSize"):Connect(refresh)
		refresh()
	end
end

heroPlay.Activated:Connect(function()
	if featured then
		play(featured)
	end
end)
heroInfo.Activated:Connect(function()
	if featured then
		showDetails(featured)
	end
end)

function render()
	rows:ClearAllChildren()
	home.Visible = #movies > 0
	if #movies == 0 then
		return
	end

	-- the newest one gets the big spot
	local newest = movies[1]
	for _, movie in movies do
		if movie.addedAt > newest.addedAt then
			newest = movie
		end
	end
	if not featured or featured.id ~= newest.id then
		hero.ImageContent = Content.none
		setArt(hero, newest, "hero")
	end
	featured = newest
	heroTitle.Text = newest.title
	heroMeta.Text = describe(newest)
	heroAbout.Text = newest.description
	heroAbout.Visible = newest.description ~= "";
	(heroPlay:FindFirstChild("Label") :: TextLabel).Text = if progress[newest.id] then "Resume" else "Play"

	local order = 0
	local started = {}
	local genres: { [string]: { Movie } } = {}
	local names: { string } = {}
	for _, movie in movies do
		if progress[movie.id] then
			table.insert(started, movie)
		end
		if not genres[movie.genre] then
			genres[movie.genre] = {}
			table.insert(names, movie.genre)
		end
		table.insert(genres[movie.genre], movie)
	end
	if #started > 0 then
		table.sort(started, function(a, b)
			return progress[a.id].at > progress[b.id].at
		end)
		order += 1
		addRow("Continue Watching", started, order)
	end
	table.sort(names)
	for _, name in names do
		order += 1
		addRow(name, genres[name], order)
	end
	layout(root.Size.X.Offset, root.Size.Y.Offset)
end

local shown = ""
while true do
	local list = ask("library")
	spinner.Visible = false
	if list then
		-- only redraw if something actually changed, else it would mess with ur scrolling
		local now = HttpService:JSONEncode(list)
		if now ~= shown then
			shown = now
			movies = list
			render()
			if UserInputService.PreferredInput == Enum.PreferredInput.Gamepad and not GuiService.SelectedObject then
				GuiService.SelectedObject = heroPlay
			end
		end
		notice.Text = if #movies == 0 then "No movies yet. Put some in the movies folder." else ""
	elseif #movies == 0 then
		notice.Text = "Can't reach the video server. Is it running?"
	end
	task.wait(if list then REFRESH_EVERY else 3)
end
