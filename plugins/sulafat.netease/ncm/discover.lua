-- Discovery surfaces: home feed, charts and radio modes.

local catalog = require("ncm.catalog")
local config = require("ncm.config")
local model = require("ncm.model")
local store = require("ncm.store")
local wire = require("ncm.wire")

local M = {}

local function try_request(path, payload, mode)
    local ok, body = pcall(wire.request, path, payload, mode)
    if ok and type(body) == "table" then
        return body
    end
    return {}
end

local function rows_of(body, key)
    if type(body) ~= "table" then
        return {}
    end
    return model.list(body[key])
end

local function map_songs(rows, unwrap)
    local out = {}
    for _, row in ipairs(rows) do
        local value = row
        if unwrap and type(row) == "table" and type(row.song) == "table" then
            value = row.song
        end
        local song = model.song(value, true)
        if song ~= nil then
            out[#out + 1] = song
        end
    end
    return out
end

local function map_playlists(rows, account_id)
    local out = {}
    for _, row in ipairs(rows) do
        local playlist = model.playlist(row, account_id)
        if playlist ~= nil then
            out[#out + 1] = playlist
        end
    end
    return out
end

local function map_albums(rows)
    local out = {}
    for _, row in ipairs(rows) do
        local album = model.album(row)
        if album ~= nil then
            out[#out + 1] = album
        end
    end
    return out
end

local function append_unique_songs(out, songs, seen, limit)
    for _, song in ipairs(songs) do
        if limit ~= nil and #out >= limit then
            return
        end
        if seen == nil or not seen[song.id] then
            if seen ~= nil then
                seen[song.id] = true
            end
            out[#out + 1] = song
        end
    end
end

local function albums_from_songs(songs)
    local out = {}
    local seen = {}
    for _, song in ipairs(songs) do
        if song.albumId ~= nil and song.albumId ~= "" and not seen[song.albumId] then
            seen[song.albumId] = true
            out[#out + 1] = {
                id = song.albumId,
                title = song.albumName ~= "" and song.albumName or "未知专辑",
                artists = song.artists or {},
                coverUrl = song.coverUrl,
                year = 0,
                publishTime = 0,
                songCount = 0,
                description = "",
                releaseType = "",
                subType = "",
            }
        end
    end
    return out
end

function M.home_feed()
    local signed_in = store.cookie() ~= ""
    local quick = map_songs(
        rows_of(try_request("/api/personalized/newsong", {
            type = "recommend",
            limit = 20,
            areaId = 0,
        }, "weapi"), "result"),
        true
    )
    local daily = {}
    if signed_in then
        local body = try_request("/api/v3/discovery/recommend/songs", {}, "weapi")
        local data = type(body.data) == "table" and body.data or {}
        local rows = model.list(data.dailySongs)
        if #rows == 0 then
            rows = model.list(body.recommend)
        end
        daily = map_songs(rows, false)
    end
    if #quick == 0 then
        quick = model.window(daily, 8, 0)
    end
    quick = model.window(quick, 20, 0)

    local top = map_playlists(
        model.window(rows_of(try_request("/api/playlist/list", {
            cat = "全部",
            order = "hot",
            limit = 12,
            offset = 0,
            total = true,
        }, "weapi"), "playlists"), 12, 0),
        nil
    )

    local recommended = map_playlists(
        model.window(rows_of(try_request("/api/v1/discovery/recommend/resource", {}, "weapi"), "recommend"), 8, 0),
        nil
    )
    if #recommended == 0 then
        recommended = map_playlists(
            model.window(rows_of(try_request("/api/personalized/playlist", {
                limit = 12,
                total = true,
                n = 1000,
            }, "weapi"), "result"), 8, 0),
            nil
        )
    end
    if #recommended == 0 then
        recommended = top
    end

    local albums = map_albums(
        model.window(rows_of(try_request("/api/album/new", {
            area = "ALL",
            limit = 18,
            offset = 0,
            total = true,
        }, "weapi"), "albums"), 12, 0)
    )
    if #albums == 0 then
        albums = albums_from_songs(quick)
    end

    local editorial = map_playlists(
        model.window(rows_of(try_request("/api/user/playlist", {
            uid = config.editorial_uid,
            limit = 24,
            offset = 0,
        }, "weapi"), "playlist"), 12, 0),
        nil
    )
    if #editorial == 0 then
        editorial = map_playlists(
            model.window(rows_of(try_request("/api/playlist/highquality/list", {
                cat = "全部",
                limit = 12,
                lasttime = 0,
                total = true,
            }, "weapi"), "playlists"), 12, 0),
            nil
        )
    end
    if #editorial == 0 then
        editorial = top
    end

    local featured = nil
    if #albums > 0 then
        featured = albums[1]
    elseif #quick > 0 and quick[1].albumId ~= nil and quick[1].albumId ~= "" then
        featured = albums_from_songs({ quick[1] })[1]
    end
    local featured_songs = {}
    if featured ~= nil and featured.id ~= "" then
        local ok, songs = pcall(catalog.album_songs, featured.id, 8, 0)
        if ok then
            featured_songs = model.window(songs, 8, 0)
        end
    end

    if #quick == 0 and #daily == 0 and #recommended == 0 and #albums == 0 and #editorial == 0 then
        error("Gateway code 70", 0)
    end

    return {
        quick = quick,
        daily = daily,
        recommended = recommended,
        playlists = top,
        albums = albums,
        editorialPlaylists = editorial,
        featured = featured,
        featuredSongs = featured_songs,
    }
end

function M.charts()
    local body = wire.request("/api/toplist/detail", {}, "weapi")
    local rows = model.window(model.list(body.list), config.max_charts, 0)
    local out = {}
    for _, row in ipairs(rows) do
        local playlist = model.playlist(row, nil)
        if playlist ~= nil then
            if playlist.description == "" then
                playlist.description = model.trim(row.updateFrequency)
            end
            out[#out + 1] = playlist
        end
    end
    return out
end

local function radio_personal(take)
    local out = {}
    local seen = {}
    for _ = 1, 4 do
        local body = try_request("/api/v1/radio/get", {}, "weapi")
        local rows = model.list(body.data)
        local before = #out
        append_unique_songs(out, map_songs(rows, false), seen, take)
        if #out == before or #out >= take then
            break
        end
    end
    return model.window(out, take, 0)
end

local function radio_heart(seed, playlist_id, take)
    local song_id = model.remote_number(seed)
    if song_id <= 0 and playlist_id ~= nil and playlist_id ~= "" then
        local ok, songs = pcall(catalog.playlist_songs, playlist_id, 1, 0)
        if ok and #songs > 0 then
            song_id = model.remote_number(songs[1].id)
        end
    end
    if song_id <= 0 then
        return {}
    end
    local ok, body = pcall(wire.request, "/api/playmode/intelligence/list", {
        songId = song_id,
        type = "fromPlayOne",
        playlistId = playlist_id ~= nil and model.remote_number(playlist_id) or 0,
        startMusicId = song_id,
        count = take,
    }, "eapi")
    if ok and type(body) == "table" then
        local songs = {}
        for _, row in ipairs(model.list(body.data)) do
            local value = row
            if type(row) == "table" then
                if type(row.songInfo) == "table" then
                    value = row.songInfo
                elseif type(row.song) == "table" then
                    value = row.song
                end
            end
            local song = model.song(value, true)
            if song ~= nil then
                songs[#songs + 1] = song
            end
        end
        if #songs > 0 then
            return model.window(songs, take, 0)
        end
    end
    if playlist_id ~= nil and playlist_id ~= "" then
        local ok_fallback, songs = pcall(catalog.playlist_songs, playlist_id, take, 0)
        if ok_fallback then
            return songs
        end
    end
    return {}
end

local function radio_artist(seed, take)
    local artist_id = model.remote_number(seed)
    if artist_id <= 0 then
        return {}
    end
    local artist_ids = { artist_id }
    local similar = try_request("/api/discovery/simiArtist", { artistid = artist_id }, "weapi")
    for _, row in ipairs(rows_of(similar, "artists")) do
        if #artist_ids >= 6 then
            break
        end
        local value = type(row) == "table" and row.id or row
        local numeric = model.remote_number(value)
        if numeric > 0 then
            local duplicate = false
            for _, existing in ipairs(artist_ids) do
                if existing == numeric then
                    duplicate = true
                    break
                end
            end
            if not duplicate then
                artist_ids[#artist_ids + 1] = numeric
            end
        end
    end
    local groups = {}
    for _, numeric in ipairs(artist_ids) do
        local body = try_request("/api/artist/top/song", { id = numeric }, "weapi")
        groups[#groups + 1] = map_songs(model.list(body.songs), false)
    end
    local out = {}
    local seen = {}
    local progressed = true
    local index = 1
    while #out < take and progressed do
        progressed = false
        for _, group in ipairs(groups) do
            if index <= #group then
                progressed = true
                local song = group[index]
                if not seen[song.id] then
                    seen[song.id] = true
                    out[#out + 1] = song
                    if #out >= take then
                        break
                    end
                end
            end
        end
        index = index + 1
    end
    return out
end

function M.radio(kind, seed, playlist_id, limit)
    local take = tonumber(limit)
    if take == nil or take <= 0 then
        take = 30
    end
    take = math.floor(take)
    if take > 200 then
        take = 200
    end
    local name = model.trim(kind):lower()
    if name == "" or name == "personal" then
        return radio_personal(take)
    elseif name == "heart" then
        return radio_heart(seed, playlist_id, take)
    elseif name == "artist" then
        return radio_artist(seed, take)
    end
    return {}
end

return M
