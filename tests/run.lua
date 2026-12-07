-- Dependency-free test runner for Lua 5.1, LuaJIT and later.
-- Usage: lua tests/run.lua tests/a_test.lua tests/b_test.lua ...
-- Each file returns { ["test name"] = function(t) ... end }.
-- t.eq(actual, expected, msg) compares tables deeply; t.ok(v, msg); t.raises(fn, msg) returns the error.

local function sorted_keys(tbl)
  local keys = {}
  for k in pairs(tbl) do
    keys[#keys + 1] = k
  end
  table.sort(keys, function(a, b)
    local ta, tb = type(a), type(b)
    if ta ~= tb then
      return ta < tb
    end
    if ta == "number" or ta == "string" then
      return a < b
    end
    return tostring(a) < tostring(b)
  end)
  return keys
end

local function show(v, depth)
  local tv = type(v)
  if tv == "string" then
    return string.format("%q", v)
  end
  if tv == "number" then
    if v == math.floor(v) and v > -2 ^ 53 and v < 2 ^ 53 then
      return string.format("%.0f", v)
    end
    return string.format("%.17g", v)
  end
  if tv ~= "table" then
    return tostring(v)
  end
  depth = depth or 0
  if depth > 4 then
    return "{...}"
  end
  local parts = {}
  for _, k in ipairs(sorted_keys(v)) do
    parts[#parts + 1] = "[" .. show(k, depth + 1) .. "]=" .. show(v[k], depth + 1)
  end
  return "{" .. table.concat(parts, ", ") .. "}"
end

local function deep_eq(a, b)
  if a == b then
    return true
  end
  if type(a) ~= "table" or type(b) ~= "table" then
    return false
  end
  for k, va in pairs(a) do
    if not deep_eq(va, b[k]) then
      return false
    end
  end
  for k in pairs(b) do
    if a[k] == nil then
      return false
    end
  end
  return true
end

local function prefix(msg)
  if msg == nil then
    return ""
  end
  return tostring(msg) .. ": "
end

local t = {}

function t.eq(actual, expected, msg)
  if not deep_eq(actual, expected) then
    error(prefix(msg) .. "expected " .. show(expected) .. ", got " .. show(actual), 2)
  end
end

function t.ok(v, msg)
  if not v then
    error(prefix(msg) .. "expected a true value, got " .. show(v), 2)
  end
end

function t.raises(fn, msg)
  local ok, err = pcall(fn)
  if ok then
    error(prefix(msg) .. "expected an error, none raised", 2)
  end
  return err
end

local passed, failed = 0, 0

local function fail(file, name, err)
  failed = failed + 1
  print("FAIL " .. file .. " :: " .. name .. " :: " .. tostring(err))
end

local function run_file(file)
  local loaded, suite = pcall(dofile, file)
  if not loaded then
    fail(file, "(load)", suite)
    return
  end
  if type(suite) ~= "table" then
    fail(file, "(load)", "file must return a table of tests, got " .. type(suite))
    return
  end
  for _, name in ipairs(sorted_keys(suite)) do
    local fn = suite[name]
    if type(fn) ~= "function" then
      fail(file, tostring(name), "test is not a function")
    else
      local ok, err = pcall(fn, t)
      if ok then
        passed = passed + 1
      else
        fail(file, tostring(name), err)
      end
    end
  end
end

local files = arg or {}
if #files == 0 then
  print("FAILED: no test files given")
  os.exit(1)
end
for i = 1, #files do
  run_file(files[i])
end

if failed == 0 and passed > 0 then
  print("ok: " .. passed .. " passed, 0 failed")
  os.exit(0)
end
print("FAILED: " .. passed .. " passed, " .. failed .. " failed")
os.exit(1)
