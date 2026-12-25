-- Social: comments, comment likes, listen-together room ops, play activity.

local account = require("ncm.account")
local model = require("ncm.model")
local wire = require("ncm.wire")

local M = {}

local function arg(args, ...)
    return model.pick(args or {}, ...)
end

local function page_number(value, fallback, low, high)
    local parsed = tonumber(value)
    if parsed == nil then
        parsed = fallback
    end
    parsed = math.floor(parsed)
    if parsed < low then
        parsed = low
    end
    if parsed > high then
        parsed = high
    end
    return parsed
end

function M.comments(id, limit, offset)
    local song_id = model.remote_number(id)
    if song_id <= 0 then
        error("Gateway code 70", 0)
    end
    local take = page_number(limit, 20, 1, 100)
    local skip = page_number(offset, 0, 0, 1000000)
    local thread = "R_SO_4_" .. model.text(song_id)
    local body = wire.request("/api/v1/resource/comments/" .. thread, {
        rid = song_id,
        limit = take,
        offset = skip,
        beforeTime = 0,
    }, "weapi")
    local data = type(body.data) == "table" and body.data or {}
    local hot = model.comment_list(data.hotComments)
    local latest = model.comment_list(data.comments)
    local more = data.more == true or data.hasMore == true or #latest >= take
    return {
        hot = hot,
        latest = latest,
        total = model.number(data.total, 0),
        hasMore = more,
    }
end

function M.set_comment_liked(id, comment_id, liked)
    account.require_user()
    local song_id = model.remote_number(id)
    local comment = model.remote_number(comment_id)
    if song_id <= 0 or comment <= 0 then
        error("Gateway code 70", 0)
    end
    local action = liked == false and "unlike" or "like"
    wire.request("/api/v1/comment/" .. action, {
        threadId = "R_SO_4_" .. model.text(song_id),
        commentId = comment,
    }, "weapi")
    return true
end

local function mobile_eapi(path, payload)
    return wire.request(path, payload, "eapi", { client = "mobile" })
end

local function accepted(body)
    if type(body) ~= "table" then
        return false
    end
    local code = tonumber(body.code)
    if code ~= nil and math.floor(code) ~= 200 then
        return false
    end
    local result = body.result
    if result == nil then
        return true
    end
    if result == true then
        return true
    end
    if type(result) == "number" then
        return result ~= 0
    end
    if type(result) == "string" then
        return result ~= "" and result ~= "0" and result ~= "false"
    end
    if type(result) == "table" then
        return result.success ~= false
    end
    return false
end

local function first_text(candidates)
    for _, value in ipairs(candidates) do
        local text = model.trim(value)
        if text ~= "" then
            return text
        end
    end
    return ""
end

local function merge_missing(target, source)
    if type(target) ~= "table" or type(source) ~= "table" then
        return target
    end
    for key, value in pairs(source) do
        if target[key] == nil then
            target[key] = value
        end
    end
    return target
end

local function room_members(raw)
    local out = {}
    for _, item in ipairs(model.list(raw)) do
        if type(item) == "table" then
            local user = type(item.user) == "table" and item.user or item
            local id = model.remote_id(model.pick(user, "userId", "id"))
            local name = model.trim(model.pick(user, "nickname", "name"))
            if id ~= "" or name ~= "" then
                out[#out + 1] = {
                    id = id,
                    name = name ~= "" and name or id,
                    avatarUrl = model.image(model.pick(user, "avatarUrl", "avatar")),
                }
            end
        end
    end
    return out
end

local function room_playlist(raw)
    local out = {}
    for _, item in ipairs(model.list(raw)) do
        local value = item
        if type(item) == "table" then
            if type(item.songInfo) == "table" then
                value = item.songInfo
            elseif type(item.song) == "table" then
                value = item.song
            end
        end
        local song = model.song(value, true)
        if song ~= nil then
            out[#out + 1] = song
        end
    end
    return out
end

local function room_view(body)
    local data = type(body) == "table" and body or {}
    local room = type(data.room) == "table" and data.room or {}
    local members_raw = model.list(data.members)
    if #members_raw == 0 then
        members_raw = model.list(room.members)
    end
    local playlist_raw = model.list(data.playlist)
    if #playlist_raw == 0 then
        playlist_raw = model.list(room.playlist)
    end
    local view = {
        code = math.floor(model.number(data.code, 200)),
        roomId = first_text({ data.roomId, room.roomId, data.id, room.id }),
        inviterId = first_text({ data.inviterId, room.inviterId }),
        songId = first_text({ data.songId, room.songId, data.currentSongId, room.currentSongId }),
        playStatus = first_text({ data.playStatus, room.playStatus }),
        progress = model.number(
            model.pick(data, "progress", "playProgress") or model.pick(room, "progress", "playProgress"),
            0
        ),
        syncTime = model.number(model.pick(data, "syncTime") or model.pick(room, "syncTime"), 0),
        playlistVersion = first_text({
            data.playlistVersion,
            room.playlistVersion,
            data.version,
            room.version,
        }),
        members = room_members(members_raw),
        playlist = room_playlist(playlist_raw),
    }
    if data.command ~= nil then
        view.command = data.command
    end
    return view
end

function M.listen_together(operation, args)
    args = type(args) == "table" and args or {}
    local name = model.trim(operation):lower()
    local room = model.trim(arg(args, "roomId", "room_id"))

    local function room_required()
        if room == "" then
            error("Gateway code 400", 0)
        end
        return room
    end

    if name == "" or name == "create" or name == "createmulti" or name == "create_multi" then
        local refer = model.trim(arg(args, "refer"))
        if refer == "" then
            refer = "songplay_more"
        end
        return room_view(mobile_eapi("/api/listen/together/room/create", { refer = refer }))
    end
    if name == "status" then
        if room == "" then
            return room_view(mobile_eapi("/api/listen/together/status/get", {}))
        end
        local status = mobile_eapi("/api/listen/together/status/get", { roomId = room })
        local ok, playlist = pcall(mobile_eapi, "/api/listen/together/sync/playlist/get", { roomId = room })
        if ok and type(playlist) == "table" then
            merge_missing(status, playlist)
        end
        return room_view(status)
    end
    if name == "join" then
        room_required()
        local body = mobile_eapi("/api/listen/together/play/invitation/accept", {
            refer = "inbox_invite",
            roomId = room,
            inviterId = model.remote_number(arg(args, "inviterId", "inviter_id")),
        })
        return room_view(body)
    end
    if name == "leave" or name == "end" then
        room_required()
        local body = mobile_eapi("/api/listen/together/end/v2", { roomId = room })
        if accepted(body) then
            return true
        end
        return room_view(body)
    end
    if name == "heartbeat" or name == "heart_beat" then
        room_required()
        local body = mobile_eapi("/api/listen/together/heartbeat", {
            roomId = room,
            songId = model.remote_number(arg(args, "songId", "song_id")),
            playStatus = model.text(arg(args, "playStatus", "play_status")),
            progress = model.number(arg(args, "progress"), 0),
            playlistVersion = model.text(arg(args, "playlistVersion", "playlist_version")),
            roomIdList = { room },
        })
        return accepted(body)
    end
    if name == "command" or name == "playcommand" or name == "play_command" or name == "sendcommand" or name == "send_command" then
        room_required()
        local user = account.require_user()
        local command = arg(args, "command", "commandInfo", "command_info")
        if type(command) ~= "table" then
            error("Gateway code 400", 0)
        end
        local payload = {}
        for key, value in pairs(command) do
            payload[key] = value
        end
        local user_id = model.number(user.id, 0)
        if payload.userId == nil then
            payload.userId = user_id
        end
        if payload.clientSeq == nil then
            payload.clientSeq = model.number(arg(args, "clientSeq", "client_seq"), 0)
        end
        if payload.serverSeq == nil then
            payload.serverSeq = model.number(arg(args, "serverSeq", "server_seq"), 0)
        end
        if payload.ignoreUserId == nil then
            payload.ignoreUserId = { user_id }
        end
        local body = mobile_eapi("/api/listen/together/play/command/report", {
            roomId = room,
            commandInfo = host.json_encode(payload),
        })
        return accepted(body)
    end
    if name == "syncplaylist" or name == "sync_playlist" then
        room_required()
        local body = mobile_eapi("/api/listen/together/sync/playlist/get", { roomId = room })
        return room_view(body)
    end
    if name == "synclist" or name == "sync_list" then
        room_required()
        local version = arg(args, "playlistVersion", "playlist_version", "version")
        local songs = arg(args, "playlist", "songs", "commands")
        local param = host.json_encode({
            version = model.text(version),
            playlist = model.list(songs),
        })
        local body = mobile_eapi("/api/listen/together/sync/list/command/report", {
            roomId = room,
            playlistParam = param,
        })
        return accepted(body)
    end
    if name == "commands" or name == "listcommands" or name == "list_commands" then
        room_required()
        local body = mobile_eapi("/api/listen/together/play/command/list", {
            roomId = room,
            since = model.number(arg(args, "since"), 0),
            limit = 1,
        })
        return {
            code = math.floor(model.number(body.code, 200)),
            commands = model.list(body.commands or body.data),
        }
    end
    error("unsupported room operation: " .. tostring(operation), 0)
end

function M.play_activity(args)
    args = type(args) == "table" and args or {}
    local user = account.require_user()
    local song_id = model.remote_number(arg(args, "songId", "id"))
    if song_id <= 0 then
        return nil
    end
    local action = model.trim(arg(args, "action"))
    if action == "" then
        action = "start"
    end
    local listened_ms = math.max(0, model.number(arg(args, "listenedMs", "playedMs", "played_ms"), 0))
    local duration_ms = math.max(0, model.number(arg(args, "durationMs", "duration_ms"), 0))
    local event = {
        id = song_id,
        type = "song",
        mainsite = "1",
        mainsiteWeb = "1",
        content = "id=0",
        action = action,
        listenedMs = listened_ms,
        durationMs = duration_ms,
        time = host.now(),
        userId = model.number(user.id, 0),
    }
    local logs = host.json_encode({
        { action = "play", json = host.json_encode(event), time = host.now() },
    })
    pcall(wire.request, "/api/feedback/weblog", { logs = logs }, "weapi")
    return { code = 200, songId = song_id, action = action }
end

return M
