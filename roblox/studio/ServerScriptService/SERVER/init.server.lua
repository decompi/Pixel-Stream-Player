--local rbxtomongo = require(script["rbx-mongo"])

--rbxtomongo:New("REDACTED", "https://data.mongodb-api.com/app/data-wmztb/endpoint/data/v1")

--local image = rbxtomongo:FindOne({name = "./VideoC.mp4"},"Cluster0","RVP","videos")
local HttpService = game:GetService("HttpService")

local currentCursor = 1
local length = 60
local interval = 20

local function getJsonFromCursor(cursor)
	local data = HttpService:GetAsync("http://localhost:8080/", false, {
		["nextMapCursor"] = tostring(currentCursor)
	})
	local returnedData = HttpService:JSONDecode(data)
	currentCursor = returnedData.nextCursor
	return returnedData.frame
end

local decoded = {}

print("Getting BitMap Data")
for i = 1, length/interval do
	task.wait(0.5)
	local index = currentCursor
	local data = getJsonFromCursor(index)
	decoded[index] = data
	--table.insert(decoded, getJsonFromCursor(currentCursor))
end
print("BitMap Data Completed")

--local decoded = getJsonFromCursor(1)

--print(#decoded)

--[[for i = 1, length/interval do
	print("SENDING FRAME #"..i)
	task.wait(5)
	game.ReplicatedStorage.RemoteEvent:FireAllClients(decoded[i], i)
	print("SENT")
	task.wait(30)
end]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local VideoData = {
	length = 20,
	full = 60
}

local second = 1

local width, height = 160,100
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
			pixelee.Position = Vector3.new(pixelee.Position.X, 13.339-(0.138*y), 37.971-(0.138*x))

			local previousSecond = frameSecond
			local previousFrame = FrameInSecond
			local count = 0
			game:GetService("RunService").Stepped:Connect(function()
				if(count == 2) then
					count = 0
					if(previousSecond ~= frameSecond or previousFrame ~= FrameInSecond) then
						--print(numberToColour(decoded[y][x][frameSecond][FrameInSecond]))
						if(frameSecond <=VideoData.length) then
							--[[if(frameSecond == 20) then
								print(setOf20)
								print(decoded[setOf20])
								print(x,y)
								print(frameSecond, FrameInSecond)
							end]]
							if(decoded[setOf20]) then
								if(decoded[setOf20][y][x][frameSecond][FrameInSecond] ~= nil) then
									pixelee.Color = numberToColour(decoded[setOf20][y][x][frameSecond][FrameInSecond])
								end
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

local running = false
local printed = false

local function checkVoid()
	if(decoded[setOf20] and decoded[setOf20][1][1][frameSecond] == nil) then
		frameSecond += 1
		checkVoid()
	end
end

workspace.TOUCHH.Touched:Connect(function()
	if(running == false) then
		running = true
		frameSecond = 1
		FrameInSecond = 1
		while(task.wait()) do --0.0333333
			if((frameSecond*setOf20) == VideoData.full) then
				print(frameSecond, FrameInSecond)
				break;
			end
			if(printed == false) then
				printed = true
				print(FrameInSecond, frameSecond)
			end
			if(FrameInSecond == 30 and frameSecond == 20) then
				setOf20 += 1;
				--decoded[setOf20-1] = nil
				FrameInSecond = 1;
				frameSecond = 1;	
				checkVoid()
				print(setOf20, FrameInSecond, frameSecond)
			end
			if(FrameInSecond >= 30) then
				FrameInSecond =1
				frameSecond += 1
			else 
				FrameInSecond += 1;
			end
		end
	end
end)

function numberToColour(number)
	local r = bit32.rshift(bit32.band(number, 0xff0000), 16)
	local g = bit32.rshift(bit32.band(number, 0x00ff00), 8)
	local b = bit32.band(number, 0x0000ff)

	return Color3.fromRGB(r,g,b)
end