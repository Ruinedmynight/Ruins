# Ruins

面向 iPhone 与 iPad 的 SwiftUI 媒体播放器，最低系统版本 iOS 16。工程版本为 1.2.0（7），Bundle ID 为 `com.d2epsl2ep.ruins`。Ruins 与 Luma 的应用目录和钥匙串服务相互独立。安装后请重新导入片单、文件和服务器账号。

## 1.2.0 更新

打开「点播源 → 查看全部」可批量更新已开启的订阅、取消更新或仅重试失败项。单个订阅内也可刷新并查看上次成功时间。失败原因只在当前应用会话中显示。已关闭的本机源需从对应订阅内重新授权。

在播放列表里可以切换宫格与列表，输入数字精确查找集数，点「定位当前」返回正在播放的一集。没有集数信息的视频使用列表。

在「现在观看」点右上角编辑，可切换轮播、继续观看、我的收藏和站点推荐。在「点播源」点订阅卡片即可浏览站点或管理网盘登录，右上角加号管理全部订阅。多季剧集支持播放中选季，设置里可关闭沉浸模式细进度条。

## 1.1.0 更新

每个本机猫源使用独立的运行线程、端口、数据目录、登录会话和更新设置。进入对应订阅即可管理配置、登录网盘、更新模块或停止该源。同名站点显示所属订阅。再次添加相同地址会更新已有订阅。外部服务的账号数据由服务端管理，多个地址指向同一后台时可能共用账号。

旧版多个本机源曾共用数据的，升级后由第一个本机源保留。其他本机源请分别点「更新」并重新授权、登录。移除订阅会停止对应服务，保留设备上的原数据。各线程仍在同一应用进程中，请仅运行可信模块。

不预置猫源，也不自动添加测试订阅。打开「点播源 → 右上角加号」，手动粘贴可信猫源的 index.js.md5 或 index.js 地址。保持「使用外部服务」关闭，点「添加订阅」，确认信任后在本机启动。首次启动需下载校验过的兼容模块，第三方模块可以访问应用数据和网络。只添加可信来源。也支持直接添加外部服务的 /config 地址。

登录请打开「点播源 → 右上角加号 → 订阅名称 → 配置与网盘登录」，也可以在「全部站点」顶部进入。入口独立于站点筛选，不要求源返回 baseset。外部猫源须提供与 /config 同级的 /website 管理页。应用在站点内展示源自己的网页，不另外收集账号密码。已保存的订阅继续保留。如曾运行 1.0.2 且本机订阅已被清除，请重新手动添加。

## 1.0.1 更新

移除内置视频，升级时清理三条旧示例记录。放映厅短时间内复用已加载的推荐，刷新失败保留同一组站点的上次结果。自动模式在无结果时轮换候选站点。可从右上角菜单手动刷新，单站失败时也可直接重试。

## 开始使用

1. 到「片源」导入文件。多选视频与同名 SRT、VTT 可自动配对。视频复制到应用目录，删除影片时保留源文件。
2. 网络视频支持 HTTPS 和局域网 HTTP。片单使用 UTF-8 JSON 或 M3U，最大 4 MB。可参考 [剧集示例](Examples/series.json) 和 [片单示例](Examples/list.m3u)。HLS 使用视频直链入口。
3. 在「点播源 → 右上角加号」配置 TVBox、猫源或外部 /config 地址。新增订阅默认开启站点，刷新保留已有开关。聚合搜索最多同时查询五个内容站。选择「仅媒体库」可以只查设备上的索引。
4. 「媒体库」可切换收藏、剧集和历史，按分类过滤。长按海报可播放或收藏。详情页可导入字幕和弹幕、选择剧集、匹配海报、清除进度和移除影片。
5. 在播放器右上角切换线路、画质、播放内核或定时停止。底部提供倍速、字幕、选集与沉浸模式。画中画依赖系统内核和设备支持。
6. 可连接 WebDAV、SMB、Jellyfin 和 Emby。建议使用只读账号。局域网 HTTP 为明文传输。服务器凭据存储在钥匙串，片单与媒体地址存储在本机，请避免在地址中放置长期密钥。

只添加有权使用且可信的内容与脚本。在线搜索会向所选站点发送关键词。JS、drpy 与 JAR 接口支持部分规则，未提供完整 JVM 或 Android 运行环境。

## 构建

在 macOS 上准备 Xcode、iOS 模拟器、Node.js 24、npm 及 JDK 17 或以上版本。进入仓库根目录执行

```sh
bash build-ipa.sh
```

脚本会运行 Swift 样例测试，下载并校验 NodeMobile 18.20.4，交给 Xcode 解析 MPVKit 1.1.1 和 AMSMB2 4.0.3，生成图标与测试用短片（短片仅用于模拟器测试和 Windows 配套包），打包设备版本。单独打开 Ruins.xcodeproj 需要提供 NODE_DIR、自行嵌入框架并复制资源。输出包括

- `dist/Ruins-nosign.ipa`，安装前需要为主程序及 NodeMobile、AMSMB2 框架签名。
- `dist/Ruins-Bridge.zip`，可选的 Windows JAR 服务，使用说明见 [Bridge](Bridge/使用说明.txt)。
- `dist/screens/`，模拟器预览成功时生成。预览不再自动添加订阅。

[GitHub Actions 工作流](.github/workflows/ipa.yml) 支持手动构建和 main 分支推送构建。发布目标仓库前请先确定可见性和代码使用范围。

## 验证

Windows、Linux 或 macOS 安装 Node 和 JDK 后可执行以下测试。确保 javac 和 jar 均在 PATH 中。

```sh
node Tests/runtime.cjs
node Tests/compat.cjs
npm ci --prefix Runtime/fetch --ignore-scripts --no-audit --no-fund
node Tests/loopback.cjs
```

测试使用示例脚本与回环服务，覆盖 JS、drpy、JAR、网页解析、搜索与源内会话隔离。Swift 测试在 macOS 构建阶段执行，新增了媒体库刷新、去重、损坏存档保护、M3U 引号字段与 HLS 识别用例。实际流媒体可用性、设备解码、签名和画中画需在目标环境验证。

## 代码来源

参考 [Luma-iOS 16e47f5](https://github.com/d2epsl2ep/Luma-iOS/tree/16e47f5063c24b451b3ab2738624dd79e6403140)。应用层已重写，仍复用原工程的兼容模块。

| 模块 | 实现范围 |
| --- | --- |
| App、Collection、Search、Sources | 新应用入口、导航、导入、放映厅、媒体库、详情、聚合搜索、片源管理和设置 |
| Library、Cinema、Tracks | 新增统一存档、片单解析、播放控制与换线流程、字幕候选选择。沿用媒体模型、时间轴解析与 AVPlayer 会话 |
| Box、BoxUI、Folio、Discovery、Theater、SiteHealth | 保留并调整站点协议、在线推荐、在线详情、服务器配置、检测和部分播放器组件 |
| Playback、Remote、Share、Resolvers、Runtime、Bridge | 复用播放与服务适配，更新应用名称、外部站点接口及打包路径 |
| Art、Tests | 新图标，保留原版短片生成器和兼容用例，增加媒体库和回环服务测试 |

第三方组件见 [AMSMB2](https://github.com/amosavian/AMSMB2)、[MPVKit](https://github.com/mpvkit/MPVKit)、[NodeMobile](https://github.com/nodejs-mobile/nodejs-mobile) 和 [LGPL 2.1](LGPL-2.1.txt)。

This product uses the TMDB API but is not endorsed or certified by TMDB.
