-- Track identity for multi-part videos: `BV1xx411c7mD` (whole video, first
-- part) or `BV1xx411c7mD:1001` (one exact part).
local util = require("bili.util")
local errors = require("bili.errors")

local M = {}

local BVID_LENGTH = 12
local slen = string.len
local ssub = string.sub
local sbyte = string.byte
local sfind = string.find

local function valid_bvid(value)
  if slen(value) ~= BVID_LENGTH then return false end
  if ssub(value, 1, 2) ~= "BV" then return false end
  local bytes = { sbyte(value, 3, BVID_LENGTH) }
  for index = 1, 10 do
    local byte = bytes[index]
    local ok = (byte >= 48 and byte <= 57) or
               (byte >= 65 and byte <= 90) or
               (byte >= 97 and byte <= 122)
    if not ok then return false end
  end
  return true
end

local function valid_cid(value)
  local n = slen(value)
  if n == 0 then return false end
  local bytes = { sbyte(value, 1, n) }
  for index = 1, n do
    local byte = bytes[index]
    if byte < 48 or byte > 57 then return false end
  end
  return true
end

function M.parse(value)
  local text = util.trim(util.text(value))
  if text == "" then errors.throw("param") end
  local colon = sfind(text, ":", 1, true)
  local bvid, cid
  if colon == nil then
    bvid = text
    cid = ""
  else
    bvid = util.trim(ssub(text, 1, colon - 1))
    cid = util.trim(ssub(text, colon + 1))
  end
  if not valid_bvid(bvid) then errors.throw("param") end
  if colon ~= nil and not valid_cid(cid) then errors.throw("param") end
  return bvid, cid
end

function M.format(bvid, cid)
  local base = util.text(bvid)
  local part = util.text(cid)
  if part == "" then return base end
  return base .. ":" .. part
end

return M
