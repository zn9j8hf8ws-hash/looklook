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
}
