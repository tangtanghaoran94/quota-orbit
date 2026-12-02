import AppKit
import ApplicationServices

final class DesktopPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class QuotaApp: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let size = NSSize(width: 320, height: 474)
    var panel: DesktopPanel!
    var card: QuotaCardView!
    var snapshots: [String: QuotaSnapshot] = [:]
    var pending = Set<String>()
    var timer: Timer?
    var geminiPermissionTimer: Timer?
    var wantsGeminiSync = false
    let placement = WidgetPlacement()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let rect = NSRect(origin: .zero, size: size)
        panel = DesktopPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        panel.title = "额度仪表"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.acceptsMouseMovedEvents = true
        panel.level = .init(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        card = QuotaCardView(frame: rect)
        panel.contentView = card
        card.onRefresh = { [weak self] in self?.refresh() }
        card.onOpenGeminiUsage = { [weak self] in self?.syncGemini() }
        card.onDrag = { [weak self] event in
            guard let self else { return }
            self.placement.drag(self.panel, with: event)
        }
        card.onTogglePositionLock = { [weak self] in self?.togglePositionLock() }
        card.onMenu = { [weak self] event in self?.showMenu(event) }
        adjustToScreens()
        panel.delegate = self
        panel.orderFrontRegardless()
        for (provider, _) in QuotaReader.sources {
            snapshots[provider] = QuotaCache.lastReading(provider, message: "正在读取最新额度。")
        }
        publish()
        refresh()
        let timer = Timer(timeInterval: 300, repeats: true) { [weak self] _ in self?.refresh() }
        timer.tolerance = 15
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refresh),
            name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(adjustToScreens),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func publish() {
        card.update(QuotaReader.sources.compactMap { snapshots[$0.0] })
        card.setRefreshing(!pending.isEmpty)
    }

    @objc func refresh() {
        for (provider, script) in QuotaReader.sources {
            if provider == "Gemini App", wantsGeminiSync, AXIsProcessTrusted() {
                attemptGeminiSync()
            } else {
                read(provider: provider, script: script)
            }
        }
    }

    @objc private func syncGemini() {
        wantsGeminiSync = true
        if AXIsProcessTrusted() {
            attemptGeminiSync()
            return
        }
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        geminiPermissionTimer?.invalidate()
        let deadline = Date().addingTimeInterval(180)
        geminiPermissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            if AXIsProcessTrusted() {
                timer.invalidate()
                self?.attemptGeminiSync()
            } else if Date() >= deadline {
                timer.invalidate()
            }
        }
    }

    private func attemptGeminiSync() {
        guard wantsGeminiSync, !pending.contains("Gemini App"), AXIsProcessTrusted() else { return }
        wantsGeminiSync = false
        read(provider: "Gemini App", script: nil, interactive: true)
    }

    @objc private func viewGeminiUsage() {
        NSWorkspace.shared.open(URL(string: "https://gemini.google.com/usage")!)
    }

    private func read(provider: String, script: String?, interactive: Bool = false) {
        guard pending.insert(provider).inserted else { return }
        card.setRefreshing(true)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let reading = QuotaReader.read(provider: provider, script: script, interactive: interactive)
            let snapshot: QuotaSnapshot
            if reading.status == "ok" {
                QuotaCache.save(reading)
                snapshot = reading
            } else if !reading.items.isEmpty {
                QuotaCache.save(reading)
                snapshot = QuotaCache.lastReading(provider, message: reading.message)
                    ?? QuotaReader.unavailable(provider, "Gemini 用量页尚未返回近期数据。")
            } else {
                snapshot = QuotaCache.lastReading(provider, message: reading.message) ?? reading
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.snapshots[provider] = snapshot
                self.pending.remove(provider)
                self.publish()
                if provider == "Gemini App" { self.attemptGeminiSync() }
            }
        }
    }

    func showPlacementState() {
        panel.isMovable = !placement.isLocked
        card.positionLocked = placement.isLocked
    }

    @objc func adjustToScreens() {
        placement.restore(panel)
        showPlacementState()
    }

    @objc func togglePositionLock() {
        placement.setLocked(!placement.isLocked, in: panel)
        showPlacementState()
    }

    @objc func chooseCorner(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let corner = WidgetPlacement.Corner(rawValue: raw) else { return }
        placement.pin(corner, in: panel)
        showPlacementState()
    }

    @objc func alignToGrid() {
        placement.pinToGrid(panel)
        showPlacementState()
    }

    func showMenu(_ event: NSEvent) {
        let menu = NSMenu()
        menu.addItem(withTitle: "刷新额度", action: #selector(refresh), keyEquivalent: "").target = self
        menu.addItem(withTitle: "查看 Gemini App 官方用量页", action: #selector(viewGeminiUsage), keyEquivalent: "").target = self
        menu.addItem(.separator())
        let lockItem = menu.addItem(withTitle: "锁定当前位置", action: #selector(togglePositionLock), keyEquivalent: "")
        lockItem.state = placement.isLocked ? .on : .off
        lockItem.target = self
        let positionMenu = NSMenu()
        let corners: [(WidgetPlacement.Corner, String)] = [(.topLeft, "左上角"), (.topRight, "右上角"),
                                                           (.bottomLeft, "左下角"), (.bottomRight, "右下角")]
        for (corner, title) in corners {
            let item = positionMenu.addItem(withTitle: title, action: #selector(chooseCorner(_:)), keyEquivalent: "")
            item.representedObject = corner.rawValue
            item.state = placement.corner == corner ? .on : .off
            item.target = self
        }
        positionMenu.addItem(.separator())
        let grid = positionMenu.addItem(withTitle: "对齐到最近的卡片格点", action: #selector(alignToGrid), keyEquivalent: "")
        grid.state = placement.isOnGrid ? .on : .off
        grid.target = self
        let position = menu.addItem(withTitle: "固定到", action: nil, keyEquivalent: "")
        position.submenu = positionMenu
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出额度仪表", action: #selector(quit), keyEquivalent: "").target = self
        NSMenu.popUpContextMenu(menu, with: event, for: card)
    }

    @objc func quit() { NSApp.terminate(nil) }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        panel.orderFrontRegardless()
        refresh()
        return false
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = QuotaApp()
app.delegate = delegate
app.run()
