local Json = require("json")

local Sender = {}
Sender.__index = Sender
Sender.MAX_WAITING = 8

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
    if code == 429 then
        result.error = "rate_limited"
    elseif not result.ok then
        result.error = "rejected"
    end
    return result
end

function Sender.New(options)
    local name = options.name
    if options.url == nil or type(name) ~= "string" or name == "" then
        error("webhooks.NewSender needs a url and a name", 2)
    end
    return setmetatable({
        url = options.url,
        name = name,
        headers = options.headers or {},
        queue = {},
        finishing = false,
    }, Sender)
end

local function callDone(entry, result)
    if entry.onDone then
        pcall(entry.onDone, result)
    end
end

function Sender:logFailure(why)
    print("[webhooks] " .. self.name .. ": send failed: " .. why)
end

function Sender:finish(entry, result)
    self.current = nil
    if not result.ok then
        self:logFailure(tostring(result.error) .. " (status " .. tostring(result.status) .. ")")
    end
    -- A callback may send again; that message must queue behind the ones already waiting.
    self.finishing = true
    callDone(entry, result)
    self.finishing = false
    self:next()
end

function Sender:start(entry)
    local started = HTTPRequest.new(self.url, entry.path)
    entry.request = started
    for key, value in pairs(self.headers) do
        started:AddHeader(key, value)
    end
    if entry.isJson then
        started:AddHeader("Content-Type", "application/json")
    end
    local function answered(request)
        if self.current == entry then
            self:finish(entry, resultOf(request))
        end
    end
    if entry.method == "POST" then
        started:Post(entry.body, answered)
    else
        started:Get(answered)
    end
end

function Sender:send(entry)
    self.current = entry
    -- The error is not printed: one raised by HTTPRequest.new could contain the path.
    if not pcall(self.start, self, entry) then
        self.current = nil
        if entry.request then
            pcall(entry.request.Cancel, entry.request)
        end
        self.current = entry
        self:finish(entry, networkResult())
    end
end

function Sender:next()
    if self.current or self.finishing then
        return
    end
    local entry = table.remove(self.queue, 1)
    if entry then
        self:send(entry)
    end
end

function Sender:add(entry)
    local busy = self.current or self.finishing
    if busy and #self.queue >= Sender.MAX_WAITING then
        local oldest = table.remove(self.queue, 1)
        self:logFailure("dropped (queue full)")
        callDone(oldest, { ok = false, status = 0, error = "dropped", body = "" })
    end
    self.queue[#self.queue + 1] = entry
    self:next()
end

function Sender:Post(path, body, onDone)
    local entry = { method = "POST", path = path, body = body, onDone = onDone }
    if type(body) == "table" then
        entry.body = Json.Encode(body)
        entry.isJson = true
    end
    self:add(entry)
end

function Sender:Get(path, onDone)
    self:add({ method = "GET", path = path, onDone = onDone })
end

return Sender
