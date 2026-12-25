<h1 align="center">Pilift</h1>

<p align="center">
  原生 iOS / iPadOS 18+ 哔哩哔哩第三方客户端，适配 iOS 26 Liquid Glass
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white" alt="Swift 6.0">
  <img src="https://img.shields.io/badge/Platform-iOS%20%2F%20iPadOS%2018%2B-007AFF?logo=apple&logoColor=white" alt="iOS / iPadOS 18+">
  <a href="https://github.com/Cici0225/Pilift/releases"><img src="https://img.shields.io/github/v/release/Cici0225/Pilift?label=Release&color=FB7299" alt="Release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPLv3-blue.svg" alt="License: GPL v3"></a>
</p>

Pilift 是 [haikiseven/SwiftPili](https://github.com/haikiseven/SwiftPili) 的个人改造分支：在上游完整的原生 Swift 客户端之上，参照 PiliPlus / PiliNara 的布局与功能习惯做调整，材质保持上游原版。Bundle ID 为 `com.pilift.app`，与上游是两个独立应用，登录与数据互不继承。

## 界面预览

<p align="center">
  <img src="docs/images/screen-home.png" alt="首页推荐" width="31%">
  <img src="docs/images/screen-player.png" alt="视频播放与详情页" width="31%">
  <img src="docs/images/screen-bangumi.png" alt="番剧播放详情页" width="31%">
</p>

<p align="center">
  <img src="docs/images/screen-ipad-home.png" alt="iPad 首页推荐" width="31%">
  <img src="docs/images/screen-ipad-player.png" alt="iPad 视频播放与详情页" width="31%">
  <img src="docs/images/screen-ipad-bangumi.png" alt="iPad 番剧播放详情页" width="31%">
</p>

> 截图为上游界面，Pilift 的顶栏、底栏与全屏播放布局在此基础上有所调整。

## 特性

- **原生体验**：Swift 6 编写，适配 iOS 26 Liquid Glass，支持 iPad 分栏与多窗口。
- **播放**：DASH 点播、VideoToolbox 硬解与 AV1 解码、多 CDN 测速切换、超分补帧、10 段均衡器、画中画与后台播放；AirPlay / DLNA 投屏最高 4K。
- **弹幕与字幕**：高帧率弹幕、AI 人像防挡、双行云端字幕、实时语音字幕、离线双语翻译。
- **省时间**：AI 视频总结、高能进度条、BilibiliSponsorBlock 空降助手自动跳过恰饭片段。
- **浏览与账号**：推荐 / 热门 / 番剧 / 动态 / 专栏 / 私信，多账号登录，收藏与离线缓存。

## Pilift 的调整

- **播放逻辑**：自动播放开关与列表连播解耦——手动打开视频可以不自动播，列表与番剧集末自动续播；播放失败自动逐档降级（重试 → 换 CDN → 降画质）；全屏播放布局重排，高能条常显，音量可增强至 200%。
- **弹幕与字幕**：Pakku 合并弹幕、全链路过滤与白名单、副字幕语言记忆。
- **导航**：自定义底栏（显隐与排序）、底栏回收、首页与动态横滑跟手分页、动态五 Tab、收藏与订阅拆开、首页头像直达「我的」、长按图标快捷菜单。
- **历史**：番剧观看历史归并，同一部番剧只保留最后播放的一条。

## 下载安装

在 [Releases](https://github.com/Cici0225/Pilift/releases) 下载未签名 IPA，用 SideStore、AltStore、Feather、TrollStore 或 Sideloadly 自行签名安装。

## 从源码构建

需要 macOS + Xcode 26+ 与 [XcodeGen](https://github.com/yonaskolb/XcodeGen)。工程依赖同级目录的 `SwiftVLC` 与预编译的 libvlc 依赖：

```bash
git clone https://github.com/Cici0225/Pilift.git
git clone https://github.com/haikiseven/SwiftVLC.git
cd Pilift
./patches/apply.sh ../SwiftVLC
./scripts/fetch-prebuilt-deps.sh
cp LocalSigning.xcconfig.example LocalSigning.xcconfig  # 填入自己的 DEVELOPMENT_TEAM
xcodegen generate
open SwiftPili.xcodeproj
```

## 功能缺失

以下功能明确不补充：

- 分区 Tab
- 直播增强（现有直播入口保留）
- 离线缓存增强（现有离线功能保留）
- 补帧枚举、UP 主备注

## 致谢

- 上游 [haikiseven/SwiftPili](https://github.com/haikiseven/SwiftPili)：本项目的全部基础实现
- PiliPlus / PiliNara：布局与功能参照
- BilibiliSponsorBlock 空降助手、bilibili-API-collect
- [SwiftVLC](https://github.com/haikiseven/SwiftVLC)、[Kingfisher](https://github.com/onevcat/Kingfisher)、[VLC / libVLC](https://www.videolan.org)、[FFmpeg](https://ffmpeg.org)、[dav1d](https://code.videolan.org/videolan/dav1d)、[libplacebo](https://code.videolan.org/videolan/libplacebo)、[MoltenVK](https://github.com/KhronosGroup/MoltenVK)

## 免责声明

本项目为哔哩哔哩第三方开源客户端，仅用于学习与技术交流，与哔哩哔哩（Bilibili）官方无任何关联。使用本项目产生的账号与数据风险由使用者自行承担。

## 开源协议

本项目基于 [GNU General Public License v3.0](LICENSE) 开源协议发布，与上游保持一致。
