-- Fakes shared by the io adapter suites. Not a suite itself (the runner loads tests/*_test.lua only).
-- The Mac has no cjson, so F.json is a small codec that behaves like cjson.safe where the adapters care:
-- decode returns nil on bad input, JSON null decodes to a non-nil, non-table value (F.NULL), and encode sorts
-- object keys so tests can compare output.

local F = {}

-- Fake ICCIDs only.
F.SEED = "89000000000000000000"
F.A = "89000000000000000011"
F.B = "89000000000000000022"
F.C = "89000000000000000033"
F.D = "89000000000000000044"

F.HOSTILE = "x'; rm -rf /; '"

F.NULL = newproxy and newproxy(false) or function() end

local function is_array(t)
  local n = 0
  for _ in pairs(t) do
    n = n + 1
  end
  for i = 1, n do
    if t[i] == nil then
      return false
    end
  end
  return n > 0, n
end

local ESC = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

local function encode(v)
  local tv = type(v)
  if tv == "string" then
    return '"' .. v:gsub('[%c"\\]', function(c)
      return ESC[c] or string.format("\\u%04x", c:byte())
    end) .. '"'
  elseif tv == "number" then
    if v ~= v or v == math.huge or v == -math.huge then
      error("cannot encode a non-finite number")
    end
    if v == math.floor(v) and math.abs(v) < 2 ^ 53 then
      return string.format("%.0f", v)
    end
    return string.format("%.14g", v)
  elseif tv == "boolean" then
    return tostring(v)
  elseif v == F.NULL then
    return "null"
  elseif tv == "table" then
    local arr, n = is_array(v)
    local parts = {}
    if arr then
      for i = 1, n do
        parts[i] = encode(v[i])
      end
      return "[" .. table.concat(parts, ",") .. "]"
    end
    local keys = {}
    for k in pairs(v) do
      if type(k) ~= "string" then
        error("cannot encode a non-string key")
      end
      keys[#keys + 1] = k
    end
    table.sort(keys)
    for i, k in ipairs(keys) do
      parts[i] = encode(k) .. ":" .. encode(v[k])
    end
    return "{" .. table.concat(parts, ",") .. "}"
  end
  error("cannot encode a " .. tv)
end

-- Recursive descent over s from position i. Returns value, next position; errors on bad input.
local decode_at

local function skip(s, i)
  return s:find("[^ \t\r\n]", i) or #s + 1
end

local function decode_string(s, i)
  local out, j = {}, i + 1
  while true do
    local c = s:sub(j, j)
    if c == "" then
      error("unterminated string")
    elseif c == '"' then
      return table.concat(out), j + 1
    elseif c == "\\" then
      local e = s:sub(j + 1, j + 1)
      local map = { n = "\n", r = "\r", t = "\t", ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f" }
      if map[e] then
        out[#out + 1], j = map[e], j + 2
      elseif e == "u" then
        out[#out + 1], j = string.char(tonumber(s:sub(j + 2, j + 5), 16) % 256), j + 6
      else
        error("bad escape")
      end
    else
      out[#out + 1], j = c, j + 1
    end
  end
end

local function decode_list(s, i, close, item)
  local j = skip(s, i + 1)
  if s:sub(j, j) == close then
    return j + 1
  end
  while true do
    j = item(j)
    j = skip(s, j)
    local c = s:sub(j, j)
    if c == close then
      return j + 1
    elseif c ~= "," then
      error("expected , or " .. close)
    end
    j = skip(s, j + 1)
  end
end

decode_at = function(s, i)
  i = skip(s, i)
  local c = s:sub(i, i)
  if c == "{" then
    local obj = {}
    local j = decode_list(s, i, "}", function(j)
      if s:sub(j, j) ~= '"' then
        error("expected a key")
      end
      local k
      k, j = decode_string(s, j)
      j = skip(s, j)
      if s:sub(j, j) ~= ":" then
        error("expected :")
      end
      obj[k], j = decode_at(s, j + 1)
      return j
    end)
    return obj, j
  elseif c == "[" then
    local arr = {}
    local j = decode_list(s, i, "]", function(j)
      arr[#arr + 1], j = decode_at(s, j)
      return j
    end)
    return arr, j
  elseif c == '"' then
    return decode_string(s, i)
  end
  for word, value in pairs({ ["true"] = true, ["false"] = false, null = F.NULL }) do
    if s:sub(i, i + #word - 1) == word then
      return value, i + #word
    end
  end
  local num = s:match("^-?%d+%.?%d*[eE]?[-+]?%d*", i)
  if num and num ~= "" and tonumber(num) then
    return tonumber(num), i + #num
  end
  error("unexpected input at " .. i)
end

F.json = {
  encode = function(v)
    local ok, out = pcall(encode, v)
    if ok then
      return out
    end
    return nil, out
  end,
  decode = function(s)
    if type(s) ~= "string" then
      return nil
    end
    local ok, v, j = pcall(decode_at, s, 1)
    if not ok or skip(s, j) <= #s then
      return nil
    end
    return v
  end,
}

-- A fake deps.run. replies maps a Lua pattern (matched against the command) to a reply table or a function
-- cmd -> reply; the first matching entry in order wins. Unmatched: {rc=nil, out=""}. calls records every call.
function F.runner(replies)
  local calls = {}
  local function run(cmd, timeout_s)
    calls[#calls + 1] = { cmd = cmd, timeout = timeout_s }
    for _, entry in ipairs(replies or {}) do
      if cmd:find(entry[1]) then
        local r = entry[2]
        if type(r) == "function" then
          return r(cmd)
        end
        return r
      end
    end
    return { rc = nil, out = "" }
  end
  return run, calls
end

-- A fake file system: files maps path -> content. Returns read_file, write_file, write_private, rename, remove,
-- link, mtime, list, sync_dir and the table. fail maps an operation name ("write", "rename", "link", "sync_dir") to true to make it
-- fail. fs.log lists the writes, renames, links, removes and directory syncs in order. fs.mtimes: path -> epoch.
-- fs.private[path]: the file there was written by write_private; a rename takes it along.
function F.fs(files, fail)
  files, fail = files or {}, fail or {}
  local fs = { files = files, log = {}, mtimes = {}, private = {} }
  function fs.read_file(path)
    return files[path]
  end
  function fs.write_file(path, data)
    if fail.write then
      return false, "write failed"
    end
    fs.log[#fs.log + 1] = "write:" .. path
    files[path], fs.private[path] = data, nil
    return true
  end
  function fs.write_private(path, data)
    local ok, err = fs.write_file(path, data)
    fs.private[path] = ok or nil
    return ok, err
  end
  function fs.rename(a, b)
    if fail.rename or files[a] == nil then
      return false, "rename failed"
    end
    files[b], files[a] = files[a], nil
    fs.private[b], fs.private[a] = fs.private[a], nil
    fs.log[#fs.log + 1] = "rename:" .. b
    return true
  end
  function fs.sync_dir(dir)
    fs.log[#fs.log + 1] = "sync_dir:" .. dir
    if fail.sync_dir then
      return false, "I/O error"
    end
    return true
  end
  function fs.remove(path)
    if files[path] ~= nil then
      fs.log[#fs.log + 1] = "remove:" .. path
    end
    files[path] = nil
  end
  -- A hard link: fails with exists = true when dst is there.
  function fs.link(src, dst)
    if files[dst] ~= nil then
      return false, dst .. ": File exists", true
    end
    if fail.link or files[src] == nil then
      return false, "link failed"
    end
    files[dst] = files[src]
    fs.log[#fs.log + 1] = "link:" .. dst
    return true
  end
  function fs.mtime(path)
    return fs.mtimes[path]
  end
  -- The names of the files directly in dir; fail.list makes it fail.
  function fs.list(dir)
    if fail.list then
      return nil, "cannot open " .. dir
    end
    local names = {}
    for path in pairs(files) do
      local name = path:sub(1, #dir + 1) == dir .. "/" and path:sub(#dir + 2) or nil
      if name and not name:find("/") then
        names[#names + 1] = name
      end
    end
    table.sort(names)
    return names
  end
  return fs
end

return F
