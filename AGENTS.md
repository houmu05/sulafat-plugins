# AGENTS.md — Sulafat Lua 插件仓库

> 本仓库单独存放 Sulafat 的 Lua 插件；插件**不随 Sulafat 应用本体分发**。
> 应用主线在 `houmu05/sulafat`；Sulafat 在运行时扫描 `<data>/plugins/<id>/manifest.json` 并按清单加载插件。

## 目录与约定

```text
plugins/
├─ sulafat.netease/        网易云音乐网关（v0.2.2）
│  ├─ manifest.json        id/provider/entry/permissions.network/capabilities/auth
│  ├─ entry.lua            Lazer Lua API v1 操作表、describe、错误映射
│  └─ ncm/
│     ├─ config.lua        主机、加密常量、UA、音质阶梯与 caps
│     ├─ store.lua         隔离 storage（Cookie/device_id/reset 监听）
│     ├─ model.lua         网易云 JSON → 模型、membership 判定、URL 规范化
│     ├─ wire.lua          web/weapi/eapi 构建与加密、Set-Cookie 合并
│     ├─ account.lua       会话、Cookie/密码/验证码/QR 登录、退出、导出 Cookie
│     ├─ catalog.lua       搜索/目录/歌单/收藏/歌词/音质取流/上报
│     ├─ discover.lua      首页、排行榜、电台
│     └─ social.lua        评论、点赞、一起听、播放活动
└─ sulafat.bilibili/       哔哩哔哩网关（v0.1.2）
   ├─ manifest.json        provider=bilibili；含 *.bilivideo.{com,cn}:8082 媒体端口白名单
   ├─ entry.lua            操作表（camelCase + snake_case 别名）、describe、错误映射
   ├─ README.md            操作/音质映射/曲目身份/边界
   └─ bili/
      ├─ util.lua          文本/HTML 清洗、时长解析、Cookie 头压缩
      ├─ errors.lua        kind → { code, httpStatus } 映射
      ├─ ids.lua           bvid 与 bvid:cid 身份校验
      ├─ store.lua         隔离 storage（含 SESSDATA 校验清理匿名 cookie）
      ├─ http.lua          host.http 封装、重定向、Set-Cookie 合并、buvid3/4 设备态
      ├─ wbi.lua           WBI mixin key 签名（host.crypto md5）与 -403 重试
      ├─ pager.lua         远程分页（短页/越界/游标）
      ├─ models.lua        B 站响应 → 播放器模型
      ├─ auth.lua          session/Cookie 登录/QR 登录/退出
      ├─ catalog.lua       搜索/详情/分 P/收藏夹/UP 主/热门/排行/评论/电台
      ├─ stream.lua        playurl DASH 音轨选择、CDN 白名单与备用 URL 轮换
      └─ lyrics.lua        站内字幕 → LRC / LRCLIB 兜底（LRC 字符串候选）
```

- 插件清单校验：schema 1 风格字段；目录包最多 256 文件、单文件 2 MiB、总量 8 MiB；禁止符号链接/越界路径；`kind` 默认 `gateway`，网关必须声明 `provider`。
- 运行时为 Luau（mlua），不是 Lazer 的 Lua 5.3；只能使用 Sulafat 已实现的 host 子集（json/url/log/info/resource/storage/cookie/now/random_hex/sleep/crypto/http）。`host.http` 仅 Windows 有 WinHTTP 传输，且仅 HTTPS + manifest 白名单主机 + 公网 IP 预检 + 禁重定向；响应 8 MiB、请求体 2 MiB。
- **不得复制闭源 `lazer.netease` 源码或读取 Lazer 的 `lua_plugin_data`**；用户本机安装的闭源插件属于用户个人，不入本仓库。
- 用户可见文案（manifest description / 插件输出）保持平台无关、简明，不写“未复制 Lazer”之类的免责声明；来源与授权边界写在本文件与文档中。
- 网络访问授权：Sulafat 在插件首次加载时用 `plugin_network_grants`（`state.json` 内 per-plugin true/false）做首次确认，弹出网络权限对话框（域名白名单、允许网络访问开关、本地存储说明）；未确认或拒绝时加载器把 manifest 的 `permissions.network` 清空，使 `host.http` 与 `download_media` 全部拒绝；允许后仍按 manifest 精确 host+port 白名单校验。

## `sulafat.netease` 实现要点

- clean-room 实现网易云公开 web/weapi/eapi 端点：AES-128-CBC/ECB、textbook RSA（`rsa_modpow`）、md5 digest；设备 Cookie 仅 eapi 注入；响应 AES-ECB hex 解密回退。HTTP 2xx 但响应体为空/不可解析时抛 `Gateway code 502`（可重试上游异常，区别于无歌词的 70）；业务码 405 按限流归并为 `httpStatus=429`。`lyrics` 遇到 `pureMusic`/`nolyric`（主接口或回退接口）返回候选 `{ { pureMusic = true } }`，宿主据此显示“纯音乐”而不是“未找到歌词”。
- `search` 支持可选 `types` 数组（`songs`/`albums`/`artists`/`playlists`）只请求所需分类，未传或空数组时维持四类全查；宿主本地曲目补全只传 `["songs"]` 以减少单次查找请求数。
- 错误统一为 `{ error = { code?, httpStatus?, reason } }`：鉴权（40/41/44/301/302/401/403/HTTP 401）→ `code=40, httpStatus=401`；限流（-460/406/429/HTTP 429）→ `httpStatus=429`。
- 音质：`standard/higher/exhigh/lossless/hires`，默认 `exhigh`；caps `free=higher`、`vip=lossless`、`svip=hires`；`stream(id, quality)` 按 `model.membership` 封顶并沿阶梯向下回退请求 `/api/song/enhance/player/url/v1`，`freeTrialInfo` 试用返回错误码 70。
- 会员判定：`model.membership(profile)` 先按 `vipRights.redplus`（`vipCode=300`）→ SVIP、`vipRights.associator.rights`/`musicPackage` → VIP、`vipType=11/110`（黑胶 VIP）→ VIP；`account.fetch_user` 再调用 `/api/music-vip-membership/client/vip/info`（vip_info_v2，带 `expireTime`/`now`）按有效权益精确区分 SVIP/VIP，请求失败时回退 profile 判定；否则 free。账号查询 `/api/w/nuser/account/get` 缓存 5 分钟。
- 已实现但未全部联调的操作：账户（Cookie/密码/验证码/QR/logout/exportCookie）、目录（专辑/艺术家/歌单/收藏）、发现（首页/排行/推荐/电台）、社交（评论/一起听/上报）。真实联网验证范围见根目录文档或 Sulafat 的 `docs/PLUGINS-NETEASE.md`。

## `sulafat.bilibili` 实现要点

- 参考公开 Web 接口（`Yuelioi/bpi-rs` 的端点与参数）与 Lazer 社区插件 `community.bilibili.music` 的调用结构，适配 Sulafat host 子集（仅 `host.http`/`host.crypto`/`host.storage_*`/`host.cookie_*`/`host.json_*`/`host.url_*`/`host.now`；不使用 `host.add_setting`、`host.http_json`、Lazer 页面/复制 API）；运行于 Luau，字符串按字节处理。
- 网络白名单 9 项：`api.bilibili.com`、`passport.bilibili.com`、`www.bilibili.com`、`*.hdslb.com`、`*.bilivideo.com`、`*.bilivideo.cn`、`*.bilivideo.com:8082`、`*.bilivideo.cn:8082`、`lrclib.net`。Sulafat 白名单精确校验端口，B 站 `mcdn.bilivideo.cn` 等 CDN 会返回 `:8082` 地址，因此显式声明端口；第三方 PCDN 域名不入白名单，`stream.lua` 只保留名单内主机并优先 443 URL。
- 搜索：`/x/web-interface/wbi/search/type`（`search_type=video`/`bili_user`）WBI 签名（`host.crypto` md5，salt 内存 30 分钟 + storage 6 小时；`-403`/transient 时刷新 salt 重试一次）；单次最多 35 行；支持可选 `types` 数组跳过未请求的 `songs`/`artists` 分类。设备态 `buvid3`/`buvid4` 来自 `/x/frontend/finger/spi` 并持久化。
- 取流：`/x/player/playurl`（`fnval=4048`）选 DASH 音轨；Sulafat 档位 `standard→30216`、`higher→30232`、`exhigh→30280`、`lossless/hires→30251`（`dash.flac` 优先，缺失回退最接近 AAC）；返回 `Referer`/`User-Agent` 头与真实 `quality`/`bitRate`；180 秒缓存 + 15 秒内同曲同音质重试轮换 `backupUrl`。
- 歌词：`/x/player/wbi/v2` 站内字幕（语言优先级人工中文 > `ai-zh` > 其他 `ai-*`）拼成 LRC 字符串，LRCLIB 兜底；LRCLIB 仅命中 `instrumental=true` 的匹配时返回候选 `{ pureMusic = true }`（宿主显示“纯音乐”），均无结果抛 `code=70`。Sulafat 在线歌词解析读取候选 `lrc` 与 `pureMusic`，所以这里返回 `{ synced, lrc }` 或 `{ pureMusic = true }` 而不是 `lines[]`。
- 登录：Cookie 登录要求 `SESSDATA` 与 `bili_jct`；QR 使用 `passport.bilibili.com` 的 `qrcode/generate` + `qrcode/poll`（`86038/86101/86090/0` → `800/801/802/803`）；`qrUrl` 补 `from=main_web` 并返回裸字符串。匿名请求的 `Set-Cookie` 不再合并进持久化登录 Cookie（仅 QR 流程或已有登录 Cookie 的请求合并），启动时清理不含 `SESSDATA` 的脏 `session_cookie`。
- 收藏夹：默认收藏夹与自定义收藏夹都由 `playlists`/`playlistSongs` 暴露（名称保持平台原名，如“默认收藏夹”），并在 manifest/describe 声明 Sulafat 扩展能力 `favorites-as-playlists`；宿主据此把收藏夹放入远程歌单分组、不并入“我喜欢”。`favorites` 仍保留给未识别该能力的客户端（Sulafat 以 `limit=1000` 单次调用时插件侧上限 120 行/次）；`setFavorite` 经 `/x/v3/fav/resource/deal` 增删；`removeFromPlaylist` 未实现。
- 曲目映射：`models.song` 的 UP 主依次取 `author`/`mid`、`owner.name`/`owner.mid`、`upper.name`/`upper.mid`（收藏夹 `/x/v3/fav/resource/list` 与 `playlistSongs` 只返回 `upper`）；`song_rows` 过滤失效视频（`attr` 最低位为 1 或标题为“已失效视频/已删除视频/已下线视频”），覆盖搜索、收藏夹、远程歌单、热门、排行、相关推荐与电台结果。
- 验证范围：`LILT_BILIBILI_PLUGIN=<插件目录> cargo test -p lilt-lua --test live_bilibili -- --ignored --nocapture` 已实测公开 `describe`、`search`、`stream`（standard/exhigh）、媒体下载（m4a 1.3 MB）、`lyrics`（LRCLIB 命中 2045 字节 LRC）、`qrKey/qrUrl` 与无效 Cookie 返回 40/401；**未验证**真实账号扫码/ Cookie 登录、收藏/歌单写入、登录态字幕与原生 UI 播放链路。

## 安装

复制 `plugins\<id>` 到 `<data>/plugins/<id>`（Windows 默认 `%LOCALAPPDATA%\Lilt\plugins`），在 Sulafat「设置 → Lua 插件」开启 Lua 总开关并重新加载，再打开目标插件的单个开关。

## 许可证

GPL-3.0-or-later；第三方许可保持不变。
