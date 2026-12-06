#!/bin/zsh
# 用法：./run.sh <秒数> <标签>
# 例：./run.sh 60 trackpad   → 结果在 data-trackpad/
set -e
cd "$(dirname "$0")"
SECS=${1:-60}
TAG=${2:-run}
if [ ! -x ./calibrate ]; then swiftc -O calibrate.swift -o calibrate; fi
rm -rf "data-$TAG"
echo "窗口马上出现，用你要测的设备在那个页面里正常滚动 $SECS 秒，中间停几次。"
./calibrate "$SECS" "data-$TAG"
python3 analyze.py "data-$TAG/scroll.jsonl" "data-$TAG/events.jsonl"
