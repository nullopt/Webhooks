local Json = require("json")

local RequestHandler = {}
RequestHandler.__index = RequestHandler
RequestHandler.MAX_WAITING = 8
RequestHandler.GIVE_UP = 1500
RequestHandler.MAX_RETRIES = 2

local KEY = "RequestHandler"
local EVENTS_PER_SECOND = 50
local working = {}

local function networkResult()
    return { ok = false, status = 0, error = "network", body = "" }
end

local function resultOf(request)
    local code = tonumber(request.responseCode)
    if request.timedOut or not code or code < 100 then
        return networkResult()
    end
    local body = type(request.data) == "string" and request.data or ""
    local result = { ok = code >= 200 and code <= 299, status = code, body = body }
    -- not sure if it's worth adding more error types for debugging purposes, just left it at this for now
    if code == 429 then
        result.error = "rate_limited"
    elseif not result.ok then
        result.error = "rejected"
    end
    return result
end

local function retrySeconds(request)
    local header = (request.header or ""):lower()
    local seconds = tonumber(header:match("retry%-after:%s*([%d%.]+)"))
    if not seconds then
        local decoded, body = pcall(Json.decode, request.data)
        if decoded and type(body) == "table" then
            seconds = tonumber(body.retry_after)
        end
    end
    return math.max(1, math.min(60, seconds or 1))
end

local function workingRequestHandlers()
    local requestHandlers = {}
    for requestHandler in pairs(working) do
        requestHandlers[#requestHandlers + 1] = requestHandler
    end
    return requestHandlers
end

local function onLogic()
    for _, requestHandler in ipairs(workingRequestHandlers()) do
        if working[requestHandler] then
            pcall(requestHandler.tick, requestHandler)
        end
    end
end

function RequestHandler.New(options)
    options = options or {}
    local name = options.name
    if options.url == nil or type(name) ~= "string" or name == "" then
        error("RequestHandler.New needs a url and a name", 2)
    end
    return setmetatable({
        url = options.url,
        name = name,
        headers = options.headers or {},
        queue = {},
    }, RequestHandler)
end

function RequestHandler:log(message)
    print("[RequestHandler] " .. self.name .. ": " .. message)
end

function RequestHandler:logFailure(why)
    self:log("send failed: " .. why)
end

function RequestHandler:callDone(entry, result)
    if entry.onDone and not pcall(entry.onDone, result) then
        self:log("the result function raised an error")
    end
end

function RequestHandler:updateWorking()
    local busy = self.current or #self.queue > 0
    if busy and not working[self] then
        local first = next(working) == nil
        working[self] = true
        if first then
            Event.Logic.Subscribe(KEY, onLogic)
        end
    elseif not busy and working[self] then
        working[self] = nil
        if next(working) == nil then
            Event.Logic.Unsubscribe(KEY)
        end
    end
end

function RequestHandler:conclude(entry, result)
    self.current = nil
    if not result.ok then
        self:logFailure(tostring(result.error) .. " (status " .. tostring(result.status) .. ")")
    end
    self:callDone(entry, result)
end

function RequestHandler:finish(entry, result)
    self:conclude(entry, result)
    self:sendNext()
end

-- current is cleared before Cancel, because Cancel may answer at once and that answer must count for nothing.
function RequestHandler:dropCurrent()
    local entry = self.current
    self.current = nil
    if entry and entry.request then
        pcall(entry.request.Cancel, entry.request)
    end
end

function RequestHandler:abandon(entry)
    self:dropCurrent()
    self:finish(entry, networkResult())
end

local function waitOut(entry)
    entry.retries = entry.retries + 1
    entry.request = nil
    entry.waiting = true
    entry.eventsLeft = math.ceil(entry.retryAfter * EVENTS_PER_SECOND)
end

local function record(entry, request)
    entry.result = resultOf(request)
    if entry.result.error == "rate_limited" then
        entry.retryAfter = retrySeconds(request)
    end
end

-- the game's callback only records the answer: a request started or a caller's function run
-- inside it is reported to crash the client on some computers. the next Logic event acts on it.
function RequestHandler:answered(entry, request)
    if self.current ~= entry or entry.request ~= request then
        return
    end
    record(entry, request)
end

function RequestHandler:handleAnswer(entry)
    local result = entry.result
    entry.result = nil
    if result.error == "rate_limited" and entry.retries < RequestHandler.MAX_RETRIES then
        waitOut(entry)
    else
        self:finish(entry, result)
    end
end

function RequestHandler:start(entry)
    local started = HTTPRequest.new(self.url, entry.path)
    if not started then
        self:logFailure("failed to create request")
        -- raising makes send give the message up at once: no answer can come.
        error("failed to create request")
    end
    entry.request = started
    for key, value in pairs(self.headers) do
        started:AddHeader(key, value)
    end
    if entry.isJson then
        started:AddHeader("Content-Type", "application/json")
    end
    local function answered(request)
        self:answered(entry, request)
    end
    if entry.method == "POST" then
        started:Post(entry.body, answered)
    else
        started:Get(answered)
    end
end

function RequestHandler:send(entry)
    entry.waiting = false
    entry.eventsLeft = RequestHandler.GIVE_UP
    self.current = entry
    -- the error is not printed: one raised by HTTPRequest.new could contain the path.
    if not pcall(self.start, self, entry) and self.current == entry and not entry.result then
        -- the next message waits for the next Logic event: a result function that posts again
        -- after this failure would otherwise be tried again and again inside one Logic event.
        self:dropCurrent()
        self:conclude(entry, networkResult())
        self:updateWorking()
    end
end

function RequestHandler:tick()
    local entry = self.current
    if not entry then
        self:sendNext()
        return
    end
    if entry.result then
        self:handleAnswer(entry)
        return
    end
    entry.eventsLeft = entry.eventsLeft - 1
    if entry.eventsLeft > 0 then
        return
    end
    if entry.waiting then
        self:send(entry)
    else
        self:abandon(entry)
    end
end

function RequestHandler:sendNext()
    if self.current then
        return
    end
    local entry = table.remove(self.queue, 1)
    if entry then
        self:send(entry)
    end
    self:updateWorking()
end

function RequestHandler:add(entry)
    entry.retries = 0
    if #self.queue >= RequestHandler.MAX_WAITING then
        local oldest = table.remove(self.queue, 1)
        self:logFailure("dropped (queue full)")
        self:callDone(oldest, { ok = false, status = 0, error = "dropped", body = "" })
    end
    self.queue[#self.queue + 1] = entry
    -- only queues: the caller may be inside a request's callback.
    -- tick starts it on the next Logic event.
    self:updateWorking()
end

function RequestHandler:Post(path, body, onDone)
    local entry = { method = "POST", path = path, body = body, onDone = onDone }
    if type(body) == "table" then
        entry.body = Json.encode(body)
        entry.isJson = true
    end
    self:add(entry)
end

function RequestHandler:Get(path, onDone)
    self:add({ method = "GET", path = path, onDone = onDone })
end

function RequestHandler:Reset()
    self.queue = {}
    self:dropCurrent()
    self:updateWorking()
end

function RequestHandler.StopAll()
    for _, requestHandler in ipairs(workingRequestHandlers()) do
        requestHandler:Reset()
    end
end

return RequestHandler
