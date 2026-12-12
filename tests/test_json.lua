local Json = require("json")
local T = {}

function T.encode_object_keys_sorted()
    assert(Json.Encode({ b = 1, a = "x" }) == '{"a":"x","b":1}')
end

function T.encode_empty_table_and_empty_array()
    assert(Json.Encode({}) == "{}")
    assert(Json.Encode(Json.Array({})) == "[]")
end

function T.encode_numbers()
    assert(Json.Encode({ 84, 29938826, 1.5, -3 }) == "[84,29938826,1.5,-3]")
    assert(Json.Encode(168 / 2) == "84")
end

function T.encode_null_false_true()
    assert(Json.Encode({ Json.null, false, true }) == "[null,false,true]")
end

function T.encode_escapes()
    assert(Json.Encode('a"b\\c\n\1') == '"a\\"b\\\\c\\n\\u0001"')
end

function T.encode_nested()
    local text = Json.Encode({ seats = { "DPS", "Any role" }, world = 84 })
    assert(text == '{"seats":["DPS","Any role"],"world":84}')
end

function T.encode_refuses_what_json_cannot_hold()
    assert(not pcall(Json.Encode, { 1, x = 2 }))
    assert(not pcall(Json.Encode, 0 / 0))
    assert(not pcall(Json.Encode, 1 / 0))
    assert(not pcall(Json.Encode, print))
end

function T.decode_contract_shapes()
    local text = ' {"pack":[{"id":5,"count":1},null],"member":null,"n":-12,"t":true,"s":"a\\"b"} '
    local value = Json.Decode(text)
    assert(value.pack[1].id == 5)
    assert(value.pack[1].count == 1)
    assert(value.pack[2] == false)
    assert(#value.pack == 2)
    assert(value.member == nil)
    assert(value.n == -12)
    assert(value.t == true)
    assert(value.s == 'a"b')
end

function T.decode_unicode()
    assert(Json.Decode('"\\u00e9\\ud83d\\ude00"') == "\195\169\240\159\152\128")
end

function T.decode_bad_input_never_raises()
    local badTexts = {
        "",
        "<html>502</html>",
        '{"a":',
        '{"a":1}x',
        "[1,]",
        '{"a" 1}',
        '"abc',
        "nul",
        "{1:2}",
        string.rep("[", 200),
    }
    for _, text in ipairs(badTexts) do
        local ok, value, err = pcall(Json.Decode, text)
        assert(ok and value == nil and type(err) == "string", text)
    end
    local ok, value = pcall(Json.Decode, nil)
    assert(ok and value == nil)
end

function T.encode_refuses_nesting_deeper_than_the_limit()
    local deep = {}
    local inner = deep
    for _ = 1, 70 do
        inner.next = {}
        inner = inner.next
    end
    assert(not pcall(Json.Encode, deep))
end

function T.encode_keeps_del_and_escapes_other_control_bytes()
    assert(Json.Encode("a\127b\31") == '"a\127b\\u001F"')
end

function T.encode_error_texts()
    local function errorOf(value)
        local ok, err = pcall(Json.Encode, value)
        assert(not ok)
        return err
    end
    assert(errorOf(0 / 0) == "json: cannot encode NaN or infinity")
    assert(errorOf(1 / 0) == "json: cannot encode NaN or infinity")
    assert(errorOf(print) == "json: cannot encode a function")
    assert(errorOf({ [true] = 1 }) == "json: object key must be a string, got boolean")
    assert(errorOf({ [1.5] = 1 }) == "json: object key must be a string, got number")
end

function T.encode_accepts_nesting_at_the_limit()
    local deep = {}
    local inner = deep
    for _ = 1, 63 do
        inner.next = {}
        inner = inner.next
    end
    assert(pcall(Json.Encode, deep))
    inner.next = {}
    local ok, err = pcall(Json.Encode, deep)
    assert(not ok and err == "json: nested too deeply")
end

function T.encode_number_formats()
    assert(Json.Encode(0) == "0")
    assert(Json.Encode(-0.0) == "0")
    assert(Json.Encode(1e15) == "1000000000000000")
    assert(Json.Encode(0.1) == "0.1")
    assert(Json.Encode(1 / 3) == "0.33333333333333")
end

function T.encode_marked_array_with_items_and_escaped_keys()
    assert(Json.Encode(Json.Array({ 1, "a" })) == '[1,"a"]')
    assert(Json.Encode({ ["a\nb"] = Json.Array({}) }) == '{"a\\nb":[]}')
end

function T.encode_error_for_mixed_table_does_not_hold_the_key()
    local ok, err = pcall(Json.Encode, { 1, SECRETKEY = 2 })
    assert(not ok)
    assert(not err:find("SECRETKEY", 1, true))
    assert(err == "json: table has both array items and named keys")
end

function T.decode_reports_where_it_failed()
    local value, err = Json.Decode('{"a":')
    assert(value == nil and type(err) == "string" and err ~= "")
end

function T.decode_error_texts()
    local cases = {
        { "", "json: unexpected character at position 1" },
        { "[1,]", "json: unexpected character at position 4" },
        { "[1 2]", "json: expected , or ] at position 4" },
        { '{"a" 1}', "json: expected : at position 6" },
        { '{"a":1 "b":2}', "json: expected , or } at position 8" },
        { "{1:2}", "json: expected a string key at position 2" },
        { '{"a":1}x', "json: unexpected text after the value at position 8" },
        { '"abc', "json: unterminated string at position 1" },
        { '"\\q"', "json: bad escape at position 2" },
        { '"a\1b"', "json: control character in string at position 3" },
        { '"\\u12G4"', "json: bad \\u escape at position 4" },
        { '"\\ud83d"', "json: lone surrogate at position 8" },
        { '"\\ud83d\\u0041"', "json: bad surrogate pair at position 8" },
        { '"\\ude00"', "json: lone surrogate at position 2" },
        { string.rep("[", 65) .. string.rep("]", 65), "json: nested too deeply at position 65" },
    }
    for _, case in ipairs(cases) do
        local value, err = Json.Decode(case[1])
        assert(value == nil, case[1])
        assert(err == case[2], case[1] .. " gave " .. tostring(err))
    end
    local value, err = Json.Decode(nil)
    assert(value == nil and err == "json: no text to decode")
end

function T.decode_accepts_nesting_at_the_limit()
    assert(Json.Decode(string.rep("[", 64) .. string.rep("]", 64)) ~= nil)
end

function T.decode_unicode_widths_and_escapes()
    assert(Json.Decode('"\\u0041"') == "A")
    assert(Json.Decode('"\\u07ff"') == "\223\191")
    assert(Json.Decode('"\\u0800"') == "\224\160\128")
    assert(Json.Decode('"\\uD800\\uDC00"') == "\240\144\128\128")
    assert(Json.Decode('"\\uDBFF\\uDFFF"') == "\244\143\191\191")
    assert(Json.Decode('"\\b\\f\\n\\r\\t\\/\\\\"') == "\b\f\n\r\t/\\")
    assert(Json.Decode('"a\127b"') == "a\127b")
end

function T.decode_numbers()
    assert(Json.Decode("-0") == 0)
    assert(Json.Decode("1.5") == 1.5)
    assert(Json.Decode("1e3") == 1000)
    assert(Json.Decode("-1.25e2") == -125)
    assert(Json.Decode("1E+3") == 1000)
    assert(Json.Decode("1e-3") == 0.001)
end

function T.decode_null_forms()
    assert(Json.Decode("null") == nil)
    local list = Json.Decode("[null,null]")
    assert(#list == 2 and list[1] == false and list[2] == false)
    local object = Json.Decode('{"a":null,"b":1}')
    assert(object.a == nil and object.b == 1)
end

function T.decode_last_duplicate_key_wins_and_whitespace_is_skipped()
    assert(Json.Decode('{"a":1,"a":2}').a == 2)
    local list = Json.Decode("\t\r\n[\n1 , 2 ]\n")
    assert(#list == 2)
end

function T.decoded_arrays_are_marked()
    assert(Json.Encode(Json.Decode("[]")) == "[]")
    assert(Json.Encode(Json.Decode('{"a":[[],{}]}')) == '{"a":[[],{}]}')
end

function T.decoded_arrays_stay_arrays()
    assert(Json.Encode(Json.Decode('{"requirements":[]}')) == '{"requirements":[]}')
end

return T
