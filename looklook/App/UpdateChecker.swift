import AppKit
import CryptoKit
import Foundation
import UniformTypeIdentifiers

extension Notification.Name {
    /// 更新状态变了：设置页的「软件更新」卡片靠它刷新
    static let looklookUpdateChanged = Notification.Name("looklookUpdateChanged")
}

/// 一次 GitHub Release 的解析结果
struct UpdateRelease: Equatable {
    let version: String
    let name: String
    let body: String
    let htmlURL: URL?
    let downloadURL: URL?
    let assetName: String
    let digest: String?
}

/// 应用内自动更新：检查 GitHub 最新 Release → 下载（真实进度）→ 校验（哈希 / 版本 / Bundle ID / 签名）
/// → 独立脚本替换并重启，失败回滚。逻辑移植自 OneZip 1.0.1 / 1.0.2 的实现说明，
/// 设置页 UI 在 UpdateSettingsView，菜单入口在 AppDelegate。
@MainActor
final class UpdateChecker: NSObject {

    static let shared = UpdateChecker()

    static let owner = "zn9j8hf8ws-hash"
    static let repo = "looklook"
    static let bundleID = "com.looklook.app"
    static let apiURL = URL(string: "https://api.github.com/repos/\(owner)/\(repo)/releases/latest")!
    static let releasePageURL = URL(string: "https://github.com/\(owner)/\(repo)/releases")!
    /// 自动检查节流：7 天一次
    static let checkInterval: TimeInterval = 7 * 24 * 60 * 60
    static let defaultsKeyLastCheck = "updateLastCheckAt"
    static let defaultsKeyNotifiedVersion = "updateLastNotifiedVersion"
    /// 连不上 GitHub 时的固定提示，别改字
    static let networkFailureMessage = "请检查联网状态环境，目前网络不支持GitHub连接"
    /// 有钉图窗口开着时拦截更新（重启会丢钉图）
    static let pinBlockMessage = "当前有钉图窗口开着，请先关闭钉图后再更新。"
    static let popupBodyLimit = 600
    static let cardBodyLineLimit = 8

    /// 更新状态机：界面只看这一个状态，不再用零散布尔值判断
    enum Phase: Equatable {
        case idle
        case checking
        case upToDate
        case available(UpdateRelease)
        case downloading(UpdateRelease, Double)
        case preparing(UpdateRelease?)
        case ready(UpdateRelease)
        case installing(UpdateRelease)
        case failed(String)
    }

    enum CheckError: Error {
        case http(Int)
        case invalidData
    }

    /// 校验链失败的统一错误，带用户可读的中文原因
    struct StageFailure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    private(set) var phase: Phase = .idle {
        didSet {
            if phase != oldValue {
                NotificationCenter.default.post(name: .looklookUpdateChanged, object: self)
            }
        }
    }
    /// 下载进度展示用：真实已下载字节 / 总字节。ready 后保持 zip 实际大小，不归零
    private(set) var downloadReceivedBytes: Int64 = 0
    private(set) var downloadTotalBytes: Int64 = 0
    /// 上次检查是否成功：nil = 还没检查过
    private(set) var lastCheckSucceeded: Bool?

    private var stagedAppURL: URL?
    private var readySessionDir: URL?
    /// 最近一次拿到的新版本（下载失败后「重新下载」要用）
    private var knownRelease: UpdateRelease?
    private var downloader: UpdateDownloader?
    private var autoTimer: Timer?

    var isBusy: Bool {
        switch phase {
        case .checking, .downloading, .preparing, .installing: return true
        default: return false
        }
    }

    var isReadyToInstall: Bool {
        if case .ready = phase { return true }
        return false
    }

    /// 忙或已 ready 时不许再发起检查
    var canCheck: Bool { !isBusy && !isReadyToInstall }

    /// 失败卡片上的「重新下载」只在拿到过带下载地址的版本时才有意义
    var canRetryDownload: Bool { knownRelease?.downloadURL != nil }

    var currentVersion: String { Self.currentVersion() }

    var lastCheckDate: Date? {
        let stamp = UserDefaults.standard.double(forKey: Self.defaultsKeyLastCheck)
        return stamp > 0 ? Date(timeIntervalSince1970: stamp) : nil
    }

    // MARK: - 版本号与文本工具（自检直接调这些纯函数）

    nonisolated static func currentVersion() -> String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.0.0"
    }

    /// 去开头 v/V，去第一个 `-` 之后的预发布后缀
    static func normalizedVersion(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
        if let dash = text.firstIndex(of: "-") { text = String(text[..<dash]) }
        return text.trimmingCharacters(in: .whitespaces)
    }

    /// 按数字段比大小：返回 -1 / 0 / 1；缺失段按 0
    static func compareVersions(_ lhs: String, _ rhs: String) -> Int {
        let a = lhs.split(separator: ".").map { Int($0) ?? 0 }
        let b = rhs.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0
            let y = index < b.count ? b[index] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        return 0
    }

    /// 7 天节流判定：没检查过或已满 7 天才到期
    static func isCheckDue(lastCheckAt: Date?, now: Date) -> Bool {
        guard let lastCheckAt else { return true }
        return now.timeIntervalSince(lastCheckAt) >= checkInterval
    }

    /// 连不上 GitHub 的 URLError 一律映射成固定文案
    static func isNetworkError(_ error: Error) -> Bool {
        guard let urlError = error as? URLError else { return false }
        switch urlError.code {
        case .timedOut, .cannotFindHost, .cannotConnectToHost, .networkConnectionLost,
             .dnsLookupFailed, .notConnectedToInternet, .internationalRoamingOff,
             .dataNotAllowed, .secureConnectionFailed, .serverCertificateUntrusted:
            return true
        default:
            return false
        }
    }

    /// 检查阶段错误 → 界面/弹窗文案
    static func checkFailureMessage(for error: Error) -> String {
        if isNetworkError(error) { return networkFailureMessage }
        if let checkError = error as? CheckError {
            switch checkError {
            case .http(let code): return "检查更新失败：GitHub 返回错误（HTTP \(code)）。"
            case .invalidData: return "检查更新失败：无法读取 GitHub 返回的数据。"
            }
        }
        return "检查更新失败：\(error.localizedDescription)"
    }

    /// 下载阶段错误 → 界面文案
    static func downloadFailureMessage(for error: Error) -> String {
        if isNetworkError(error) { return networkFailureMessage }
        if let downloadError = error as? UpdateDownloader.DownloadError {
            switch downloadError {
            case .http(let code): return "下载更新失败：GitHub 返回错误（HTTP \(code)）。"
            }
        }
        return "下载更新失败：\(error.localizedDescription)"
    }

    /// 更新说明 Markdown 轻量清理
    static func cleanMarkdown(_ raw: String) -> String {
        var lines: [String] = []
        for rawLine in raw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            while line.hasPrefix("#") { line.removeFirst() }
            line = line.trimmingCharacters(in: .whitespaces)
            line = line.replacingOccurrences(of: "**", with: "")
            line = line.replacingOccurrences(of: "`", with: "")
            line = stripMarkdownLinks(line)
            if line.hasPrefix("- ") || line.hasPrefix("* ") {
                line = "• " + String(line.dropFirst(2))
            }
            if line.isEmpty {
                if lines.isEmpty || lines.last?.isEmpty == true { continue }
                lines.append("")
            } else {
                lines.append(line)
            }
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    private static func stripMarkdownLinks(_ line: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "\\[([^\\]]+)\\]\\([^)]*\\)") else { return line }
        let range = NSRange(line.startIndex..., in: line)
        return regex.stringByReplacingMatches(in: line, range: range, withTemplate: "$1")
    }

    /// 自动弹窗正文：清理后的说明（最多 600 字，超出加 …）+ 引导语
    static func popupBody(for rawBody: String) -> String {
        let cleaned = cleanMarkdown(rawBody)
        let limited = cleaned.count > popupBodyLimit ? String(cleaned.prefix(popupBodyLimit)) + "…" : cleaned
        let guide = "可在 设置 → 关于 → 软件更新 中下载并更新。"
        return limited.isEmpty ? guide : limited + "\n\n" + guide
    }

    /// 设置页卡片里的更新说明：最多展示 8 行
    static func cardBody(for rawBody: String, maxLines: Int = cardBodyLineLimit) -> String {
        let cleaned = cleanMarkdown(rawBody)
        let lines = cleaned.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.count > maxLines else { return cleaned }
        return lines.prefix(maxLines).joined(separator: "\n") + "\n…"
    }

    // MARK: - GitHub Release 解析

    static func decodeRelease(_ data: Data) throws -> UpdateRelease? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CheckError.invalidData
        }
        if (json["draft"] as? Bool) == true || (json["prerelease"] as? Bool) == true { return nil }
        guard let tag = json["tag_name"] as? String else { throw CheckError.invalidData }
        let version = normalizedVersion(tag)
        guard !version.isEmpty else { throw CheckError.invalidData }
        let name = json["name"] as? String ?? "v\(version)"
        let body = json["body"] as? String ?? ""
        let htmlURL = (json["html_url"] as? String).flatMap(URL.init(string:))
        let assets = json["assets"] as? [[String: Any]] ?? []
        let picked = pickAsset(in: assets, version: version)
        return UpdateRelease(version: version,
                             name: name,
                             body: body,
                             htmlURL: htmlURL,
                             downloadURL: picked?.url,
                             assetName: picked?.name ?? "",
                             digest: picked?.digest)
    }

    /// 选安装包：优先精确 `looklook-<version>.zip`，其次 `looklook*` 开头的 zip，最后第一个非源码 zip
    static func pickAsset(in assets: [[String: Any]], version: String) -> (name: String, url: URL, digest: String?)? {
        struct Asset { let name: String; let url: URL; let digest: String? }
        var zips: [Asset] = []
        for dict in assets {
            guard let name = dict["name"] as? String else { continue }
            let lower = name.lowercased()
            guard lower.hasSuffix(".zip"), !lower.contains("source"), !lower.contains("evidence") else { continue }
            guard let urlString = dict["browser_download_url"] as? String,
                  let url = URL(string: urlString) else { continue }
            zips.append(Asset(name: name, url: url, digest: dict["digest"] as? String))
        }
        let exact = "looklook-\(version).zip".lowercased()
        let chosen = zips.first { $0.name.lowercased() == exact }
            ?? zips.first { $0.name.lowercased().hasPrefix("looklook") }
            ?? zips.first
        return chosen.map { ($0.name, $0.url, $0.digest) }
    }

    // MARK: - 自动检查（启动后调用）

    /// 启动自动检查：满了 7 天才查；之后每 7 天一次
    func startAutomaticChecks() {
        checkIfDue()
    }

    private func checkIfDue() {
        let now = Date()
        let last = lastCheckDate
        if last != nil, !Self.isCheckDue(lastCheckAt: last, now: now) {
            let elapsed = now.timeIntervalSince(last!)
            scheduleNextAutoCheck(after: max(60, Self.checkInterval - elapsed))
            return
        }
        scheduleNextAutoCheck(after: Self.checkInterval)
        runCheck(manual: false)
    }

    private func scheduleNextAutoCheck(after interval: TimeInterval) {
        autoTimer?.invalidate()
        autoTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.checkIfDue() }
        }
    }

    // MARK: - 手动检查 / 菜单入口

    /// 菜单「检查更新…」：打开设置 → 关于页，再检查
    func openAboutAndCheck() {
        SettingsWindowController.shared.show(page: .about)
        checkManually()
    }

    func checkManually() {
        guard canCheck else { return }
        runCheck(manual: true)
    }

    private func runCheck(manual: Bool) {
        guard !isBusy else { return }
        phase = .checking
        Task { [weak self] in
            await self?.performCheck(manual: manual)
        }
    }

    private func performCheck(manual: Bool) async {
        knownRelease = nil
        var request = URLRequest(url: Self.apiURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.timeoutInterval = 10
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("looklook/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 15
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw Self.CheckError.invalidData }
            guard http.statusCode == 200 else { throw Self.CheckError.http(http.statusCode) }
            let release = try Self.decodeRelease(data)
            recordCheckResult(success: true)
            if let release, Self.compareVersions(release.version, currentVersion) > 0 {
                knownRelease = release
                phase = .available(release)
                if !manual { notifyNewVersionIfNeeded(release) }
            } else {
                phase = .upToDate
            }
        } catch {
            recordCheckResult(success: false)
            let message = Self.checkFailureMessage(for: error)
            phase = .failed(message)
            Log.update.error("update check failed: \(message, privacy: .public)")
            if manual { Self.presentInfoAlert(title: "检查更新失败", message: message) }
        }
    }

    private func recordCheckResult(success: Bool) {
        lastCheckSucceeded = success
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.defaultsKeyLastCheck)
    }

    /// 自动检查发现新版本：同一版本只弹一次；手动检查不弹（结果直接看卡片）
    private func notifyNewVersionIfNeeded(_ release: UpdateRelease) {
        let defaults = UserDefaults.standard
        guard defaults.string(forKey: Self.defaultsKeyNotifiedVersion) != release.version else { return }
        defaults.set(release.version, forKey: Self.defaultsKeyNotifiedVersion)
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "发现新版本 V\(release.version)"
        alert.informativeText = Self.popupBody(for: release.body)
        alert.addButton(withTitle: "查看更新")
        alert.addButton(withTitle: "稍后")
        if alert.runModal() == .alertFirstButtonReturn {
            SettingsWindowController.shared.show(page: .about)
        }
    }

    // MARK: - 下载

    func downloadUpdate() {
        let release: UpdateRelease?
        if case .available(let current) = phase {
            release = current
        } else {
            release = knownRelease
        }
        guard let release, let url = release.downloadURL else { return }
        knownRelease = release
        cleanupOldSessions()
        let root = Self.updatesDirectory()
        let session = root.appendingPathComponent("session-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
        } catch {
            phase = .failed("下载更新失败：无法创建更新目录。")
            return
        }
        let zipURL = session.appendingPathComponent("looklook-\(release.version).zip")
        downloadReceivedBytes = 0
        downloadTotalBytes = 0
        phase = .downloading(release, 0)
        Log.update.info("update download start: v\(release.version, privacy: .public) asset=\(release.assetName, privacy: .public)")

        let downloader = UpdateDownloader(
            zipURL: zipURL,
            onProgress: { [weak self] written, expected in
                Task { @MainActor in
                    self?.handleDownloadProgress(written: written, expected: expected, release: release)
                }
            },
            onComplete: { [weak self] result in
                Task { @MainActor in
                    self?.handleDownloadFinished(result, release: release, sessionDir: session, zipURL: zipURL)
                }
            })
        self.downloader = downloader
        downloader.start(url: url)
    }

    private func handleDownloadProgress(written: Int64, expected: Int64, release: UpdateRelease) {
        guard case .downloading = phase else { return }
        downloadReceivedBytes = written
        if expected > 0 { downloadTotalBytes = expected }
        let fraction = expected > 0 ? min(max(Double(written) / Double(expected), 0), 0.995) : 0
        phase = .downloading(release, fraction)
    }

    private func handleDownloadFinished(_ result: Result<URL, Error>, release: UpdateRelease, sessionDir: URL, zipURL: URL) {
        downloader = nil
        switch result {
        case .failure(let error):
            let message = Self.downloadFailureMessage(for: error)
            Log.update.error("update download failed: \(message, privacy: .public)")
            phase = .failed(message)
        case .success:
            let size = (try? FileManager.default.attributesOfItem(atPath: zipURL.path)[.size] as? NSNumber)?.int64Value
                ?? downloadReceivedBytes
            downloadReceivedBytes = size
            downloadTotalBytes = size
            phase = .preparing(release)
            Log.update.info("update downloaded: \(size) bytes")
            Task { [weak self] in
                await self?.prepareDownloadedPackage(zipURL: zipURL, sessionDir: sessionDir, release: release, zipSize: size)
            }
        }
    }

    private func prepareDownloadedPackage(zipURL: URL, sessionDir: URL, release: UpdateRelease, zipSize: Int64) async {
        do {
            let appURL = try Self.validateAndStage(zipURL: zipURL, sessionDir: sessionDir, check: .downloaded(release))
            stagedAppURL = appURL
            readySessionDir = sessionDir
            downloadReceivedBytes = zipSize
            downloadTotalBytes = zipSize
            phase = .ready(release)
            Log.update.info("update staged and verified: v\(release.version, privacy: .public)")
        } catch {
            let message = error.localizedDescription
            Log.update.error("update stage failed: \(message, privacy: .public)")
            phase = .failed(message)
        }
    }

    // MARK: - 本地安装包兜底

    func chooseLocalPackage() {
        guard !isBusy else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "选择下载好的 looklook 更新包（.zip）"
        panel.prompt = "选择安装包"
        guard panel.runModal() == .OK, let source = panel.url else { return }
        cleanupOldSessions()
        let session = Self.updatesDirectory().appendingPathComponent("session-\(UUID().uuidString)", isDirectory: true)
        let zipURL = session.appendingPathComponent("looklook-update.zip")
        do {
            try FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: zipURL)
        } catch {
            phase = .failed("读取所选安装包失败：\(error.localizedDescription)")
            return
        }
        phase = .preparing(nil)
        Task { [weak self] in
            await self?.prepareLocalPackage(zipURL: zipURL, sessionDir: session)
        }
    }

    private func prepareLocalPackage(zipURL: URL, sessionDir: URL) async {
        do {
            let appURL = try Self.validateAndStage(zipURL: zipURL, sessionDir: sessionDir,
                                                   check: .local(currentVersion: currentVersion))
            let version = Self.readAppVersion(appURL) ?? "未知版本"
            let size = (try? FileManager.default.attributesOfItem(atPath: zipURL.path)[.size] as? NSNumber)?.int64Value ?? 0
            let release = UpdateRelease(version: version,
                                        name: "本地安装包",
                                        body: "",
                                        htmlURL: Self.releasePageURL,
                                        downloadURL: nil,
                                        assetName: zipURL.lastPathComponent,
                                        digest: nil)
            stagedAppURL = appURL
            readySessionDir = sessionDir
            downloadReceivedBytes = size
            downloadTotalBytes = size
            phase = .ready(release)
            Log.update.info("local update package verified: v\(version, privacy: .public)")
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    // MARK: - 校验链（下载包与本地选择共用）

    enum StageCheck {
        case downloaded(UpdateRelease)
        case local(currentVersion: String)
    }

    static func readAppVersion(_ appURL: URL) -> String? {
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return nil
        }
        return plist["CFBundleShortVersionString"] as? String
    }

    static func validateAndStage(zipURL: URL, sessionDir: URL, check: StageCheck) throws -> URL {
        let fm = FileManager.default
        let extractDir = sessionDir.appendingPathComponent("extract", isDirectory: true)
        try? fm.removeItem(at: extractDir)
        do {
            try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
        } catch {
            throw StageFailure("下载的安装包无法解压或格式不正确。")
        }

        // 1. ditto 解压
        guard runProcess("/usr/bin/ditto", ["-x", "-k", zipURL.path, extractDir.path]) == 0 else {
            throw StageFailure("下载的安装包无法解压或格式不正确。")
        }
        // 2. 找 looklook.app
        guard let appURL = findApp(in: extractDir) else {
            throw StageFailure("安装包不是有效的 looklook 应用。")
        }
        // 3. Info.plist：Bundle ID 必须是 looklook，版本号必须存在
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              (plist["CFBundleIdentifier"] as? String) == bundleID,
              let version = plist["CFBundleShortVersionString"] as? String, !version.isEmpty else {
            throw StageFailure("安装包不是有效的 looklook 应用。")
        }
        // 4. 版本校验 + 5. 可选 SHA-256
        switch check {
        case .downloaded(let release):
            guard normalizedVersion(version) == release.version else {
                throw StageFailure("安装包版本（\(version)）与更新信息（\(release.version)）不一致。")
            }
            if let digest = release.digest?.lowercased(), digest.hasPrefix("sha256:") {
                let expected = String(digest.dropFirst("sha256:".count))
                guard let actual = try? sha256Hex(of: zipURL), actual == expected else {
                    throw StageFailure("下载的安装包校验失败，请重试。")
                }
            }
        case .local(let current):
            guard compareVersions(normalizedVersion(version), current) > 0 else {
                throw StageFailure("所选安装包不是比当前版本更新的 looklook 安装包。")
            }
        }
        // 6. 代码签名校验
        guard runProcess("/usr/bin/codesign", ["--verify", "--deep", "--strict", appURL.path]) == 0 else {
            throw StageFailure("安装包签名校验失败，已取消更新。")
        }
        return appURL
    }

    private static func findApp(in directory: URL) -> URL? {
        let fm = FileManager.default
        if let children = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            if let app = children.first(where: { $0.pathExtension.lowercased() == "app" }) { return app }
        }
        guard let enumerator = fm.enumerator(at: directory, includingPropertiesForKeys: nil) else { return nil }
        for case let url as URL in enumerator {
            if url.pathComponents.contains("__MACOSX") { continue }
            if url.pathExtension.lowercased() == "app" { return url }
        }
        return nil
    }

    private static func runProcess(_ path: String, _ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return -1
        }
        process.waitUntilExit()
        return process.terminationStatus
    }

    static func sha256Hex(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let data = try handle.read(upToCount: 1024 * 1024) ?? Data()
            if data.isEmpty { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - 安装、替换与回滚

    /// 安装前检查：有钉图窗口开着 / 不是 .app / 父目录不可写 时都不动
    static func installBlockMessage(pinCount: Int, isAppBundle: Bool = true, parentWritable: Bool = true) -> String? {
        if pinCount > 0 { return pinBlockMessage }
        if !isAppBundle || !parentWritable {
            return "没有权限替换当前 looklook 应用，请将 looklook 移到“应用程序”文件夹后再试。"
        }
        return nil
    }

    func installAndRestart() {
        guard case .ready(let release) = phase, let staged = stagedAppURL, let session = readySessionDir else { return }
        let target = Bundle.main.bundleURL
        let parent = target.deletingLastPathComponent()
        let block = Self.installBlockMessage(pinCount: PinManager.shared.count,
                                             isAppBundle: target.pathExtension.lowercased() == "app",
                                             parentWritable: FileManager.default.isWritableFile(atPath: parent.path))
        if let block {
            Self.presentInfoAlert(title: "暂时无法更新", message: block)
            return
        }

        let updatesRoot = Self.updatesDirectory()
        let scriptURL = updatesRoot.appendingPathComponent("install-update-\(UUID().uuidString).sh")
        let logURL = updatesRoot.appendingPathComponent("install.log")
        do {
            try FileManager.default.createDirectory(at: updatesRoot, withIntermediateDirectories: true)
            try Self.installScriptText().write(to: scriptURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
        } catch {
            Self.presentInfoAlert(title: "无法更新", message: "写入更新脚本失败：\(error.localizedDescription)")
            return
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [scriptURL.path,
                             String(ProcessInfo.processInfo.processIdentifier),
                             target.path, staged.path, session.path, scriptURL.path, logURL.path]
        do {
            try process.run()
        } catch {
            Self.presentInfoAlert(title: "无法更新", message: "启动更新脚本失败：\(error.localizedDescription)")
            return
        }
        Log.update.info("update install script started for v\(release.version, privacy: .public)")
        phase = .installing(release)
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }

    static func installScriptText() -> String {
        #"""
        #!/bin/sh
        LOG="$6"
        log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" >> "$LOG"; }
        PARENT_PID="$1"
        TARGET_APP="$2"
        STAGED_APP="$3"
        SESSION_DIR="$4"
        SCRIPT_PATH="$5"
        log "install update start"
        i=0
        while kill -0 "$PARENT_PID" 2>/dev/null; do
          i=$((i + 1))
          if [ "$i" -ge 150 ]; then
            log "parent did not exit; abort"
            exit 1
          fi
          sleep 0.2
        done
        rm -rf "$SESSION_DIR/previous-looklook.app"
        if [ -e "$TARGET_APP" ]; then
          if ! mv "$TARGET_APP" "$SESSION_DIR/previous-looklook.app"; then
            log "backup failed"
            exit 1
          fi
        fi
        if mv "$STAGED_APP" "$TARGET_APP"; then
          xattr -dr com.apple.quarantine "$TARGET_APP" 2>/dev/null
          /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$TARGET_APP" >/dev/null 2>&1
          open "$TARGET_APP"
          sleep 3
          if pgrep -f "$TARGET_APP/Contents/MacOS/looklook" >/dev/null 2>&1; then
            log "update succeeded"
            rm -rf "$SESSION_DIR"
            rm -f "$SCRIPT_PATH"
            exit 0
          else
            log "new app did not start; rolling back"
            rm -rf "$TARGET_APP"
            mv "$SESSION_DIR/previous-looklook.app" "$TARGET_APP"
            open "$TARGET_APP"
            exit 1
          fi
        else
          log "replace failed; rolling back"
          rm -rf "$TARGET_APP"
          if [ -e "$SESSION_DIR/previous-looklook.app" ]; then
            mv "$SESSION_DIR/previous-looklook.app" "$TARGET_APP"
            open "$TARGET_APP"
          fi
          exit 1
        fi
        """#
    }

    #if SELFTEST
    /// 自检专用：直接摆一个状态给设置卡片截图，不走真实网络
    func setPhaseForTesting(_ phase: Phase) {
        if case .available(let release) = phase { knownRelease = release }
        self.phase = phase
    }

    func setDownloadBytesForTesting(received: Int64, total: Int64) {
        downloadReceivedBytes = received
        downloadTotalBytes = total
    }
    #endif

    // MARK: - 目录与清理

    static func updatesDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("looklook", isDirectory: true)
            .appendingPathComponent("Updates", isDirectory: true)
    }

    /// 下载前清掉旧会话和旧脚本；只动自己的 session-* / install-update-*.sh，不碰 settings.json
    private func cleanupOldSessions() {
        let fm = FileManager.default
        let root = Self.updatesDirectory()
        guard let items = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
        for item in items {
            let name = item.lastPathComponent
            if name.hasPrefix("session-") || (name.hasPrefix("install-update-") && name.hasSuffix(".sh")) {
                try? fm.removeItem(at: item)
            }
        }
    }

    static func presentInfoAlert(title: String, message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        alert.runModal()
    }
}

/// 下载器：URLSessionDownloadDelegate 拿真实字节进度；完成后把临时文件挪到会话目录
final class UpdateDownloader: NSObject, URLSessionDownloadDelegate {

    enum DownloadError: Error {
        case http(Int)
    }

    private let zipURL: URL
    private let onProgress: (Int64, Int64) -> Void
    private let onComplete: (Result<URL, Error>) -> Void
    private var session: URLSession?
    private var finished = false

    init(zipURL: URL,
         onProgress: @escaping (Int64, Int64) -> Void,
         onComplete: @escaping (Result<URL, Error>) -> Void) {
        self.zipURL = zipURL
        self.onProgress = onProgress
        self.onComplete = onComplete
        super.init()
    }

    func start(url: URL) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 3600
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
        self.session = session
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("looklook/\(UpdateChecker.currentVersion())", forHTTPHeaderField: "User-Agent")
        session.downloadTask(with: request).resume()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        onProgress(totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, http.statusCode != 200 {
            finish(.failure(DownloadError.http(http.statusCode)))
            return
        }
        do {
            try? FileManager.default.removeItem(at: zipURL)
            try FileManager.default.moveItem(at: location, to: zipURL)
            finish(.success(zipURL))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
    }

    private func finish(_ result: Result<URL, Error>) {
        guard !finished else { return }
        finished = true
        session?.finishTasksAndInvalidate()
        session = nil
        onComplete(result)
    }
}
