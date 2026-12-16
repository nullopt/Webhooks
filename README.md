# RequestHandler

[![CI](https://github.com/nullopt/RequestHandler/actions/workflows/ci.yml/badge.svg)](https://github.com/nullopt/RequestHandler/actions/workflows/ci.yml)

A library that sends GET and POST requests for your plugin.

- It sends one request at a time for each request handler, and queues the rest.
- When the server answers 429 (too many requests), it waits and sends the request again.
- When a request gets no answer, it gives up on it.
- Your plugin always makes the first move. You get the answer to every request you send, but the
  library cannot listen for incoming requests. Another service cannot call your plugin.

## Quick example

In your `plugin.json`:

```json
"requiredDependencies": { "RequestHandler": "RequestHandler" },
"requiredPermissions": ["httpAccess"],
"urls": { "hook": "https://discord.com/api/webhooks/" }
```

In your plugin:

```lua
local requestHandler = RequestHandler.New({
    url = Plugin.urls.hook,
    name = "my-plugin",
})

requestHandler:Post("1234/abcd", { content = "Hello" }, function(result)
    if not result.ok then
        print("send failed: " .. result.error)
    end
end)

function PluginShutdown()
    requestHandler:Reset()
end
```

## Install

1. **Get the library.** The plugin is the `src/` folder of this repository. In the client, the
   development plugin folder named `RequestHandler` is that folder itself, or a link to it.

2. **Ask for it in your `plugin.json`.**

   ```json
   "requiredDependencies": { "RequestHandler": "RequestHandler" }
   ```

   The key is the name of the global your plugin gets, here `RequestHandler`. The value is the
   folder name of the library in your development folder. Use the Plugin Hub ID once the library has one.

3. **Allow your host.** List the host you send to under `urls`, and ask for `httpAccess`.

   ```json
   "urls": { "hook": "https://discord.com/api/webhooks/" },
   "requiredPermissions": ["httpAccess"]
   ```

   The library asks for `httpAccess` too. The player allows it once.

There is nothing to `require`. The client gives the library to your plugin as the global
`RequestHandler`.

## Use

### 1. Make a request handler

Make one request handler for each host.

```lua
local requestHandler = RequestHandler.New({
    url = Plugin.urls.hook,
    name = "my-plugin",
})
```

| Option | Needed | Meaning |
|---|---|---|
| `url` | Yes | A value from your `urls`. |
| `name` | Yes | A name for this request handler. It shows in log lines. |
| `headers` | No | Headers added to every request. |

With headers:

```lua
local requestHandler = RequestHandler.New({
    url = Plugin.urls.hook,
    name = "my-plugin",
    headers = { Authorization = "Bearer abc" },
})
```

### 2. Send

The first argument is the path: the part of the address that comes after the request
handler's `url`.

Post a table. It is sent as JSON:

```lua
requestHandler:Post("1234/abcd", { content = "Hello" })
```

Post a string. It is sent as it is:

```lua
requestHandler:Post("log", "player died")
```

Get:

```lua
requestHandler:Get("status")
```

### 3. Read the result

Each call takes an optional last argument: a function that receives the result.

```lua
requestHandler:Post("1234/abcd", { content = "Hello" }, function(result)
    if not result.ok then
        print("send failed: " .. result.error)
    end
end)
```

### 4. Stop on shutdown

Call `Reset` in your `PluginShutdown`. It forgets the queue and cancels the request in flight.
No result function is called.

```lua
function PluginShutdown()
    requestHandler:Reset()
end
```

## Reference

### Functions

| Call | What it does |
|---|---|
| `RequestHandler.New(options)` | Makes a request handler. |
| `requestHandler:Post(path, body, onDone)` | Queues a POST. `body` is a table or a string. `onDone` is optional. |
| `requestHandler:Get(path, onDone)` | Queues a GET. `onDone` is optional. |
| `requestHandler:Reset()` | Forgets the queue and cancels the request in flight. |
| `RequestHandler.Json` | The JSON library. See [JSON](#json). |
| `RequestHandler.version` | The library's version, a string such as `"0.1.1"`. |

Only `Post`, `Get` and `Reset` are for you to call. Anything else on a request handler is the
library's own.

### The result

| Field | Meaning |
|---|---|
| `ok` | `true` when the status is 200 to 299. |
| `status` | The HTTP status. `0` when there was no answer. |
| `body` | The text of the answer. `""` when there was none. |
| `error` | Missing when `ok` is `true`. Otherwise one of the names below. |

### Errors

| `error` | Meaning |
|---|---|
| `"network"` | No answer within 30 seconds, or the client would not make the request. |
| `"rejected"` | The server answered with a status that is not 200 to 299 and not 429. |
| `"rate_limited"` | The server answered 429 three times. |
| `"dropped"` | The queue was full and this message was the oldest waiting. |

The client will not make a request when, for example, the URL is not from your `urls` or a header
value is not a string. The reason is not printed, because it can contain the path.

A request refused for either of these reasons is refused every time. Posting it again from its
result function only repeats the failure, once for each Logic event.

### Limits

| Limit | Value |
|---|---|
| Requests in flight | 1 for each request handler. |
| Messages waiting | 8 for each request handler. |
| Time to wait for an answer | 1500 Logic events (30 seconds). |
| Tries after a 429 | 3: the first, then the message is sent again twice. |
| Wait after a 429 | Never less than 1 second or more than 60. |

After a 429 the library waits for the `Retry-After` header (seconds), or `retry_after` in the
JSON body, or one second.

## Details

You can skip this part until you need it.

### When a request starts

- The library starts every request on one of the game's Logic events.
- It never starts one at the moment you call `Post` or `Get`.
- It never starts one inside a request's callback, its own or yours.
- It starts at most one request for each request handler on each Logic event. When the client will
  not make a request, the next message waits for the next Logic event.
- A message posted to a request handler with nothing to send goes out on the next Logic event,
  within about 20 ms.
- The library calls your result function on the next Logic event after the answer.

### When the queue is full

- At most 8 messages wait to be sent.
- When a ninth comes, the oldest waiting message is dropped. Its function gets the error
  `"dropped"`, at once, inside the `Post` or `Get` that caused the drop.
- A message waits until the next Logic event even when nothing is being sent. So nine calls with
  no Logic event between them drop the first.
- A function told `"dropped"` should not post the same message again from inside itself. The
  queue is full, so that post goes in and the queue ends up past its limit.

### Content-Type

- A table is sent with the header `Content-Type: application/json`.
- A string is sent with no `Content-Type`, unless you pass one in `headers`:

  ```lua
  local requestHandler = RequestHandler.New({
      url = Plugin.urls.hook,
      name = "my-plugin",
      headers = { ["Content-Type"] = "text/plain" },
  })
  requestHandler:Post("log", "player died")
  ```

- If the request handler's `headers` set their own `Content-Type`, a table post sends both
  headers. Give such an endpoint a request handler of its own.

### JSON

`RequestHandler.Json` is [rxi/json.lua](https://github.com/rxi/json.lua), MIT licence, unchanged.
Its licence is at the top of `src/json.lua`.

```lua
local text = RequestHandler.Json.encode({ name = "Ada", levels = { 1, 2, 3 } })
local value = RequestHandler.Json.decode('{"name":"Ada","levels":[1,2,3]}')
```

`encode` raises an error when the value has no JSON form. `decode` raises an error when the text
is not valid JSON, so call it under `pcall` for text a server sent you:

```lua
requestHandler:Get("some/path", function(result)
    local ok, value = pcall(RequestHandler.Json.decode, result.body)
    if not ok then
        value = nil
    end
end)
```

Things to know:

- An empty table encodes as `[]`, so a table body can never be an empty object. To post `{}`,
  post the string `"{}"`.
- The order of the keys in an encoded object is not fixed.
- A table cannot hold a null, and a decoded `null` is `nil`. So `[1,null,3]` comes back with a
  hole at 2.
- Numbers keep 14 significant digits. Send a long ID as a string.

### What it keeps and logs

- It never prints or saves a path, URL, header or body.
- It holds the URL and headers you give `RequestHandler.New` for as long as the request
  handler exists.
- It holds a message only until it is answered or given up.
- It logs two things, each with the request handler's name:
  - a failed send, with the error name and the status;
  - a result function that raised an error, with no detail.

## Running the tests

From the root of the repository:

```
lua tests/run.lua
```

The tests run on Lua 5.1 and 5.4.
