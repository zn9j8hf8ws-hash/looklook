import CoreGraphics

/// 文字层什么时候接管鼠标——整块 OCR 交互只有这一条规则。
///
/// 用户 2.txt：默认就能选字，但标注工具一激活、或者用户想拖框/移选区时，文字层必须让位。
/// 判定放在这里而不是散在视图里，是为了能单测：命中、光标、右键菜单三处都用同一份答案。
enum OCRHitPolicy {

    /// 行的纵向容差（归一化）：字框本身常常偏紧，点在线边半个字高内也算这一行
    static let verticalPadding: CGFloat = 0.006

    static func acceptsMouse(lineBoxes: [CGRect],
                             normalizedPoint point: CGPoint,
                             textLayerActive: Bool,
                             optionDown: Bool) -> Bool {
        guard textLayerActive, !optionDown else { return false }
        return lineBoxes.contains { box in
            box.insetBy(dx: -verticalPadding, dy: -verticalPadding).contains(point)
        }
    }
}
