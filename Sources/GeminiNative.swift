import AppKit
import ApplicationServices

enum GeminiNative {
    private static let bundleID = "com.google.GeminiMacOS"
    private static let provider = "Gemini App"
    private static let quotaTitles = ["用量限额", "用量限制", "用量上限", "Usage limits", "Usage Limits"]
    private static let generalTitles = ["常规", "一般", "General"]
    private static let settingsChoices = ["设置…", "設定…", "Settings…", "Preferences…"]
    private static let locales = ["zh_CN", "zh_TW", "zh_HK", "en"]

    private static func value(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, key as CFString, &v) == .success ? v : nil
    }
    private static func string(_ e: AXUIElement, _ key: String) -> String { value(e, key) as? String ?? "" }
    private static func children(_ e: AXUIElement) -> [AXUIElement] { value(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
    private static func search(_ e: AXUIElement, depth: Int = 0, _ check: (AXUIElement) -> Bool) -> AXUIElement? {
        guard depth < 13 else { return nil }
        if check(e) { return e }
        for child in children(e) {
            if let found = search(child, depth: depth + 1, check) { return found }
        }
        return nil
    }
    private static func row(_ window: AXUIElement, named titles: [String]) -> AXUIElement? {
        guard let outline = search(window, { string($0, kAXRoleAttribute) == kAXOutlineRole }) else { return nil }
        for row in children(outline) where string(row, kAXRoleAttribute) == kAXRowRole {
            if search(row, { e in
                [kAXTitleAttribute,kAXDescriptionAttribute,kAXValueAttribute].contains { titles.contains(string(e, $0)) }
            }) != nil { return row }
        }
        return nil
    }
    private static func settingsTitles(_ url: URL?) -> Set<String> {
        var titles = Set(quotaTitles + generalTitles + ["Settings","设置","設定"])
        guard let url else { return titles }
        for loc in locales {
            let f = url.appendingPathComponent("Contents/Resources/\(loc).lproj/App.strings")
            guard let bytes = try? Data(contentsOf: f),
                  let dict = (try? PropertyListSerialization.propertyList(from: bytes, format: nil)) as? [String:String] else { continue }
            for (k,v) in dict where k.hasPrefix("SETTINGS_STATE_") { titles.insert(v) }
        }
        return titles
    }
    private static func settings(_ app: AXUIElement, titles: Set<String>) -> AXUIElement? {
        let wins = value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
        return wins.first { titles.contains(string($0, kAXTitleAttribute)) && row($0, named: quotaTitles) != nil }
    }
    private static func openSettings(_ app: AXUIElement) -> Bool {
        guard let bar = value(app, kAXMenuBarAttribute) else { return false }
        for top in children(bar as! AXUIElement) where string(top, kAXTitleAttribute) == "Gemini" {
            for menu in children(top) {
                for item in children(menu) where settingsChoices.contains(string(item, kAXTitleAttribute)) {
                    return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
                }
            }
        }
        return false
    }
    private static func select(_ window: AXUIElement, _ titles: [String]) -> Bool {
        guard let item = row(window, named: titles) else { return false }
        return AXUIElementSetAttributeValue(item, kAXSelectedAttribute as CFString, kCFBooleanTrue) == .success
    }
    private static func pause(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }
    private static func wait<T>(_ seconds: Double, until f: () -> T?) -> T? {
        let end = ProcessInfo.processInfo.systemUptime + seconds
        repeat {
            if let result = f() { return result }
            pause(0.12)
        } while ProcessInfo.processInfo.systemUptime < end
        return nil
    }
    private static func unavailable(_ message: String) -> QuotaSnapshot {
        QuotaSnapshot(provider: provider, status: "unavailable", message: message, observedAt: nil, items: [])
    }

    static func read(interactive: Bool) -> QuotaSnapshot {
        guard AXIsProcessTrusted() else { return unavailable("需允许辅助功能以读取 Gemini App 的「用量限额」。") }
        let running = { NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first }
        let previous = NSWorkspace.shared.frontmostApplication
        var instance = running()
        if instance == nil, interactive, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            NSWorkspace.shared.openApplication(at: url, configuration: config) { _,_ in }
            instance = wait(5, until: running)
        }
        guard let instance else { return unavailable("Gemini App 未运行。点同步可打开官方用量页。") }
        let app = AXUIElementCreateApplication(instance.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 1.0)
        let titles = settingsTitles(instance.bundleURL)
        var panel = settings(app, titles: titles)
        var created = false
        var activated = false
        defer {
            if created, let panel {
                _ = AXUIElementSetAttributeValue(panel, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
            }
            if activated, let previous, previous.processIdentifier != instance.processIdentifier,
               NSWorkspace.shared.frontmostApplication?.processIdentifier == instance.processIdentifier {
                previous.activate(options: [])
            }
        }
        if panel == nil, interactive {
            instance.activate(options: [])
            activated = true
            pause(0.25)
            panel = settings(app, titles: titles)
            if panel == nil, openSettings(app) {
                panel = wait(4) { settings(app, titles: titles) }
                created = panel != nil
            }
        }
        guard let panel else { return unavailable("点同步打开 Gemini App 的「用量限额」，即可读取。") }
        let onQuotaPage = { quotaTitles.contains(string(panel, kAXTitleAttribute)) }
        let minimized = (value(panel, kAXMinimizedAttribute) as? NSNumber)?.boolValue ?? false
        var requested = false
        if onQuotaPage(), minimized || interactive {
            // Reselecting the read-only pane triggers Gemini's own refresh. Do this
            // only in a minimized panel or in response to an explicit sync.
            if select(panel, generalTitles),
               wait(1, until: { generalTitles.contains(string(panel,kAXTitleAttribute)) ? true : nil }) != nil {
                // SwiftUI updates its pane contents after the AX window title.
                pause(0.21)
                requested = select(panel, quotaTitles)
            }
        } else if !onQuotaPage(), interactive {
            requested = select(panel, quotaTitles)
        }
        guard onQuotaPage() || (requested && wait(2, until: { onQuotaPage() ? true : nil }) != nil) else {
            return unavailable("点同步可读取 Gemini 官方用量页。")
        }
        var last: QuotaSnapshot?
        let end = ProcessInfo.processInfo.systemUptime + (requested ? 4 : 0)
        repeat {
            let lines = quotaLines(panel)
            if let snapshot = parsed(lines: lines, refreshed: requested) {
                last = snapshot
                if !requested || (snapshot.observedAt ?? 0) > Date().timeIntervalSince1970 - 60 { return snapshot }
            }
            if ProcessInfo.processInfo.systemUptime >= end { break }
            pause(0.28)
        } while onQuotaPage()
        return last ?? unavailable("Gemini 的用量页暂未返回额度。")
    }

    // Read only static labels in the usage pane. Ignore the sidebar, account
    // information, the text of conversations and controls for purchasing credits.
    private static func quotaLines(_ window: AXUIElement) -> [String] {
        guard quotaTitles.contains(string(window, kAXTitleAttribute)) else { return [] }
        var lines: [String] = []
        _ = search(window, { node in
            if string(node, kAXRoleAttribute) == kAXStaticTextRole {
                let text = string(node, kAXValueAttribute)
                if !text.isEmpty { lines.append(text) }
            }
            return false
        })
        return lines
    }

    private static func captures(_ text: String, _ pattern: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<m.numberOfRanges).map {
            Range(m.range(at: $0), in: text).map { String(text[$0]) } ?? ""
        }
    }
    private static func age(_ lines: [String]) -> Int? {
        for line in lines {
            if ["更新时间：刚刚","更新時間：剛剛","Updated just now"].contains(line) { return 0 }
            let patterns = [#"^更新[时時][间間][:：]\s*(\d+)\s*(?:分钟|分鐘)前$"#,
                            #"^Updated\s+(\d+)\s+min(?:utes?)?\s+ago$"#]
            for pattern in patterns {
                if let v = captures(line,pattern)?.first, let n = Int(v) { return n }
            }
        }
        return nil
    }

    static func parsed(lines: [String], refreshed: Bool, now: Date = Date()) -> QuotaSnapshot? {
        let minutes = age(lines)
        let sourceDate = minutes.map { now.addingTimeInterval(-Double($0) * 60) }
        var found: [QuotaItem] = []
        var current: (id:String,label:String)?
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let lc = line.lowercased()
            if ["当前用量","目前用量","目前使用量","current usage","current session","5-hour usage","5-hour limit"].contains(lc) {
                current = ("current", "5 小时"); continue
            }
            if ["每周限额","每週限額","每週限制","每週用量限制","weekly limit","weekly usage","weekly limits"].contains(lc) {
                current = ("weekly", "每周"); continue
            }
            if let section = current {
                let used = captures(line,#"^(?:已使用|已用)\s*([0-9]{1,3})\s*[%％]$"#)?.first
                         ?? captures(line,#"^([0-9]{1,3})\s*%\s+used$"#)?.first
                if let used, let n = Int(used), (0...100).contains(n) {
                    if !found.contains(where: { $0.id == section.id }) {
                        found.append(QuotaItem(id: section.id, label: section.label, percent: Double(100-n), resetAt: nil,
                                               detail: "Gemini App 已使用 \(n)%。"))
                    }
                    current = nil
                }
            } else if !found.isEmpty, lc.hasPrefix("重置时间") || lc.hasPrefix("重設時間") || lc.hasPrefix("resets ") {
                let index = found.count - 1
                found[index].resetAt = resetTime(line, weekly:found[index].id=="weekly", at:sourceDate ?? now)
                if found[index].resetAt == nil { found[index].detail += " " + line }
                if let reset = found[index].resetAt, reset <= now.timeIntervalSince1970 {
                    found[index].percent = nil
                    found[index].detail += " 上次记录的周期已结束。"
                }
            }
        }
        guard !found.isEmpty else { return nil }
        let recent = refreshed && minutes.map { $0 <= 5 } == true
                    && found.contains { $0.percent != nil }
        return QuotaSnapshot(provider: provider, status: recent ? "ok" : "stale",
                             message: recent ? "来自 Gemini App 官方用量页。" : "Gemini 官方用量页的上次读数。",
                             observedAt: sourceDate?.timeIntervalSince1970, items: found)
    }

    private static func resetTime(_ raw: String, weekly: Bool, at now:Date) -> Double? {
        let calendar = Calendar.current
        var components = calendar.dateComponents([.year,.month,.day], from: now)
        if weekly {
            // The zh-CN pane concatenates the day and the zero-padded time, e.g. “12月 113:00”.
            guard let parts = captures(raw,#"(\d{1,2})\s*月\s*(\d{1,2})\s*[日號号]?\s*([0-2]\d):([0-5]\d)$"#),
                  let month = Int(parts[0]), let day = Int(parts[1]), let hour = Int(parts[2]), hour < 24,
                  let minute = Int(parts[3]) else { return nil }
            components.month = month; components.day = day; components.hour = hour; components.minute = minute
            guard var date = calendar.date(from: components) else { return nil }
            if date < now, let nextYear = calendar.date(byAdding: .year, value: 1, to: date) { date = nextYear }
            return (0...8*86400).contains(date.timeIntervalSince(now)) ? date.timeIntervalSince1970 : nil
        }
        guard let p = captures(raw,#"(?:[:：]|\bat\s+)\s*([0-2]?\d):([0-5]\d)$"#),
              let h = Int(p[0]), h < 24, let m = Int(p[1]) else { return nil }
        components.hour = h; components.minute = m
        guard var date = calendar.date(from: components) else { return nil }
        if date < now, let next = calendar.date(byAdding:.day,value:1,to:date) { date = next }
        return (0...6*3600).contains(date.timeIntervalSince(now)) ? date.timeIntervalSince1970 : nil
    }
}
