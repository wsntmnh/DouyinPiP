# 抖音小窗 DouyinPiP

独立小插件，给抖音加系统画中画，和「抖音优化」等其他插件共存注入。

- 悬浮「小窗」按钮：点一下当前视频进画中画，再点关闭；可拖动
- 切 App 自动小窗：视频播放中切走自动进小窗，长按按钮开关（默认开）
- 只注入抖音（com.ss.iphone.ugc.Aweme），rootless，iOS 14+
- 依赖 ElleKit / MobileSubstrate / libhooker 任一注入框架

原理：在抖音界面层级里找正在播放的 AVPlayerLayer，用系统
AVPictureInPictureController 开小窗。不 hook 抖音内部类。

构建：GitHub Actions（macos-26）clang 编译 arm64+arm64e dylib，
ad-hoc 签名，手工打包 rootless .deb。
