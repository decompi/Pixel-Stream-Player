--!strict
-- roblox only plays sounds that are uploaded, so this doesnt play the movies sound, it rebuilds it
-- any sound is just a bunch of sine waves on top of each other. vscode/src/sound.js figures out which ones and
-- gives us a list of around 3000 short bits of sine ("grains") for every second. each one has an exact start,
-- length, pitch, volume, side and spot in the wave, so together they add up to the real waveform
-- wind and cymbals and breathing arent made of notes tho, thats what the noise bands are for
local SoundService = game:GetService("SoundService")

local Ui = require(script.Parent:WaitForChild("Ui"))

local RATE = 48000 -- all of these have to match sound.js
local STEPS = 60
local BANDS = 14
local NOISE_FROM, NOISE_TO = 200, 16000 -- hz
local PANS = 7
local PLAYERS = 464 -- sound.js never needs more than 448 at once, the rest is just to be safe

-- the sine wave is the oof sound lol. its already inside roblox and theres one wave in the middle of it
-- thats almost a perfect sine, so loop just that wave forever
local OOF = "rbxasset://sounds/oof.ogg"
local OOF_RATE = 22050
local FIRST, LAST = 2258, 2297 -- samples. roblox plays the last one too, so its 40 long and not 39
local SPOTS = LAST - FIRST + 1
local OOF_HZ = OOF_RATE / SPOTS
local OOF_LOUDNESS = 0.836 -- how loud that wave is by itself
local TOP = 5 -- the highest point of the wave is 5 samples in, and spot 0 means the highest point

-- the noise is the falling sound, also already inside roblox. its just really steady wind
-- pitching it up or down moves the good part of it to wherever the band is
local WIND = "rbxasset://sounds/action_falling.ogg"
local WIND_LOOP = NumberRange.new(1.2, 8.7) -- it fades in at the start
local WIND_HZ = 1200 -- the good part
-- how loud every band is after the filters, measured it with an AudioAnalyzer
-- its really quiet by itself. 10 is the most volume one thing can have, so the player AND an extra fader do that
local WIND_LOUDNESS = {
	0.112, 0.105, 0.103, 0.098, 0.101, 0.099, 0.100, 0.101, 0.100, 0.098, 0.096, 0.093, 0.086, 0.075,
}
local NARROW = 3

-- every grain clicks a tiny bit when it starts and stops, 3000 of those a second sound like hiss
-- its all higher than the highest grain so just cut it off. 4 weak filters with these Qs make one really steep one
-- sound.js does the exact same thing, so change both
local CUT = 11500 -- hz
local CUT_SHAPE = { 0.5098, 0.6013, 0.8999, 2.5629 }

local GAIN = 0.8 -- lots of waves can line up and go over the max, this leaves some room

-- Play and Stop can take an exact time, so everything gets booked a bit before u hear it
-- thats why its still perfect when the game drops a frame. sound.js counts on this being 0.08
local AHEAD = 0.08
local REST = 0.015 -- how long a player gets left alone after it stopped
local TOO_LATE = 0.004
local WORTH_JOINING = 0.02 -- a late grain still gets played if theres at least this much of it left

-- the movie and the sound card count time a tiny bit different, so slowly slide over instead of jumping
local MAX_SLIDE = 0.0005 -- seconds per second, way too little to hear
local MAX_OFF = 0.06
local JUMP = 0.3 -- further than this and its a skip and not a hiccup

-- worked out once for every possible byte, same trick as the colours. 255 is 2
local VOLUMES = table.create(256, 0)
local WIND_VOLUMES = table.create(256, 0) -- still has to be divided by the loudness of the band
for byte = 1, 255 do
	local amp = 2 * 10 ^ ((byte - 255) * 0.375 / 20)
	VOLUMES[byte + 1] = amp / OOF_LOUDNESS
	WIND_VOLUMES[byte + 1] = amp / math.sqrt(2)
end

return function()
	local folder = Ui.make("Folder", SoundService, { Name = "RoflixSound" })
	local function connect(from: Instance, to: Instance, pin: string?): Wire
		local wire = Ui.make("Wire", nil, { SourceInstance = from })
		if pin then
			wire.TargetName = pin
		end
		wire.TargetInstance = to
		wire.Parent = to
		return wire
	end

	local stereo = Ui.make("AudioChannelMixer", folder, { Layout = Enum.AudioChannelLayout.Stereo })
	local mixer = Ui.make("AudioFader", folder, { Name = "Mixer", Volume = GAIN })
	-- without this loud scenes crackle
	local limiter = Ui.make("AudioLimiter", folder, { MaxLevel = -1 })
	connect(stereo, mixer)
	connect(mixer, limiter)
	connect(limiter, Ui.make("AudioDeviceOutput", folder, {}))

	-- only the grains go through this, the noise still needs its highs
	local function cutHighs(pin: string): AudioFader
		local start = Ui.make("AudioFader", folder, { Name = `Grains{pin}` })
		local last: Instance = start
		for _, q in CUT_SHAPE do
			local filter = Ui.make("AudioFilter", folder, {
				FilterType = Enum.AudioFilterType.Lowpass12dB,
				Frequency = CUT,
				Q = q,
			})
			connect(last, filter)
			last = filter
		end
		connect(last, stereo, pin)
		return start
	end
	local grainsLeft, grainsRight = cutHighs("Left"), cutHighs("Right")

	-- one for every spot between left and right, players just plug into the one they need
	local sides: { AudioFader } = {}
	for pan = 1, PANS do
		local angle = (pan - 1) / (PANS - 1) * math.pi / 2
		local side = Ui.make("AudioFader", folder, { Name = `Side{pan}` })
		local left = Ui.make("AudioFader", folder, { Volume = math.cos(angle) })
		local right = Ui.make("AudioFader", folder, { Volume = math.sin(angle) })
		connect(side, left)
		connect(side, right)
		connect(left, grainsLeft)
		connect(right, grainsRight)
		sides[pan] = side
	end

	local players: { AudioPlayer } = {}
	local wires: { Wire } = {}
	local plugged: { number } = {} -- which side every player is on
	local free: { { number } } = {} -- the ones that arent doing anything, for every side
	for pan = 1, PANS do
		free[pan] = {}
	end
	for index = 1, PLAYERS do
		local pan = (index - 1) % PANS + 1
		local player = Ui.make("AudioPlayer", folder, {
			Name = `Grain{index}`,
			Asset = OOF,
			Looping = true,
			LoopRegion = NumberRange.new(FIRST / OOF_RATE, LAST / OOF_RATE),
		})
		players[index] = player
		wires[index] = connect(player, sides[pan])
		plugged[index] = pan
		table.insert(free[pan], index)
	end

	local winds: { AudioPlayer } = {}
	local windFaders: { AudioFader } = {}
	local windVolumes = table.create(BANDS * 2, 0)
	for index = 1, BANDS * 2 do
		local band = (index - 1) % BANDS
		local hz = NOISE_FROM * (NOISE_TO / NOISE_FROM) ^ ((band + 0.5) / BANDS)
		local wind = Ui.make("AudioPlayer", folder, {
			Name = `Wind{index}`,
			Asset = WIND,
			Looping = true,
			LoopRegion = WIND_LOOP,
			PlaybackSpeed = hz / WIND_HZ,
			Volume = 10,
		})
		local last: Instance = wind
		-- twice, one filter by itself lets too much of the other bands through
		for _ = 1, 2 do
			local filter = Ui.make("AudioFilter", folder, {
				FilterType = Enum.AudioFilterType.Bandpass,
				Frequency = hz,
				Q = NARROW,
			})
			connect(last, filter)
			last = filter
		end
		local boost = Ui.make("AudioFader", folder, { Volume = 10 })
		local fader = Ui.make("AudioFader", folder, { Volume = 0 })
		connect(last, boost)
		connect(boost, fader)
		connect(fader, stereo, if index <= BANDS then "Left" else "Right")
		winds[index] = wind
		windFaders[index] = fader
	end

	-- players that are busy, sorted by the 1/100 second theyre done in. way cheaper than asking all of them
	local busy: { [number]: { number } } = {}
	local checked: number? = nil

	-- mixer time minus movie time. nil means nothing is playing
	local offset: number? = nil
	local smooth = 0 -- the mixer clock moves in lil steps, so this is the average
	local before = 0 -- mixer time of the last frame
	local second, nextGrain = 0, 0 -- the next one that has to be booked

	local muted = false
	local running = false
	local synth = {}

	local function release(now: number)
		local upTo = math.floor((now - REST) * 100)
		for slot = checked or upTo, upTo - 1 do
			local done = busy[slot]
			if done then
				busy[slot] = nil
				for _, index in done do
					table.insert(free[plugged[index]], index)
				end
			end
		end
		checked = upTo
	end

	-- the mixer clock starts at a huge negative number btw, thats normal
	local function take(pan: number): number?
		local index = table.remove(free[pan])
		if index then
			return index
		end
		-- nobody free on this side, so move one over from whoever has the most
		local most = free[1]
		for _, list in free do
			if #list > #most then
				most = list
			end
		end
		index = table.remove(most)
		if index then
			wires[index].TargetInstance = sides[pan]
			plugged[index] = pan
		end
		return index
	end

	local function silence()
		for index, volume in windVolumes do
			if volume ~= 0 then
				windVolumes[index] = 0
				windFaders[index].Volume = 0
			end
		end
	end

	-- stops everything, also the stuff thats booked but didnt start yet
	local function cut()
		for _, list in busy do
			for _, index in list do
				players[index]:Stop()
				table.insert(free[plugged[index]], index)
			end
		end
		table.clear(busy)
	end

	local function book(data: buffer, grain: number, count: number, start: number, now: number)
		local length = buffer.readu16(data, 4 + 2 * count + 2 * grain) / RATE
		local hz = 20 * 2 ^ (buffer.readu16(data, 4 + 4 * count + 2 * grain) / 6400)
		local spot = buffer.readu8(data, 4 + 6 * count + grain) + TOP
		local late = now + TOO_LATE - start
		if late > 0 then
			-- jump in halfway, but at the right spot of the wave
			if length - late < WORTH_JOINING then
				return
			end
			spot += late * hz * SPOTS
			start += late
			length -= late
		end
		local index = take(buffer.readu8(data, 4 + 8 * count + grain) + 1)
		if not index then
			return
		end
		local player = players[index]
		player.Volume = VOLUMES[buffer.readu8(data, 4 + 7 * count + grain) + 1]
		player.PlaybackSpeed = hz / OOF_HZ
		player.TimePosition = (FIRST + math.floor(spot) % SPOTS) / OOF_RATE
		player:Play(start)
		player:Stop(start + length)
		local slot = math.floor((start + length) * 100)
		local list = busy[slot]
		if list then
			table.insert(list, index)
		else
			busy[slot] = { index }
		end
	end

	-- call it every frame. seconds is all the loaded sound, clock is where the movie is
	-- nil means wait, whats already booked still plays so a tiny hiccup doesnt chop it off
	function synth.play(seconds: { [number]: buffer }?, clock: number)
		if not running then
			return
		end
		local now = SoundService:GetMixerTime()
		release(now)
		if not seconds then
			offset = nil
			silence()
			return
		end

		local at = now - clock
		if not offset then
			offset = at
			smooth = at
		end
		smooth += (at - smooth) * 0.03
		if math.abs(at - (offset :: number)) > MAX_OFF then
			offset = at
			smooth = at
		end
		local most = MAX_SLIDE * math.clamp(now - before, 0, 0.1)
		before = now
		local shift = (offset :: number) + math.clamp(smooth - (offset :: number), -most, most)
		offset = shift

		-- did someone skip?
		if clock + AHEAD < second + nextGrain - JUMP or clock > second + nextGrain + JUMP then
			cut()
			second, nextGrain = clock // 1, 0
		end

		while true do
			local data = seconds[second]
			if data then
				local count = buffer.readu32(data, 0)
				local grain = nextGrain
				-- nextGrain is a time so skips are easy to notice, look up which grain that is
				local low, high = 0, count
				while low < high do
					local middle = (low + high) // 2
					if buffer.readu16(data, 4 + 2 * middle) / RATE < grain then
						low = middle + 1
					else
						high = middle
					end
				end
				local untilTime = math.min(1, now + AHEAD - shift - second)
				for index = low, count - 1 do
					local start = buffer.readu16(data, 4 + 2 * index) / RATE
					if start >= untilTime then
						break
					end
					book(data, index, count, shift + second + start, now)
				end
				nextGrain = math.max(nextGrain, untilTime)
			elseif now - shift > second + 1 then
				nextGrain = 1 -- not loaded in time, go on with the next one
			end
			if nextGrain < 1 then
				break
			end
			second += 1
			nextGrain = 0
		end

		-- the noise cant be booked, but its so blurry anyway that u cant hear if its a few ms off
		local heard = now - shift
		local data = seconds[heard // 1]
		if not data then
			silence()
			return
		end
		local first = 4 + 9 * buffer.readu32(data, 0) + heard % 1 * STEPS // 1
		for index = 1, BANDS * 2 do
			local volume = buffer.readu8(data, first + (index - 1) * STEPS)
			if volume ~= windVolumes[index] then
				windVolumes[index] = volume
				local loudness = WIND_LOUDNESS[(index - 1) % BANDS + 1]
				windFaders[index].Volume = math.min(10, WIND_VOLUMES[volume + 1] / loudness)
			end
		end
	end

	function synth.start()
		running = true
		offset = nil
		second, nextGrain = -1, 0
		for index, wind in winds do
			-- different spots, so its not the same noise 28 times
			wind.TimePosition = WIND_LOOP.Min + index * 0.25
			wind:Play()
		end
	end

	function synth.stop()
		running = false
		offset = nil
		cut()
		silence()
		for _, wind in winds do
			wind:Stop()
		end
	end

	function synth.toggleMute(): boolean
		muted = not muted
		mixer.Volume = if muted then 0 else GAIN
		return muted
	end

	return synth
end
