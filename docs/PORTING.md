# AudioRecorder 6.0.3 音效移植报告

本文记录从 `AudioRecorder通话录音_6.0.3_.tipa` 中提取的全部音效数据，以及本工程如何一一对应实现。

## 样本与分析方法

- 目标：`Payload/AudioRecorder.app/AudioRecorder`（FAT，含 arm64 slice，base `0x100000000`）。
- 使用 Python + capstone 解析 Mach-O、`__objc_classlist`、方法列表、`__objc_stubs` / `__stubs`，并反汇编相关方法。
- 关键类：`EQView`、`FreqSlider`、`ARPitchView`、`ARReverbView`、`ReverbSlider`、`ARDelayView`、`DelaySlider`、`AudioRecorderEditorViewController`。
- 关键方法：
  - `-[EQView initWithController:]` `0x10008a924`
  - `-[FreqSlider initWithBand:audioUnit:]` `0x10008a4d4`
  - `-[FreqSlider valueChanged]` `0x10008a88c`
  - 预设方法 `flat/acoustic/electronic/latin/piano/pop/rock/bass/treble` `0x10008c60c / 0x10008b524 / …`
  - `-[AudioRecorderEditorViewController setupUnitWithType:subtype:]` `0x100099b60`
  - `-[AudioRecorderEditorViewController applyCurrentEffect]` `0x10009a0f0`
  - `-[AudioRecorderEditorViewController addEQ/addPitch/addReverb/addDelay]`
  - `-[ARReverbView initWithController:]` `0x10008e8bc`
  - `-[ARDelayView initWithController:]` `0x10008f904`
  - `-[ARPitchView initWithFrame:controller:]` `0x10008db04`

## 1. 参数均衡器（EQ）

### 1.1 AudioUnit

`addEQ` 传给 `setupEffectUnit:` 的 subtype 为 `0x6e626571` = `'nbeq'`，即 AUNBandEQ。`setupUnitWithType:subtype:` 中：

- `kAUNBandEQProperty_NumberOfBands`（2200）= **10**
- `GlobalGain`（param 0）= **0**
- 每个 band 依次设置：
  - `BypassBand`（1000 + i）= 0
  - `FilterType`（2000 + i）= 0（Parametric）
  - `Frequency`（3000 + i）= 频率表
  - `Gain`（4000 + i）= 0
  - `Bandwidth`（5000 + i）= **2.0**（单位：octave）

频率表（立即数按 IEEE-754 读取）：

```
125, 250, 500, 1000, 2000, 4000, 8000, 16000, 32000, 64000 Hz
```

面板上依次显示：`Gain, 125, 250, 500, 1K, 2K, 4K, 8K, 16K, 32K, 64K`。

### 1.2 滑杆（FreqSlider）

- 范围：**-24 … +24 dB**
- 默认：0
- 竖向 UISlider，旋转 `3π/2`
- 拖动时：`AudioUnitSetParameter(unit, band + 4000, 0, 0, value, 0)`
  - 普通 band 为 `kAUNBandEQParam_Gain`
  - 全局增益滑杆的 band = **-4000**，因此 param = 0

### 1.3 预设（逐值提取）

下标顺序与原版 picker 一致：`flat, acoustic, electronic, latin, piano, pop, rock, bass, treble`。

| 预设 | 125 | 250 | 500 | 1K | 2K | 4K | 8K | 16K | 32K | 64K |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| flat | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| acoustic | 9.6 | 8.4 | 7.2 | 0 | 3.6 | 2.4 | 6.0 | 7.2 | 4.8 | 2.4 |
| electronic | 9.6 | 8.4 | 1.2 | 0 | -2.4 | 3.6 | 1.2 | 2.4 | 8.4 | 9.6 |
| latin | 9.6 | 7.2 | 0 | 0 | -2.4 | -2.4 | -2.4 | 0 | 7.2 | 9.6 |
| piano | 7.2 | 6.0 | 0 | 7.2 | 8.4 | 3.6 | 8.4 | 9.6 | 6.0 | 7.2 |
| pop | -3.6 | -2.4 | 0 | 3.6 | -7.2 | -7.2 | -2.4 | 0 | -2.4 | -3.6 |
| rock | 7.2 | 4.8 | 3.6 | 2.4 | -1.2 | -1.2 | 2.4 | 3.6 | 4.8 | 7.2 |
| bass | 14.4 | 9.6 | 7.2 | 4.8 | 2.4 | 0 | 0 | 0 | 0 | 0 |
| treble | 0 | 0 | 0 | 0 | 0 | 2.4 | 4.8 | 7.2 | 9.6 | 14.4 |

### 1.4 预设后的全局增益

预设方法在设置完 10 根滑杆后，遍历 EQView 的所有 `FreqSlider` 子视图（含全局增益滑杆），求和后：

```
globalGain = sum / -10.0 * 2.0
```

本工程 `+[SFEffectPresets globalGainAfterPresetWithBandGains:currentGlobalGain:]` 按同一公式实现。

### 1.5 面板外观

`EQView` 常量：

- 面板背景：RGB 0.25 / alpha 0.4
- 标题/取消：gray
- 应用按钮：RGB(0.388, 0.667, 0.918)
- 滑块：darkGray track + 16×16 灰色圆形 thumb
- 文本：Parametric Equalizer / Preset: / Gain / Cancel / Apply（中文界面按截图显示为「参数均衡器 / 预设 / 增益 / 取消 / 应用」）

## 2. 变调（Pitch）

- 单位：`aufx / nutp`（NewTimePitch）
- 单根横向滑杆：
  - min = `-2400.0`
  - max = `+2400.0`
  - 默认 = `1.0`
- 拖动时：`AudioUnitSetParameter(unit, 1, 0, 0, value, 0)`（NewTimePitch 的 pitch 参数，单位音分）
- 标签格式 `%.2f`，Reset 按钮重置为 `1.0`
- `addPitch` 使用 `type='aufx'`, `subtype='nutp'`

## 3. 混响（Reverb）

- 单位：`aufx / rvb2`（Reverb2）
- 初始化：`Wet/Dry`（param 0）= **70**
- `ARReverbView` 创建 6 根滑杆，valueID 即 AudioUnit 参数 ID：

| valueID | 参数 | 标签 | min | max | 默认 |
| --- | --- | --- | --- | --- | --- |
| 0 | DryWetMix | Wet/Dry | 0 | 100 | 70 |
| 1 | Gain | Gain | -20 | 20 | 0 |
| 2 | MinDelayTime | MinDelay | 0.0001 | 1.0 | 0.008 |
| 3 | MaxDelayTime | MaxDelay | 0.0001 | 1.0 | 0.05 |
| 4 | DecayTimeAt0Hz | Decay0Hz | 0.001 | 20 | 1.0 |
| 5 | DecayTimeAtNyquist | DecayNyq | 0.001 | 20 | 0.5 |

- 预设列表来自 AudioUnit 的 Factory Presets：
  - 读取 `kAudioUnitProperty_FactoryPresets`（原版数值 0x18）
  - picker 显示 `AUPreset.presetName`
  - 选中后 `kAudioUnitProperty_PresentPreset`（0x24）应用，再用 `AudioUnitGetParameter(0…5)` 回填滑杆
- `valueID > 15` 时的兜底滑杆为 -18…18 / 默认 0（原始数组共 16 项，本工程只使用 0…5）

## 4. 延迟（Delay）

- 单位：`aufx / dely`（Delay）
- 初始化：`Wet/Dry` = **50**，`DelayTime` = **0.15 s**
- 4 根滑杆：

| valueID | 参数 | 标签 | min | max | 默认 |
| --- | --- | --- | --- | --- | --- |
| 0 | WetDryMix | Wet/Dry | 0 | 100 | 50 |
| 1 | DelayTime | Delay | 0 | 2.0 | 0.15 |
| 2 | Feedback | Feedback | -100 | 100 | 50 |
| 3 | LopassCutoff | LowCut | 10 | sampleRate/2 | 15000 |

## 5. 原版 Effects 菜单

`showEffectsMenu` 中依次为：

- Fade In（淡入）
- Fade Out（淡出）
- Parametric EQ（参数均衡器）
- Mute（静音）
- Reverb（混响）
- Delay（延迟）
- Pitch（变调）
- Insert Silence（插入静音）

本工程 App 端保留全部条目；dylib 端实时链只提供四个可调效果，离线条目在宿主 App 中没有安全的接入点，因此不显示。

## 6. 音效资源

从 App bundle 原样复制，未做任何转码：

- `AR_Beep.caf`、`notif.caf`、`warning.caf`（en.lproj）
- `Accordion.aupreset`、`Piano.aupreset`、`Trombone.aupreset`

位于 `app/Resources/` 与 `assets/ported/`。

## 7. 代码映射

| 原版 | 本工程 |
| --- | --- |
| `setupUnitWithType:subtype:` | `SFEffectChain -buildUnits` / `-applySettings` |
| `FreqSlider` | `SFVerticalSlider` + `SFEQPanel` |
| `EQView` 预设方法 | `SFEffectPresets` + `SFEQPanel -selectPresetAtIndex:` |
| `ARPitchView` | `SFPitchPanel` |
| `ARReverbView` / `ReverbSlider` | `SFReverbPanel` / `SFEffectChain` reverb preset API |
| `ARDelayView` / `DelaySlider` | `SFDelayPanel` |
| Effects 菜单 | `SFEffectsMenu` |
| 编辑器面板 | `SFEffectPresenter` |

## 8. 已知行为差异

1. 原版一次只把一个效果应用到音频并烘焙；本工程为实时串联链，未启用的效果自动置为中性。
2. 原版 EQ 面板每次打开都从 0 开始，本工程保持该行为。
3. 原版离线淡入/淡出/静音/插入静音直接修改音频数据；本工程 App 内对内存 PCM buffer 执行相同操作，dylib 不提供。
4. UI 为按截图复刻的实现，不保证逐像素一致。
