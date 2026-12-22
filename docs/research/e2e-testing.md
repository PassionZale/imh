# 技术调研：Agent 可驱动的 Flutter e2e / integration 测试方案

> 调查日期：2026-12-22
> 调查范围：Flutter e2e（integration）测试方案全景——官方 `integration_test`、Patrol（Leancode）、Maestro、Appium、`flutter_driver` 淘汰状态；重点评估「AI agent（Claude Code 等纯 CLI 环境）驱动」适配度：能否纯命令行启动、结构化结果（exit code / JUnit XML / JSON）、GitHub Actions CI 可行性、失败诊断产物（截图 / 日志）；以及 IMH 的落地清单。
> 结论可信度标注：**已核实** = 直接核对一手来源（docs.flutter.dev、patrol.leancode.co、maestro.mobile.dev、GitHub 官方仓库 README、pub.dev API、GitHub API、本机 `flutter test --help` 实测）；⚠️ = 推测 / 二手来源 / 待验证。
> 版本时效：所有版本号于 2026-12-22 经 pub.dev API / GitHub API 查证。IMH 当前：`sdk: ^3.11.4`，本机 Flutter 3.44 stable（`flutter --version` 实测），Android package `com.passionzale.imh`。

---

## TL;DR 推荐方案

1. **主力：Patrol（Dart 侧 integration test）**，`patrol 4.12.0` + `patrol_cli 4.10.0`（2026-12-22 查证，IMH 的 Dart `^3.11.4` 满足 patrol 要求的 `sdk >=3.8.0 / flutter >=3.32.0` ✅已核实）。理由：a) `patrol test` 纯 CLI 可跑真机/模拟器，底层是标准 Android instrumentation / iOS XCTest，agent 可以直接读 exit code + 原生测试报告；b) **能操作原生 UI（权限弹窗、通知）**——这是官方 `integration_test` 明确做不到的，而 IMH 有 `image_picker`（相机/相册权限弹窗）和本地通知，e2e 必然撞上；c) 官方 Flutter 文档点名推荐 patrol 处理原生交互 ✅已核实。
2. **退一档起步替代：官方 `integration_test`**——零 Android/iOS 原生配置，`flutter test integration_test/` 即跑，`--reporter json` / `--file-reporter json:path` / `--github` reporter（GitHub Actions 上默认启用）/ `--ignore-timeouts` 全部机器友好 ✅已核实（本机 `flutter test --help` 实测）。代价是碰原生弹窗就卡。
3. **黑盒冒烟层（可选，第二阶段）：Maestro CLI**，`cli-2.14.0`（2026-12-14 发布 ✅已核实）。零 pubspec 集成、YAML Flow、`--format junit` / `html-detailed`（含失败截图）/ 自动收集 logcat 与 crash 报告 ✅已核实；**官方自带 MCP server（`maestro mcp`），文档点名支持 Claude Code** ✅已核实，agent 适配度全表最高。
4. **CI 现实约束**：GitHub Actions ubuntu runner + `ReactiveCircus/android-emulator-runner` 跑 Android 可行，但 Patrol 官方实测结论是「默认 runner 跑 Android 模拟器慢且不稳定」✅已核实——suite 保持 smoke 量级；iOS 模拟器必须 macOS runner（计费 10 倍/分钟）✅已核实，建议 e2e 先本地跑 iOS、CI 只做 Android；规模化再上 Firebase Test Lab / emulator.wtf（Patrol 官方推荐路径）。
5. **淘汰项**：`flutter_driver` 已被官方弃用（breaking-changes 迁移指南 + deprecation policy tracking issue flutter/flutter#139249）✅已核实；Appium（两个 Flutter 驱动分别基于已弃用的 flutter_driver、pre-1.0 的 integration_test 封装）对单人 Flutter 项目过重，不建议 ⚠️（判断）。

---

## 1. 方案全景对比

### 1.1 总览表（版本 2026-12-22 查证）

| 方案 | 定位 | 最新版本 | 维护活跃度 | Android | iOS | 备注 |
| --- | --- | --- | --- | --- | --- | --- |
| `integration_test`（官方） | Flutter SDK 内置 integration test 包，widget-test 风格写全 app 测试，跑在真机/模拟器 | 随 SDK 分发（pub.dev 上的旧独立包 `1.0.2+3` 已标 `isDiscontinued`，并入 SDK）✅已核实（[pub.dev API](https://pub.dev/api/packages/integration_test)） | Flutter 官方维护 | ✅ | ✅（模拟器/真机） | 官方文档：「可以跑在目标设备上、用 `flutter test integration_test` 从宿主机跑、用 `flutter_test` API 写」；**不能与原生平台 UI（权限弹窗、通知、platform view）交互**（[Integration testing concepts](https://docs.flutter.dev/cookbook/testing/integration/introduction)）✅已核实 |
| Patrol（Leancode） | 「Flutter-first」E2E UI 测试框架，构建在 `flutter_test` + `integration_test` 之上，增加**原生自动化**（权限弹窗、通知、WebView） | `patrol 4.12.0`（要求 `sdk >=3.8.0 <4.0.0, flutter >=3.32.0`）/ `patrol_cli 4.10.0` ✅已核实（[pub.dev API](https://pub.dev/api/packages/patrol)） | 仓库 [leancodepl/patrol](https://github.com/leancodepl/patrol)：1468 stars，最近 push 2026-12-21，265 open issues ✅已核实（GitHub API） | ✅ | ✅（另有 Web 支持、macOS alpha 无原生自动化） | 官方 Flutter 文档背书：「对需要原生交互的 app，可以用 patrol 包」（[Testing overview](https://docs.flutter.dev/testing/overview)）✅已核实 |
| Maestro | 黑盒 UI 测试框架：YAML Flow + 单二进制 CLI，通过 OS 层（Android accessibility / iOS XCUITest）驱动，与框架无关 | `cli-2.14.0`，2026-12-14 发布 ✅已核实（[GitHub releases](https://github.com/mobile-dev-inc/Maestro/releases)） | 仓库 [mobile-dev-inc/Maestro](https://github.com/mobile-dev-inc/Maestro)：16806 stars，最近 push 2026-12-21 ✅已核实（GitHub API） | ✅ | ✅ | Flutter 一等公民：走 Semantics Tree，零 pubspec 集成；Flutter Web 支持（需显式开 a11y overlay）、**Flutter Desktop 不支持**（[Flutter 平台页](https://maestro.mobile.dev/platform-support/flutter)）✅已核实 |
| Appium | 跨语言（JS/Python/Java）移动自动化生态；Flutter 需要专门 driver | `appium-flutter-driver`（npm `6.1.7`，2026-12-20 更新，未标弃用）/ `appium-flutter-integration-driver` + `appium_flutter_server 0.0.33`（pre-1.0）✅已核实（npm API、pub.dev API） | 官方 flutter-driver 社区维护；integration-driver 仓库 56 stars、最后 push 2025-10-17 ✅已核实（GitHub API） | ✅ | ✅ | 两个 Flutter driver：官方 flutter-driver 基于 `flutter_driver` Dart VM extension（受其弃用影响）；integration-driver 基于 `integration_test`（需 app 内嵌 `appium_flutter_server`）（[appium-flutter-driver README](https://github.com/appium/appium-flutter-driver)、[appium-flutter-integration-driver README](https://github.com/AppiumTestDistribution/appium-flutter-integration-driver)）✅已核实 |
| `flutter_driver` | **已淘汰**。旧一代 integration test driver，经 Dart VM Service 与 app 通信 | — | Flutter 官方已将其纳入 deprecation policy | — | — | 见 §1.3 |

### 1.2 官方文档的推荐口径

- Flutter 官方 cookbook 明确列出「常用的两个包」：`integration_test`（官方）与 `patrol`（第三方，可额外操作原生 UI），并分别给出 setup 指引（[Integration testing concepts](https://docs.flutter.dev/cookbook/testing/integration/introduction)）✅已核实。
- `integration_test` 的运行方式（[Check app functionality with an integration test](https://docs.flutter.dev/testing/integration-tests)）✅已核实：
  - 真机/模拟器：`flutter test integration_test/app_test.dart`（连接设备后直接跑）；
  - 或 `flutter drive --driver=test_driver/integration_test.dart --target=integration_test/app_test.dart`（web 用 `-d web-server` 可 headless）；
  - Android 可上 Firebase Test Lab；桌面 Linux CI 需先起 X server（`xvfb-run`）。**官方文档没有给移动端 GitHub Actions 的官方示例**，Android emulator 需要自行用社区 action（见 §2）。

### 1.3 `flutter_driver` 淘汰状态说明

- 官方 breaking changes 迁移指南：「将现有 `flutter_driver` 项目迁移到 `integration_test` 包」，`enableFlutterDriverExtension()` 不再需要（[Migrating from flutter_driver](https://docs.flutter.dev/release/breaking-changes/flutter-driver-migration)）✅已核实。
- Flutter 团队把 deprecation policy 扩展到 `package:flutter_driver` 的官方 tracking issue（含 dart fix 支持 PR flutter/flutter#141300，已关闭完成）（[flutter/flutter#139249](https://github.com/flutter/flutter/issues/139249)）✅已核实。
- 生态连带影响：Appium 官方 flutter-driver「构建在已弃用的 flutter_driver 之上，未来 Flutter 更新可能不兼容」（[appium-flutter-integration-driver README](https://github.com/AppiumTestDistribution/appium-flutter-integration-driver) 原文陈述）✅已核实。
- 结论：新项目不应引入 `flutter_driver`；官方文档的 integration test 章节已完全不再列它为推荐框架 ✅已核实。

---

## 2. Agent 适配度对比（重点）

评估维度：① 能否纯命令行启动（无 IDE / 无人工交互）；② 结构化结果（exit code / JUnit XML / JSON）；③ GitHub Actions CI（macOS/Linux runner + Android emulator）；④ 失败诊断产物质量（截图 / 日志 / crash 报告）。

### 2.1 对比表

| 维度 | `integration_test` | Patrol | Maestro | Appium |
| --- | --- | --- | --- | --- |
| 纯 CLI 启动 | ✅ `flutter test integration_test/ -d <device>`（设备可用 `flutter emulators` / `avdmanager` + `emulator` CLI 起） | ✅ `patrol test`（底层调 Gradle / `xcodebuild`，全是 CLI 工具链）；`patrol doctor` 自检环境（[cli-commands/test](https://patrol.leancode.co/cli-commands/test)、[getting-started](https://patrol.leancode.co/getting-started)）✅已核实 | ✅ 单二进制；`maestro start-device` 可直接从 CLI 创建并启动模拟器/模拟器，`maestro test <flow>` 执行（[CLI commands](https://maestro.mobile.dev/maestro-cli/maestro-cli-commands-and-options)、[start-device](https://maestro.mobile.dev/cli/start-device)）✅已核实 | ✅ 理论可行，但需要自建 Appium server + driver 依赖栈，脚本面大 ⚠️ |
| 结构化结果 | ✅ `flutter test --reporter json`（机器可读 JSON 流，协议见 [package:test JSON reporter](https://dart.dev/go/test-docs/json_reporter.md)）、`--file-reporter json:reports/tests.json`、`--github` reporter（GitHub Actions 上默认启用）、失败非 0 exit code ✅已核实（本机 Flutter 3.44 `flutter test --help` 实测） | ⚠️ 无官方 JUnit XML 一等输出；结果来自原生测试体系：Android = Gradle connected tests HTML 报告（JUnit XML 可从 Gradle 侧取）、iOS = `.xcresult`（[Logs and test results](https://patrol.leancode.co/documentation/logs)）✅已核实；console 有 `TEST PASSED` 摘要 | ✅ 一等公民：`maestro test --format junit --output build/report.xml`（文档原话「JUnit is the standard for CI/CD integration」）、`--format html-detailed`（含失败步骤截图）（[Test reports and artifacts](https://maestro.mobile.dev/cli/test-suites-and-reports)）✅已核实；Maestro Cloud 明确 exit code `0` 成功 / `1` 失败 ✅已核实（[Bitbucket 集成页](https://maestro.mobile.dev/cloud/ci-integration/bitbucket-pipelines)）；本地 `maestro test` 的非 0 exit code 属常规 CLI 行为，官方文档未逐字写明 ⚠️ | ✅ 标准测试框架输出体系 |
| GitHub Actions | ⚠️ 官方只给了桌面 `xvfb-run` 与 Firebase Test Lab 路径；移动端需社区方案：ubuntu runner + [android-emulator-runner](https://github.com/ReactiveCircus/android-emulator-runner)（1325 stars，活跃）✅已核实；**Patrol 官方实测警告：默认 GHA runner 跑 Android 模拟器「慢且不稳定，app 随机崩溃」，推荐设备农场**（[Patrol CI platforms](https://patrol.leancode.co/documentation/ci/platforms)）✅已核实 | 同左（Patrol 官方对 GHA 的评价即出自其 CI 文档）；iOS 模拟器须 macOS runner（1 分钟 macOS = 10 分钟 ubuntu 计费），Patrol 用 `futureware-tech/simulator-action`，称其「稳定」，并推荐 Firebase Test Lab / emulator.wtf 做规模跑（[Patrol CI platforms](https://patrol.leancode.co/documentation/ci/platforms)、[Firebase Test Lab 集成](https://patrol.leancode.co/documentation/integrations/firebase-test-lab)）✅已核实 | ✅ 最顺：官方「Running Flows on CI」——云跑最简单，自托管则「任何支持 ADB 的 Android 模拟器、任何支持 IDB 的 iOS 模拟器」均可（[running-flows-on-ci.md](https://github.com/mobile-dev-inc/maestro-docs/blob/main/getting-started/running-flows-on-ci.md)）✅已核实；官方还有 GitHub Actions pages（Maestro GitHub Action for Android/iOS/Flutter，云方案）；「CLI is the primary tool for automated execution in CI systems」（[How Maestro works](https://maestro.mobile.dev/get-started/how-maestro-works)）✅已核实 | ✅ Appium 生态有成熟 device farm 接入，但重量级 |
| 失败诊断产物 | ⚠️ 弱：JSON/console 输出 + 失败栈；无内置截图（需要自己在 Dart 侧写） | ✅/⚠️ Android：原生 Gradle HTML 报告 + 失败原生截图（`screenshot_on_failure: true`，patrol_cli ≥4.8 / patrol ≥4.10 已支持）；iOS：`.xcresult`（Xcode 打开含日志/视频）；**iOS 原生截图在兼容表中标注 Unreleased** ⚠️（[compatibility table](https://patrol.leancode.co/documentation/compatibility-table)）✅已核实 | ✅ 最全：`--test-output-dir` 收集 screenshots/、logs/（`maestro.log` + `device-logcat.txt` / `device-simulator.log` / `device-xctest.log`）、crash 时 `crash-report.txt`（Android logcat 栈 / iOS `.ips`）、Android ANR `anr-report.txt`（[Test reports and artifacts](https://maestro.mobile.dev/cli/test-suites-and-reports)）✅已核实 | ✅ Appium 有成熟的 session 截图/日志体系 |
| Agent 生态集成 | 无专门集成（但 Dart 测试即代码，agent 写起来与现有 widget test 同构） | VS Code 扩展（人用）；无 MCP | **官方 Maestro MCP：`maestro mcp` 内置于 CLI，文档点名支持 Claude Code / Cursor / Codex 等，附 Maestro Viewer 把模拟器画面嵌进 agent 会话**（[Maestro MCP](https://maestro.mobile.dev/get-started/maestro-mcp)）✅已核实 | 无 |
| 对 agent 的摩擦点 | 碰原生权限弹窗会卡死（`integration_test` 官方明说无法操作原生 UI）——IMH 的 image_picker/通知必触发 ⚠️（基于官方限制的事实推断）；可用 adb 预授权绕过 ⚠️ | ① iOS 首次配置需 Xcode GUI 建 `RunnerUITests` target（一次性人工步骤，agent 无法纯 CLI 完成）✅已核实（[getting-started](https://patrol.leancode.co/getting-started)）；② pubspec 固定 patrol_cli 版本是官方 CI 建议 | 黑盒：不能直接 seed Dart 侧数据（sqflite 状态只能靠 flow 内操作或 adb 注入）⚠️；Maestro `--analyze`（AI 报告）为 Beta ⚠️ | 依赖栈 + 驱动成熟度（integration-driver pre-1.0） |

### 2.2 结构化输出细节（agent 判断 pass/fail 的依据）

- **`flutter test` 侧**（本机实测，Flutter 3.44）✅已核实：
  - `--reporter json`：机器可读 JSON 事件流（[协议文档](https://dart.dev/go/test-docs/json_reporter.md)：`--reporter json`，stdout 按行输出 JSON 对象）；
  - `--file-reporter json:<path>`：额外把结果写到文件；
  - `--github` reporter：「A custom reporter for GitHub Actions (the default reporter when running on GitHub Actions)」；
  - `--ignore-timeouts`：官方 help 原文「Useful when testing a big application that requires a longer time to compile (e.g. running integration tests for a Flutter app)」——官方专为 integration test 场景准备的 flag；
  - 失败 → 非 0 exit code（`--reporter silent` 的描述即「only the exit code is meaningful」）。
- **Maestro 侧** ✅已核实：`maestro test --format junit --output build/report.xml ./e2e`；`--test-output-dir=build/maestro-results`（或 `config.yaml` 的 `testOutputDir`）固定产物目录，JUnit 报告不进该目录需单独 `--output`。
- **Patrol 侧** ✅已核实：Android 结果在 `build/app/reports/androidTests/connected/.../index.html`（Gradle 原生报告，含 XML）；iOS 结果是 `build/ios_results_<ts>.xcresult`。agent 解析 JSON 的顺滑度不如前两者，但 exit code + Gradle XML 足够。

---

## 3. 推荐结论：技术栈组合

**推荐「Dart 侧 integration test（Patrol 为主）+ Maestro 黑盒冒烟（可选）」分层组合，CI 先做 Android。**

理由：

1. **同一工具链、可复用 repository 层做数据准备**。Dart 侧 integration test 与 IMH 现有 `flutter test`（sqflite_common_ffi）单测共享心智模型；测试代码运行在真机/模拟器的 app 进程里，插件正常工作（[Integration testing concepts](https://docs.flutter.dev/cookbook/testing/integration/introduction)：跑在 target device 上）✅已核实——**可以直接调 IMH 的 Repository 层 seed sqflite 数据再驱动 UI**，这是 e2e 确定性的关键，Maestro 黑盒做不到 ⚠️（推断：基于其 black-box 架构，官方 Flutter 平台页明言「不注入 Dart 代码」）。
2. **原生弹窗刚需指向 Patrol**。IMH 用 `image_picker`（相机/相册 → 权限弹窗）和本地通知，e2e 必经原生 UI；官方 `integration_test` 明确不能交互原生 UI，官方文档对这种场景的推荐就是 patrol（[Testing overview](https://docs.flutter.dev/testing/overview)）✅已核实。patrol 4.12.0 对 IMH 的 Dart/Flutter 版本无障碍 ✅已核实。**若想零成本先跑通第一版 e2e，可先用 `integration_test`（无原生配置），后续无缝升级 Patrol**——Patrol 本身构建在 `integration_test` 之上，test API 同构 ✅已核实（patrol README：「builds on top of `flutter_test` and `integration_test`」）。
3. **Maestro 是最好的「第二层」**：不碰代码、跨 Flutter 版本稳定（black-box，官方原话「tests remain stable across Flutter version updates」）、诊断产物最全、官方 MCP 直连 Claude Code（[Maestro MCP](https://maestro.mobile.dev/get-started/maestro-mcp)）✅已核实。适合放 release 前冒烟（配合现有 scripts/build.sh 打包出的 APK），不适合做需要精确数据状态的深度断言。
4. **CI 遵循官方实测结论**：Android 在 GHA ubuntu runner 上可行但慢/不稳（Patrol 官方警告），保持 smoke 量级 + 产物 artifact 化；iOS 模拟器本地跑（macOS runner 计费 10 倍）；量起来后 Firebase Test Lab / emulator.wtf（两者 Patrol 官方都有集成文档）✅已核实。

决策树（供落地时选择）：

```
起步：integration_test（零原生配置，当天可跑）
  └─ 需要点权限弹窗 / 原生交互 → Patrol（推荐直接起步，避免返工）
       └─ release 冒烟 / 免构建跨版本回归 → Maestro（YAML + MCP）
            └─ 设备矩阵规模化 → Firebase Test Lab / emulator.wtf
```

---

## 4. 落地清单（以 Patrol 为主力、Maestro 可选）

### 4.1 工具安装

```bash
# Patrol CLI（官方 CI 建议：固定版本安装）
dart pub global activate patrol_cli 4.10.0
patrol doctor   # 自检 adb / ANDROID_HOME / xcodebuild / node

# Maestro CLI（可选层；前置 Java 17+）
curl -fsSL "https://get.maestro.mobile.dev" | bash
# 或 brew tap mobile-dev-inc/tap && brew install mobile-dev-inc/tap/maestro
# CI 可用 MAESTRO_VERSION 固定版本
```

✅已核实（[Patrol getting-started / native/advanced](https://patrol.leancode.co/native/advanced)、[Maestro macOS 安装](https://maestro.mobile.dev/getting-started/installing-maestro/macos)、[Linux 安装](https://maestro.mobile.dev/getting-started/installing-maestro/linux)）

### 4.2 `pubspec.yaml` 改动

```yaml
dev_dependencies:
  # 路线 A（官方，零原生配置）：
  integration_test:
    sdk: flutter
  # 路线 B（Patrol，含路线 A 能力）：
  patrol: ^4.12.0

# Patrol 配置段（路线 B）
patrol:
  app_name: IMH
  android:
    package_name: com.passionzale.imh
  ios:
    bundle_id: <以 ios/Runner 实际 bundle id 为准>
  screenshot_on_failure: true   # 失败原生截图（Android：patrol_cli>=4.8 / patrol>=4.10）
```

目录惯例：官方 `integration_test/`（`*_test.dart`）；Patrol 默认 `patrol_test/`（pubspec `patrol.test_directory` 可改）；Maestro 流放 `.maestro/`。✅已核实（[integration-tests](https://docs.flutter.dev/testing/integration-tests)、[patrol cli-commands/test](https://patrol.leancode.co/cli-commands/test)）

### 4.3 Android 配置（仅路线 B；`android/app/build.gradle.kts`）

```kotlin
defaultConfig {
    // ...
    testInstrumentationRunner "pl.leancode.patrol.PatrolJUnitRunner"
    testInstrumentationRunnerArguments["clearPackageData"] = "true"
}
```

- Patrol 官方给的是 Groovy 语法，`build.gradle.kts`（Kotlin DSL）需按等价写法转换 ⚠️；
- ProGuard 需 keep Patrol 包，否则可能 `ClassNotFoundException`（[getting-started](https://patrol.leancode.co/getting-started)）✅已核实。
- 路线 A（`integration_test`）**无需任何 Android/iOS 原生改动**——这正是它对 agent 最友好的点 ✅已核实（官方 guide 只要求加依赖 + 建目录）。

### 4.4 iOS 配置（仅路线 B；一次性 Xcode 手工步骤）

1. Xcode 打开 `ios/Runner.xcworkspace` → File > New > Target > UI Testing Bundle，命名 `RunnerUITests`，语言 Objective-C；
2. 删除自动生成的 `RunnerUITestsLaunchTests.m`；
3. `RunnerUITests.m` 写 Patrol runner 宏：`PATROL_INTEGRATION_TEST_IOS_RUNNER(RunnerUITests)`；
4. `RunnerUITests` 的 iOS Deployment Target 与 Runner 一致（Patrol 最低 iOS 11.0）。

✅已核实（[Patrol getting-started](https://patrol.leancode.co/getting-started)）。**注意：这是 agent 无法纯 CLI 完成的一步**，也是「iOS 侧 agent e2e」比 Android 多出的人工成本。

### 4.5 CI workflow（新增 `.github/workflows/e2e.yml`，与现有 `release.yml` 并存）

骨架（Android 先行；`ReactiveCircus/android-emulator-runner` 是 GHA 跑模拟器的通行方案 ✅已核实）：

```yaml
name: e2e
on:
  workflow_dispatch:
  pull_request:        # 视稳定性决定是否挂 PR；Patrol 官方警告 GHA 模拟器不稳，建议先 workflow_dispatch 手动触发
jobs:
  android-e2e:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-java@v4
        with: { distribution: temurin, java-version: '17' }
      - uses: subosito/flutter-action@v2
      # KVM 加速（android-emulator-runner README 推荐做法）⚠️细节以该 action 文档为准
      - uses: reactivecircus/android-emulator-runner@v2
        with:
          api-level: 34
          arch: x86_64
          script: |
            dart pub global activate patrol_cli 4.10.0
            patrol test --verbose           # 或：flutter test integration_test -d emulator-5554
            # Maestro 路线（可选）：
            #   curl -fsSL "https://get.maestro.mobile.dev" | bash
            #   adb install -r android/app/build/outputs/apk/debug/app-debug.apk
            #   maestro test --format junit --output build/report.xml \
            #     --test-output-dir build/maestro-results .maestro/
      - uses: actions/upload-artifact@v4
        if: always()                        # 失败也要拿到诊断产物
        with:
          name: e2e-artifacts
          path: |
            build/report.xml
            build/maestro-results/
            build/app/reports/androidTests/
```

要点：① 失败诊断产物（JUnit XML / 截图 / logcat）必须 `upload-artifact`，agent 在 CI 判断失败后靠这些定位；② iOS e2e 先本地跑（macOS runner 计费 10 倍，Patrol 官方口径）；③ 规模化后接 Firebase Test Lab（Patrol 官方有集成文档：`--directories-to-pull=/sdcard/Download/screenshots` 收集失败截图）✅已核实。

### 4.6 针对本项目的注意点

- **中文 UI**：Dart 侧 `find.text('中文')` 与现有 widget test 一致；Maestro `tapOn` 按 text 匹配中文文本可用，稳定的定位建议用 `Semantics`/`semanticLabel`/`identifier`（Flutter 3.19+ `SemanticsProperties.identifier` 映射到 Android `resource-id` / iOS `accessibilityIdentifier`，Appium README 亦确认此机制）✅已核实。
- **网络依赖**：`version_update_service` 启动即请求 GitHub API（http 包）——e2e 里要么 `--dart-define` 注入开关跳过，要么 Maestro 侧 mock 网络 ⚠️（实现层判断，官方依据：integration test 跑真 app，外部请求不可控）。
- **sqflite 真库**：e2e 在真机/模拟器上跑的是真 SQLite（与单测的 `sqflite_common_ffi` 不同），数据准备走 repository 层即可；`clearPackageData`（路线 B）保证测试间隔离 ✅已核实（[patrol native/advanced](https://patrol.leancode.co/native/advanced)）。
- **agent 驱动闭环**：装好 Maestro MCP（`maestro mcp`）后，Claude Code 可以在会话内直接写 Flow、跑测试、看模拟器画面（Maestro Viewer）✅已核实（[Maestro MCP 文档](https://maestro.mobile.dev/get-started/maestro-mcp)）。

---

## 附：来源与版本查证记录（2026-12-22）

| 来源 | 性质 | 用途 |
| --- | --- | --- |
| https://docs.flutter.dev/testing/integration-tests | 官方文档 | integration_test 运行方式、FTL、xvfb-run |
| https://docs.flutter.dev/cookbook/testing/integration/introduction | 官方文档 | 两大框架口径、原生 UI 限制 |
| https://docs.flutter.dev/testing/overview | 官方文档 | patrol 官方背书 |
| https://docs.flutter.dev/release/breaking-changes/flutter-driver-migration | 官方文档 | flutter_driver 迁移指南 |
| https://github.com/flutter/flutter/issues/139249 | 官方 issue | flutter_driver 纳入 deprecation policy |
| https://dart.dev/go/test-docs/json_reporter.md | 官方文档 | package:test JSON reporter 协议 |
| https://patrol.leancode.co（getting-started、cli-commands/test、cli-commands/build、documentation/logs、documentation/compatibility-table、documentation/ci/platforms、native/advanced、integrations/firebase-test-lab） | 官方文档站 | CLI、诊断、CI、配置 |
| https://maestro.mobile.dev（platform-support/flutter、cli/test-suites-and-reports、maestro-cli/maestro-cli-commands-and-options、getting-started/installing-maestro/*、get-started/maestro-mcp、get-started/how-maestro-works、cloud/ci-integration/bitbucket-pipelines） | 官方文档站 | CLI、报告/产物、安装、MCP、CI |
| https://github.com/mobile-dev-inc/maestro-docs/blob/main/getting-started/running-flows-on-ci.md | 官方文档源文件 | 自托管 CI 口径 |
| https://github.com/appium/appium-flutter-driver、https://github.com/AppiumTestDistribution/appium-flutter-integration-driver | 官方仓库 README | Appium 两个 Flutter driver 现状 |
| https://github.com/ReactiveCircus/android-emulator-runner | 官方仓库 | GHA Android 模拟器方案 |
| pub.dev API（patrol / patrol_cli / integration_test / appium_flutter_server）、npm API（appium-flutter-driver）、GitHub API（mobile-dev-inc/Maestro releases、leancodepl/patrol、ReactiveCircus/android-emulator-runner） | 一手数据接口 | 版本号与活跃度（2026-12-22 查证） |
| 本机 `flutter test --help`（Flutter 3.44 stable） | 实测 | `--reporter json` / `--file-reporter` / `--github` / `--ignore-timeouts` |
