-- Catalog: search, songs/albums/artists/playlists, editing, favorites,
-- lyrics, playback URLs (membership-gated quality ladder), feed helpers.

local account = require("ncm.account")
local config = require("ncm.config")
local model = require("ncm.model")
local store = require("ncm.store")
local wire = require("ncm.wire")

local M = {}

local cache = {
    albums = {},
    playlists = {},
    favorites = nil,
    favorites_at = 0,
    library_rows = nil,
    library_uid = nil,
    library_at = 0,
}

store.on_reset(function()
    cache.albums = {}
    cache.playlists = {}
    cache.favorites = nil
    cache.favorites_at = 0
    cache.library_rows = nil
    cache.library_uid = nil
    cache.library_at = 0
end)

local function page_limit(limit, fallback)
    local value = tonumber(limit)
    if value == nil or value <= 0 then
        value = fallback
    end
    value = math.floor(value)
    if value > config.limits.page then
        value = config.limits.page
    end
    if value < 1 then
        value = 1
    end
    return value
end

local function page_offset(offset)
    local value = tonumber(offset)
    if value == nil or value < 0 then
        return 0
    end
    return math.floor(value)
end

local function cache_get(map, key, ttl)
    local item = map[key]
    if item ~= nil and host.now() - item.at < ttl then
        return item.value
    end
    return nil
end

local function cache_put(map, key, value)
    map[key] = { at = host.now(), value = value }
end

local function song_details(ids, compact)
    local numbers = {}
    local string_ids = {}
    local payload_list = {}
    for _, item in ipairs(ids or {}) do
        local numeric = model.remote_number(item)
        if numeric > 0 then
            numbers[#numbers + 1] = numeric
            string_ids[#string_ids + 1] = model.text(numeric)
            payload_list[#payload_list + 1] = { id = numeric }
        end
    end
    if #numbers == 0 then
        return {}
    end
    local body = wire.request("/api/v3/song/detail", {
        c = host.json_encode(payload_list),
        ids = "[" .. table.concat(string_ids, ",") .. "]",
    }, "weapi")
    local by_id = {}
    for _, row in ipairs(model.list(body.songs)) do
        local song = model.song(row, compact)
        if song ~= nil then
            by_id[song.id] = song
        end
    end
    local out = {}
    for _, numeric in ipairs(numbers) do
        local song = by_id[model.text(numeric)]
        if song ~= nil then
            out[#out + 1] = song
        end
    end
    return out
end

local function cloudsearch(kind, keyword, take, skip)
    local body = wire.request("/api/cloudsearch/pc", {
        s = keyword,
        type = kind,
        limit = take + 1,
        offset = skip,
        total = true,
    }, "eapi")
    local result = type(body.result) == "table" and body.result or {}
    return result
end

local function wants_search_type(types, name)
    if type(types) ~= "table" then
        return true
    end
    local count = 0
    for key in pairs(types) do
        if type(key) == "number" then
            count = count + 1
        end
    end
    if count == 0 then
        return true
    end
    for _, item in ipairs(types) do
        if item == name then
            return true
        end
    end
    return false
end

function M.search(query, limit, offset, types)
    local keyword = model.trim(query)
    if keyword == "" then
        error("Gateway code 400", 0)
    end
    local take = page_limit(limit, 30)
    local skip = page_offset(offset)
    local songs = {}
    local albums = {}
    local artists = {}
    local playlists = {}

    if wants_search_type(types, "songs") then
        local song_result = cloudsearch(1, keyword, take, skip)
        for _, row in ipairs(model.window(model.list(song_result.songs), take, 0)) do
            local song = model.song(row, true)
            if song ~= nil then
                songs[#songs + 1] = song
            end
        end
    end

    if wants_search_type(types, "albums") then
        local album_result = cloudsearch(10, keyword, take, skip)
        for _, row in ipairs(model.window(model.list(album_result.albums), take, 0)) do
            local album = model.album(row)
            if album ~= nil then
                albums[#albums + 1] = album
            end
        end
    end

    if wants_search_type(types, "artists") then
        local artist_result = cloudsearch(100, keyword, take, skip)
        for _, row in ipairs(model.window(model.list(artist_result.artists), take, 0)) do
            local artist = model.artist(row)
            if artist ~= nil then
                artists[#artists + 1] = artist
            end
        end
    end

    if wants_search_type(types, "playlists") then
        local playlist_result = cloudsearch(1000, keyword, take, skip)
        for _, row in ipairs(model.window(model.list(playlist_result.playlists), take, 0)) do
            local playlist = model.playlist(row, nil)
            if playlist ~= nil then
                playlists[#playlists + 1] = playlist
            end
        end
    end

    return { songs = songs, albums = albums, artists = artists, playlists = playlists }
end

function M.song(id)
    local numeric = model.remote_number(id)
    if numeric <= 0 then
        error("Gateway code 70", 0)
    end
    local songs = song_details({ numeric }, false)
    if #songs == 0 then
        error("Gateway code 70", 0)
    end
    return songs[1]
end

local function album_body(id)
    local numeric = model.remote_number(id)
    if numeric <= 0 then
        error("Gateway code 70", 0)
    end
    local key = model.text(numeric)
    local hit = cache_get(cache.albums, key, 300000)
    if hit ~= nil then
        return hit
    end
    local body = wire.request("/api/v1/album/" .. key, {}, "weapi")
    local album = type(body.album) == "table" and body.album or nil
    if album == nil then
        error("Gateway code 70", 0)
    end
    local value = { album = album, songs = model.list(body.songs) }
    cache_put(cache.albums, key, value)
    return value
end

function M.album(id)
    local body = album_body(id)
    local album = model.album(body.album)
    if album == nil then
        error("Gateway code 70", 0)
    end
    return album
end

function M.album_songs(id, limit, offset)
    local take = page_limit(limit, 100)
    local skip = page_offset(offset)
    local body = album_body(id)
    local out = {}
    for _, row in ipairs(model.window(body.songs, take, skip)) do
        local song = model.song(row, true)
        if song ~= nil then
            out[#out + 1] = song
        end
    end
    return out
end

function M.albums(limit, offset)
    local take = page_limit(limit, 30)
    local skip = page_offset(offset)
    local body = wire.request("/api/album/new", {
        area = "ALL",
        limit = take + 1,
        offset = skip,
        total = true,
    }, "weapi")
    local out = {}
    for _, row in ipairs(model.window(model.list(body.albums), take, 0)) do
        local album = model.album(row)
        if album ~= nil then
            out[#out + 1] = album
        end
    end
    return out
end

function M.saved_albums(limit, offset)
    account.require_user()
    local take = page_limit(limit, 30)
    local skip = page_offset(offset)
    local body = wire.request("/api/album/sublist", {
        limit = take + 1,
        offset = skip,
        total = true,
    }, "weapi")
    local rows = model.list(body.data)
    if #rows == 0 then
        rows = model.list(body.albums)
    end
    local out = {}
    for _, row in ipairs(model.window(rows, take, 0)) do
        local album = model.album(row)
        if album ~= nil then
            out[#out + 1] = album
        end
    end
    return out
end

function M.artist(id)
    local numeric = model.remote_number(id)
    if numeric <= 0 then
        error("Gateway code 70", 0)
    end
    local value = nil
    local ok, body = pcall(wire.request, "/api/artist/head/info/get", { id = numeric }, "eapi")
    if ok then
        local data = type(body.data) == "table" and body.data or body
        value = type(data.artist) == "table" and data.artist or nil
    end
    if value == nil then
        local fallback = wire.request("/api/artist/detail", { id = numeric }, "weapi")
        local data = type(fallback.data) == "table" and fallback.data or fallback
        if type(data.artist) == "table" then
            value = data.artist
        elseif type(fallback.artist) == "table" then
            value = fallback.artist
        end
    end
    local artist = model.artist(value)
    if artist == nil then
        error("Gateway code 70", 0)
    end
    return artist
end

function M.artist_songs(id, limit, offset)
    local numeric = model.remote_number(id)
    if numeric <= 0 then
        error("Gateway code 70", 0)
    end
    local take = page_limit(limit, 30)
    local skip = page_offset(offset)
    local body = wire.request("/api/v1/artist/songs", {
        id = numeric,
        limit = take + 1,
        offset = skip,
        order = "hot",
        private_cloud = "true",
        work_type = 1,
        total = true,
    }, "eapi")
    local out = {}
    for _, row in ipairs(model.window(model.list(body.songs), take, 0)) do
        local song = model.song(row, true)
        if song ~= nil then
            out[#out + 1] = song
        end
    end
    return out
end

function M.artist_albums(id, limit, offset)
    local numeric = model.remote_number(id)
    if numeric <= 0 then
        error("Gateway code 70", 0)
    end
    local take = page_limit(limit, 30)
    local skip = page_offset(offset)
    local body = wire.request("/api/artist/albums/" .. model.text(numeric), {
        limit = take + 1,
        offset = skip,
        total = true,
    }, "weapi")
    local rows = model.list(body.hotAlbums)
    if #rows == 0 then
        rows = model.list(body.albums)
    end
    local out = {}
    for _, row in ipairs(model.window(rows, take, 0)) do
        local album = model.album(row)
        if album ~= nil then
            out[#out + 1] = album
        end
    end
    return out
end

local function library_rows(uid)
    local numeric = model.number(uid, 0)
    local now = host.now()
    if cache.library_rows ~= nil and cache.library_uid == uid and now - cache.library_at < 60000 then
        return cache.library_rows
    end
    local body = wire.request("/api/user/playlist", {
        uid = numeric,
        limit = 1000,
        offset = 0,
        includeVideo = true,
    }, "weapi")
    local rows = model.list(body.playlist)
    cache.library_rows = rows
    cache.library_uid = uid
    cache.library_at = now
    return rows
end

function M.playlists(limit, offset)
    local user = account.require_user()
    local take = page_limit(limit, 30)
    local skip = page_offset(offset)
    local rows = library_rows(user.id)
    local out = {}
    for _, row in ipairs(model.window(rows, take + 1, skip)) do
        local playlist = model.playlist(row, user.id)
        if playlist ~= nil then
            out[#out + 1] = playlist
        end
    end
    return out
end

local function playlist_entry(id, count)
    local numeric = model.remote_number(id)
    if numeric <= 0 then
        error("Gateway code 70", 0)
    end
    local key = model.text(numeric)
    local want = math.max(1, math.floor(tonumber(count) or 1))
    local hit = cache_get(cache.playlists, key, 60000)
    if hit ~= nil then
        local ids = hit.trackIds
        if #ids >= want or (hit.total > 0 and #ids >= hit.total) then
            return hit
        end
    end
    local body = wire.request("/api/v6/playlist/detail", {
        id = numeric,
        n = math.min(want, 2000),
        s = 8,
    }, "eapi")
    local playlist = type(body.playlist) == "table" and body.playlist or nil
    if playlist == nil then
        error("Gateway code 70", 0)
    end
    local track_ids = {}
    for _, item in ipairs(model.list(playlist.trackIds)) do
        local value = type(item) == "table" and item.id or item
        local number = model.remote_number(value)
        if number > 0 then
            track_ids[#track_ids + 1] = number
        end
    end
    local tracks = {}
    for _, row in ipairs(model.list(playlist.tracks)) do
        local value = type(row) == "table" and row.id or row
        local number = model.remote_number(value)
        if number > 0 then
            tracks[#tracks + 1] = { id = number }
        end
    end
    local entry = {
        playlist = playlist,
        trackIds = #track_ids > 0 and track_ids or tracks,
        tracks = tracks,
        total = math.floor(model.number(playlist.trackCount, #track_ids)),
    }
    cache_put(cache.playlists, key, entry)
    return entry
end

function M.playlist(id)
    local entry = playlist_entry(id, 1)
    local account_id = nil
    local ok, user = pcall(account.cached)
    if ok and user ~= nil then
        account_id = user.id
    end
    local playlist = model.playlist(entry.playlist, account_id)
    if playlist == nil then
        error("Gateway code 70", 0)
    end
    return playlist
end

function M.playlist_songs(id, limit, offset)
    local take = page_limit(limit, 100)
    local skip = page_offset(offset)
    local entry = playlist_entry(id, skip + take + 1)
    local ids = model.window(entry.trackIds, take, skip)
    local songs = song_details(ids, true)
    return model.window(songs, take, 0)
end

function M.create_playlist(name, is_public)
    local user = account.require_user()
    local title = model.trim(name)
    if title == "" then
        error("Gateway code 70", 0)
    end
    local body = wire.request("/api/playlist/create", {
        name = title,
        privacy = is_public == true and "0" or "10",
        type = "NORMAL",
    }, "weapi")
    local playlist = type(body.playlist) == "table" and body.playlist or nil
    if playlist == nil then
        error("Gateway code 70", 0)
    end
    local mapped = model.playlist(playlist, user.id)
    if mapped == nil then
        error("Gateway code 70", 0)
    end
    cache.library_rows = nil
    return mapped
end

function M.add_to_playlist(id, songs)
    local playlist_id = model.remote_number(id)
    if playlist_id <= 0 then
        error("Gateway code 70", 0)
    end
    local ids = {}
    local seen = {}
    for _, item in ipairs(model.list(songs)) do
        local numeric = model.remote_number(item)
        if numeric > 0 and not seen[numeric] then
            seen[numeric] = true
            ids[#ids + 1] = model.text(numeric)
        end
    end
    if #ids == 0 then
        return true
    end
    wire.request("/api/playlist/manipulate/tracks", {
        op = "add",
        pid = playlist_id,
        trackIds = "[" .. table.concat(ids, ",") .. "]",
        imme = "true",
    }, "weapi")
    cache.playlists[model.text(playlist_id)] = nil
    cache.library_rows = nil
    return true
end

function M.remove_from_playlist(id, indexes)
    local playlist_id = model.remote_number(id)
    if playlist_id <= 0 then
        error("Gateway code 70", 0)
    end
    local positions = {}
    for _, item in ipairs(model.list(indexes)) do
        local value = tonumber(item)
        if value ~= nil and value >= 0 then
            positions[#positions + 1] = math.floor(value)
        end
    end
    if #positions == 0 then
        return true
    end
    table.sort(positions)
    local entry = playlist_entry(id, positions[#positions] + 1)
    local removals = {}
    local seen = {}
    for _, position in ipairs(positions) do
        local numeric = model.remote_number(entry.trackIds[position + 1])
        if numeric <= 0 then
            error("playlist position out of range", 0)
        end
        if not seen[numeric] then
            seen[numeric] = true
            removals[#removals + 1] = numeric
        end
    end
    wire.request("/api/playlist/manipulate/tracks", {
        op = "del",
        pid = playlist_id,
        trackIds = host.json_encode(removals),
        imme = "true",
    }, "weapi")
    cache.playlists[model.text(playlist_id)] = nil
    cache.library_rows = nil
    return true
end

local function liked_ids(user)
    if cache.favorites ~= nil and host.now() - cache.favorites_at < 120000 then
        return cache.favorites
    end
    local ids = {}
    local resolved = false
    local ok, body = pcall(wire.request, "/api/song/like/get", {
        uid = model.number(user.id, 0),
    }, "eapi")
    if ok then
        resolved = true
        for _, item in ipairs(model.list(body.ids)) do
            local numeric = model.remote_number(item)
            if numeric > 0 then
                ids[#ids + 1] = numeric
            end
        end
    end
    if #ids == 0 then
        local ok_list, list_body = pcall(wire.request, "/api/user/playlist", {
            uid = model.number(user.id, 0),
            limit = 1000,
            offset = 0,
            includeVideo = true,
        }, "eapi")
        local liked_playlist = nil
        if ok_list then
            for _, row in ipairs(model.list(list_body.playlist)) do
                if type(row) == "table" and math.floor(model.number(row.specialType, 0)) == 5 then
                    liked_playlist = row
                    break
                end
            end
        end
        if liked_playlist ~= nil then
            local ok_detail, detail = pcall(wire.request, "/api/v6/playlist/detail", {
                id = model.remote_number(liked_playlist.id),
                n = 1,
                s = 8,
            }, "eapi")
            if ok_detail and type(detail.playlist) == "table" then
                resolved = true
                for _, item in ipairs(model.list(detail.playlist.trackIds)) do
                    local value = type(item) == "table" and item.id or item
                    local numeric = model.remote_number(value)
                    if numeric > 0 then
                        ids[#ids + 1] = numeric
                    end
                end
            end
        end
    end
    if not resolved then
        error("Gateway code 70", 0)
    end
    cache.favorites = ids
    cache.favorites_at = host.now()
    return ids
end

function M.favorites(limit, offset)
    local user = account.require_user()
    local take = page_limit(limit, 100)
    local skip = page_offset(offset)
    local ids = model.window(liked_ids(user), take, skip)
    local songs = song_details(ids, true)
    for _, song in ipairs(songs) do
        song.starred = true
    end
    return model.window(songs, take, 0)
end

function M.set_favorite(id, favorite)
    local user = account.require_user()
    local song_id = model.remote_number(id)
    if song_id <= 0 then
        error("Gateway code 70", 0)
    end
    wire.request("/api/song/like", {
        trackId = song_id,
        userid = model.number(user.id, 0),
        like = favorite == true,
    }, "eapi")
    cache.favorites = nil
    cache.favorites_at = 0
    return true
end

local function timed_lyric(text)
    if type(text) ~= "string" then
        return false
    end
    return text:match("%[%d+:%d+") ~= nil or text:match("%[%d+:%d+%.%d+%]") ~= nil
end

local function extract_lyric(body)
    local lrc = type(body.lrc) == "table" and model.text(body.lrc.lyric) or ""
    local yrc = type(body.yrc) == "table" and model.text(body.yrc.lyric) or ""
    local tlyric = type(body.tlyric) == "table" and model.text(body.tlyric.lyric) or ""
    local ytlrc = type(body.ytlrc) == "table" and model.text(body.ytlrc.lyric) or ""
    local rlyric = type(body.rlyric) == "table" and model.text(body.rlyric.lyric) or ""
    local yromalrc = type(body.yromalrc) == "table" and model.text(body.yromalrc.lyric) or ""
    return lrc, yrc, tlyric, ytlrc, rlyric, yromalrc
end

function M.lyrics(id)
    local song_id = model.remote_number(id)
    if song_id <= 0 then
        error("Gateway code 70", 0)
    end
    local body = wire.request("/api/song/lyric/v1", {
        id = song_id,
        cp = false,
        tv = -1,
        lv = -1,
        rv = -1,
        kv = -1,
        yv = -1,
        ytv = -1,
        yrv = -1,
    }, "eapi")
    if body.pureMusic == true or body.nolyric == true then
        return { { pureMusic = true } }
    end
    local lrc, yrc, tlyric, ytlrc, rlyric, yromalrc = extract_lyric(body)
    if lrc == "" and yrc == "" then
        local ok, fallback = pcall(wire.request, "/api/song/lyric", {
            id = song_id,
            tv = -1,
            lv = -1,
            rv = -1,
            kv = -1,
            _nmclfl = 1,
        }, "eapi")
        if ok and type(fallback) == "table" then
            if fallback.pureMusic == true or fallback.nolyric == true then
                return { { pureMusic = true } }
            end
            lrc, yrc, tlyric, ytlrc, rlyric, yromalrc = extract_lyric(fallback)
        end
    end
    if lrc == "" and yrc == "" then
        error("Gateway code 70", 0)
    end
    local entry = {
        lrc = lrc,
        synced = timed_lyric(lrc) or timed_lyric(yrc),
        offsetMs = 0,
    }
    if yrc ~= "" and yrc ~= lrc then
        entry.wordByWord = yrc
    end
    local translation = tlyric ~= "" and tlyric or ytlrc
    if translation ~= "" then
        entry.translation = translation
    end
    if ytlrc ~= "" and ytlrc ~= translation then
        entry.wordTranslation = ytlrc
    end
    if rlyric ~= "" then
        entry.romanization = rlyric
    end
    if yromalrc ~= "" then
        entry.wordRomanization = yromalrc
    end
    return { entry }
end

function M.recommendations(limit)
    local take = page_limit(limit, 30)
    local out = {}
    if store.cookie() ~= "" then
        local ok, body = pcall(wire.request, "/api/v3/discovery/recommend/songs", {}, "weapi")
        if ok then
            local data = type(body.data) == "table" and body.data or {}
            local rows = model.list(data.dailySongs)
            if #rows == 0 then
                rows = model.list(body.recommend)
            end
            for _, row in ipairs(model.window(rows, take, 0)) do
                local song = model.song(row, true)
                if song ~= nil then
                    out[#out + 1] = song
                end
            end
        end
    end
    if #out == 0 then
        local body = wire.request("/api/personalized/newsong", {
            type = "recommend",
            limit = take,
            areaId = 0,
        }, "weapi")
        for _, row in ipairs(model.list(body.result)) do
            if #out >= take then
                break
            end
            local value = type(row) == "table" and type(row.song) == "table" and row.song or row
            local song = model.song(value, true)
            if song ~= nil then
                out[#out + 1] = song
            end
        end
    end
    return model.window(out, take, 0)
end

function M.play_stats(limit, offset)
    local user = account.require_user()
    local take = page_limit(limit, 30)
    local skip = page_offset(offset)
    local body = wire.request("/api/v1/play/record", {
        uid = model.number(user.id, 0),
        type = 0,
    }, "weapi")
    local records = {}
    for _, item in ipairs(model.window(model.list(body.allData), take, skip)) do
        if type(item) == "table" and type(item.song) == "table" then
            local song = model.song(item.song, false)
            if song ~= nil then
                records[#records + 1] = {
                    song = song,
                    playCount = model.number(item.playCount, 0),
                }
            end
        end
    end
    return { records = records }
end

function M.scrobble(id, played_ms, submission)
    account.require_user()
    local song_id = model.remote_number(id)
    if song_id <= 0 then
        return true
    end
    local seconds = math.floor(math.max(0, model.number(played_ms, 0)) / 1000)
    local event
    if submission == false then
        event = {
            action = "startplay",
            json = host.json_encode({
                id = song_id,
                type = "song",
                mainsite = "1",
                mainsiteWeb = "1",
                content = "id=0",
            }),
        }
    else
        if seconds <= 0 then
            return true
        end
        event = {
            action = "play",
            json = host.json_encode({
                download = 0,
                ["end"] = "playend",
                id = song_id,
                sourceId = "0",
                time = seconds,
                type = "song",
                wifi = 0,
                source = "list",
                mainsite = "1",
                mainsiteWeb = "1",
                content = "id=0",
            }),
        }
    end
    wire.request("/api/feedback/weblog", {
        logs = host.json_encode({ event }),
    }, "eapi", { base_url = config.clientlog_host })
    return true
end

local function membership_now()
    if store.cookie() == "" then
        return "free"
    end
    local ok, user = pcall(account.cached)
    if ok and type(user) == "table" and type(user.membership) == "string" then
        return user.membership
    end
    return "free"
end

function M.stream(id, quality)
    local song_id = model.remote_number(id)
    if song_id <= 0 then
        error("Gateway code 70", 0)
    end
    local membership = membership_now()
    local cap = config.quality_caps[membership] or config.quality_caps.free
    local levels = config.quality.levels
    local index_of = {}
    for index, level in ipairs(levels) do
        index_of[level] = index
    end
    local requested_name = model.trim(quality):lower()
    local requested = config.quality.aliases[requested_name] or config.quality.default
    local target = math.min(index_of[requested] or index_of[config.quality.default], index_of[cap] or #levels)
    for index = target, 1, -1 do
        local level = levels[index]
        local body = wire.request("/api/song/enhance/player/url/v1", {
            ids = "[" .. model.text(song_id) .. "]",
            level = level,
            encodeType = "flac",
        }, "eapi")
        local rows = model.list(body.data)
        local item = rows[1]
        if type(item) == "table" then
            if item.freeTrialInfo ~= nil then
                error("Gateway code 70", 0)
            end
            local url = model.https(item.url)
            if url ~= nil and url ~= "" then
                local suffix = model.trim(item.type)
                if suffix == "" then
                    if level == "lossless" or level == "hires" then
                        suffix = "flac"
                    else
                        suffix = "mp3"
                    end
                end
                local result = {
                    url = url,
                    suffix = suffix,
                    transcoded = false,
                    headers = { ["Referer"] = "https://music.163.com/" },
                    quality = level,
                    membership = membership,
                }
                if suffix == "flac" then
                    result.contentType = "audio/flac"
                else
                    result.contentType = "audio/mpeg"
                end
                local bitrate = model.number(item.br, 0)
                if bitrate > 0 then
                    result.bitRate = bitrate
                end
                local size = model.number(item.size, 0)
                if size > 0 then
                    result.size = size
                end
                return result
            end
        end
    end
    error("Gateway code 70", 0)
end

return M
