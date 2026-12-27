-- Bilibili login: QR generate/poll, Cookie login, session and logout.
local http = require("bili.http")
local wbi = require("bili.wbi")
local store = require("bili.store")
local util = require("bili.util")
local errors = require("bili.errors")

local M = {}

local function profile_of(body)
  if type(body) ~= "table" then return nil end
  local data = type(body.data) == "table" and body.data or {}
  if data.isLogin == false or data.is_login == false then return nil end
  local mid = util.field(data, "mid", "uid")
  if mid == nil then return nil end
  local numeric = util.number(mid, 0)
  if numeric <= 0 then return nil end
  local name = util.text(util.field(data, "uname", "name", "nickname"))
  if name == "" then name = "B站用户" end
  local user = {
    id = tostring(numeric),
    name = name,
    avatarUrl = util.image(data.face),
    level = util.number(util.field(data.level_info, "current_level"), 0),
    vip = util.number(data.vipStatus, 0) == 1 or data.vip_status == 1,
  }
  return user, numeric
end

function M.session()
  if store.cookie() == "" then
    store.user = nil
    store.mid = 0
    return nil
  end
  local ok, body = pcall(http.get, "/x/web-interface/nav", nil, { allow = { 0, -101 } })
  if not ok then
    errors.throw("transient")
  end
  wbi.seed_from_nav(body)
  local user, mid = profile_of(body)
  if user == nil then errors.throw("auth") end
  store.user = user
  store.mid = mid or 0
  return user
end

function M.require_user()
  if store.user == nil then M.session() end
  if store.user == nil then errors.throw("auth") end
  return store.user
end

function M.login_cookie(value)
  local candidate = util.cookie_header(value)
  if candidate == "" then errors.throw("param") end
  local sess = host.cookie_field(candidate, "SESSDATA")
  local csrf = host.cookie_field(candidate, "bili_jct")
  if sess == nil or sess == "" or csrf == nil or csrf == "" then
    errors.throw("param")
  end
  local previous_cookie = store.cookie()
  local previous_user = store.user
  local previous_mid = store.mid
  store.set_cookie(candidate)
  store.user = nil
  local ok, user = pcall(M.session)
  if not ok then
    store.set_cookie(previous_cookie)
    store.user = previous_user
    store.mid = previous_mid
    local kind = tostring(user)
    if string.find(kind, "KIND auth", 1, true) ~= nil then errors.throw("auth") end
    errors.throw("transient")
  end
  if user == nil then
    store.set_cookie(previous_cookie)
    store.user = previous_user
    store.mid = previous_mid
    errors.throw("auth")
  end
  store.reset()
  return user
end

function M.qr_key()
  store.set_qr_cookie("")
  store.set_qr_url("")
  local body = http.get("/x/passport-login/web/qrcode/generate", nil, { base = http.PASSPORT, qr = true })
  local data = type(body.data) == "table" and body.data or {}
  local key = util.text(data.qrcode_key)
  if key == "" then errors.throw("param") end
  store.set_qr_url(util.text(data.url))
  return key
end

function M.qr_url(key)
  local value = util.text(key)
  if value == "" then return "" end
  -- Fill in from=main_web like the official web login page; the API's default
  -- URL has an empty from= which the mobile app rejects.
  return "https://account.bilibili.com/h5/account-h5/auth/scan-web?navhide=1&callback=close&qrcode_key=" ..
         host.url_encode(value) .. "&from=main_web"
end

-- Bilibili poll codes -> Lazer/Sulafat status: 800 expired / 801 waiting /
-- 802 scanned / 803 signed in.
function M.qr_check(key)
  local value = util.text(key)
  if value == "" then return 801 end
  local body = http.get("/x/passport-login/web/qrcode/poll",
                        { qrcode_key = value },
                        { base = http.PASSPORT, qr = true, allow = { 0, 86038, 86090, 86101 } })
  local data = type(body.data) == "table" and body.data or {}
  local code = util.number(data.code, 86101)
  if code == 86038 then
    store.set_qr_cookie("")
    return 800
  elseif code == 86101 then
    return 801
  elseif code == 86090 then
    return 802
  end
  local qr = store.qr_cookie()
  if qr == "" or host.cookie_field(qr, "SESSDATA") == nil then
    store.set_qr_cookie("")
    return 800
  end
  -- qr_check runs inside QR polling; after a 803 the host asks session().
  store.set_cookie(qr)
  store.set_qr_cookie("")
  store.reset()
  local ok = pcall(M.session)
  if not ok then return 800 end
  return 803
end

function M.logout()
  store.set_cookie("")
  store.set_qr_cookie("")
  store.set_qr_url("")
  store.set_device("")
  store.reset()
  return true
end

return M
