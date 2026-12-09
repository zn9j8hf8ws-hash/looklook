# P4 OCR 固定样本识别记录

由 `looklook --selftest-ocr Tests/Fixtures/ocr docs/archive/P4_OCR_SAMPLE_RESULTS.md` 生成。
样本为程序生成的白底黑字图（`tools/make-ocr-fixtures.swift`），不含任何用户截图内容。
引擎：Apple Vision `VNRecognizeTextRequest`，`.accurate`，语言 `zh-Hans / zh-Hant / en-US`，`usesLanguageCorrection = true`。

| 样本 | 结果 | 行数 | 耗时(ms) | 期望关键词 |
|---|---|---|---|---|
| zh | PASS | 2 | 342 | 文字识别 / 第二行 |
| en | PASS | 2 | 110 | Hello / LookLook / 2026 |
| mixed | PASS | 2 | 101 | 订单号 / 2026-1204 / 128 |

## zh

```text
文字识别测试
第二行中文内容
```

## en

```text
Hello LookLook
OCR 2026
```

## mixed

```text
订单号 2026-1204
Total ¥128.00
```
