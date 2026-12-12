local Json = require("json")
local Sender = require("sender")

return {
    version = "0.1.0",
    Json = Json,
    NewSender = Sender.New,
}
