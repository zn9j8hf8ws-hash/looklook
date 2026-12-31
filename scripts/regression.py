#!/usr/bin/env python3
"""全量回归：把每个 --selftest-* 入口跑一遍，收集退出码与末尾输出，生成矩阵。

用法：
    python3 scripts/regression.py [--app <looklook.app 路径>] [--evidence build/evidence]

规矩：
- 超时就记 TIMEOUT，结果里写清楚，不吞；
- 一条失败不影响其他条继续跑；
- 有任何非 0 退出码，脚本最后返回非 0。
"""

import argparse
import os
import subprocess
import sys
import time

# (分组, 入口, 说明, 额外参数)；"{ev}" = 证据目录。参数签名各入口不一样，别一律塞目录
CASES = [
    ("截图", "--selftest-capture", "框选坐标、Retina 换算、覆盖层", ["{ev}/capture-selftest.png"]),
    ("截图", "--selftest-capture-perf", "截图链路耗时基线", ["{ev}"]),
    ("标注", "--selftest-annotate", "标注对象、渲染、撤销重做", ["{ev}"]),
    ("标注", "--selftest-annotate-pad", "标注二级面板", ["{ev}"]),
    ("OCR", "--selftest-ocr", "文字识别与复制", ["Tests/Fixtures/ocr", "{ev}"]),
    ("OCR", "--selftest-ocr-ui", "OCR 覆盖层界面", ["Tests/Fixtures/ocr", "{ev}"]),
    ("表格", "--selftest-table", "表格识别与表格钉图", ["Tests/Fixtures/table", "{ev}"]),
    ("录屏", "--selftest-record", "录制链路与导出", ["{ev}"]),
    ("录屏", "--selftest-record-hud", "录制 HUD 与排除自身", ["{ev}"]),
    ("录屏", "--selftest-record-audio", "系统声音/麦克风采集", ["{ev}"]),
    ("录屏", "--selftest-record-click", "点击高亮", ["{ev}"]),
    ("录屏", "--selftest-record-live-shot", "录制中整屏取证", ["{ev}"]),
    ("录屏", "--selftest-record-annotate", "录制中标注", ["{ev}"]),
    ("录屏", "--selftest-record-trim", "录制后裁剪", ["{ev}"]),
    ("录屏", "--selftest-trim", "裁剪模型", ["{ev}"]),
    ("录屏", "--selftest-trim-ui", "裁剪界面", ["{ev}"]),
    ("录屏", "--selftest-gif", "GIF 导出", ["{ev}"]),
    ("长截图", "--selftest-scroll", "拼接、固定表头/底栏、真实抓屏", ["{ev}"]),
    ("长截图", "--selftest-scroll-viewport", "采集期范围框", ["{ev}"]),
    ("长截图", "--selftest-scroll-exit", "收尾条", ["{ev}"]),
    ("长截图", "--selftest-scroll-seam", "接缝纠错", ["{ev}"]),
    ("长截图", "--selftest-scroll-perf", "每帧耗时基线", ["{ev}"]),
    ("长截图", "--selftest-scroll-long", "超长流式落盘", ["{ev}"]),
    ("设置", "--selftest-settings", "设置窗口与落盘", ["{ev}"]),
    ("更新", "--selftest-update", "版本比较、校验链、安装脚本成功与回滚", ["{ev}"]),
    ("界面", "--selftest-ui", "工具条与主题", ["{ev}"]),
]


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--app", default="build/DerivedData/Build/Products/Release/looklook.app")
    parser.add_argument("--evidence", default="build/evidence")
    parser.add_argument("--timeout", type=int, default=600)
    parser.add_argument("--only", default="", help="只跑名字里含这个子串的入口")
    args = parser.parse_args()

    binary = os.path.join(args.app, "Contents/MacOS/looklook")
    if not os.path.exists(binary):
        print(f"找不到可执行文件：{binary}")
        return 2

    logs = os.path.join(args.evidence, "regression-logs")
    os.makedirs(logs, exist_ok=True)

    rows = []
    failed = 0
    for group, flag, note, raw_extra in CASES:
        if args.only and args.only not in flag:
            continue
        started = time.time()
        status = "PASS"
        tail = ""
        try:
            extra = [item.replace("{ev}", args.evidence) if isinstance(item, str) else item for item in raw_extra]
            result = subprocess.run([binary, flag] + extra,
                                    capture_output=True, text=True, timeout=args.timeout)
            output = (result.stdout or "") + (result.stderr or "")
            with open(os.path.join(logs, f"{flag.lstrip('-')}.log"), "w") as handle:
                handle.write(output)
            lines = [line for line in output.strip().splitlines() if line.strip()]
            tail = lines[-1][:120] if lines else ""
            if result.returncode != 0:
                status = f"FAIL({result.returncode})"
                failed += 1
            elif "FAIL" in tail.upper():
                status = "FAIL"
                failed += 1
        except subprocess.TimeoutExpired:
            status = "TIMEOUT"
            tail = f"超过 {args.timeout}s"
            failed += 1
        elapsed = time.time() - started
        rows.append((group, flag, note, status, f"{elapsed:.1f}s", tail))
        print(f"{status:10} {flag:32} {elapsed:6.1f}s  {tail}")

    report = ["# 全量回归矩阵", "",
              f"- 构建：`{args.app}`",
              f"- 时间：{time.strftime('%Y-%m-%d %H:%M')}",
              "", "| 分组 | 入口 | 说明 | 结果 | 耗时 | 末行输出 |", "|---|---|---|---|---|---|"]
    for group, flag, note, status, elapsed, tail in rows:
        report.append(f"| {group} | `{flag}` | {note} | **{status}** | {elapsed} | {tail} |")
    report.append("")
    report.append(f"共 {len(rows)} 项，失败 {failed} 项。日志在 `build/evidence/regression-logs/`。")
    text = "\n".join(report)
    with open(os.path.join(args.evidence, "regression.md"), "w") as handle:
        handle.write(text)
    print(text)
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
