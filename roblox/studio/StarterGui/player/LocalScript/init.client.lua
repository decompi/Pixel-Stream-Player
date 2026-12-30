local toggle = false



























--[[local cloneframe = script.Frame

local layout = 1
for y = 1, 90 do
	for x = 1, 160 do
		local clone = cloneframe:Clone()
		clone.Name = y..","..x
		clone.Parent = workspace.Part.SurfaceGui
		clone.LayoutOrder = layout
		layout += 1
	end
end

task.wait(2)

local VideoData = game.ReplicatedStorage.RemoteFunction:InvokeServer()
local Frames = VideoData.frames

for frame = 1, VideoData.length, 1 do
	for y = 1, 90 do
		for x = 1, 160 do
			local RGB = Color3.fromRGB(Frames[frame][y][x].r, Frames[frame][y][x].g, Frames[frame][y][x].b)
			local Transparency = 1-(Frames[frame][y][x].a/255)
			workspace.Part.SurfaceGui[y..","..x].BackgroundColor3 = RGB
		end
	end
end]]


--[[

MY CODE

]]
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local VideoData
local decoded = {}
--[[ReplicatedStorage.RemoteFunction.OnClientInvoke = function(json, index)
	VideoData = {
		length = 20
	}
	decoded[index] = json
	print("Recieved data from the server: ", #index)
end]]
ReplicatedStorage.RemoteEvent.OnClientEvent:Connect(function(json, index)
	VideoData = {
		length = 20,
		full = 40,
	}
	decoded[index] = json
	print("Recieved data from the server: #", index)
end)
--[[local VideoData = game.ReplicatedStorage.RemoteFunction:InvokeServer()
local decoded = VideoData.frames
print(VideoData.length)
print(#decoded)]]

local second = 1

local width, height = 160,110

local gui = (toggle == true) and script.Parent.holder or workspace.Part.SurfaceGui
--local gui = script.Parent.holder
local scale = 1

local PixelRef = workspace.Pixel


local function compressColor(color: Color3)
	local floor = math.floor

	return string.char(floor(color.r * 255), floor(color.g * 255), floor(color.b * 255))
end


local setOf20 = 1

local frameSecond = 1
local FrameInSecond = 1

local errored = false
local function GeneratePixels()
	print("generating")
	for y = 1, height, 1 do
		for x = 1, width, 1 do
			--local decimal = decoded[second][1][y][x]
			local pixelee = PixelRef:Clone()
			pixelee.Parent = workspace.Folder
			pixelee.Color = Color3.fromRGB(0, 0, 0)
			pixelee.Position = Vector3.new(45.971-(0.238*x), 27.248-(0.238*y), pixelee.Position.Z)

			local previousSecond = frameSecond
			local previousFrame = FrameInSecond
			local count = 0
			game:GetService("RunService").RenderStepped:Connect(function()
				if(count == 2) then
					count = 0
					if(previousSecond ~= frameSecond or previousFrame ~= FrameInSecond) then
						--print(numberToColour(decoded[y][x][frameSecond][FrameInSecond]))
						if(frameSecond <=VideoData.length) then
							if(decoded[setOf20]) then
								if(decoded[setOf20][y][x][frameSecond][FrameInSecond] ~= nil) then
									pixelee.Color = numberToColour(decoded[setOf20][y][x][frameSecond][FrameInSecond])
								end
							else
								--print(setOf20)
							end
							previousSecond = frameSecond
							previousFrame = FrameInSecond
						end
					end

				end
				count += 1;
			end)
		end
	end
	--print(os.clock()-start)
end


GeneratePixels()

local function checkVoid()
	if(decoded[setOf20] and decoded[setOf20][1][1][frameSecond] == nil) then
		frameSecond += 1
		checkVoid()
	end
end

script.Parent.TextButton.MouseButton1Down:Connect(function()
	frameSecond = 1
	FrameInSecond = 1
	setOf20 = 1
	local startTime = os.clock()
	while(task.wait(0.0243544516)) do --0.0333333  - 30 frames: 0.01223
		if((frameSecond*setOf20) == VideoData.full) then
			print(frameSecond, FrameInSecond)
			break;
		end
		if(FrameInSecond == 30 and frameSecond == 20) then
			setOf20 += 1;
			decoded[setOf20-1] = nil
			FrameInSecond = 1;
			frameSecond = 1;	
			checkVoid()
			print(setOf20, FrameInSecond, frameSecond)
		elseif(FrameInSecond >= 30) then
			FrameInSecond = 1
			frameSecond += 1
		else 
			FrameInSecond += 1;
		end
	end
	local endTime = os.clock()
	local duration = endTime - startTime
	print("Video took " .. duration .. " seconds to run.")
end)

function numberToColour(number)
	local r = bit32.rshift(bit32.band(number, 0xff0000), 16)
	local g = bit32.rshift(bit32.band(number, 0x00ff00), 8)
	local b = bit32.band(number, 0x0000ff)

	return Color3.fromRGB(r,g,b)
end

--[[local function addPixel(color, cw, ch, zIndex)
	
	local pixelee = PixelRef:Clone()
	pixelee.Parent = workspace.Folder
	pixelee.Color = color
	pixelee.Position = Vector3.new(pixelee.Position.X, 12.339-(0.138*ch), 35.971-(0.138*cw))
end

function numberToColour(number)
	local r = bit32.rshift(bit32.band(number, 0xff0000), 16)
	local g = bit32.rshift(bit32.band(number, 0x00ff00), 8)
	local b = bit32.band(number, 0x0000ff)

	return Color3.fromRGB(r,g,b)
end



for y = 1, height, 1 do
	for x = 1, width, 1 do
		local decimal = decoded[second][1][y][x]
		--print(decimal)
		--local r,g,b = getRGBFromDecimal(decimal)
		--print(x,y)
		--print(Color3.fromHex(decimal))
		--local RGB = Color3.fromHex(decimal)
		addPixel(numberToColour(decimal), x,y,zIndex)
		zIndex +=1
	end
end]]