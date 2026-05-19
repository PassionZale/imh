#!/bin/bash
set -e  # 任何命令失败就立即停止，避免错误继续执行

# 切换到项目根目录（无论从哪里运行这个脚本都能正确找到项目文件）
cd "$(dirname "$0")/.."

# =============================================================================
# 正式发布脚本 - 升级版本并推送到 GitHub 触发 CI/CD
# =============================================================================
# 用途：升级版本号、创建 tag、推送到 GitHub，触发 GitHub Actions 自动构建
# 适用场景：
#   - 正式发布新版本
#   - 需要生成公开下载链接
#   - 需要创建 GitHub Release
#
# 本地构建请使用: ./scripts/build.sh
# =============================================================================

# 显示用法说明
usage() {
  echo "Usage: $0 <bump-type>"
  echo ""
  echo "Bump types:"
  echo "  major     1.0.0+1 -> 2.0.0+2  （大版本升级）"
  echo "  minor     1.0.0+1 -> 1.1.0+2  （功能更新）"
  echo "  patch     1.0.0+1 -> 1.0.1+2  （小修复）"
  echo ""
  echo "Examples:"
  echo "  $0 patch"
  echo ""
  echo "Note: 此脚本会推送代码和 tag 到 GitHub，触发 GitHub Actions 构建"
  echo "      本地构建请使用: ./scripts/build.sh"
  exit 1
}

# 必须传一个参数，否则显示用法
if [ $# -ne 1 ]; then
  usage
fi

BUMP_TYPE=$1  # 获取传入的参数（patch/minor/major）

# 验证 bump 类型
if [[ ! "$BUMP_TYPE" =~ ^(major|minor|patch)$ ]]; then
  echo "Error: Invalid bump type '$BUMP_TYPE'"
  usage
fi

# 检查 CHANGELOG.md 是否已更新
echo "Checking CHANGELOG.md..."
CURRENT_VERSION=$(grep "^version:" pubspec.yaml | awk '{print $2}')
VERSION_WITHOUT_BUILD="${CURRENT_VERSION%%+*}"

# 检查 Unreleased 部分是否存在或当前版本条目是否存在
if ! grep -q "## \[Unreleased\]" CHANGELOG.md && ! grep -q "## \[$VERSION_WITHOUT_BUILD\]" CHANGELOG.md; then
  echo "Warning: CHANGELOG.md doesn't have [Unreleased] section or current version entry."
  echo "Please update CHANGELOG.md before releasing."
  read -p "Continue anyway? (y/N) " -n 1 -r
  echo
  if [[ ! $REPLY =~ ^[Yy]$ ]]; then
    exit 1
  fi
fi

echo "Bumping $BUMP_TYPE version..."
# 手动升级版本号
CURRENT_VERSION=$(grep "^version:" pubspec.yaml | awk '{print $2}')
IFS='.' read -r MAJOR MINOR PATCH <<< "${CURRENT_VERSION%%+*}"
BUILD="${CURRENT_VERSION#*+}"

case "$BUMP_TYPE" in
  major)
    MAJOR=$((MAJOR + 1))
    MINOR=0
    PATCH=0
    ;;
  minor)
    MINOR=$((MINOR + 1))
    PATCH=0
    ;;
  patch)
    PATCH=$((PATCH + 1))
    ;;
esac

NEW_VERSION="${MAJOR}.${MINOR}.${PATCH}"
if [ -n "$BUILD" ]; then
  BUILD=$((BUILD + 1))
  NEW_VERSION="${NEW_VERSION}+${BUILD}"
fi

# 更新 pubspec.yaml
sed -i '' "s/^version: .*/version: $NEW_VERSION/" pubspec.yaml
VERSION_TAG="v${NEW_VERSION%%+*}"

echo "Version: $VERSION_TAG"
echo ""

# 提交版本号变更（如果有）
if [ -n "$(git status --porcelain pubspec.yaml)" ]; then
  git add pubspec.yaml
  git commit -m "chore: bump version to $VERSION_TAG"
fi

# 创建并推送 tag
echo "Creating and pushing tag $VERSION_TAG..."
git tag -a "$VERSION_TAG" -m "Release $VERSION_TAG"
git push origin main
git push origin "$VERSION_TAG"

echo ""
echo "Release initiated! GitHub Actions will build and create the release."
echo "Track progress at: https://github.com/PassionZale/imh/actions"
