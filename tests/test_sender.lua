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

local function fireLogic(times)
    for _ = 1, times do
        Mock.fire("Logic", {})
    end
end

local function answer(request, reply)
    Mock.answer(request, reply)
    fireLogic(1)
end

local function answerOnly(request, reply)
    local before = #Mock.requests
    Mock.answer(request, reply)
    return #Mock.requests - before
end

local function titleOf(request)
    return Json.decode(request.body).embeds[1].title
end

local function embed(title)
    return { embeds = { { title = title } } }
end

function T.a_table_body_is_sent_as_json()
    local sender = newSender()
    local got
    sender:Post("1/abc", embed("Died"), function(r) got = r end)
    fireLogic(1)
    local request = Mock.requests[1]
    assert(request.path == "1/abc" and request.method == "POST")
    assert(request.headers["Content-Type"] == "application/json")
    assert(request.base == Plugin.urls.test)
    assert(titleOf(request) == "Died")
    answer(request, { status = 204, data = "" })
    assert(got.ok == true and got.status == 204)
end

function T.sends_one_at_a_time_in_order()
    local sender = newSender()
    sender:Post("1/abc", embed("a"))
    sender:Post("1/abc", embed("b"))
    fireLogic(1)
    assert(#Mock.requests == 1)
    answer(Mock.requests[1], { status = 204, data = "" })
    assert(#Mock.requests == 2 and titleOf(Mock.requests[2]) == "b")
end

function T.a_full_queue_drops_the_oldest_waiting()
    local sender, Sender = newSender()
    local dropped
    local lines = printedBy(function()
        sender:Post("1/abc", embed("in flight"))
        fireLogic(1)
        sender:Post("1/abc", embed("oldest"), function(r) dropped = r end)
        for i = 2, Sender.MAX_WAITING + 1 do
            sender:Post("1/abc", embed("w" .. i))
        end
    end)
    assert(dropped and dropped.ok == false and dropped.error == "dropped")
    assert(#lines == 1)
    answer(Mock.requests[1], { status = 204, data = "" })
    assert(titleOf(Mock.requests[2]) == "w2")
end

function T.a_404_is_rejected_and_a_timeout_is_network()
    local sender = newSender()
    local a, b
    printedBy(function()
        sender:Post("1/abc", embed("a"), function(r) a = r end)
        fireLogic(1)
        answer(Mock.requests[1], { status = 404, data = '{"message":"Unknown Webhook"}' })
        sender:Post("1/abc", embed("b"), function(r) b = r end)
        fireLogic(1)
        Mock.fail(Mock.requests[2], { timedOut = true })
        fireLogic(1)
    end)
    assert(a.ok == false and a.error == "rejected" and a.status == 404)
    assert(b.ok == false and b.error == "network")
end

function T.a_throwing_callback_does_not_stop_the_queue()
    local sender = newSender({ name = "my-plugin" })
    local lines = printedBy(function()
        sender:Post("1/abc", embed("a"), function() error("boom") end)
        sender:Post("1/abc", embed("b"))
        fireLogic(1)
        answer(Mock.requests[1], { status = 204, data = "" })
    end)
    assert(#Mock.requests == 2)
    assert(#lines == 1)
    assert(lines[1] == "[RequestHandler] my-plugin: the result function raised an error")
end

function T.a_result_that_is_not_a_function_is_logged_and_raises_nothing()
    local sender = newSender({ name = "my-plugin" })
    local lines = printedBy(function()
        sender:Get("status", { x = 1 })
        fireLogic(1)
        answer(Mock.requests[1], { status = 200, data = "" })
    end)
    assert(#lines == 1)
    assert(lines[1] == "[RequestHandler] my-plugin: the result function raised an error")
end

function T.a_string_body_is_sent_as_it_is_with_no_content_type()
    local sender = newSender()
    sender:Post("a/b", "plain text")
    fireLogic(1)
    local request = Mock.requests[1]
    assert(request.method == "POST" and request.body == "plain text")
    assert(request.headers["Content-Type"] == nil)
end

function T.headers_are_added_to_every_request()
    local sender = newSender({ headers = { Authorization = "Bearer abc" } })
    sender:Post("a/b", { n = 1 })
    fireLogic(1)
    answer(Mock.requests[1], { status = 200, data = "" })
    sender:Get("a/b")
    fireLogic(1)
    assert(Mock.requests[1].headers.Authorization == "Bearer abc")
    assert(Mock.requests[1].headers["Content-Type"] == "application/json")
    assert(Mock.requests[2].headers.Authorization == "Bearer abc")
end

function T.get_sends_no_body_and_returns_the_response_text()
    local sender = newSender()
    local result
    sender:Get("status", function(r) result = r end)
    fireLogic(1)
    local request = Mock.requests[1]
    assert(request.method == "GET" and request.body == nil and request.path == "status")
    answer(request, { status = 200, data = '{"up":true}' })
    assert(result.ok == true and result.status == 200 and result.body == '{"up":true}')
end

function T.a_failed_request_has_an_empty_body()
    local sender = newSender()
    local result
    printedBy(function()
        sender:Get("status", function(r) result = r end)
        fireLogic(1)
        Mock.fail(Mock.requests[1], { timedOut = true })
        fireLogic(1)
    end)
    assert(result.ok == false and result.status == 0 and result.body == "")
end

function T.post_raises_when_the_body_cannot_be_json()
    local sender = newSender()
    local ok, err = pcall(sender.Post, sender, "a/b", { 1, SECRETKEY = 2 })
    assert(not ok)
    assert(not tostring(err):find("SECRETKEY", 1, true))
    assert(#Mock.requests == 0)
end

function T.new_sender_needs_a_url_and_a_name()
    local _, Sender = newSender()
    assert(not pcall(Sender.New, { name = "x" }))
    assert(not pcall(Sender.New, { url = Plugin.urls.test }))
    assert(not pcall(Sender.New, { url = Plugin.urls.test, name = "" }))
    local ok, err = pcall(Sender.New)
    assert(not ok)
    assert(err:find("RequestHandler.NewSender needs a url and a name", 1, true))
end

function T.posting_from_inside_a_callback_keeps_the_order()
    local sender = newSender()
    sender:Post("a/b", "first", function()
        sender:Post("a/b", "third")
    end)
    sender:Post("a/b", "second")
    fireLogic(1)
    answer(Mock.requests[1], { status = 204, data = "" })
    assert(#Mock.requests == 2 and Mock.requests[2].body == "second")
    answer(Mock.requests[2], { status = 204, data = "" })
    assert(#Mock.requests == 3 and Mock.requests[3].body == "third")
end

function T.no_log_line_ever_holds_a_secret()
    local sender = newSender({ headers = { Authorization = "SECRETHEADER" } })
    local lines = printedBy(function()
        sender:Post("1/SECRETPATH", "SECRETBODY")
        fireLogic(1)
        Mock.fail(Mock.requests[1], { timedOut = true })
        fireLogic(1)
        sender:Post("1/SECRETPATH", "SECRETBODY")
        fireLogic(1)
        answer(Mock.requests[2], { status = 404, data = "SECRETANSWER" })
        HTTPRequest.new = function(_, path) error("bad path " .. path) end
        sender:Post("1/SECRETPATH", "SECRETBODY")
        fireLogic(1)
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
        fireLogic(1)
        answer(Mock.requests[1], { status = 404, data = "" })
    end)
    assert(lines[1] == "[RequestHandler] my-plugin: send failed: rejected (status 404)")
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
        fireLogic(1)
    end)
    HTTPRequest.new = realNew
    sender:Post("a/b", "second")
    fireLogic(1)
    answer(Mock.requests[1], { status = 204, data = "" })
    assert(calls == 1)
    assert(Mock.requests[1].cancelled)
    assert(#Mock.requests == 2)
    sender:Post("a/b", "third")
    fireLogic(1)
    assert(#Mock.requests == 2)
end

function T.a_request_the_client_does_not_make_is_given_up_at_once()
    local sender = newSender()
    local result
    local realNew = HTTPRequest.new
    HTTPRequest.new = function()
        return nil
    end
    local lines = printedBy(function()
        sender:Post("a/b", "first", function(r) result = r end)
        assert(result == nil)
        fireLogic(1)
    end)
    HTTPRequest.new = realNew
    assert(result and result.error == "network")
    assert(lines[1] == "[RequestHandler] test: send failed: failed to create request")
    sender:Post("a/b", "second")
    fireLogic(1)
    assert(#Mock.requests == 1 and Mock.requests[1].body == "second")
end

function T.a_429_waits_then_sends_the_same_body_again()
    local sender = newSender()
    local got
    sender:Post("a/b", embed("a"), function(r) got = r end)
    fireLogic(1)
    Mock.answer(Mock.requests[1], { status = 429, data = '{"retry_after":2.0}' })
    assert(got == nil and #Mock.requests == 1)
    fireLogic(99)
    assert(#Mock.requests == 1)
    fireLogic(3)
    assert(#Mock.requests == 2)
    assert(Mock.requests[2].body == Mock.requests[1].body)
    answer(Mock.requests[2], { status = 204, data = "" })
    assert(got.ok)
end

function T.a_429_whose_body_is_not_json_waits_one_second()
    local sender = newSender()
    sender:Post("a/b", "x")
    fireLogic(1)
    Mock.answer(Mock.requests[1], { status = 429, data = "<html>slow down</html>" })
    fireLogic(50)
    assert(#Mock.requests == 1)
    fireLogic(1)
    assert(#Mock.requests == 2)
end

function T.a_429_reads_the_retry_after_header_before_the_body()
    local sender = newSender()
    sender:Post("a/b", "x")
    fireLogic(1)
    Mock.answer(Mock.requests[1], {
        status = 429,
        data = '{"retry_after":1}',
        header = "Retry-After: 3\r\n",
    })
    fireLogic(140)
    assert(#Mock.requests == 1)
    fireLogic(20)
    assert(#Mock.requests == 2)
end

function T.a_429_with_neither_waits_one_second_and_long_waits_are_capped()
    local sender = newSender()
    sender:Post("a/b", "x")
    fireLogic(1)
    Mock.answer(Mock.requests[1], { status = 429, data = "" })
    fireLogic(45)
    assert(#Mock.requests == 1)
    fireLogic(10)
    assert(#Mock.requests == 2)
    Mock.answer(Mock.requests[2], { status = 429, data = "", header = "Retry-After: 600\r\n" })
    fireLogic(2995)
    assert(#Mock.requests == 2)
    fireLogic(10)
    assert(#Mock.requests == 3)
end

function T.a_third_429_gives_up()
    local sender = newSender()
    local got
    local lines = printedBy(function()
        sender:Post("a/b", "x", function(r) got = r end)
        fireLogic(1)
        for i = 1, 3 do
            Mock.answer(Mock.requests[i], { status = 429, data = '{"retry_after":1}' })
            fireLogic(60)
        end
    end)
    assert(got.ok == false and got.error == "rate_limited" and #Mock.requests == 3)
    assert(#lines == 1)
end

function T.a_request_with_no_answer_is_given_up()
    local sender, Sender = newSender()
    local got
    printedBy(function()
        sender:Post("a/b", "x", function(r) got = r end)
        fireLogic(1)
        fireLogic(Sender.GIVE_UP - 1)
        assert(got == nil)
        fireLogic(1)
    end)
    assert(got and got.error == "network" and Mock.requests[1].cancelled)
    assert(not Mock.subscribed("Logic"))
end

function T.reset_forgets_the_queue_and_calls_nobody()
    local sender = newSender()
    local called = false
    sender:Post("a/b", "first", function() called = true end)
    sender:Post("a/b", "second", function() called = true end)
    fireLogic(1)
    sender:Reset()
    assert(Mock.requests[1].cancelled and not called)
    fireLogic(10)
    assert(#Mock.requests == 1 and not Mock.subscribed("Logic"))
end

function T.an_answer_after_reset_is_ignored()
    local sender = newSender()
    local called = false
    sender:Post("a/b", "first", function() called = true end)
    fireLogic(1)
    sender:Reset()
    answer(Mock.requests[1], { status = 204, data = "" })
    assert(not called and #Mock.requests == 1)
end

function T.reset_from_inside_a_callback_sends_nothing_more()
    local sender = newSender()
    sender:Post("a/b", "first", function() sender:Reset() end)
    sender:Post("a/b", "second")
    fireLogic(1)
    answer(Mock.requests[1], { status = 204, data = "" })
    assert(#Mock.requests == 1 and not Mock.subscribed("Logic"))
    sender:Post("a/b", "after")
    fireLogic(1)
    assert(#Mock.requests == 2 and Mock.requests[2].body == "after")
end

function T.two_senders_do_not_wait_for_each_other()
    local slow, Sender = newSender({ name = "slow" })
    local quick = Sender.New({ url = Plugin.urls.test, name = "quick" })
    slow:Post("a/b", "slow one")
    fireLogic(1)
    Mock.answer(Mock.requests[1], { status = 429, data = "", header = "Retry-After: 60\r\n" })
    quick:Post("a/b", "quick one")
    fireLogic(1)
    assert(#Mock.requests == 2 and Mock.requests[2].body == "quick one")
    answer(Mock.requests[2], { status = 204, data = "" })
    assert(Mock.subscribed("Logic"))
    fireLogic(3000)
    assert(#Mock.requests == 3 and Mock.requests[3].body == "slow one")
end

function T.waits_end_when_the_games_tick_counter_restarts()
    local sender = newSender()
    sender:Post("a/b", "x")
    fireLogic(1)
    Mock.answer(Mock.requests[1], { status = 429, data = "" })
    Mock.fire("Logic", { logicTick = 90000 })
    for tick = 1, 60 do
        Mock.fire("Logic", { logicTick = tick })
    end
    assert(#Mock.requests == 2)
end

function T.the_library_listens_to_logic_only_while_a_sender_has_work()
    local sender = newSender()
    assert(not Mock.subscribed("Logic"))
    sender:Post("a/b", "x")
    assert(Mock.subscribed("Logic"))
    fireLogic(1)
    answer(Mock.requests[1], { status = 204, data = "" })
    assert(not Mock.subscribed("Logic"))
    sender:Post("a/b", "y")
    assert(Mock.subscribed("Logic"))
end

function T.stop_all_resets_every_sender_with_work()
    local first, Sender = newSender()
    local second = Sender.New({ url = Plugin.urls.test, name = "second" })
    first:Post("a/b", "x")
    second:Post("a/b", "y")
    fireLogic(1)
    Sender.StopAll()
    assert(Mock.requests[1].cancelled and Mock.requests[2].cancelled)
    assert(not Mock.subscribed("Logic"))
end

function T.a_late_answer_to_an_earlier_request_of_the_same_message_is_ignored()
    local sender = newSender()
    local calls = 0
    sender:Post("a/b", "x", function() calls = calls + 1 end)
    fireLogic(1)
    Mock.answer(Mock.requests[1], { status = 429, data = "" })
    fireLogic(60)
    assert(#Mock.requests == 2)
    answer(Mock.requests[1], { status = 204, data = "" })
    assert(calls == 0)
    answer(Mock.requests[2], { status = 204, data = "" })
    assert(calls == 1)
end

function T.a_request_that_answers_at_once_and_then_raises_finishes_once_with_its_answer()
    local sender, Sender = newSender()
    local calls = 0
    local got
    local realNew = HTTPRequest.new
    HTTPRequest.new = function(...)
        local request = realNew(...)
        request.Post = function(self, data, callback)
            self.callback = callback
            Mock.answer(self, { status = 204, data = "" })
            error("raised after answering")
        end
        return request
    end
    local lines = printedBy(function()
        sender:Post("a/b", "x", function(r)
            calls = calls + 1
            got = r
        end)
        fireLogic(1)
        assert(calls == 0)
        fireLogic(1)
    end)
    assert(calls == 1 and got.ok == true and #lines == 0)
    fireLogic(Sender.GIVE_UP)
    assert(calls == 1)
end

function T.stop_all_from_inside_a_callback_stops_the_sender_that_is_calling_back()
    local first, Sender = newSender()
    local second = Sender.New({ url = Plugin.urls.test, name = "second" })
    first:Post("a/b", "first", function() Sender.StopAll() end)
    first:Post("a/b", "second")
    fireLogic(1)
    second:Post("a/b", "other")
    fireLogic(1)
    answer(Mock.requests[1], { status = 204, data = "" })
    assert(Mock.requests[2].cancelled and #Mock.requests == 2)
    assert(not Mock.subscribed("Logic"))
end

function T.the_library_subscribes_once_for_a_run_of_queued_messages()
    local sender = newSender()
    local subscribes = 0
    local unsubscribes = 0
    local realSubscribe = Event.Logic.Subscribe
    local realUnsubscribe = Event.Logic.Unsubscribe
    Event.Logic.Subscribe = function(...)
        subscribes = subscribes + 1
        realSubscribe(...)
    end
    Event.Logic.Unsubscribe = function(...)
        unsubscribes = unsubscribes + 1
        realUnsubscribe(...)
    end
    sender:Post("a/b", "one", function()
        sender:Post("a/b", "three")
    end)
    sender:Post("a/b", "two")
    fireLogic(1)
    answer(Mock.requests[1], { status = 204, data = "" })
    answer(Mock.requests[2], { status = 204, data = "" })
    answer(Mock.requests[3], { status = 204, data = "" })
    assert(subscribes == 1 and unsubscribes == 1)
end

function T.stop_all_from_a_result_function_reaches_a_sender_whose_request_answered_inside_post()
    local sender, Sender = newSender()
    local realNew = HTTPRequest.new
    HTTPRequest.new = function(...)
        local request = realNew(...)
        local realPost = request.Post
        request.Post = function(self, body, callback)
            realPost(self, body, callback)
            Mock.answer(self, { status = 204, data = "" })
        end
        return request
    end
    sender:Post("a/b", "first", function()
        HTTPRequest.new = realNew
        sender:Post("a/b", "queued")
        Sender.StopAll()
    end)
    fireLogic(1)
    HTTPRequest.new = realNew
    fireLogic(1)
    assert(#Mock.requests == 1)
    assert(not Mock.subscribed("Logic"))
end

function T.a_logic_event_inside_a_result_function_raises_nothing_and_sending_goes_on()
    local sender = newSender()
    local tickRaised
    local secondDone
    sender:Post("a/b", "first", function()
        Mock.fire("Logic", {})
        tickRaised = not pcall(sender.tick, sender)
        sender:Post("a/b", "second", function(result)
            secondDone = result
        end)
    end)
    fireLogic(1)
    answer(Mock.requests[1], { status = 204, data = "" })
    assert(tickRaised == false)
    assert(#Mock.requests == 2)
    answer(Mock.requests[2], { status = 204, data = "" })
    assert(secondDone and secondDone.ok == true)
end

function T.the_next_queued_message_is_not_started_inside_a_callback()
    local sender = newSender()
    sender:Post("a/b", "first")
    sender:Post("a/b", "second")
    fireLogic(1)
    assert(answerOnly(Mock.requests[1], { status = 204, data = "" }) == 0)
    assert(#Mock.requests == 1)
    fireLogic(1)
    assert(#Mock.requests == 2 and Mock.requests[2].body == "second")
end

function T.a_result_function_is_called_on_the_next_logic_event()
    local sender = newSender()
    local calls = 0
    local got
    sender:Post("a/b", "x", function(r)
        calls = calls + 1
        got = r
    end)
    fireLogic(1)
    answerOnly(Mock.requests[1], { status = 204, data = "" })
    assert(calls == 0)
    fireLogic(1)
    assert(calls == 1 and got.ok == true)
end

function T.a_post_from_a_result_function_is_not_started_inside_a_callback()
    local sender = newSender()
    sender:Post("a/b", "first", function()
        sender:Post("a/b", "second")
    end)
    fireLogic(1)
    assert(answerOnly(Mock.requests[1], { status = 204, data = "" }) == 0)
    assert(#Mock.requests == 1)
    fireLogic(1)
    assert(#Mock.requests == 2 and Mock.requests[2].body == "second")
end

function T.a_429_is_sent_again_51_logic_events_after_the_answer()
    local sender = newSender()
    sender:Post("a/b", "x")
    fireLogic(1)
    local reply = { status = 429, data = "", header = "Retry-After: 1\r\n" }
    Mock.answer(Mock.requests[1], reply)
    fireLogic(50)
    assert(#Mock.requests == 1)
    fireLogic(1)
    assert(#Mock.requests == 2)
end

function T.an_answer_recorded_before_reset_is_forgotten()
    local sender = newSender()
    local called = false
    sender:Post("a/b", "x", function() called = true end)
    fireLogic(1)
    answerOnly(Mock.requests[1], { status = 204, data = "" })
    sender:Reset()
    fireLogic(10)
    assert(not called and #Mock.requests == 1)
end

function T.an_answer_just_before_the_give_up_is_handled_not_given_up()
    local sender, Sender = newSender()
    local got
    sender:Post("a/b", "x", function(r) got = r end)
    fireLogic(1)
    fireLogic(Sender.GIVE_UP - 1)
    answerOnly(Mock.requests[1], { status = 204, data = "" })
    fireLogic(1)
    assert(got.ok == true and not Mock.requests[1].cancelled)
end

function T.post_starts_nothing_until_the_next_logic_event()
    local sender = newSender()
    sender:Post("a/b", "x")
    assert(#Mock.requests == 0 and Mock.subscribed("Logic"))
    fireLogic(1)
    assert(#Mock.requests == 1 and Mock.requests[1].body == "x")
end

function T.get_starts_nothing_until_the_next_logic_event()
    local sender = newSender()
    sender:Get("status")
    assert(#Mock.requests == 0 and Mock.subscribed("Logic"))
    fireLogic(1)
    assert(#Mock.requests == 1 and Mock.requests[1].method == "GET")
end

function T.a_post_made_inside_another_requests_callback_is_not_started_there()
    local sender = newSender()
    local raw = HTTPRequest.new(Plugin.urls.test, "raw")
    raw:Get(function()
        sender:Post("a/b", "x")
    end)
    assert(answerOnly(raw, { status = 200, data = "" }) == 0)
    fireLogic(1)
    assert(#Mock.requests == 2 and Mock.requests[2].body == "x")
end

function T.reset_before_the_first_logic_event_sends_nothing()
    local sender = newSender()
    local called = false
    sender:Post("a/b", "x", function() called = true end)
    sender:Reset()
    fireLogic(10)
    assert(#Mock.requests == 0 and not called and not Mock.subscribed("Logic"))
end

function T.a_ninth_post_before_a_logic_event_drops_the_first()
    local sender, Sender = newSender()
    local dropped
    local lines = printedBy(function()
        sender:Post("a/b", "first", function(r) dropped = r end)
        for i = 2, Sender.MAX_WAITING + 1 do
            sender:Post("a/b", "message " .. i)
        end
    end)
    assert(dropped and dropped.error == "dropped")
    assert(#lines == 1)
    fireLogic(1)
    assert(#Mock.requests == 1 and Mock.requests[1].body == "message 2")
end

function T.messages_posted_before_a_logic_event_are_sent_in_order()
    local sender = newSender()
    sender:Post("a/b", "first")
    sender:Post("a/b", "second")
    sender:Post("a/b", "third")
    fireLogic(1)
    assert(#Mock.requests == 1 and Mock.requests[1].body == "first")
    answer(Mock.requests[1], { status = 204, data = "" })
    assert(#Mock.requests == 2 and Mock.requests[2].body == "second")
    answer(Mock.requests[2], { status = 204, data = "" })
    assert(#Mock.requests == 3 and Mock.requests[3].body == "third")
end

function T.a_result_function_that_posts_again_after_a_refused_request_is_tried_once_for_each_logic_event()
    local sender = newSender()
    local attempts = 0
    HTTPRequest.new = function()
        attempts = attempts + 1
        return nil
    end
    local function again(result)
        -- the limit of 20 keeps a failing run short.
        if not result.ok and attempts < 20 then
            sender:Post("a/b", "x", again)
        end
    end
    printedBy(function()
        sender:Post("a/b", "x", again)
        fireLogic(1)
        assert(attempts == 1, "attempts after one Logic event: " .. attempts)
        fireLogic(4)
    end)
    assert(attempts == 5)
    assert(Mock.subscribed("Logic"))
end

function T.queued_messages_the_client_refuses_fail_one_for_each_logic_event()
    local sender = newSender()
    local results = {}
    HTTPRequest.new = function(_, path)
        error("refused " .. path)
    end
    local lines = printedBy(function()
        for i = 1, 3 do
            sender:Post("a/b", "message " .. i, function(r) results[#results + 1] = r end)
        end
        fireLogic(1)
        assert(#results == 1, "results after one Logic event: " .. #results)
        fireLogic(1)
        assert(#results == 2)
        assert(Mock.subscribed("Logic"))
        fireLogic(1)
    end)
    assert(#results == 3)
    for _, result in ipairs(results) do
        assert(result.ok == false and result.error == "network" and result.status == 0)
    end
    assert(#lines == 3)
    assert(not Mock.subscribed("Logic"))
end

function T.a_429_whose_second_try_the_client_refuses_ends_as_network_and_leaves_nothing_working()
    local sender = newSender()
    local got
    printedBy(function()
        sender:Post("a/b", "x", function(r) got = r end)
        fireLogic(1)
        Mock.answer(Mock.requests[1], { status = 429, data = "", header = "Retry-After: 1\r\n" })
        HTTPRequest.new = function() return nil end
        fireLogic(51)
    end)
    assert(got and got.ok == false and got.error == "network")
    assert(#Mock.requests == 1)
    assert(not Mock.subscribed("Logic"))
end

function T.reset_from_the_result_function_of_a_refused_request_sends_nothing_more()
    local sender = newSender()
    local secondCalled = false
    local realNew = HTTPRequest.new
    HTTPRequest.new = function() return nil end
    printedBy(function()
        sender:Post("a/b", "first", function() sender:Reset() end)
        sender:Post("a/b", "second", function() secondCalled = true end)
        fireLogic(1)
    end)
    HTTPRequest.new = realNew
    assert(not Mock.subscribed("Logic"))
    fireLogic(5)
    assert(#Mock.requests == 0 and not secondCalled)
end

function T.a_refused_message_after_an_answered_one_is_tried_once_for_each_logic_event()
    local sender = newSender()
    local attempts = 0
    local firstDone = false
    local function again(result)
        -- the limit of 20 keeps a failing run short.
        if not result.ok and attempts < 20 then
            sender:Post("a/b", "second", again)
        end
    end
    printedBy(function()
        sender:Post("a/b", "first", function() firstDone = true end)
        sender:Post("a/b", "second", again)
        fireLogic(1)
        HTTPRequest.new = function()
            attempts = attempts + 1
            return nil
        end
        answer(Mock.requests[1], { status = 204, data = "" })
        assert(firstDone and attempts == 1, "attempts in the answering Logic event: " .. attempts)
        fireLogic(3)
    end)
    assert(attempts == 4)
    assert(#Mock.requests == 1)
end

return T
