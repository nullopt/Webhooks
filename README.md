# Webhooks

[![CI](https://github.com/nullopt/Webhooks/actions/workflows/ci.yml/badge.svg)](https://github.com/nullopt/Webhooks/actions/workflows/ci.yml)

Webhooks sends GET and POST requests for your plugin. It sends one request at a time for each
sender and keeps a short queue behind it. When the server answers 429 (too many requests), it
waits and sends the request again. When a request gets no answer, it gives up on it.

It cannot receive anything. It only sends.

## Add the dependency

In your plugin's `plugin.json`, ask for the library. The value is the folder name of the library
in your development folder. Use the Plugin Hub ID once the library has one. The plugin is the
`src/` folder of this repository. In the client, the development plugin folder named `webhooks` is
that folder itself, or a link to it.

```json
"requiredDependencies": { "webhooks": "webhooks" }
```

The client gives the library to your plugin as a global named by the key, here `webhooks`.
There is nothing to `require`.

## Allow your host

Your own manifest lists the host you send to under `urls`, and asks for `httpAccess`. The
library asks for `httpAccess` too. The player allows it once.

```json
"urls": { "hook": "https://discord.com/api/webhooks/" },
"requiredPermissions": ["httpAccess"]
```

## Send a request

Make one sender for each host. `url` is a value from your `urls`. `name` shows in log lines.

```lua
local sender = webhooks.NewSender({
    url = Plugin.urls.hook,
    name = "my-plugin",
})
```

`headers` is optional. Its headers are added to every request:

```lua
local sender = webhooks.NewSender({
    url = Plugin.urls.hook,
    name = "my-plugin",
    headers = { Authorization = "Bearer abc" },
})
```

Post a table. It is sent as JSON, with the header `Content-Type: application/json`. If the
sender's `headers` set their own `Content-Type`, a table post sends both headers, so give such an
endpoint a sender of its own:

```lua
sender:Post("1234/abcd", { content = "Hello" })
```

Post a string. It is sent as it is, with no `Content-Type` unless you pass it in `headers`:

```lua
local sender = webhooks.NewSender({
    url = Plugin.urls.hook,
    name = "my-plugin",
    headers = { ["Content-Type"] = "text/plain" },
})
sender:Post("log", "player died")
```

Get:

```lua
sender:Get("status")
```

Each call takes an optional last argument, a function that receives the result:

```lua
sender:Post("1234/abcd", { content = "Hello" }, function(result)
    if not result.ok then
        print("send failed: " .. result.error)
    end
end)
```

The library starts every request on one of the game's Logic events: never at the moment you call
`Post` or `Get`, and never inside a request's callback, its own or yours. A message posted to a
sender with nothing to send goes out on the next Logic event, within about 20 ms. The library
calls the function on the next Logic event after the answer.

At most 8 messages wait to be sent. When a ninth comes, the oldest waiting message is dropped
and its function gets the error `"dropped"`, at once, inside the `Post` or `Get` that caused
the drop. A message waits until the next Logic event even when nothing is being sent, so nine
calls with no Logic event between them drop the first. A function told `"dropped"` should not
post the same message again from inside itself: the queue is full, so that post goes in and
the queue ends up past its limit.

Only `Post`, `Get` and `Reset` are for you to call. Anything else on a sender is the library's
own.

## The result

| Field | Meaning |
|---|---|
| `ok` | `true` when the status is 200 to 299. |
| `status` | The HTTP status. `0` when there was no answer. |
| `body` | The text of the answer. `""` when there was none. |
| `error` | Missing when `ok` is `true`. Otherwise one of the names below. |

The error names:

- `"network"`: no answer within 1500 Logic events (30 seconds), or the client would not make the
  request, for example because the URL is not from your `urls` or a header value is not a string.
  The reason is not printed, because it can contain the path.
- `"rejected"`: the server answered with a status that is not 200 to 299 and not 429.
- `"rate_limited"`: the server answered 429 three times. The message is sent again twice before
  this is reported.
- `"dropped"`: the queue was full and this message was the oldest waiting.

After a 429 the library waits for the `Retry-After` header (seconds), or `retry_after` in the
JSON body, or one second. The wait is never less than 1 second or more than 60.

## Stop on shutdown

Call `Reset` in your `PluginShutdown`. It forgets the queue and cancels the request in flight.
No result function is called.

```lua
function PluginShutdown()
    sender:Reset()
end
```

## JSON

`webhooks.Json` is [rxi/json.lua](https://github.com/rxi/json.lua), MIT licence, unchanged. Its
licence is at the top of `src/json.lua`.

```lua
local text = webhooks.Json.encode({ name = "Ada", levels = { 1, 2, 3 } })
local value = webhooks.Json.decode('{"name":"Ada","levels":[1,2,3]}')
```

`encode` raises an error when the value has no JSON form. `decode` raises an error when the text is
not valid JSON, so call it under `pcall` for text a server sent you:

```lua
sender:Get("some/path", function(result)
    local ok, value = pcall(webhooks.Json.decode, result.body)
    if not ok then
        value = nil
    end
end)
```

An empty table encodes as `[]`, so a table body can never be an empty object: to post `{}`, post the
string `"{}"`. The order of the keys in an encoded object is not fixed. A table cannot hold a null,
and a decoded `null` is `nil`, so `[1,null,3]` comes back with a hole at 2.

Numbers keep 14 significant digits. Send a long ID as a string.

`webhooks.version` is the library's version, a string such as `"0.1.0"`.

## What it never does

It never prints or saves a path, URL, header or body. It holds the URL and headers you give
`NewSender` for as long as the sender exists, and a message only until it is answered or given
up. It logs two things, each with the sender's name: a failed send, with the error name and the
status, and a result function that raised an error, with no detail.

## Running the tests

From the root of the repository:

```
lua tests/run.lua
```

The tests run on Lua 5.1 and 5.4.
