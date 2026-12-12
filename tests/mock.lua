local Mock = { subscribers = {}, requests = {} }

local Request = {}
Request.__index = Request

local function start(request, method, body, callback)
    if request.active then
        error("request is already active", 3)
    end
    request.method = method
    request.body = body
    request.callback = callback
    request.active = true
end

function Request:AddHeader(key, value)
    self.headers[key] = value
end

function Request:Get(callback)
    start(self, "GET", nil, callback)
end

function Request:Post(data, callback)
    start(self, "POST", data, callback)
end

function Request:Cancel()
    self.active = false
    self.cancelled = true
end

local function complete(request, fields)
    request.active = false
    for key, value in pairs(fields) do
        request[key] = value
    end
    if request.callback then
        request.callback(request)
    end
end

function Mock.answer(request, reply)
    complete(request, {
        successful = true,
        failed = false,
        timedOut = false,
        responseCode = reply.status,
        data = reply.data or "",
        header = reply.header or "",
    })
end

function Mock.fail(request, reason)
    complete(request, {
        successful = false,
        failed = not reason.timedOut,
        timedOut = reason.timedOut or false,
        responseCode = 0,
        data = "",
        header = "",
    })
end

local function eventNamed(name)
    return {
        Subscribe = function(key, handler)
            Mock.subscribers[name] = Mock.subscribers[name] or {}
            Mock.subscribers[name][key] = handler
        end,
        Unsubscribe = function(key)
            if Mock.subscribers[name] then
                Mock.subscribers[name][key] = nil
            end
        end,
    }
end

function Mock.fire(name, event)
    local subscribed = Mock.subscribers[name] or {}
    local keys = {}
    for key in pairs(subscribed) do
        keys[#keys + 1] = key
    end
    for _, key in ipairs(keys) do
        local handler = subscribed[key]
        if handler then
            handler(event)
        end
    end
end

function Mock.subscribed(name)
    return next(Mock.subscribers[name] or {}) ~= nil
end

function Mock.install()
    Mock.subscribers = {}
    Mock.requests = {}
    local events = {}
    Event = setmetatable({}, {
        __index = function(_, name)
            events[name] = events[name] or eventNamed(name)
            return events[name]
        end,
    })
    local url = setmetatable({}, {
        __tostring = function()
            error("the library turned the url into text")
        end,
        __concat = function()
            error("the library turned the url into text")
        end,
    })
    Plugin = { urls = { test = url } }
    HTTPRequest = {
        new = function(base, path)
            local request = setmetatable({
                base = base,
                path = path,
                headers = {},
                active = false,
                successful = false,
                failed = false,
                timedOut = false,
                responseCode = 0,
                data = "",
                header = "",
            }, Request)
            Mock.requests[#Mock.requests + 1] = request
            return request
        end,
    }
    return Mock
end

return Mock
