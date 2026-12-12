local Mock = require("mock")
local Json = require("json")
local T = {}

local function newSender(options)
    Mock.install()
    package.loaded.sender = nil
    local Sender = require("sender")
    options = options or {}
    options.url = options.url or Plugin.urls.test
    options.name = options.name or "test"
    return Sender.New(options), Sender
end

local function printedBy(action)
    local lines = {}
    local realPrint = print
    print = function(...)
        lines[#lines + 1] = table.concat({ ... }, " ")
    end
    local ok, err = pcall(action)
    print = realPrint
    assert(ok, err)
    return lines
end

local function titleOf(request)
    return Json.Decode(request.body).embeds[1].title
end

local function embed(title)
    return { embeds = Json.Array({ { title = title } }) }
end

function T.a_table_body_is_sent_as_json()
    local sender = newSender()
    local got
    sender:Post("1/abc", embed("Died"), function(r) got = r end)
    local request = Mock.requests[1]
    assert(request.path == "1/abc" and request.method == "POST")
    assert(request.headers["Content-Type"] == "application/json")
    assert(request.base == Plugin.urls.test)
    assert(titleOf(request) == "Died")
    Mock.answer(request, { status = 204, data = "" })
    assert(got.ok == true and got.status == 204)
end

function T.sends_one_at_a_time_in_order()
    local sender = newSender()
    sender:Post("1/abc", embed("a"))
    sender:Post("1/abc", embed("b"))
    assert(#Mock.requests == 1)
    Mock.answer(Mock.requests[1], { status = 204, data = "" })
    assert(#Mock.requests == 2 and titleOf(Mock.requests[2]) == "b")
end

function T.a_full_queue_drops_the_oldest_waiting()
    local sender, Sender = newSender()
    local dropped
    local lines = printedBy(function()
        sender:Post("1/abc", embed("in flight"))
        sender:Post("1/abc", embed("oldest"), function(r) dropped = r end)
        for i = 2, Sender.MAX_WAITING + 1 do
            sender:Post("1/abc", embed("w" .. i))
        end
    end)
    assert(dropped and dropped.ok == false and dropped.error == "dropped")
    assert(#lines == 1)
    Mock.answer(Mock.requests[1], { status = 204, data = "" })
    assert(titleOf(Mock.requests[2]) == "w2")
end

function T.a_404_is_rejected_and_a_timeout_is_network()
    local sender = newSender()
    local a, b
    printedBy(function()
        sender:Post("1/abc", embed("a"), function(r) a = r end)
        Mock.answer(Mock.requests[1], { status = 404, data = '{"message":"Unknown Webhook"}' })
        sender:Post("1/abc", embed("b"), function(r) b = r end)
        Mock.fail(Mock.requests[2], { timedOut = true })
    end)
    assert(a.ok == false and a.error == "rejected" and a.status == 404)
    assert(b.ok == false and b.error == "network")
end

function T.a_throwing_callback_does_not_stop_the_queue()
    local sender = newSender()
    sender:Post("1/abc", embed("a"), function() error("boom") end)
    sender:Post("1/abc", embed("b"))
    Mock.answer(Mock.requests[1], { status = 204, data = "" })
    assert(#Mock.requests == 2)
end

function T.a_string_body_is_sent_as_it_is_with_no_content_type()
    local sender = newSender()
    sender:Post("a/b", "plain text")
    local request = Mock.requests[1]
    assert(request.method == "POST" and request.body == "plain text")
    assert(request.headers["Content-Type"] == nil)
end

function T.headers_are_added_to_every_request()
    local sender = newSender({ headers = { Authorization = "Bearer abc" } })
    sender:Post("a/b", { n = 1 })
    Mock.answer(Mock.requests[1], { status = 200, data = "" })
    sender:Get("a/b")
    assert(Mock.requests[1].headers.Authorization == "Bearer abc")
    assert(Mock.requests[1].headers["Content-Type"] == "application/json")
    assert(Mock.requests[2].headers.Authorization == "Bearer abc")
end

function T.get_sends_no_body_and_returns_the_response_text()
    local sender = newSender()
    local result
    sender:Get("status", function(r) result = r end)
    local request = Mock.requests[1]
    assert(request.method == "GET" and request.body == nil and request.path == "status")
    Mock.answer(request, { status = 200, data = '{"up":true}' })
    assert(result.ok == true and result.status == 200 and result.body == '{"up":true}')
end

function T.a_failed_request_has_an_empty_body()
    local sender = newSender()
    local result
    printedBy(function()
        sender:Get("status", function(r) result = r end)
        Mock.fail(Mock.requests[1], { timedOut = true })
    end)
    assert(result.ok == false and result.status == 0 and result.body == "")
end

function T.post_raises_when_the_body_cannot_be_json()
    local sender = newSender()
    assert(not pcall(sender.Post, sender, "a/b", { 1, x = 2 }))
    assert(#Mock.requests == 0)
end

function T.new_sender_needs_a_url_and_a_name()
    local _, Sender = newSender()
    assert(not pcall(Sender.New, { name = "x" }))
    assert(not pcall(Sender.New, { url = Plugin.urls.test }))
    assert(not pcall(Sender.New, { url = Plugin.urls.test, name = "" }))
end

function T.posting_from_inside_a_callback_keeps_the_order()
    local sender = newSender()
    sender:Post("a/b", "first", function()
        sender:Post("a/b", "third")
    end)
    sender:Post("a/b", "second")
    Mock.answer(Mock.requests[1], { status = 204, data = "" })
    assert(#Mock.requests == 2 and Mock.requests[2].body == "second")
    Mock.answer(Mock.requests[2], { status = 204, data = "" })
    assert(#Mock.requests == 3 and Mock.requests[3].body == "third")
end

function T.no_log_line_ever_holds_a_secret()
    local sender = newSender({ headers = { Authorization = "SECRETHEADER" } })
    local lines = printedBy(function()
        sender:Post("1/SECRETPATH", "SECRETBODY")
        Mock.fail(Mock.requests[1], { timedOut = true })
        sender:Post("1/SECRETPATH", "SECRETBODY")
        Mock.answer(Mock.requests[2], { status = 404, data = "SECRETANSWER" })
        HTTPRequest.new = function(_, path) error("bad path " .. path) end
        sender:Post("1/SECRETPATH", "SECRETBODY")
    end)
    assert(#lines == 3)
    for _, line in ipairs(lines) do
        assert(not line:find("SECRET", 1, true), line)
    end
end

function T.log_lines_name_the_sender()
    local sender = newSender({ name = "my-plugin" })
    local lines = printedBy(function()
        sender:Post("a/b", "x")
        Mock.answer(Mock.requests[1], { status = 404, data = "" })
    end)
    assert(lines[1] == "[webhooks] my-plugin: send failed: rejected (status 404)")
end

function T.a_late_answer_to_a_request_that_raised_is_ignored()
    local sender = newSender()
    local calls = 0
    local realNew = HTTPRequest.new
    HTTPRequest.new = function(...)
        local request = realNew(...)
        local realPost = request.Post
        request.Post = function(self, ...)
            realPost(self, ...)
            error("raised after starting")
        end
        return request
    end
    printedBy(function()
        sender:Post("a/b", "first", function() calls = calls + 1 end)
    end)
    HTTPRequest.new = realNew
    sender:Post("a/b", "second")
    Mock.answer(Mock.requests[1], { status = 204, data = "" })
    assert(calls == 1)
    assert(Mock.requests[1].cancelled)
    assert(#Mock.requests == 2)
    sender:Post("a/b", "third")
    assert(#Mock.requests == 2)
end

return T
