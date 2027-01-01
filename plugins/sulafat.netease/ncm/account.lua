-- Account session, login flows (cookie/password/captcha/QR) and membership.

local config = require("ncm.config")
local model = require("ncm.model")
local store = require("ncm.store")
local wire = require("ncm.wire")

local M = {}

local function is_auth_message(message)
    local text = tostring(message)
    if text:find("HTTP 401", 1, true) ~= nil then
        return true
    end
    local code = text:match("Gateway code (%-?%d+)")
    if code ~= nil then
        local value = tonumber(code)
        return value == 301 or value == 302 or value == 401 or value == 403
    end
    return false
end

local function fetch_user()
    local cookie = store.cookie()
    if cookie == "" then
        return nil
    end
    local body = wire.request("/api/w/nuser/account/get", {}, "weapi")
    local profile = type(body.profile) == "table" and body.profile or nil
    if profile == nil then
        return nil
    end
    local id = model.remote_id(model.pick(profile, "userId", "user_id", "id"))
    if id == "" then
        return nil
    end
    local membership = model.membership(profile)
    local ok_vip, vip = pcall(wire.request, "/api/music-vip-membership/client/vip/info", {
        userId = id,
    }, "weapi")
    if ok_vip and type(vip) == "table" and type(vip.data) == "table" then
        membership = model.membership_info(vip.data, membership)
    end
    local name = model.trim(profile.nickname)
    if name == "" then
        name = id
    end
    local cap = config.quality_caps[membership] or config.quality_caps.free
    local user = {
        id = id,
        name = name,
        membership = membership,
        vip = membership ~= "free",
        svip = membership == "svip",
        quality = cap,
        maxQuality = cap,
    }
    store.user = user
    store.user_at = host.now()
    return user
end

function M.cached()
    if store.cookie() == "" then
        return nil
    end
    local now = host.now()
    if store.user ~= nil and now - store.user_at < config.ttl.user then
        return store.user
    end
    local ok, result = pcall(fetch_user)
    if ok then
        if result == nil then
            store.user = nil
        end
        return result
    end
    if store.user ~= nil then
        return store.user
    end
    error(result, 0)
end

function M.require_user()
    if store.cookie() == "" then
        error("Gateway code 40", 0)
    end
    local user = M.cached()
    if user == nil then
        error("Gateway code 40", 0)
    end
    return user
end

function M.session()
    if store.cookie() == "" then
        store.reset()
        return nil
    end
    local ok, result = pcall(fetch_user)
    if not ok then
        if is_auth_message(result) then
            store.set_cookie("")
            return nil
        end
        error(result, 0)
    end
    if result == nil then
        store.user = nil
        return nil
    end
    return result
end

local function require_logged_in()
    local user = fetch_user()
    if user == nil then
        error("Gateway code 40 HTTP 401", 0)
    end
    return user
end

function M.login_cookie(raw)
    local cookie = host.cookie_compact(model.text(raw))
    if type(cookie) ~= "string" or cookie == "" then
        error("Gateway code 400", 0)
    end
    local previous = store.cookie()
    store.set_cookie(cookie)
    local ok, result = pcall(fetch_user)
    if ok and result ~= nil then
        return result
    end
    store.set_cookie(previous)
    store.reset()
    if not ok and not is_auth_message(result) then
        error(result, 0)
    end
    error("Gateway code 401 HTTP 401", 0)
end

local function phone_of(value)
    local digits = model.trim(value):gsub("[%s%-]", "")
    local prefixed = digits:match("^%+?86(%d+)$")
    if prefixed ~= nil and #prefixed == 11 then
        return prefixed
    end
    if digits:match("^%d+$") ~= nil and #digits == 11 then
        return digits
    end
    return nil
end

function M.login_password(identifier, password)
    local account = model.trim(identifier)
    local secret = model.text(password)
    if account == "" or secret == "" then
        return nil
    end
    local digest = host.crypto({ operation = "md5", text = secret })
    local phone = phone_of(account)
    if phone ~= nil then
        wire.request("/api/w/login/cellphone", {
            type = "1",
            https = "true",
            phone = phone,
            countrycode = "86",
            remember = "true",
            password = digest,
        }, "weapi")
    else
        wire.request("/api/w/login", {
            type = "0",
            https = "true",
            username = account,
            password = digest,
            rememberLogin = "true",
        }, "weapi")
    end
    return require_logged_in()
end

function M.login_captcha(phone, captcha, secure)
    local number = phone_of(phone)
    local code = model.trim(captcha)
    if number == nil or code == "" then
        return nil
    end
    wire.request("/api/w/login/cellphone", {
        type = "1",
        https = "true",
        phone = number,
        countrycode = "86",
        remember = "true",
        captcha = code,
        secureCaptcha = model.trim(secure),
    }, "weapi")
    return require_logged_in()
end

function M.send_captcha(phone)
    local number = phone_of(phone)
    if number == nil then
        return nil
    end
    wire.request("/api/sms/captcha/sent", {
        ctcode = "86",
        secrete = "music_middleuser_pclogin",
        cellphone = number,
    }, "weapi")
    return true
end

function M.qr_key()
    -- Use the encrypted EAPI endpoint like the official client and the
    -- reference API implementations. The plain web endpoint can accept the
    -- request while the scanned key later triggers risk control (8821).
    local body = wire.request("/api/login/qrcode/unikey", { type = 3 }, "eapi")
    local key = model.pick(body, "unikey")
    if key == nil and type(body.data) == "table" then
        key = body.data.unikey
    end
    key = model.trim(key)
    if key == "" then
        error("Gateway code 70", 0)
    end
    return key
end

function M.qr_url(key)
    local value = model.trim(key)
    if value == "" then
        return ""
    end
    return config.web_host .. "/login?codekey=" .. host.url_encode(value)
end

function M.qr_check(key)
    local value = model.trim(key)
    if value == "" then
        return 801
    end
    local body = wire.request("/api/login/qrcode/client/login", {
        key = value,
        type = 3,
    }, "eapi", {
        allow = { [800] = true, [801] = true, [802] = true, [803] = true, [8821] = true },
    })
    local code = math.floor(model.number(body.code, 801))
    if code == 803 then
        store.reset()
    end
    return code
end

function M.logout()
    if store.cookie() ~= "" then
        pcall(wire.request, "/api/logout", {}, "eapi")
    end
    store.set_cookie("")
    return true
end

function M.export_cookie()
    local cookie = store.cookie()
    if cookie == "" then
        return nil
    end
    return cookie
end

return M
