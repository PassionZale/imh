#!/bin/bash
set -e

cd "$(dirname "$0")/.."

# =============================================================================
# 本地构建脚本 - 用于开发/调试时快速构建 APK
# =============================================================================
# 用途：在本地构建 release APK，不推送代码或触发 GitHub Actions
# 适用场景：
#   - 开发中想快速测试新功能
#   - 给测试人员发临时安装包
#   - 调试构建过程
#
# 正式发布请使用: ./scripts/release.sh
# =============================================================================

usage() {
  echo "Usage: $0 <bump-type>"
  echo ""
  echo "Bump types:"
  echo "  major     1.0.0 -> 2.0.0  （大版本升级）"
  echo "  minor     1.0.0 -> 1.1.0  （功能更新）"
  echo "  patch     1.0.0 -> 1.0.1  （小修复）"
  echo "  release   不升版本，直接打包"
  echo ""
  echo "Examples:"
  echo "  $0 patch"
  echo "  $0 release"
  echo ""
  echo "Note: 此脚本仅用于本地构建，不会推送代码或触发 GitHub Actions"
  echo "      正式发布请使用: ./scripts/release.sh"
  exit 1
}

if [ $# -ne 1 ]; then
  usage
fi

BUMP_TYPE=$1

# 如果不是 "release"，升版本号
if [ "$BUMP_TYPE" != "release" ]; then
  CURRENT_VERSION=$(grep "^version:" pubspec.yaml | awk '{print $2}')
  MAJOR=$(echo "$CURRENT_VERSION" | cut -d. -f1)
  MINOR=$(echo "$CURRENT_VERSION" | cut -d. -f2)
  PATCH=$(echo "$CURRENT_VERSION" | cut -d. -f3)

  case "$BUMP_TYPE" in
    major) MAJOR=$((MAJOR + 1)); MINOR=0; PATCH=0 ;;
    minor) MINOR=$((MINOR + 1)); PATCH=0 ;;
    patch) PATCH=$((PATCH + 1)) ;;
    *) usage ;;
  esac

  NEW_VERSION="${MAJOR}.${MINOR}.${PATCH}"
  sed -i '' "s/^version: .*/version: $NEW_VERSION/" pubspec.yaml
  echo "Version: $CURRENT_VERSION -> $NEW_VERSION"
fi

# 读取当前版本号
CURRENT_VERSION=$(grep "^version:" pubspec.yaml | awk '{print $2}')
echo ""
echo "Building release APK (v${CURRENT_VERSION})..."

flutter build apk --release

# 拼接 APK 文件路径
APK_NAME="imh-v${CURRENT_VERSION}"
APK_PATH="build/app/outputs/flutter-apk/$APK_NAME-release.apk"

echo ""
if [ -f "$APK_PATH" ]; then
  echo "Build successful!"
  echo "APK: $APK_PATH"
  echo "Size: $(du -h "$APK_PATH" | cut -f1)"
else
  ACTUAL_APK=$(find build/app/outputs/flutter-apk -name "*release.apk" 2>/dev/null | head -1)
  if [ -n "$ACTUAL_APK" ]; then
    echo "Build successful!"
    echo "APK: $ACTUAL_APK"
    echo "Size: $(du -h "$ACTUAL_APK" | cut -f1)"
  else
    echo "Build completed. Check build/app/outputs/ for APK."
  fi
fi
