import Foundation

// MARK: - 配置模型（P1 只落当前阶段真正用到的字段；P8 再补全，未用字段不提前造）

struct AppSettings: Codable, Equatable {
    var schemaVersion: Int = 9
    var general: GeneralSettings = .init()
    var appearance: AppearanceSettings = .init()
    var toolbar: ToolbarSettings = .init()
    var menuBar: MenuBarSettings = .init()
    var capture: CaptureSettings = .init()
    var output: OutputSettings = .init()
    var recording: RecordingSettings = .init()
    var annotation: AnnotationDefaults = .init()

    init() {}

    /// 老配置文件没有 recording 字段，用 decodeIfPresent 补默认值，避免整份配置被当成损坏
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 7
        general = try container.decodeIfPresent(GeneralSettings.self, forKey: .general) ?? .init()
        appearance = try container.decodeIfPresent(AppearanceSettings.self, forKey: .appearance) ?? .init()
        toolbar = try container.decodeIfPresent(ToolbarSettings.self, forKey: .toolbar) ?? .init()
        menuBar = try container.decodeIfPresent(MenuBarSettings.self, forKey: .menuBar) ?? .init()
        capture = try container.decodeIfPresent(CaptureSettings.self, forKey: .capture) ?? .init()
        output = try container.decodeIfPresent(OutputSettings.self, forKey: .output) ?? .init()
        recording = try container.decodeIfPresent(RecordingSettings.self, forKey: .recording) ?? .init()
        annotation = try container.decodeIfPresent(AnnotationDefaults.self, forKey: .annotation) ?? .init()
    }
}

/// 外观：皮肤、透明与动效。三项「跟随系统 / 始终 / 关闭」的口径一致：
/// system 读系统辅助功能开关，always 强制开，never 强制关。
struct AppearanceSettings: Codable, Equatable {
    /// system / light / dark
    var theme: String = "system"
    /// system / always / never
    var reduceTransparency: String = "system"
    /// system / always / never
    var reduceMotion: String = "system"
    /// 用系统强调色代替内置蓝色（默认关，开了一并影响选区边框与选中态）
    var followSystemAccent: Bool = false
    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        theme = try container.decodeIfPresent(String.self, forKey: .theme) ?? theme
        reduceTransparency = try container.decodeIfPresent(String.self, forKey: .reduceTransparency) ?? reduceTransparency
        reduceMotion = try container.decodeIfPresent(String.self, forKey: .reduceMotion) ?? reduceMotion
        followSystemAccent = try container.decodeIfPresent(Bool.self, forKey: .followSystemAccent) ?? followSystemAccent
    }

    var effectiveTheme: String { ["system", "light", "dark"].contains(theme) ? theme : "system" }
    var effectiveReduceTransparency: String { ["system", "always", "never"].contains(reduceTransparency) ? reduceTransparency : "system" }
    var effectiveReduceMotion: String { ["system", "always", "never"].contains(reduceMotion) ? reduceMotion : "system" }
}

/// 菜单栏图标：只图标（默认）/ 图标 + 文字；两种都带悬停提示。
struct MenuBarSettings: Codable, Equatable {
    var iconStyle: String = "icon"
    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        iconStyle = try container.decodeIfPresent(String.self, forKey: .iconStyle) ?? iconStyle
    }

    var showsTitle: Bool { iconStyle == "iconAndText" }
}

/// 标注的「全局默认值」：只放画笔和箭头两类，其余工具沿用 `AnnotationStyle.default(for:)`。
/// 这是默认值（偏好），不是某次截图里的临时参数——三层状态见 P9 方案 4.4。
struct AnnotationDefaults: Codable, Equatable {
    /// 画笔样式：standard / highlighter / dashed / glow
    var penStyle: String = "standard"
    var penColor: RGBAColor = .red
    var penWidth: Double = 5

    /// 箭头预设：standardRounded / solidRounded / dashedRounded / doubleRounded
    /// 默认 solidRounded = 现状外观（ArrowHead.solid），换成别的会让老用户升级后箭头全变样
    var arrowPreset: String = "solidRounded"
    var arrowColor: RGBAColor = .red
    var arrowWidth: Double = 5

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        penStyle = try container.decodeIfPresent(String.self, forKey: .penStyle) ?? penStyle
        penColor = try container.decodeIfPresent(RGBAColor.self, forKey: .penColor) ?? penColor
        penWidth = try container.decodeIfPresent(Double.self, forKey: .penWidth) ?? penWidth
        arrowPreset = try container.decodeIfPresent(String.self, forKey: .arrowPreset) ?? arrowPreset
        arrowColor = try container.decodeIfPresent(RGBAColor.self, forKey: .arrowColor) ?? arrowColor
        arrowWidth = try container.decodeIfPresent(Double.self, forKey: .arrowWidth) ?? arrowWidth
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
    /// 采集帧率：15 / 30 / 60，默认 30（与改版前行为一致）
    var frameRate: Int = 30
    /// GIF 抽帧帧率：8 / 10 / 12
    var gifFPS: Int = 10
    /// GIF 最大宽度（像素）：480 / 720。1080 会撞 GIFExporter 的内存预算
    var gifMaxWidth: Int = 720
    init() {}

    /// 老配置文件可能缺字段：逐项 decodeIfPresent，缺的走默认值，别整段当成损坏
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        systemAudio = try container.decodeIfPresent(Bool.self, forKey: .systemAudio) ?? systemAudio
        microphone = try container.decodeIfPresent(Bool.self, forKey: .microphone) ?? microphone
        showCursor = try container.decodeIfPresent(Bool.self, forKey: .showCursor) ?? showCursor
        clickHighlight = try container.decodeIfPresent(Bool.self, forKey: .clickHighlight) ?? clickHighlight
        frameRate = try container.decodeIfPresent(Int.self, forKey: .frameRate) ?? frameRate
        gifFPS = try container.decodeIfPresent(Int.self, forKey: .gifFPS) ?? gifFPS
        gifMaxWidth = try container.decodeIfPresent(Int.self, forKey: .gifMaxWidth) ?? gifMaxWidth
    }

    /// 只允许方案里开放的档位，防止手改配置写出 7fps / 1080 宽这种跑不动的值
    var effectiveFrameRate: Int { [15, 30, 60].contains(frameRate) ? frameRate : 30 }
    var effectiveGIFfps: Double { [8, 10, 12].contains(gifFPS) ? Double(gifFPS) : 10 }
    var effectiveGIFWidth: CGFloat { [480, 720].contains(gifMaxWidth) ? CGFloat(gifMaxWidth) : 720 }
}


struct GeneralSettings: Codable, Equatable {
    var launchAtLogin: Bool = false
    var showPermissionWarnings: Bool = true
    init() {}

    /// 老配置文件可能缺字段：逐项 decodeIfPresent，缺的走默认值，别整段当成损坏
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? launchAtLogin
        showPermissionWarnings = try container.decodeIfPresent(Bool.self, forKey: .showPermissionWarnings) ?? showPermissionWarnings
    }
}


struct ToolbarSettings: Codable, Equatable {
    var showSelectionTool: Bool = true
    var iconSize: Double = 28
    /// 玻璃强度 0…1：0 最透、1 最实。0.5 = 当前外观，滑杆默认停在中间。
    var glassIntensity: Double = 0.5
    /// 工具顺序（`ToolbarAction.rawValue`）。空数组 = 出厂顺序；未知 id 解码时忽略。
    var order: [String] = []
    /// 被隐藏的工具（同上）。「更多」不在此列，它永远在。
    var hidden: [String] = []
    /// 二级参数条位置：automatic / below / above
    var styleBarPosition: String = "automatic"
    /// 鼠标悬停在工具按钮上是否显示名称
    var showHoverNames: Bool = true

    // MARK: 玻璃微调（v9）
    //
    // 三个值都对应「设置里 0…100 的滑杆」，100 = 各自上限，初始位置按真实比例落，
    // 不假装停在中间（0.06/0.30 = 20、0.36/0.72 = 50、0.16/0.50 = 32）。
    /// 浅底顶纱基数：0 = 只剩模糊，0.30 = 接近奶白块。默认 0.06 = 定稿外观。
    var toneLightSheen: Double = 0.06
    /// 深底烟熏浓度：越高压得越暗，白图标越立。默认 0.36。
    var toneDarkSmoke: Double = 0.36
    /// 中间调兜底冷白纱上限：0 = 完全不补，0.50 = 明显发白。默认 0.16。
    var toneFloorVeil: Double = 0.16

    /// 越界的存档值直接夹到合法区间，不让绘制层拿到 1.44 这种 alpha
    var effectiveLightSheen: Double { ToolbarSettings.clamp(toneLightSheen, 0, 0.30) }
    var effectiveDarkSmoke: Double { ToolbarSettings.clamp(toneDarkSmoke, 0, 0.72) }
    var effectiveFloorVeil: Double { ToolbarSettings.clamp(toneFloorVeil, 0, 0.50) }

    private static func clamp(_ value: Double, _ lower: Double, _ upper: Double) -> Double {
        guard value.isFinite else { return lower }
        return min(upper, max(lower, value))
    }

    init() {}

    /// 老配置文件可能缺字段：逐项 decodeIfPresent，缺的走默认值，别整段当成损坏
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        showSelectionTool = try container.decodeIfPresent(Bool.self, forKey: .showSelectionTool) ?? showSelectionTool
        iconSize = try container.decodeIfPresent(Double.self, forKey: .iconSize) ?? iconSize
        glassIntensity = try container.decodeIfPresent(Double.self, forKey: .glassIntensity) ?? glassIntensity
        order = try container.decodeIfPresent([String].self, forKey: .order) ?? order
        hidden = try container.decodeIfPresent([String].self, forKey: .hidden) ?? hidden
        styleBarPosition = try container.decodeIfPresent(String.self, forKey: .styleBarPosition) ?? styleBarPosition
        showHoverNames = try container.decodeIfPresent(Bool.self, forKey: .showHoverNames) ?? showHoverNames
        toneLightSheen = try container.decodeIfPresent(Double.self, forKey: .toneLightSheen) ?? toneLightSheen
        toneDarkSmoke = try container.decodeIfPresent(Double.self, forKey: .toneDarkSmoke) ?? toneDarkSmoke
        toneFloorVeil = try container.decodeIfPresent(Double.self, forKey: .toneFloorVeil) ?? toneFloorVeil
    }

    var effectiveStyleBarPosition: String {
        ["automatic", "below", "above"].contains(styleBarPosition) ? styleBarPosition : "automatic"
    }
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
    /// 双击选区完成截图时做什么：copy / save / pin / none。默认复制，与改版前一致
    var afterCaptureAction: String = "copy"
    /// 复制/贴图的同时顺手存一份到默认目录。默认关
    var saveCopyAlongside: Bool = false
    init() {}

    /// 老配置文件可能缺字段：逐项 decodeIfPresent，缺的走默认值，别整段当成损坏
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        dimOutsideSelection = try container.decodeIfPresent(Bool.self, forKey: .dimOutsideSelection) ?? dimOutsideSelection
        dimOpacity = try container.decodeIfPresent(Double.self, forKey: .dimOpacity) ?? dimOpacity
        showAnchors = try container.decodeIfPresent(Bool.self, forKey: .showAnchors) ?? showAnchors
        showSizeHint = try container.decodeIfPresent(Bool.self, forKey: .showSizeHint) ?? showSizeHint
        autoDetectWindow = try container.decodeIfPresent(Bool.self, forKey: .autoDetectWindow) ?? autoDetectWindow
        rememberLastSelection = try container.decodeIfPresent(Bool.self, forKey: .rememberLastSelection) ?? rememberLastSelection
        playSoundOnCopy = try container.decodeIfPresent(Bool.self, forKey: .playSoundOnCopy) ?? playSoundOnCopy
        captureMouseCursor = try container.decodeIfPresent(Bool.self, forKey: .captureMouseCursor) ?? captureMouseCursor
        afterCaptureAction = try container.decodeIfPresent(String.self, forKey: .afterCaptureAction) ?? afterCaptureAction
        saveCopyAlongside = try container.decodeIfPresent(Bool.self, forKey: .saveCopyAlongside) ?? saveCopyAlongside
    }

    /// 只认四个动作，手改配置写成别的值按「复制」处理，不让截图流程走进未知分支
    var effectiveAfterCaptureAction: String {
        ["copy", "save", "pin", "none"].contains(afterCaptureAction) ? afterCaptureAction : "copy"
    }
}


struct OutputSettings: Codable, Equatable {
    var imageFormat: String = "png"
    var namingTemplate: String = NamingTemplate.defaultTemplate
    var jpegQuality: Double = 0.9
    var quickSaveDirectory: String?
    init() {}

    /// 老配置文件可能缺字段：逐项 decodeIfPresent，缺的走默认值，别整段当成损坏
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        imageFormat = try container.decodeIfPresent(String.self, forKey: .imageFormat) ?? imageFormat
        namingTemplate = try container.decodeIfPresent(String.self, forKey: .namingTemplate) ?? namingTemplate
        jpegQuality = try container.decodeIfPresent(Double.self, forKey: .jpegQuality) ?? jpegQuality
        quickSaveDirectory = try container.decodeIfPresent(String.self, forKey: .quickSaveDirectory) ?? quickSaveDirectory
    }
}


// MARK: - 存储

extension Notification.Name {
    /// 设置被改过（设置窗口、菜单栏开关都会走这里），菜单勾选等要跟着刷新
    static let looklookSettingsChanged = Notification.Name("looklook.settingsChanged")
}

final class SettingsStore {

    static let shared = SettingsStore()
    /// 当前配置版本；老文件读进来后按版本补齐字段并升到这个值
    static let currentSchemaVersion = 9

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
            var decoded = try JSONDecoder().decode(AppSettings.self, from: data)
            let original = decoded.schemaVersion
            if original < currentSchemaVersion {
                // 老版本没有的字段由 decodeIfPresent 补默认值，这里只负责把版本号升上来并回写
                decoded.schemaVersion = currentSchemaVersion
                Log.settings.info("settings migrated: v\(original, privacy: .public) -> v\(currentSchemaVersion, privacy: .public)")
            }
            return decoded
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
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .looklookSettingsChanged, object: next)
            }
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
