-- Paged listing for remote endpoints whose pages may be shorter than `cap`.
local util = require("bili.util")

local M = {}

local cursors = {}
local order = {}
local MAX_CURSORS = 24
local MIN_PAGES = 64
local PLAINTEXT_BUDGET = 32
local SIGNED_BUDGET = 12
local REQUEST_BUDGET = PLAINTEXT_BUDGET
local SEEK_MIN_PAGES = 3

local function drop_oldest()
  while #order > MAX_CURSORS do
    local oldest = table.remove(order, 1)
    cursors[oldest] = nil
  end
end

local function cursor_for(key)
  local cursor = cursors[key]
  if cursor == nil then
    cursor = { pages = {}, complete = false, count = 0, total = nil, proven = 0 }
    cursors[key] = cursor
    order[#order + 1] = key
    drop_oldest()
  end
  return cursor
end

function M.reset(key)
  if key == nil then
    cursors = {}
    order = {}
    return
  end
  cursors[key] = nil
  for index = #order, 1, -1 do
    if order[index] == key then table.remove(order, index) end
  end
end

local function ceil_div(a, b)
  if b < 1 then return 0 end
  local q = math.floor(a / b)
  if q * b < a then q = q + 1 end
  return q
end

local function signature(row)
  if type(row) ~= "table" then return "" end
  local pk = row.bvid or row.rpid or row.id or row.mid or row.media_id
  if pk ~= nil and (type(pk) == "string" or type(pk) == "number") then
    return "pk=" .. util.text(pk)
  end
  local keys = {}
  for key, value in pairs(row) do
    local kind = type(value)
    if kind == "string" or kind == "number" then keys[#keys + 1] = tostring(key) end
  end
  table.sort(keys)
  local parts = {}
  for index = 1, #keys do
    if index > 8 then break end
    parts[#parts + 1] = keys[index] .. "=" .. util.text(row[keys[index]])
  end
  return table.concat(parts, "&")
end

function M.hops(offset, limit, cap)
  local span = ceil_div(util.number(offset, 0), cap) + ceil_div(util.number(limit, 20), cap) + 1
  if span < 2 then span = 2 end
  return span
end

local function page_ceiling(hops)
  local value = util.number(hops, 0) + 2
  if value < MIN_PAGES then return MIN_PAGES end
  return value
end

function M.walk(key, load, limit, offset, max_hops, total, opts)
  local out = {}
  local cursor = cursor_for(key)
  local want = util.number(limit, 20)
  if want < 1 then want = 20 end
  local skip = util.number(offset, 0)
  if skip < 0 then skip = 0 end
  if total ~= nil then cursor.total = util.opt_number(total) end

  if cursor.total ~= nil and skip >= cursor.total then return out, 0, false end
  if cursor.complete and skip >= cursor.proven then return out, 0, false end

  local cap = util.number((opts or {}).cap, 0)
  local strict = (opts or {}).strict_seek == true
  local budget = util.number((opts or {}).budget, REQUEST_BUDGET)
  if budget < 1 then budget = REQUEST_BUDGET end

  local hops = 0
  local truncated = false
  local pn = 1
  local consumed = 0

  if strict and cap > 0 and skip > 0 then
    local target = math.floor(skip / cap) + 1
    if target > SEEK_MIN_PAGES and cursor.pages[target] == nil then
      pn = target
      consumed = (target - 1) * cap
    end
  end

  local ceiling = page_ceiling(max_hops)

  while #out < want do
    local located = false
    while true do
      local rows = cursor.pages[pn]
      local page_total = nil
      if rows == nil then
        if hops >= max_hops or hops >= budget or pn > ceiling then
          truncated = true
          break
        end
        local loaded, reported = load(pn)
        rows = util.list(loaded)
        page_total = reported
        cursor.pages[pn] = rows
        hops = hops + 1
      end
      local n = #rows
      if n == 0 then
        cursor.complete = true
        cursor.count = consumed
        break
      end
      if page_total ~= nil then
        local reported = util.opt_number(page_total)
        if reported ~= nil and reported > 0 then
          cursor.total = reported
          cursor.count = reported
        end
      end
      if consumed + n > cursor.proven then cursor.proven = consumed + n end
      if pn > 1 then
        local previous = cursor.pages[pn - 1]
        if previous ~= nil and #previous == n and signature(previous[1]) == signature(rows[1]) then
          cursor.complete = true
          cursor.count = consumed
          break
        end
      end
      if consumed + n > skip then located = true break end
      consumed = consumed + n
      pn = pn + 1
    end
    if not located then break end

    local rows = cursor.pages[pn]
    local n = #rows
    local index = skip - consumed + 1
    while index <= n and #out < want do
      out[#out + 1] = rows[index]
      index = index + 1
    end
    consumed = consumed + n
    skip = consumed
    pn = pn + 1
    if cursor.total ~= nil and skip >= cursor.total then break end
  end

  return out, hops, truncated
end

function M.slice(rows, limit, offset)
  local out = {}
  local source = util.list(rows)
  local count = #source
  local want = util.number(limit, 20)
  if want < 1 then want = 20 end
  local skip = util.number(offset, 0)
  if skip < 0 then skip = 0 end
  local index = skip + 1
  local last = skip + want
  if last > count then last = count end
  while index <= last do
    out[#out + 1] = source[index]
    index = index + 1
  end
  return out
end

M.PLAINTEXT_BUDGET = PLAINTEXT_BUDGET
M.SIGNED_BUDGET = SIGNED_BUDGET

return M
