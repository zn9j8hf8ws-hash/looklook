import CoreGraphics
import Foundation

/// 标注文档：对象列表 + 选中态 + 撤销栈。
/// 撤销采用「对象数组快照」而不是位图快照：对象是值类型且很小，30+ 步内存可忽略（基线 §4.3）。
final class AnnotationDocument {

    struct Snapshot: Equatable {
        var objects: [AnnotationObject]
        var selectedID: UUID?
    }

    private(set) var canvasSize: CGSize
    private(set) var objects: [AnnotationObject] = []
    private(set) var selectedID: UUID?

    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []
    private let undoLimit: Int

    /// 内容变化通知（用于让覆盖层重绘）。
    var onChange: (() -> Void)?
    /// 选中态变化通知（用于样式面板刷新）。
    var onSelectionChange: (() -> Void)?

    init(canvasSize: CGSize, undoLimit: Int = 50) {
        self.canvasSize = canvasSize
        self.undoLimit = undoLimit
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var undoDepth: Int { undoStack.count }

    func setCanvasSize(_ size: CGSize) {
        canvasSize = size
    }

    /// 丢弃一个对象且不压撤销栈（用于取消正在绘制、或空文字这类不该留痕的操作）。
    func discard(_ id: UUID) {
        guard objects.contains(where: { $0.id == id }) else { return }
        objects.removeAll { $0.id == id }
        if selectedID == id {
            selectedID = nil
            onSelectionChange?()
        }
        onChange?()
    }

    // MARK: - 选中

    func select(_ id: UUID?) {
        guard selectedID != id else { return }
        selectedID = id
        onSelectionChange?()
        onChange?()
    }

    var selectedObject: AnnotationObject? {
        guard let selectedID else { return nil }
        return objects.first { $0.id == selectedID }
    }

    func object(at point: CGPoint, tolerance: CGFloat = 4) -> AnnotationObject? {
        // 后画的在上层，命中测试从后往前
        objects.reversed().first { $0.hitTest(point, tolerance: tolerance) }
    }

    // MARK: - 变更

    /// 在拖拽/连续修改开始前调用一次，避免每帧都压一条撤销记录。
    func beginMutation() {
        pushUndoSnapshot()
    }

    @discardableResult
    func add(_ object: AnnotationObject) -> UUID {
        pushUndoSnapshot()
        objects.append(object)
        selectedID = object.id
        onSelectionChange?()
        onChange?()
        return object.id
    }

    /// 不压栈的原地更新，调用方需自行在交互开始时 `beginMutation()`。
    func update(_ object: AnnotationObject) {
        guard let index = objects.firstIndex(where: { $0.id == object.id }) else { return }
        objects[index] = object
        onChange?()
    }

    func removeSelected() {
        guard let selectedID, objects.contains(where: { $0.id == selectedID }) else { return }
        pushUndoSnapshot()
        objects.removeAll { $0.id == selectedID }
        self.selectedID = nil
        onSelectionChange?()
        onChange?()
    }

    /// 不压栈的删除：调用方负责事务（删编号 + 重排要合成一步撤销）
    func removeSilently(_ id: UUID) {
        guard objects.contains(where: { $0.id == id }) else { return }
        objects.removeAll { $0.id == id }
        if selectedID == id { selectedID = nil; onSelectionChange?() }
        onChange?()
    }

    func remove(_ id: UUID) {
        guard objects.contains(where: { $0.id == id }) else { return }
        pushUndoSnapshot()
        objects.removeAll { $0.id == id }
        if selectedID == id { selectedID = nil; onSelectionChange?() }
        onChange?()
    }

    // MARK: - 撤销 / 重做

    @discardableResult
    func undo() -> Bool {
        guard let snapshot = undoStack.popLast() else { return false }
        redoStack.append(currentSnapshot())
        apply(snapshot)
        return true
    }

    @discardableResult
    func redo() -> Bool {
        guard let snapshot = redoStack.popLast() else { return false }
        undoStack.append(currentSnapshot())
        apply(snapshot)
        return true
    }

    private func pushUndoSnapshot() {
        let snapshot = currentSnapshot()
        if undoStack.last == snapshot { return }
        undoStack.append(snapshot)
        if undoStack.count > undoLimit { undoStack.removeFirst(undoStack.count - undoLimit) }
        redoStack.removeAll()
    }

    private func currentSnapshot() -> Snapshot {
        Snapshot(objects: objects, selectedID: selectedID)
    }

    private func apply(_ snapshot: Snapshot) {
        objects = snapshot.objects
        selectedID = snapshot.selectedID
        onSelectionChange?()
        onChange?()
    }
}
