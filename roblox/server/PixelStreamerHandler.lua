--!strict
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- localhost only works in studio, a real roblox server needs a public url here
local SERVER_URL = "http://localhost:8080"
local MAX_CACHED_BYTES = 200 * 1024 * 1024
local RETRIES = 3

-- per player. watching is 5 a second (4 tiles and the sound), the burst is for seeking and loading the menu
local REQUESTS_PER_SECOND = 20
local REQUEST_BURST = 80

-- its just a menu and a movie, nobody needs a body
Players.CharacterAutoLoads = false

local remote = Instance.new("RemoteFunction")
remote.Name = "Roflix"

local cache: { [string]: buffer } = {}
local cacheOrder: { string } = {}
local cachedBytes = 0
local loading: { [string]: { thread } } = {}
local allowance: { [Player]: { tokens: number, last: number } } = {}

local function get(path: string): (string?, string?)
	for attempt = 1, RETRIES do
		local ok, response = pcall(HttpService.RequestAsync, HttpService, { Url = SERVER_URL .. path, Method = "GET" })
		if ok and response.Success then
			return response.Body, nil
		elseif ok and response.StatusCode == 404 then
			return nil, "end"
		elseif ok and response.StatusCode == 503 then
			return nil, "converting" -- node already waited a few seconds for it
		end
		if attempt == RETRIES then
			warn(`[Roflix] {path} failed:`, if ok then response.StatusCode else response)
		else
			task.wait(2 ^ (attempt - 1))
		end
	end
	return nil, "failed"
end

local function getJson(path: string): (any, string?)
	local body, problem = get(path)
	return if body then HttpService:JSONDecode(body) else nil, problem
end

local function getBuffer(path: string): (buffer?, string?)
	if cache[path] then
		return cache[path], nil
	end

	-- if 10 people want the same second of video only ask node for it once, the rest wait here
	local waiting = loading[path]
	if waiting then
		table.insert(waiting, coroutine.running())
		return coroutine.yield()
	end

	local queue: { thread } = {}
	loading[path] = queue
	local body, problem = get(path)
	loading[path] = nil

	local data = if body then buffer.fromstring(body) else nil
	if data then
		cache[path] = data
		table.insert(cacheOrder, path)
		cachedBytes += buffer.len(data)
		while cachedBytes > MAX_CACHED_BYTES do
			local oldest = table.remove(cacheOrder, 1) :: string
			cachedBytes -= buffer.len(cache[oldest])
			cache[oldest] = nil
		end
	end
	for _, thread in queue do
		task.spawn(thread, data, problem)
	end
	return data, problem
end

-- node sends the whole second at once and the players get it one part at a time. asking node for every
-- part by itself went over the 500 requests a minute roblox allows, as soon as u skipped around a bit
-- it starts with how big each part is (u32), every tile and then the sound last
local function getPart(id: string, index: number, part: number?): (buffer?, string?)
	local data, problem = getBuffer(string.format("/movie/%s/second/%d", id, index))
	if not data then
		return nil, problem
	end
	local count = buffer.readu32(data, 0)
	local wanted = part or count - 1
	if wanted >= count then
		return nil, "end"
	end
	local from = 4 + count * 4
	for other = 0, wanted - 1 do
		from += buffer.readu32(data, 4 + other * 4)
	end
	local size = buffer.readu32(data, 4 + wanted * 4)
	if size == 0 then
		return nil, "end" -- movie has no sound here
	end
	local out = buffer.create(size)
	buffer.copy(out, 0, data, from, size)
	return out, nil
end

local function allowed(player: Player): boolean
	local now = os.clock()
	local state = allowance[player]
	if not state then
		state = { tokens = REQUEST_BURST, last = now }
		allowance[player] = state
	end
	state.tokens = math.min(REQUEST_BURST, state.tokens + (now - state.last) * REQUESTS_PER_SECOND)
	state.last = now
	if state.tokens < 1 then
		return false
	end
	state.tokens -= 1
	return true
end

-- the % 1 check also kills nan and inf
local function isIndex(value: unknown, limit: number): boolean
	return typeof(value) == "number" and value % 1 == 0 and value >= 0 and value < limit
end

-- gives back (result, problem). problem is "end" if it doesnt exist, "converting", "failed" or "slow down"
remote.OnServerInvoke = function(player: Player, action: unknown, id: unknown, extra: unknown, tile: unknown): (any, string?)
	if not allowed(player) then
		return nil, "slow down"
	end
	if action == "library" then
		return getJson("/library")
	end

	-- this goes straight into a url so never trust it, ids are always 12 hex characters
	if typeof(id) ~= "string" or #id ~= 12 or string.find(id, "%X") then
		return nil, "end"
	end
	if action == "info" then
		return getJson(`/movie/{id}/info`)
	elseif action == "art" and (extra == "card" or extra == "hero") then
		return getBuffer(`/movie/{id}/art/{extra}`)
	elseif action == "chunk" and isIndex(extra, 1e6) and isIndex(tile, 10) then
		return getPart(id, extra :: number, tile :: number)
	elseif action == "sound" and isIndex(extra, 1e6) then
		return getPart(id, extra :: number)
	end
	return nil, "end"
end

Players.PlayerRemoving:Connect(function(player)
	allowance[player] = nil
end)

-- parent it last so nobody can call it before its hooked up
remote.Parent = ReplicatedStorage
