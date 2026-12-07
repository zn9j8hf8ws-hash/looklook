import XCTest
@testable import looklook

/// 配置文件的迁移、损坏恢复与原子写：P8 的底线是「升级不丢配置、读坏了不静默覆盖」。
final class SettingsMigrationTests: XCTestCase {

    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("looklook-settings-\(UUID().uuidString)")
            .appendingPathComponent("settings.json")
    }

    private func makeDirectoryURL() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("looklook-settings-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("settings.json")
    }

    /// v3 配置没有 recording 段，读进来要补默认值并把版本升到当前
    func testMigratesOldSchemaAndFillsDefaults() throws {
        let url = makeDirectoryURL()
        let legacy = """
        {"schemaVersion":3,"capture":{"showAnchors":false,"dimOpacity":0.5}}
        """
        try legacy.write(to: url, atomically: true, encoding: .utf8)

        let store = SettingsStore(fileURL: url)
        XCTAssertEqual(store.settings.schemaVersion, SettingsStore.currentSchemaVersion)
        XCTAssertFalse(store.settings.capture.showAnchors, "老配置里改过的值不能丢")
        XCTAssertEqual(store.settings.capture.dimOpacity, 0.5, accuracy: 0.001)
        XCTAssertTrue(store.settings.recording.systemAudio, "新字段走默认值")
    }

    /// 配置读坏：备份成 corrupt-*.json，然后回默认值，不能直接覆盖用户文件
    func testCorruptFileIsBackedUpNotOverwritten() throws {
        let url = makeDirectoryURL()
        try "{ 这不是 json".write(to: url, atomically: true, encoding: .utf8)

        let store = SettingsStore(fileURL: url)
        XCTAssertEqual(store.settings.capture.dimOpacity, 0.35, accuracy: 0.001)

        let names = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
        XCTAssertTrue(names.contains { $0.contains("corrupt-") }, "没留下备份：\(names)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "坏文件应该被移走，不被覆盖")
    }

    /// 原子写：改完再读回来必须一致，且目录里不残留临时文件
    func testUpdatePersistsAtomically() throws {
        let url = makeDirectoryURL()
        let store = SettingsStore(fileURL: url)
        store.update { $0.output.namingTemplate = "shot_{date}" ; $0.capture.showSizeHint = false }

        let reloaded = SettingsStore(fileURL: url).settings
        XCTAssertEqual(reloaded.output.namingTemplate, "shot_{date}")
        XCTAssertFalse(reloaded.capture.showSizeHint)

        let names = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
        XCTAssertEqual(names.filter { $0 != "settings.json" }, [], "残留了临时文件：\(names)")
    }

    /// v5（P8 的完整配置）升级到 v6：老值一个不丢，新字段全走默认
    func testMigratesV5ToV6WithoutLosingValues() throws {
        let url = makeDirectoryURL()
        let legacy = """
        {
          "schemaVersion": 5,
          "general": {"launchAtLogin": false, "showPermissionWarnings": false},
          "toolbar": {"showSelectionTool": false, "iconSize": 32},
          "capture": {"dimOutsideSelection": true, "dimOpacity": 0.42, "showAnchors": false,
                      "showSizeHint": true, "autoDetectWindow": false, "rememberLastSelection": true,
                      "playSoundOnCopy": true, "captureMouseCursor": true},
          "output": {"imageFormat": "jpg", "namingTemplate": "shot_{date}", "jpegQuality": 0.7},
          "recording": {"systemAudio": false, "microphone": true, "showCursor": false, "clickHighlight": false}
        }
        """
        try legacy.write(to: url, atomically: true, encoding: .utf8)

        let store = SettingsStore(fileURL: url)
        let s = store.settings

        XCTAssertEqual(s.schemaVersion, SettingsStore.currentSchemaVersion, "版本号要升上来")
        XCTAssertFalse(s.general.showPermissionWarnings, "老值不能丢")
        XCTAssertEqual(s.toolbar.iconSize, 32, accuracy: 0.001)
        XCTAssertEqual(s.capture.dimOpacity, 0.42, accuracy: 0.001)
        XCTAssertTrue(s.capture.captureMouseCursor)
        XCTAssertEqual(s.output.imageFormat, "jpg")
        XCTAssertEqual(s.output.jpegQuality, 0.7, accuracy: 0.001)

        // v6 新增：全部走默认值
        XCTAssertEqual(s.capture.afterCaptureAction, "copy")
        XCTAssertFalse(s.capture.saveCopyAlongside)
        XCTAssertEqual(s.recording.frameRate, 30)
        XCTAssertEqual(s.recording.gifFPS, 10)
        XCTAssertEqual(s.recording.gifMaxWidth, 720)
        XCTAssertEqual(s.annotation.arrowPreset, "solidRounded", "默认箭头必须等于改版前外观")
        // v7 新增：玻璃强度默认停在 0.5（= 旧外观）
        XCTAssertEqual(s.toolbar.glassIntensity, 0.5, accuracy: 0.001)
        // v8 新增：外观 / 工具条布局 / 菜单栏，全部走默认
        XCTAssertEqual(s.appearance.effectiveTheme, "system")
        XCTAssertEqual(s.appearance.effectiveReduceTransparency, "system")
        XCTAssertEqual(s.toolbar.order, [])
        XCTAssertEqual(s.toolbar.hidden, [])
        XCTAssertEqual(s.toolbar.effectiveStyleBarPosition, "automatic")
        XCTAssertTrue(s.toolbar.showHoverNames)
        XCTAssertEqual(s.menuBar.iconStyle, "icon")
        XCTAssertEqual(s.annotation.penStyle, "standard")
        XCTAssertEqual(s.annotation.penWidth, 5, accuracy: 0.001)
        // v9 新增：玻璃微调三项默认 = 0.4.2 定稿外观，老配置文件必须原样升级
        XCTAssertEqual(s.schemaVersion, 9)
        XCTAssertEqual(s.toolbar.effectiveLightSheen, 0.06, accuracy: 0.001)
        XCTAssertEqual(s.toolbar.effectiveDarkSmoke, 0.36, accuracy: 0.001)
        XCTAssertEqual(s.toolbar.effectiveFloorVeil, 0.16, accuracy: 0.001)
    }

    /// 玻璃微调越界：手改存档写 1.44 这种 alpha（>1 物理不成立）必须夹到上限
    func testGlassToneValuesAreClamped() {
        var settings = AppSettings()
        settings.toolbar.toneLightSheen = 5.0
        settings.toolbar.toneDarkSmoke = 1.44
        settings.toolbar.toneFloorVeil = -0.3
        XCTAssertEqual(settings.toolbar.effectiveLightSheen, 0.30, accuracy: 0.001)
        XCTAssertEqual(settings.toolbar.effectiveDarkSmoke, 0.72, accuracy: 0.001)
        XCTAssertEqual(settings.toolbar.effectiveFloorVeil, 0, accuracy: 0.001)

        settings.toolbar.toneLightSheen = .nan
        XCTAssertEqual(settings.toolbar.effectiveLightSheen, 0, accuracy: 0.001, "NaN 不能传进绘制层")
    }

    /// 手改配置写出非法值：按兜底值处理，不让截图/录屏走进未知分支
    func testInvalidEnumValuesFallBack() {
        var settings = AppSettings()
        settings.capture.afterCaptureAction = "upload"
        settings.recording.frameRate = 7
        settings.recording.gifFPS = 25
        settings.recording.gifMaxWidth = 1080

        XCTAssertEqual(settings.capture.effectiveAfterCaptureAction, "copy")
        XCTAssertEqual(settings.recording.effectiveFrameRate, 30)
        XCTAssertEqual(settings.recording.effectiveGIFfps, 10, accuracy: 0.001)
        XCTAssertEqual(settings.recording.effectiveGIFWidth, 720, accuracy: 0.001)
    }

    /// 新增字段本身要能往返：写盘再读回来不能丢
    func testNewFieldsRoundTrip() throws {
        let url = makeDirectoryURL()
        let store = SettingsStore(fileURL: url)
        store.update {
            $0.capture.afterCaptureAction = "pin"
            $0.capture.saveCopyAlongside = true
            $0.annotation.penStyle = "highlighter"
            $0.annotation.arrowPreset = "doubleRounded"
            $0.annotation.arrowWidth = 12
            $0.recording.frameRate = 60
            $0.recording.gifFPS = 12
            $0.recording.gifMaxWidth = 480
        }
        let reloaded = SettingsStore(fileURL: url).settings
        XCTAssertEqual(reloaded.capture.afterCaptureAction, "pin")
        XCTAssertTrue(reloaded.capture.saveCopyAlongside)
        XCTAssertEqual(reloaded.annotation.penStyle, "highlighter")
        XCTAssertEqual(reloaded.annotation.arrowPreset, "doubleRounded")
        XCTAssertEqual(reloaded.annotation.arrowWidth, 12, accuracy: 0.001)
        XCTAssertEqual(reloaded.recording.frameRate, 60)
        XCTAssertEqual(reloaded.recording.gifFPS, 12)
        XCTAssertEqual(reloaded.recording.gifMaxWidth, 480)
    }
}
