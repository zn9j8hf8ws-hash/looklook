import AppKit

/// 导出时的轻量提示条：一个转圈加一行字，不可交互。
final class ExportHUD: NSPanel {

    private let label = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 220, height: 56),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 4)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        ignoresMouseEvents = true
        animationBehavior = .none

        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.78).cgColor
        root.layer?.cornerRadius = 10
        contentView = root

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.startAnimation(nil)
        spinner.translatesAutoresizingMaskIntoConstraints = false

        label.textColor = .white
        label.font = .systemFont(ofSize: 12)
        label.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(spinner)
        root.addSubview(label)
        NSLayoutConstraint.activate([
            spinner.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            spinner.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            label.leadingAnchor.constraint(equalTo: spinner.trailingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            label.centerYAnchor.constraint(equalTo: root.centerYAnchor),
        ])
    }

    func show(_ text: String) {
        label.stringValue = text
        if let screen = NSScreen.main {
            setFrameOrigin(CGPoint(x: screen.visibleFrame.midX - frame.width / 2,
                                   y: screen.visibleFrame.maxY - frame.height - 80))
        }
        orderFrontRegardless()
    }

    func hide() {
        orderOut(nil)
    }
}
