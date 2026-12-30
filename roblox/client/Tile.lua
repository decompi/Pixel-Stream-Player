--!strict
-- draws one quarter of the picture. VideoPlayer puts a copy of this in an Actor for every tile, and
-- roblox runs actors on different cpu cores, thats the only reason 1080p works
-- it has to stay disabled in Roflix, only the copies get turned on
local EncodingService = game:GetService("EncodingService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local FrameDecoder = require(ReplicatedStorage:WaitForChild("FrameDecoder"))

local actor = script:GetActor() :: Actor
local SLICES = 4 -- a frame gets decoded in strips, so theres a chance to stop when time is up
local BUDGET = 0.007 -- seconds per game frame, past this it carries on in the next one
local HURRY_BUDGET = 0.013 -- when its behind. a slightly slower game beats a frozen movie

local chunkFrames = actor:GetAttribute("ChunkFrames") :: number
local pieceFrames = actor:GetAttribute("PieceFrames") :: number
local piecesPerChunk = math.ceil(chunkFrames / pieceFrames)
local width, height = actor:GetAttribute("Width") :: number, actor:GetAttribute("Height") :: number
local stripHeight = height // SLICES // 2 * 2

local label = (actor:WaitForChild("Label") :: ObjectValue).Value :: ImageLabel
local image = (label.ImageContent :: any).Object :: EditableImage
local size = Vector2.new(width, height)
local decoder = FrameDecoder.new(width, height)

local chunks: { [number]: buffer } = {} -- still zipped
local frame = -1 -- the one thats in the decoder right now
local slice = SLICES -- how many strips of it are done
local written = -1
local openKey, openData = -1, buffer.create(0)
local nextKey, nextData = -1, openData

local function unzip(key: number): buffer?
	local chunk = chunks[key // piecesPerChunk]
	if not chunk then
		return nil
	end
	local piece = key % piecesPerChunk
	local at = piecesPerChunk * 4
	for before = 0, piece - 1 do
		at += buffer.readu32(chunk, before * 4)
	end
	local length = buffer.readu32(chunk, piece * 4)
	if length == 0 then
		return buffer.create(0) -- the very last chunk can be shorter
	end
	local zipped = buffer.create(length)
	buffer.copy(zipped, 0, chunk, at, length)
	return EncodingService:DecompressBuffer(zipped, Enum.CompressionAlgorithm.Zstd)
end

local function keyOf(index: number): number
	return index // chunkFrames * piecesPerChunk + index % chunkFrames // pieceFrames
end

local function openPiece(index: number): boolean
	local key = keyOf(index)
	if key ~= openKey then
		local data = if key == nextKey then nextData else unzip(key)
		if not data then
			return false -- not downloaded yet
		end
		openKey, openData = key, data
	end
	return true
end

-- shared is how VideoPlayer and all the tiles talk, normal tables dont work between actors
-- want = decode this one, show = put it on screen, and [tile] = the last one that tile finished
local function work(shared: SharedTable, tile: string)
	local started = os.clock()
	if shared.show == frame and slice == SLICES and written ~= frame then
		-- drawing is the one thing that isnt allowed in parallel, its basically free tho
		task.synchronize()
		image:WritePixelsBuffer(Vector2.zero, size, decoder.pixels)
		task.desynchronize()
		written = frame
	end

	local want = shared.want :: number
	local budget = if shared.hurry then HURRY_BUDGET else BUDGET
	while os.clock() - started < budget do
		if slice == SLICES then
			if frame == want then
				-- nothing left to do, so unzip the next piece while we wait
				local upcoming = keyOf(frame) + 1
				if nextKey ~= upcoming then
					local data = unzip(upcoming)
					if data then
						nextKey, nextData = upcoming, data
					end
				end
				return
			end
			-- every frame builds on the one before it, so cant skip any. the first one of a chunk
			-- doesnt need anything tho, thats where it goes after a seek
			local first = want - want % chunkFrames
			local following = if frame >= first and frame < want then frame + 1 else first
			if not openPiece(following) then
				return
			end
			frame, slice = following, 0
		end

		local index = frame % pieceFrames
		if (index + 1) * decoder.frameSize <= buffer.len(openData) then
			local last = slice == SLICES - 1
			decoder:decode(openData, index, frame % chunkFrames == 0, slice * stripHeight, if last then height else (slice + 1) * stripHeight)
			slice += 1
		else
			slice = SLICES -- past the real end of the movie, just keep the last picture
		end
		if slice == SLICES then
			shared[tile] = frame
		end
	end
end

actor:BindToMessage("chunk", function(index: number, chunk: buffer)
	chunks[index] = chunk
end)
actor:BindToMessage("drop", function(index: number)
	chunks[index] = nil
end)
actor:BindToMessage("start", function(shared: SharedTable, tile: string)
	RunService.PreRender:ConnectParallel(function()
		work(shared, tile)
	end)
end)
actor:SetAttribute("Ready", true)
