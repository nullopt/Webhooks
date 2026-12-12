local Json = require("json")
local Sender = require("sender")

function PluginShutdown()
    Sender.StopAll()
end

return {
    version = "0.1.0",
    Json = Json,
    NewSender = Sender.New,
}
