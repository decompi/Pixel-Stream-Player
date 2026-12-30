--!strict
-- the fullscreen part. downloads everything and keeps the time, the Tiles do the drawing
-- and SoundSynth does the sound
local AssetService = game:GetService("AssetService")
local ContextActionService = game:GetService("ContextActionService")
local EncodingService = game:GetService("EncodingService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local createSynth = require(script.Parent:WaitForChild("SoundSynth"))
local Ui = require(script.Parent:WaitForChild("Ui"))
local tileScript = script.Parent:WaitForChild("Tile") :: LocalScript

local BUFFER_AHEAD = 8 -- chunks (1 second each) to keep downloaded in front
local DOWNLOADS_AT_ONCE = 6
local MAX_BEHIND = 10 -- frames. more than this and the clock waits for the picture
local HIDE_AFTER = 3 -- seconds without touching anything
local SKIP = 10
local SOUND_AHEAD = 0.03 -- seconds, it takes a moment before u hear a change
local SOUND = -1 -- the sound downloads like its one more tile

type Movie = { id: string, title: string }
type Ask = (action: string, id: string?, extra: any) -> (any, string?)
type OnClose = (movie: Movie, seconds: number, finished: boolean) -> ()

return function(parent: Instance, ask: Ask, onClose: OnClose)
	local gui = Ui.make("ScreenGui", parent, {
		Name = "RoflixPlayer",
		DisplayOrder = 10,
		ResetOnSpawn = false,
		ScreenInsets = Enum.ScreenInsets.None,
		Enabled = false,
	})
	local screen = Ui.make("ImageButton", gui, {
		Name = "Screen",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(0, 0, 0),
		Selectable = false,
	})
	-- keeps the shape of the movie, the tiles go inside
	local picture = Ui.make("Frame", screen, {
		Name = "Picture",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
	})
	local pictureShape = Ui.make("UIAspectRatioConstraint", picture, {})
	local root = Ui.root(gui)

	local spinner = Ui.spinner(root)
	local message = Ui.text(root, "", 30, {
		Name = "Message",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.8, 0.3),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextWrapped = true,
	})

	-- one canvas group so the whole overlay fades with a single property
	local overlay = Ui.make("CanvasGroup", root, { Name = "Controls", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 })
	Ui.fade(overlay, Color3.new(0, 0, 0), 90, 0.25, 1, { Size = UDim2.new(1, 0, 0, 200) })
	Ui.fade(overlay, Color3.new(0, 0, 0), 90, 1, 0.1, {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, 280),
	})

	local function iconButton(name: string, icon: string, position: UDim2): TextButton
		local button = Ui.make("TextButton", overlay, {
			Name = name,
			Text = "",
			AnchorPoint = Vector2.new(0, 0.5),
			Position = position,
			Size = UDim2.fromOffset(76, 76),
			BackgroundTransparency = 1,
		})
		local label = Ui.icon(button, icon, 50, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5) })
		Ui.grow(button, label, 1.2)
		return button
	end
	local backButton = iconButton("Back", "arrow-large-left", UDim2.fromOffset(48, 128))
	local playButton = iconButton("Play", "pause-large", UDim2.new(0, 48, 1, -74))
	local rewindButton = iconButton("Rewind", "arrow-rotate-left", UDim2.new(0, 142, 1, -74))
	local forwardButton = iconButton("Forward", "arrow-rotate-right", UDim2.new(0, 236, 1, -74))
	for button, text in { [rewindButton] = "-10", [forwardButton] = "+10" } do
		Ui.text(button, text, 18, {
			FontFace = Ui.BOLD,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 1, -8),
			Size = UDim2.fromOffset(60, 20),
			TextXAlignment = Enum.TextXAlignment.Center,
		})
	end
	local muteButton = iconButton("Mute", "speaker", UDim2.new(1, -124, 1, -74))
	local titleLabel = Ui.text(overlay, "", 30, {
		Name = "Title",
		FontFace = Ui.BOLD,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 1, -74),
		Size = UDim2.new(1, -700, 0, 40),
		TextXAlignment = Enum.TextXAlignment.Center,
	})

	-- the bar is thin but the part u can grab is way taller, else its impossible on a phone
	local bar = Ui.make("TextButton", overlay, {
		Name = "SeekBar",
		Text = "",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 64, 1, -148),
		Size = UDim2.new(1, -250, 0, 48),
		BackgroundTransparency = 1,
		Selectable = false,
	})
	local track = Ui.make("Frame", bar, {
		Name = "Track",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		Size = UDim2.new(1, 0, 0, 7),
		BackgroundColor3 = Color3.fromRGB(110, 110, 110),
	})
	local loadedFill = Ui.make("Frame", track, { Name = "Loaded", Size = UDim2.fromScale(0, 1), BackgroundColor3 = Ui.GREY })
	local fill = Ui.make("Frame", track, { Name = "Fill", Size = UDim2.fromScale(0, 1), BackgroundColor3 = Ui.RED })
	local knob = Ui.make("Frame", fill, {
		Name = "Knob",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(1, 0.5),
		Size = UDim2.fromOffset(24, 24),
		BackgroundColor3 = Ui.RED,
	})
	Ui.make("UICorner", knob, { CornerRadius = UDim.new(1, 0) })
	local timeLabel = Ui.text(overlay, "", 26, {
		Name = "Time",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -56, 1, -148),
		Size = UDim2.fromOffset(120, 30),
		TextXAlignment = Enum.TextXAlignment.Right,
	})
	local hoverTime = Ui.text(overlay, "", 24, {
		Name = "HoverTime",
		AnchorPoint = Vector2.new(0.5, 1),
		Size = UDim2.fromOffset(110, 36),
		BackgroundTransparency = 0.1,
		BackgroundColor3 = Color3.fromRGB(38, 38, 38),
		TextXAlignment = Enum.TextXAlignment.Center,
		Visible = false,
	})
	Ui.make("UICorner", hoverTime, { CornerRadius = UDim.new(0, 4) })

	local movie: Movie? = nil
	local session = 0 -- goes up every open and close, so old downloads know theyre not needed anymore
	local video: any = nil
	local images: { EditableImage } = {}
	local actors: { Actor } = {}
	local shared: any = nil -- how we talk to the tiles, see Tile
	local synth = createSynth()

	-- [second][tile], true once the tile has it. the sound is kept right here
	local loaded: { [number]: { [number]: boolean } } = {}
	local downloading: { [string]: boolean } = {}
	local sounds: { [number]: buffer } = {}
	local clock = 0 -- where we are in the movie, in seconds
	local playing = false
	local dragging = false
	local want = 0 -- the frame the tiles are working on
	local shown = -1
	local jumped = false

	local lastTouched = 0
	local controlsShown = true
	local function showControls(shown: boolean)
		if shown then
			lastTouched = os.clock()
		end
		if shown ~= controlsShown then
			controlsShown = shown
			Ui.tween(overlay, { GroupTransparency = if shown then 0 else 1 }, 0.25)
			UserInputService.MouseIconEnabled = shown
		end
	end

	local function reset()
		session += 1
		video = nil
		shared = nil
		synth.stop()
		for _, actor in actors do
			actor:Destroy()
		end
		-- these are big and roblox only gives u so much memory for them
		for _, image in images do
			image:Destroy()
		end
		picture:ClearAllChildren()
		pictureShape = Ui.make("UIAspectRatioConstraint", picture, {})
		actors, images = {}, {}
		loaded, downloading, sounds = {}, {}, {}
		want, shown, jumped = 0, -1, true
	end

	local function length(): number
		return video.frames / video.fps
	end

	local function close(finished: boolean?)
		if not movie then
			return
		end
		local closing, seconds = movie :: Movie, clock
		movie = nil
		playing = false
		reset()
		showControls(true)
		gui.Enabled = false
		onClose(closing, seconds, finished == true)
	end

	local function setPlaying(value: boolean)
		if video then
			playing = value
			showControls(true)
		end
	end

	local function seek(seconds: number)
		if video then
			clock = math.clamp(seconds, 0, length() - 0.05)
			jumped = true
			showControls(true)
		end
	end

	local function secondNow(): number
		return math.floor(clock * video.fps) // video.chunkFrames
	end

	local function has(index: number, tile: number): boolean
		return loaded[index] ~= nil and loaded[index][tile] == true
	end
	local function hasAll(index: number): boolean
		for tile = if video.sound then SOUND else 0, #video.tiles - 1 do
			if not has(index, tile) then
				return false
			end
		end
		return true
	end

	local function nextMissing(): (number?, number)
		local current = secondNow()
		for index = current, math.min(current + BUFFER_AHEAD, video.chunks - 1) do
			for tile = if video.sound then SOUND else 0, #video.tiles - 1 do
				if not has(index, tile) and not downloading[`{index}/{tile}`] then
					return index, tile
				end
			end
		end
		return nil, 0
	end

	-- drop everything we're not about to watch, else a long movie just eats all the memory
	local function forgetOld()
		local current = secondNow()
		for index in loaded do
			if index < current - 1 or index > current + BUFFER_AHEAD then
				loaded[index] = nil
				sounds[index] = nil
				for _, actor in actors do
					actor:SendMessage("drop", index)
				end
			end
		end
	end

	local function downloadLoop(id: string, mine: number)
		local failures = 0
		while session == mine do
			local index, tile = nextMissing()
			if not index then
				task.wait(0.1)
				continue
			end
			local key = `{index}/{tile}`
			downloading[key] = true
			local chunk, problem
			if tile == SOUND then
				chunk, problem = ask("sound", id, index)
			else
				chunk, problem = ask("chunk", id, index, tile)
			end
			if session ~= mine then
				return
			end
			downloading[key] = nil
			if chunk or (tile == SOUND and problem == "end") then
				loaded[index] = loaded[index] or {}
				loaded[index][tile] = true
				if tile ~= SOUND then
					actors[tile + 1]:SendMessage("chunk", index, chunk)
				elseif chunk then
					sounds[index] = EncodingService:DecompressBuffer(chunk, Enum.CompressionAlgorithm.Zstd)
				end
				failures = 0
				message.Text = ""
			elseif problem == "end" then
				-- the length is a guess while node is still encoding, so it can be a lil too long
				video.chunks = math.min(video.chunks, math.max(index, 1))
				video.frames = math.min(video.frames, video.chunks * video.chunkFrames)
			elseif problem == "converting" then
				-- only matters if its the part we need right now, the rest is just loading ahead
				if index == secondNow() then
					message.Text = "Still converting this part, hang on..."
				end
			else
				failures += 1
				if failures >= 2 then
					message.Text = "Having trouble loading this one, still trying..."
				end
				task.wait(1)
			end
		end
	end

	-- the tiles always work on the next frame already, then they all show it at the exact same time
	-- if everyone just drew when they were done u could see the picture split into 4 for a moment
	-- gives back how many frames behind the clock the picture is
	local function draw(): number
		local last = video.frames - 1
		local due = math.min(math.floor(clock * video.fps), last)
		if jumped then
			jumped = false
			want, shown = due, -1
			forgetOld()
		end
		local ready = true
		for tile = 1, #actors do
			ready = ready and shared[tostring(tile)] == want
		end
		if ready and due >= want then
			shared.show = want
			if want // video.chunkFrames ~= shown // video.chunkFrames then
				forgetOld()
			end
			shown = want
			want = math.min(math.max(due, want + 1), last)
		end
		shared.want = want
		shared.hurry = due - shown > 2
		return if shown < 0 then math.huge else due - shown
	end

	local waitingSince: number? = nil
	RunService.PreRender:Connect(function(dt: number)
		if not video then
			return
		end
		local behind = draw()
		local waiting = behind > MAX_BEHIND
		if waiting then
			waitingSince = waitingSince or os.clock()
		else
			waitingSince = nil
			if playing and not dragging then
				clock += math.min(dt, 0.1)
			end
		end
		-- dont flash the spinner for tiny waits
		spinner.Visible = waitingSince ~= nil and os.clock() - waitingSince > 0.3 and message.Text == ""

		if clock >= length() then
			close(true)
			return
		end
		synth.play(if playing and not dragging and not waitingSince then sounds else nil, clock + SOUND_AHEAD)

		if playing and not dragging and os.clock() - lastTouched > HIDE_AFTER then
			showControls(false)
		end

		if not dragging then
			fill.Size = UDim2.fromScale(clock / length(), 1)
		end
		local upTo = secondNow()
		while hasAll(upTo) do
			upTo += 1
		end
		loadedFill.Size = UDim2.fromScale(math.clamp(upTo / video.chunks, 0, 1), 1)
		timeLabel.Text = Ui.clock(length() - clock)
		local icon = playButton:FindFirstChild("Icon") :: TextLabel
		icon.Text = if playing then "pause-large" else "play-large"
	end)

	backButton.Activated:Connect(function()
		close()
	end)
	playButton.Activated:Connect(function()
		setPlaying(not playing)
	end)
	rewindButton.Activated:Connect(function()
		seek(clock - SKIP)
	end)
	forwardButton.Activated:Connect(function()
		seek(clock + SKIP)
	end)
	local function toggleMute()
		local icon = muteButton:FindFirstChild("Icon") :: TextLabel
		icon.Text = if synth.toggleMute() then "speaker-x" else "speaker"
		showControls(true)
	end
	muteButton.Activated:Connect(toggleMute)
	screen.Activated:Connect(function(input: InputObject)
		-- on a phone the first tap just brings the buttons back, same as every other video app
		if input.UserInputType == Enum.UserInputType.Touch then
			showControls(not controlsShown)
		else
			setPlaying(not playing)
		end
	end)

	local function alphaAt(x: number): number
		return math.clamp((x - bar.AbsolutePosition.X) / bar.AbsoluteSize.X, 0, 1)
	end
	local function showHover(x: number)
		local alpha = alphaAt(x)
		hoverTime.Visible = true
		hoverTime.Text = if video then Ui.clock(alpha * length()) else ""
		hoverTime.Position = UDim2.new(alpha, 64 - 250 * alpha, 1, -178)
	end
	bar.InputBegan:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = video ~= nil
			fill.Size = UDim2.fromScale(alphaAt(input.Position.X), 1)
			showHover(input.Position.X)
		end
	end)
	bar.MouseMoved:Connect(showHover)
	bar.MouseLeave:Connect(function()
		hoverTime.Visible = dragging
	end)
	UserInputService.InputChanged:Connect(function(input: InputObject)
		if not gui.Enabled then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseMovement then
			showControls(true)
		end
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			fill.Size = UDim2.fromScale(alphaAt(input.Position.X), 1)
			showHover(input.Position.X)
		end
	end)
	UserInputService.InputEnded:Connect(function(input: InputObject)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) then
			dragging = false
			hoverTime.Visible = false
			if video then
				seek(alphaAt(input.Position.X) * length())
			end
		end
	end)

	-- same keys as youtube and netflix, plus a controller. only on while a movie is open
	local keys = Ui.make("InputContext", nil, { Name = "RoflixKeys", Enabled = false })
	local function bind(name: string, codes: { Enum.KeyCode }, action: () -> ())
		local input = Ui.make("InputAction", keys, { Name = name, Type = Enum.InputActionType.Bool })
		for _, code in codes do
			Ui.make("InputBinding", input, { KeyCode = code })
		end
		input.Pressed:Connect(action)
	end
	bind("PlayPause", { Enum.KeyCode.Space, Enum.KeyCode.K, Enum.KeyCode.ButtonX }, function()
		setPlaying(not playing)
	end)
	bind("Rewind", { Enum.KeyCode.J, Enum.KeyCode.ButtonL1 }, function()
		seek(clock - SKIP)
	end)
	bind("Forward", { Enum.KeyCode.L, Enum.KeyCode.ButtonR1 }, function()
		seek(clock + SKIP)
	end)
	bind("Mute", { Enum.KeyCode.M, Enum.KeyCode.ButtonY }, toggleMute)
	bind("Close", { Enum.KeyCode.Backspace, Enum.KeyCode.ButtonB }, function()
		close()
	end)
	keys.Parent = ReplicatedStorage

	-- robloxs camera uses the arrow keys too and gets them before any InputAction does
	-- so those have to go through the old system, with a higher priority than the camera (2000)
	local function onArrow(_: string, state: Enum.UserInputState, input: InputObject): Enum.ContextActionResult
		if state == Enum.UserInputState.Begin then
			seek(clock + if input.KeyCode == Enum.KeyCode.Left then -SKIP else SKIP)
		end
		return Enum.ContextActionResult.Sink
	end
	gui:GetPropertyChangedSignal("Enabled"):Connect(function()
		keys.Enabled = gui.Enabled
		if gui.Enabled then
			ContextActionService:BindActionAtPriority("RoflixArrows", onArrow, false, 3000, Enum.KeyCode.Left, Enum.KeyCode.Right)
		else
			ContextActionService:UnbindAction("RoflixArrows")
		end
	end)

	-- one image and one Actor for every tile, gives back what went wrong if something did
	local function makeTiles(info: any): string?
		local mine = session
		pictureShape.AspectRatio = info.width / info.height
		shared = SharedTable.new({ want = -1, show = -1, hurry = false })
		for index, tile in info.tiles do
			local size = Vector2.new(tile.width, tile.height)
			local image = AssetService:CreateEditableImage({ Size = size })
			if not image then
				return "This device is out of image memory"
			end
			table.insert(images, image)
			if not pcall(image.WritePixelsBuffer, image, Vector2.zero, size, buffer.create(size.X * size.Y * 4)) then
				-- making the image always works, its drawing on it that fails if the setting is off
				return "Turn on Allow Mesh / Image APIs in Experience Settings > Security"
			end
			local label = Ui.make("ImageLabel", picture, {
				Name = `Tile{index}`,
				Position = UDim2.fromScale(tile.x / info.width, tile.y / info.height),
				Size = UDim2.fromScale(tile.width / info.width, tile.height / info.height),
				BackgroundTransparency = 1,
				ImageContent = Content.fromObject(image),
			})

			local actor = Ui.make("Actor", nil, { Name = `Tile{index}` })
			for name, value in { Width = tile.width, Height = tile.height, ChunkFrames = info.chunkFrames, PieceFrames = info.pieceFrames } do
				actor:SetAttribute(name, value)
			end
			Ui.make("ObjectValue", actor, { Name = "Label", Value = label })
			local copy = tileScript:Clone()
			copy.Enabled = true
			copy.Parent = actor
			table.insert(actors, actor)
			actor.Parent = script.Parent
		end
		-- messages sent before its listening just get lost
		for index, actor in actors do
			while not actor:GetAttribute("Ready") do
				task.wait()
				if session ~= mine then
					return nil
				end
			end
			actor:SendMessage("start", shared, tostring(index))
		end
		return nil
	end

	local function open(newMovie: Movie, startAt: number)
		reset()
		local mine = session
		movie = newMovie
		clock = startAt
		titleLabel.Text = newMovie.title
		message.Text = ""
		timeLabel.Text = ""
		hoverTime.Visible = false
		fill.Size = UDim2.fromScale(0, 1)
		loadedFill.Size = UDim2.fromScale(0, 1)
		spinner.Visible = true
		gui.Enabled = true
		showControls(true)

		local info = ask("info", newMovie.id)
		if session ~= mine then
			return -- they already went back
		end
		local problem: string? = nil
		if not info then
			problem = "Couldn't load this movie. Is the server running?"
		else
			problem = makeTiles(info)
			if session ~= mine then
				return
			end
		end
		if problem then
			spinner.Visible = false
			message.Text = problem
			return
		end

		video = info
		-- it can be shorter than last time if the file got swapped
		if clock > length() - 5 then
			clock = 0
		end
		playing = true
		synth.start()
		for _ = 1, DOWNLOADS_AT_ONCE do
			task.spawn(downloadLoop, newMovie.id, mine)
		end
	end

	return { open = open }
end
