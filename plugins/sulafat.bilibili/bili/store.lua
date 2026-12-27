-- Persisted session state for the Bilibili gateway.
-- Only the Cookie header and device id are persisted; account/QR state lives in
-- memory for the VM lifetime.
local M = {}

local COOKIE_KEY = "session_cookie"
local DEVICE_KEY = "device_buvid"

local cookie = host.storage_get(COOKIE_KEY)
if type(cookie) ~= "string" then cookie = "" end
-- A valid web session always carries SESSDATA. Any other stored value (for
-- example anonymous response cookies) is not a login session.
if cookie ~= "" and host.cookie_field(cookie, "SESSDATA") == nil then
  cookie = ""
  host.storage_set(COOKIE_KEY, nil)
end
local device = host.storage_get(DEVICE_KEY)
if type(device) ~= "string" then device = nil end
local qr_cookie = ""
local qr_url = ""
local resets = {}
local cache_clears = {}

M.user = nil
M.mid = 0

function M.cookie() return cookie end

function M.set_cookie(value)
  local next_value = type(value) == "string" and value or ""
  if next_value == cookie then return end
  cookie = next_value
  if next_value == "" then
    host.storage_set(COOKIE_KEY, nil)
  else
    host.storage_set(COOKIE_KEY, next_value)
  end
end

function M.device() return device end

function M.set_device(value)
  local next_value = type(value) == "string" and value or ""
  local stored = next_value == "" and nil or next_value
  if stored == device then return end
  device = stored
  host.storage_set(DEVICE_KEY, stored)
end

function M.qr_cookie() return qr_cookie end
function M.set_qr_cookie(value) qr_cookie = type(value) == "string" and value or "" end
function M.qr_url() return qr_url end
function M.set_qr_url(value) qr_url = type(value) == "string" and value or "" end

function M.field(name)
  if cookie == "" then return nil end
  local value = host.cookie_field(cookie, name)
  if value == nil or value == "" then return nil end
  return value
end

function M.csrf()
  return M.field("bili_jct") or M.field("csrf") or ""
end

function M.on_reset(callback) resets[#resets + 1] = callback end
function M.on_cache_clear(callback) cache_clears[#cache_clears + 1] = callback end

function M.clear_caches()
  for index = 1, #cache_clears do pcall(cache_clears[index]) end
end

function M.reset()
  M.user = nil
  M.mid = 0
  qr_url = ""
  for index = 1, #resets do pcall(resets[index]) end
end

return M
