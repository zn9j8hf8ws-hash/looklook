import AppKit

/// 绿色/蓝色/红色小胶囊徽标：更新卡片里的状态标签
final class UpdateBadgeView: NSView {

    private let label = NSTextField(labelWithString: "")
    private var tint: NSColor = .systemGreen

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3)
        ])
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    func set(_ text: String, color: NSColor) {
        label.stringValue = text
        label.textColor = color
        tint = color
        applyTint()
    }

    private func applyTint() {
        layer?.backgroundColor = tint.withAlphaComponent(0.16).cgColor
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyTint()
    }
}

/// 设置 → 关于页的「软件更新」卡片内容。
/// 只根据 UpdateChecker.phase 渲染，状态变化通过 .looklookUpdateChanged 通知刷新。
@MainActor
final class UpdateSettingsView: SettingsRowView {

    private let versionBadge = UpdateBadgeView()
    private let checkButton = NSButton(title: "检查更新", target: nil, action: nil)
    private let checkSpinner = NSProgressIndicator()
    private let lastCheckLabel = NSTextField(labelWithString: "")
    private let connectionLabel = NSTextField(labelWithString: "")
    private var resultViews: [NSView] = []

    // 下载中只更新这两个数字和进度条，不重建整块，避免进度回调频繁闪
    private var downloadingVersion: String?
    private var progressBar: NSProgressIndicator?
    private var progressPercentLabel: NSTextField?
    private var progressSizeLabel: NSTextField?

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    init() {
        super.init(frame: .zero)
        build()
        NotificationCenter.default.addObserver(self, selector: #selector(updateChanged),
                                               name: .looklookUpdateChanged, object: nil)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    // MARK: - 搭架子

    private func build() {
        orientation = .vertical
        alignment = .width
        spacing = 10
        translatesAutoresizingMaskIntoConstraints = false

        let title = NSTextField(labelWithString: "软件更新")
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        let headerSpacer = NSView()
        headerSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let header = NSStackView(views: [title, headerSpacer, versionBadge])
        header.orientation = .horizontal
        header.alignment = .centerY
        addArrangedSubview(header)

        let checkText = NSTextField(labelWithString: "检查 GitHub 是否有新版本")
        checkText.font = Theme.Typography.caption
        checkText.textColor = Theme.Palette.textSecondary
        checkButton.bezelStyle = .rounded
        checkButton.controlSize = .small
        checkButton.target = self
        checkButton.action = #selector(checkTapped)
        checkSpinner.style = .spinning
        checkSpinner.controlSize = .small
        checkSpinner.isIndeterminate = true
        checkSpinner.isDisplayedWhenStopped = false
        let checkSpacer = NSView()
        checkSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let checkRow = NSStackView(views: [checkText, checkSpacer, checkSpinner, checkButton])
        checkRow.orientation = .horizontal
        checkRow.alignment = .centerY
        checkRow.spacing = 8
        addArrangedSubview(checkRow)

        lastCheckLabel.font = Theme.Typography.caption
        lastCheckLabel.textColor = .tertiaryLabelColor
        connectionLabel.font = .systemFont(ofSize: 11, weight: .medium)
        let infoSpacer = NSView()
        infoSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let infoRow = NSStackView(views: [lastCheckLabel, infoSpacer, connectionLabel])
        infoRow.orientation = .horizontal
        infoRow.alignment = .centerY
        addArrangedSubview(infoRow)

    }

    // MARK: - 刷新

    @objc private func updateChanged() { refresh() }

    func refresh() {
        let checker = UpdateChecker.shared
        versionBadge.set("当前版本 V\(checker.currentVersion)", color: .systemGreen)

        if case .checking = checker.phase {
            checkSpinner.startAnimation(nil)
        } else {
            checkSpinner.stopAnimation(nil)
        }
        checkButton.isEnabled = checker.canCheck

        if let date = checker.lastCheckDate {
            lastCheckLabel.stringValue = "上次检查：\(Self.dateFormatter.string(from: date))"
        } else {
            lastCheckLabel.stringValue = "上次检查：尚未检查"
        }
        if case .checking = checker.phase {
            connectionLabel.stringValue = "检查中"
            connectionLabel.textColor = .systemOrange
        } else if let succeeded = checker.lastCheckSucceeded {
            connectionLabel.stringValue = succeeded ? "已连接" : "连接失败"
            connectionLabel.textColor = succeeded ? .systemGreen : .systemRed
        } else {
            connectionLabel.stringValue = "未检查"
            connectionLabel.textColor = .tertiaryLabelColor
        }

        if case .downloading(let release, let progress) = checker.phase,
           downloadingVersion == release.version, let bar = progressBar {
            applyProgress(progress, checker: checker, bar: bar)
            return
        }
        downloadingVersion = nil
        progressBar = nil
        progressPercentLabel = nil
        progressSizeLabel = nil
        rebuildResult(checker.phase, checker: checker)
    }

    private func addResult(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        addArrangedSubview(view)
        // NSStackView 的 .width 对齐对换行文本不生效，这里显式撑满，不然说明文字会缩成一小条
        view.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        resultViews.append(view)
    }

    private func rebuildResult(_ phase: UpdateChecker.Phase, checker: UpdateChecker) {
        for view in resultViews {
            removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        resultViews.removeAll()

        switch phase {
        case .idle:
            break

        case .checking:
            let row = NSStackView(views: [makeSpinner(), makeLabel("正在检查 GitHub 更新…")])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8
            addResult(row)

        case .upToDate:
            addResult(badgeRow("没有更新", color: .systemGreen, title: "当前已是最新版"))
            addResult(detailLabel("当前版本 V\(checker.currentVersion)，暂时不需要更新。"))

        case .available(let release):
            addResult(badgeRow("发现新版本", color: .systemBlue, title: "发现 V\(release.version)"))
            let body = UpdateChecker.cardBody(for: release.body)
            if !body.isEmpty {
                addResult(detailLabel(body))
            }
            if release.downloadURL != nil {
                addResult(buttonRow([makeButton("立即下载更新", action: #selector(downloadTapped))]))
            } else {
                addResult(buttonRow([makeButton("打开发布页", action: #selector(openReleaseTapped))]))
            }

        case .downloading(let release, let progress):
            addResult(badgeRow("正在下载", color: .systemBlue, title: "正在下载更新 V\(release.version)"))
            let bar = makeProgressBar()
            addResult(bar)
            let percent = makeLabel("0%", font: .monospacedDigitSystemFont(ofSize: 11, weight: .regular))
            let size = makeLabel("", font: .monospacedDigitSystemFont(ofSize: 11, weight: .regular), alignment: .right)
            let spacer = NSView()
            spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
            let row = NSStackView(views: [percent, spacer, size])
            row.orientation = .horizontal
            row.alignment = .centerY
            addResult(row)
            downloadingVersion = release.version
            progressBar = bar
            progressPercentLabel = percent
            progressSizeLabel = size
            applyProgress(progress, checker: checker, bar: bar)

        case .preparing:
            addResult(badgeRow("下载完成", color: .systemGreen, title: "正在准备更新…"))
            let bar = makeProgressBar()
            bar.doubleValue = 1
            addResult(bar)
            addResult(detailLabel("正在校验并解压安装包…"))

        case .ready(let release):
            addResult(badgeRow("下载完成", color: .systemGreen, title: "可以更新到 V\(release.version)"))
            let bar = makeProgressBar()
            bar.doubleValue = 1
            addResult(bar)
            let sizeText = checker.downloadTotalBytes > 0
                ? "100% · \(Self.byteText(checker.downloadTotalBytes))"
                : "100%"
            addResult(detailLabel("安装包已校验完成，\(sizeText)"))
            addResult(buttonRow([makeButton("更新并重启", action: #selector(installTapped))]))

        case .installing:
            let row = NSStackView(views: [makeSpinner(), makeLabel("正在安装更新并重启…")])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8
            addResult(row)

        case .failed(let message):
            addsFailure(message: message, checker: checker)
        }
    }

    private func addsFailure(message: String, checker: UpdateChecker) {
        addResult(badgeRow("更新失败", color: .systemRed, title: "这次没有更新成功"))
        addResult(detailLabel(message, color: .systemRed))
        var buttons: [NSButton] = []
        if checker.canRetryDownload {
            buttons.append(makeButton("重新下载", action: #selector(downloadTapped)))
        }
        buttons.append(makeButton("选择已下载的安装包…", action: #selector(chooseLocalTapped)))
        buttons.append(makeButton("打开 GitHub 发布页", action: #selector(openReleaseTapped)))
        addResult(buttonRow(buttons))
    }

    private func applyProgress(_ progress: Double, checker: UpdateChecker, bar: NSProgressIndicator) {
        let clamped = min(max(progress, 0), 1)
        bar.doubleValue = clamped
        progressPercentLabel?.stringValue = "\(Int(clamped * 100))%"
        let received = Self.byteText(checker.downloadReceivedBytes)
        let total = checker.downloadTotalBytes > 0 ? Self.byteText(checker.downloadTotalBytes) : "未知大小"
        progressSizeLabel?.stringValue = "\(received) / \(total)"
    }

    // MARK: - 小零件

    private func makeLabel(_ text: String, font: NSFont = Theme.Typography.body,
                           color: NSColor = Theme.Palette.textSecondary,
                           alignment: NSTextAlignment = .left) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = font
        label.textColor = color
        label.alignment = alignment
        return label
    }

    private func detailLabel(_ text: String, color: NSColor = Theme.Palette.textSecondary) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = Theme.Typography.caption
        label.textColor = color
        label.preferredMaxLayoutWidth = 400
        return label
    }

    private func badgeRow(_ badgeText: String, color: NSColor, title: String) -> NSView {
        let badge = UpdateBadgeView()
        badge.set(badgeText, color: color)
        let titleLabel = makeLabel(title, font: .systemFont(ofSize: 13, weight: .semibold), color: .labelColor)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [badge, titleLabel, spacer])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        return row
    }

    private func makeSpinner() -> NSProgressIndicator {
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isIndeterminate = true
        spinner.isDisplayedWhenStopped = true
        spinner.startAnimation(nil)
        return spinner
    }

    private func makeProgressBar() -> NSProgressIndicator {
        let bar = NSProgressIndicator()
        bar.style = .bar
        bar.isIndeterminate = false
        bar.minValue = 0
        bar.maxValue = 1
        bar.controlSize = .small
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.heightAnchor.constraint(equalToConstant: 6).isActive = true
        return bar
    }

    private func makeButton(_ title: String, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        button.controlSize = .small
        return button
    }

    private func buttonRow(_ buttons: [NSButton]) -> NSView {
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: buttons + [spacer])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        return row
    }

    private static func byteText(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    // MARK: - 动作

    @objc private func checkTapped() { UpdateChecker.shared.checkManually() }
    @objc private func downloadTapped() { UpdateChecker.shared.downloadUpdate() }
    @objc private func installTapped() { UpdateChecker.shared.installAndRestart() }
    @objc private func chooseLocalTapped() { UpdateChecker.shared.chooseLocalPackage() }
    @objc private func openReleaseTapped() { NSWorkspace.shared.open(UpdateChecker.releasePageURL) }
}
