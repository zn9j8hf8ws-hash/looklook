"""LookLook P3-C 前置实验：滚轮先验 + 整重叠区逐行验证（Snapzy 机制）离线 A/B。

素材：Tests/Fixtures/scroll/renders/*.png（真实浏览器渲染长图）。
做法：按固定视口高度切帧，帧序列的真实位移已知；同时模拟"滚轮事件给了一个
不完全准的预期位移"（倍率误差、惯性超冲、平滑滚动滞后），比较三种策略：
  S0 只用图像（LookLook 现状机制，用整幅灰度差最小取 argmax 近似）
  S1 只用滚轮预期（不做图像验证）
  S2 整重叠区逐行验证扫一遍，取"被验证且最接近预期"的那个位移
指标：单步位移误差、拒判次数、端到端拼接高度误差、内容是否重复。
"""
import sys
import numpy as np
from PIL import Image

Image.MAX_IMAGE_PIXELS = None

RENDERS = "/Users/liu/Documents/looklook/Tests/Fixtures/scroll/renders"

# Snapzy ScrollingCaptureOffsetVerifier 的参数（原样照搬，便于对照）
MAX_SAMPLE_DIFF = 24
MIN_MATCH_SAMPLE_FRACTION = 0.8
MIN_OVERLAP_ROWS = 16
BACKGROUND_ROW_SPREAD = 12
MIN_INFORMATIVE_ROWS = 4
MIN_MATCH_ROW_FRACTION = 0.5
ROW_SAMPLES = 160
COLUMN_SAMPLES = 64


def luma(path):
    im = Image.open(path).convert("L")
    return np.asarray(im, dtype=np.int16)


def plan(page, prev_frame, header=0, footer=0):
    """与 Snapzy 的 Plan 同义：逐行挑出"有对比度"的列，并排掉固定栏。"""
    h, w = page.shape
    top, bottom = header, h - footer
    rows = []
    row_step = max(1, (bottom - top) // ROW_SAMPLES)
    col_step = max(1, w // COLUMN_SAMPLES)
    for y in range(top, bottom, row_step):
        cols, vals = [], []
        unchanged = 0
        for x in range(0, w - 1, col_step):
            v = page[y, x]
            nxt = page[y, min(w - 1, x + col_step)]
            if abs(int(v) - int(nxt)) < BACKGROUND_ROW_SPREAD:
                continue
            cols.append(x)
            vals.append(int(v))
            if abs(int(v) - int(page[y, x])) <= 6:  # 同位置未变化计数用不到，占位
                pass
        if len(cols) < 3:
            continue
        # 固定栏判定：整行在当前帧里没动
        stayed = sum(1 for x, v in zip(cols, vals) if abs(v - int(page[y, x])) <= 6)
        rows.append((y, np.array(cols), np.array(vals)))
    return rows


def verified_runs(page, prev_pos, cur_pos, view_h, expect, ratio_tol=14):
    """扫描 1..(view_h-16) 的位移，返回被整重叠区验证通过的连续段中心。"""
    cur = page[cur_pos:cur_pos + view_h]
    W = page.shape[1]
    rows = []
    row_step = max(1, view_h // ROW_SAMPLES)
    col_step = max(1, W // COLUMN_SAMPLES)
    for y in range(0, view_h, row_step):
        cols = np.arange(0, W - 1, col_step)
        v = cur[y, cols].astype(np.int32)
        right = cur[y, np.minimum(W - 1, cols + col_step)].astype(np.int32)
        mask = np.abs(v - right) >= BACKGROUND_ROW_SPREAD
        if mask.sum() < 3:
            continue
        rows.append((y, cols[mask], v[mask]))

    verified = []
    max_off = view_h - MIN_OVERLAP_ROWS
    for off in range(1, max_off):
        inf = 0
        matched = 0
        for y, cols, vals in rows:
            if y + off >= view_h:
                continue
            # 当前帧第 y 行，应当等于上一帧第 y+off 行
            inf += 1
            target = page[prev_pos + y + off, cols]
            agree = np.abs(vals - target.astype(np.int32)) <= MAX_SAMPLE_DIFF
            if agree.mean() >= MIN_MATCH_SAMPLE_FRACTION:
                matched += 1
        if inf >= MIN_INFORMATIVE_ROWS and matched / inf >= MIN_MATCH_ROW_FRACTION:
            verified.append(off)
    if not verified:
        return []
    runs = []
    for off in verified:
        if runs and off - runs[-1][-1] <= 2:
            runs[-1].append(off)
        else:
            runs.append([off])
    return [r[len(r) // 2] for r in runs]


def pick(centers, expect):
    """Snapzy 的取舍：只有一个被验证的位移就直接用（图像是权威），
    出现多个被验证的位移才用滚轮预期在它们之间挑。"""
    if not centers:
        return None
    if len(centers) == 1:
        return centers[0]
    tol = max(16, int(expect * 0.15))
    near = [c for c in centers if abs(c - expect) <= tol]
    if near:
        return min(near, key=lambda c: abs(c - expect))
    return None


def run(page_name, steps, expect_ratio=1.0, inertia_every=0, view_h=982, verbose=False):
    page = luma(f"{RENDERS}/{page_name}.png")
    pos = 0
    truth, est_s2, expect_list, s0_list, centers_log = [], [], [], [], []
    for i, d in enumerate(steps):
        if pos + view_h + d >= page.shape[0]:
            break
        expect = int(round(d * expect_ratio))
        if inertia_every and i % inertia_every == 1:
            expect = int(round(d * 1.6))
        centers = verified_runs(page, pos, pos + d, view_h, expect)
        centers_log.append(centers)
        pick_s2 = pick(centers, expect)
        # S0：用"整幅灰度差最小"的 argmax 近似现有的打分式匹配
        prev = page[pos:pos + view_h].astype(np.int32)
        best, best_off = None, None
        lo = max(1, d - 60)
        hi = min(view_h - 16, d + 60)
        for off in range(lo, hi):
            diff = np.abs(page[pos:pos + view_h - off] - page[pos + off:pos + view_h]).mean()
            if best is None or diff < best:
                best, best_off = diff, off
        s0_list.append(best_off)
        est_s2.append(pick_s2)
        expect_list.append(expect)
        truth.append(d)
        pos += d
        if verbose:
            print(f"  step {i}: truth={d} expect={expect} centers={centers[:6]} s2={pick_s2} s0={best_off}")
    truth = np.array(truth)
    exp = np.array(expect_list)
    decided = [(t, v) for t, v in zip(truth, est_s2) if v is not None]
    err_decided = np.mean([abs(t - v) for t, v in decided]) if decided else float("nan")
    height_s2 = sum(v for v in est_s2 if v is not None)
    print(f"\n[{page_name}] ratio={expect_ratio} inertia={inertia_every} steps={len(truth)}")
    print(f"  S1 只用滚轮 : 高度误差 {abs(exp.sum()-truth.sum())/truth.sum()*100:5.1f}%  （步误差 {np.abs(exp-truth).mean():.1f} px）")
    print(f"  S2 验证+先验: 已判 {len(decided)}/{len(truth)}，已判步误差 {err_decided:5.1f} px，拒判 {sum(v is None for v in est_s2)} 次，多解步 {sum(1 for c in centers_log if len(c) > 1)} 次，高度误差 {abs(height_s2-truth.sum())/truth.sum()*100:5.1f}%")
    return truth, exp, est_s2


if __name__ == "__main__":
    steps = [282, 34, 12, 96, 282, 5, 210, 60, 140, 30, 80, 282, 282, 120, 90, 282]
    for name in ["translucent-nav-full", "card-list-full"]:
        for ratio in (1.0, 0.8, 1.3):
            run(name, steps, expect_ratio=ratio)
        run(name, steps, expect_ratio=1.0, inertia_every=2)
