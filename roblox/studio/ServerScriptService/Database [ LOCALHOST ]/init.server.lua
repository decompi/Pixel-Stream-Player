--local rbxtomongo = require(script["rbx-mongo"])

--rbxtomongo:New("REDACTED", "https://data.mongodb-api.com/app/data-wmztb/endpoint/data/v1")

--local image = rbxtomongo:FindOne({name = "./VideoC.mp4"},"Cluster0","RVP","videos")
local HttpService = game:GetService("HttpService")

local currentCursor = 1
local length = 40
local interval = 20

local function getJsonFromCursor(cursor)
	print(currentCursor)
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
	task.wait(0.1)
	local index = currentCursor
	local data = getJsonFromCursor(index)
	decoded[index] = data
	--table.insert(decoded, getJsonFromCursor(currentCursor))
end
print("BitMap Data Completed")

--local decoded = getJsonFromCursor(1)

--print(#decoded)
--print(#decoded[3])

--task.wait(500)
for i = 1, length/interval do
	print("SENDING FRAME #"..i)
	task.wait(5)
	game.ReplicatedStorage.RemoteEvent:FireAllClients(decoded[i], i)
	print("SENT")
	task.wait(15)
end