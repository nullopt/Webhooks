local Json = {}

local ARRAY = {}
local ARRAY_MT = { __jsonarray = ARRAY }
Json.null = setmetatable({}, { __tostring = function() return "null" end })

local MAX_DEPTH = 64

function Json.Array(list)
    return setmetatable(list or {}, ARRAY_MT)
end

local function isMarked(t)
    local mt = getmetatable(t)
    return mt ~= nil and mt.__jsonarray == ARRAY
end

local ESCAPES = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

local function encodeString(s)
    return '"' .. s:gsub('[%c"\\]', function(c)
        if c:byte() == 127 then return nil end      -- DEL passes through
        return ESCAPES[c] or string.format("\\u%04X", c:byte())
    end) .. '"'
end

local function encodeNumber(v)
    if v ~= v or v == math.huge or v == -math.huge then
        error("json: cannot encode NaN or infinity", 0)
    end
    if v == math.floor(v) then
        if v == 0 then return "0" end
        return string.format("%.0f", v)
    end
    return string.format("%.14g", v)
end

local encodeValue

local function encodeTable(t, parts, depth)
    if depth > MAX_DEPTH then error("json: nested too deeply", 0) end
    if t[1] ~= nil or isMarked(t) then
        for k in pairs(t) do
            if type(k) ~= "number" then error("json: table has both array items and key " .. tostring(k), 0) end
        end
        local n = #t
        parts[#parts + 1] = "["
        for i = 1, n do
            if i > 1 then parts[#parts + 1] = "," end
            encodeValue(t[i], parts, depth + 1)
        end
        parts[#parts + 1] = "]"
        return
    end
    local keys = {}
    for k in pairs(t) do
        if type(k) ~= "string" then error("json: object key must be a string, got " .. type(k), 0) end
        keys[#keys + 1] = k
    end
    table.sort(keys)
    parts[#parts + 1] = "{"
    for i, k in ipairs(keys) do
        if i > 1 then parts[#parts + 1] = "," end
        parts[#parts + 1] = encodeString(k)
        parts[#parts + 1] = ":"
        encodeValue(t[k], parts, depth + 1)
    end
    parts[#parts + 1] = "}"
end

encodeValue = function(v, parts, depth)
    local kind = type(v)
    if v == Json.null then
        parts[#parts + 1] = "null"
    elseif kind == "string" then
        parts[#parts + 1] = encodeString(v)
    elseif kind == "number" then
        parts[#parts + 1] = encodeNumber(v)
    elseif kind == "boolean" then
        parts[#parts + 1] = v and "true" or "false"
    elseif kind == "table" then
        encodeTable(v, parts, depth)
    else
        error("json: cannot encode a " .. kind, 0)
    end
end

function Json.Encode(value)
    local parts = {}
    encodeValue(value, parts, 1)
    return table.concat(parts)
end

local function fail(text, pos, what)
    error(string.format("json: %s at position %d", what, pos), 0)
end

local function skip(text, pos)
    return text:find("[^ \t\r\n]", pos) or (#text + 1)
end

local function utf8(cp)
    if cp < 0x80 then return string.char(cp) end
    if cp < 0x800 then
        return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + cp % 0x40)
    end
    if cp < 0x10000 then
        return string.char(0xE0 + math.floor(cp / 0x1000), 0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
    end
    return string.char(0xF0 + math.floor(cp / 0x40000), 0x80 + math.floor(cp / 0x1000) % 0x40,
        0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
end

local SIMPLE = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }

local function hex4(text, pos)
    local h = text:match("^%x%x%x%x", pos)
    if not h then fail(text, pos, "bad \\u escape") end
    return tonumber(h, 16)
end

local function decodeString(text, pos)
    local out = {}
    local i = pos + 1
    while true do
        local j = text:find('["\\%c]', i)
        if not j then fail(text, pos, "unterminated string") end
        if j > i then out[#out + 1] = text:sub(i, j - 1) end
        local c = text:sub(j, j)
        if c == '"' then
            return table.concat(out), j + 1
        elseif c == "\\" then
            local e = text:sub(j + 1, j + 1)
            if e == "u" then
                local cp = hex4(text, j + 2)
                i = j + 6
                if cp >= 0xD800 and cp <= 0xDBFF then
                    if text:sub(i, i + 1) ~= "\\u" then fail(text, i, "lone surrogate") end
                    local lo = hex4(text, i + 2)
                    if lo < 0xDC00 or lo > 0xDFFF then fail(text, i, "bad surrogate pair") end
                    cp = 0x10000 + (cp - 0xD800) * 0x400 + (lo - 0xDC00)
                    i = i + 6
                elseif cp >= 0xDC00 and cp <= 0xDFFF then
                    fail(text, j, "lone surrogate")
                end
                out[#out + 1] = utf8(cp)
            elseif SIMPLE[e] then
                out[#out + 1] = SIMPLE[e]
                i = j + 2
            else
                fail(text, j, "bad escape")
            end
        elseif c:byte() == 127 then
            out[#out + 1] = c
            i = j + 1
        else
            fail(text, j, "control character in string")
        end
    end
end

local decodeValue

local function decodeArray(text, pos, depth)
    local list = Json.Array({})
    local n = 0
    pos = skip(text, pos + 1)
    if text:sub(pos, pos) == "]" then return list, pos + 1 end
    while true do
        local v
        v, pos = decodeValue(text, pos, depth + 1)
        n = n + 1
        if v == nil then v = false end      -- null keeps its slot
        list[n] = v
        pos = skip(text, pos)
        local c = text:sub(pos, pos)
        if c == "," then
            pos = skip(text, pos + 1)
        elseif c == "]" then
            return list, pos + 1
        else
            fail(text, pos, "expected , or ]")
        end
    end
end

local function decodeObject(text, pos, depth)
    local obj = {}
    pos = skip(text, pos + 1)
    if text:sub(pos, pos) == "}" then return obj, pos + 1 end
    while true do
        if text:sub(pos, pos) ~= '"' then fail(text, pos, "expected a string key") end
        local key
        key, pos = decodeString(text, pos)
        pos = skip(text, pos)
        if text:sub(pos, pos) ~= ":" then fail(text, pos, "expected :") end
        local v
        v, pos = decodeValue(text, skip(text, pos + 1), depth + 1)
        obj[key] = v                         -- null (nil) leaves the key out
        pos = skip(text, pos)
        local c = text:sub(pos, pos)
        if c == "," then
            pos = skip(text, pos + 1)
        elseif c == "}" then
            return obj, pos + 1
        else
            fail(text, pos, "expected , or }")
        end
    end
end

decodeValue = function(text, pos, depth)
    if depth > MAX_DEPTH then fail(text, pos, "nested too deeply") end
    local c = text:sub(pos, pos)
    if c == "{" then return decodeObject(text, pos, depth)
    elseif c == "[" then return decodeArray(text, pos, depth)
    elseif c == '"' then return decodeString(text, pos)
    elseif text:sub(pos, pos + 3) == "true" then return true, pos + 4
    elseif text:sub(pos, pos + 4) == "false" then return false, pos + 5
    elseif text:sub(pos, pos + 3) == "null" then return nil, pos + 4
    end
    local _, e = text:find("^-?%d+", pos)
    if e then
        local _, e2 = text:find("^%.%d+", e + 1)
        e = e2 or e
        local _, e3 = text:find("^[eE][+-]?%d+", e + 1)
        e = e3 or e
        return tonumber(text:sub(pos, e)), e + 1
    end
    fail(text, pos, "unexpected character")
end

function Json.Decode(text)
    if type(text) ~= "string" then return nil, "json: no text to decode" end
    local ok, v, pos = pcall(function()
        local value, p = decodeValue(text, skip(text, 1), 1)
        p = skip(text, p)
        if p <= #text then fail(text, p, "unexpected text after the value") end
        return value, p
    end)
    if not ok then return nil, tostring(v) end
    return v
end

return Json
