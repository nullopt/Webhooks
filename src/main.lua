local Json = require("json")
local Sender = require("sender")

function PluginShutdown()
    Sender.StopAll()
end

return {
    version = "0.1.1",
    Json = Json,
    NewSender = Sender.New,
}
