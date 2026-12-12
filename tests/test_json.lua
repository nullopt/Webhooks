local Json = require("json")
local T = {}

function T.it_is_rxi_json()
    assert(Json._version == "0.1.2")
end

function T.an_empty_table_is_an_empty_list()
    assert(Json.encode({}) == "[]")
    assert(Json.encode({ parse = {} }) == '{"parse":[]}')
end

function T.a_list_and_an_object_come_back_the_same()
    local value = Json.decode(Json.encode({ embeds = { { title = "Died", color = 15158332 } } }))
    assert(value.embeds[1].title == "Died")
    assert(value.embeds[1].color == 15158332)
    assert(#value.embeds == 1)
end

function T.whole_numbers_have_no_decimal_point()
    assert(Json.encode(15105570) == "15105570")
    assert(Json.encode(168 / 2) == "84")
end

function T.text_that_is_not_json_raises()
    assert(not pcall(Json.decode, "<html>502</html>"))
    assert(not pcall(Json.decode, ""))
    assert(not pcall(Json.decode, nil))
end

function T.a_table_json_cannot_hold_raises()
    assert(not pcall(Json.encode, { 1, x = 2 }))
    assert(not pcall(Json.encode, { fn = print }))
    assert(not pcall(Json.encode, 0 / 0))
end

return T
