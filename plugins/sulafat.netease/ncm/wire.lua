-- NetEase weapi / eapi / plain web request transport built on host.http.
-- Implements the public eapi/weapi envelope (AES-CBC/ECB, textbook RSA,
-- md5 digest) so the gateway can call NetEase's own web endpoints.

local config = require("ncm.config")
local model = require("ncm.model")
local store = require("ncm.store")

local M = {}

local function form_encode(payload)
    local parts = {}
    for key, value in pairs(payload or {}) do
        if value ~= nil then
            local text
            if type(value) == "table" then
                text = host.json_encode(value)
            elseif type(value) == "boolean" then
                text = value and "true" or "false"
            else
                text = tostring(value)
            end
            parts[#parts + 1] = host.url_encode(tostring(key)) .. "=" .. host.url_encode(text)
        end
    end
    table.sort(parts)
    return table.concat(parts, "&")
end

local function with_fields(payload, extra)
    local out = {}
    for key, value in pairs(payload or {}) do
        out[key] = value
    end
    for key, value in pairs(extra) do
        out[key] = value
    end
    return out
end

local function has_cookie(cookie, name)
    local value = host.cookie_field(cookie, name)
    return type(value) == "string" and value ~= ""
end

local function cookie_header(client, path)
    local base = store.cookie()
    local device = store.device_id()
    local defaults = {
        { "__remember_me", "true" },
        { "ntes_kaola_ad", "1" },
        { "WEVNSM", "1.0.0" },
        { "os", client.os },
        { "appver", client.appver },
        { "osver", client.osver },
        { "channel", client.channel },
        { "versioncode", client.versioncode },
        { "deviceId", device },
        { "_ntes_nuid", device },
        { "_ntes_nnid", device .. "," .. model.text(host.now()) },
        { "WNMCID", device },
    }
    if not path:find("login", 1, true) then
        defaults[#defaults + 1] = { "NMTID", host.random_hex(8) }
    end
    local parts = {}
    if base ~= "" then
        parts[#parts + 1] = base
    end
    for _, pair in ipairs(defaults) do
        if not has_cookie(base, pair[1]) then
            parts[#parts + 1] = pair[1] .. "=" .. pair[2]
        end
    end
    return table.concat(parts, "; ")
end

local function eapi_header(client, cookie)
    local now = host.now()
    local suffix = tonumber(host.random_hex(2), 16) or 0
    local header = {
        osver = client.osver,
        deviceId = store.device_id(),
        os = client.os,
        appver = client.appver,
        versioncode = client.versioncode,
        mobilename = "",
        buildver = model.text(math.floor(now / 1000)),
        resolution = client.resolution,
        __csrf = model.text(host.cookie_field(cookie, "__csrf")),
        channel = client.channel,
        requestId = model.text(now) .. "_" .. string.format("%03d", suffix % 1000),
    }
    for _, name in ipairs({ "MUSIC_U", "MUSIC_A" }) do
        local value = host.cookie_field(cookie, name)
        if type(value) == "string" and value ~= "" then
            header[name] = value
        end
    end
    return header
end

local function build(mode, path, payload, opts)
    local client_name = opts.client or "pc"
    local client = config.clients[client_name] or config.clients.pc
    if mode == "web" then
        return {
            url = config.web_host .. path,
            headers = {
                ["User-Agent"] = config.ua_web,
                ["Referer"] = config.web_host .. "/",
                ["Content-Type"] = "application/x-www-form-urlencoded",
                ["Cookie"] = store.cookie(),
            },
            body = form_encode(payload),
            decode = "json",
        }
    elseif mode == "weapi" then
        local cookie = store.cookie()
        local data = with_fields(payload, {
            csrf_token = model.text(host.cookie_field(cookie, "__csrf")),
            e_r = false,
        })
        local json = host.json_encode(data)
        local first = host.crypto({
            operation = "aes",
            mode = "cbc",
            key = config.weapi.key,
            iv = config.weapi.iv,
            text = json,
            encoding = "base64",
        })
        local secret = host.random_hex(8)
        local params = host.crypto({
            operation = "aes",
            mode = "cbc",
            key = secret,
            iv = config.weapi.iv,
            text = first,
            encoding = "base64",
        })
        local enc_sec_key = host.crypto({
            operation = "rsa_modpow",
            input = secret,
            inputEncoding = "utf8",
            reverse = true,
            modulus = config.weapi.modulus,
            exponent = config.weapi.exponent,
            width = config.weapi.width,
        })
        return {
            url = config.web_host .. "/weapi" .. path:sub(5),
            headers = {
                ["User-Agent"] = config.ua_web,
                ["Referer"] = config.web_host .. "/",
                ["Content-Type"] = "application/x-www-form-urlencoded",
                ["Cookie"] = cookie,
            },
            body = "params=" .. host.url_encode(params) .. "&encSecKey=" .. host.url_encode(enc_sec_key),
            decode = "json",
        }
    end
    local cookie = cookie_header(client, path)
    local header = eapi_header(client, cookie)
    local data = with_fields(payload, { header = header, e_r = false })
    local json = host.json_encode(data)
    local digest = host.crypto({
        operation = "md5",
        text = "nobody" .. path .. "use" .. json .. "md5forencrypt",
    })
    local raw = path .. "-36cd479b6b5-" .. json .. "-36cd479b6b5-" .. digest
    local params = string.upper(host.crypto({
        operation = "aes",
        mode = "ecb",
        key = config.eapi_key,
        text = raw,
        encoding = "hex",
    }))
    local base_url = opts.base_url or config.api_host
    return {
        url = base_url .. "/eapi" .. path:sub(5),
        headers = {
            ["User-Agent"] = client_name == "mobile" and config.ua_mobile or config.ua_desktop,
            ["Referer"] = config.web_host .. "/",
            ["Content-Type"] = "application/x-www-form-urlencoded",
            ["Cookie"] = cookie,
        },
        body = "params=" .. host.url_encode(params),
        decode = "eapi",
    }
end

local function decode_body(response, decode)
    local text = type(response.body) == "string" and response.body or ""
    local ok, value = pcall(host.json_decode, text)
    if ok and type(value) == "table" then
        return value
    end
    if decode == "eapi" then
        local compact = text:match("^%s*(.-)%s*$") or ""
        if #compact >= 16 and #compact % 2 == 0 and compact:match("^%x+$") ~= nil then
            local dec_ok, plain = pcall(host.crypto, {
                operation = "aes",
                mode = "ecb",
                key = config.eapi_key,
                text = compact,
                encoding = "hex",
                decrypt = true,
            })
            if dec_ok and type(plain) == "string" then
                local plain_ok, plain_value = pcall(host.json_decode, plain)
                if plain_ok and type(plain_value) == "table" then
                    return plain_value
                end
            end
        end
    end
    return nil
end

-- opts: client ("pc"|"mobile"), base_url, allow (numeric code map),
-- allow_empty (return {} for empty 2xx bodies).
function M.request(path, payload, mode, opts)
    opts = opts or {}
    mode = mode or "eapi"
    local request = build(mode, path, payload or {}, opts)
    local ok, response = pcall(host.http, {
        url = request.url,
        method = "POST",
        headers = request.headers,
        body = request.body,
    })
    if not ok then
        error("transport failure", 0)
    end
    local status = tonumber(response.status) or 0
    local headers = type(response.headers) == "table" and response.headers or {}
    local set_cookie = headers["set-cookie"]
    if type(set_cookie) == "string" and set_cookie ~= "" then
        store.merge_cookie(set_cookie)
    end
    local body = decode_body(response, request.decode)
    if body == nil then
        if status >= 200 and status < 300 then
            if opts.allow_empty then
                return {}
            end
            -- Empty or undecodable 2xx bodies are a transient upstream
            -- response failure, distinct from a valid "no lyrics" answer.
            error("Gateway code 502", 0)
        end
        error("HTTP " .. model.text(status), 0)
    end
    local code = tonumber(body.code)
    if status < 200 or status >= 300 then
        if code ~= nil then
            error("Gateway code " .. model.text(code) .. " HTTP " .. model.text(status), 0)
        end
        error("HTTP " .. model.text(status), 0)
    end
    if code ~= nil and math.floor(code) ~= 200 and math.floor(code) ~= 201 then
        local allowed = opts.allow or {}
        if not allowed[math.floor(code)] then
            error("Gateway code " .. model.text(code), 0)
        end
    end
    return body, response
end

return M
