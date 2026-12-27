-- NetEase → Lazer-style model normalization shared by every module.

local M = {}

function M.text(value)
    if type(value) == "string" then
        return value
    end
    if type(value) == "number" then
        if value == math.floor(value) and math.abs(value) < 1e15 then
            return string.format("%.0f", value)
        end
        return tostring(value)
    end
    return ""
end

function M.trim(value)
    local text = M.text(value)
    return text:match("^%s*(.-)%s*$") or ""
end

function M.number(value, fallback)
    if type(value) == "number" then
        return value
    end
    if type(value) == "string" then
        local parsed = tonumber(value)
        if parsed ~= nil then
            return parsed
        end
    end
    if fallback == nil then
        return 0
    end
    return fallback
end

function M.pick(value, ...)
    if type(value) ~= "table" then
        return nil
    end
    for index = 1, select("#", ...) do
        local key = select(index, ...)
        local item = value[key]
        if item ~= nil then
            return item
        end
    end
    return nil
end

function M.list(value)
    if type(value) == "table" then
        return value
    end
    return {}
end

-- Accepts plain ids and composite `provider:kind:id` ids.
function M.remote_id(value)
    if type(value) == "number" then
        return M.text(value)
    end
    local text = M.trim(value)
    if text == "" then
        return ""
    end
    local tail = text:match("([^:]+)$")
    if tail ~= nil and tail ~= "" then
        text = tail
    end
    return text
end

function M.remote_number(value)
    local id = M.remote_id(value)
    local parsed = tonumber(id)
    if parsed == nil then
        return 0
    end
    parsed = math.floor(parsed)
    if parsed <= 0 then
        return 0
    end
    return parsed
end

function M.https(value)
    local text = M.trim(value)
    if text == "" then
        return nil
    end
    if text:sub(1, 2) == "//" then
        return "https:" .. text
    end
    if text:sub(1, 7) == "http://" then
        return "https://" .. text:sub(8)
    end
    if text:sub(1, 8) ~= "https://" then
        return nil
    end
    return text
end

function M.image(value)
    local url = M.https(value)
    if url == nil then
        return nil
    end
    local cut = url:find("?", 1, true)
    if cut ~= nil then
        url = url:sub(1, cut - 1)
    end
    if url == "" then
        return nil
    end
    return url
end

function M.window(rows, limit, offset)
    local out = {}
    if type(rows) ~= "table" then
        return out
    end
    local skip = math.max(0, math.floor(M.number(offset, 0)))
    local take = math.max(0, math.floor(M.number(limit, 0)))
    local last = math.min(#rows, skip + take)
    for index = skip + 1, last do
        out[#out + 1] = rows[index]
    end
    return out
end

function M.artist(value)
    if type(value) ~= "table" then
        return nil
    end
    local id = M.remote_id(M.pick(value, "id", "userId", "artistId"))
    local name = M.trim(value.name)
    if id == "" and name == "" then
        return nil
    end
    if name == "" then
        name = id
    end
    return {
        id = id,
        name = name,
        coverUrl = M.image(M.pick(value, "coverUrl", "cover", "picUrl", "img1v1Url", "avatarUrl", "avatar")),
        description = M.text(M.pick(value, "briefDesc", "description")),
        albumCount = M.number(M.pick(value, "albumSize", "albumCount"), 0),
    }
end

local function translated_title(value, title)
    local names = {}
    for _, item in ipairs(M.list(M.pick(value, "tns", "transNames"))) do
        if type(item) == "string" and item ~= "" and item ~= title then
            names[#names + 1] = item
        end
    end
    if #names == 0 then
        return nil
    end
    return table.concat(names, " / ")
end

function M.song(value, compact)
    if type(value) ~= "table" then
        return nil
    end
    local id = M.remote_id(M.pick(value, "id", "songId", "trackId"))
    if id == "" then
        return nil
    end
    local album = M.pick(value, "al", "album")
    if type(album) ~= "table" then
        album = {}
    end
    local artists = {}
    for _, item in ipairs(M.list(M.pick(value, "ar", "artists", "singer"))) do
        if type(item) == "table" then
            if compact then
                artists[#artists + 1] = { id = M.remote_id(item.id), name = M.trim(item.name) }
            else
                local artist = M.artist(item)
                if artist ~= nil then
                    artists[#artists + 1] = artist
                end
            end
        end
    end
    local album_id = nil
    if M.number(album.id, -1) > 0 then
        album_id = M.text(album.id)
    end
    local cover = M.image(M.pick(album, "picUrl", "coverUrl", "blurPicUrl"))
    if cover == nil then
        cover = M.image(M.pick(value, "coverUrl", "picUrl"))
    end
    local title = M.trim(M.pick(value, "name", "title"))
    if title == "" then
        title = "未知歌曲"
    end
    local album_name = M.trim(M.pick(album, "name"))
    if album_name == "" then
        album_name = M.trim(M.pick(value, "albumName"))
    end
    return {
        id = id,
        title = title,
        artists = artists,
        albumId = album_id,
        albumName = album_name,
        coverUrl = cover,
        durationMs = M.number(M.pick(value, "dt", "duration", "durationMs"), 0),
        translatedTitle = translated_title(value, title),
        starred = value.starred == true,
    }
end

function M.album(value)
    if type(value) ~= "table" then
        return nil
    end
    local id = M.remote_id(M.pick(value, "id", "albumId"))
    if id == "" then
        return nil
    end
    local artists = {}
    local raw_artists = M.list(value.artists)
    if #raw_artists == 0 and type(value.artist) == "table" then
        raw_artists = { value.artist }
    end
    for _, item in ipairs(raw_artists) do
        local artist = M.artist(item)
        if artist ~= nil then
            artists[#artists + 1] = artist
        end
    end
    local publish = M.number(value.publishTime, 0)
    local year = M.number(value.year, 0)
    if year <= 0 and publish > 0 then
        year = math.floor(publish / 31556952000) + 1970
    end
    local title = M.trim(M.pick(value, "name", "title"))
    if title == "" then
        title = "未知专辑"
    end
    return {
        id = id,
        title = title,
        artists = artists,
        coverUrl = M.image(M.pick(value, "picUrl", "blurPicUrl", "coverUrl", "coverImgUrl")),
        year = year,
        publishTime = publish,
        songCount = M.number(M.pick(value, "size", "trackCount", "songCount"), 0),
        description = M.text(M.pick(value, "description", "briefDesc")),
        releaseType = M.text(value.type),
        subType = M.text(value.subType),
    }
end

function M.playlist(value, account_id)
    if type(value) ~= "table" then
        return nil
    end
    local id = M.remote_id(M.pick(value, "id", "playlistId"))
    if id == "" then
        return nil
    end
    local creator = type(value.creator) == "table" and value.creator or {}
    local owner_id = M.trim(M.pick(creator, "userId", "user_id", "id"))
    if owner_id == "" then
        owner_id = M.trim(M.pick(value, "userId", "ownerId"))
    end
    local owner_name = M.trim(M.pick(creator, "nickname", "name"))
    if owner_name == "" then
        owner_name = M.trim(M.pick(value, "ownerName", "nickname"))
    end
    if owner_name == "" then
        owner_name = "网易云音乐"
    end
    local privacy = M.number(value.privacy, 10)
    local subscribed = value.subscribed == true
    local special = M.number(value.specialType, 0)
    local description = M.trim(value.description)
    if description == "" then
        description = M.trim(M.pick(value, "copywriter", "updateFrequency"))
    end
    local title = M.trim(value.name)
    if title == "" then
        title = "未命名歌单"
    end
    return {
        id = id,
        name = title,
        description = description,
        coverUrl = M.image(M.pick(value, "coverImgUrl", "coverUrl", "picUrl")),
        songCount = M.number(M.pick(value, "trackCount", "songCount"), 0),
        owner = { id = owner_id, name = owner_name },
        writable = account_id ~= nil
            and owner_id ~= ""
            and account_id == owner_id
            and special ~= 5
            and privacy ~= 10
            and not subscribed,
        isPublic = privacy == 0 and special ~= 5 and not subscribed,
        isFavorites = special == 5,
    }
end

local comment

local function comment_list(value)
    local out = {}
    for _, item in ipairs(M.list(value)) do
        local mapped = comment(item)
        if mapped ~= nil then
            out[#out + 1] = mapped
        end
    end
    return out
end

comment = function(value)
    if type(value) ~= "table" then
        return nil
    end
    local user = type(value.user) == "table" and value.user or {}
    return {
        id = M.remote_id(value.commentId),
        content = M.text(value.content),
        author = M.text(user.nickname),
        authorId = M.text(user.userId),
        avatarUrl = M.image(M.pick(user, "avatarUrl", "avatar")),
        time = M.number(value.time, 0),
        location = M.text(value.location),
        liked = value.liked == true,
        likedCount = M.number(value.likedCount, 0),
        replies = comment_list(value.beReplied),
    }
end

M.comment = comment

function M.comment_list(value)
    return comment_list(value)
end

-- Membership from the signed-in profile. SVIP exposes a RedPlus (`redplus`)
-- right with vipCode 300. Black-vinyl / legacy VIP exposes `associator.rights`,
-- vipType 11 or 110. Music-package subscribers are treated as VIP for quality caps.
function M.membership(profile)
    if type(profile) ~= "table" then
        return "free"
    end
    local rights = type(profile.vipRights) == "table" and profile.vipRights or {}
    local redplus = type(rights.redplus) == "table" and rights.redplus or nil
    if redplus ~= nil and redplus.rights == true and M.number(redplus.vipCode, 0) == 300 then
        return "svip"
    end
    local associator = type(rights.associator) == "table" and rights.associator or nil
    if associator ~= nil and associator.rights == true then
        return "vip"
    end
    local vip_type = M.number(profile.vipType, 0)
    if vip_type == 11 or vip_type == 110 then
        return "vip"
    end
    local package = type(rights.musicPackage) == "table" and rights.musicPackage or nil
    if package ~= nil and package.rights == true and M.number(package.vipCode, 0) > 0 then
        return "vip"
    end
    return "free"
end

local function active_vip_entry(entry, expected_code, now)
    if type(entry) ~= "table" then
        return false
    end
    if entry.rights == false then
        return false
    end
    if expected_code ~= nil and M.number(entry.vipCode, 0) ~= expected_code then
        return false
    end
    if M.number(entry.vipLevel, 0) <= 0 then
        return false
    end
    local expire = M.number(entry.expireTime, 0)
    if expire > 0 and now > 0 and expire <= now then
        return false
    end
    return true
end

-- Membership from `/api/music-vip-membership/client/vip/info` (vipInfoV2),
-- which carries valid expiry times for redplus/associator/musicPackage. The
-- account profile endpoint omits `vipRights`, so use its vipType only as a
-- fallback when this lookup is unavailable.
function M.membership_info(info, fallback)
    if type(info) ~= "table" then
        return fallback or "free"
    end
    local now = M.number(info.now, 0)
    if active_vip_entry(info.redplus, 300, now) then
        return "svip"
    end
    if active_vip_entry(info.associator, nil, now) or active_vip_entry(info.musicPackage, nil, now) then
        return "vip"
    end
    if fallback == "svip" or fallback == "vip" then
        return fallback
    end
    return "free"
end

return M
