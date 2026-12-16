local Json = require("json")
local RequestHandler = require("requesthandler")

function PluginShutdown()
    RequestHandler.StopAll()
end

return {
    version = "0.1.1",
    Json = Json,
    New = RequestHandler.New,
}
