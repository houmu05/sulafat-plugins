-- Sulafat Bilibili gateway (Lazer Lua API v1 subset, Luau host).
-- Endpoint behavior follows the public Bilibili web API (bpi-rs contracts) and
-- the structure of the community Lazer Bilibili plugin, adapted to Sulafat's
-- host subset (host.http / host.crypto / host.storage_* / host.cookie_*).
local auth = require("bili.auth")
local catalog = require("bili.catalog")
local errors = require("bili.errors")
local http = require("bili.http")

local CAPABILITIES = {
  "search", "browseAlbums", "playlists", "editPlaylists", "favorites",
  "favorites-as-playlists",
  "lyrics", "recommendations", "charts", "homeFeed", "comments", "radio",
}

local MEDIA = {
  { host = "*.hdslb.com", fallbackHosts = { "i0.hdslb.com", "i1.hdslb.com", "i2.hdslb.com" } },
  { host = "*.bilivideo.com", headers = { ["Referer"] = http.WEB, ["User-Agent"] = http.UA } },
  { host = "*.bilivideo.cn", headers = { ["Referer"] = http.WEB, ["User-Agent"] = http.UA } },
}

local QUALITIES = {
  levels = { "standard", "higher", "exhigh", "lossless", "hires" },
  labels = {
    standard = "标准 64K",
    higher = "较高 132K",
    exhigh = "极高 192K",
    lossless = "无损 FLAC",
    hires = "Hi-Res 无损",
  },
  default = "exhigh",
  caps = { free = "exhigh", vip = "hires", svip = "hires" },
}

local function describe()
  return {
    media = MEDIA,
    providers = {
      {
        id = "bilibili",
        name = "哔哩哔哩",
        auth = { "qr", "cookie" },
        loginHint = "用哔哩哔哩 App 扫码，或粘贴网页版 Cookie",
        cookieHint = "粘贴含 SESSDATA 与 bili_jct 的完整 Cookie",
        capabilities = CAPABILITIES,
        qualities = QUALITIES,
      },
    },
  }
end

local function arg(args, ...)
  for index = 1, select("#", ...) do
    local key = select(index, ...)
    local value = args[key]
    if value ~= nil then return value end
  end
  return nil
end

local operations = {
  describe = describe,
  session = function() return auth.session() end,
  loginCookie = function(args) return auth.login_cookie(arg(args, "cookie")) end,
  qrKey = function() return auth.qr_key() end,
  qrUrl = function(args) return auth.qr_url(arg(args, "key")) end,
  qrCheck = function(args) return auth.qr_check(arg(args, "key")) end,
  logout = function() return auth.logout() end,

  search = function(args)
    return catalog.search(
      arg(args, "query", "keyword"),
      arg(args, "limit"),
      arg(args, "offset"),
      arg(args, "types")
    )
  end,
  song = function(args) return catalog.song(arg(args, "id")) end,
  album = function(args) return catalog.album(arg(args, "id")) end,
  albumSongs = function(args)
    return catalog.album_songs(arg(args, "id"), arg(args, "limit"), arg(args, "offset"))
  end,
  stream = function(args)
    return catalog.stream(arg(args, "id"), arg(args, "quality"), arg(args, "cid"))
  end,
  lyrics = function(args) return catalog.lyrics(arg(args, "id")) end,

  playlists = function(args)
    return catalog.playlists(arg(args, "limit"), arg(args, "offset"))
  end,
  playlistSongs = function(args)
    return catalog.playlist_songs(arg(args, "id"), arg(args, "limit"), arg(args, "offset"))
  end,
  favorites = function(args)
    return catalog.favorites(arg(args, "limit"), arg(args, "offset"))
  end,
  setFavorite = function(args)
    return catalog.set_favorite(arg(args, "id"), args.favorite == true)
  end,
  addToPlaylist = function(args)
    return catalog.add_to_playlist(arg(args, "playlist"), arg(args, "songs"))
  end,
  createPlaylist = function(args)
    return catalog.create_playlist(arg(args, "name"), args.isPublic == true)
  end,
  artist = function(args) return catalog.artist(arg(args, "id")) end,
  artistSongs = function(args)
    return catalog.artist_songs(arg(args, "id"), arg(args, "limit"), arg(args, "offset"))
  end,
  artistAlbums = function(args)
    return catalog.artist_albums(arg(args, "id"), arg(args, "limit"), arg(args, "offset"))
  end,

  homeFeed = function() return catalog.home_feed() end,
  albums = function(args)
    return catalog.albums(arg(args, "limit"), arg(args, "offset"))
  end,
  charts = function() return catalog.charts() end,
  recommendations = function(args)
    return catalog.recommendations(arg(args, "limit"), arg(args, "seed"))
  end,
  radio = function(args)
    return catalog.radio(arg(args, "kind"), arg(args, "seed"), arg(args, "playlist"), arg(args, "limit"))
  end,
  comments = function(args)
    return catalog.comments(arg(args, "id"), arg(args, "limit"), arg(args, "offset"))
  end,
}

-- snake_case aliases for convenience in the Lua console / CLI.
for _, name in ipairs({
  "album_songs", "artist_songs", "artist_albums", "playlist_songs",
  "set_favorite", "add_to_playlist", "create_playlist", "home_feed",
  "login_cookie", "qr_key", "qr_url", "qr_check",
}) do
  local target = operations[name]
  if target == nil then
    local camel = string.gsub(name, "_([a-z])", function(ch) return string.upper(ch) end)
    operations[name] = operations[camel]
  end
end

local function dispatch(operation, args)
  local handler = operations[operation]
  if handler == nil then
    errors.throw("unsupported")
  end
  if type(args) ~= "table" then args = {} end
  return handler(args)
end

local function failure(message)
  local kind = errors.kind_from(message)
  if kind == nil then kind = "transient" end
  local code, status = errors.describe(kind)
  return { error = { code = code, httpStatus = status, reason = "Request failed" } }
end

return {
  call = function(operation, args)
    local ok, value = pcall(dispatch, operation, args)
    if ok then return value end
    return failure(value)
  end,
}
