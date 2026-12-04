import AppKit
import KeyboardShortcuts

let arguments = CommandLine.arguments
if let index = arguments.firstIndex(of: "--selftest-capture") {
    let outputPath = index + 1 < arguments.count ? arguments[index + 1] : "/tmp/looklook-selftest.png"
    exit(CaptureSelfTest.run(outputPath: outputPath))
}

if arguments.contains("--print-shortcut") {
    MainActor.assumeIsolated {
        HotkeyCenter.migrateLegacyShortcutIfNeeded()
        let shortcut = KeyboardShortcuts.getShortcut(for: KeyboardShortcuts.Name.capture)
        print("shortcut: \(shortcut?.description ?? "none")")
    }
    exit(0)
}

MainActor.assumeIsolated {
    let application = NSApplication.shared
    let delegate = AppDelegate()
    application.delegate = delegate
    application.setActivationPolicy(.accessory)
    application.run()
}
