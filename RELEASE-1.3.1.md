# 抖音小窗 1.3.1（2026-12-13）

Ws 提供 DYYY 2.3.0 dylib 参考。分析结论：
- DYYY 没有画中画（画中画/小窗字符串均为 0）
- DYYY 的自动连播是打开抖音自带开关：
  AWEFeedIPhoneAutoPlayManager 的 isAutoPlayOpen / setIsAutoPlay:
- DYYY 也 hook AVPlayer 创建（initWithPlayerItem 等），
  印证 1.3.0 抓播放器实例的路子

## 改动（在 1.3.0 基础上）
- Hook AWEFeedIPhoneAutoPlayManager.isAutoPlayOpen：
  我们的连播开关开着时恒返回 YES；hasIphoneAutoPlaySwitch 同理
- 原生连播 hook 成功时停用滚动兜底，避免跳两个
- 检测信息增加连播方式：原生/滚动兜底
