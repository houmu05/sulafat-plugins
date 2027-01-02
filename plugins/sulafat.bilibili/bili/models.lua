-- Bilibili response -> player model mapping.
local util = require("bili.util")

local M = {}

local type = type
local tostring = tostring
local mfloor = math.floor
local text_of = util.text
local num_of = util.number
local opt_num = util.opt_number
local clean_title = util.clean_title
local image_of = util.image
local parse_duration = util.parse_duration

function M.artist(mid, name)
  local id = type(mid) == "string" and mid or text_of(mid)
  return { id = id, name = clean_title(name) }
end

function M.artist_row(row)
  if type(row) ~= "table" then row = {} end
  return {
    id = text_of(row.mid),
    name = clean_title(row.uname),
    coverUrl = image_of(row.upic),
    description = text_of(row.usign),
    albumCount = 0,
  }
end

function M.artist_detail(mid, card)
  if type(card) ~= "table" then card = {} end
  local name = clean_title(card.name or card.uname)
  if name == "" then name = "B站用户" end
  return {
    id = text_of(mid),
    name = name,
    coverUrl = image_of(card.face),
    description = text_of(card.sign),
    albumCount = 0,
  }
end

-- Song shape consumed by Sulafat (`online_song_from_item`).
function M.song(item, overrides)
  if type(item) ~= "table" then item = {} end
  local bvid_raw = item.bvid or item.bv_id
  local bvid = type(bvid_raw) == "string" and bvid_raw or text_of(bvid_raw)
  if bvid == "" and overrides ~= nil then bvid = text_of(overrides.bvid) end

  local mid = item.mid
  local author = item.author
  if mid == nil or author == nil then
    local owner = item.owner
    if type(owner) == "table" then
      if mid == nil then mid = owner.mid end
      if author == nil then author = owner.name end
    end
  end
  -- Favorite folders and their playlist rows expose the uploader as
  -- `upper` (not `author`/`owner`); keep showing the UP master's name.
  if mid == nil or util.text(author) == "" then
    local upper = item.upper
    if type(upper) == "table" then
      if mid == nil then mid = upper.mid end
      if util.text(author) == "" then author = upper.name end
    end
  end

  local cover = image_of(item.pic or item.cover)
  if cover == nil and overrides ~= nil then cover = image_of(overrides.cover) end

  local duration = item.duration or item.length or item.duration_seconds
  local duration_ms = parse_duration(duration)
  if overrides ~= nil and overrides.durationMs ~= nil then
    local forced = opt_num(overrides.durationMs)
    if forced ~= nil then
      duration_ms = forced
    elseif duration_ms == 0 then
      duration_ms = num_of(overrides.durationMs, 0)
    end
  end

  local id = overrides ~= nil and overrides.id or nil
  if type(id) ~= "string" or id == "" then
    id = id ~= nil and text_of(id) or ""
    if id == "" then id = bvid end
  end

  local base_title = clean_title(item.title)
  local title = overrides ~= nil and overrides.title or nil
  if type(title) ~= "string" or title == "" then
    title = title ~= nil and text_of(title) or ""
    if title == "" then title = base_title end
  end

  local raw_parts = overrides ~= nil and overrides.parts or nil
  if raw_parts == nil then raw_parts = item.videos end
  local parts = nil
  if type(raw_parts) == "number" then
    parts = mfloor(raw_parts)
  else
    parts = opt_num(raw_parts)
  end
  if parts ~= nil and parts < 1 then parts = nil end

  -- Album name: the video itself is the "album"; expose "标题 · N P" for
  -- multi-part videos so callers can tell there are parts to pick.
  local album_base = base_title
  if album_base == "" then album_base = "B站视频" end
  local album_name = album_base
  if parts ~= nil and parts > 1 then
    album_name = album_base .. " · " .. tostring(parts) .. " P"
  end

  local artist_id = type(mid) == "string" and mid or text_of(mid)
  local artist_name = clean_title(author)
  return {
    id = id,
    title = title,
    artists = { { id = artist_id, name = artist_name } },
    albumId = bvid,
    albumName = album_name,
    coverUrl = cover,
    durationMs = duration_ms,
    contentType = "video/mp4",
  }
end

function M.playlist(folder, is_favorites, cover_override, mid)
  if type(folder) ~= "table" then folder = {} end
  local id = folder.media_id or folder.id
  local cover = image_of(cover_override)
  if cover == nil then cover = image_of(folder.cover or folder.pic) end
  local owner = text_of(mid)
  return {
    id = tostring(num_of(id, 0)),
    name = text_of(folder.title or folder.name),
    coverUrl = cover,
    songCount = num_of(folder.media_count or folder.songCount, 0),
    isFavorites = is_favorites == true,
    writable = owner ~= "",
    owner = owner ~= "" and owner or nil,
  }
end

function M.comment(item)
  if type(item) ~= "table" then item = {} end
  local member = type(item.member) == "table" and item.member or {}
  local content = item.content
  local message
  if type(content) == "table" then
    message = text_of(content.message)
  else
    message = text_of(content)
  end
  if message == "" then message = text_of(item.message) end
  return {
    id = text_of(item.rpid or item.id),
    content = message,
    author = text_of(member.uname),
    authorId = tostring(num_of(member.mid, 0)),
    avatarUrl = image_of(member.avatar),
    time = num_of(item.ctime, 0),
    liked = item.liked == true,
    likedCount = num_of(item.like, 0),
    replies = {},
  }
end

return M
