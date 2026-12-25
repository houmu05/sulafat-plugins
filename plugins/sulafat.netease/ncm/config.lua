-- Static NetEase wire constants, client identities and quality rules.
-- Clean-room Sulafat implementation; no closed-source plugin code is reused.

local M = {}

M.web_host = "https://music.163.com"
M.api_host = "https://interface.music.163.com"
M.clientlog_host = "https://clientlog.music.163.com"

M.weapi = {
    key = "0CoJUm6Qyw8W8jud",
    iv = "0102030405060708",
    modulus = "e0b509f6259df8642dbc35662901477df22677ec152b5ff68ace615bb7b725152b3ab17a876aea8a5aa76d2e417629ec4ee341f56135fccf695280104e0312ecbda92557c93870114af6c9d05c4f7f0c3685b7a46bee255932575cce10b424d813cfe4875d3e82047b97ddef52741d546b8e289dc6935b3ece0462db0a22b8e7",
    exponent = 65537,
    width = 256,
}

M.eapi_key = "e82ckenh8dichen8"

M.ua_web = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36 Edg/124.0.0.0"
M.ua_desktop = "Mozilla/5.0 (Windows NT 10.0; WOW64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/91.0.4472.164 Safari/537.36 NeteaseMusicDesktop/3.0.18.203152"
M.ua_mobile = "NeteaseMusic/9.1.65.240927161425(9001065);Dalvik/2.1.0 (Linux; U; Android 14; 23013RK75C Build/UKQ1.230804.001)"

M.clients = {
    pc = {
        os = "pc",
        appver = "3.1.17.204416",
        osver = "Microsoft-Windows-10-Professional-build-19045-64bit",
        channel = "netease",
        versioncode = "140",
        resolution = "1920x1080",
    },
    mobile = {
        os = "android",
        appver = "8.20.20.231215173437",
        osver = "14",
        channel = "xiaomi",
        versioncode = "140",
        resolution = "1920x1080",
    },
}

-- Quality ladder from lowest to highest. `low` is what the desktop backend
-- requests for cached playback; `high` is the default for callers that omit it.
M.quality = {
    levels = { "standard", "higher", "exhigh", "lossless", "hires" },
    default = "exhigh",
    aliases = {
        low = "standard",
        standard = "standard",
        ["128"] = "standard",
        ["128000"] = "standard",
        medium = "higher",
        higher = "higher",
        ["192"] = "higher",
        ["192000"] = "higher",
        high = "exhigh",
        exhigh = "exhigh",
        ["320"] = "exhigh",
        ["320000"] = "exhigh",
        lossless = "lossless",
        original = "lossless",
        flac = "lossless",
        ["999"] = "lossless",
        ["999000"] = "lossless",
        hires = "hires",
        ["hi-res"] = "hires",
        ["hi_res"] = "hires",
        sky = "hires",
    },
    labels = {
        standard = "标准 (128 kbps)",
        higher = "较高 (192 kbps)",
        exhigh = "极高 (320 kbps)",
        lossless = "无损 (FLAC)",
        hires = "Hi-Res (SVIP)",
    },
}

-- Highest quality tier the signed-in account may request. Free accounts fall
-- back to `higher`; VIP reaches lossless; SVIP reaches Hi-Res. The ladder in
-- catalog.stream() then steps down if the server returns no URL for a tier.
M.quality_caps = {
    free = "higher",
    vip = "lossless",
    svip = "hires",
}

M.limits = {
    page = 100,
}

M.ttl = {
    user = 300000,
}

M.editorial_uid = 1463586082
M.max_charts = 8

return M
