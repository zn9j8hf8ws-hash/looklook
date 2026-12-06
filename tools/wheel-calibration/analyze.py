"""把滚轮事件（单调时钟 ns）与页面 scrollY 采样对齐，算标定比值。

用法：python3 analyze.py [data/scroll.jsonl] [events.jsonl]
输出：每段滚动的 pts→px 比值、稳态系数、惯性尾巴、宿主分布。
"""
import json
import sys
from collections import Counter

SCROLL = sys.argv[1] if len(sys.argv) > 1 else "data/scroll.jsonl"
EVENTS = sys.argv[2] if len(sys.argv) > 2 else "events.jsonl"

# 时间统一用毫秒（采集器与页面都打 Date.now 毫秒）
BURST_GAP_MS = 250
SETTLE_MS = 600


def points(event):
    """触控板/妙控鼠标是精确滚动（pts 已是点），普通滚轮只有行数（lines）。"""
    if event.get("continuous"):
        return float(event.get("pts", 0))
    return float(event.get("lines", 0)) * 1.0


def load(path):
    rows = []
    try:
        with open(path) as f:
            for line in f:
                line = line.strip()
                if line:
                    rows.append(json.loads(line))
    except FileNotFoundError:
        pass
    return rows


def scroll_samples(rows):
    out = []
    offset = 0
    for rec in rows:
        offset = rec.get("offset", offset)
        for s in rec.get("samples", []):
            out.append((s["t"] + offset, float(s["y"])))
    out.sort(key=lambda r: r[0])
    return out


def y_at(samples, t):
    if not samples:
        return None
    lo, hi = 0, len(samples) - 1
    while lo < hi:
        mid = (lo + hi) // 2
        if samples[mid][0] < t:
            lo = mid + 1
        else:
            hi = mid
    if lo > 0 and abs(samples[lo - 1][0] - t) < abs(samples[lo][0] - t):
        lo -= 1
    return samples[lo][1]


def main():
    events = [e for e in load(EVENTS) if points(e)]
    samples = scroll_samples(load(SCROLL))
    if not events or not samples:
        print(f"事件 {len(events)} 条，页面采样 {len(samples)} 条 —— 数据不足。")
        print("先起 server.py，在页面里滚一段，再跑本脚本。")
        return

    events.sort(key=lambda e: e["t"])
    bursts, cur = [], [events[0]]
    for e in events[1:]:
        if e["t"] - cur[-1]["t"] > BURST_GAP_MS:
            bursts.append(cur)
            cur = [e]
        else:
            cur.append(e)
    bursts.append(cur)

    print(f"事件 {len(events)} 条，分 {len(bursts)} 段；页面采样 {len(samples)} 条\n")
    print(f"{'段':>3} {'时长ms':>7} {'事件':>4} {'Σδ':>8} {'ΔscrollY':>10} {'px/点':>7} {'惯性':>5} {'宿主':>14}")
    ratios = []
    for i, b in enumerate(bursts, 1):
        dur_ms = b[-1]["t"] - b[0]["t"]
        pts = sum(points(e) for e in b)
        y0 = y_at(samples, b[0]["t"])
        y1 = y_at(samples, b[-1]["t"] + SETTLE_MS)
        if y0 is None or y1 is None or abs(pts) < 1:
            continue
        dy = y1 - y0
        ratio = abs(dy / pts)
        momentum = "有" if any(e.get("momentum", 0) for e in b) else "-"
        ratios.append(ratio)
        print(f"{i:>3} {dur_ms:>7.0f} {len(b):>4} {pts:>8.1f} {dy:>10.1f} {ratio:>7.3f} {momentum:>5} {b[0].get('app','?'):>14}")

    if ratios:
        ratios.sort()
        mid = ratios[len(ratios) // 2]
        print(f"\n中位 px/点 = {mid:.3f}   范围 {ratios[0]:.3f}–{ratios[-1]:.3f}   有效段 {len(ratios)}")
        precise = sum(1 for e in events if e.get("continuous"))
        print(f"精确滚动事件 {precise}/{len(events)}；宿主：" + ", ".join(f"{k} {v}" for k, v in Counter(e.get("app", "?") for e in events).items()))


if __name__ == "__main__":
    main()
