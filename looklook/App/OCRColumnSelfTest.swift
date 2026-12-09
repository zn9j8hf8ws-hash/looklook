import AppKit

/// `--selftest-ocr-column`：OCR 选字的列裁剪（K-14）。
///
/// 不抓屏、不跑 Vision：用手工构造的 `OCRResult` 复现真机那张采购单的几何与**乱序**——
/// Vision 返回的行顺序不是阅读顺序，`办公椅B2` 会排在 `规格型号` 表头前面，
/// 于是“线性字符区间”会把邻列的字一起圈进去。这个自检就是钉住这件事不再复发。
@MainActor
enum OCRColumnSelfTest {

    static func run() -> Int32 {
        var failures: [String] = []
        func check(_ condition: Bool, _ message: String) {
            if !condition { failures.append(message) }
            print("\(condition ? "PASS" : "FAIL"): \(message)")
        }

        let model = OCRSelectionModel(result: fixture())

        // 1. 列切出来了吗：产品名称 | (品牌+规格) | 单价 | 数量
        check(model.columns.count >= 3, "列聚类应切出 ≥3 列，实际 \(model.columns.count) 列 \(model.columns)")

        let anchor = index(of: "规格型号", in: model)
        let bottom = index(of: "面高420", in: model)
        check(anchor != nil && bottom != nil, "样本里应找得到锚点行与末行")
        guard let anchor, let bottom else { return 1 }

        // 2. 竖向拖：只在本列，邻列的 品牌 / 办公椅B2 不能被带进来
        let column = model.selectionColumn(anchor: anchor, from: CGPoint(x: 0.34, y: 0.786),
                                          to: CGPoint(x: 0.47, y: 0.43))
        check(column != nil, "竖向拖动应判定出列")
        let range = model.selectedRange(anchor: anchor, current: bottom)
        let text = model.text(in: range, column: column)
        let selectedLines = text.components(separatedBy: "\n")
        // 注意：规格单元格自己的正文里就有「品名：办公椅B2」，所以只能按“整行”判，不能按子串判
        check(!selectedLines.contains("办公椅B2"), "竖向选规格列时不该夹进产品名称列的「办公椅B2」")
        check(!selectedLines.contains { $0.hasPrefix("品牌") }, "竖向选规格列时不该夹进「品牌」表头")
        check(text.contains("规格型号"), "本列表头应被选中")
        check(text.contains("材质简述"), "本列正文应被选中")

        // 3. 高亮矩形：一行一段，且都在本列范围内
        let rects = model.rects(in: range, column: column)
        check(!rects.isEmpty, "高亮矩形不该为空")
        let columnBox = model.columns[column ?? 0]
        check(rects.allSatisfy { $0.midX >= columnBox.lowerBound - 0.02 && $0.midX <= columnBox.upperBound + 0.02 },
              "高亮矩形应落在本列 x 范围内")

        // 4. 横向拖：同一行的两列，不该裁列，整行都该选中
        let price = index(of: "单价", in: model, last: true)
        if let price {
            let horizontal = model.selectionColumn(anchor: anchor, from: CGPoint(x: 0.34, y: 0.786),
                                                   to: CGPoint(x: 0.64, y: 0.786))
            check(horizontal == nil, "横向拖动不应按列裁剪")
            let rowText = model.text(in: model.selectedRange(anchor: anchor, current: price), column: horizontal)
            check(rowText.contains("单价"), "横向拖动应能选到右侧列，实际：\(rowText.replacingOccurrences(of: "\n", with: "⏎"))")
        } else {
            failures.append("样本里没有单价行")
        }

        // 5. 列内软换行：折行要拼回一句，不能留硬换行
        let wrapA = index(of: "品名：办公椅B2", in: model)
        let wrapB = index(of: "m）：高背", in: model, last: true)
        if let wrapA, let wrapB {
            let wrapColumn = model.column(of: wrapA) >= 0 ? model.column(of: wrapA) : nil
            let joined = model.reflowedText(in: model.selectedRange(anchor: wrapA, current: wrapB),
                                            column: wrapColumn)
            check(!joined.contains("\n"), "列内折行应拼成一句，实际：\(joined)")
        } else {
            failures.append("样本里缺折行两行")
        }

        // 6. 分段：同列里被容器折出来的行合成一段，中间有大间距就断段
        let midLine = index(of: "采购人可选", in: model, last: true)
        if let midLine {
            let oneParagraph = model.paragraphs(in: model.selectedRange(anchor: anchor, current: midLine),
                                               column: model.column(of: anchor))
            check(oneParagraph.count == 1, "列内折行应合成 1 段，实际 \(oneParagraph.count) 段")
        }
        let twoParagraphs = model.paragraphs(in: model.selectedRange(anchor: anchor, current: bottom),
                                            column: model.column(of: anchor))
        check(twoParagraphs.count == 2, "中间留大间距时应断成 2 段，实际 \(twoParagraphs.count) 段")

        // 7. 单列文本不能被切碎（普通段落回归）
        let paragraph = OCRSelectionModel(result: singleColumnFixture())
        check(paragraph.columns.count == 1, "单列段落应只有 1 个列带，实际 \(paragraph.columns.count)")
        check(paragraph.selectionColumn(anchor: 0, from: CGPoint(x: 0.1, y: 0.7),
                                        to: CGPoint(x: 0.1, y: 0.62)) == nil,
              "单列段落不该触发列裁剪")

        print(failures.isEmpty ? "ocr-column-selftest: PASS" : "ocr-column-selftest: FAIL")
        return failures.isEmpty ? 0 : 1
    }

    // MARK: - 样本

    /// 行首/行尾字符的序号：拖选测试要能指到“这一行的最后一个字”
    private static func index(of prefix: String, in model: OCRSelectionModel, last: Bool = false) -> Int? {
        var found: Int?
        for (index, item) in model.chars.enumerated() where item.character != "\n" {
            if model.lineText(at: item.lineIndex)?.hasPrefix(prefix) == true {
                found = index
                if !last { return index }
            }
        }
        return found
    }

    /// 一列文字：给定行，按行框均分逐字框（只用于自检样本，不参与产品逻辑）
    private static func line(_ text: String, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat,
                             confidence: Float = 0.9) -> OCRLine {
        let count = max(text.count, 1)
        let step = width / CGFloat(count)
        let boxes = (0..<count).map { offset in
            CGRect(x: x + step * CGFloat(offset), y: y, width: step, height: height)
        }
        return OCRLine(text: text, confidence: confidence,
                       boundingBox: CGRect(x: x, y: y, width: width, height: height),
                       charBoxes: boxes)
    }

    /// 复现采购单：列位、行序都按真机 Vision 的输出形态（乱序）
    private static func fixture() -> OCRResult {
        let h: CGFloat = 0.028
        let lines: [OCRLine] = [
            // 顶部与左侧产品名称列
            line("产品名称", x: 0.11, y: 0.80, width: 0.08, height: h),
            line("办公椅B2", x: 0.075, y: 0.52, width: 0.07, height: h),
            line("品牌", x: 0.228, y: 0.786, width: 0.036, height: h),
            // 规格列
            line("规格型号/配置", x: 0.34, y: 0.786, width: 0.13, height: h),
            line("品名：办公椅B2：规格（单位mm）", x: 0.27, y: 0.740, width: 0.20, height: h),
            line("m）：高背（规格≥640*690*1050）", x: 0.27, y: 0.712, width: 0.20, height: h),
            line("；材质简述：软体；功能结构（", x: 0.27, y: 0.684, width: 0.20, height: h),
            line("采购人可选）：前置式机构；", x: 0.27, y: 0.656, width: 0.20, height: h),
            line("面高420mm；颜色可选。", x: 0.27, y: 0.430, width: 0.20, height: h),
            // 右侧列
            line("单价（元）", x: 0.602, y: 0.786, width: 0.083, height: h),
            line("800", x: 0.632, y: 0.524, width: 0.026, height: h),
            line("数量", x: 0.884, y: 0.786, width: 0.048, height: h)
        ]
        return OCRResult(text: lines.map(\.text).joined(separator: "\n"), lines: lines,
                         languages: ["zh-Hans"], duration: 0, imageSize: CGSize(width: 1000, height: 1000))
    }

    private static func singleColumnFixture() -> OCRResult {
        let h: CGFloat = 0.03
        let lines: [OCRLine] = [
            line("这是一段普通的说明文字，", x: 0.1, y: 0.70, width: 0.8, height: h),
            line("没有表格也没有第二列，", x: 0.1, y: 0.66, width: 0.8, height: h),
            line("拖选时应该维持原来的线性行为。", x: 0.1, y: 0.62, width: 0.8, height: h)
        ]
        return OCRResult(text: lines.map(\.text).joined(separator: "\n"), lines: lines,
                         languages: ["zh-Hans"], duration: 0, imageSize: CGSize(width: 1000, height: 1000))
    }
}
