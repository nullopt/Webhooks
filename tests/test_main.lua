local T = {}

local function readManifest()
    local file = assert(io.open("src/plugin.json", "rb"))
    local text = file:read("*a")
    file:close()
    return require("json").decode(text)
end

function T.main_returns_the_library()
    local Webhooks = dofile("src/main.lua")
    assert(Webhooks.Json == require("json"))
    assert(Webhooks.version == readManifest().version)
end

function T.the_manifest_asks_for_http_access_and_lists_no_urls()
    local manifest = readManifest()
    assert(manifest.requiredPermissions[1] == "httpAccess")
    assert(manifest.urls == nil)
end

function T.main_offers_new_sender()
    require("mock").install()
    local Webhooks = dofile("src/main.lua")
    assert(Webhooks.NewSender == require("sender").New)
end

function T.shutdown_stops_every_sender()
    local Mock = require("mock")
    Mock.install()
    package.loaded.sender = nil
    local Webhooks = dofile("src/main.lua")
    local sender = Webhooks.NewSender({ url = Plugin.urls.test, name = "test" })
    sender:Post("a/b", "x")
    Mock.fire("Logic", {})
    PluginShutdown()
    assert(Mock.requests[1].cancelled and not Mock.subscribed("Logic"))
end

return T
