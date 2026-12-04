import Foundation

// MARK: - 配置模型（P1 只落当前阶段真正用到的字段；P8 再补全，未用字段不提前造）

struct AppSettings: Codable, Equatable {
    var schemaVersion: Int = 4
    var general: GeneralSettings = .init()
    var toolbar: ToolbarSettings = .init()
    var capture: CaptureSettings = .init()
    var output: OutputSettings = .init()
    var recording: RecordingSettings = .init()

    init() {}

    /// 老配置文件没有 recording 字段，用 decodeIfPresent 补默认值，避免整份配置被当成损坏
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 4
        general = try container.decodeIfPresent(GeneralSettings.self, forKey: .general) ?? .init()
        toolbar = try container.decodeIfPresent(ToolbarSettings.self, forKey: .toolbar) ?? .init()
        capture = try container.decodeIfPresent(CaptureSettings.self, forKey: .capture) ?? .init()
        output = try container.decodeIfPresent(OutputSettings.self, forKey: .output) ?? .init()
        recording = try container.decodeIfPresent(RecordingSettings.self, forKey: .recording) ?? .init()
    }
}

struct RecordingSettings: Codable, Equatable {
    /// 系统声音默认开：录屏多半是给人看演示，没声音价值打折
    var systemAudio: Bool = true
    /// 麦克风默认关：涉及隐私，且会和系统声音叠成回声
    var microphone: Bool = false
    var showCursor: Bool = true
    /// 点击高亮需要辅助功能授权；没授权时会自动跳过
    var clickHighlight: Bool = true
}

struct GeneralSettings: Codable, Equatable {
    var launchAtLogin: Bool = false
    var showPermissionWarnings: Bool = true
}

struct ToolbarSettings: Codable, Equatable {
    var showSelectionTool: Bool = true
    var iconSize: Double = 28
}

struct CaptureSettings: Codable, Equatable {
    var dimOutsideSelection: Bool = true
    var dimOpacity: Double = 0.35
    var showAnchors: Bool = true
    var showSizeHint: Bool = true
    var autoDetectWindow: Bool = true
    /// 默认关闭：每次截图都是全新空白选区（用户 2026-12-04 明确要求，覆盖基线 §10.5 的默认 true）
    var rememberLastSelection: Bool = false
    var playSoundOnCopy: Bool = false
    var captureMouseCursor: Bool = false
}

struct OutputSettings: Codable, Equatable {
    var imageFormat: String = "png"
    var namingTemplate: String = NamingTemplate.defaultTemplate
    var jpegQuality: Double = 0.9
    var quickSaveDirectory: String?
}

// MARK: - 存储

final class SettingsStore {

    static let shared = SettingsStore()

    private let fileURL: URL
    private let queue = DispatchQueue(label: "com.looklook.settings")
    private(set) var settings: AppSettings

    init(fileURL: URL? = nil) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let directory = base.appendingPathComponent("looklook", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.fileURL = fileURL ?? directory.appendingPathComponent("settings.json")
        self.settings = SettingsStore.load(from: self.fileURL)
    }

    private static func load(from url: URL) -> AppSettings {
        guard let data = try? Data(contentsOf: url) else { return AppSettings() }
        do {
            return try JSONDecoder().decode(AppSettings.self, from: data)
        } catch {
            // 配置损坏：备份原文件后回退默认值，不静默覆盖（基线 §10.4）
            let backup = url.deletingPathExtension()
                .appendingPathExtension("corrupt-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: url, to: backup)
            Log.settings.error("settings decode failed, backed up to \(backup.lastPathComponent, privacy: .public)")
            return AppSettings()
        }
    }

    func update(_ mutate: (inout AppSettings) -> Void) {
        queue.sync {
            var next = settings
            mutate(&next)
            guard next != settings else { return }
            settings = next
            save(next)
        }
    }

    private func save(_ value: AppSettings) {
        do {
            let data = try JSONEncoder().encode(value)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            Log.settings.error("settings save failed: \(String(describing: error), privacy: .public)")
        }
    }
}
