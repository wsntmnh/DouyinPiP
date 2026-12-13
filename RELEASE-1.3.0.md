# 抖音小窗 1.3.0（2026-12-13）

Ws 实测确认：视频播放时播放器层 0 个、视频列表没找到。
抖音不用 AVPlayerLayer 渲染，换打法。

## 改动
- Hook AVPlayer 创建/换片（initWithPlayerItem / initWithURL /
  replaceCurrentItemWithPlayerItem），登记抖音创建的播放器实例
- 画中画：用抓到的播放器自建 AVPlayerLayer 塞到主窗口最底层开小窗
- 自动连播：进度检测改用抓到的播放器
- 视频列表查找放宽：不再要求 pagingEnabled（抖音可能自绘分页）
- 检测信息改为：捕获播放器数/播放中数、播放器层数、视频列表、画中画支持

## 待真机验证
- 捕获播放器是否 >0（若仍为 0，抖音用的是自研播放内核，
  画中画和连播都要另想办法）
- 立即小窗测试能否开小窗、切 App 自动小窗、播完连播
