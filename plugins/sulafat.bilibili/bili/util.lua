-- Pure helpers for the Bilibili gateway (Luau byte strings).
local M = {}

local sfind = string.find
local sgsub = string.gsub
local ssub = string.sub
local sbyte = string.byte
local slen = string.len
local mfloor = math.floor
local tconcat = table.concat

function M.text(value)
  if value == nil then return "" end
  local kind = type(value)
  if kind == "string" then return value end
  if kind == "number" then
    local f = mfloor(value)
    if f == value then return tostring(f) end
    return tostring(value)
  end
  if kind == "boolean" then return value and "true" or "false" end
  return ""
end

function M.number(value, fallback)
  local kind = type(value)
  if kind == "number" then return mfloor(value) end
  local result = fallback
  if result == nil then result = 0 end
  if kind ~= "string" then return result end
  local parsed = tonumber(value)
  if parsed == nil then return result end
  return mfloor(parsed)
end

function M.opt_number(value)
  if value == nil then return nil end
  local kind = type(value)
  if kind == "number" then return mfloor(value) end
  if kind ~= "string" then return nil end
  local parsed = tonumber(value)
  if parsed == nil then return nil end
  return mfloor(parsed)
end

function M.list(value)
  if type(value) == "table" then return value end
  return {}
end

function M.field(value, ...)
  if type(value) ~= "table" then return nil end
  local count = select("#", ...)
  for index = 1, count do
    local key = select(index, ...)
    local item = value[key]
    if item ~= nil then return item end
  end
  return nil
end

function M.trim(value)
  local source = type(value) == "string" and value or M.text(value)
  local b1 = sbyte(source, 1)
  if b1 == nil then return "" end
  local last = slen(source)
  local b2 = sbyte(source, last)
  if b1 > 32 and b2 > 32 then return source end
  local first = 1
  while first <= last and sbyte(source, first) <= 32 do first = first + 1 end
  while last >= first and sbyte(source, last) <= 32 do last = last - 1 end
  if first > last then return "" end
  return ssub(source, first, last)
end

-- `//i0.hdslb.com/x.jpg` and `http://...` -> `https://...`.
function M.https(value)
  if type(value) ~= "string" then return nil end
  local url = M.trim(value)
  if url == "" then return nil end
  local b1 = sbyte(url, 1)
  if b1 == 47 and sbyte(url, 2) == 47 then return "https:" .. url end
  if b1 == 104 and ssub(url, 1, 7) == "http://" then return "https://" .. ssub(url, 8) end
  if ssub(url, 1, 8) ~= "https://" then return nil end
  return url
end

function M.image(value)
  return M.https(value)
end

-- Search titles embed `<em class="keyword">…</em>` and HTML entities.
function M.clean_title(value)
  local source = type(value) == "string" and value or M.text(value)
  local has_tag = sfind(source, "<", 1, true) ~= nil
  local has_ent = sfind(source, "&", 1, true) ~= nil
  if not has_tag and not has_ent then
    return M.trim(source)
  end
  local cleaned = source
  if has_tag then
    cleaned = sgsub(cleaned, "<[^>]*>", "")
    local stray = sfind(cleaned, "<", 1, true)
    if stray ~= nil then cleaned = ssub(cleaned, 1, stray - 1) end
  end
  if has_ent then
    cleaned = sgsub(cleaned, "&amp;", "&")
    cleaned = sgsub(cleaned, "&lt;", "<")
    cleaned = sgsub(cleaned, "&gt;", ">")
    cleaned = sgsub(cleaned, "&quot;", "\"")
    cleaned = sgsub(cleaned, "&#39;", "'")
  end
  return M.trim(cleaned)
end

local DAY_MS = 86400000

-- "4:19" / "1:02:03" / seconds number -> milliseconds.
function M.parse_duration(value)
  local kind = type(value)
  if kind == "number" then
    local ms = mfloor(value * 1000)
    if ms > DAY_MS then ms = DAY_MS end
    return ms
  end
  if kind ~= "string" or value == "" then return 0 end
  local c1 = sfind(value, ":", 1, true)
  if c1 == nil then
    local n = tonumber(value)
    if n == nil or n < 0 then return 0 end
    local ms = mfloor(n * 1000)
    if ms > DAY_MS then ms = DAY_MS end
    return ms
  end
  local total = 0
  local start = 1
  while true do
    local colon = sfind(value, ":", start, true)
    local part = colon == nil and ssub(value, start) or ssub(value, start, colon - 1)
    local piece = tonumber(part)
    if piece == nil or piece < 0 then piece = 0 end
    total = total * 60 + piece
    if colon == nil then break end
    start = colon + 1
  end
  local ms = mfloor(total * 1000)
  if ms > DAY_MS then ms = DAY_MS end
  return ms
end

function M.map_rows(values, mapper)
  local out = {}
  local source = M.list(values)
  for index = 1, #source do
    local mapped = mapper(source[index])
    if mapped ~= nil then out[#out + 1] = mapped end
  end
  return out
end

function M.split_lines(value)
  local out = {}
  local source = M.text(value)
  local start = 1
  local length = slen(source)
  for index = 1, length do
    local byte = sbyte(source, index)
    if byte == 10 or byte == 13 then
      local line = ssub(source, start, index - 1)
      if line ~= "" then out[#out + 1] = line end
      start = index + 1
    end
  end
  if start <= length then
    local line = ssub(source, start)
    if line ~= "" then out[#out + 1] = line end
  end
  return out
end

local function strip_header_name(line)
  local trimmed = M.trim(line)
  local lower = string.lower(trimmed)
  if ssub(lower, 1, 11) == "set-cookie:" then
    return ssub(trimmed, 12)
  end
  if ssub(lower, 1, 7) == "cookie:" then
    return ssub(trimmed, 8)
  end
  return trimmed
end

function M.cookie_header(value)
  local raw = M.text(value)
  if raw == "" then return "" end
  local lines = M.split_lines(raw)
  for index = 1, #lines do lines[index] = strip_header_name(lines[index]) end
  local compact = host.cookie_compact(tconcat(lines, "; "))
  if compact == nil then return "" end
  return compact
end

function M.join(parts, separator)
  return tconcat(parts, separator or ",")
end

return M
