-- Catalog operations: search, detail, playlists/favorites, discovery, comments.
local http = require("bili.http")
local wbi = require("bili.wbi")
local util = require("bili.util")
local store = require("bili.store")
local models = require("bili.models")
local auth = require("bili.auth")
local stream = require("bili.stream")
local lyrics = require("bili.lyrics")
local pager = require("bili.pager")
local ids = require("bili.ids")
local errors = require("bili.errors")

local M = {}

local AID_CACHE_LIMIT = 512
local aid_cache = {}
local aid_order = {}

local function aid_remember(bvid, aid)
  if type(bvid) ~= "string" or bvid == "" then return end
  if type(aid) ~= "number" or aid <= 0 then return end
  if aid_cache[bvid] == nil then
    aid_order[#aid_order + 1] = bvid
    while #aid_order > AID_CACHE_LIMIT do
      local oldest = table.remove(aid_order, 1)
      aid_cache[oldest] = nil
    end
  end
  aid_cache[bvid] = aid
end

local function reset_pager_and_aid()
  pager.reset()
  aid_cache = {}
  aid_order = {}
end

store.on_reset(reset_pager_and_aid)
store.on_cache_clear(reset_pager_and_aid)

local function data_of(body)
  if type(body) ~= "table" or type(body.data) ~= "table" then return {} end
  return body.data
end

local function max_number(a, b)
  local left = util.number(a, 0)
  local right = util.number(b, 0)
  if left > right then return left end
  return right
end

local INVALID_TITLES = {
  ["已失效视频"] = true,
  ["已删除视频"] = true,
  ["已下线视频"] = true,
}

-- A favorite/playlist entry is unavailable when its attribute bit 0 is set
-- or when the platform only returns the "已失效视频" placeholder.
local function unavailable(item)
  if type(item) ~= "table" then return true end
  if util.number(item.attr, 0) % 2 == 1 then return true end
  return INVALID_TITLES[util.clean_title(item.title)] == true
end

local function song_rows(rows)
  local out = {}
  local source = util.list(rows)
  local overrides = { id = "" }
  for index = 1, #source do
    local item = source[index]
    if type(item) == "table" and not unavailable(item) then
      local bvid = util.text(item.bvid or item.bv_id)
      if bvid ~= "" then
        if type(item.aid) == "number" and item.aid > 0 then
          aid_remember(bvid, item.aid)
        end
        local cid = util.text(item.cid)
        overrides.id = cid == "" and bvid or (bvid .. ":" .. cid)
        local song = models.song(item, overrides)
        song.albumId = bvid
        out[#out + 1] = song
      end
    end
  end
  return out
end

-- ---------------------------------------------------------------------------
-- Search and detail
-- ---------------------------------------------------------------------------

local SEARCH_ROW_CEILING = 35
local SEARCH_PAGE_SIZE = SEARCH_ROW_CEILING

local function wants_search_type(types, name)
  if type(types) ~= "table" then return true end
  local count = 0
  for key in pairs(types) do
    if type(key) == "number" then count = count + 1 end
  end
  if count == 0 then return true end
  for _, item in ipairs(types) do
    if item == name then return true end
  end
  return false
end

function M.search(query, limit, offset, types)
  local keyword = util.text(query)
  if keyword == "" then return { songs = {}, albums = {}, artists = {}, playlists = {} } end
  local asked = util.number(limit, 30)
  if asked < 1 then asked = 30 end
  local want = asked
  if want > SEARCH_ROW_CEILING then want = SEARCH_ROW_CEILING end
  local skip = util.number(offset, 0)
  if skip < 0 then skip = 0 end
  local cap = SEARCH_PAGE_SIZE
  local hops = pager.hops(skip, want, cap)

  local songs = {}
  if wants_search_type(types, "songs") then
    songs = pager.walk("search:video:" .. keyword, function(pn)
      local body = wbi.get("/x/web-interface/wbi/search/type", {
        search_type = "video", keyword = keyword, page = pn, page_size = cap,
      })
      local data = data_of(body)
      return song_rows(data.result), util.opt_number(data.numResults)
    end, want, skip, hops, nil, { cap = cap, budget = pager.SIGNED_BUDGET })
  end

  local artists = {}
  if wants_search_type(types, "artists") then
    artists = pager.walk("search:user:" .. keyword, function(pn)
      local body = wbi.get("/x/web-interface/wbi/search/type", {
        search_type = "bili_user", keyword = keyword, page = pn, page_size = cap,
      })
      local data = data_of(body)
      return util.map_rows(util.list(data.result), models.artist_row),
             util.opt_number(data.numResults)
    end, want, skip, hops, nil, { cap = cap, budget = pager.SIGNED_BUDGET })
  end

  return {
    songs = songs, albums = {}, artists = artists, playlists = {},
  }
end

function M.song(id)
  local bvid, cid = ids.parse(id)
  local body = http.view(bvid)
  local data = data_of(body)
  local pages = util.list(data.pages)
  local part = nil
  local part_index = 1
  for index = 1, #pages do
    if cid ~= "" and util.text(pages[index].cid) == cid then
      part = pages[index]
      part_index = index
      break
    end
  end
  if cid ~= "" and part == nil then errors.throw("notfound") end
  if part == nil and #pages > 0 then part = pages[1] end

  local song = models.song(data, {
    id = ids.format(bvid, cid),
    title = part ~= nil and cid ~= "" and util.text(part.part) or "",
    durationMs = part ~= nil and cid ~= "" and
                 (util.number(part.duration, 0) * 1000) or nil,
    parts = #pages > 0 and #pages or nil,
  })
  song.extra = {
    cid = part ~= nil and util.text(part.cid) or "",
    parts = #pages,
    part = part_index,
    desc = util.text(data.desc),
  }
  return song
end

function M.album(id)
  local bvid = ids.parse(id)
  local body = http.view(bvid)
  local data = data_of(body)
  local pages = util.list(data.pages)
  local owner = type(data.owner) == "table" and data.owner or {}
  return {
    id = bvid,
    title = util.clean_title(util.text(data.title)),
    coverUrl = util.image(util.field(data, "pic", "cover")),
    songCount = #pages,
    artists = { models.artist(owner.mid, owner.name) },
  }
end

local ALBUM_SONG_CEILING = 100

function M.album_songs(id, limit, offset)
  local bvid = ids.parse(id)
  local body = http.view(bvid)
  local data = data_of(body)
  local pages = util.list(data.pages)
  local want = util.number(limit, 100)
  if want < 1 then want = 100 end
  if want > ALBUM_SONG_CEILING then want = ALBUM_SONG_CEILING end
  local skip = util.number(offset, 0)
  if skip < 0 then skip = 0 end

  local mappable = {}
  for index = 1, #pages do
    local page = pages[index]
    if type(page) == "table" and util.text(page.cid) ~= "" then
      mappable[#mappable + 1] = page
    end
  end
  local rows = pager.slice(mappable, want, skip)

  local owner = type(data.owner) == "table" and data.owner or {}
  local album_base = util.clean_title(util.text(data.title))
  if album_base == "" then album_base = "B站视频" end
  local album_name = album_base
  if #pages > 1 then
    album_name = album_base .. " · " .. tostring(#pages) .. " P"
  end
  local artists = { models.artist(owner.mid, owner.name) }
  local cover = util.image(util.field(data, "pic", "cover"))
  local multi = #mappable > 1
  local out = {}
  for index = 1, #rows do
    local page = rows[index]
    local cid = util.text(page.cid)
    local part = util.text(page.part)
    local title
    if part ~= "" and multi then
      title = util.clean_title("P" .. tostring(util.number(page.page, index + skip)) .. " " .. part)
    else
      title = album_base
    end
    out[#out + 1] = {
      id = ids.format(bvid, cid),
      title = title,
      artists = artists,
      albumId = bvid,
      albumName = album_name,
      coverUrl = cover,
      durationMs = util.parse_duration(page.duration),
      contentType = "video/mp4",
    }
  end
  return out
end

function M.stream(id, quality, cid)
  return stream.stream(id, quality, cid)
end

function M.lyrics(id)
  return lyrics.lyrics(id)
end

-- ---------------------------------------------------------------------------
-- Favorites / playlists
-- ---------------------------------------------------------------------------

local function current_mid()
  if store.mid == nil or store.mid <= 0 then auth.require_user() end
  return store.mid
end

local function folder_is_default(folder)
  local title = util.text(util.field(folder, "title", "name"))
  return string.find(title, "默认收藏夹", 1, true) ~= nil or
         util.number(util.field(folder, "media_id", "id"), 0) == 0
end

local function folder_id(folder)
  return util.text(util.field(folder, "media_id", "id"))
end

local FOLDERS_TTL_MS = 5 * 60 * 1000
local folders_cache = nil

local function reset_folder_caches()
  folders_cache = nil
end

store.on_reset(reset_folder_caches)
store.on_cache_clear(reset_folder_caches)

local function folder_rows_cached(mid)
  if folders_cache ~= nil and folders_cache.mid == mid and
     host.now() - folders_cache.at < FOLDERS_TTL_MS then
    return folders_cache.rows
  end
  local body = http.get("/x/v3/fav/folder/created/list-all", { up_mid = mid })
  local rows = util.list(data_of(body).list)
  folders_cache = { mid = mid, rows = rows, at = host.now() }
  return rows
end

function M.playlists(limit, offset)
  if store.cookie() == "" then return {} end
  local mid = current_mid()
  local rows = folder_rows_cached(mid)
  local page = pager.slice(rows, limit, offset)
  return util.map_rows(page, function(item)
    return models.playlist(item, folder_is_default(item), nil, mid)
  end)
end

local function folder_page(key, load, limit, offset, cap, budget)
  local want = util.number(limit, 50)
  if want < 1 then want = 50 end
  local skip = util.number(offset, 0)
  if skip < 0 then skip = 0 end
  local hops = pager.hops(skip, want, cap)
  local rows, _, truncated = pager.walk(key, load, want, skip, hops, nil, {
    cap = cap, budget = budget,
  })
  local out = song_rows(rows)
  if truncated and #out < want then errors.throw("transient") end
  return out
end

local CHART_TTL_MS = 6 * 60 * 60 * 1000
local CHART_LIMIT = 8
local CHART_RID = "0"
local MUSIC_CHART_RID = "3"
local chart_cache = {}
local chart_order = {}

local function reset_chart_cache()
  chart_cache = {}
  chart_order = {}
end

store.on_reset(reset_chart_cache)
store.on_cache_clear(reset_chart_cache)

local function chart_key(rid) return "chart:" .. rid end

local function chart_get(rid)
  local entry = chart_cache[chart_key(rid)]
  if entry == nil then return nil end
  if host.now() - entry.at >= CHART_TTL_MS then
    chart_cache[chart_key(rid)] = nil
    return nil
  end
  return entry.rows
end

local function chart_put(rid, rows)
  local key = chart_key(rid)
  if chart_cache[key] == nil then
    chart_order[#chart_order + 1] = key
    while #chart_order > CHART_LIMIT do
      local oldest = table.remove(chart_order, 1)
      chart_cache[oldest] = nil
    end
  end
  chart_cache[key] = { rows = rows, at = host.now() }
end

local function chart_raw(rid)
  local cached = chart_get(rid)
  if cached ~= nil then return cached end
  local body = http.get("/x/web-interface/ranking/v2", { rid = rid, type = "all" })
  local rows = util.list(data_of(body).list)
  chart_put(rid, rows)
  return rows
end

local function chart_rows(rid)
  return song_rows(chart_raw(rid))
end

local function is_chart(id)
  return string.sub(id, 1, 6) == "chart:"
end

function M.playlist_songs(id, limit, offset)
  local media = util.text(id)
  if is_chart(media) then
    local rid = string.sub(media, 7)
    if rid == "" then errors.throw("param") end
    return pager.slice(chart_rows(rid), limit, offset)
  end
  return folder_page("fav:" .. media, function(pn)
    local body = http.get("/x/v3/fav/resource/list", {
      media_id = media, pn = pn, ps = 40, order = "mtime", type = 0,
    })
    local data = data_of(body)
    local info = type(data.info) == "table" and data.info or {}
    return util.list(data.medias), util.opt_number(info.media_count)
  end, limit, offset, 40, pager.PLAINTEXT_BUDGET)
end

local FAVORITES_CEILING = 120

function M.favorites(limit, offset)
  if store.cookie() == "" then return {} end
  local mid = current_mid()
  local rows = folder_rows_cached(mid)
  local default_id = nil
  for index = 1, #rows do
    if folder_is_default(rows[index]) then
      default_id = folder_id(rows[index])
      break
    end
  end
  if default_id == nil or default_id == "" then return {} end
  local want = util.number(limit, 50)
  if want < 1 then want = 50 end
  -- Sulafat asks for one large page (limit=1000); cap it so a single call stays
  -- well inside the plugin instruction/wall budget.
  if want > FAVORITES_CEILING then want = FAVORITES_CEILING end
  return folder_page("fav:" .. default_id, function(pn)
    local page_body = http.get("/x/v3/fav/resource/list", {
      media_id = default_id, pn = pn, ps = 40, order = "mtime", type = 0,
    })
    local data = data_of(page_body)
    local info = type(data.info) == "table" and data.info or {}
    return util.list(data.medias), util.opt_number(info.media_count)
  end, want, offset, 40, pager.PLAINTEXT_BUDGET)
end

local function aid_of(bvid)
  local cached = aid_cache[bvid]
  if cached ~= nil then return cached end
  local view = http.view(bvid)
  local aid = util.number(data_of(view).aid, 0)
  if aid <= 0 then error("Gateway code -400", 0) end
  aid_remember(bvid, aid)
  return aid
end

function M.set_favorite(id, favorite)
  auth.require_user()
  local bvid = ids.parse(id)
  local aid = aid_of(bvid)
  local rows = folder_rows_cached(store.mid)
  local default_id = nil
  for index = 1, #rows do
    if folder_is_default(rows[index]) then
      default_id = folder_id(rows[index])
      break
    end
  end
  if default_id == nil or default_id == "" then error("Gateway code -400", 0) end
  local field = favorite and "add_media_ids" or "del_media_ids"
  http.post("/x/v3/fav/resource/deal", {
    rid = aid,
    type = 2,
    [field] = default_id,
    csrf = store.csrf(),
  })
  pager.reset("fav:" .. default_id)
  return true
end

local ADD_BUDGET = 20

function M.add_to_playlist(playlist, songs)
  auth.require_user()
  local media = util.text(playlist)
  if media == "" then errors.throw("param") end
  if is_chart(media) then errors.throw("param") end
  local list = util.list(songs)
  local count = #list
  if count == 0 then errors.throw("param") end
  if count > ADD_BUDGET then errors.throw("param") end

  local seen = {}
  local aids = {}
  for index = 1, count do
    local bvid = ids.parse(list[index])
    if seen[bvid] ~= true then
      seen[bvid] = true
      aids[#aids + 1] = aid_of(bvid)
    end
  end

  http.post("/x/v3/fav/resource/deal", {
    rid = table.concat(aids, ","),
    type = 2,
    add_media_ids = media,
    csrf = store.csrf(),
  })
  pager.reset("fav:" .. media)
  return true
end

function M.create_playlist(name, is_public)
  auth.require_user()
  local title = util.trim(util.text(name))
  if title == "" then errors.throw("param") end
  local body = http.post("/x/v3/fav/folder/add", {
    title = title,
    privacy = is_public and 0 or 1,
    csrf = store.csrf(),
  })
  local data = data_of(body)
  local id = util.text(util.field(data, "id", "media_id"))
  if id == "" then errors.throw("transient") end
  folders_cache = nil
  pager.reset()
  return models.playlist(data, false, nil, store.mid)
end

-- ---------------------------------------------------------------------------
-- Artist (uploader) pages
-- ---------------------------------------------------------------------------

local BLOCKED = { forbidden = true, ratelimit = true }

function M.artist_songs(id, limit, offset)
  local mid = util.text(id)
  local ok, rows = pcall(folder_page, "arc:" .. mid, function(pn)
    local body = wbi.get("/x/space/wbi/arc/search", {
      mid = mid, ps = 50, pn = pn, order = "pubdate",
    })
    local data = data_of(body)
    local page = type(data.page) == "table" and data.page or {}
    return util.list((data.list or {}).vlist), util.opt_number(page.count)
  end, limit, offset, 50, pager.SIGNED_BUDGET)
  if ok then return rows end
  if BLOCKED[errors.kind_from(rows)] then return {} end
  error(rows, 0)
end

function M.artist(id)
  local mid = util.text(id)
  local ok, body = pcall(http.get, "/x/web-interface/card", { mid = mid })
  local card = {}
  if ok and type(body.data) == "table" and type(body.data.card) == "table" then
    card = body.data.card
  end
  return models.artist_detail(mid, card)
end

function M.artist_albums()
  return {}
end

-- ---------------------------------------------------------------------------
-- Multi-part videos as albums / discovery
-- ---------------------------------------------------------------------------

local ALBUM_TTL_MS = 6 * 60 * 60 * 1000
local MUSIC_PID_V2 = 1003
local album_cache = {}
local popular_cache = nil

local function reset_album_and_popular()
  album_cache = {}
  popular_cache = nil
end

store.on_reset(reset_album_and_popular)
store.on_cache_clear(reset_album_and_popular)

local function popular_rows()
  if popular_cache ~= nil and host.now() - popular_cache.at < ALBUM_TTL_MS then
    return popular_cache.rows
  end
  local body = http.get("/x/web-interface/popular", { ps = 20, pn = 1 })
  local rows = util.list(data_of(body).list)
  popular_cache = { rows = rows, at = host.now() }
  return rows
end

local function album_from_row(item, require_music_zone)
  local bvid = util.text(item.bvid)
  if bvid == "" then return nil end
  local videos = util.number(item.videos, 0)
  if videos < 1 then return nil end
  if require_music_zone and util.number(item.pid_v2, 0) ~= MUSIC_PID_V2 then return nil end
  local feed_owner = type(item.owner) == "table" and item.owner or item
  local owner = models.artist(
    util.field(feed_owner, "mid", "uid"),
    util.field(feed_owner, "name", "author", "uname"))
  return {
    id = bvid,
    title = util.clean_title(util.text(item.title)),
    coverUrl = util.image(util.field(item, "pic", "cover")),
    songCount = videos,
    artists = { owner },
  }
end

local function album_rows()
  local cached = album_cache.wide
  if cached ~= nil and host.now() - cached.at < ALBUM_TTL_MS then
    return cached.rows
  end
  local out = {}
  local seen = {}
  local function add(rows, require_music_zone)
    local source = util.list(rows)
    for index = 1, #source do
      local item = source[index]
      local bvid = util.text(item.bvid)
      if bvid ~= "" and seen[bvid] ~= true then
        local album = album_from_row(item, require_music_zone)
        if album ~= nil then
          seen[bvid] = true
          out[#out + 1] = album
        end
      end
    end
  end
  add(popular_rows(), true)
  local ok_chart, chart = pcall(chart_raw, MUSIC_CHART_RID)
  if ok_chart then add(chart, true) end
  if #out == 0 then
    -- Degraded fallback: keep the shelf non-empty if zone metadata is absent.
    add(popular_rows(), false)
    if ok_chart then add(chart, false) end
  end
  album_cache.wide = { rows = out, at = host.now() }
  return out
end

function M.albums(limit, offset)
  return pager.slice(album_rows(), limit, offset)
end

function M.home_feed()
  return {
    featuredSongs = song_rows(popular_rows()),
    albums = pager.slice(album_rows(), 16, 0),
  }
end

function M.charts()
  local rows = chart_raw(CHART_RID)
  return {
    { id = chart_key(CHART_RID), name = "全站排行", songCount = #rows },
  }
end

function M.recommendations(limit, seed)
  local take = util.number(limit, 30)
  if take < 1 then take = 30 end
  if take > 100 then take = 100 end
  local id = util.text(seed)
  if id == "" then
    local rows = popular_rows()
    if #rows == 0 then return {} end
    id = util.text(rows[1].bvid)
  end
  local bvid = ids.parse(id)
  local body = http.get("/x/web-interface/archive/related", { bvid = bvid })
  local out = {}
  local rows = util.list(data_of(body))
  for index = 1, #rows do
    if #out >= take then break end
    local item = rows[index]
    if type(item) == "table" and util.text(item.bvid) ~= "" then
      out[#out + 1] = models.song(item)
    end
  end
  return out
end

-- ---------------------------------------------------------------------------
-- Comments
-- ---------------------------------------------------------------------------

function M.comments(id, limit, offset)
  local want = util.number(limit, 20)
  if want < 1 then want = 20 end
  local skip = util.number(offset, 0)
  if skip < 0 then skip = 0 end
  local bvid = ids.parse(id)
  local aid = aid_of(bvid)

  local cap = 20
  local hops = pager.hops(skip, want, cap)
  local total = nil
  local replies, _, truncated = pager.walk("reply:" .. tostring(aid), function(pn)
    local body = http.get("/x/v2/reply", {
      type = 1, oid = aid, pn = pn, ps = cap, sort = 0,
    })
    local data = data_of(body)
    local page = type(data.page) == "table" and data.page or {}
    local count = max_number(page.count, page.acount)
    local reported = (count > 0) and count or nil
    if reported ~= nil then total = reported end
    return util.map_rows(util.list(data.replies), models.comment), reported
  end, want, skip, hops, nil, { cap = cap, strict_seek = true })

  local hot = {}
  if skip == 0 then
    local ok, body = pcall(http.get, "/x/v2/reply", {
      type = 1, oid = aid, pn = 1, ps = cap, sort = 1,
    })
    if ok then
      hot = util.map_rows(util.list(data_of(body).replies), models.comment)
    end
  end

  return {
    latest = replies,
    hot = hot,
    total = total,
    hasMore = truncated or (total ~= nil and skip + #replies < total),
  }
end

-- ---------------------------------------------------------------------------
-- Radio
-- ---------------------------------------------------------------------------

local radio_seed_cursor = 0
local radio_last_tail = nil

local function reset_radio()
  radio_seed_cursor = 0
  radio_last_tail = nil
end

store.on_reset(reset_radio)
store.on_cache_clear(reset_radio)

function M.radio(kind, seed, playlist, limit)
  local take = util.number(limit, 30)
  if take < 1 then take = 30 end
  if take > 100 then take = 100 end

  local seed_bvid = ""
  local raw_seed = util.text(seed)
  if raw_seed ~= "" then
    local ok, parsed = pcall(ids.parse, raw_seed)
    if ok and parsed ~= "" then seed_bvid = parsed end
  end
  if seed_bvid == "" then
    if radio_last_tail ~= nil and (radio_seed_cursor % 2) == 1 then
      seed_bvid = radio_last_tail
    else
      local rows = popular_rows()
      local total = #rows
      if total == 0 then return {} end
      local pick = (radio_seed_cursor % total) + 1
      seed_bvid = util.text(rows[pick].bvid)
    end
  end
  if seed_bvid == "" then return {} end
  radio_seed_cursor = radio_seed_cursor + 1

  local body = http.get("/x/web-interface/archive/related", { bvid = seed_bvid })
  local rows = util.list(data_of(body))
  local sliced = {}
  for index = 1, #rows do
    if #sliced >= take then break end
    sliced[#sliced + 1] = rows[index]
  end
  local out = song_rows(sliced)
  if #out > 0 then
    local last = out[#out]
    if type(last) == "table" and type(last.albumId) == "string" and last.albumId ~= "" then
      radio_last_tail = last.albumId
    end
  end
  return out
end

return M
