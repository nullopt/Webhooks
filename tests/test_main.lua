local T = {}

local function readManifest()
    local file = assert(io.open("src/plugin.json", "rb"))
    local text = file:read("*a")
    file:close()
    return require("json").Decode(text)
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

return T
