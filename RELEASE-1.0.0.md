# 抖音小窗 1.0.0（2026-12-13）

Ws 在三个候选里选了 C 画中画小窗，独立插件实现，不改抖音优化。

## 功能
- 悬浮「小窗」按钮（可拖动）：点一下当前视频进系统画中画，再点关闭
- 切 App 自动小窗：播放中切走自动进小窗；长按按钮开关，默认开，状态存抖音的 UserDefaults
- 找不到播放器/启动失败有文字提示，方便实测反馈

## 实现
- 只注入 com.ss.iphone.ugc.Aweme，rootless 路径 /var/jb
- 遍历窗口层级找正在播放、可见面积最大的 AVPlayerLayer
- AVPictureInPictureController 开小窗；不 hook 抖音内部类
- 穿透窗口承载按钮，不挡抖音界面触摸

## 已知风险（待真机验证）
- 抖音若不用 AVPlayerLayer 渲染（Metal 自绘），会提示没找到播放器
- 下拉控制中心也会触发自动小窗（willResignActive），烦了再改
- 与抖音优化的后台保活可能互相影响
