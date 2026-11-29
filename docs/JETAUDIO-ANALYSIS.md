# jetAudio + VibeGo 注入包分析

样本：`jetAudio-VibeGo注入-v1.1.ipa`（jetAudio 12.0.0，`com.jetappfactory.jetaudio`，arm64）。

## 1. jetAudio 的播放链路

主二进制 `Payload/jetAudio.app/jetAudio` 的导入符号：

- `AVPlayer` / `AVPlayerItem` / `AVPlayerLayer` / `AVURLAsset` / `AVAssetReader`
- `AVAudioPlayer` / `AVAudioSession`
- `ExtAudioFileOpenURL` / `ExtAudioFileRead` / `ExtAudioFileSeek` / `ExtAudioFileSetProperty`
- `AudioQueueNewOutput` / `AudioQueueEnqueueBuffer` / `AudioQueueStart` / `AudioQueuePause` / `AudioQueueStop`

ObjC 层 `JAudioPlayer`（187 个方法）的核心 ivar：

```
mJPlayer    type ^{JFFilePlayer=^^?}   // C++ 播放引擎
mTempPlayer type @"AVAudioPlayer"      // 一次性提示音
```

`JAudioPlayer` 还实现了 `initEngine` / `closeEngine` / `onEngineMsg:` /
`handleMsg_ChapterChanged:` 等，说明本地音乐由 C++ `JFFilePlayer`（ExtAudioFile 解码 +
AudioQueue 输出）播放。

**结论：**

- 没有 `AVAudioEngine` 类/符号，`SFEngineInjector` 的
  `-[AVAudioEngine connect:to:format:]` hook 对 jetAudio 的本地音乐无效。
- `AVPlayer` 主要出现在广告/视频组件里，补 AVPlayer 接管也覆盖不到 JFFilePlayer。
- VibeGo 的 `HearingLink.dylib` 只是蓝牙助听器控制（`HLLink`、
  `HLPlayMonitor`、`HLAudioProbe2`、`HLCallProbe2`、`HLKeepAlive`），
  没有 `UIWindow`、悬浮按钮或设置页，也不 swizzle `AVAudioEngine`。
  用户截图中半出屏的“音效”圆钮是本项目 `SoundEffectsInject` 的按钮。

## 2. 注入关系

IPA 的 `LC_LOAD_DYLIB` 只有：

```
@rpath/ipacrack_ioscodevn.dylib
@executable_path/Frameworks/HearingLink.dylib
```

包内没有 `SoundEffectsInject.dylib`。即：这个 IPA 只是 VibeGo 注入版，我们的 dylib
需要通过 TrollFools/ESign 再注入；旧注入副本不会因为替换电脑上的文件而更新。

## 3. 冲突检查

- VibeGo `HearingLink.dylib`：无 UIWindow、无悬浮 UI、无 AVAudioEngine swizzle，
  与我们的悬浮窗和 `AVAudioEngine` hook 不冲突。
- `ipacrack_ioscodevn.dylib`：只有 SCLAlertView 等 UI 组件，无音频 hook。
- 真正的冲突不是符号，而是“按钮窗口 frame 为零/越界 + 点击路径不可靠”，
  已通过显式 frame、安全区钳制、比例持久化、长按/三连点兜底解决。

## 4. 若要处理 jetAudio 的音乐输出

| 路径 | 可行性 | 副作用 / 风险 |
| --- | --- | --- |
| `AVAudioEngine` hook | 不可行 | jetAudio 不使用 |
| `AVPlayer` + `MTAudioProcessingTap` | 技术可行但覆盖不到 JFFilePlayer | 实时 PCM 回调，需要手动渲染 AudioUnit 图；HLS/DRM/AirPlay 可能绕过；增加延迟 |
| `AudioQueueEnqueueBuffer` hook | 技术可行 | 需确认入队是 PCM 而非压缩包；实时线程处理需无锁、预分配；可能引入卡顿/爆音；需要真机验证 |
| `JFFilePlayer`/`DPSProcessBuffer` hook | 理论可行 | C++ 私有实现，符号偏移随版本变化；call convention/线程模型未知，风险最高 |

在当前阶段，dylib 内置的试听播放器可以完整调试 EQ/变调/混响/延迟/预设/淡入淡出；
把效果套到 jetAudio 的 JFFilePlayer/AudioQueue 输出需要单独做一轮真机验证，
不建议在未验证的情况下直接合入。
