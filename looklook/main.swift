import AppKit

let arguments = CommandLine.arguments
if let index = arguments.firstIndex(of: "--selftest-capture") {
    let outputPath = index + 1 < arguments.count ? arguments[index + 1] : "/tmp/looklook-selftest.png"
    exit(CaptureSelfTest.run(outputPath: outputPath))
}

MainActor.assumeIsolated {
    let application = NSApplication.shared
    let delegate = AppDelegate()
    application.delegate = delegate
    application.setActivationPolicy(.accessory)
    application.run()
}
