#!/usr/bin/env python3
"""隐私边界静态检查：OCR 选字与翻译只许沿既定通道流转，任何“内容外泄”的写法直接拦下。

检查项（任一命中即失败，退出码 1）：
  1. 网络调用只许出现在两个翻译客户端里，且只许连三个白名单域名
     （火山 / B站 Index / MyMemory，见 D-27）；其余 OCR 代码出现网络调用一律拦；
  2. 日志不许带选中或译文字符串本体（只许带长度、行数这类计数）；
  3. 翻译入口只能把「选中的文字」交出去，不许把整段识别结果扔进去；
  4. 选字/译文落盘只许走用户显式触发的导出（NSSavePanel），其余写文件一律拦。

用法：python3 scripts/privacy_check.py [--root looklook]
"""

import argparse
import re
import sys
from pathlib import Path

NETWORK_PATTERNS = [
    (r"\bURLSession\b", "网络会话"),
    (r"\bURLRequest\b", "网络请求"),
]

# D-27：翻译改走云接口后，网络能力只许长在两个客户端文件里、只许连这三个域名
NET_ALLOWED_FILES = {
    "RemoteTranslationEngines.swift",
    "VolcTranslateClient.swift",
}
NET_ALLOWED_HOSTS = {
    "translate.volcengineapi.com",
    "index-translate.bilibili.com",
    "api.mymemory.translated.net",
}
URL_LITERAL = re.compile(r"https?://([A-Za-z0-9.\-]+)")

# 允许出现在日志里的量：计数、布尔、耗时、语言名
# 只拦「把变量本身塞进日志」，`\\(text.count` 这种计数是允许的
LOG_FORBIDDEN = re.compile(
    r"Log\.[a-zA-Z]+\.(?:info|debug|error|warning|notice)\([^\n]*?"
    r"\\\((?:selectedText|selectedTextReflowed|allTextReflowed|translationText|translated|source|text)(?=\s*(?:,|\)))"
)

TRANSLATE_CALL = re.compile(r"OCRTranslator\.translate\(([^)]*)\)")

ALLOWED_WRITERS = [
    # 用户点「导出」才会走到；写之前必然弹过 NSSavePanel
    "exportOCRText",
]


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", default="looklook")
    args = parser.parse_args()

    root = Path(args.root)
    if not root.exists():
        print(f"privacy-check: FAIL 找不到源码目录 {root}")
        return 2

    failures = []

    # 1) 网络调用：只放行两个翻译客户端 + 三个白名单域名
    for path in sorted((root / "OCR").rglob("*.swift")):
        text = path.read_text(encoding="utf-8")
        allowed = path.name in NET_ALLOWED_FILES
        if not allowed:
            for pattern, label in NETWORK_PATTERNS:
                for match in re.finditer(pattern, text):
                    line = text[: match.start()].count("\n") + 1
                    failures.append(f"{path}:{line} OCR 代码里出现{label}（{match.group(0)}）")
        for match in URL_LITERAL.finditer(text):
            host = match.group(1)
            line = text[: match.start()].count("\n") + 1
            if not allowed:
                failures.append(f"{path}:{line} 非翻译客户端出现网络地址（{host}）")
            elif host not in NET_ALLOWED_HOSTS:
                failures.append(f"{path}:{line} 连了白名单外的域名（{host}）")

    # 2) 日志带内容本体
    for path in sorted(root.rglob("*.swift")):
        for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            if LOG_FORBIDDEN.search(line):
                failures.append(f"{path}:{number} 日志里带上了文字内容：{line.strip()[:90]}")

    # 3) 翻译入口只许传选中文字
    for path in sorted(root.rglob("*.swift")):
        text = path.read_text(encoding="utf-8")
        for match in TRANSLATE_CALL.finditer(text):
            argument = match.group(1).strip()
            if "allText" in argument:
                line = text[: match.start()].count("\n") + 1
                failures.append(f"{path}:{line} 翻译传了整段文字（{argument}），只许传选中内容")

    # 4) 落盘：OCR 目录里除用户导出外不许写文件
    for path in sorted((root / "OCR").rglob("*.swift")):
        for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            if re.search(r"\.write\(to:|FileHandle\(forWritingTo:", line):
                failures.append(f"{path}:{number} OCR 目录里出现写文件：{line.strip()[:90]}")

    if failures:
        for item in failures:
            print(f"privacy-check: FAIL {item}")
        return 1
    print("privacy-check: PASS 网络只在翻译客户端且只连白名单 / 日志无内容 / 翻译只传选中 / 无隐式落盘")
    return 0


if __name__ == "__main__":
    sys.exit(main())
