-- Lyrics: Bilibili in-video subtitles first, LRCLIB fallback by clean title.
-- Sulafat's online lyric parser reads `lrc` from each candidate, so this module
-- emits LRC text (not synthetic `lines` arrays).
local http = require("bili.http")
local wbi = require("bili.wbi")
local util = require("bili.util")
local ids = require("bili.ids")
local errors = require("bili.errors")

local M = {}

local NOTE = "♪" -- literal; avoids string-escape differences across hosts
local SUB_LINE_CAP = 1200
local LRCLIB = "https://lrclib.net/api/search?q="

local sfind = string.find
local sgsub = string.gsub
local sbyte = string.byte
local ssub = string.sub
local slen = string.len
local mfloor = math.floor

local function clean_text(t)
  local s = t
  if sfind(s, NOTE, 1, true) ~= nil then
    s = sgsub(s, NOTE, "")
  end
  local b1 = sbyte(s, 1)
  if b1 == nil then return "" end
  local b2 = sbyte(s, -1)
  if b1 == 32 or b2 == 32 then
    local a, b = 1, slen(s)
    if b1 == 32 then a = 2 end
    if b2 == 32 then b = b - 1 end
    if a > b then return "" end
    s = ssub(s, a, b)
  end
  return s
end

local function exactly_once(s, needle)
  local first = string.find(s, needle, 1, true)
  if first == nil then return nil end
  local second = string.find(s, needle, first + string.len(needle), true)
  if second ~= nil then return nil end
  return first
end

local function search_name(title)
  local s = util.trim(title)
  local a = exactly_once(s, "《")
  local b = exactly_once(s, "》")
  if a ~= nil and b ~= nil and b > a then return util.trim(string.sub(s, a + 1, b - 1)) end
  a = exactly_once(s, "【")
  b = exactly_once(s, "】")
  if a ~= nil and b ~= nil and b > a then return util.trim(string.sub(s, a + 1, b - 1)) end
  return s
end

local function rank_of(lan)
  local value = util.text(lan)
  if value == "" then return nil end
  if value == "ai-zh" then return 2 end
  if string.sub(value, 1, 3) == "ai-" then return 3 end
  if value == "zh-Hans" or value == "zh-CN" or value == "zh" or
     value == "zh-Hant" or value == "zh-TW" then
    return 1
  end
  return nil
end

local function pick_subtitle(subs)
  local best = nil
  local best_rank = nil
  local items = util.list(subs)
  for index = 1, #items do
    local item = items[index]
    if type(item) == "table" then
      local rank = rank_of(item.lan)
      if rank ~= nil and (best_rank == nil or rank < best_rank) then
        best = item
        best_rank = rank
      end
    end
  end
  return best
end

local function subtitle_url_of(item)
  local url = util.trim(util.text(item.subtitle_url))
  if url == "" then return nil end
  if string.sub(url, 1, 2) == "//" then url = "https:" .. url end
  if string.sub(url, 1, 8) ~= "https://" then return nil end
  local tail = string.sub(url, 9)
  local cut = string.find(tail, "/", 1, true)
  local host = string.lower(cut ~= nil and string.sub(tail, 1, cut - 1) or tail)
  local suffix = ".hdslb.com"
  local at = string.len(host) - string.len(suffix) + 1
  if at < 1 or string.sub(host, at) ~= suffix then return nil end
  return url
end

local function lrc_timestamp(ms)
  local minutes = mfloor(ms / 60000)
  local seconds = mfloor((ms % 60000) / 1000)
  local millis = ms % 1000
  return string.format("[%02d:%02d.%03d]", minutes, seconds, millis)
end

local function subtitle_lrc(bvid, part_cid)
  if part_cid == "" then return nil end

  local ok, player = pcall(http.get, "/x/player/wbi/v2", { bvid = bvid, cid = part_cid })
  if not ok then
    -- Some sessions require a signed player request; retry once with WBI.
    local ok_signed, signed = pcall(wbi.get, "/x/player/wbi/v2", { bvid = bvid, cid = part_cid })
    if ok_signed then
      player = signed
    else
      error(player, 0)
    end
  end
  local subtitle = type(player.data) == "table" and player.data.subtitle or nil
  local subs = util.list(type(subtitle) == "table" and subtitle.subtitles or nil)
  if #subs == 0 then return nil end

  local pick = pick_subtitle(subs)
  if pick == nil then return nil end
  local url = subtitle_url_of(pick)
  if url == nil then return nil end

  -- CDN subtitle document: no cookies, no buvid.
  local ok2, raw = pcall(http.request, url, { cookie = "", skip_buvid = true, raw = true })
  if not ok2 then error(raw, 0) end
  local ok3, doc = pcall(host.json_decode, raw)
  if not ok3 or type(doc) ~= "table" then errors.throw("transient") end
  local body = util.list(doc.body)
  if #body == 0 then return nil end

  local lines = {}
  local last = #body
  if last > SUB_LINE_CAP then last = SUB_LINE_CAP end
  for i = 1, last do
    local row = body[i]
    if type(row) == "table" then
      local from = row["from"]
      if type(from) ~= "number" then from = tonumber(from) end
      local to = row["to"]
      if type(to) ~= "number" then to = tonumber(to) end
      local content = row.content
      if from ~= nil and to ~= nil and type(content) == "string" then
        local text = clean_text(content)
        if text ~= "" then
          lines[#lines + 1] = lrc_timestamp(mfloor(from * 1000)) .. text
        end
      end
    end
  end
  if #lines == 0 then return nil end
  return table.concat(lines, "\n")
end

local function score_of(item, name, artist, duration)
  local score = 0
  local track = util.text(item.trackName)
  if string.len(track) > 0 and string.len(name) > 0 then
    if track == name then
      score = score + 6
    elseif string.find(string.lower(track), string.lower(name), 1, true) ~= nil then
      score = score + 3
    end
  end
  local by = util.text(item.artistName)
  if string.len(by) > 0 and string.len(artist) > 0 then
    if string.find(string.lower(by), string.lower(artist), 1, true) ~= nil then
      score = score + 4
    end
  end
  local album = util.text(item.albumName)
  if string.len(album) > 0 and string.len(artist) > 0 then
    if string.find(string.lower(album), string.lower(artist), 1, true) ~= nil then
      score = score + 1
    end
  end
  local seconds = tonumber(item.duration) or 0
  local delta = seconds - duration
  if delta < 0 then delta = -delta end
  local tol = duration * 0.02
  if tol < 5 then tol = 5 end
  if duration > 0 and delta > tol then return nil end
  if delta <= 2 then
    score = score + 5
  elseif delta <= 5 then
    score = score + 3
  else
    score = score + 1
  end
  return score
end

local function lrclib_entry(title, artist, duration)
  local name = search_name(title)
  if name == "" then return nil end
  local ok, payload = pcall(http.request, LRCLIB .. host.url_encode(name) .. "&limit=5", {})
  if not ok then errors.throw("transient") end
  local results = util.list(payload)
  if #results == 0 then return nil end

  local best = nil
  local best_score = nil
  local instrumental = false
  for i = 1, #results do
    local item = results[i]
    if type(item) == "table" then
      local score = score_of(item, name, artist, duration)
      if score ~= nil then
        if item.instrumental == true then
          instrumental = true
        elseif best_score == nil or score > best_score then
          best = item
          best_score = score
        end
      end
    end
  end
  if best == nil then
    if instrumental then return { pureMusic = true } end
    return nil
  end

  local synced = util.text(best.syncedLyrics)
  if synced ~= "" then return { synced = true, lrc = synced } end
  local plain = util.text(best.plainLyrics)
  if plain ~= "" then return { synced = false, lrc = plain } end
  return nil
end

local function view_meta(data, cid)
  local title = util.text(data.title)
  local part_cid = cid
  local pages = util.list(data.pages)
  if cid ~= "" then
    for index = 1, #pages do
      if util.text(pages[index].cid) == cid then
        local part = util.text(pages[index].part)
        if part ~= "" then title = part end
        break
      end
    end
  elseif #pages > 0 then
    part_cid = util.text(pages[1].cid)
  end
  local owner = type(data.owner) == "table" and data.owner or {}
  return title, util.text(owner.name), util.number(data.duration, 0), part_cid
end

function M.lyrics(id)
  local bvid, cid = ids.parse(id)
  local view = nil
  local part_cid = cid
  if part_cid == "" then
    local ok, v = pcall(http.view, bvid)
    if not ok then error(v, 0) end
    if type(v.data) ~= "table" then errors.throw("transient") end
    view = v
    local pages = util.list(view.data.pages)
    if #pages > 0 then part_cid = util.text(pages[1].cid) end
  end

  local lrc = subtitle_lrc(bvid, part_cid)
  if lrc ~= nil then
    return { { synced = true, lrc = lrc } }
  end

  if view == nil then
    local ok, v = pcall(http.view, bvid)
    if not ok then error(v, 0) end
    if type(v.data) ~= "table" then errors.throw("transient") end
    view = v
  end
  local title, artist, duration = view_meta(view.data, part_cid)
  local entry = lrclib_entry(title, artist, duration)
  if entry ~= nil then
    return { entry }
  end

  -- No subtitle and no LRCLIB match: report unavailable (code 70) instead of a
  -- fabricated empty candidate.
  errors.throw("transient")
end

return M
