--!strict
--!native
--!optimize 2

-- the other half of vscode/src/codec.js, if u change the format there change it here too

local FrameDecoder = {}
FrameDecoder.__index = FrameDecoder

-- yuv to rgb, worked out once for every possible byte so the pixel loop is just lookups and adding
local RED_FROM_V = table.create(256, 0)
local GREEN_FROM_U = table.create(256, 0)
local GREEN_FROM_V = table.create(256, 0)
local BLUE_FROM_U = table.create(256, 0)
for byte = 0, 255 do
	local c = byte - 128
	RED_FROM_V[byte + 1] = math.round(1.402 * c)
	GREEN_FROM_U[byte + 1] = math.round(-0.344136 * c)
	GREEN_FROM_V[byte + 1] = math.round(-0.714136 * c)
	BLUE_FROM_U[byte + 1] = math.round(1.772 * c)
end

local function paint(pixels: buffer, at: number, y: number, r: number, g: number, b: number)
	buffer.writeu32(
		pixels,
		at,
		0xFF000000
			+ math.clamp(y + b, 0, 255) * 65536
			+ math.clamp(y + g, 0, 255) * 256
			+ math.clamp(y + r, 0, 255)
	)
end

function FrameDecoder.new(width: number, height: number)
	return setmetatable({
		width = width,
		height = height,
		frameSize = width * height * 3 // 2,
		planes = buffer.create(width * height * 3 // 2), -- current frame as yuv
		pixels = buffer.create(width * height * 4), -- current frame as rgba, what EditableImage wants
	}, FrameDecoder)
end

export type FrameDecoder = typeof(FrameDecoder.new(2, 2))

-- first frame of a chunk doesnt need anything from before it, thats why seeking works
local function addKeyPlane(planes: buffer, raw: buffer, offset: number, start: number, width: number, height: number)
	for y = 0, height - 1 do
		local row = start + y * width
		local value = if y > 0 then buffer.readu8(planes, row - width) else 128
		for i = row, row + width - 1 do
			value = bit32.band(value + buffer.readu8(raw, offset + i), 255)
			buffer.writeu8(planes, i, value)
		end
	end
end

-- top and bottom are for doing only a strip of the picture, but u still gotta go through them in order
function FrameDecoder.decode(self: FrameDecoder, raw: buffer, frameIndex: number, isKey: boolean, top: number, bottom: number)
	local width, height = self.width, self.height
	local planes, pixels = self.planes, self.pixels
	local offset = frameIndex * self.frameSize
	local uStart = width * height
	local vStart = uStart + uStart // 4

	if isKey and top == 0 then
		addKeyPlane(planes, raw, offset, 0, width, height)
		addKeyPlane(planes, raw, offset, uStart, width // 2, height // 2)
		addKeyPlane(planes, raw, offset, vStart, width // 2, height // 2)
	end

	-- 2x2 blocks since every 4 pixels share one colour
	local c = top // 2 * (width // 2)
	for y = top, bottom - 2, 2 do
		for x = 0, width - 2, 2 do
			local upper = y * width + x
			local lower = upper + width
			local uAt, vAt = uStart + c, vStart + c
			c += 1

			if not isKey then
				local topDiff = buffer.readu16(raw, offset + upper)
				local bottomDiff = buffer.readu16(raw, offset + lower)
				local uDiff = buffer.readu8(raw, offset + uAt)
				local vDiff = buffer.readu8(raw, offset + vAt)

				-- nothing changed here so the old pixels are still right, this skips most of the video
				if topDiff + bottomDiff + uDiff + vDiff == 0 then
					continue
				end

				buffer.writeu8(planes, upper, bit32.band(buffer.readu8(planes, upper) + topDiff, 255))
				buffer.writeu8(planes, upper + 1, bit32.band(buffer.readu8(planes, upper + 1) + topDiff // 256, 255))
				buffer.writeu8(planes, lower, bit32.band(buffer.readu8(planes, lower) + bottomDiff, 255))
				buffer.writeu8(planes, lower + 1, bit32.band(buffer.readu8(planes, lower + 1) + bottomDiff // 256, 255))
				buffer.writeu8(planes, uAt, bit32.band(buffer.readu8(planes, uAt) + uDiff, 255))
				buffer.writeu8(planes, vAt, bit32.band(buffer.readu8(planes, vAt) + vDiff, 255))
			end

			local u = buffer.readu8(planes, uAt) + 1
			local v = buffer.readu8(planes, vAt) + 1
			local r = RED_FROM_V[v]
			local g = GREEN_FROM_U[u] + GREEN_FROM_V[v]
			local b = BLUE_FROM_U[u]
			paint(pixels, upper * 4, buffer.readu8(planes, upper), r, g, b)
			paint(pixels, upper * 4 + 4, buffer.readu8(planes, upper + 1), r, g, b)
			paint(pixels, lower * 4, buffer.readu8(planes, lower), r, g, b)
			paint(pixels, lower * 4 + 4, buffer.readu8(planes, lower + 1), r, g, b)
		end
	end
end

return FrameDecoder
