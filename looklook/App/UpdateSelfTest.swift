import AppKit
import Foundation

/// `--selftest-update`：更新器的纯逻辑、校验链拦截、安装脚本的成功与回滚分支。
/// 不联网、不动真实安装目录：所有中间文件都在临时目录里，跑完删掉。
@MainActor
enum UpdateSelfTest {

    static func run(directory: String) async -> Int32 {
        let outDir = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        var lines: [String] = ["# 更新自检", ""]
        var passed = 0
        var failed = 0

        func check(_ name: String, _ condition: Bool, detail: String = "") {
            if condition {
                passed += 1
                lines.append("- PASS \(name)")
            } else {
                failed += 1
                lines.append("- FAIL \(name)\(detail.isEmpty ? "" : "（\(detail)）")")
            }
        }

        // 1. 版本号规范化与比较
        check("规范化 v 前缀", UpdateChecker.normalizedVersion("v0.4.5") == "0.4.5")
        check("规范化大写 V 与预发布后缀", UpdateChecker.normalizedVersion("V1.0.2-beta.1") == "1.0.2")
        check("规范化无前缀", UpdateChecker.normalizedVersion("0.4.5") == "0.4.5")
        check("数字段比较 1.0.10 > 1.0.9", UpdateChecker.compareVersions("1.0.10", "1.0.9") > 0)
        check("缺失段按 0：1.0 == 1.0.0", UpdateChecker.compareVersions("1.0", "1.0.0") == 0)
        check("0.4.5 > 0.4.4", UpdateChecker.compareVersions("0.4.5", "0.4.4") > 0)
        check("0.4.4 == 0.4.4", UpdateChecker.compareVersions("0.4.4", "0.4.4") == 0)

        // 2. 7 天节流判定
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        check("从未检查 → 到期", UpdateChecker.isCheckDue(lastCheckAt: nil, now: now))
        check("6 天前 → 未到期", !UpdateChecker.isCheckDue(lastCheckAt: now.addingTimeInterval(-6 * 86400), now: now))
        check("7 天前 → 到期", UpdateChecker.isCheckDue(lastCheckAt: now.addingTimeInterval(-7 * 86400), now: now))

        // 3. Release JSON 解析与选包
        let sample: [String: Any] = [
            "tag_name": "v0.4.5",
            "name": "looklook 0.4.5：应用内自动更新",
            "body": "## 新功能\n- **自动检查更新**\n- `真实进度`",
            "html_url": "https://github.com/zn9j8hf8ws-hash/looklook/releases/tag/v0.4.5",
            "draft": false,
            "prerelease": false,
            "assets": [
                ["name": "looklook-0.4.5-evidence.zip", "browser_download_url": "https://example.com/e.zip", "digest": "sha256:eee"],
                ["name": "looklook-0.4.5.dmg", "browser_download_url": "https://example.com/a.dmg"],
                ["name": "looklook-0.4.5-source.zip", "browser_download_url": "https://example.com/s.zip"],
                ["name": "looklook-0.4.5.zip", "browser_download_url": "https://example.com/looklook-0.4.5.zip", "digest": "sha256:abc"]
            ]
        ]
        let sampleData = (try? JSONSerialization.data(withJSONObject: sample)) ?? Data()
        var decoded: UpdateRelease?
        var decodeError: Error?
        do { decoded = try UpdateChecker.decodeRelease(sampleData) } catch { decodeError = error }
        check("解析 Release", decodeError == nil && decoded?.version == "0.4.5", detail: "\(String(describing: decodeError))")
        check("资源选中 looklook-0.4.5.zip", decoded?.assetName == "looklook-0.4.5.zip", detail: decoded?.assetName ?? "nil")
        check("digest 保留", decoded?.digest == "sha256:abc")
        check("下载地址正确", decoded?.downloadURL?.absoluteString == "https://example.com/looklook-0.4.5.zip")

        var draft = sample
        draft["draft"] = true
        let draftData = (try? JSONSerialization.data(withJSONObject: draft)) ?? Data()
        let draftSkipped: Bool
        do { draftSkipped = try UpdateChecker.decodeRelease(draftData) == nil } catch { draftSkipped = false }
        check("跳过 draft", draftSkipped)
        var pre = sample
        pre["prerelease"] = true
        let preData = (try? JSONSerialization.data(withJSONObject: pre)) ?? Data()
        let preSkipped: Bool
        do { preSkipped = try UpdateChecker.decodeRelease(preData) == nil } catch { preSkipped = false }
        check("跳过 prerelease", preSkipped)

        var invalidJSON = false
        do { _ = try UpdateChecker.decodeRelease(Data("not json".utf8)) } catch UpdateChecker.CheckError.invalidData {
            invalidJSON = true
        } catch {}
        check("坏 JSON 报无法读取", invalidJSON)

        let fallbackAssets: [[String: Any]] = [
            ["name": "foo-source.zip", "browser_download_url": "https://example.com/1.zip"],
            ["name": "LookLook-9.9.9.ZIP", "browser_download_url": "https://example.com/2.zip"],
            ["name": "extra.zip", "browser_download_url": "https://example.com/3.zip"]
        ]
        check("大小写不敏感 + looklook 前缀兜底",
              UpdateChecker.pickAsset(in: fallbackAssets, version: "0.4.5")?.name == "LookLook-9.9.9.ZIP")
        let lastResort: [[String: Any]] = [
            ["name": "app-release.zip", "browser_download_url": "https://example.com/4.zip"]
        ]
        check("最后兜底第一个非源码 zip",
              UpdateChecker.pickAsset(in: lastResort, version: "0.4.5")?.name == "app-release.zip")

        // 4. 更新说明文本处理
        let raw = "## 新功能\n- **自动更新**：`下载` [说明](https://example.com)\n\n\n* 第二项"
        let cleaned = UpdateChecker.cleanMarkdown(raw)
        check("去标题井号/加粗/反引号", !cleaned.contains("#") && !cleaned.contains("**") && !cleaned.contains("`"))
        check("链接只留文字", cleaned.contains("说明") && !cleaned.contains("https://"))
        check("列表转圆点", cleaned.contains("• 自动更新：下载 说明") && cleaned.contains("• 第二项"), detail: cleaned)
        check("空行压缩", cleaned == "新功能\n• 自动更新：下载 说明\n\n• 第二项", detail: cleaned)
        let popup = UpdateChecker.popupBody(for: String(repeating: "字", count: 700))
        check("弹窗 600 字截断", popup.hasPrefix(String(repeating: "字", count: 600) + "…"))
        check("弹窗带引导语", popup.contains("可在 设置 → 关于 → 软件更新 中下载并更新。"))
        let manyLines = (1...12).map { "第\($0)行" }.joined(separator: "\n")
        let cardText = UpdateChecker.cardBody(for: manyLines)
        check("卡片最多 8 行 + 省略号", cardText.components(separatedBy: "\n").count == 9 && cardText.hasSuffix("\n…"), detail: cardText)

        // 5. 错误文案映射
        check("断网映射固定文案", UpdateChecker.checkFailureMessage(for: URLError(.notConnectedToInternet)) == UpdateChecker.networkFailureMessage)
        check("超时映射固定文案", UpdateChecker.checkFailureMessage(for: URLError(.timedOut)) == UpdateChecker.networkFailureMessage)
        check("DNS 失败映射固定文案", UpdateChecker.checkFailureMessage(for: URLError(.cannotFindHost)) == UpdateChecker.networkFailureMessage)
        check("HTTP 非 200 文案", UpdateChecker.checkFailureMessage(for: UpdateChecker.CheckError.http(403)) == "检查更新失败：GitHub 返回错误（HTTP 403）。")
        check("解析失败文案", UpdateChecker.checkFailureMessage(for: UpdateChecker.CheckError.invalidData) == "检查更新失败：无法读取 GitHub 返回的数据。")
        check("下载网络错误固定文案", UpdateChecker.downloadFailureMessage(for: URLError(.networkConnectionLost)) == UpdateChecker.networkFailureMessage)

        // 6. 安装前拦截
        check("有钉图窗口拦截更新", UpdateChecker.installBlockMessage(pinCount: 1) == "当前有钉图窗口开着，请先关闭钉图后再更新。")
        check("无钉图可更新", UpdateChecker.installBlockMessage(pinCount: 0) == nil)
        check("父目录不可写拦截",
              UpdateChecker.installBlockMessage(pinCount: 0, parentWritable: false)?.contains("没有权限替换") == true)

        // 7. 校验链（临时目录，不碰真实应用）
        let root = URL(fileURLWithPath: "/tmp/looklook-update-selftest-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            killProcesses(matching: root.path)
            try? FileManager.default.removeItem(at: root)
        }

        func fakeRelease(version: String, digest: String? = nil) -> UpdateRelease {
            UpdateRelease(version: version, name: "test", body: "", htmlURL: nil,
                          downloadURL: URL(string: "https://example.com/x.zip"), assetName: "looklook-\(version).zip", digest: digest)
        }

        func makeFakeApp(at url: URL, bundleID: String, version: String, body: String = "#!/bin/sh\nexit 0\n") throws {
            let fm = FileManager.default
            try fm.createDirectory(at: url.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
            let plist: [String: Any] = [
                "CFBundleIdentifier": bundleID,
                "CFBundleShortVersionString": version,
                "CFBundleExecutable": "looklook",
                "CFBundlePackageType": "APPL"
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: url.appendingPathComponent("Contents/Info.plist"))
            let exec = url.appendingPathComponent("Contents/MacOS/looklook")
            try body.write(to: exec, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exec.path)
        }

        func zipApp(_ appURL: URL, to zipURL: URL) -> Bool {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            process.currentDirectoryURL = appURL.deletingLastPathComponent()
            process.arguments = ["-c", "-k", "--keepParent", appURL.lastPathComponent, zipURL.path]
            process.standardOutput = Pipe()
            process.standardError = Pipe()
            do { try process.run() } catch { return false }
            process.waitUntilExit()
            return process.terminationStatus == 0
        }

        func stageError(zip: URL, session: String, check: UpdateChecker.StageCheck) -> String? {
            do {
                _ = try UpdateChecker.validateAndStage(zipURL: zip, sessionDir: root.appendingPathComponent(session), check: check)
                return nil
            } catch {
                return error.localizedDescription
            }
        }

        // 7.1 非 zip
        let garbage = root.appendingPathComponent("garbage.zip")
        try? Data("not a zip".utf8).write(to: garbage)
        check("非 zip 拦截",
              stageError(zip: garbage, session: "s-garbage", check: .downloaded(fakeRelease(version: "0.4.5"))) == "下载的安装包无法解压或格式不正确。")

        // 7.2 Bundle ID 不对
        let wrongIDApp = root.appendingPathComponent("WrongID/looklook.app")
        try? makeFakeApp(at: wrongIDApp, bundleID: "com.example.fake", version: "0.4.5")
        let wrongIDZip = root.appendingPathComponent("wrong-id.zip")
        _ = zipApp(wrongIDApp, to: wrongIDZip)
        check("Bundle ID 不对拦截",
              stageError(zip: wrongIDZip, session: "s-wrongid", check: .downloaded(fakeRelease(version: "0.4.5"))) == "安装包不是有效的 looklook 应用。")

        // 7.3 版本不一致（下载）
        let oldApp = root.appendingPathComponent("OldApp/looklook.app")
        try? makeFakeApp(at: oldApp, bundleID: UpdateChecker.bundleID, version: "0.4.4")
        let oldZip = root.appendingPathComponent("old.zip")
        _ = zipApp(oldApp, to: oldZip)
        check("下载包版本不一致拦截",
              stageError(zip: oldZip, session: "s-mismatch", check: .downloaded(fakeRelease(version: "0.4.5"))) == "安装包版本（0.4.4）与更新信息（0.4.5）不一致。")

        // 7.4 本地选择包不比当前新
        check("本地包不更新拦截",
              stageError(zip: oldZip, session: "s-local-old", check: .local(currentVersion: "0.4.5")) == "所选安装包不是比当前版本更新的 looklook 安装包。")

        // 7.5 SHA-256 不一致
        let newFakeApp = root.appendingPathComponent("NewFake/looklook.app")
        try? makeFakeApp(at: newFakeApp, bundleID: UpdateChecker.bundleID, version: "0.4.5")
        let newFakeZip = root.appendingPathComponent("new-fake.zip")
        _ = zipApp(newFakeApp, to: newFakeZip)
        let wrongDigest = "sha256:" + String(repeating: "0", count: 64)
        check("SHA-256 不一致拦截",
              stageError(zip: newFakeZip, session: "s-digest", check: .downloaded(fakeRelease(version: "0.4.5", digest: wrongDigest))) == "下载的安装包校验失败，请重试。")

        // 7.6 未签名应用 → 签名校验拦截
        check("签名校验拦截",
              stageError(zip: newFakeZip, session: "s-sign", check: .downloaded(fakeRelease(version: "0.4.5"))) == "安装包签名校验失败，已取消更新。")

        // 7.7 真实构建包（已签名）→ 完整校验链通过
        let current = UpdateChecker.currentVersion()
        let realZip = root.appendingPathComponent("real.zip")
        if zipApp(Bundle.main.bundleURL, to: realZip) {
            let realResult = stageError(zip: realZip, session: "s-real", check: .downloaded(fakeRelease(version: current)))
            check("真实签名包通过校验链", realResult == nil, detail: realResult ?? "")
            let localResult = stageError(zip: realZip, session: "s-real-local", check: .local(currentVersion: "0.0.1"))
            check("本地兜底也通过校验链", localResult == nil, detail: localResult ?? "")
        } else {
            check("真实签名包通过校验链", false, detail: "打 zip 失败")
        }

        // 8. 安装脚本：成功分支与回滚分支（只看临时目录）
        let updates = root.appendingPathComponent("updates")
        try? FileManager.default.createDirectory(at: updates, withIntermediateDirectories: true)
        let logURL = updates.appendingPathComponent("install.log")
        try? FileManager.default.createFile(atPath: logURL.path, contents: Data())

        func runInstallScript(target: URL, staged: URL, session: URL, script: URL, deadPID: String) -> Int32 {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = [script.path, deadPID, target.path, staged.path, session.path, script.path, logURL.path]
            process.standardOutput = Pipe()
            process.standardError = Pipe()
            do { try process.run() } catch { return -1 }
            process.waitUntilExit()
            return process.terminationStatus
        }

        let dead = Process()
        dead.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try? dead.run()
        dead.waitUntilExit()
        let deadPID = String(dead.processIdentifier)

        // 8.1 成功分支：脚本替换目标后 open 启动新应用，pgrep 到新进程即清理 session 和脚本
        do {
            let session = root.appendingPathComponent("session-success")
            let staged = session.appendingPathComponent("extract/looklook.app")
            try? makeFakeApp(at: staged, bundleID: "com.looklook.selftest.success", version: "0.4.5")
            let target = root.appendingPathComponent("TargetSuccess.app")
            try? makeFakeApp(at: target, bundleID: "com.looklook.selftest.success", version: "0.4.4", body: "#!/bin/sh\nexit 0\n")
            try? Data("old".utf8).write(to: target.appendingPathComponent("old.txt"))
            // 模拟「重启后的新进程」：命令行带目标可执行路径，脚本里 pgrep -f 能抓到；
            // 真签名应用由 open 启动的链路放在真实联网更新里验
            let survivor = Process()
            survivor.executableURL = URL(fileURLWithPath: "/bin/sh")
            survivor.arguments = ["-c", "sleep 30; : \(target.path)/Contents/MacOS/looklook"]
            try? survivor.run()
            try? await Task.sleep(nanoseconds: 300_000_000)
            let probe = Process()
            probe.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
            probe.arguments = ["-f", "\(target.path)/Contents/MacOS/looklook"]
            probe.standardOutput = Pipe()
            probe.standardError = Pipe()
            try? probe.run()
            probe.waitUntilExit()
            let probeOut = String(data: (probe.standardOutput as? Pipe)?.fileHandleForReading.readDataToEndOfFile() ?? Data(), encoding: .utf8) ?? ""
            check("pgrep 能找到模拟新进程", probe.terminationStatus == 0, detail: "rc=\(probe.terminationStatus) out=\(probeOut)")

            let script = updates.appendingPathComponent("install-update-success.sh")
            try? UpdateChecker.installScriptText().write(to: script, atomically: true, encoding: .utf8)
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
            let code = runInstallScript(target: target, staged: staged, session: session, script: script, deadPID: deadPID)
            survivor.terminate()
            killProcesses(matching: target.path)
            let log = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
            check("安装脚本成功分支退出 0", code == 0, detail: "code=\(code)")
            check("成功后清掉 session 和脚本", !FileManager.default.fileExists(atPath: session.path) && !FileManager.default.fileExists(atPath: script.path))
            check("成功后日志有 update succeeded", log.contains("update succeeded"), detail: log)
            check("新应用已在目标路径", FileManager.default.fileExists(atPath: target.appendingPathComponent("Contents/Info.plist").path))
        }

        // 8.2 回滚分支：新应用启动后立刻退出 → pgrep 不到 → 恢复旧版
        do {
            let session = root.appendingPathComponent("session-rollback")
            let staged = session.appendingPathComponent("extract/looklook.app")
            try? makeFakeApp(at: staged, bundleID: "com.looklook.selftest.rollback", version: "0.4.5", body: "#!/bin/sh\nexit 0\n")
            let target = root.appendingPathComponent("TargetRollback.app")
            try? makeFakeApp(at: target, bundleID: "com.looklook.selftest.rollback", version: "0.4.4", body: "#!/bin/sh\nexit 0\n")
            try? Data("old".utf8).write(to: target.appendingPathComponent("old.txt"))
            let script = updates.appendingPathComponent("install-update-rollback.sh")
            try? UpdateChecker.installScriptText().write(to: script, atomically: true, encoding: .utf8)
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
            let code = runInstallScript(target: target, staged: staged, session: session, script: script, deadPID: deadPID)
            let log = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
            check("回滚分支退出 1", code == 1, detail: "code=\(code)")
            check("旧版被恢复回目标路径", FileManager.default.fileExists(atPath: target.appendingPathComponent("old.txt").path))
            check("回滚后保留现场（session 未删）", FileManager.default.fileExists(atPath: session.path))
            check("回滚日志有 rolling back", log.contains("new app did not start; rolling back"), detail: log)
        }

        lines.append("")
        lines.append("总计：\(passed) 项通过，\(failed) 项失败")
        let report = lines.joined(separator: "\n")
        print(report)
        try? report.write(to: outDir.appendingPathComponent("update-selftest.md"), atomically: true, encoding: .utf8)
        return failed == 0 ? 0 : 1
    }

    /// `--selftest-update-e2e`：真实联网走一遍 检查 → 下载（打印真实进度）→ 校验 → 安装并重启。
    /// 只在临时副本里跑（安装脚本会替换当前 .app 并退出本进程）。
    static func runInstallFlow() async -> Int32 {
        let checker = UpdateChecker.shared
        print("E2E update: current v\(checker.currentVersion) \(Bundle.main.bundleURL.path)")
        checker.checkManually()
        let checkDeadline = Date().addingTimeInterval(60)
        var found = false
        while Date() < checkDeadline {
            if case .available(let release) = checker.phase {
                print("E2E update: available v\(release.version) asset=\(release.assetName) digest=\(release.digest ?? "nil")")
                checker.downloadUpdate()
                found = true
                break
            }
            if case .upToDate = checker.phase {
                print("E2E update: upToDate（已经没有更新）")
                return 1
            }
            if case .failed(let message) = checker.phase {
                print("E2E update: check failed: \(message)")
                return 1
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        guard found else {
            print("E2E update: check timeout phase=\(checker.phase)")
            return 1
        }

        var lastPercent = -1
        let downloadDeadline = Date().addingTimeInterval(600)
        while Date() < downloadDeadline {
            switch checker.phase {
            case .downloading(_, let progress):
                let percent = Int(progress * 100)
                if percent != lastPercent {
                    lastPercent = percent
                    print("E2E update: downloading \(percent)% \(checker.downloadReceivedBytes)/\(checker.downloadTotalBytes)")
                }
            case .preparing:
                print("E2E update: preparing（解压 + 校验）")
            case .ready(let release):
                print("E2E update: ready v\(release.version) bytes=\(checker.downloadReceivedBytes)")
                checker.installAndRestart()
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                print("E2E update: installAndRestart 没有让进程退出 phase=\(checker.phase)")
                return 1
            case .failed(let message):
                print("E2E update: failed: \(message)")
                return 1
            default:
                break
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        print("E2E update: download timeout")
        return 1
    }

    /// `--selftest-update-auto`：验证启动自动检查与 7 天节流。
    /// 第一次（没有 updateLastCheckAt）：应真的发请求并落到 upToDate / available；
    /// 第二次（刚检查过）：7 天内不再发请求，保持 idle。
    static func runAutoCheckCheck() async -> Int32 {
        let checker = UpdateChecker.shared
        let due = UpdateChecker.isCheckDue(lastCheckAt: checker.lastCheckDate, now: Date())
        checker.startAutomaticChecks()
        if !due {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            let throttled = checker.phase == .idle
            print("E2E auto: 7 天内跳过 = \(throttled), phase=\(checker.phase)")
            return throttled ? 0 : 1
        }
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline {
            switch checker.phase {
            case .upToDate:
                print("E2E auto: 检查成功 → upToDate, lastCheckAt=\(checker.lastCheckDate != nil)")
                return 0
            case .available(let release):
                print("E2E auto: 检查成功 → available v\(release.version)")
                return 0
            case .failed(let message):
                print("E2E auto: failed \(message)")
                return 1
            default:
                break
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        print("E2E auto: timeout phase=\(checker.phase)")
        return 1
    }

    /// `--selftest-update-ui <dir>`：把更新卡片的 9 个状态逐个摆出来抓图（不联网）
    static func runUIStates(directory: String) async -> Int32 {
        let dir = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let controller = SettingsWindowController.shared
        controller.show(page: .about)
        try? await Task.sleep(nanoseconds: 600_000_000)
        guard let window = controller.windowForTesting, window.isVisible else {
            print("FAIL: 设置窗口没显示出来")
            return 1
        }
        let checker = UpdateChecker.shared
        let release = UpdateRelease(
            version: "0.4.6",
            name: "looklook 0.4.6",
            body: "## 新功能\n- **应用内自动检查更新**，7 天一次\n- 下载带真实进度条\n\n修复：`检查更新` 按钮状态\n- [发布说明](https://example.com)",
            htmlURL: URL(string: "https://github.com/zn9j8hf8ws-hash/looklook/releases/tag/v0.4.6"),
            downloadURL: URL(string: "https://example.com/looklook-0.4.6.zip"),
            assetName: "looklook-0.4.6.zip",
            digest: "sha256:abc")

        var shots: [(String, () -> Void)] = []
        shots.append(("idle", { checker.setPhaseForTesting(.idle) }))
        shots.append(("checking", { checker.setPhaseForTesting(.checking) }))
        shots.append(("upToDate", { checker.setPhaseForTesting(.upToDate) }))
        shots.append(("available", { checker.setPhaseForTesting(.available(release)) }))
        shots.append(("downloading", {
            checker.setDownloadBytesForTesting(received: 3_000_000, total: 7_200_000)
            checker.setPhaseForTesting(.downloading(release, 0.42))
        }))
        shots.append(("preparing", { checker.setPhaseForTesting(.preparing(release)) }))
        shots.append(("ready", {
            checker.setDownloadBytesForTesting(received: 7_200_000, total: 7_200_000)
            checker.setPhaseForTesting(.ready(release))
        }))
        shots.append(("installing", { checker.setPhaseForTesting(.installing(release)) }))
        shots.append(("failed", { checker.setPhaseForTesting(.failed(UpdateChecker.networkFailureMessage)) }))

        var failed = 0
        for (name, apply) in shots {
            apply()
            try? await Task.sleep(nanoseconds: 450_000_000)
            let url = dir.appendingPathComponent("update-\(name).png")
            if capture(window: window, to: url) {
                print("PASS 截图 update-\(name).png")
            } else {
                failed += 1
                print("FAIL 截图 update-\(name).png")
            }
        }
        checker.setPhaseForTesting(.idle)
        return failed == 0 ? 0 : 1
    }

    private static func capture(window: NSWindow, to url: URL) -> Bool {
        try? FileManager.default.removeItem(at: url)
        let windowID = CGWindowID(window.windowNumber)
        for _ in 0..<10 {
            window.orderFrontRegardless()
            window.displayIfNeeded()
            if let image = CGWindowListCreateImage(.null, .optionIncludingWindow, windowID,
                                                   [.boundsIgnoreFraming, .bestResolution]) {
                try? ImageEncoder.write(image, to: url, format: .png)
                return true
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return false
    }

    private static func killProcesses(matching needle: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        process.arguments = ["-f", needle]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        try? process.run()
        process.waitUntilExit()
    }
}
