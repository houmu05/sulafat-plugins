-- Session cookie, anonymous device identity and account cache storage.

local M = {}

local COOKIE_KEY = "session_cookie"
local LEGACY_COOKIE_KEY = "cookie"
local DEVICE_KEY = "device_id"

M.user = nil
M.user_at = 0

local resetters = {}

function M.on_reset(listener)
    resetters[#resetters + 1] = listener
end

function M.cookie()
    local value = host.storage_get(COOKIE_KEY)
    if type(value) ~= "string" or value == "" then
        local legacy = host.storage_get(LEGACY_COOKIE_KEY)
        if type(legacy) == "string" and legacy ~= "" then
            host.storage_set(COOKIE_KEY, legacy)
            host.storage_set(LEGACY_COOKIE_KEY, nil)
            value = legacy
        end
    end
    if type(value) ~= "string" then
        return ""
    end
    return value
end

function M.reset()
    M.user = nil
    M.user_at = 0
    for _, listener in ipairs(resetters) do
        pcall(listener)
    end
end

function M.set_cookie(value)
    if type(value) ~= "string" then
        value = ""
    end
    value = value:match("^%s*(.-)%s*$") or ""
    if value == "" then
        host.storage_set(COOKIE_KEY, nil)
        host.storage_set(LEGACY_COOKIE_KEY, nil)
    else
        host.storage_set(COOKIE_KEY, value)
    end
    M.reset()
end

function M.merge_cookie(updates)
    if type(updates) ~= "string" or updates == "" then
        return
    end
    local current = M.cookie()
    local merged = host.cookie_merge(current, updates)
    if type(merged) ~= "string" then
        return
    end
    if merged ~= current then
        if merged == "" then
            host.storage_set(COOKIE_KEY, nil)
        else
            host.storage_set(COOKIE_KEY, merged)
        end
        M.reset()
    end
end

function M.device_id()
    local value = host.storage_get(DEVICE_KEY)
    if type(value) ~= "string" or value == "" then
        value = host.random_hex(16)
        host.storage_set(DEVICE_KEY, value)
    end
    return value
end

return M
