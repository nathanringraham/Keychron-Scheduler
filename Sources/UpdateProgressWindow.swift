import AppKit

final class UpdateProgressWindow: NSWindowController, NSWindowDelegate {
    var onInstall: (() -> Void)?
    var onDefer: (() -> Void)?
    var onClose: (() -> Void)?

    private let message = NSTextField(labelWithString: "")
    private let progress = NSProgressIndicator()
    private let actions = NSStackView()
    private var installing = false

    init(version: String) {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 495, height: 142),
                            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init(window: panel)
        panel.title = "Keychron Scheduler Update"
        panel.delegate = self
        panel.isReleasedWhenClosed = false
        panel.center()

        let title = NSTextField(labelWithString: "Keychron Scheduler \(version)")
        title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        progress.style = .bar
        progress.minValue = 0
        progress.maxValue = 1
        progress.setAccessibilityLabel("Update download progress")

        let later = NSButton(title: "Install Update on Next Launch", target: self, action: #selector(installLater))
        let now = NSButton(title: "Relaunch and Install", target: self, action: #selector(installNow))
        now.keyEquivalent = "\r"
        actions.orientation = .horizontal
        actions.spacing = 8
        actions.addArrangedSubview(later)
        actions.addArrangedSubview(now)
        actions.isHidden = true

        guard let content = panel.contentView else { return }
        let stack = NSStackView(views: [title, message, progress, actions])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 17),
            progress.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        showProgress(nil)
    }

    required init?(coder: NSCoder) { nil }

    func showProgress(_ fraction: Double?) {
        if let fraction {
            progress.stopAnimation(nil)
            progress.isIndeterminate = false
            progress.doubleValue = fraction
            message.stringValue = fraction >= 1 ? "Verifying download…" : "Downloading… \(Int(fraction * 100))%"
        } else {
            progress.isIndeterminate = true
            progress.startAnimation(nil)
            message.stringValue = "Downloading…"
        }
    }

    func showReady() {
        progress.stopAnimation(nil)
        progress.isIndeterminate = false
        progress.doubleValue = 1
        message.stringValue = "Download complete."
        actions.isHidden = false
    }

    func showInstalling() {
        installing = true
        actions.isHidden = true
        progress.isIndeterminate = true
        progress.startAnimation(nil)
        message.stringValue = "Installing update…"
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { !installing }

    func windowWillClose(_ notification: Notification) { onClose?() }

    @objc private func installNow() { onInstall?() }

    @objc private func installLater() { onDefer?() }
}
