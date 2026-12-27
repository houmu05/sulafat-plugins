-- Audio stream resolution via /x/player/playurl (DASH audio only).
local http = require("bili.http")
local util = require("bili.util")
local ids = require("bili.ids")
local errors = require("bili.errors")
local store = require("bili.store")

local M = {}

-- Sulafat quality keys -> Bilibili DASH audio ids.
local QUALITY_ID = {
  standard = 30216, -- 64k AAC
  higher = 30232,   -- 132k AAC
  exhigh = 30280,   -- 192k AAC
  lossless = 30251, -- FLAC / Hi-Res
  hires = 30251,
}

-- Sulafat quality keys -> Bilibili DASH audio ids.
local AAC_ORDER = { 30216, 30232, 30280 }
local AAC_RANK = { [30216] = 1, [30232] = 2, [30280] = 3 }

local CACHE_TTL_MS = 180 * 1000
local CACHE_LIMIT = 16
local RETRY_WINDOW_MS = 15 * 1000
local cache = {}
local cache_order = {}
local last_serve_key = nil
local last_serve_quality = nil
local last_serve_at = 0

local function cache_get_entry(key)
  local entry = cache[key]
  if entry == nil then return nil end
  if host.now() - entry.at >= entry.ttl then
    cache[key] = nil
    return nil
  end
  return entry
end

local function cache_put(key, value, ttl)
  if cache[key] == nil then
    cache_order[#cache_order + 1] = key
    while #cache_order > CACHE_LIMIT do
      local oldest = table.remove(cache_order, 1)
      cache[oldest] = nil
    end
  end
  local entry = { value = value, at = host.now(), ttl = ttl, cursors = {} }
  cache[key] = entry
  return entry
end

local function reset_stream_cache()
  cache = {}
  cache_order = {}
  last_serve_key = nil
  last_serve_quality = nil
  last_serve_at = 0
end

store.on_reset(reset_stream_cache)
store.on_cache_clear(reset_stream_cache)

local function cid_of(bvid, supplied)
  if supplied ~= nil and util.text(supplied) ~= "" then return util.text(supplied) end
  local body = http.view(bvid)
  local data = type(body.data) == "table" and body.data or {}
  local pages = util.list(data.pages)
  if #pages == 0 then errors.throw("notfound") end
  return util.text(pages[1].cid)
end

local function codec_ok(item)
  local codecs = string.lower(util.text(item.codecs))
  if codecs == "" then return true end
  if string.sub(codecs, 1, 4) == "mp4a" then return true end
  if string.sub(codecs, 1, 4) == "flac" then return true end
  return false
end

local function distance(a, b)
  local delta = a - b
  if delta < 0 then delta = -delta end
  return delta
end

local function ends_with(text, suffix)
  local at = string.len(text) - string.len(suffix) + 1
  if at < 1 then return false end
  return string.sub(text, at) == suffix
end

-- Only HTTPS URLs on Bilibili's declared CDN hosts are usable; host.http's
-- allow-list checks host+port exactly, so port-less (443) URLs are preferred
-- and Bilibili's mcdn :8082 endpoints are accepted via explicit manifest entries.
local function media_url_info(url)
  if string.sub(url, 1, 8) ~= "https://" then return nil, nil end
  local rest = string.sub(url, 9)
  local cut = string.find(rest, "/", 1, true)
  local authority = cut ~= nil and string.sub(rest, 1, cut - 1) or rest
  local host = string.lower(authority)
  local port = nil
  local colon = string.find(host, ":", 1, true)
  if colon ~= nil then
    port = tonumber(string.sub(host, colon + 1))
    host = string.sub(host, 1, colon - 1)
  end
  local bili_cdn = host == "hdslb.com" or ends_with(host, ".hdslb.com") or
                   ends_with(host, ".bilivideo.com") or ends_with(host, ".bilivideo.cn")
  if not bili_cdn then return nil, nil end
  if port ~= nil and port ~= 443 and port ~= 8082 then return nil, nil end
  return host, port
end

local function collect_urls(item)
  local preferred = {}
  local fallback = {}
  local seen = {}
  local function add(raw)
    local u = util.text(raw)
    if u == "" then return end
    u = util.https(u)
    if u == nil then return end
    local host, port = media_url_info(u)
    if host == nil then return end
    if seen[u] == true then return end
    seen[u] = true
    if port == nil or port == 443 then
      preferred[#preferred + 1] = u
    else
      fallback[#fallback + 1] = u
    end
  end
  add(util.field(item, "baseUrl", "base_url"))
  local backups = util.list(util.field(item, "backupUrl", "backup_url"))
  for index = 1, #backups do
    add(backups[index])
  end
  for index = 1, #fallback do
    preferred[#preferred + 1] = fallback[index]
  end
  return preferred
end

local function select_audio(dash, quality)
  local target = util.text(quality)
  if target == "" then target = "exhigh" end
  local audios = util.list(dash.audio)
  local candidates = {}
  for index = 1, #audios do
    local item = audios[index]
    if type(item) == "table" and codec_ok(item) then
      local urls = collect_urls(item)
      if #urls > 0 then candidates[#candidates + 1] = item end
    end
  end

  local flacs = {}
  local raw_flac = dash.flac
  if type(raw_flac) == "table" then
    local audio = raw_flac.audio
    if type(audio) == "table" then
      if audio.baseUrl ~= nil or audio.base_url ~= nil then
        audio = { audio }
      end
      for index = 1, #util.list(audio) do
        local item = audio[index]
        if type(item) == "table" and codec_ok(item) then
          local urls = collect_urls(item)
          if #urls > 0 then flacs[#flacs + 1] = item end
        end
      end
    end
  end

  local wants_flac = target == "lossless" or target == "hires" or target == "original" or target == "flac"
  if wants_flac and #flacs > 0 then
    local best = flacs[1]
    local best_bw = util.number(best.bandwidth, 0)
    for index = 2, #flacs do
      local bw = util.number(flacs[index].bandwidth, 0)
      if bw > best_bw then best = flacs[index]; best_bw = bw end
    end
    return best, true
  end

  if #candidates == 0 then
    if #flacs > 0 then return flacs[1], true end
    errors.throw("transient")
  end

  local wanted = QUALITY_ID[target]
  if wanted ~= nil then
    for index = 1, #candidates do
      if util.number(candidates[index].id, 0) == wanted then
        return candidates[index], false
      end
    end
  end

  local wanted_rank = wanted ~= nil and AAC_RANK[wanted] or nil
  if wanted_rank ~= nil then
    local best = nil
    local best_score = nil
    for index = 1, #candidates do
      local item = candidates[index]
      local rank = AAC_RANK[util.number(item.id, 0)]
      local score
      if rank ~= nil then
        score = distance(rank, wanted_rank) * 1000000 - util.number(item.bandwidth, 0)
      else
        score = distance(util.number(item.id, 0), wanted) * 1000000 -
                util.number(item.bandwidth, 0)
      end
      if best_score == nil or score < best_score then
        best = item
        best_score = score
      end
    end
    if best ~= nil then return best, false end
  end

  local best = candidates[1]
  local best_bw = util.number(best.bandwidth, 0)
  for index = 2, #candidates do
    local bw = util.number(candidates[index].bandwidth, 0)
    if bw > best_bw then best = candidates[index]; best_bw = bw end
  end
  return best, false
end

local function quality_key_of(item, is_flac, requested)
  if is_flac then
    if requested == "hires" then return "hires" end
    return "lossless"
  end
  local id = util.number(item.id, 0)
  if id == 30216 then return "standard" end
  if id == 30232 then return "higher" end
  if id == 30280 then return "exhigh" end
  local bandwidth = util.number(item.bandwidth, 0)
  if bandwidth >= 150000 then return "exhigh" end
  if bandwidth >= 90000 then return "higher" end
  return "standard"
end

local function is_preview(data)
  local flag = data.is_preview
  if flag == true then return true end
  if type(flag) == "number" and flag ~= 0 then return true end
  if type(flag) == "string" and flag ~= "" and flag ~= "0" and flag ~= "false" then return true end
  return false
end

local function ttl_of(data)
  local ttl = CACHE_TTL_MS
  local dash = type(data.dash) == "table" and data.dash or {}
  local deadline = util.number(dash.deadline, 0)
  if deadline > 0 then
    local now = math.floor(host.now() / 1000)
    local left = (deadline - now - 30) * 1000
    if left < ttl then ttl = left end
  end
  if ttl < 1000 then ttl = 1000 end
  return ttl
end

local function fetch_playurl(key, bvid, resolved_cid)
  local body = http.get("/x/player/playurl", {
    bvid = bvid,
    cid = resolved_cid,
    qn = 120,
    fnval = 4048,
    fnver = 0,
    fourk = 1,
    voice_balance = 1,
  })
  local data = type(body.data) == "table" and body.data or {}
  return cache_put(key, data, ttl_of(data))
end

local function resolve_track(data, quality)
  if is_preview(data) then errors.throw("transient") end
  local dash = type(data.dash) == "table" and data.dash or {}
  local best, is_flac = select_audio(dash, quality)
  local urls = collect_urls(best)
  if #urls == 0 then errors.throw("transient") end
  return best, is_flac, urls
end

function M.stream(id, quality, cid)
  local bvid, parsed_cid = ids.parse(id)
  local resolved_cid = parsed_cid
  if resolved_cid == "" then resolved_cid = cid_of(bvid, cid) end

  local qkey = util.text(quality)
  if qkey == "" then qkey = "exhigh" end
  if QUALITY_ID[qkey] == nil then qkey = "exhigh" end
  local key = bvid .. ":" .. resolved_cid
  local now = host.now()
  local is_retry = last_serve_key == key and
                   last_serve_quality == qkey and
                   (now - last_serve_at) <= RETRY_WINDOW_MS

  local entry = cache_get_entry(key)
  local best, is_flac, urls
  local url_index = 1
  if entry ~= nil then
    best, is_flac, urls = resolve_track(entry.value, qkey)
    local cur = entry.cursors[qkey] or 1
    if is_retry then
      if cur < #urls then
        url_index = cur + 1
        entry.cursors[qkey] = url_index
      else
        cache[key] = nil
        entry = fetch_playurl(key, bvid, resolved_cid)
        best, is_flac, urls = resolve_track(entry.value, qkey)
        url_index = 1
        entry.cursors[qkey] = 1
      end
    else
      if cur <= #urls then url_index = cur end
    end
  else
    entry = fetch_playurl(key, bvid, resolved_cid)
    best, is_flac, urls = resolve_track(entry.value, qkey)
    entry.cursors[qkey] = 1
  end

  local url = urls[url_index]
  if url == nil or url == "" then errors.throw("transient") end
  local bandwidth = util.number(best.bandwidth, 0)

  last_serve_key = key
  last_serve_quality = qkey
  last_serve_at = host.now()

  return {
    url = url,
    contentType = is_flac and "audio/flac" or "audio/mp4",
    suffix = is_flac and "flac" or "m4a",
    bitRate = bandwidth,
    quality = quality_key_of(best, is_flac, qkey),
    headers = { ["Referer"] = http.WEB, ["User-Agent"] = http.UA },
  }
end

return M
