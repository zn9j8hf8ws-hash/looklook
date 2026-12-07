#!/usr/bin/env bash
# 统一构建入口：版本号由提交派生，不手写。
#
#   ./scripts/build.sh             构建 Release（正式包，不含自检）
#   ./scripts/build.sh --selftest  构建 SelfTest（同优化等级，含自检，供回归取证）
#   ./scripts/build.sh --install   构建 Release 并安装到 /Applications
#
# 规则：
# - 构建号 = 当前提交数（git rev-list --count HEAD），同一提交永远同一号；
# - 提交号写进 Info.plist 的 LLGitCommit，工作区有改动时附带 +dirty；
# - 直接在任何地方 xcodebuild 出来的包构建号为 0，表示"未打戳"，不能用于发布。

set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG=Release
INSTALL=0
for arg in "$@"; do
  case "$arg" in
    --selftest) CONFIG=SelfTest ;;
    --install) INSTALL=1 ;;
  esac
done

# 先生成工程，再算"脏"状态：否则 xcodegen 产生的改动不会被计入 +dirty
xcodegen generate >/dev/null

COUNT=$(git rev-list --count HEAD)
SHA=$(git rev-parse --short HEAD)
DIRTY=""
if ! git diff --quiet || ! git diff --cached --quiet; then
  DIRTY="+dirty"
fi

VERSION=$(grep -m1 'MARKETING_VERSION:' project.yml | tr -dc '0-9.')
echo "== 版本：${VERSION} ($COUNT) @${SHA}${DIRTY}  [$CONFIG]"

xcodebuild -project looklook.xcodeproj \
           -scheme looklook \
           -configuration "$CONFIG" \
           -derivedDataPath build \
           CURRENT_PROJECT_VERSION="$COUNT" \
           GIT_COMMIT="$SHA$DIRTY" \
           build 2>&1 | tail -3

APP="build/Build/Products/$CONFIG/looklook.app"
"$APP/Contents/MacOS/looklook" --version

if [[ "$INSTALL" == "1" ]]; then
  rm -rf /Applications/LookLook.app
  ditto "$APP" /Applications/LookLook.app
  echo "== 已安装"
  /Applications/LookLook.app/Contents/MacOS/LookLook --version
fi
