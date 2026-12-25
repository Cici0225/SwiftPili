<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/app-icon-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/images/app-icon-light.png">
    <img src="docs/images/app-icon-light.png" alt="Pilift Icon" width="120" height="120">
  </picture>
</p>

<h1 align="center">Pilift</h1>

<p align="center">
  原生 iOS / iPadOS 18+ 哔哩哔哩第三方客户端（适配 iOS 26+ Liquid Glass）
</p>

<p align="center">
  <a href="https://github.com/haikiseven/SwiftPili/actions/workflows/build.yml"><img src="https://github.com/haikiseven/SwiftPili/actions/workflows/build.yml/badge.svg" alt="Build & Release IPA"></a>
  <a href="https://github.com/haikiseven/SwiftPili/actions/workflows/tests.yml"><img src="https://github.com/haikiseven/SwiftPili/actions/workflows/tests.yml/badge.svg" alt="Unit Tests"></a>
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white" alt="Swift 6.0">
  <img src="https://img.shields.io/badge/Platform-iOS%20%2F%20iPadOS%2018%2B-007AFF?logo=apple&logoColor=white" alt="iOS / iPadOS 18+">
  <a href="https://github.com/haikiseven/SwiftPili/releases"><img src="https://img.shields.io/github/v/release/haikiseven/SwiftPili?include_prereleases&label=Release&color=FB7299" alt="Release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPLv3-blue.svg" alt="License: GPL v3"></a>
  <a href="https://github.com/haikiseven/SwiftPili/stargazers"><img src="https://img.shields.io/github/stars/haikiseven/SwiftPili?style=social" alt="GitHub Stars"></a>
</p>

由于在 iOS 上经历了糟糕的 flutter 使用体验，本人决定制造一个本地人 iOS 客户端。

## 声明

该项目由多个溜溜梅编写而成，所以本项目不对你的账号和使用体验负责。使用该项目即视为你同意以上条款。

## 界面预览

### iPhone

<p align="center">
  <img src="docs/images/screen-home.png" alt="iPhone 首页推荐" width="31%">
  <img src="docs/images/screen-player.png" alt="iPhone 视频播放与详情页" width="31%">
  <img src="docs/images/screen-bangumi.png" alt="iPhone 番剧播放详情页" width="31%">
</p>

### iPad

<p align="center">
  <img src="docs/images/screen-ipad-home.png" alt="iPad 首页推荐" width="31%">
  <img src="docs/images/screen-ipad-player.png" alt="iPad 视频播放与详情页" width="31%">
  <img src="docs/images/screen-ipad-bangumi.png" alt="iPad 番剧播放详情页" width="31%">
</p>

### iPhone Duo

<p align="center">
  <img src="docs/images/screen-duo-home.png" alt="iPhone Duo 首页推荐" width="32%">
  <img src="docs/images/screen-duo-player.png" alt="iPhone Duo 视频播放与评论分栏" width="32%">
  <img src="docs/images/screen-duo-bangumi.png" alt="iPhone Duo 番剧播放与评论分栏" width="32%">
</p>

## 特色功能

- **原生界面**：用 Swift 6 和 UIKit 编写，适配 iOS 26 Liquid Glass，提供 6 种颜色的应用图标，支持 iPad 分栏、多窗口和硬件键盘快捷键。
- **投屏**：支持 AirPlay 和 DLNA，最高 4K、60 帧和 HDR。结束投屏后声音自动回到原来的耳机或扬声器。
- **节省时间**：AI 视频总结可以直接跳到对应位置，进度条显示高能片段，[BilibiliSponsorBlock 空降助手](#bilibilisponsorblock-空降助手)能自动跳过恰饭。点一下画面里的弹幕就能点赞、复制或屏蔽。
- **系统整合**：支持 B 站官方的震动视频和跟随鼓点的实时震动，可以边看边截取片段做成 GIF，后台下载会显示在灵动岛上。
- **收藏与离线整理**：收藏夹可以按条件筛选，满 1000 条时自动新建私密收藏夹继续存放。离线视频按 UP 主分类，锁屏状态下也能按列表连续播放。

## 功能一览

<table>
  <tr>
    <td width="50%" valign="top">

#### 播放与画质
- DASH 点播与直播流播放
- `VideoToolbox` 硬解与 `dav1d` AV1 解码
- 多 CDN 测速切换与多连接分片加速
- 视频超分补帧与 10 段音频均衡器
- 氛围灯、画中画、小窗和后台播放
- 合集、多 P 和番剧共用同一个全屏选集抽屉

    </td>
    <td width="50%" valign="top">

#### 弹幕与播控
- 高帧率弹幕渲染与发送
- Mode 7 高级弹幕与 AI 人像防挡蒙版
- 点选画面中的弹幕进行点赞、复制或屏蔽
- 内置与外挂双语字幕
- 雪碧图拖动预览与视频章节分段
- Stein 互动视频分支与竖屏短视频流

    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">

#### 浏览与社区
- 推荐、热门、分区和全局搜索
- 新番时间表、每周必看和入站必刷
- 番剧多季与 PV 选集，直播间
- 动态（多图浏览、转发和评论）
- 专栏、音频区、私信和系统通知
- 按关键词和 UP 主本地屏蔽，AI 评论过滤

    </td>
    <td width="50%" valign="top">

#### 账号与离线
- 扫码、密码和短信登录，多账号切换
- 观看历史、稍后再看和桌面小组件
- 收藏夹筛选、跨收藏夹搜索和自动分卷
- 批量缓存选集，连同弹幕和字幕一起离线
- 离线视频按 UP 主和剧集分类，支持循环连播
- 不重新编码，直接合并导出为 MP4

    </td>
  </tr>
</table>

### BilibiliSponsorBlock 空降助手

空降助手会在普通视频中读取社区标注的恰饭、片头和片尾等片段。在「我的 → 设置 → 弹幕、字幕与空降助手 → SponsorBlock」里可以为每种片段选择自动跳过、静音、手动跳过或关闭，也可以按投票分数过滤。

- 默认服务器为 `bsb.prts.cc`，可切换到 `bsb.mugendaimewtype.com` 或填写自定义服务器地址。原来使用 `bsbsb.top` 的设置会迁移到新的默认服务器。
- 在播放器的「SponsorBlock」面板里可以标记、提交片段和投票，这些请求都发往当前选中的服务器。

## 下载安装（IPA）

发布的都是**未签名的 Release IPA**，可以用 **SideStore、AltStore、Feather、TrollStore 或 Sideloadly** 自签安装或直接安装。

- **订阅侧载源（自动更新）**：在 SideStore、AltStore 或 Feather 中添加下面的地址，应用内「设置 → 诊断与关于 → 关于」也可以复制：
  - 正式版 / RC 订阅源（推荐）：
    ```text
    https://raw.githubusercontent.com/haikiseven/SwiftPili/altsource/altsource.json
    ```
  - 每日 Nightly 订阅源（`develop` 有新提交时每日凌晨 2 点自动更新）：
    ```text
    https://github.com/haikiseven/SwiftPili/releases/download/nightly/altsource.json
    ```
- **直接下载**：在 [Releases](https://github.com/haikiseven/SwiftPili/releases) 中选择版本，[`nightly`](https://github.com/haikiseven/SwiftPili/releases/tag/nightly) 为每日滚动构建，`v*` 为 RC 预览版与正式版。

## 从源码构建

### 环境要求

- macOS + Xcode 26+（iOS 18.0+ 部署目标，Swift 6）
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`）
- `curl` 或 [GitHub CLI](https://cli.github.com/)（`gh`）

### 1. 克隆仓库并准备同级 `SwiftVLC`

`project.yml` 与 `Package.swift` 依赖同级目录 `../SwiftVLC`：

```bash
git clone https://github.com/haikiseven/SwiftPili.git
git clone https://github.com/haikiseven/SwiftVLC.git
cd SwiftPili
./patches/apply.sh ../SwiftVLC
```

### 2. 获取预编译依赖（`libvlc` + `ExportMediaDependencies`）

**推荐方式：** 运行下面的脚本，它会从本仓库的 [`deps-v1`](https://github.com/haikiseven/SwiftPili/releases/tag/deps-v1) Release 下载预编译的 XCFramework，校验 SHA-256 后解压到对应目录。有 `gh` 时用 `gh`，否则用 `curl` 匿名下载。

```bash
./scripts/fetch-prebuilt-deps.sh
```

**自行编译（可选）：** 按 `patches/libvlc/README.md` 在 `../SwiftVLC` 中构建 `Vendor/libvlc.xcframework`，再按 `Packages/MediaExportNative/README.md` 构建导出模块的依赖：

```bash
./scripts/build-export-media.sh --sdk iphoneos --arch arm64
./scripts/build-export-media.sh --sdk iphonesimulator --arch arm64
./scripts/build-export-media.sh --package-only
```

### 3. 配置本地代码签名

`project.yml` 通过 `Configuration/Signing.xcconfig` 默认使用空的 `DEVELOPMENT_TEAM`，同时会读取仓库根目录下的 `LocalSigning.xcconfig`（该文件不进 git）：

```bash
cp LocalSigning.xcconfig.example LocalSigning.xcconfig
# 编辑 LocalSigning.xcconfig，填入你自己的 DEVELOPMENT_TEAM（以及可选的 PRODUCT_BUNDLE_IDENTIFIER）
```

### 4. 生成 Xcode 工程并运行

```bash
xcodegen generate
open SwiftPili.xcodeproj
```

也可以在命令行里为模拟器构建，不需要签名：

```bash
DEVICE="$(./scripts/pick-simulator.sh)"
xcodebuild build \
  -project SwiftPili.xcodeproj \
  -scheme SwiftPili \
  -configuration Debug \
  -destination "platform=iOS Simulator,name=$DEVICE" \
  CODE_SIGNING_ALLOWED=NO
```

## 项目结构

| 目录 | 内容 |
|---|---|
| `SwiftPili/App/` | 应用入口、生命周期、窗口与屏幕方向 |
| `SwiftPili/Navigation/` | 路由和深链解析 |
| `SwiftPili/Core/` | 网络请求与 WBI 签名、登录与 Keychain、SwiftData 存储、离线下载和通用工具 |
| `SwiftPili/SharedUI/` | 通用组件、信息流列表、图片浏览器、分享卡片和主题 |
| `SwiftPili/Player/` | 播放器、解复用解码渲染管线、投屏、GIF 制作、震动反馈、弹幕和播控界面 |
| `SwiftPili/Features/` | 首页、视频、番剧、直播、动态、消息、搜索、专栏、音乐、我的和设置 |
| `SwiftPiliWidgets/` | 桌面小组件和下载进度的实时活动 |
| `Packages/PiliPlayerKit/` | 播放器基础模块（SwiftPM） |
| `Packages/MediaExportNative/` | 基于 C 和 FFmpeg 的离线导出与直播流解复用 |
| `patches/` | `libvlc` 与 `SwiftVLC` 的补丁和验证脚本 |
| `scripts/` | 构建、拉取依赖、生成侧载源和本地发布脚本 |
| `Design/` | 应用图标生成脚本 |

## GitHub Actions 与自动发布

- [`build.yml`](.github/workflows/build.yml)：推送 `main` 或提交 PR 时归档未签名的 Release IPA 作为构建产物；推送 `v*` 标签时发布对应的 Release 并同步更新 `altsource` 分支的 `altsource.json`。
- [`nightly.yml`](.github/workflows/nightly.yml)：每天凌晨 2 点（UTC+8）检查 `develop` 是否有新提交，有更新时自动构建并发布滚动的 `nightly` Pre-release 与 `altsource.json`。
- [`tests.yml`](.github/workflows/tests.yml)：在模拟器上运行全部单元测试。
- [`scripts/publish-nightly-local.sh`](scripts/publish-nightly-local.sh)：在本机归档 Release IPA，并发布到 `nightly`、`nightly-develop` 或指定的版本标签。

## 致谢

- [PiliPlus](https://github.com/bggRGjQaUbCoE/PiliPlus)
- [BilibiliSponsorBlock 空降助手](https://github.com/BilibiliSponsorBlock/plugin)及其[服务端](https://github.com/BilibiliSponsorBlock/server)
- [bilibili-API-collect](https://github.com/SocialSisterYi/bilibili-API-collect)
- [SwiftVLC](https://github.com/harflabs/SwiftVLC)
- [Kingfisher](https://github.com/onevcat/Kingfisher)
- [VLC / libVLC](https://www.videolan.org/vlc/)
- [FFmpeg](https://ffmpeg.org/)
- [dav1d](https://code.videolan.org/videolan/dav1d)
- [libplacebo](https://code.videolan.org/videolan/libplacebo)
- [MoltenVK](https://github.com/KhronosGroup/MoltenVK)

## 免责声明

本项目为哔哩哔哩第三方开源客户端，仅用于学习与技术交流，与哔哩哔哩（Bilibili）官方无任何关联。

## 开源协议

本项目基于 [GNU General Public License v3.0](LICENSE) 开源协议发布。

---

## Pilift 说明

**Pilift** 是基于上游 [haikiseven/SwiftPili](https://github.com/haikiseven/SwiftPili) 的 fork（Bundle ID `com.pilift.app`），在其原生 Swift 客户端基础上，按 PiliPlus / PiliNara 的布局与功能逐步补齐，材质保持 SwiftPili 原版、全屏只调整空间布局。上游的功能、构建方式与 GPL-3.0 协议见上文，Pilift 的改动同样以 GPL-3.0 发布。

### Pilift 已补齐 / 调整

- **播放**：自动播放开关与列表连播解耦（手动打开可不自动播、集末自动续播、手动下一集直接播）；播放失败自动逐档降级（重试 → 换 CDN → 逐档降画质）；PCDN 镜像改写校验；PGC 番剧/影视取流修复；全屏布局按定版重排（顶栏听视频/隔空播放/SponsorBlock/更多、左侧锁定+在线人数、右侧常驻截屏、底栏倍速/发弹幕居中）；未全屏底栏精简；高能条常显；音量增强 200%、五项画面参数与音频延迟；全屏更多补手动画中画、查看笔记、保存封面、播放地址。
- **弹幕与字幕**：Pakku 合并弹幕、全链路过滤与白名单、副字幕语言记忆；双行云端字幕、实时语音字幕、离线双语翻译与 SponsorBlock 保留上游实现。
- **导航与首页**：自定义底栏（首页/动态/直播/我的/搜索/追番/订阅/历史/收藏/稍后再看显隐排序）、底栏回收全板块、首页直播 Tab 与 Tab 排序显隐、首页横滑跟手切 Tab、顶栏左上角头像跳我的页、私信移至我的页并带未读角标、长按图标快捷菜单（搜索/观看历史/收藏/订阅）。
- **动态与我的**：动态五 Tab（全部/视频/番剧/专栏/直播）、全部 Tab 横滑跟手切 UP（头像排固定、选中粉圈跳）、收藏与订阅拆开并列、番剧观看历史归并只留最后播放一条。
- **其他**：主题色 RGB 取色、应用图标固定不随主题同步、AI 视频助手（本地拼答版，未调用大模型）、搜索 `#` 标签语义、首页长按保存封面。

### 功能缺失（明确不补）

- **分区**：首页分区 Tab 缺失，暂不补充。
- **直播增强**：直播相关增强功能不补充（现有直播入口保留）。
- **离线缓存增强**：离线缓存的增强功能（如文件夹双视图等）不补充；现有离线功能保留不动。
- **补帧枚举、UP 备注**：明确不要，不做。
- 已知限制：AI 视频助手为本地拼答、搜索 `#` 标签未接独立标签 API、动态视频/直播 Tab 接口仍需真机对照；快捷菜单与应用图标的 PNG 素材需随源码一并提供，缺失时不影响编译但图标不显示。

### 感谢

感谢上游 [haikiseven/SwiftPili](https://github.com/haikiseven/SwiftPili) 的完整原生实现，以及 PiliPlus、PiliNara 提供的布局与功能参照；感谢 BilibiliSponsorBlock、bilibili-API-collect、SwiftVLC、Kingfisher、VLC/libVLC、FFmpeg、dav1d、libplacebo、MoltenVK 等开源项目（见上文致谢）。
