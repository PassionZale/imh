# CHANGELOG 维护指南

本文档说明如何维护符合 [Keep a Changelog](https://keepachangelog.com/en/1.0.0/) 标准的 CHANGELOG。

## 格式规范

### 版本标题格式

```markdown
## [版本号] - YYYY-MM-DD
```

- 版本号遵循 [Semantic Versioning](https://semver.org/spec/v2.0.0.html)：`major.minor.patch`
- 日期使用 ISO 8601 格式：`YYYY-MM-DD`
- **发布前**：`## [Unreleased]`（无日期）
- **发布后**：`## [2.1.0] - 2024-05-07`（有日期）

### 标准分类

按以下顺序使用标准分类（只包含有内容的分类）：

1. **Added** - 新增功能
2. **Changed** - 现有功能的变更
3. **Deprecated** - 即将移除的功能
4. **Removed** - 已移除的功能
5. **Fixed** - 问题修复
6. **Security** - 安全相关变更

### 子项格式

```markdown
### Added
- 简短描述变更内容
- 带有详细说明的多行变更
  - 可以使用嵌套列表
  - 来组织相关内容
```

### 底部链接

```markdown
[Unreleased]: https://github.com/PassionZale/imh/compare/v2.1.0...HEAD
[2.1.0]: https://github.com/PassionZale/imh/releases/tag/v2.1.0
[2.0.0]: https://github.com/PassionZale/imh/compare/v1.2.0...v2.0.0
```

- **Unreleased**：从最新版本到 HEAD（开发中）
- **最新版本**：链接到 releases/tag（绝对链接）
- **其他版本**：链接到 compare（显示版本间差异）

## 发布流程

### 1. 开发阶段

在 `[Unreleased]` 部分添加正在开发的功能：

```markdown
## [Unreleased]

### Added
- 正在开发的新功能 A
- 正在开发的新功能 B

### Fixed
- 修复的问题
```

### 2. 准备发布

运行发布脚本前，确保 CHANGELOG 已更新：

```bash
# 检查 CHANGELOG 是否有 [Unreleased] 内容
head -20 CHANGELOG.md

# 如果有，继续发布流程
./scripts/release.sh
```

### 3. 发布时自动处理

`scripts/release.sh` 脚本会自动：

1. 检查 CHANGELOG 是否有 `[Unreleased]` 内容
2. 提示选择版本升级类型（patch/minor/major）
3. 运行 `cider bump` 更新版本号
4. 将 `[Unreleased]` 内容移动到新版本下
5. 添加发布日期
6. 更新底部版本链接
7. 创建并推送 git tag
8. 触发 GitHub Actions 自动构建

### 4. 发布后

CHANGELOG 状态示例：

```markdown
## [Unreleased]
（空，等待下一个版本的变更）

## [2.2.0] - 2024-05-20

### Added
- 刚发布的功能

[Unreleased]: https://github.com/PassionZale/imh/compare/v2.2.0...HEAD
[2.2.0]: https://github.com/PassionZale/imh/releases/tag/v2.2.0
```

## 版本号选择指南

根据 Semantic Versioning：

| 变更类型 | 版本升级 | 示例 | 说明 |
|---------|---------|------|------|
| **Patch** | `x.y.z + 1` | `2.1.0 → 2.1.1` | 向下兼容的问题修复 |
| **Minor** | `x.y + 1.0` | `2.1.0 → 2.2.0` | 向下兼容的新功能 |
| **Major** | `x + 1.0.0` | `2.1.0 → 3.0.0` | 不兼容的 API 变更 |

### 判断标准

**Patch** (`cider bump patch`):
- Bug 修复
- 性能优化
- UI 微调

**Minor** (`cider bump minor`):
- 新增功能
- 功能增强
- 向下兼容的 API 变更

**Major** (`cider bump major`):
- 数据库结构变更
- 删除或重命名现有功能
- 不兼容的配置变更

## GitHub Release 集成

### 自动化流程

```mermaid
开发者更新 CHANGELOG
    ↓
运行 ./scripts/release.sh
    ↓
脚本处理 CHANGELOG
    ↓
创建并推送 git tag
    ↓
GitHub Actions 触发
    ↓
从 CHANGELOG 提取 Release Notes
    ↓
创建/更新 GitHub Release
    ↓
上传 APK 到 Release
```

### Release Notes 格式

GitHub Release 的描述直接使用 CHANGELOG 中对应版本的内容：

```markdown
### Added
- 新增功能 A
- 新增功能 B

### Fixed
- 修复问题 X
```

这样用户在 GitHub Releases 页面看到的和 CHANGELOG 中的一致。

## 示例

### 完整发布周期示例

**1. 开发阶段** - CHANGELOG 状态：

```markdown
## [Unreleased]

### Added
- 版本自动更新功能
  - GitHub Releases API 集成
  - App 内版本检测
  - APK 下载和安装

### Changed
- 重构设置页面布局

[Unreleased]: https://github.com/PassionZale/imh/compare/v2.1.0...HEAD
[2.1.0]: https://github.com/PassionZale/imh/releases/tag/v2.1.0
```

**2. 运行发布脚本**：

```bash
./scripts/release.sh
# 选择: minor（因为是新功能）
# 脚本自动完成所有操作
```

**3. 发布后** - CHANGELOG 状态：

```markdown
## [Unreleased]

## [2.2.0] - 2024-05-20

### Added
- 版本自动更新功能
  - GitHub Releases API 集成
  - App 内版本检测
  - APK 下载和安装

### Changed
- 重构设置页面布局

[Unreleased]: https://github.com/PassionZale/imh/compare/v2.2.0...HEAD
[2.2.0]: https://github.com/PassionZale/imh/releases/tag/v2.2.0
[2.1.0]: https://github.com/PassionZale/imh/compare/v1.2.0...v2.1.0
```

## 常见问题

### Q: 如果忘记更新 CHANGELOG 怎么办？

脚本会检测 `[Unreleased]` 是否为空，如果为空会提示你先更新 CHANGELOG。

### Q: 可以修改已发布的版本的 CHANGELOG 吗？

可以，但不建议。如果必须修改：
1. 更新 CHANGELOG
2. 更新 GitHub Release 描述
3. 创建 git commit

### Q: 如何回滚一个版本？

使用 `cider bump` 的回滚功能，或手动编辑 CHANGELOG 和版本号。

## 参考资源

- [Keep a Changelog](https://keepachangelog.com/en/1.0.0/)
- [Semantic Versioning](https://semver.org/spec/v2.0.0.html)
- [How to Unrelease](https://keepachangelog.com/en/1.0.0/#how)
- [项目 CHANGELOG](./CHANGELOG.md)
