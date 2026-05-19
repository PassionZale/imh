# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [2.2.0] - 2025-05-19

### Added
- 版本自动更新功能：设置页检测更新，App 内下载安装新版本
- GitHub Actions 自动化发布流程，tag 推送时自动构建 APK 并创建 Release

### Changed
- 移除 wakelock_plus 依赖（已废弃）
- 更新 build.sh 和 release.sh 脚本，明确用途区分（本地构建 vs 正式发布）

## [2.1.0] - 2024-05-07

### Added
- 打卡任务新增每日开放时间字段，支持设置每日可打卡的时间窗口

### Fixed
- 修复图表数据刷新与 Tab 页同步问题

## [2.0.0] - 2024-05-06

### Changed
- 重构底部导航为 3 Tab：车辆、打卡、设置（原 2 Tab：首页、设置）
- 按功能域重组 pages 目录（car/、check_in/、settings/）
- 全量迁移至 package import 风格，启用 always_use_package_imports lint

### Added
- 车辆 Tab 和打卡 Tab 支持下拉刷新
- 点击已选中的 Tab 图标触发刷新（RefreshIndicator 编程式触发）

## [1.2.0] - 2024-05-01

### Added
- Dark Mode 支持
  - 新增 ThemeService，支持跟随系统/浅色/深色三种模式
  - 主题偏好持久化到 SharedPreferences
  - 设置页新增主题设置入口（底部选择器）

### Changed
- 所有页面/组件颜色迁移至 Flutter ColorScheme 语义角色
- AppBar 改为 surface 色背景，适配 Light/Dark 双主题
- 卡片阴影 dark 模式使用主题色辉光替代灰色偏移
- Dark Mode 下图表（fl_chart）颜色动态适配

## [1.1.3] - 2024-04-30

### Changed
- 图表 TAB 切换时重新加载数据，优化开发调试体验
- 图表数据范围调整为近 8 个月

## [1.1.2] - 2024-04-29

### Added
- 首页车辆卡片新增油耗/油费趋势图表（基于 fl_chart）
  - 油耗折线图：展示每次加油数据点，支持触摸查看详情
  - 油费柱状图：按月汇总，支持触摸高亮交互
  - TAB 懒加载切换，数据范围可配置（默认近 12 个月
- 更新 App 图标

## [1.1.1] - 2024-04-28

### Fixed
- 修复 release 构建网络不可用的问题

## [1.1.0] - 2024-04-27

### Added
- 新增拍照识别油耗功能，支持通过 AI 视觉自动提取加油信息（总费用、加油量、日期）
- 新增环境变量设置页，支持配置 LLM 接入信息（OpenAI 兼容格式）

## [1.0.3] - 2024-04-26

### Fixed
- 修复首页车辆卡片网格单元格溢出
- 修复打卡天数计算忽略频率的 bug
- 修复打卡日历底部间距和 Android debug 构建冲突

## [1.0.1] - 2024-04-25

### Added
- 重构油耗记录列表页 UI 为时间轴卡片布局
- 新增打卡记录列表页，支持月度统计和打卡日历

### Fixed
- 修正平均油耗计算逻辑

## [1.0.0] - 2024-04-20

### Added
- 用户创建和个人资料管理
- 每日打卡任务管理（创建、打卡、日历视图）
- 车辆管理和油耗记录（加油量、总费用、里程追踪、油耗统计）
- 数据导入功能（JSON 格式导入油耗和打卡记录）
- 首页展示打卡任务和车辆信息
- Debug 模式屏幕常亮

### Infrastructure
- SQLite 本地数据库
- SharedPreferences 用户会话持久化
- Material Design 主题系统
- 通用 UI 组件库（卡片、空状态、图片预览）

[Unreleased]: https://github.com/PassionZale/imh/compare/v2.2.0...HEAD
[2.2.0]: https://github.com/PassionZale/imh/releases/tag/v2.2.0
[2.1.0]: https://github.com/PassionZale/imh/releases/tag/v2.1.0
[2.0.0]: https://github.com/PassionZale/imh/compare/v1.2.0...v2.0.0
[1.2.0]: https://github.com/PassionZale/imh/compare/v1.1.3...v1.2.0
[1.1.3]: https://github.com/PassionZale/imh/compare/v1.1.2...v1.1.3
[1.1.2]: https://github.com/PassionZale/imh/compare/v1.1.1...v1.1.2
[1.1.1]: https://github.com/PassionZale/imh/compare/v1.1.0...v1.1.1
[1.1.0]: https://github.com/PassionZale/imh/compare/v1.0.3...v1.1.0
[1.0.3]: https://github.com/PassionZale/imh/compare/v1.0.1...v1.0.3
[1.0.1]: https://github.com/PassionZale/imh/compare/v1.0.0...v1.0.1
[1.0.0]: https://github.com/PassionZale/imh/releases/tag/v1.0.0
