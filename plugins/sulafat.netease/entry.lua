-- Sulafat's own NetEase Cloud Music gateway (Lazer Lua API v1 subset).
-- Clean-room implementation over NetEase's public weapi/eapi endpoints.
-- It contains no code from the closed-source lazer.netease plugin and never
-- reads Lazer's plugin data directory.

local account = require("ncm.account")
local catalog = require("ncm.catalog")
local config = require("ncm.config")
local discover = require("ncm.discover")
local model = require("ncm.model")
local social = require("ncm.social")

local CAPABILITIES = {
    "search",
    "browseAlbums",
    "playlists",
    "editPlaylists",
    "favorites",
    "lyrics",
    "scrobble",
    "recommendations",
    "savedAlbums",
    "comments",
    "listenTogether",
    "radio",
    "charts",
    "homeFeed",
}

local sync_play_activity = false
local last_activity_at = 0

local function arg(args, ...)
    return model.pick(args or {}, ...)
end

local function describe()
    return {
        media = {
            { hosts = { "*.music.126.net", "music.163.com" }, purpose = "audio" },
        },
        providers = {
            {
                id = "netease",
                name = "网易云音乐",
                auth = { "qr", "sms", "password", "cookie" },
                loginHint = "支持扫码、短信验证码、账号密码或 Cookie 登录",
                cookieHint = "Cookie 只保存在本插件的隔离存储中，不会写入播放器快照或日志。",
                forgotPasswordUrl = "https://music.163.com/#/forgetpassword",
                capabilities = CAPABILITIES,
                qualities = {
                    levels = config.quality.levels,
                    labels = config.quality.labels,
                    default = config.quality.default,
                    caps = config.quality_caps,
                },
            },
        },
    }
end

local function settings_changed(args)
    local key = model.trim(arg(args, "key", "name"))
    if key == "syncPlayActivity" then
        sync_play_activity = args.value == true
    end
    return true
end

local function player_event(args)
    if not sync_play_activity then
        return false
    end
    local now = host.now()
    if now - last_activity_at < 5000 then
        return true
    end
    last_activity_at = now
    pcall(social.play_activity, args or {})
    return true
end

local function login_password(args)
    return account.login_password(
        arg(args, "account", "phone"),
        arg(args, "password")
    )
end

local function login_captcha(args)
    return account.login_captcha(
        arg(args, "phone"),
        arg(args, "captcha"),
        arg(args, "secureCaptcha", "sca", "secure_captcha")
    )
end

local function send_captcha(args)
    return account.send_captcha(arg(args, "phone"))
end

local function login_cookie(args)
    return account.login_cookie(arg(args, "cookie"))
end

local function qr_key()
    return account.qr_key()
end

local function qr_url(args)
    return account.qr_url(arg(args, "key"))
end

local function qr_check(args)
    return account.qr_check(arg(args, "key"))
end

local function search(args)
    return catalog.search(
        arg(args, "query", "keyword"),
        arg(args, "limit"),
        arg(args, "offset"),
        arg(args, "types")
    )
end

local function song(args)
    return catalog.song(arg(args, "id"))
end

local function album(args)
    return catalog.album(arg(args, "id"))
end

local function albums(args)
    return catalog.albums(arg(args, "limit"), arg(args, "offset"))
end

local function saved_albums(args)
    return catalog.saved_albums(arg(args, "limit"), arg(args, "offset"))
end

local function album_songs(args)
    return catalog.album_songs(arg(args, "id"), arg(args, "limit"), arg(args, "offset"))
end

local function artist(args)
    return catalog.artist(arg(args, "id"))
end

local function artist_songs(args)
    return catalog.artist_songs(arg(args, "id"), arg(args, "limit"), arg(args, "offset"))
end

local function artist_albums(args)
    return catalog.artist_albums(arg(args, "id"), arg(args, "limit"), arg(args, "offset"))
end

local function playlists(args)
    return catalog.playlists(arg(args, "limit"), arg(args, "offset"))
end

local function playlist(args)
    return catalog.playlist(arg(args, "id"))
end

local function playlist_songs(args)
    return catalog.playlist_songs(arg(args, "id"), arg(args, "limit"), arg(args, "offset"))
end

local function create_playlist(args)
    return catalog.create_playlist(arg(args, "name"), arg(args, "isPublic", "is_public"))
end

local function add_to_playlist(args)
    return catalog.add_to_playlist(arg(args, "playlist", "playlistId"), arg(args, "songs"))
end

local function remove_from_playlist(args)
    return catalog.remove_from_playlist(arg(args, "playlist", "playlistId"), arg(args, "indexes"))
end

local function favorites(args)
    return catalog.favorites(arg(args, "limit"), arg(args, "offset"))
end

local function set_favorite(args)
    return catalog.set_favorite(arg(args, "id"), arg(args, "favorite"))
end

local function stream(args)
    return catalog.stream(arg(args, "id"), arg(args, "quality"))
end

local function lyrics(args)
    return catalog.lyrics(arg(args, "id"))
end

local function recommendations(args)
    return catalog.recommendations(arg(args, "limit"))
end

local function play_stats(args)
    return catalog.play_stats(arg(args, "limit"), arg(args, "offset"))
end

local function scrobble(args)
    return catalog.scrobble(
        arg(args, "id"),
        arg(args, "playedMs", "played_ms"),
        arg(args, "submission")
    )
end

local function home_feed()
    return discover.home_feed()
end

local function charts()
    return discover.charts()
end

local function radio(args)
    return discover.radio(
        arg(args, "kind"),
        arg(args, "seed"),
        arg(args, "playlist", "playlistId"),
        arg(args, "limit")
    )
end

local function comments(args)
    return social.comments(arg(args, "id"), arg(args, "limit"), arg(args, "offset"))
end

local function set_comment_liked(args)
    return social.set_comment_liked(
        arg(args, "id"),
        arg(args, "commentId", "comment_id"),
        arg(args, "liked")
    )
end

local function listen_together(args)
    return social.listen_together(arg(args, "operation", "action"), args)
end

local function play_activity(args)
    return social.play_activity(args)
end

local function logout()
    return account.logout()
end

local function export_cookie()
    return account.export_cookie()
end

local operations = {
    describe = function()
        return describe()
    end,
    session = function()
        return account.session()
    end,
    settingsChanged = settings_changed,
    setting_changed = settings_changed,
    settingChanged = settings_changed,
    playerEvent = player_event,
    player_event = player_event,
    playActivity = play_activity,
    play_activity = play_activity,
    loginCookie = login_cookie,
    login_cookie = login_cookie,
    loginPassword = login_password,
    login_password = login_password,
    loginCaptcha = login_captcha,
    login_captcha = login_captcha,
    sendCaptcha = send_captcha,
    send_captcha = send_captcha,
    qrKey = qr_key,
    qr_key = qr_key,
    qrUrl = qr_url,
    qr_url = qr_url,
    qrCheck = qr_check,
    qr_check = qr_check,
    logout = logout,
    exportCookie = export_cookie,
    export_cookie = export_cookie,
    search = search,
    song = song,
    album = album,
    albums = albums,
    savedAlbums = saved_albums,
    saved_albums = saved_albums,
    albumSongs = album_songs,
    album_songs = album_songs,
    artist = artist,
    artistSongs = artist_songs,
    artist_songs = artist_songs,
    artistAlbums = artist_albums,
    artist_albums = artist_albums,
    playlists = playlists,
    playlist = playlist,
    playlistSongs = playlist_songs,
    playlist_songs = playlist_songs,
    createPlaylist = create_playlist,
    create_playlist = create_playlist,
    addToPlaylist = add_to_playlist,
    add_to_playlist = add_to_playlist,
    removeFromPlaylist = remove_from_playlist,
    remove_from_playlist = remove_from_playlist,
    favorites = favorites,
    setFavorite = set_favorite,
    set_favorite = set_favorite,
    stream = stream,
    lyrics = lyrics,
    recommendations = recommendations,
    playStats = play_stats,
    play_stats = play_stats,
    scrobble = scrobble,
    homeFeed = home_feed,
    home_feed = home_feed,
    charts = charts,
    radio = radio,
    comments = comments,
    setCommentLiked = set_comment_liked,
    set_comment_liked = set_comment_liked,
    listenTogether = listen_together,
    listen_together = listen_together,
}

local function failure(message)
    local text = tostring(message)
    local code = nil
    local status = nil
    local gateway = text:match("Gateway code (%-?%d+)")
    if gateway ~= nil then
        code = tonumber(gateway)
    end
    local http = text:match("HTTP (%d+)")
    if http ~= nil then
        status = tonumber(http)
    end
    if code == 40 or code == 41 or code == 44 or code == 301 or code == 302 or code == 401 or code == 403 then
        code = 40
        status = 401
    elseif code == -460 or code == 406 or code == 405 or code == 429 or status == 429 then
        if code == -460 or code == 406 or code == 405 then
            code = nil
        end
        status = 429
    end
    local error_value = { reason = "Request failed" }
    if code ~= nil then
        error_value.code = code
    end
    if status ~= nil then
        error_value.httpStatus = status
    end
    return { error = error_value }
end

local function is_gateway_error(message)
    local text = tostring(message)
    if text:find("Gateway code ", 1, true) ~= nil then
        return true
    end
    if text:find("^HTTP ", 1) ~= nil then
        return true
    end
    if text:find("transport failure", 1, true) ~= nil then
        return true
    end
    if text:find("out of range", 1, true) ~= nil then
        return true
    end
    return false
end

return {
    call = function(operation, args)
        if type(args) ~= "table" then
            args = {}
        end
        local handler = operations[operation]
        if handler == nil then
            error("unsupported operation: " .. tostring(operation))
        end
        local ok, result = pcall(handler, args)
        if not ok then
            local message = tostring(result)
            if is_gateway_error(message) then
                return failure(message)
            end
            error(message, 0)
        end
        return result
    end,
}
