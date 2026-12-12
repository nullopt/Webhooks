local Json = {}

local MAX_DEPTH = 64
local DEL = 127
local ARRAY_MARK = {}
local ARRAY_METATABLE = { __jsonarray = ARRAY_MARK }

local ESCAPES = {
    ['"'] = '\\"',
    ["\\"] = "\\\\",
    ["\n"] = "\\n",
    ["\r"] = "\\r",
    ["\t"] = "\\t",
}

local SIMPLE_ESCAPES = {
    ['"'] = '"',
    ["\\"] = "\\",
    ["/"] = "/",
    b = "\b",
    f = "\f",
    n = "\n",
    r = "\r",
    t = "\t",
}

Json.null = setmetatable({}, {
    __tostring = function()
        return "null"
    end,
})

function Json.Array(list)
    return setmetatable(list, ARRAY_METATABLE)
end

local function isMarkedArray(value)
    local metatable = getmetatable(value)
    return metatable ~= nil and metatable.__jsonarray == ARRAY_MARK
end

local function append(parts, text)
    parts[#parts + 1] = text
end

local function escapeCharacter(character)
    local byte = character:byte()
    if byte == DEL then
        return nil
    end
    return ESCAPES[character] or string.format("\\u%04X", byte)
end

local function encodeString(text)
    local escaped = text:gsub('[%c"\\]', escapeCharacter)
    return '"' .. escaped .. '"'
end

local function encodeNumber(number)
    if number ~= number or number == math.huge or number == -math.huge then
        error("json: cannot encode NaN or infinity", 0)
    end
    if number == 0 then
        return "0"
    end
    if number == math.floor(number) then
        return string.format("%.0f", number)
    end
    return string.format("%.14g", number)
end

local encodeValue

local function encodeArray(list, parts, depth)
    for key in pairs(list) do
        if type(key) ~= "number" then
            error("json: table has both array items and keys", 0)
        end
    end
    append(parts, "[")
    for index = 1, #list do
        if index > 1 then
            append(parts, ",")
        end
        encodeValue(list[index], parts, depth + 1)
    end
    append(parts, "]")
end

local function sortedKeys(object)
    local keys = {}
    for key in pairs(object) do
        if type(key) ~= "string" then
            error("json: object key must be a string, got " .. type(key), 0)
        end
        append(keys, key)
    end
    table.sort(keys)
    return keys
end

local function encodeObject(object, parts, depth)
    append(parts, "{")
    for index, key in ipairs(sortedKeys(object)) do
        if index > 1 then
            append(parts, ",")
        end
        append(parts, encodeString(key))
        append(parts, ":")
        encodeValue(object[key], parts, depth + 1)
    end
    append(parts, "}")
end

local function encodeTable(value, parts, depth)
    if depth > MAX_DEPTH then
        error("json: nested too deeply", 0)
    end
    if value[1] ~= nil or isMarkedArray(value) then
        encodeArray(value, parts, depth)
    else
        encodeObject(value, parts, depth)
    end
end

encodeValue = function(value, parts, depth)
    local kind = type(value)
    if value == Json.null then
        append(parts, "null")
    elseif kind == "string" then
        append(parts, encodeString(value))
    elseif kind == "number" then
        append(parts, encodeNumber(value))
    elseif kind == "boolean" then
        append(parts, value and "true" or "false")
    elseif kind == "table" then
        encodeTable(value, parts, depth)
    else
        error("json: cannot encode a " .. kind, 0)
    end
end

function Json.Encode(value)
    local parts = {}
    encodeValue(value, parts, 1)
    return table.concat(parts)
end

local function fail(position, what)
    error(string.format("json: %s at position %d", what, position), 0)
end

local function peek(reader)
    return reader.text:sub(reader.position, reader.position)
end

local function skipWhitespace(reader)
    reader.position = reader.text:find("[^ \t\r\n]", reader.position) or (#reader.text + 1)
end

local function readWord(reader, word)
    local last = reader.position + #word - 1
    if reader.text:sub(reader.position, last) ~= word then
        return false
    end
    reader.position = last + 1
    return true
end

local function encodeUtf8(codepoint)
    if codepoint < 0x80 then
        return string.char(codepoint)
    end
    local last = 0x80 + codepoint % 0x40
    if codepoint < 0x800 then
        return string.char(0xC0 + math.floor(codepoint / 0x40), last)
    end
    local middle = 0x80 + math.floor(codepoint / 0x40) % 0x40
    if codepoint < 0x10000 then
        return string.char(0xE0 + math.floor(codepoint / 0x1000), middle, last)
    end
    local second = 0x80 + math.floor(codepoint / 0x1000) % 0x40
    return string.char(0xF0 + math.floor(codepoint / 0x40000), second, middle, last)
end

local function readHex4(reader, position)
    local digits = reader.text:match("^%x%x%x%x", position)
    if not digits then
        fail(position, "bad \\u escape")
    end
    return tonumber(digits, 16)
end

local function isHighSurrogate(codepoint)
    return codepoint >= 0xD800 and codepoint <= 0xDBFF
end

local function isLowSurrogate(codepoint)
    return codepoint >= 0xDC00 and codepoint <= 0xDFFF
end

local function readLowSurrogate(reader, high)
    local position = reader.position
    if reader.text:sub(position, position + 1) ~= "\\u" then
        fail(position, "lone surrogate")
    end
    local low = readHex4(reader, position + 2)
    if not isLowSurrogate(low) then
        fail(position, "bad surrogate pair")
    end
    reader.position = position + 6
    -- Two surrogates, each holding ten bits, stand for one codepoint above 0xFFFF.
    return 0x10000 + (high - 0xD800) * 0x400 + (low - 0xDC00)
end

local function decodeUnicodeEscape(reader)
    local start = reader.position
    local codepoint = readHex4(reader, start + 2)
    reader.position = start + 6
    if isHighSurrogate(codepoint) then
        codepoint = readLowSurrogate(reader, codepoint)
    elseif isLowSurrogate(codepoint) then
        fail(start, "lone surrogate")
    end
    return encodeUtf8(codepoint)
end

local function decodeEscape(reader)
    local start = reader.position
    local kind = reader.text:sub(start + 1, start + 1)
    if kind == "u" then
        return decodeUnicodeEscape(reader)
    end
    local character = SIMPLE_ESCAPES[kind]
    if not character then
        fail(start, "bad escape")
    end
    reader.position = start + 2
    return character
end

local function decodeString(reader)
    local start = reader.position
    local pieces = {}
    reader.position = start + 1
    while true do
        local stop = reader.text:find('["\\%c]', reader.position)
        if not stop then
            fail(start, "unterminated string")
        end
        append(pieces, reader.text:sub(reader.position, stop - 1))
        reader.position = stop
        local character = peek(reader)
        if character == '"' then
            reader.position = stop + 1
            return table.concat(pieces)
        elseif character == "\\" then
            append(pieces, decodeEscape(reader))
        elseif character:byte() == DEL then
            append(pieces, character)
            reader.position = stop + 1
        else
            fail(stop, "control character in string")
        end
    end
end

local function decodeNumber(reader)
    local text = reader.text
    local start = reader.position
    local _, last = text:find("^-?%d+", start)
    if not last then
        fail(start, "unexpected character")
    end
    local _, fractionEnd = text:find("^%.%d+", last + 1)
    last = fractionEnd or last
    local _, exponentEnd = text:find("^[eE][+-]?%d+", last + 1)
    last = exponentEnd or last
    reader.position = last + 1
    return tonumber(text:sub(start, last))
end

local decodeValue

local function readSeparator(reader, closer)
    skipWhitespace(reader)
    local character = peek(reader)
    if character == "," then
        reader.position = reader.position + 1
        skipWhitespace(reader)
        return false
    elseif character == closer then
        reader.position = reader.position + 1
        return true
    end
    fail(reader.position, "expected , or " .. closer)
end

local function decodeArray(reader, depth)
    local list = Json.Array({})
    reader.position = reader.position + 1
    skipWhitespace(reader)
    if peek(reader) == "]" then
        reader.position = reader.position + 1
        return list
    end
    repeat
        local value = decodeValue(reader, depth + 1)
        if value == nil then
            -- A nil would leave a hole in the list, so a null is kept as false.
            value = false
        end
        list[#list + 1] = value
    until readSeparator(reader, "]")
    return list
end

local function decodeObject(reader, depth)
    local object = {}
    reader.position = reader.position + 1
    skipWhitespace(reader)
    if peek(reader) == "}" then
        reader.position = reader.position + 1
        return object
    end
    repeat
        if peek(reader) ~= '"' then
            fail(reader.position, "expected a string key")
        end
        local key = decodeString(reader)
        skipWhitespace(reader)
        if peek(reader) ~= ":" then
            fail(reader.position, "expected :")
        end
        reader.position = reader.position + 1
        skipWhitespace(reader)
        object[key] = decodeValue(reader, depth + 1)
    until readSeparator(reader, "}")
    return object
end

decodeValue = function(reader, depth)
    if depth > MAX_DEPTH then
        fail(reader.position, "nested too deeply")
    end
    local character = peek(reader)
    if character == "{" then
        return decodeObject(reader, depth)
    elseif character == "[" then
        return decodeArray(reader, depth)
    elseif character == '"' then
        return decodeString(reader)
    elseif readWord(reader, "true") then
        return true
    elseif readWord(reader, "false") then
        return false
    elseif readWord(reader, "null") then
        return nil
    end
    return decodeNumber(reader)
end

local function decodeDocument(reader)
    skipWhitespace(reader)
    local value = decodeValue(reader, 1)
    skipWhitespace(reader)
    if reader.position <= #reader.text then
        fail(reader.position, "unexpected text after the value")
    end
    return value
end

function Json.Decode(text)
    if type(text) ~= "string" then
        return nil, "json: no text to decode"
    end
    local reader = { text = text, position = 1 }
    local ok, value = pcall(decodeDocument, reader)
    if not ok then
        return nil, tostring(value)
    end
    return value
end

return Json
