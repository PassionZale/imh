# CHANGELOG 维护指南

本文档说明如何维护符合 [Keep a Changelog](https://keepachangelog.com/en/1.0.0/) 标准的 CHANGELOG。

## 格式规范

### 版本标题格式

```markdown
## 版本号
```

- 版本号遵循 [Semantic Versioning](https://semver.org/spec/v2.0.0.html)：`major.minor.patch`
- 示例：`## 2.2.0`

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

## 发布流程

### 1. 开发阶段

直接在版本号下添加变更内容（手动添加新版本标题）：

```markdown
## 2.3.0

### Added
- 正在开发的新功能 A
- 正在开发的新功能 B

### Fixed
- 修复的问题
```

### 2. 运行发布脚本

确保 CHANGELOG 已更新后运行：

```bash
./scripts/release.sh patch   # patch 版本
./scripts/release.sh minor   # minor 版本
./scripts/release.sh major   # major 版本
```

脚本会自动：
1. 更新 `pubspec.yaml` 版本号
2. 提交变更并推送
3. 创建并推送 git tag
4. 触发 GitHub Actions 自动构建

### 3. 发布后

CHANGELOG 状态示例：

```markdown
## 2.3.0

### Added
- 新功能 A

### Fixed
- 修复问题 X

## 2.2.0

## 版本号选择指南

根据 Semantic Versioning：

| 变更类型 | 版本升级 | 示例 | 说明 |
|---------|---------|------|------|
| **Patch** | `x.y.z + 1` | `2.1.0 → 2.1.1` | 向下兼容的问题修复 |
| **Minor** | `x.y + 1.0` | `2.1.0 → 2.2.0` | 向下兼容的新功能 |
| **Major** | `x + 1.0.0` | `2.1.0 → 3.0.0` | 不兼容的 API 变更 |

### 判断标准

**Patch**:
- Bug 修复
- 性能优化
- UI 微调

**Minor**:
- 新增功能
- 功能增强
- 向下兼容的 API 变更

**Major**:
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
创建并推送 git tag
    ↓
GitHub Actions 触发
    ↓
从 CHANGELOG 提取 Release Notes
    ↓
创建 GitHub Release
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

## 常见问题

### Q: 可以修改已发布的版本的 CHANGELOG 吗？

可以，但不建议。如果必须修改：
1. 更新 CHANGELOG
2. 更新 GitHub Release 描述
3. 创建 git commit

### Q: 如何回滚一个版本？

手动编辑 CHANGELOG 和 `pubspec.yaml` 版本号。

## 参考资源

- [Keep a Changelog](https://keepachangelog.com/en/1.0.0/)
- [Semantic Versioning](https://semver.org/spec/v2.0.0.html)
- [项目 CHANGELOG](./CHANGELOG.md)
