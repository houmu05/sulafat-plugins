# sulafat.bilibili — 哔哩哔哩 Lua 网关

面向 Sulafat 的哔哩哔哩 Lua 插件（Lazer Lua API v1 子集，运行于 Sulafat 的 Luau host 子集）。
按公开 Web 接口实现：搜索（WBI 签名）、DASH 音频取流、站内字幕 / LRCLIB 歌词、收藏夹、排行榜、评论、
UP 主投稿与扫码 / Cookie 登录。接口行为参考 `Yuelioi/bpi-rs` 的端点与 `community.bilibili.music`
（Lazer 插件）的调用结构，并适配 Sulafat 的 host 子集（`host.http`、`host.crypto`、`host.storage_*`、
`host.cookie_*`；不使用 `host.add_setting`、`host.http_json`、Lazer 页面 / 复制 API）。

## 安装

1. 把本目录复制到 `<data>/plugins/sulafat.bilibili`（Windows 默认 `%LOCALAPPDATA%\Lilt\plugins\sulafat.bilibili`）。
2. 在 Sulafat「设置 → Lua 插件」打开 Lua 总开关并点「重新加载插件」。
3. 首次加载会弹出网络访问授权框（9 项白名单：`api.bilibili.com`、`passport.bilibili.com`、`www.bilibili.com`、`*.hdslb.com`、`*.bilivideo.com`、`*.bilivideo.cn`、`*.bilivideo.com:8082`、`*.bilivideo.cn:8082`、`lrclib.net`；后两项用于 B 站 mcdn 的 `:8082` 媒体端口），允许网络访问后即可使用。
4. 在「设置 → 账户」可扫码登录（推荐，`qrKey/qrUrl/qrCheck`）或粘贴含 `SESSDATA` 与 `bili_jct` 的 Cookie 登录。

## 操作

| 操作 | 说明 |
| --- | --- |
| `describe` / `session` / `loginCookie` / `qrKey` / `qrUrl` / `qrCheck` / `logout` | 提供方信息与账户会话 |
| `search` | WBI 搜索视频 + UP 主（单次最多 35 条） |
| `song` / `album` / `albumSongs` / `albums` | 视频详情、多分 P 视频作为“专辑” |
| `stream` | `/x/player/playurl` DASH 音频（AAC / FLAC），带 `Referer`+`User-Agent`，备用 CDN 轮换 |
| `lyrics` | `/x/player/wbi/v2` 站内字幕优先，LRCLIB 兜底；返回 LRC 文本候选 |
| `favorites` / `setFavorite` | 默认收藏夹读取 / 加取消收藏（需登录；兼容未识别扩展能力的客户端） |
| `playlists` / `playlistSongs` / `addToPlaylist` / `createPlaylist` | 收藏夹（歌单）读写（不实现 `removeFromPlaylist`） |
| `artist` / `artistSongs` / `artistAlbums` | UP 主详情与投稿 |
| `homeFeed` / `charts` / `recommendations` / `radio` / `comments` | 热门、排行、相关推荐、漫游电台、评论 |

## 音质映射

`describe.providers[0].qualities` 使用 Sulafat 的五档键名：

| Sulafat 档位 | Bilibili DASH | 说明 |
| --- | --- | --- |
| `standard` | 30216 | 64K AAC |
| `higher` | 30232 | 132K AAC |
| `exhigh` | 30280 | 192K AAC |
| `lossless` | 30251 / `dash.flac` | FLAC，缺失时回退最接近的 AAC |
| `hires` | 30251 / `dash.flac` | 同上，返回标记为 `hires` |

`stream` 返回 `quality` 字段（实际档位 key），供 Sulafat 显示真实音质标签；`bitRate` 取自 DASH `bandwidth`。
Sulafat 的在线缓存单文件上限 48 MiB，超长视频的无损/高码率音频可能超过限制。

## 曲目身份

- `BV1xx411c7mD`：整个视频（默认第 1 P）。
- `BV1xx411c7mD:<cid>`：指定分 P（`albumSongs` 返回的行）。
- 搜索 / 收藏夹行通常不带 `cid`，播放时通过 `/x/web-interface/view` 取第 1 P 的 `cid`。

## 边界与已知限制

- 插件在 `describe.providers[0].capabilities` 声明 `favorites-as-playlists`：默认收藏夹与自定义收藏夹都属于普通歌单，由 `playlists`/`playlistSongs` 读取；Sulafat 会把它们放在远程歌单分组并显示原名（如“默认收藏夹”），不并入“我喜欢”。`favorites` 操作保留给未识别该扩展能力的客户端。
- 歌词只返回 `lrc` 字符串（Sulafat 在线歌词解析读取 `lrc`/`wordByWord`）；站内字幕需登录态更完整，未登录或无字幕时走 LRCLIB 匹配。
- `favorites` 单次最多读取 120 行（Sulafat 以 `limit=1000` 调用一次且不翻页，限制行数以留在插件指令/墙钟预算内）。
- 未实现 `removeFromPlaylist`（Sulafat/宿主传的是页内位置，而 B 站删除接口需要视频 `aid`）。
- `host.http` 目前仅 Windows WinHTTP 传输可用；Linux / Android 无法联网。
- 仅使用宿主 9 项允许域名/端口内的 HTTPS；不跟随宿主自动重定向（插件内自行处理同域 30x，最多 3 跳）。
- Cookie / 设备标识只保存在插件隔离 storage（`plugin_data/sulafat.bilibili/storage.json`），不进入快照或日志。

## 使用声明

本插件是非官方第三方项目，与哔哩哔哩（Bilibili）无隶属、合作、授权或官方支持关系。
涉及的 Web 接口并非官方公开稳定 API，可能随时变更、失效或受到访问限制，仅用于个人学习、研究与技术交流。
请遵守适用法律法规与平台服务条款，勿用于绕过访问控制、高频请求或侵犯他人权益。
