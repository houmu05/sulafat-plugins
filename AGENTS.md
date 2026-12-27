# AGENTS.md — Sulafat Lua 插件仓库

> 本仓库单独存放 Sulafat 的 Lua 插件；插件**不随 Sulafat 应用本体分发**。
> 应用主线在 `houmu05/sulafat`；Sulafat 在运行时扫描 `<data>/plugins/<id>/manifest.json` 并按清单加载插件。

## 目录与约定

```text
plugins/
└─ sulafat.netease/        网易云音乐网关（v0.2.1）
   ├─ manifest.json        id/provider/entry/permissions.network/capabilities/auth
   ├─ entry.lua            Lazer Lua API v1 操作表、describe、错误映射
   └─ ncm/
      ├─ config.lua        主机、加密常量、UA、音质阶梯与 caps
      ├─ store.lua         隔离 storage（Cookie/device_id/reset 监听）
      ├─ model.lua         网易云 JSON → 模型、membership 判定、URL 规范化
      ├─ wire.lua          web/weapi/eapi 构建与加密、Set-Cookie 合并
      ├─ account.lua       会话、Cookie/密码/验证码/QR 登录、退出、导出 Cookie
      ├─ catalog.lua       搜索/目录/歌单/收藏/歌词/音质取流/上报
      ├─ discover.lua      首页、排行榜、电台
      └─ social.lua        评论、点赞、一起听、播放活动
```

- 插件清单校验：schema 1 风格字段；目录包最多 256 文件、单文件 2 MiB、总量 8 MiB；禁止符号链接/越界路径；`kind` 默认 `gateway`，网关必须声明 `provider`。
- 运行时为 Luau（mlua），不是 Lazer 的 Lua 5.3；只能使用 Sulafat 已实现的 host 子集（json/url/log/info/resource/storage/cookie/now/random_hex/sleep/crypto/http）。`host.http` 仅 Windows 有 WinHTTP 传输，且仅 HTTPS + manifest 白名单主机 + 公网 IP 预检 + 禁重定向；响应 8 MiB、请求体 2 MiB。
- **不得复制闭源 `lazer.netease` 源码或读取 Lazer 的 `lua_plugin_data`**；用户本机安装的闭源插件属于用户个人，不入本仓库。
- 用户可见文案（manifest description / 插件输出）保持平台无关、简明，不写“未复制 Lazer”之类的免责声明；来源与授权边界写在本文件与文档中。
- 网络访问授权：Sulafat 在插件首次加载时用 `plugin_network_grants`（`state.json` 内 per-plugin true/false）做首次确认，弹出网络权限对话框（域名白名单、允许网络访问开关、本地存储说明）；未确认或拒绝时加载器把 manifest 的 `permissions.network` 清空，使 `host.http` 与 `download_media` 全部拒绝；允许后仍按 manifest 精确 host+port 白名单校验。

## `sulafat.netease` 实现要点

- clean-room 实现网易云公开 web/weapi/eapi 端点：AES-128-CBC/ECB、textbook RSA（`rsa_modpow`）、md5 digest；设备 Cookie 仅 eapi 注入；响应 AES-ECB hex 解密回退。
- 错误统一为 `{ error = { code?, httpStatus?, reason } }`：鉴权（40/41/44/301/302/401/403/HTTP 401）→ `code=40, httpStatus=401`；限流（-460/406/429/HTTP 429）→ `httpStatus=429`。
- 音质：`standard/higher/exhigh/lossless/hires`，默认 `exhigh`；caps `free=higher`、`vip=lossless`、`svip=hires`；`stream(id, quality)` 按 `model.membership` 封顶并沿阶梯向下回退请求 `/api/song/enhance/player/url/v1`，`freeTrialInfo` 试用返回错误码 70。
- 会员判定：`model.membership(profile)` 先按 `vipRights.redplus`（`vipCode=300`）→ SVIP、`vipRights.associator.rights`/`musicPackage` → VIP、`vipType=11/110`（黑胶 VIP）→ VIP；`account.fetch_user` 再调用 `/api/music-vip-membership/client/vip/info`（vip_info_v2，带 `expireTime`/`now`）按有效权益精确区分 SVIP/VIP，请求失败时回退 profile 判定；否则 free。账号查询 `/api/w/nuser/account/get` 缓存 5 分钟。
- 已实现但未全部联调的操作：账户（Cookie/密码/验证码/QR/logout/exportCookie）、目录（专辑/艺术家/歌单/收藏）、发现（首页/排行/推荐/电台）、社交（评论/一起听/上报）。真实联网验证范围见根目录文档或 Sulafat 的 `docs/PLUGINS-NETEASE.md`。

## 安装

复制 `plugins\<id>` 到 `<data>/plugins/<id>`（Windows 默认 `%LOCALAPPDATA%\Lilt\plugins`），在 Sulafat「设置 → Lua 插件」开启 Lua 总开关并重新加载，再打开目标插件的单个开关。

## 许可证

GPL-3.0-or-later；第三方许可保持不变。
