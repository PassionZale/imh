# 技术调研：睡眠录音记录管理功能

> 调查日期：2026-12-22
> 调查范围：Flutter 录音/播放包选型、Android 夜间后台录音合规（Android 14/15 FGS）、iOS 最低要求、LLM 音频分析管线（OpenAI / Gemini / Claude 官方文档口径）、夜间录音的存储与成本量级、数据模型建议。
> 结论可信度标注：**已核实** = 直接核对了一手来源（pub.dev、GitHub 源码、developer.android.com、platform.openai.com、ai.google.dev、docs.claude.com）；⚠️ = 推测/二手来源/待验证。
> **适用前提（2026-12-22 确认）：目标平台为单一 Android 真机**，非商店分发场景，设备保活与权限授予由用户自行管理。据此：§4 iOS 一节不适用（存档保留）；§8 风险表多条已降级（见该表更新说明）。
> **功能定名（2026-12-24 定稿）：「睡眠录音」**。spec（见仓库 GitHub Issues）、代码、UI 文案统一使用该名称；本报告作为调研存档保留原始表述。

---

## TL;DR 推荐方案

1. **录音包用 `record`（llfbandit/record）**：活跃维护（7.2.0，2026-11-11 发版，仓库 5 天前还有提交），原生支持 `getAmplitude` / `onAmplitudeChanged` 振幅流（dBFS），AAC/WAV 可配码率采样率，输出到指定路径——打呼检测与落盘的全部关键能力都有。注意 **7.x 要求 Dart ≥3.12 / Flutter ≥3.44**，IMH 当前 `sdk: ^3.11.4` 需先 **pin `record 6.2.1`**（Min Dart 3.5）或升级 Flutter。
2. **后台录音复用 IMH 已有的 `flutter_foreground_task`**：record 官方明确「插件本身不做后台，推荐外挂 FGS 包」，官方推荐示例正是 `flutter_foreground_task` 的 `record_service`（manifest 里把 service 的 `foregroundServiceType` 改成 `microphone`）。IMH 现有 specialUse service 建议改为 `specialUse|microphone` 多 type 声明（官方支持 `|` 分隔），并新增 `FOREGROUND_SERVICE_MICROPHONE` 权限与 `RECORD_AUDIO` 运行时权限。
3. **整夜录音采用「连续录音 + 固定分段落盘」而非纯检测式**：呼吸暂停分析需要「呼噜声之间的静默间隙」这个信息，只保留响声 clip 会丢掉关键证据。推荐 AAC-LC 32 kbps / 16 kHz / 单声道，按 15~30 分钟分段（单段 3.4~6.8 MB，base64 后 4.5~9 MB），**一夜 8 小时约 115 MB**，成本与体积都可控。
4. **LLM 管线：走现有 OpenAI-compatible `chat/completions` 接口发 `input_audio`**。已核实 Gemini 官方 OpenAI 兼容层（`https://generativelanguage.googleapis.com/v1beta/openai/`）**支持 `input_audio`** 且 Gemini 官方文档明确「理解非语音声音（鸟鸣、警笛等）」；OpenAI 侧 Chat Completions `input_audio`（wav/mp3）仅音频模型支持（当前为 `gpt-audio` 系），Responses API 的音频理解（明确支持「speech, music, background sounds」）仅 `gpt-6.3-astra` 支持。**Claude 不支持音频输入**（官方兼容层文档：`input_audio` 直接 400）。功能必须做成可降级：端点/模型不支持时给出明确提示。
5. **播放用 `just_audio`**（本地文件播放一行代码，维护正常）；**数据模型按一夜一条 `sleep_record` + 每段一条 `snore_segment` 两张表**，与现有 `toMap`/`fromMap` + repository 模式一致。

---

## 0. 适用前提与其对方案的影响（2026-12-22 确认）

| 前提 | 对方案的影响 |
| --- | --- |
| 仅 Android | §4 iOS 整节不适用；无商店审核要求；`record`/`just_audio` 只需 Android 侧配置 |
| 非商店分发 | §8.8 隐私/审核风险消除（保留「本地存储 + 手动触发分析」设计即可）；无需政策页/用途文案审核顾虑 |
| 用户自行管理保活与权限 | §8.2「mic 型 FGS 必须前台启动」不再是障碍——睡觉时本就无法操作手机，**睡前手动点「开始」是唯一自然交互**（不做定时自动开始即可）；§8.3 权限时序坑大幅缓解（首次进入功能页即请求 `RECORD_AUDIO`，之后再启动 FGS） |
| 端点为用户自配 | **已确认（2026-12-22）：候选模型 DeepSeek `deepseek-flash` 不支持音频输入**（官方 chat/completions 文件输入仅 PDF/Office/图片；语音能力是独立 ASR/TTS 端点，见 §5.6），且 ASR 语音转写对非语音音频无意义。**「音频模型」独立配置项为必需**：OCR 沿用现有模型（deepseek-flash 支持图片输入），音频分析配 Gemini 兼容层（见 §5.1） |

**设备后台保活**：由用户在系统设置中自行完成（启动管理、电池优化白名单、多任务加锁等，属设备侧一次性操作，具体清单不保留在本公开文档中）。⚠️ 厂商 ROM 对后台的限制是真实世界最大变数，上线前需真机整夜验证一次。

---

## 1. 录音包选型

### 1.1 对比表（2026-12-22 核实）

| 维度 | `record` (llfbandit) | `flutter_sound` (canardoux/dooboolab) |
| --- | --- | --- |
| 最新版本 | **7.2.0**，2026-11-11 发版（[pub.dev API](https://pub.dev/api/packages/record)）✅已核实 | **9.30.0**，2025-11-27 发版，距今约 13 个月（[pub.dev API](https://pub.dev/api/packages/flutter_sound)）✅已核实 |
| 维护活跃度 | 仓库 [llfbandit/record](https://github.com/llfbandit/record)：12 open issues，最近 push 2026-12-17 ✅已核实（GitHub API） | 仓库 [canardoux/flutter_sound](https://github.com/canardoux/flutter_sound)：366 open issues，最近 push 2025-11-27 ✅已核实（GitHub API） |
| SDK 要求 | 7.x：Dart ^3.12 / Flutter ≥3.44；6.2.1：Min Dart 3.5（[versions 页](https://pub.dev/packages/record/versions)）✅已核实 | Dart ^3.7.2 / Flutter ≥3.3 ✅已核实 |
| pause/resume | 全平台支持 ✅已核实（[README 特性表](https://github.com/llfbandit/record/blob/main/record/README.md)） | 支持 ✅已核实（[pub.dev README](https://pub.dev/packages/flutter_sound)） |
| **振幅监测** | **`getAmplitude()` 返回当前平均/峰值 dBFS；`onAmplitudeChanged(interval)` 振幅流** ✅已核实（[AudioRecorder API 文档](https://pub.dev/documentation/record/latest/record/AudioRecorder-class.html)） | 有振幅回调：`onProgress` 流的 `RecordingDisposition`（含 maxAmplitude / dbPeak，需 `setSubscriptionDuration`）；官方文档站点部分页面已 404，API 细节为二手来源 ⚠️ |
| 输出到指定路径 | `start(config, path: '...m4a')` ✅已核实（README 用法示例） | `startRecorder(toFile: path)` ✅已核实 |
| codec/采样率/码率可配 | `RecordConfig(encoder, sampleRate, numChannels, bitRate)`；Android 支持 aacLc/opus/wav/flac/pcm16 等 ✅已核实（README 编码器表） | 支持，codec 枚举较全 ✅已核实（README） |
| 后台/FGS 支持 | **插件本身不做后台**，官方文档推荐外挂 `flutter_foreground_task`，并给出示例（[bg_recording.md](https://github.com/llfbandit/record/blob/main/doc/bg_recording.md)）✅已核实 | 文档声称支持后台（iOS UIBackgroundModes），Android 后台需自行处理 ⚠️（官方 guides 页 404，未核实） |
| license | MIT（pub.dev 页标注） | MPL-2.0（弱 copyleft：修改其源码需同样开源修改部分）✅已核实（pub.dev README） |

**推荐：`record`。** 理由：维护活跃度差距明显（366 vs 12 个 open issues；13 个月 vs 5 天前的提交）；振幅 API 官方一等公民（`onAmplitudeChanged`）；record 官方后台方案与 IMH 已引入的 `flutter_foreground_task` 完全对口；无 license 顾虑。

**版本注意（重要）**：IMH `pubspec.yaml` 声明 `environment.sdk: ^3.11.4`（已核实），`record 7.2.0` 要求 `sdk ^3.12.0, flutter >=3.44.0`（已核实）。两条路：
- 保守：`record: ^6.2.1`（Min Dart 3.5，2026-05 前后发版）；
- 或先升级 Flutter/Dart 再上 7.x。7.x 与 6.x 的 Dart API 基本一致（`AudioRecorder` + `RecordConfig`），差异以 changelog 为准 ⚠️。

### 1.2 record 的 Android 关键配置（官方原文）

- manifest 需自行添加：`<uses-permission android:name="android.permission.RECORD_AUDIO" />`（[record_android README](https://github.com/llfbandit/record/blob/main/record_android/README.md)）✅已核实
- `RecordConfig` 里可关 `autoGain` / `echoCancel` / `noiseSuppress`——**打呼场景建议全部关掉**：官方明确「Applying effects will lower the output volume」，降噪会把呼噜声压掉，直接影响 LLM 分析（[record_android README](https://github.com/llfbandit/record/blob/main/record_android/README.md)）✅已核实
- 息屏持续录音：插件不内置 FGS，靠外挂 mic 型 FGS（见 §3）。

---

## 2. 整夜录音策略与大小/成本账

### 2.1 文件大小账（一手参数为公开码率定义，计算为本人推导）

| 编码 | 每秒 | 每小时 | 整夜 8h |
| --- | --- | --- | --- |
| AAC-LC 128 kbps（立体声常见默认） | 16 KB | 57.6 MB | **≈ 461 MB** |
| AAC-LC 32 kbps，16 kHz 单声道（推荐） | 4 KB | 14.4 MB | **≈ 115 MB** |
| WAV 16 kHz 单声道 16-bit | 32 KB | 115.2 MB | **≈ 0.92 GB** |

（计算：bitrate/8 × 3600 × 8h；WAV = 16000 samples × 2 bytes。）

### 2.2 与 LLM 输入上限的对账

| 限制 | 来源 |
| --- | --- |
| Gemini inline base64：**单次请求总计 20 MB**（含 prompt 与所有文件）；>20 MB 走 Files API；单 prompt 音频上限 9.5 小时 | [ai.google.dev/gemini-api/docs/audio](https://ai.google.dev/gemini-api/docs/audio)「Notes on inline audio data」+「Max length」✅已核实 |
| OpenAI Responses 音频理解：单录音 ≤20 分钟；上传文件 ≤**100 MiB**、inline data URL ≤**50 MiB**（含 base64）；单请求全部录音解码后 ≤64 MiB | [platform.openai.com/docs/guides/audio-understanding](https://platform.openai.com/docs/guides/audio-understanding)「Formats and limits」✅已核实 |
| OpenAI Chat Completions `input_audio`：仅 wav / mp3（[API reference](https://developers.openai.com/api/reference/resources/chat/index.md)）；m4a 不在列 ⚠️（官方未公布 chat 侧单文件大小上限；25 MB 一说是 speech-to-text 上传限制，见 [speech-to-text 指南](https://platform.openai.com/docs/guides/speech-to-text)）✅已核实 |
| base64 膨胀：+33%（×4/3） | 常识/编码定义 |

整夜 8h 单文件（115 MB AAC32）**超过所有 inline 上限**，必须分段。

### 2.3 方案对比

| 方案 | 优点 | 缺点 | 体积/成本（一夜） |
| --- | --- | --- | --- |
| A. 连续录音 + 固定分段（如 15~30 min/段） | 保留静默间隙——呼吸暂停分析必需；实现简单（到时长即 stop/start 换文件）；回放完整 | 无实时事件标记；静音段也占空间 | 115 MB/夜；token 账见 §5.4 |
| B. 检测式分段（振幅阈值触发才落盘 clip） | 体积小（约 20~30 min 有效音频）、分析便宜 | **丢失呼噜间的静默时长**，无法分析「呼吸暂停间隙」；阈值误报/漏报；需振幅流实时消费 | ≈20~30 min 音频：AAC32 约 5~7 MB |
| C. 双层：连续 32 kbps AAC 落盘 + 振幅统计（dBFS 峰值/均值曲线）本地存 JSON | 兼顾 A 与 B：完整回放 + 本地事件标记可用于快速定位与分析提示词 | 实现量最大 | 115 MB/夜 + 每段一个统计 JSON |

**建议**：MVP 用 **方案 A**（`record` 连续录 + 定时分段 + `onAmplitudeChanged` 只做本地统计与进度条），LLM 分析按段送。方案 C 作为后续迭代（振幅统计喂给 prompt 可显著提高「夜间事件时间线」质量）。

**推荐录音参数**（record）：`RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 32000, sampleRate: 16000, numChannels: 1, autoGain: false, echoCancel: false, noiseSuppress: false)`，输出 `.m4a`。Gemini 支持的 mime 列表含 `audio/mp4`/`audio/m4a`（[audio 文档](https://ai.google.dev/gemini-api/docs/audio)），OpenAI Responses 支持 `.m4a`（`audio/mp4`）（[audio-understanding](https://platform.openai.com/docs/guides/audio-understanding)），两端都吃得下 ✅已核实。**注意 OpenAI Chat Completions `input_audio` 只吃 wav/mp3**——若用户端点走 chat 侧，需要 wav（16 kHz mono ≈ 32 KB/s，30 min 段约 57.6 MB，仍超 50 MiB inline 内；更印证分段时长要短或走 Responses/Gemini）✅已核实。

### 2.4 分段大小核账（AAC32 = 4 KB/s）

| 段长 | 原始 | base64 后 | Gemini 20 MB inline | OpenAI 50 MiB inline | OpenAI 20 min/录音 |
| --- | --- | --- | --- | --- | --- |
| 15 min | 3.6 MB | 4.8 MB | ✓ | ✓ | ✓ |
| 30 min | 7.2 MB | 9.6 MB | ✓ | ✓ | ✗（超 20 min） |
| 8h 单段 | 115 MB | 154 MB | ✗ | ✗ | ✗ |

**结论：15~20 分钟分段可同时满足 Gemini inline、OpenAI inline、OpenAI 单录音 20 分钟三重限制，无需 Files API。**

---

## 3. Android 夜间后台录音合规（以 developer.android.com 为准）

### 3.1 权限清单（新增）

| 权限/声明 | 类型 | 说明 |
| --- | --- | --- |
| `RECORD_AUDIO` | manifest + 运行时 | 危险权限，首次使用须前台弹窗申请（[FGS types 文档](https://developer.android.com/develop/background-work/services/fg-service-types)：microphone 类型的 Runtime prerequisites 就是「Request and be granted RECORD_AUDIO」）✅已核实 |
| `FOREGROUND_SERVICE_MICROPHONE` | manifest | Android 14+（API 34）起 FGS 必须声明 type 对应权限（[fg-service-types](https://developer.android.com/develop/background-work/services/fg-service-types)）✅已核实 |
| `FOREGROUND_SERVICE` / `FOREGROUND_SERVICE_SPECIAL_USE` | manifest | IMH 已有（AndroidManifest.xml 已核实） |
| `<service android:foregroundServiceType="specialUse|microphone">` | manifest | 官方支持单 service 多 type，用 `|` 分隔：「if your service uses the camera and microphone, declare it like this: `android:foregroundServiceType="camera|microphone"`」（[fgs/declare](https://developer.android.com/develop/background-work/services/fgs/declare)）✅已核实 |

### 3.2 while-in-use 限制（这是最容易踩的坑）

- **mic 型 FGS 必须在应用前台（可见 Activity）时启动**：「if your foreground service needs a while-in-use permission, you must call `Context.startForegroundService()` … while your app has a visible activity」；Android 14+ 从后台创建 mic 型 FGS 直接抛 `SecurityException`（[fgs/restrictions-bg-start](https://developer.android.com/develop/background-work/services/fgs/restrictions-bg-start)）✅已核实。
- **含义**：用户必须手动点「开始睡眠录音」（UI 在前台）→ 启动 FGS → 再锁屏。不能靠 AlarmManager 定时从后台拉起录音 ⚠️（豁免清单里定时起点不含 mic）。豁免路径中可用的是「The service starts by interacting with a notification」（通知按钮启动）（[restrictions-bg-start 豁免列表](https://developer.android.com/develop/background-work/services/fgs/restrictions-bg-start)）✅已核实。
- Android 11 起，FGS 要在息屏后继续拿麦克风，**必须**声明 `microphone` type（[Android 11 foreground services](https://developer.android.com/about/versions/11/privacy/foreground-services)：「如果您的应用以 Android 11 或更高版本为目标平台，且在前台服务中访问摄像头或麦克风，则必须添加前台服务类型 camera 和 microphone」）✅已核实。

### 3.3 Doze / 电池优化

- Doze 的官方限制是：suspend 网络访问、忽略 wake lock、推迟 `AlarmManager`/`JobScheduler` 等（[doze-standby](https://developer.android.com/training/monitoring-device-state/doze-standby)）✅已核实。**Doze 不杀正在运行的 FGS**，正在运行的录音（AudioRecord 由 audio HAL 驱动 CPU 唤醒）可以继续；Doze 主要影响的是夜间做网络上传（IMH 的「醒来后上传分析」放早上用户打开 App 时做即可规避）✅已核实（Doze 限制清单）+ ⚠️（录音不受影响的判断为业界通行做法，建议真机整夜验证）。
- 电池优化白名单：「The user turns off battery optimizations for your app」被官方列为后台启动 FGS 的豁免条件（[restrictions-bg-start](https://developer.android.com/develop/background-work/services/fgs/restrictions-bg-start)）✅已核实。国产 ROM（小米/华为等）激进杀后台是真实世界最大变数 ⚠️（无官方文档，参考 urbandroid 维护的 [dontkillmy-app](https://github.com/urbandroid-team/dontkillmy-app) 社区基准）。

### 3.4 与现有 specialUse FGS 共存

- **同一个 service 声明多 type（`specialUse|microphone`）即可**，不需要第二个 service（官方 `|` 语法见 §3.1）✅已核实。`flutter_foreground_task` 的官方录音示例正是把它的 `com.pravera.flutter_foreground_task.service.ForegroundService` 直接声明为 `foregroundServiceType="microphone"` 并加 `FOREGROUND_SERVICE_MICROPHONE` + `RECORD_AUDIO`（[示例 AndroidManifest.xml](https://github.com/Dev-hwang/flutter_foreground_task_example/blob/main/record_service/android/app/src/main/AndroidManifest.xml)）✅已核实。
- ⚠️ **待验证风险**：合并 type 后，启动「常驻通知」用途的 FGS 时，若 `flutter_foreground_task` 在 `startForeground()` 传入了全部 manifest type，而用户还没给过 `RECORD_AUDIO`，Android 14+ 可能抛 `SecurityException`（OS 会按 service type 检查运行时权限，见 [restrictions-bg-start](https://developer.android.com/develop/background-work/services/fgs/restrictions-bg-start)「the operating system checks when you create a foreground service to make sure your app has all the appropriate permissions for that service type」）。缓解：进入相关功能前先请求 mic 权限；或实测 `flutter_foreground_task 9.x` 的 `startForeground` 行为后决定是否需要两个独立 service。

---

## 4. iOS 侧（存档保留，**前提确认后不适用**）

> 2026-12-22 前提确认：仅 Android 自用，本节仅作存档，无需实施。

IMH 重心在 Android，iOS 仅列最低门槛（均来自 record 官方文档 + Apple 键名）：

| 要求 | 内容 | 来源 |
| --- | --- | --- |
| `NSMicrophoneUsageDescription` | Info.plist 必填文案，否则直接 crash | [record README（iOS 段）](https://github.com/llfbandit/record/blob/main/record/README.md)；键名为 Apple 标准键 [NSMicrophoneUsageDescription](https://developer.apple.com/documentation/bundleresources/information-property-list/nsmicrophoneusagedescription)（Apple 文档页为 JS 渲染，本会话未能抓取正文 ⚠️） |
| `UIBackgroundModes` = `audio` | 息屏持续录音必需；record 官方 bg 文档给出完整 plist 片段，并提示若用 `AudioInterruptionMode.pauseResume` 需加 `IosAudioCategoryOptions.mixWithOthers` | [bg_recording.md](https://github.com/llfbandit/record/blob/main/doc/bg_recording.md) ✅已核实 |
| AVAudioSession category | record 包内部配置；如需自定义用 `.playAndRecord` / `.measurement` 类别 ⚠️（record 默认行为未逐项核实） | 同上 |

iOS 当前 Info.plist 无任何权限声明（仓库现状已核实），第一步就是把上面两个键加进去。

---

## 5. LLM 音频分析管线（核心约束）

IMH 的 `LlmService` 是用户自配的 OpenAI-compatible `POST {baseUrl}/chat/completions`（`lib/services/llm_service.dart` 已核实），content parts 目前只发 `image_url`。音频要发的是另一种 content part，各端点支持度差异极大。

### 5.1 模型支持对照表（全部一手来源核实）

| 端点/模型 | 音频输入方式 | 非语音音频（呼噜声） | 限制 |
| --- | --- | --- | --- |
| **Gemini 原生 API**（`/v1beta/interactions`，例：`gemini-helium`） | Files API（URI）或 inline base64 | **官方明确：「Gemini understands non-speech sounds (birdsong, sirens, etc.)」** | inline 单请求 20 MB；单 prompt 最长 9.5h 音频；32 tokens/秒；重采样至 16 Kbps 单声道；支持 `audio/m4a`、`audio/mp4`、`audio/aac`、`audio/wav`、`audio/ogg`、`audio/flac` 等（[ai.google.dev/gemini-api/docs/audio](https://ai.google.dev/gemini-api/docs/audio)）✅已核实 |
| **Gemini OpenAI 兼容层**（`https://generativelanguage.googleapis.com/v1beta/openai/` + `/chat/completions`） | **官方支持 `input_audio`**：`{"type":"input_audio","input_audio":{"data":base64,"format":"wav"}}`，示例模型 `gemini-helium` | 同上（底层同一模型） | 兼容层文档有专门的「Audio understanding」小节给出完整 REST/SDK 示例（[ai.google.dev/gemini-api/docs/openai#audio-understanding](https://ai.google.dev/gemini-api/docs/openai)）✅已核实 |
| **OpenAI Chat Completions** | `input_audio` content part，`data` + `format`（**仅 `"wav"` 或 `"mp3"`**），需音频模型（当前为 `gpt-audio-1.5` / `gpt-audio` / `gpt-audio-mini`） | 官方 chat 侧无明确的非语音描述；能力按模型实测 ⚠️ | 无文本模型直接吃音频的官方说法；普通 `gpt-4o`/`gpt-4.1` 未列入音频模型（[audio-chat-completions](https://platform.openai.com/docs/guides/audio-chat-completions) + [API reference](https://developers.openai.com/api/reference/resources/chat/index.md)）✅已核实（格式与示例）；「gpt-4o 系是否保留音频输入」官方页面已不再列出，视为淘汰 ⚠️ |
| **OpenAI Responses API（音频理解）** | `input_audio`（file_id 或 `audio_url` data URL，支持 wav/mp3/m4a/webm/ogg/pcm） | **官方明确：「The model can analyze speech, music, and background sounds」**，官方示例就是「识别录音中 0:04 的门铃声」这类声音事件 | **仅 `gpt-6.3-astra` 支持**；单录音 ≤20 min；文件 ≤100 MiB / inline ≤50 MiB；每请求解码后音频 ≤64 MiB（[audio-understanding](https://platform.openai.com/docs/guides/audio-understanding)）✅已核实 |
| **Anthropic Claude** | **不支持**。官方 OpenAI 兼容层文档：「Audio and file inputs are not supported. A request that includes an `input_audio` or `file` content part returns a 400 error.」 | 不适用 | 意味着用户若把 baseUrl 配成 Claude 系兼容端点，音频请求必失败（[docs.claude.com/en/docs/api/openai-sdk](https://docs.claude.com/en/docs/api/openai-sdk)）✅已核实 |

> 关键结论：**「呼噜不是语音，ASR/Whisper 无意义」的担心可以放下**——Gemini 官方对非语音声音有明确能力声明，OpenAI 的音频理解也官方覆盖「background sounds」。但 **Claude 系端点完全不可用**，用户自配端点时必须做能力探测与降级。

### 5.2 对 IMH LlmService 的改动量

> 前提确认后：端点为用户自配。**确认实际使用的端点/模型后，以下按对应行实施即可，无需做通用兼容。**

- **Gemini（推荐首发目标）**：baseUrl 填 `https://generativelanguage.googleapis.com/v1beta/openai/`，model 填 `gemini-helium`（或其它 Gemini 模型），content part 换成 `input_audio`（wav 用 m4a 格式标记是否被兼容层接受需实测 ⚠️；稳妥可同时支持把段转 mp3/wav）。**零架构改动**，只是在现有 `messages[].content` 数组里加一种 part。
- **OpenAI**：chat 侧要求音频模型 + 只吃 wav/mp3；或走 Responses API（`/v1/responses`），但那是另一套请求结构，IMH 现有代码要新开一条分支。⚠️ 注意 IMH 现在请求里带的 `'thinking': {'type': 'disabled'}` 字段是 Claude 系习惯，发往 OpenAI/Gemini 前应移除。
- **降级策略**：发送前不知道端点吃不吃 `input_audio`。实现上：分析失败且错误为 400/422 时，把 `analysis_status` 置为 `unsupported` 并提示「当前模型不支持音频输入」，不要无限重试。

### 5.3 token 计费口径（官方数字）

- **Gemini**：**32 tokens/秒**（1 分钟 = 1,920 tokens）（[audio 文档 Technical details](https://ai.google.dev/gemini-api/docs/audio)）✅已核实。价格：`gemini-3.5-flash-lite` 输入 **$0.30/1M tokens（text/image/video/audio 同价）**；`gemini-3.6/3.8-flash` 输入 $0.75 起（text 档，audio 档以价格页为准）（[ai.google.dev/gemini-api/docs/pricing](https://ai.google.dev/gemini-api/docs/pricing)）✅已核实（Flash-Lite 同价行）+ ⚠️（各 Flash 音频档精确价以当页为准）。
- **OpenAI**：音频理解 **600 tokens/分钟上下文计、按 1,200 input tokens/分钟计费**（含 2× audio multiplier）；`gpt-6.3-astra` 音频输入 **$8.00/1M**（[audio-understanding](https://platform.openai.com/docs/guides/audio-understanding) + [pricing](https://platform.openai.com/docs/pricing)）✅已核实。Chat 侧 `gpt-audio-1.5` 音频输入 **$32/1M**、`gpt-audio-mini` **$10/1M**（[pricing](https://platform.openai.com/docs/pricing)）✅已核实。

### 5.4 每夜成本量级（按 §2 推荐的连续分段方案推算）

假设一夜 8 小时全量分析（方案 A，全部 32 个分段都送），Gemini 按 32 tok/s：

- 8h = 28,800 s × 32 = **921,600 audio tokens/夜** → `gemini-3.5-flash-lite`（$0.30/1M）≈ **$0.28/夜**；若用 $1/1M 档位则 ≈ $0.92/夜。
- OpenAI 音频理解口径：8h × 1,200 tok/min = 576,000 tokens × $8/1M ≈ **$4.6/夜**——全量送 OpenAI 不划算。
- 检测式/抽样方案（一夜送 20~30 分钟有效音频）：Gemini ≈ **$0.01~0.05/夜**；OpenAI ≈ **$0.24~0.36/夜**。

**结论**：连续分段方案在 Gemini flash 档上每夜成本为「几毛人民币」量级，可接受；OpenAI 侧只适合「挑代表性片段送」的模式。价格均为官方公开价，随官方调价浮动 ⚠️。

### 5.5 建议的 LLM prompt 结构（描述性，非医疗诊断）

每段（或抽样段）发送：`text` part（要求输出 JSON：`snore_intensity`（弱/中/强时间线）、`events`（起止秒、峰值描述）、`suspected_pauses`（呼噜后 ≥10 s 静默间隙的列表）、`background_noises`、`disclaimer`）+ `input_audio` part。明确在 prompt 里写「仅作描述性记录，不构成医疗诊断/睡眠呼吸暂停综合征的判断」，与产品定位一致。

### 5.6 DeepSeek `deepseek-flash` 专项核实（2026-12-22）

**结论：不能用于本功能的音频分析。** 两层堵死：

1. **chat/completions 不接受音频输入**（官方一手来源）：
   - 官方 Change Log（2026-11-13「full suite of application APIs」）：`deepseek-flash` 的对话内文件输入明确列的是 **PDF / Office / 图片**，不含音频；语音能力以**独立端点**提供（[updates](https://api-docs.deepseek.com/updates)）✅已核实
   - Chat Completions API reference 的 model 可选值仅 `deepseek-flash`、`deepseek-v4-pro`，参数表中无任何 audio/input_audio 相关 content part（[create-chat-completion](https://api-docs.deepseek.com/api/create-chat-completion)）✅已核实
   - 第三方对照表一致：V4.1 Flash 输入模态 = Text + Image，Audio = 不支持（[OpenRouter 对照页](https://openrouter.ai/compare/deepseek/deepseek-v4.1-flash-1017/qwen/qwen-audio-3.1-realtime-flash)、[ZenMux 对比](https://zenmux.ai/blog/deepseek-v41-flash-vs-gemini-38-flash-a-practical-routing-cost-comparison)）✅已核实（二手，与官方口径一致）
2. **独立 ASR 端点也救不了呼噜分析**（[语音识别指南](https://api-docs.deepseek.com/zh-cn/guides/asr)）✅已核实：
   - `POST /v1/tools/asr` 是**语音→文字转写**，呼噜是非语音，转写结果为空/无意义——呼噜分析的刚需信息（响度时间线、呼噜间隔静默）根本到不了模型
   - 限制：单文件 ≤120 秒 / ≤8 MiB / 16 位 PCM WAV 或 Ogg Opus / 不支持流式，整夜音频（8h）要先切 ~64 段再转写，即使转写成功也没有声学信息

**对 IMH 的落地含义**：
- 现有 OCR（加油小票）用 deepseek-flash 没问题——它支持图片输入 ✅已核实
- 音频分析必须独立配置音频模型：**推荐 Gemini OpenAI 兼容层**（§5.1 已核实支持 `input_audio` + 非语音声音理解）；国产备选可测 Qwen Audio 系（OpenRouter 有 `qwen-audio-3.1-realtime-flash`，输入含音频，$0.93/M audio tokens）⚠️ 对呼噜非语音的理解能力未核实，需实测
- **`thinking` 字段修正**：DeepSeek 官方 chat API 就定义了 `thinking: {type: enabled|disabled}` + `reasoning_effort`（[create-chat-completion](https://api-docs.deepseek.com/api/create-chat-completion)）✅已核实——IMH 现有请求体里的 `'thinking': {'type': 'disabled'}` 对 DeepSeek **合法保留**；仅发往 OpenAI/Gemini 时需移除（§5.2 原注意点维持，范围收窄）

### 5.7 国产厂商音频输入核实：MiniMax / Kimi / GLM（2026-12-22）

**结论：三家当前都不可用于「chat/completions 发音频」管线。** 连同 §5.6 的 DeepSeek，**国内四大主流厂商目前都没有音频输入的 chat API**：

| 厂商 | chat 吃音频？ | 音频能力实际是什么 | 来源 |
| --- | --- | --- | --- |
| **MiniMax** | ❌ | 官方模型矩阵：M4 / M4-Highspeed / M3.1-Flash / M3 输入模态均为**文本、图片、视频**，无 audio；「语音模型」栏目下全是 TTS（Speech-2.8-HD/Turbo，文字→语音），无音频理解/ASR 模型 | [模型对比](https://platform.minimaxi.com/docs/guides/text-models-matrix.md)、[模型概览](https://platform.minimaxi.com/document/Models) ✅已核实（官方） |
| **Kimi（Moonshot）** | ❌ | 官方旗舰 K3.1 Pro 口径为「native **visual** understanding」，文档无音频输入内容块；Moonshot 的音频模型是开源的 **Kimi-Audio**（7B，自托管，含声音事件分类能力），**不提供 API 托管** | [Kimi Quickstart](https://platform.kimi.ai/docs/guide/model-list) ✅已核实（官方）；[Kimi-Audio 开源仓库](https://github.com/MoonshotAI/Kimi-Audio) ⚠️自托管路线未验证 |
| **GLM（智谱）** | ❌ | 音频家族 = GLM-ASR-2512（**语音**转写，≤30s/≤25MB）、GLM-TTS / GLM-TTS-Clone（合成）、GLM-Realtime（实时音视频通话，WebSocket 协议）、GLM-4-Voice（开源自托管）。真实接入案例：第三方 App 向智谱 chat/completions 发 `input_audio` content part **直接 400** | [GLM-ASR-2512 官方文档](https://docs.z.ai/guides/audio/glm-asr-2512) ✅已核实；[BeeCount issue #624（2026-11）](https://github.com/TNT-Likely/BeeCount/issues/624) ✅已核实（真实 400 案例） |

**落地含义（更新 §5.2 选型）**：
- 音频原生模型的可选项实际只有两类：**Gemini 全系**（OpenAI 兼容层，§5.1 已核实）与 **Qwen Audio/Omni 系**（阿里，OpenRouter 列音频输入 $0.93/M audio tokens）⚠️后者对呼噜非语音理解未实测
- **Qwen 的 `input_audio` 已获官方一手确认**：阿里云百炼 OpenAI 兼容 chat/completions 文档明确列出 `type: input_audio`（输入音频时使用），适用 Qwen-Omni 系模型（[百炼 qwen-api-via-openai-chat-completions](https://docs.bailian.console.aliyun.com/zh/model-studio/qwen-api-via-openai-chat-completions.md)）✅已核实——国产路线推荐 **DashScope 兼容端点 + Qwen-Omni**
- 若只想用国内 API + DeepSeek key，现实做法是：录音/存储/回放/振幅统计全部本地做，LLM 分析这最后一步单独配 Gemini 或 Qwen-Omni
- Kimi-Audio 的「声音事件分类」能力与需求对口但需 GPU 自托管，手机 App 场景不适用，仅作技术存档

---

## 6. 建议数据模型（贴合现有 sqflite/repository 模式）

现有模式（已核实 `lib/database/models/car_fuel_record.dart`、`lib/repositories/car_fuel_record_repository.dart`）：模型字段 camelCase + 中文 doc 注释、`toMap()`/`fromMap()`、列名 snake_case、时间用毫秒时间戳、repository 持有全部 SQL。

```sql
-- 一夜一条（一次睡眠会话）
CREATE TABLE sleep_record (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  date TEXT NOT NULL,               -- 归属日期 YYYY-MM-DD（就寝日期，与 car_fuel_record.date 风格一致）
  started_at INTEGER NOT NULL,      -- 开始录音时间（毫秒时间戳）
  ended_at INTEGER,                 -- 结束时间
  duration_seconds INTEGER,         -- 总时长
  audio_dir TEXT NOT NULL,          -- 相对目录，如 snore/20261222_2310/
  segment_count INTEGER DEFAULT 0,
  total_size_bytes INTEGER DEFAULT 0,
  peak_amplitude_dbfs REAL,         -- 整夜峰值（onAmplitudeChanged 统计）
  avg_amplitude_dbfs REAL,          -- 整夜均值
  analysis_status TEXT DEFAULT 'pending',  -- pending/running/done/failed/unsupported
  analysis_result TEXT,             -- LLM 返回 JSON（整夜汇总）
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);

-- 每个音频分段一条（落盘与单段分析的基本单元）
CREATE TABLE snore_segment (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  sleep_record_id INTEGER NOT NULL,
  seq INTEGER NOT NULL,             -- 第几段（0 起）
  file_path TEXT NOT NULL,          -- 相对路径，如 snore/20261222_2310/seg_000.m4a
  file_size_bytes INTEGER,
  duration_seconds INTEGER,
  started_at INTEGER NOT NULL,
  peak_amplitude_dbfs REAL,
  avg_amplitude_dbfs REAL,
  analysis_status TEXT DEFAULT 'pending',
  analysis_result TEXT,             -- 单段 LLM JSON
  created_at INTEGER NOT NULL
);
```

- 对应 `lib/database/models/sleep_record.dart`、`snore_segment.dart` + `lib/repositories/sleep_record_repository.dart`，走 `DatabaseHelper` 迁移（bump `dbVersion` + onUpgrade 追加 CREATE TABLE，与现有 database_helper.dart 模式一致）。
- **文件位置**：`getApplicationDocumentsDirectory()/snore/<yyyyMMdd_HHmm>/seg_NNN.m4a`（`path_provider` 已在依赖中）。存相对路径，读文件时再拼接根目录，避免换机/迁移问题。
- **删除策略**：删除记录（会话或段）时先 `File.delete()` 再删行（同一 repository 方法内）；App 启动时做一次孤儿扫描（目录存在但无行引用 → 删目录）。
- **清理策略**：设置页提供「保留天数」（默认 30 天），后台/启动时按 `date < cutoff` 删会话 + 目录；可加总量上限（如 2 GB）按最旧淘汰。不进系统相册/媒体库，不申请存储权限。

---

## 7. 参考实现（可行性参考，不深挖）

- **Google AudioSet / YAMNet 类别表里确实有 "Snoring" 类**：`class 38, /m/01d3sd, Snoring`（[yamnet_class_map.csv](https://github.com/tensorflow/models/blob/master/research/audioset/yamnet/yamnet_class_map.csv)）✅已核实——说明「呼噜」是主流声音事件分类体系的一等公民，LLM/声音事件模型对它有概念。
- **Sleep as Android**：主 App **闭源**；Urbandroid 的 GitHub org 只开源了配件与文档（Garmin/Gear/Fitbit 插件、[dontkillmy-app](https://github.com/urbandroid-team)）✅已核实（org 仓库列表）。只能参考其交互（夜间前台服务 + 通知操作）。
- 开源打呼检测项目（阈值/带通启发式，可参考其判据）：[elgrande73/FOSS-snore-detector-android-app](https://github.com/elgrande73/FOSS-snore-detector-android-app)（RMS dB + ZCR + 100 Hz~1 kHz 频带能量，事件 ≥1 s 判定，WAV clip 落盘回放——与我们方案同构）；[britig/SnoreDetection](https://github.com/britig/SnoreDetection)（「周期性起伏噪声才判定为鼾声」的简单启发式）；[ntufar/DeltaSleep](https://github.com/ntufar/DeltaSleep)（无网络权限的睡眠相位 + 鼾声检测）；[GitHub topic: snore-detection](https://github.com/topics/snore-detection)（含 CNN/TFLite 模型方案）⚠️（均为社区项目，质量未逐一审计）。

---

## 8. 风险与待定问题

| # | 风险/问题 | 等级 | 说明与缓解 |
| --- | --- | --- | --- |
| 1 | **Dart/Flutter 版本约束**：`record 7.x` 与 `flutter_foreground_task 11.x` 都要求 Dart ^3.12 / Flutter ≥3.44，IMH 在 ^3.11.4 | 高（阻塞依赖解析，与自用前提无关） | 先 pin `record 6.2.1` + 继续 `flutter_foreground_task 9.2.2`；或整体升级 Flutter 后再上 7.x |
| 2 | ~~mic 型 FGS 必须前台启动~~ | **已消除**（前提确认） | 睡前手动点「开始」是唯一自然交互，不做定时自动开始即天然合规；通知栏快捷按钮仍在官方豁免清单内，可作后续增强 |
| 3 | **specialUse 与 microphone 合并 type 的 startForeground 权限检查** | 低（前提缓解，仍需实测） | 用户会授予 `RECORD_AUDIO`；实现上进入功能页即请求权限、授权后再启动 FGS，唯一残留场景是首次安装未授权时启动常驻通知 FGS——仍建议实测 `flutter_foreground_task 9.2.2` 的行为，不行就拆两个 service |
| 4 | **端点不支持 `input_audio`** | **已核实：候选模型 deepseek-flash 不支持音频输入（§5.6）** | 方案定型：OCR 沿用现有模型，音频分析用独立「音频模型」配置项（推荐 Gemini 兼容层）；保留 `analysis_status=unsupported` 降级即可 |
| 5 | **OpenAI Chat Completions `input_audio` 只吃 wav/mp3**，与 m4a 分段不匹配 | 视端点而定 | 若实际走 Gemini 兼容层则无影响；若走 OpenAI chat 侧需 wav 转换路径（§5.2） |
| 6 | ~~厂商 ROM 杀后台~~ | 低（前提缓解，单机型） | 单一 Android 真机：保活由用户自行设置；上线前做一次真机整夜验证即可 |
| 7 | **降噪/增益把呼噜声压掉**：record 官方明确 effects 会降低输出音量 | 低（参数层面可解） | `RecordConfig` 里关闭 autoGain/echoCancel/noiseSuppress（已核实为可选项） |
| 8 | ~~隐私与合规~~ | 低（前提消除大部分） | 非商店分发场景、无审核；保留「本地存储、点「分析」才发送、一键删除」设计即可；iOS 审核项删除 |
| 9 | **成本上限**：连续每晚全量分析 | 低 | 默认只分析「最近一夜」或抽样段；每夜分析前显示预估 token/费用 |
| 10 | ⚠️ 待验证：`flutter_foreground_task 9.x` 后台回调里调用 `record.start` 的实际行为（Dev-hwang 示例用较新版 plugin）；record 6.x 与 7.x API 差异 | 低 | 直接照抄官方 `record_service` 示例结构，先在真机验证再并入 IMH |

---

## 主要来源清单

- record：[pub.dev/packages/record](https://pub.dev/packages/record) · [AudioRecorder API](https://pub.dev/documentation/record/latest/record/AudioRecorder-class.html) · [bg_recording.md](https://github.com/llfbandit/record/blob/main/doc/bg_recording.md) · [record_android README](https://github.com/llfbandit/record/blob/main/record_android/README.md) · [versions](https://pub.dev/packages/record/versions)
- flutter_sound：[pub.dev/packages/flutter_sound](https://pub.dev/packages/flutter_sound) · [canardoux/flutter_sound](https://github.com/canardoux/flutter_sound)
- flutter_foreground_task：[pub.dev/packages/flutter_foreground_task](https://pub.dev/packages/flutter_foreground_task) · [官方 record_service 示例](https://github.com/Dev-hwang/flutter_foreground_task_example/tree/main/record_service)（[AndroidManifest.xml](https://github.com/Dev-hwang/flutter_foreground_task_example/blob/main/record_service/android/app/src/main/AndroidManifest.xml)）
- Android：[FGS types](https://developer.android.com/develop/background-work/services/fg-service-types) · [FGS declare（多 type）](https://developer.android.com/develop/background-work/services/fgs/declare) · [FGS 后台启动/while-in-use 限制](https://developer.android.com/develop/background-work/services/fgs/restrictions-bg-start) · [Android 11 前台服务](https://developer.android.com/about/versions/11/privacy/foreground-services) · [Doze 与 App Standby](https://developer.android.com/training/monitoring-device-state/doze-standby)
- OpenAI：[Audio understanding（Responses）](https://platform.openai.com/docs/guides/audio-understanding) · [Audio in Chat Completions](https://platform.openai.com/docs/guides/audio-chat-completions) · [Chat API reference（input_audio 格式）](https://developers.openai.com/api/reference/resources/chat/index.md) · [Pricing](https://platform.openai.com/docs/pricing) · [Speech to text（25MB 上传限制出处）](https://platform.openai.com/docs/guides/speech-to-text)
- Gemini：[Audio understanding](https://ai.google.dev/gemini-api/docs/audio) · [OpenAI compatibility（含 Audio understanding 小节）](https://ai.google.dev/gemini-api/docs/openai) · [Pricing](https://ai.google.dev/gemini-api/docs/pricing)
- Claude：[OpenAI SDK compatibility（input_audio → 400）](https://docs.claude.com/en/docs/api/openai-sdk)
- 其他：[YAMNet class map（Snoring=/m/01d3sd）](https://github.com/tensorflow/models/blob/master/research/audioset/yamnet/yamnet_class_map.csv) · [audioplayers](https://pub.dev/api/packages/audioplayers)（6.8.1）· [just_audio](https://pub.dev/api/packages/just_audio)（0.10.6）· [urbandroid-team（Sleep as Android 附属开源）](https://github.com/urbandroid-team)
- 仓库内已核实文件：`pubspec.yaml`、`android/app/src/main/AndroidManifest.xml`、`lib/services/llm_service.dart`、`lib/database/models/car_fuel_record.dart`、`lib/repositories/car_fuel_record_repository.dart`、`lib/database/database_helper.dart`
