-- Error classification for the Bilibili gateway.
-- Internal failures throw `KIND <kind>`, `Gateway code <n>` or `HTTP <n>`;
-- entry.lua maps them once into `{ error = { code, httpStatus, reason } }`.
local M = {}

local TABLE = {
  auth        = { code = 40,  status = 401 },
  param       = { code = nil, status = 400 },
  forbidden   = { code = nil, status = 403 },
  notfound    = { code = nil, status = 404 },
  ratelimit   = { code = nil, status = 429 },
  -- 70 is a business/transient code outside 400..599 so the host does not
  -- read it as an HTTP status.
  transient   = { code = 70,  status = nil },
  unsupported = { code = 501, status = nil },
}

local RULES = {
  { kind = "auth",      codes = { -101, -2, 301, 302, 401 } },
  { kind = "ratelimit", codes = { -412, -509, 412, 429 } },
  { kind = "transient", codes = { -352, -799 } },
  { kind = "forbidden", codes = { -403, -10403, 403 } },
  { kind = "notfound",  codes = { -404, 62002, 62004, 404 } },
  { kind = "param",     codes = { -400, -40400, 400 } },
}

function M.throw(kind)
  error("KIND " .. tostring(kind), 0)
end

function M.kind_of_code(code)
  if code == nil then return nil end
  local value = tonumber(code)
  if value == nil then return nil end
  for index = 1, #RULES do
    local rule = RULES[index]
    for at = 1, #rule.codes do
      if rule.codes[at] == value then return rule.kind end
    end
  end
  return nil
end

function M.describe(kind)
  local entry = TABLE[kind]
  if entry == nil then entry = TABLE.transient end
  return entry.code, entry.status
end

local function number_after(message, marker)
  local start = string.find(message, marker, 1, true)
  if start == nil then return nil end
  local index = start + string.len(marker)
  local negative = false
  if string.sub(message, index, index) == "-" then negative = true; index = index + 1 end
  local digits = index
  while index <= string.len(message) do
    local byte = string.byte(message, index)
    if byte == nil or byte < 48 or byte > 57 then break end
    index = index + 1
  end
  if index == digits then return nil end
  local value = tonumber(string.sub(message, digits, index - 1))
  if value == nil then return nil end
  if negative then value = -value end
  return value
end

function M.kind_from(message)
  local reason = tostring(message)
  local at = string.find(reason, "KIND ", 1, true)
  if at ~= nil then
    local start = at + 5
    local finish = start
    while finish <= string.len(reason) do
      local byte = string.byte(reason, finish)
      if byte == nil or byte <= 32 then break end
      finish = finish + 1
    end
    local name = string.sub(reason, start, finish - 1)
    if TABLE[name] ~= nil then return name end
    return nil
  end
  local code = number_after(reason, "Gateway code ")
  if code == nil then code = number_after(reason, "HTTP ") end
  return M.kind_of_code(code)
end

return M
