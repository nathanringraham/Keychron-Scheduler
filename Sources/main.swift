import AppKit
import ServiceManagement

struct Preset {
    let id: String
    let name: String
    let lighting: Lighting

    init(_ id: String, _ name: String, mode: UInt8, hue: UInt8, saturation: UInt8,
         brightness: UInt8, speed: UInt8) {
        self.id = id
        self.name = name
        lighting = Lighting(mode: mode, color: .init(hue: hue, saturation: saturation), brightness: brightness, speed: speed)
    }

    private init(id: String, name: String, lighting: Lighting) {
        self.id = id
        self.name = name
        self.lighting = lighting
    }

    static let k10HE = [
        Preset("white", "Warm White · Solid", mode: 1, hue: 26, saturation: 62, brightness: 165, speed: 0),
        Preset("amber", "Amber · Solid", mode: 1, hue: 20, saturation: 240, brightness: 155, speed: 0),
        Preset("blue", "Ocean Blue · Breathing", mode: 2, hue: 150, saturation: 240, brightness: 185, speed: 45),
        Preset("violet", "Violet · Breathing", mode: 2, hue: 195, saturation: 220, brightness: 170, speed: 70),
        Preset("spiral", "Teal · Spiral", mode: 3, hue: 119, saturation: 235, brightness: 185, speed: 70),
        Preset("rainbow", "Rainbow · Horizontal Wave", mode: 5, hue: 0, saturation: 255, brightness: 155, speed: 45)
    ]

    static let solidColors = zip(k10HE, ["Warm White", "Amber", "Ocean Blue", "Violet", "Teal", "Red"]).map { preset, name in
        var lighting = preset.lighting
        lighting.mode = 1
        lighting.speed = nil
        if preset.id == "rainbow" { lighting.color = .init(hue: 0, saturation: .max) }
        return Preset(id: preset.id, name: name, lighting: lighting)
    }

    static let monochrome = [
        Preset(id: "dim", name: "Dim", lighting: Lighting(brightness: 85)),
        Preset(id: "medium", name: "Medium", lighting: Lighting(brightness: 170)),
        Preset(id: "bright", name: "Bright", lighting: Lighting(brightness: 255))
    ]
}

enum Brightness: String, CaseIterable {
    case preset = "Per Preset"
    case maximum = "Maximum"
    case ambient = "Match Ambient Light"
}

final class Shuffler: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Keychron Scheduler"
    private let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    private let defaults = UserDefaults.standard
    private let usbQueue = DispatchQueue(label: "local.k10lighting.usb", qos: .utility)
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let loginLaunchAgent = LoginLaunchAgent(bundleURL: Bundle.main.bundleURL)
    private var enabled: Set<String> {
        get { Set(defaults.stringArray(forKey: presetsKey) ?? []).intersection(presets.map(\.id)) }
        set { defaults.set(newValue.sorted(), forKey: presetsKey) }
    }
    private var bag: [String] = []
    private var last: String?
    private var minutes = 15
    private var running = false
    private var sleeping = false
    private var busy = false
    private var timer: Timer?
    private var checkingForUpdates = false
    private var installingUpdate = false
    private var availableUpdate: AppUpdate?
    private let scheduledUpdateKey = "scheduledAppUpdate"
    private var updateScheduled = false
    private var updateWindow: UpdateProgressWindow?
    private var updateDownload: URLSessionDownloadTask?
    private var downloadedUpdate: UpdateInstaller.PreparedUpdate?
    private var connection: KeyboardConnection?
    private var devices: [KeyboardDevice] = []
    private var target: KeyboardDevice?
    private var channel: LightingChannel?
    private var probing = false
    private var connectionGeneration = 0
    private var brightness = Brightness.preset
    private var connected: Bool { channel != nil }
    private var monochrome: Bool { channel?.supportsColor == false }
    private var presetsKey: String { monochrome ? "enabledMonochromePresets" : "enabledPresets" }
    private var presets: [Preset] {
        if monochrome { return Preset.monochrome }
        return target?.isK10HE == true && channel == .rgbMatrix ? Preset.k10HE : Preset.solidColors
    }
    private var message = "Connect a Keychron keyboard in Cable mode."
    private let intervals = [1, 5, 10, 15, 30, 60, 120]

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: [
            "minutes": 15,
            "enabledPresets": ["white", "blue", "rainbow"],
            "enabledMonochromePresets": ["dim", "medium", "bright"],
            "running": false
        ])
        minutes = min(1440, max(1, defaults.integer(forKey: "minutes")))
        running = defaults.bool(forKey: "running")
        status.button?.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: appName)
        status.button?.toolTip = appName
        menu.delegate = self
        menu.autoenablesItems = false
        status.menu = menu

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        brightness = defaults.string(forKey: "brightness").flatMap(Brightness.init(rawValue:)) ?? .preset
        updateIcon()
        let monitor = KeyboardConnection { [weak self] devices in self?.connectionChanged(devices) }
        connection = monitor
        connectionChanged(monitor.devices)

        if let data = defaults.data(forKey: scheduledUpdateKey) {
            defaults.removeObject(forKey: scheduledUpdateKey)
            if let update = try? PropertyListDecoder().decode(UpdateInstaller.PreparedUpdate.self, from: data) {
                if update.installedVersion == appVersion {
                    showUpdateWindow(version: update.version)
                    installUpdate(update, releaseURL: nil)
                } else {
                    update.discard()
                }
            }
        }
        checkForUpdates(showResult: false)
        let updateTimer = Timer.scheduledTimer(withTimeInterval: 24 * 60 * 60, repeats: true) { [weak self] _ in
            self?.checkForUpdates(showResult: false)
        }
        updateTimer.tolerance = 5 * 60
    }

    private func connectionChanged(_ devices: [KeyboardDevice]) {
        guard self.devices != devices else { return }
        self.devices = devices
        if let target, devices.contains(target) { return }
        select(devices.count == 1 ? devices.first : nil)
    }

    private func select(_ target: KeyboardDevice?) {
        self.target = target
        connectionGeneration += 1
        let generation = connectionGeneration
        channel = nil
        bag = []
        last = nil
        probing = target != nil
        schedule()
        guard let target else {
            message = devices.isEmpty ? "Connect a Keychron keyboard in Cable mode." : "Choose a keyboard."
            updateIcon()
            return
        }
        message = "Checking lighting support…"
        updateIcon()
        usbQueue.async { [weak self] in
            let result = Result { try Keyboard.withDevice(target) { try $0.detectChannel() } }
            DispatchQueue.main.async {
                guard let self, generation == self.connectionGeneration else { return }
                self.probing = false
                switch result {
                case .success(let channel):
                    self.channel = channel
                    self.message = self.running ? "Shuffle active" : "Paused"
                    if self.running { self.advance() }
                case .failure(let error):
                    self.message = error.localizedDescription
                }
                self.updateIcon()
                self.schedule()
            }
        }
    }

    private func updateIcon() {
        status.button?.alphaValue = connected ? 1 : 0.4
        status.button?.toolTip = "\(appName) — \(target.map { "\($0.name) · " } ?? "")\(message)"
    }

    @objc private func willSleep(_ notification: Notification) {
        sleeping = true
        schedule()
    }

    @objc private func didWake(_ notification: Notification) {
        sleeping = false
        if running, last == nil { advance() }
        schedule()
    }

    private func schedule() {
        timer?.invalidate()
        timer = nil
        guard connected, running, !sleeping, enabled.count > 1 else { return }
        let interval = TimeInterval(minutes * 60)
        let next = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.advance() }
        next.tolerance = min(interval * 0.05, 5)
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    private func prepareOrder() {
        guard bag.isEmpty else { return }
        bag = enabled.shuffled()
        if bag.count > 1, bag.last == last { bag.swapAt(0, bag.count - 1) }
    }

    private func advance() {
        guard connected, !sleeping, !busy else { return }
        prepareOrder()
        guard let id = bag.last, let preset = presets.first(where: { $0.id == id }) else { return }
        apply(preset)
    }

    private func apply(_ preset: Preset, consume: Bool = true) {
        guard let target, let channel, !sleeping, !busy else { return }
        busy = true
        let generation = connectionGeneration
        let brightness = monochrome ? .preset : self.brightness
        usbQueue.async { [weak self] in
            var lighting = preset.lighting
            var ambientUnavailable = false
            switch brightness {
            case .preset: break
            case .maximum: lighting.brightness = .max
            case .ambient:
                if let lux = AmbientLight.lux() {
                    lighting.brightness = AmbientLight.brightness(for: lux)
                } else {
                    ambientUnavailable = true
                }
            }
            let result = Result { try Keyboard.withDevice(target) { try $0.apply(lighting, on: channel) } }
            let appliedName = ambientUnavailable ? "\(preset.name) (ambient sensor unavailable)" : preset.name
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                guard generation == self.connectionGeneration else {
                    if self.connected, self.running { self.advance() }
                    return
                }
                switch result {
                case .success:
                    self.last = preset.id
                    if consume { self.bag.removeAll { $0 == preset.id } }
                    self.message = appliedName
                case .failure(let error):
                    self.message = error.localizedDescription
                }
                self.updateIcon()
            }
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if let target { add(target.name, to: menu) }
        add(busy ? "Applying preset…" : message, to: menu)
        if devices.count > 1 {
            let keyboardMenu = submenu("Choose Keyboard", of: menu)
            for (index, device) in devices.enumerated() {
                let count = devices.filter { $0.name == device.name }.count
                let title = count > 1 ? "\(device.name) (\(index + 1))" : device.name
                let item = add(title, #selector(chooseKeyboard), to: keyboardMenu, value: device.id, enabled: !busy)
                item.state = device == target ? .on : .off
            }
        }
        if target != nil, !connected, !probing {
            add("Retry Connection", #selector(retryConnection), to: menu)
        }
        add(running ? "Pause Shuffle" : "Start Shuffle", #selector(toggleRunning), to: menu,
            enabled: running || !enabled.isEmpty)
        add("Next Preset", #selector(nextPreset), to: menu, enabled: connected && !busy && !enabled.isEmpty)
        menu.addItem(.separator())

        prepareOrder()
        if let next = bag.last, let preset = presets.first(where: { $0.id == next }) {
            let upcoming = submenu("Up Next · \(preset.name)", of: menu)
            for (offset, id) in bag.reversed().enumerated() {
                if let preset = presets.first(where: { $0.id == id }) {
                    add("\(offset + 1). \(preset.name)", to: upcoming)
                }
            }
        }
        addPresetPicker(to: submenu("Presets in Rotation", of: menu))
        let preview = submenu("Apply a Preset Now", of: menu)
        for preset in presets {
            add(preset.name, #selector(previewPreset), to: preview, value: preset.id, enabled: connected && !busy)
        }

        if !monochrome {
            let brightnessMenu = submenu("Brightness · \(brightness.rawValue)", of: menu)
            for choice in Brightness.allCases {
                let item = add(choice.rawValue, #selector(setBrightness), to: brightnessMenu,
                               value: choice.rawValue, enabled: !busy)
                item.state = brightness == choice ? .on : .off
            }
        }

        let frequency = submenu("Shuffle Every \(intervalName(minutes))", of: menu)
        for interval in intervals {
            let item = add(intervalName(interval), #selector(setInterval), to: frequency, value: interval)
            item.state = minutes == interval ? .on : .off
        }
        frequency.addItem(.separator())
        add("Custom…", #selector(customInterval), to: frequency)
        menu.addItem(.separator())

        if #available(macOS 13.0, *) {
            let login = add("Start at Login", #selector(toggleLogin), to: menu)
            login.state = loginLaunchAgent.isEnabled || SMAppService.mainApp.status == .enabled ? .on : .off
        }
        if updateWindow != nil {
            add("Show Update Window…", #selector(raiseUpdateWindow), to: menu)
        } else if updateScheduled {
            add("Update Scheduled for Next Launch", to: menu)
        } else {
            if let availableUpdate {
                add("Update Available · \(availableUpdate.version)…", #selector(showAvailableUpdate), to: menu)
            }
            add(checkingForUpdates ? "Checking for Updates…" : "Check for Updates…",
                #selector(checkForUpdatesFromMenu), to: menu, enabled: !checkingForUpdates && appVersion != nil)
        }
        let quit = add("Quit \(appName)", #selector(quitApp), to: menu, enabled: !installingUpdate)
        quit.keyEquivalent = "q"
    }

    @discardableResult
    private func add(_ title: String, _ action: Selector? = nil, to menu: NSMenu,
                     value: Any? = nil, enabled: Bool = true) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = value
        item.isEnabled = action != nil && enabled
        menu.addItem(item)
        return item
    }

    private func submenu(_ title: String, of menu: NSMenu) -> NSMenu {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let child = NSMenu(title: title)
        child.autoenablesItems = false
        item.submenu = child
        menu.addItem(item)
        return child
    }

    private func addPresetPicker(to menu: NSMenu) {
        let checkboxes = presets.map { preset in
            let checkbox = NSButton(checkboxWithTitle: preset.name, target: self, action: #selector(togglePreset))
            checkbox.identifier = NSUserInterfaceItemIdentifier(preset.id)
            checkbox.state = enabled.contains(preset.id) ? .on : .off
            return checkbox
        }
        let rows = NSStackView(views: checkboxes)
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 6
        let padding = NSEdgeInsets(top: 9, left: 13, bottom: 9, right: 13)
        let size = rows.fittingSize
        let view = NSView(frame: NSRect(x: 0, y: 0, width: ceil(size.width) + padding.left + padding.right,
                                        height: ceil(size.height) + padding.top + padding.bottom))
        rows.frame = NSRect(x: padding.left, y: padding.bottom, width: ceil(size.width), height: ceil(size.height))
        view.addSubview(rows)
        // Embedded checkbox actions keep the menu tracking while selections change.
        let picker = NSMenuItem()
        picker.view = view
        menu.addItem(picker)
    }

    private func intervalName(_ value: Int) -> String {
        "\(value) \(value == 1 ? "minute" : "minutes")"
    }

    @objc private func toggleRunning() {
        running.toggle()
        defaults.set(running, forKey: "running")
        if running { advance() }
        schedule()
    }

    @objc private func chooseKeyboard(_ item: NSMenuItem) {
        guard !busy, let id = item.representedObject as? UInt64,
              let device = devices.first(where: { $0.id == id }), device != target else { return }
        select(device)
    }

    @objc private func retryConnection() {
        if !busy, !probing { select(target) }
    }

    @objc private func nextPreset() {
        advance()
        schedule()
    }

    @objc private func togglePreset(_ checkbox: NSButton) {
        guard let id = checkbox.identifier?.rawValue, presets.contains(where: { $0.id == id }) else { return }
        if checkbox.state == .on {
            enabled.insert(id)
        } else {
            enabled.remove(id)
        }
        bag = []
        if running, !enabled.isEmpty, last.map({ enabled.contains($0) }) != true {
            advance()
        }
        schedule()
    }

    @objc private func previewPreset(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String,
              let preset = presets.first(where: { $0.id == id }) else { return }
        apply(preset)
        schedule()
    }

    @objc private func setBrightness(_ item: NSMenuItem) {
        guard let name = item.representedObject as? String, let choice = Brightness(rawValue: name) else { return }
        brightness = choice
        defaults.set(choice.rawValue, forKey: "brightness")
        if let last, let current = presets.first(where: { $0.id == last }) {
            apply(current, consume: false)
        }
    }

    @objc private func setInterval(_ item: NSMenuItem) {
        guard let value = item.representedObject as? Int else { return }
        saveInterval(value)
    }

    private func saveInterval(_ value: Int) {
        minutes = value
        defaults.set(value, forKey: "minutes")
        schedule()
    }

    @objc private func customInterval() {
        let field = NSTextField(string: String(minutes))
        field.frame = NSRect(x: 0, y: 0, width: 175, height: 24)
        let alert = NSAlert()
        alert.messageText = "Shuffle Interval"
        alert.informativeText = "Enter a whole number from 1 to 1,440 minutes."
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        while alert.runModal() == .alertFirstButtonReturn {
            if let value = Int(field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)),
               (1...1440).contains(value) {
                saveInterval(value)
                return
            }
            alert.informativeText = "Enter a valid whole number from 1 to 1,440."
        }
    }

    @objc private func toggleLogin() {
        guard #available(macOS 13.0, *) else { return }
        let service = SMAppService.mainApp
        let status = service.status
        do {
            if status == .enabled {
                try service.unregister()
                try loginLaunchAgent.disable()
            } else if loginLaunchAgent.isEnabled {
                try loginLaunchAgent.disable()
            } else if status == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
            } else {
                try loginLaunchAgent.enable()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't Change Start at Login"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "Open Login Items")
            let cancel = alert.addButton(withTitle: "Cancel")
            cancel.keyEquivalent = "\u{1b}"
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn {
                SMAppService.openSystemSettingsLoginItems()
            }
        }
    }

    @objc private func checkForUpdatesFromMenu() {
        checkForUpdates(showResult: true)
    }

    private func checkForUpdates(showResult: Bool) {
        guard !checkingForUpdates, updateWindow == nil, !updateScheduled, let appVersion else { return }
        checkingForUpdates = true
        AppUpdate.check(installedVersion: appVersion) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.checkingForUpdates = false
                if case .success(let update) = result {
                    self.availableUpdate = update
                }
                if showResult, self.updateWindow == nil, !self.updateScheduled {
                    self.showUpdateResult(result, installedVersion: appVersion)
                }
            }
        }
    }

    private func showUpdateResult(_ result: Result<AppUpdate?, Error>, installedVersion: String) {
        let alert = NSAlert()
        switch result {
        case .success(let update?):
            showUpdate(update, installedVersion: installedVersion)
            return
        case .success(nil):
            alert.messageText = "\(appName) Is Up to Date"
            alert.informativeText = "You're running version \(installedVersion)."
            alert.addButton(withTitle: "OK")
        case .failure(let error):
            alert.messageText = "Couldn't Check for Updates"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "OK")
        }
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc private func showAvailableUpdate() {
        guard let availableUpdate, let appVersion else { return }
        showUpdate(availableUpdate, installedVersion: appVersion)
    }

    private func showUpdate(_ update: AppUpdate, installedVersion: String) {
        let alert = NSAlert()
        alert.messageText = "\(appName) \(update.version) Is Available"
        alert.informativeText = update.download == nil
            ? "You're running version \(installedVersion). Open GitHub to download this release."
            : "You're running version \(installedVersion). Choose when to install after the download finishes."
        let notes = update.releaseNotes.isEmpty ? "No release notes were published." : update.releaseNotes
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 350, height: 160)
        scroll.borderType = .bezelBorder
        if let text = scroll.documentView as? NSTextView {
            text.isEditable = false
            text.font = .systemFont(ofSize: NSFont.systemFontSize)
            text.textContainerInset = NSSize(width: 8, height: 8)
            text.setAccessibilityLabel("Release Notes")
            text.string = notes
        }
        alert.accessoryView = scroll
        alert.addButton(withTitle: update.download == nil ? "View Release" : "Download and Install")
        let later = alert.addButton(withTitle: "Later")
        later.keyEquivalent = "\u{1b}"
        if update.download != nil {
            alert.addButton(withTitle: "View Release")
        }
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            if let download = update.download {
                downloadUpdate(download, version: update.version, installedVersion: installedVersion,
                               releaseURL: update.releaseURL)
            } else {
                NSWorkspace.shared.open(update.releaseURL)
            }
        } else if response == .alertThirdButtonReturn {
            NSWorkspace.shared.open(update.releaseURL)
        }
    }

    @objc private func raiseUpdateWindow() {
        NSApp.activate(ignoringOtherApps: true)
        updateWindow?.showWindow(nil)
    }

    @discardableResult
    private func showUpdateWindow(version: String) -> UpdateProgressWindow {
        let window = UpdateProgressWindow(version: version)
        updateWindow = window
        raiseUpdateWindow()
        return window
    }

    private func downloadUpdate(_ download: AppUpdate.Download, version: String, installedVersion: String, releaseURL: URL) {
        guard updateWindow == nil, !updateScheduled else { return }
        let window = showUpdateWindow(version: version)
        window.onClose = { [weak self] in
            self?.updateDownload?.cancel()
            self?.downloadedUpdate?.discard()
            self?.closeUpdateWindow()
        }
        updateDownload = UpdateInstaller.download(download, version: version, installedVersion: installedVersion,
                                                  progress: { [weak window] fraction in
            DispatchQueue.main.async { window?.showProgress(fraction) }
        }, completion: { [weak self, weak window] result in
            DispatchQueue.main.async {
                guard let self, let window, self.updateWindow === window else {
                    if case .success(let update) = result { update.discard() }
                    return
                }
                self.updateDownload = nil
                switch result {
                case .success(let update):
                    self.downloadedUpdate = update
                    window.showReady()
                    window.onInstall = { [weak self] in self?.installUpdate(update, releaseURL: releaseURL) }
                    window.onDefer = { [weak self] in self?.scheduleUpdate(update, releaseURL: releaseURL) }
                case .failure(let error):
                    self.closeUpdateWindow()
                    self.showUpdateError("Couldn't Download the Update", error: error, releaseURL: releaseURL)
                }
            }
        })
    }

    private func scheduleUpdate(_ update: UpdateInstaller.PreparedUpdate, releaseURL: URL) {
        do {
            defaults.set(try PropertyListEncoder().encode(update), forKey: scheduledUpdateKey)
            updateScheduled = true
            closeUpdateWindow()
        } catch {
            showUpdateError("Couldn't Schedule the Update", error: error, releaseURL: releaseURL)
        }
    }

    private func installUpdate(_ update: UpdateInstaller.PreparedUpdate, releaseURL: URL?) {
        guard !installingUpdate else { return }
        installingUpdate = true
        updateWindow?.showInstalling()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try UpdateInstaller.install(update, installedApp: .main) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.installingUpdate = false
                self.closeUpdateWindow()
                switch result {
                case .success:
                    NSApp.terminate(nil)
                case .failure(let error):
                    self.showUpdateError("Couldn't Install the Update", error: error, releaseURL: releaseURL)
                }
            }
        }
    }

    private func closeUpdateWindow() {
        updateWindow?.window?.orderOut(nil)
        updateWindow = nil
        updateDownload = nil
        downloadedUpdate = nil
    }

    private func showUpdateError(_ title: String, error: Error, releaseURL: URL?) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "OK")
        if releaseURL != nil { alert.addButton(withTitle: "View Release") }
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn, let releaseURL {
            NSWorkspace.shared.open(releaseURL)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        updateDownload?.cancel()
        downloadedUpdate?.discard()
    }

    @objc private func quitApp() {
        if !installingUpdate { NSApp.terminate(nil) }
    }
}

let app = NSApplication.shared
let shuffler = Shuffler()
app.delegate = shuffler
app.run()
