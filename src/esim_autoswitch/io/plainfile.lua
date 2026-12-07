-- Plain-io helpers for the launcher, which has no injected file system of its own.
-- random_id(open) -> 24 lowercase hex digits | nil   12 bytes from /dev/urandom (open: io.open), read with an exact
--   byte count (never "*a": the device has no end). nil when the device will not open or gives fewer bytes.

local M = {}

M.BYTES = 12

function M.random_id(open)
  local okopen, f = pcall(open, "/dev/urandom", "rb")
  if not okopen or not f then
    return nil
  end
  local okread, b = pcall(f.read, f, M.BYTES)
  pcall(f.close, f)
  if not okread or type(b) ~= "string" or #b ~= M.BYTES then
    return nil
  end
  return (b:gsub(".", function(c)
    return string.format("%02x", c:byte())
  end))
end

return M
