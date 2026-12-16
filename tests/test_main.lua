local T = {}

local function readManifest()
    local file = assert(io.open("src/plugin.json", "rb"))
    local text = file:read("*a")
    file:close()
    return require("json").decode(text)
end

function T.main_returns_the_library()
    local RequestHandler = dofile("src/main.lua")
    assert(RequestHandler.Json == require("json"))
    assert(RequestHandler.version == readManifest().version)
end

function T.the_manifest_asks_for_http_access_and_lists_no_urls()
    local manifest = readManifest()
    assert(manifest.requiredPermissions[1] == "httpAccess")
    assert(manifest.urls == nil)
end

function T.main_offers_new()
    require("mock").install()
    local RequestHandler = dofile("src/main.lua")
    assert(RequestHandler.New == require("requesthandler").New)
end

function T.shutdown_stops_every_request_handler()
    local Mock = require("mock")
    Mock.install()
    package.loaded.requesthandler = nil
    local RequestHandler = dofile("src/main.lua")
    local requestHandler = RequestHandler.New({ url = Plugin.urls.test, name = "test" })
    requestHandler:Post("a/b", "x")
    Mock.fire("Logic", {})
    PluginShutdown()
    assert(Mock.requests[1].cancelled and not Mock.subscribed("Logic"))
end

return T
