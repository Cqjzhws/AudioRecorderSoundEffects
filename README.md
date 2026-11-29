# AudioRecorder 音效移植（独立 App + 可注入 dylib）

把 **AudioRecorder 通话录音 6.0.3** 里的全部音频效果原样移植出来：

| 效果 | 原版 AudioUnit | 参数 |
| --- | --- | --- |
| 参数均衡器 | `aufx / nbeq`（AUNBandEQ，10 段） | 125、250、500、1K、2K、4K、8K、16K、32K、64K Hz，增益 -24…+24 dB，Q/带宽 2.0，9 个预设 |
| 变调 | `aufx / nutp`（NewTimePitch） | pitch -2400…+2400 音分，默认 1.00 |
| 混响 | `aufx / rvb2`（Reverb2） | Wet/Dry、Gain、MinDelay、MaxDelay、Decay0Hz、DecayNyq，使用系统 Factory Presets |
| 延迟 | `aufx / dely`（Delay） | Wet/Dry、Delay、Feedback、LowCut |

所有参数、范围、默认值、预设数值均来自对原版 arm64 二进制的逆向提取，**没有重新编写任何音效算法或参数**。提取过程与证据见 [docs/PORTING.md](docs/PORTING.md)。

## 工程结构

```
shared/     App 与 dylib 共用的效果引擎和面板 UI
app/        独立 App（Theos application）
  Resources/Sounds    原版 CAF 音效（AR_Beep / notif / warning）
  Resources/AUPresets 原版音色预设（Accordion / Piano / Trombone，随包保留，不参与效果链）
tweak/      可注入的 dylib（Theos tweak，依赖 CydiaSubstrate/ElleKit）
inject/     无 Substrate 依赖的可注入 dylib（运行时 swizzle，适合 TrollFools/ESign 等）
assets/ported/  从 .tipa 中直接复制出来的原始音效资源
docs/PORTING.md 逐项逆向结果
```

## 构建

需要 [Theos](https://theos.dev)（iOS SDK 建议 11.0 以上）。

```bash
# 独立 App
cd app
make package FINALPACKAGE=1

# 可注入 dylib（越狱 tweak，依赖 Substrate）
cd tweak
make package FINALPACKAGE=1

# 无 Substrate 依赖的 dylib（任意 dylib 注入工具）
cd inject
make
```

也可以直接在仓库根目录执行 `make package` 同时构建两个子工程。无根（rootless）设备可追加 `THEOS_PACKAGE_SCHEME=rootless`。

App 二进制会用 ldid 做 ad-hoc 签名；装到非越狱设备仍需 AltStore/Sideloadly 等重新签名。`tweak/` 的 dylib 需要 MobileSubstrate（或 ElleKit）；`inject/` 的 dylib 不依赖 Substrate。

- App 产物：`.theos/_/Applications/SoundEffects.app`，可自行压成 IPA。
- Tweak 产物：`.theos/_/Library/MobileSubstrate/DynamicLibraries/SoundEffects.dylib` 与 deb。
- Inject 产物：`inject/.theos/obj/debug/SoundEffectsInject.dylib`。
- 本仓库只包含源码与原始音效资源，不附带预编译二进制；需要在装有 Theos 的 macOS / Linux 环境自行构建。

## 使用

### 独立 App

1. 安装 `SoundEffects.app`。
2. 默认载入原版的 `AR_Beep.caf`，可点「选择音频」导入自己的音频。
3. 点「音效」→ 参数均衡器 / 变调 / 混响 / 延迟，调节方式与截图一致：
   - 均衡器：11 根竖向滑杆（增益 + 10 段频率），顶部「预设」下拉可选 Flat / Acoustic / Electronic / Latin / Piano / Pop / Rock / Bass / Treble，底部「取消 / 应用」。
   - 其余面板同样为「取消 / 应用」结构。
4. 「淡入 / 淡出 / 静音 / 插入静音」是原版 Effects 菜单里的离线操作，App 内直接作用于当前音频。

### 可注入 dylib

- `tweak/`：安装 deb 后重启（或 `killall -9 SpringBoard`），依赖 Substrate/ElleKit。
- `inject/`：把 `SoundEffectsInject.dylib` 注入目标 App 即可，不依赖 Substrate，注入工具需自行处理签名。
- 任意 App 内会出现可拖动的「音效」悬浮按钮，点开就是同一套面板。
- 对使用 `AVAudioEngine` 的 App，自动把输出链路改成：
  `原节点 -> EQ -> Pitch -> Reverb2 -> Delay -> mainMixerNode`。
- 对只使用 `AVAudioPlayer` / `AVPlayer` 的 App，系统没有可插入 AudioUnit 的公开接口，dylib 只能提供面板，无法改写其音频。这是 iOS 音频架构限制，不是移植缺失。

## 与原版的差异

- 原版编辑器每次应用一种效果后再把结果写回音频；本工程是实时预览，四种效果以串联链存在，未启用的效果置为中性（EQ 全 0、Pitch 0、Reverb/Delay Wet 0）。
- 面板外观按截图复刻（深色半透明面板、细灰轨道、圆形灰滑块、蓝色「应用」），像素级布局为重新实现。
- 原版 EQ 打开时滑杆总是从 0 开始（不读取当前 AU 状态），本工程保持同样行为；预设的全局增益补偿公式也保持原样。

## 许可

仅用于个人学习与原版功能迁移研究。原版音效资源版权归原作者所有。
