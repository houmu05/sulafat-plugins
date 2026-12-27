# Sulafat Lua 插件

为 [Sulafat / 天琴](https://github.com/houmu05/sulafat) 提供的 Lua 插件集合。插件**不随 Sulafat 应用本体分发**，需要按需安装到 Sulafat 的插件目录。

## 使用声明

本插件仓库是非官方第三方项目，与网易云音乐（NetEase Cloud Music）及其他在线音乐平台无隶属、合作、授权或官方支持关系。

本项目涉及的 Web 接口并非官方公开稳定 API，可能随时变更、失效或受到访问限制。本项目仅用于个人学习、研究与技术交流。使用者应自行遵守适用法律法规、平台服务条款与账号权限要求，并对自己的使用行为负责。

本插件仅用于扩展本地音乐播放器的本地功能，不提供、不托管、不分发任何音乐内容，不内置任何在线音乐平台账号、私有接口或音源。插件由作者独立开发，非播放器项目官方背书；插件行为及使用后果由插件作者与使用者自行承担。

请勿将本项目用于绕过访问控制、未经授权获取数据、侵犯隐私或其他合法权益、绕过会员/DRM/付费墙、登录或同步在线平台账号、大规模高频请求、干扰平台正常服务或实质替代官方音乐客户端等用途。请尊重版权，仅用于管理您合法持有的本地音乐文件。

## 当前插件

| 插件 | 说明 |
| --- | --- |
| [`sulafat.netease`](plugins/sulafat.netease) | 网易云音乐 Lua 网关：搜索、歌词、登录、歌单/收藏、评论、按账号会员等级分级的音质选择 |
| [`sulafat.bilibili`](plugins/sulafat.bilibili) | 哔哩哔哩 Lua 网关：WBI 搜索、DASH 音频取流、字幕/LRCLIB 歌词、收藏夹、扫码/Cookie 登录 |

## 安装

1. 在 Sulafat 的「设置 → Lua 插件」中打开 **Lua 总开关**。
2. 把插件文件夹（例如 `plugins\sulafat.netease`）复制到 Sulafat 的插件目录：
   - Windows：`%LOCALAPPDATA%\Lilt\plugins\sulafat.netease`
   - 使用自定义数据目录时：`<LILT_DATA_DIR>\plugins\sulafat.netease`
3. 回到「设置 → Lua 插件」点「重新加载插件」，确认插件出现在列表中并打开它的启用开关。
4. 第一次启动时 Sulafat 会弹出该插件的「网络访问权限」授权框，列出清单声明的白名单域名；确认「允许网络访问」打开后点「关闭」。关闭开关会拒绝网络，插件只能在离线状态运行；允许后也只能访问清单里的域名。

示例（PowerShell）：

```powershell
$src = ".\plugins\sulafat.netease"
$dst = Join-Path $env:LOCALAPPDATA "Lilt\plugins\sulafat.netease"
New-Item -ItemType Directory -Force (Split-Path $dst) | Out-Null
Copy-Item -Path $src -Destination $dst -Recurse -Force
```

## 插件目录约定

- 每个插件一个文件夹，必须包含 `manifest.json`（Lazer schema 1 风格）和入口文件（默认 `entry.lua` 或 `main.lua`）。
- 入口返回 `{ call = function(operation, args) ... end }`；包内模块通过 `require("ncm.module")` 加载。
- 插件只能访问 `manifest.json` 的 `permissions.network` 白名单 HTTPS 主机，数据写入自身隔离 storage（`plugin_data/<id>/storage.json`）。
- 首次加载某个声明网络的插件时，Sulafat 会弹出网络访问授权框；未授权或被拒绝的插件以空白名单运行，任何 HTTPS 请求都会失败。
- 不在本仓库放置闭源 `lazer.netease` 插件源码。

## 许可证

本仓库原创代码与文档采用 **GPL-3.0-or-later**，见 [LICENSE](LICENSE)。第三方组件与上游服务条款保持不变。
