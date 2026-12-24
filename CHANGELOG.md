# Changelog

## 2.5.1

### Fixed
- 修复锁屏媒体卡片不显示停止按钮：控制键点击即可结束录音
- 修复录音时锁屏卡片 App 图标旋转、展开后图标丢失（补充封面）
- 移除锁屏卡片与通知的 8 小时假总时长显示，录音无预设上限

## 2.5.0

### Added
- 新增「睡眠录音」功能：一键开始整夜录音，锁屏媒体卡片实时显示已录时长并可一键停止
- 新增录音记录管理：按夜查看历史记录，分段回放，支持删除单段或整夜录音
- 新增异常自愈：崩溃残留会话自动收尾、孤儿音频目录启动清理、存储写入失败时保留已录内容并提示
- 集成 zero_inspector_kit 应用内调试控制台

### Fixed
- 修复加油记录增量计算问题

## 2.4.0

### Added
- 本地通知功能：支持打卡任务提醒通知

## 2.3.0

### Added
- 补卡功能：支持在补卡窗口内对漏打卡日期进行补卡
- 任务描述字段：打卡任务支持添加描述信息
- 补卡天数配置：可自定义允许补卡的天数窗口
- 日历三态渲染：已完成/可补卡/不可补卡三种视觉状态
- 任务列表与打卡卡片展示任务描述

### Changed
- 重构 openspec skills 文件结构

## 2.2.2

### Changed
- 迁移发布流程至 /release 命令，移除 release.sh 脚本
- 移除 CHANGELOG_GUIDE.md，发布规范由 release 技能管理

## 2.2.1

### Fixed
- 修复 GitHub Actions 构建失败：升级 compileSdk 到 36，强制所有子项目统一版本
- 修复 CI 签名配置：通过 GitHub Secrets 注入 keystore，修正路径错误
- 修复 CI release notes 提取失败：修正 awk 命令引号错误和 range pattern 逻辑

### Changed
- 简化 CHANGELOG 格式：移除 Unreleased 段、版本日期、底部链接，版本标题改为 `## version`
- 移除 cider 依赖，build.sh 改为直接读写 pubspec.yaml 管理版本号

## 2.2.0

### Added
- 版本自动更新功能：设置页检测更新，App 内下载安装新版本
- GitHub Actions 自动化发布流程，tag 推送时自动构建 APK 并创建 Release

### Changed
- 移除 wakelock_plus 依赖（已废弃）
- 更新 build.sh 和 release.sh 脚本，明确用途区分（本地构建 vs 正式发布）

## 2.1.0

### Added
- 打卡任务新增每日开放时间字段，支持设置每日可打卡的时间窗口

### Fixed
- 修复图表数据刷新与 Tab 页同步问题

## 2.0.0

### Changed
- 重构底部导航为 3 Tab：车辆、打卡、设置（原 2 Tab：首页、设置）
- 按功能域重组 pages 目录（car/、check_in/、settings/）
- 全量迁移至 package import 风格，启用 always_use_package_imports lint

### Added
- 车辆 Tab 和打卡 Tab 支持下拉刷新
- 点击已选中的 Tab 图标触发刷新（RefreshIndicator 编程式触发）

## 1.2.0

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

## 1.1.3

### Changed
- 图表 TAB 切换时重新加载数据，优化开发调试体验
- 图表数据范围调整为近 8 个月

## 1.1.2

### Added
- 首页车辆卡片新增油耗/油费趋势图表（基于 fl_chart）
  - 油耗折线图：展示每次加油数据点，支持触摸查看详情
  - 油费柱状图：按月汇总，支持触摸高亮交互
  - TAB 懒加载切换，数据范围可配置（默认近 12 个月
- 更新 App 图标

## 1.1.1

### Fixed
- 修复 release 构建网络不可用的问题

## 1.1.0

### Added
- 新增拍照识别油耗功能，支持通过 AI 视觉自动提取加油信息（总费用、加油量、日期）
- 新增环境变量设置页，支持配置 LLM 接入信息（OpenAI 兼容格式）

## 1.0.3

### Fixed
- 修复首页车辆卡片网格单元格溢出
- 修复打卡天数计算忽略频率的 bug
- 修复打卡日历底部间距和 Android debug 构建冲突

## 1.0.1

### Added
- 重构油耗记录列表页 UI 为时间轴卡片布局
- 新增打卡记录列表页，支持月度统计和打卡日历

### Fixed
- 修正平均油耗计算逻辑

## 1.0.0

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
