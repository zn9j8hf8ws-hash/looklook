#!/usr/bin/env bash
# 统一构建入口：版本号由提交派生，不手写。
#
#   ./scripts/build.sh            构建 Release
#   ./scripts/build.sh --install  构建并安装到 /Applications
#
# 规则：
# - 构建号 = 当前提交数（git rev-list --count HEAD），同一提交永远同一号；
# - 提交号写进 Info.plist 的 LLGitCommit，工作区有改动时附带 +dirty；
# - 直接在任何地方 xcodebuild 出来的包构建号为 0，表示"未打戳"，不能用于发布。

set -euo pipefail
cd "$(dirname "$0")/.."

# 先生成工程，再算"脏"状态：否则 xcodegen 产生的改动不会被计入 +dirty
xcodegen generate >/dev/null

COUNT=$(git rev-list --count HEAD)
SHA=$(git rev-parse --short HEAD)
DIRTY=""
if ! git diff --quiet || ! git diff --cached --quiet; then
  DIRTY="+dirty"
fi

echo "== 版本：0.4.0 ($COUNT) @${SHA}${DIRTY}"

xcodebuild -project looklook.xcodeproj \
           -scheme looklook \
           -configuration Release \
           -derivedDataPath build \
           CURRENT_PROJECT_VERSION="$COUNT" \
           GIT_COMMIT="$SHA$DIRTY" \
           build 2>&1 | tail -3

APP="build/Build/Products/Release/looklook.app"
"$APP/Contents/MacOS/looklook" --version

if [[ "${1:-}" == "--install" ]]; then
  rm -rf /Applications/LookLook.app
  ditto "$APP" /Applications/LookLook.app
  echo "== 已安装"
  /Applications/LookLook.app/Contents/MacOS/LookLook --version
fi
