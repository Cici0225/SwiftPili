<h1 align="center">Pilift</h1>

<p align="center">
  原生 Swift 哔哩哔哩第三方客户端，为 iOS / iPadOS 而作，适配 Liquid Glass
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white" alt="Swift 6.0">
  <img src="https://img.shields.io/badge/Platform-iOS%20%2F%20iPadOS%2018%2B-007AFF?logo=apple&logoColor=white" alt="iOS / iPadOS 18+">
  <a href="https://github.com/Cici0225/Pilift/releases"><img src="https://img.shields.io/github/v/release/Cici0225/Pilift?label=Release&color=FB7299" alt="Release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPLv3-blue.svg" alt="License: GPL v3"></a>
</p>

Pilift 基于上游 [haikiseven/SwiftPili](https://github.com/haikiseven/SwiftPili)，参照 PiliPlus / PiliNara 的布局与功能习惯做个人化调整，材质保持上游原版。Bundle ID 为 `com.pilift.app`，与上游是两个独立应用，登录与数据互不继承。

## 界面预览

<p align="center">
  <img src="docs/images/pilift-home.jpg" alt="首页推荐" width="31%">
  <img src="docs/images/pilift-player.jpg" alt="视频播放页" width="31%">
  <img src="docs/images/pilift-hot.jpg" alt="热门" width="31%">
</p>

## 特性

### 播放

- DASH 点播、VideoToolbox 硬解与 AV1 解码、多 CDN 测速切换、PCDN 镜像改写校验
- 自动播放开关与列表连播解耦：手动打开视频可以不自动播，列表与番剧集末自动续播
- 播放失败自动逐档降级：原样重试 → 换 CDN → 逐档降画质，终态可手动换 CDN / 降画质
- 全屏播放布局重排，高能进度条常显，章节、A-B 循环、倍速、画质与音质切换
- 画面增强、运动补帧、五项画面参数（亮度 / 对比度 / 饱和度 / 色调 / 伽马）与音频延迟
- 10 段均衡器、音量增强至 200%、听视频、定时关闭
- 画中画（自动与手动）、后台播放、AirPlay / DLNA 投屏最高 4K
- BilibiliSponsorBlock 空降助手，自动跳过恰饭片段
- 查看笔记、保存封面、复制播放地址、截图、制作 GIF

### 弹幕与字幕

- 高帧率弹幕、AI 人像防挡、弹幕密度与样式设置
- Pakku 合并弹幕、全链路过滤与白名单（关键词与发送者豁免）
- 双行云端字幕、副字幕语言记忆、实时语音字幕、离线双语翻译

### 导航与浏览

- 首页推荐 / 热门 / 排行榜 / 番剧 / 影视 / 直播，横滑跟手分页切换，Tab 可排序与显隐
- 动态五 Tab（全部 / 视频 / 番剧 / 专栏 / 直播），选中 UP 后横滑跟手切换各 UP 动态
- 自定义底栏：首页、动态、直播、我的、搜索、追番、订阅、历史、收藏、稍后再看可显隐与排序
- 底栏滚动回收，全板块生效
- 首页左上角头像直达「我的」，私信移至「我的」页，未读数量三处角标提示
- 「我的」页收藏与订阅拆开并列，追番、历史、稍后再看、下载快捷入口
- 长按应用图标快捷菜单：搜索、观看历史、收藏、订阅
- 搜索支持 `#` 标签语义，主题色支持 RGB 取色

### 历史与账号

- 番剧观看历史归并：同一部番剧只保留最后播放的一条，点入恢复集数列表
- 多账号登录、私信、专栏、AI 视频总结与问答
- 批量离线缓存，含弹幕与字幕

### 待补

- （分区：待补）
- （直播增强：待补，现有直播入口保留）
- （离线缓存增强：待补，现有离线功能保留）
- （补帧枚举：待补）
- （UP 主备注：待补）

## 下载安装

在 [Releases](https://github.com/Cici0225/Pilift/releases) 下载未签名 IPA，用 SideStore、AltStore、Feather、TrollStore 或 Sideloadly 自行签名侧载安装。

## 为上游补全的功能

Pilift 不是上游的同步镜像。以下为相对上游 SwiftPili 的补全、调整与优化，参照 PiliPlus / PiliNara / 液态玻璃版 PiliPlus，材质保持上游原版：

- 播放补全
  - 自动播放开关
  - 自动播放与连播解耦
  - 去掉集末连播等待，立即下一集
  - 播放失败自动逐档降级
  - 音量增强 200%
  - 手动画中画
  - 查看笔记
  - 增加保存封面
  - 复制播放地址
  - 五项画面参数
  - 音频延迟
- 调整播放器布局
- 高能进度条常显
- 弹幕与字幕补全
  - Pakku 合并弹幕
  - 全链路过滤与白名单
  - 副字幕语言记忆
- 导航与浏览补全
  - 自定义底栏扩充
  - 底栏回收全板块
  - 首页 Tab 排序显/隐
  - 首页横滑跟手分页
  - 动态横滑跟手分页
  - 收藏与订阅拆开
  - 首页头像直达「我的」
  - 私信移「我的」页
  - 搜索 # 标签
  - AI 视频问答入口
  - 主题色 RGB 取色
- 优化与修复
  - 取流补齐风控参数
  - PCDN 镜像改写校验
  - PGC 番剧影视接口修复
  - 番剧历史 bug 修复

上游的 SponsorBlock、实时语音字幕、离线双语翻译、画面增强与均衡器均原样保留，未做降级。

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

## 致谢

- 上游 [haikiseven/SwiftPili](https://github.com/haikiseven/SwiftPili)：本项目的全部基础实现
- [PiliPlus](https://github.com/guozhigq/piliplus) 与 [PiliNara](https://github.com/Starfallan/PiliNara)：布局与功能参照
- [液态玻璃版 PiliPlus](https://github.com/MichaelXiao-GIS/PiliPlus-LiquidGlass)：全屏播放布局参照
- BilibiliSponsorBlock 空降助手、bilibili-API-collect
- [SwiftVLC](https://github.com/haikiseven/SwiftVLC)、[Kingfisher](https://github.com/onevcat/Kingfisher)、[VLC / libVLC](https://www.videolan.org)、[FFmpeg](https://ffmpeg.org)、[dav1d](https://code.videolan.org/videolan/dav1d)、[libplacebo](https://code.videolan.org/videolan/libplacebo)、[MoltenVK](https://github.com/KhronosGroup/MoltenVK)

## 免责声明

本项目为哔哩哔哩第三方开源客户端，仅用于学习与技术交流，与哔哩哔哩（Bilibili）官方无任何关联。使用本项目产生的账号与数据风险由使用者自行承担。

## 开源协议

本项目基于 [GNU General Public License v3.0](LICENSE) 开源，与上游保持一致。
