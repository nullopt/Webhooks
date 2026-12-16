package.path = "src/?.lua;tests/?.lua;" .. package.path

local FILES = { "test_json", "test_main", "test_requesthandler" }
local LIBRARY_MODULES = { "json", "requesthandler" }
local passed = 0
local failed = 0

if arg and arg[1] then
    FILES = { arg[1] }
end

local function clearLibraryModules()
    for _, name in ipairs(LIBRARY_MODULES) do
        package.loaded[name] = nil
    end
end

local function runFile(file)
    clearLibraryModules()
    package.loaded[file] = nil
    local loaded, suite = pcall(require, file)
    if not loaded then
        failed = failed + 1
        print("FAIL " .. file .. " (load): " .. tostring(suite))
        return
    end
    local names = {}
    for name in pairs(suite) do
        names[#names + 1] = name
    end
    table.sort(names)
    for _, name in ipairs(names) do
        local ok, err = pcall(suite[name])
        if ok then
            passed = passed + 1
            print("PASS " .. file .. "." .. name)
        else
            failed = failed + 1
            print("FAIL " .. file .. "." .. name .. ": " .. tostring(err))
        end
    end
end

for _, file in ipairs(FILES) do
    runFile(file)
end

print(string.format("%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
