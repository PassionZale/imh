#!/bin/bash

# 切换到项目根目录
cd "$(dirname "$0")/.."

usage() {
  echo "Usage: $0 <major|minor|patch>"
  echo ""
  echo "This script ONLY updates pubspec.yaml version."
  echo "You need to manually commit and create the tag."
  exit 1
}

[ $# -ne 1 ] && usage
BUMP_TYPE=$1
[[ ! "$BUMP_TYPE" =~ ^(major|minor|patch)$ ]] && usage

# 读取当前版本
CURRENT_VERSION=$(grep "^version:" pubspec.yaml | awk '{print $2}')
VERSION_PART="${CURRENT_VERSION%%+*}"

# 解析版本号
MAJOR=$(echo "$VERSION_PART" | cut -d. -f1)
MINOR=$(echo "$VERSION_PART" | cut -d. -f2)
PATCH=$(echo "$VERSION_PART" | cut -d. -f3)

# 计算新版本
case "$BUMP_TYPE" in
  major) MAJOR=$((MAJOR + 1)); MINOR=0; PATCH=0 ;;
  minor) MINOR=$((MINOR + 1)); PATCH=0 ;;
  patch) PATCH=$((PATCH + 1)) ;;
esac

NEW_VERSION="${MAJOR}.${MINOR}.${PATCH}"

# 更新 pubspec.yaml
sed -i '' "s/^version: .*/version: $NEW_VERSION/" pubspec.yaml

echo "Version updated: $CURRENT_VERSION -> $NEW_VERSION"
echo ""
echo "Next steps:"
echo "  1. git add pubspec.yaml"
echo "  2. git commit -m \"chore: bump version to v$NEW_VERSION\""
echo "  3. git tag -a \"v$NEW_VERSION\" -m \"Release v$NEW_VERSION\""
echo "  4. git push origin main"
echo "  5. git push origin \"v$NEW_VERSION\""
