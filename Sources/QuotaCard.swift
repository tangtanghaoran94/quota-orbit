import AppKit

struct QuotaItem: Codable {
    var id: String
    var label: String
    var percent: Double?
    var resetAt: Double?
    var detail: String
}

struct QuotaSnapshot: Codable {
    var provider: String
    var status: String
    var message: String
    var observedAt: Double?
    var items: [QuotaItem]
}

private extension NSColor {
    convenience init(rgb: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
                  green: CGFloat((rgb >> 8) & 255) / 255,
                  blue: CGFloat(rgb & 255) / 255, alpha: alpha)
    }
}

private enum Ink {
    static let text = NSColor(rgb: 0xf0f3f1)
    static let secondary = NSColor(rgb: 0xb3bcb8)
    static let quiet = NSColor(rgb: 0x98a29f)
    static let line = NSColor.white.withAlphaComponent(0.085)
    static let track = NSColor(rgb: 0x454c49)
    static let green = NSColor(rgb: 0x65e890)
    static let mint = NSColor(rgb: 0x70dfb1)
    static let sky = NSColor(rgb: 0x93c1ff)
    static let amber = NSColor(rgb: 0xeab575)

    static func accent(for provider: String) -> NSColor {
        switch provider {
        case "Codex": return green
        case "Gemini App": return sky
        default: return mint
        }
    }
}

// A native button supplies hit testing, keyboard navigation and VoiceOver. The
// card paints controls together to keep the circles aligned on Retina displays.
private final class CardButton: NSButton {
    var perform: (() -> Void)?
    var openMenu: ((NSEvent) -> Void)?

    init(_ frame: NSRect, _ label: String, _ perform: @escaping () -> Void) {
        self.perform = perform
        super.init(frame: frame)
        title = ""
        isBordered = false
        isTransparent = true
        setButtonType(.momentaryChange)
        setAccessibilityLabel(label)
        toolTip = label
        target = self
        action = #selector(invoke)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }
    @objc private func invoke() { perform?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func rightMouseDown(with event: NSEvent) { openMenu?(event) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

final class QuotaCardView: NSView {
    var onRefresh: (() -> Void)?
    var onDrag: ((NSEvent) -> Void)?
    var onMenu: ((NSEvent) -> Void)?
    var onTogglePositionLock: (() -> Void)?
    var onOpenGeminiUsage: (() -> Void)?
    var positionLocked = true {
        didSet { if oldValue != positionLocked { rebuild() } }
    }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private let providers = ["Codex", "Antigravity", "Gemini App"]
    private var sources: [String: QuotaSnapshot] = [:]
    private var pages: [String: Int] = [:]
    private var selection: (provider: String, itemID: String?)?
    private var controls: [NSView] = []
    private var previousSize = NSSize.zero
    private var busy = false
    private var spinner: Timer?
    private let side: CGFloat = 18
    private let bodyTop: CGFloat = 50
    private let foot: CGFloat = 34

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(false)
        appearance = NSAppearance(named: .darkAqua)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }
    deinit { spinner?.invalidate() }

    func update(_ snapshots: [QuotaSnapshot]) {
        sources.removeAll(keepingCapacity: true)
        for data in snapshots { sources[data.provider] = data }
        for name in providers {
            pages[name] = min(pages[name] ?? 0, pageCount(name) - 1)
        }
        setRefreshing(false)
        rebuild()
    }

    func setRefreshing(_ value: Bool) {
        guard busy != value else { return }
        busy = value
        spinner?.invalidate()
        spinner = nil
        if value {
            let t = Timer(timeInterval: 0.10, repeats: true) { [weak self] _ in
                self?.needsDisplay = true
            }
            RunLoop.main.add(t, forMode: .common)
            spinner = t
        }
        needsDisplay = true
    }

    private func snapshot(_ name: String) -> QuotaSnapshot {
        sources[name] ?? QuotaSnapshot(provider: name, status: "unavailable",
                                      message: "等待读取应用的额度。", observedAt: nil, items: [])
    }

    private func pageCount(_ name: String) -> Int {
        max(1, ((sources[name]?.items.count ?? 0) + 1) / 2)
    }

    private func visibleItems(_ name: String) -> [QuotaItem] {
        let offset = (pages[name] ?? 0) * 2
        return Array(snapshot(name).items.dropFirst(offset).prefix(2))
    }

    private func pageTitle(_ name: String) -> String {
        let items = visibleItems(name)
        if name == "Antigravity", !items.isEmpty {
            for period in ["5 小时", "每周"] where items.allSatisfy({ $0.label.hasSuffix(" · " + period) }) {
                return period
            }
        }
        return "\((pages[name] ?? 0) + 1)/\(pageCount(name))"
    }

    private func row(_ index: Int) -> NSRect {
        let h = (bounds.height - bodyTop - foot) / CGFloat(providers.count)
        return NSRect(x: side, y: bodyTop + CGFloat(index) * h,
                      width: bounds.width - 2 * side, height: h)
    }

    private func arrow(_ rect: NSRect, next: Bool) -> NSRect {
        NSRect(x: rect.maxX - (next ? 23 : 90), y: rect.minY + 2, width: 23, height: 26)
    }

    private func usageLinkFrame(in rect: NSRect) -> NSRect {
        let hasPager = pageCount("Gemini App") > 1
        let width: CGFloat = hasPager ? 24 : 67
        return NSRect(x: rect.maxX - width - (hasPager ? 90 : 0),
                      y: rect.minY + 2, width: width, height: 26)
    }

    private func body(_ rect: NSRect, index: Int, count: Int) -> NSRect {
        let w = rect.width / CGFloat(max(1, count))
        return NSRect(x: rect.minX + CGFloat(index) * w, y: rect.minY + 30,
                      width: w, height: rect.height - 32)
    }

    private func refreshFrame() -> NSRect {
        NSRect(x: bounds.width - side - 27, y: 13, width: 27, height: 27)
    }

    private func lockFrame() -> NSRect { refreshFrame().offsetBy(dx: -34, dy: 0) }

    private func button(_ rect: NSRect, _ title: String, _ action: @escaping () -> Void) {
        let b = CardButton(rect, title, action)
        b.openMenu = { [weak self] event in self?.onMenu?(event) }
        addSubview(b)
        controls.append(b)
    }

    private func rebuild() {
        controls.forEach { $0.removeFromSuperview() }
        controls.removeAll()
        previousSize = bounds.size
        guard bounds.width > 0 && bounds.height > 0 else { return }
        button(lockFrame().insetBy(dx: -2, dy: -2), positionLocked ? "解锁位置以拖动卡片" : "锁定当前位置") { [weak self] in
            self?.onTogglePositionLock?()
        }
        button(refreshFrame().insetBy(dx: -2, dy: -2), "刷新额度") { [weak self] in
            guard let self, !self.busy else { return }
            self.onRefresh?()
        }
        if let selected = selection {
            button(NSRect(x: 11, y: 10, width: 34, height: 34), "返回额度概览") { [weak self] in
                self?.selection = nil
                self?.rebuild()
            }
            addDetailText(for: selected.provider, id: selected.itemID)
        } else {
            for (index, name) in providers.enumerated() {
                let rect = row(index)
                if name == "Gemini App" {
                    button(usageLinkFrame(in: rect), "同步 Gemini App 用量") { [weak self] in
                        self?.onOpenGeminiUsage?()
                    }
                }
                if pageCount(name) > 1 {
                    for next in [false, true] {
                        button(arrow(rect, next: next), name + (next ? " 下一页" : " 上一页")) { [weak self] in
                            guard let self else { return }
                            let n = self.pageCount(name)
                            self.pages[name] = ((self.pages[name] ?? 0) + (next ? 1 : n - 1)) % n
                            self.rebuild()
                        }
                    }
                }
                let items = visibleItems(name)
                let slots: [QuotaItem?] = items.isEmpty ? [nil] : items.map { Optional($0) }
                for (slot, item) in slots.enumerated() {
                    var caption = item.map { "\($0.label) · \(percentage($0.percent))" } ?? "额度获取状态"
                    if snapshot(name).status == "stale" { caption += " · 上次记录" }
                    button(body(rect, index: slot, count: slots.count), "\(name) · \(caption) · 查看详情") { [weak self] in
                        self?.selection = (name, item?.id)
                        self?.rebuild()
                    }
                }
            }
        }
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    override func layout() {
        super.layout()
        if previousSize != bounds.size { rebuild() }
    }

    override func mouseDown(with event: NSEvent) { onDrag?(event) }
    override func rightMouseDown(with event: NSEvent) { onMenu?(event) }

    private func text(_ string: String, _ rect: NSRect, _ font: NSFont, _ color: NSColor,
                      align: NSTextAlignment = .left, wrap: Bool = false) {
        let p = NSMutableParagraphStyle()
        p.alignment = align
        p.lineBreakMode = wrap ? .byWordWrapping : .byTruncatingTail
        (string as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                  attributes: [.font: font, .foregroundColor: color, .paragraphStyle: p])
    }

    private func mark(_ symbol: String, in rect: NSRect, size: CGFloat, color: NSColor) {
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold)
            .applying(.init(paletteColors: [color]))
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return }
        let target = NSRect(x: rect.midX - image.size.width / 2, y: rect.midY - image.size.height / 2,
                            width: image.size.width, height: image.size.height)
        image.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private func line(y: CGFloat) {
        Ink.line.setFill()
        NSBezierPath(rect: NSRect(x: side, y: floor(y), width: bounds.width - 2 * side, height: 0.65)).fill()
    }

    private func fmt(_ seconds: Double, short: Bool = false) -> String {
        guard seconds.isFinite, seconds > 0 else { return "未知" }
        let date = Date(timeIntervalSince1970: seconds)
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        let sameDay = Calendar.current.isDateInToday(date)
        df.dateFormat = short && sameDay ? "HH:mm" : "M月d日 HH:mm"
        return df.string(from: date)
    }

    private func percentNumber(_ value: Double?) -> String {
        guard let value, value.isFinite, (0...100).contains(value) else { return "—" }
        if value > 0 && value < 1 { return "<1" }
        if value > 99 && value < 100 { return ">99" }
        if value == value.rounded() { return String(Int(value)) }
        return String(format: "%.1f", value)
    }
    private func percentage(_ number: Double?) -> String {
        let digits = percentNumber(number)
        return digits == "—" ? "暂无数据" : digits + "%"
    }

    private func ring(_ center: CGPoint, radius: CGFloat, value: Double?, for name: String, stale: Bool) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let digits = percentNumber(value)
        let known = digits != "—"
        let width: CGFloat = 5.4
        ctx.saveGState()
        ctx.setLineWidth(width)
        ctx.setLineCap(.round)
        ctx.setStrokeColor(Ink.track.cgColor)
        if !known { ctx.setLineDash(phase: 0, lengths: [1.4, 4.8]) }
        ctx.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius,
                                     width: 2 * radius, height: 2 * radius))
        if known, let value, value > 0 {
            let tint = stale ? Ink.quiet : (value <= 15 ? Ink.amber : Ink.accent(for: name))
            ctx.setLineDash(phase: 0, lengths: [])
            ctx.setStrokeColor(tint.cgColor)
            ctx.addArc(center: center, radius: radius, startAngle: -.pi / 2,
                       endAngle: -.pi / 2 + 2 * .pi * value / 100, clockwise: false)
            ctx.strokePath()
        }
        ctx.restoreGState()
        let numberSize: CGFloat = known && digits.count > 3 ? 17 : 22
        let font = NSFont.monospacedDigitSystemFont(ofSize: numberSize, weight: .semibold)
        let pct = NSFont.systemFont(ofSize: 10, weight: .semibold)
        let s = NSMutableAttributedString(string: digits, attributes: [.font: font, .foregroundColor: known ? Ink.text : Ink.quiet])
        if known {
            s.append(NSAttributedString(string: "%", attributes: [.font: pct, .foregroundColor: Ink.secondary,
                                                                    .baselineOffset: 1.0]))
        }
        let measured = s.size()
        s.draw(at: NSPoint(x: center.x - measured.width / 2, y: center.y - measured.height / 2 - 0.5))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        cg.saveGState()
        let plate = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.65, dy: 0.65), xRadius: 25, yRadius: 25)
        plate.addClip()
        NSGradient(colors: [NSColor(rgb: 0x333936), NSColor(rgb: 0x262b29), NSColor(rgb: 0x212524)])?
            .draw(in: bounds, angle: 68)
        cg.restoreGState()
        NSColor.white.withAlphaComponent(0.16).setStroke()
        plate.lineWidth = 0.85
        plate.stroke()

        if selection != nil {
            mark("chevron.left", in: NSRect(x: 14, y: 14, width: 24, height: 24), size: 13, color: Ink.text)
        }
        let titleX = selection == nil ? side : 43
        text(selection == nil ? "模型额度" : "额度详情",
             NSRect(x: titleX, y: 14, width: 180, height: 26),
             .systemFont(ofSize: 18, weight: .semibold), Ink.text)
        let refresh = refreshFrame()
        NSColor.white.withAlphaComponent(0.068).setFill()
        NSBezierPath(ovalIn: refresh).fill()
        NSBezierPath(ovalIn: lockFrame()).fill()
        mark(positionLocked ? "lock.fill" : "lock.open", in: lockFrame(), size: 11,
             color: positionLocked ? Ink.mint : Ink.secondary)
        if busy {
            cg.saveGState()
            cg.setStrokeColor(Ink.secondary.cgColor)
            cg.setLineWidth(1.7)
            cg.setLineCap(.round)
            let start = CGFloat(Date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.1)) / 1.1 * 2 * .pi
            cg.addArc(center: NSPoint(x: refresh.midX, y: refresh.midY), radius: 6,
                      startAngle: start, endAngle: start + .pi * 1.4, clockwise: false)
            cg.strokePath()
            cg.restoreGState()
        } else {
            mark("arrow.clockwise", in: refresh, size: 12, color: Ink.secondary)
        }
        line(y: bodyTop)
        if let selected = selection {
            drawDetailHeader(for: selected.provider, id: selected.itemID)
        } else {
            for (index, name) in providers.enumerated() {
                let rect = row(index)
                if index > 0 { line(y: rect.minY) }
                drawSource(name, in: rect)
            }
        }
        drawFooter()
    }

    private func drawSource(_ name: String, in rect: NSRect) {
        let data = snapshot(name)
        let stale = data.status == "stale"
        let iconFrame = NSRect(x: rect.minX, y: rect.minY + 6, width: 17, height: 17)
        let symbol = name == "Gemini App" ? "sparkle" : (name == "Codex" ? "terminal" : "sparkles")
        mark(symbol, in: iconFrame, size: 12, color: Ink.accent(for: name))
        let nameFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
        text(name, NSRect(x: rect.minX + 23, y: rect.minY + 6, width: 115, height: 19), nameFont, Ink.text)
        if stale {
            let width = (name as NSString).size(withAttributes: [.font: nameFont]).width
            text("上次记录", NSRect(x: rect.minX + 30 + ceil(width), y: rect.minY + 7,
                                 width: 63, height: 16), .systemFont(ofSize: 10.5), Ink.amber)
        }
        if name == "Gemini App" {
            let link = usageLinkFrame(in: rect)
            if link.width > 24 {
                text("同步", NSRect(x: link.minX, y: link.minY + 5, width: link.width - 17, height: 16),
                     .systemFont(ofSize: 11, weight: .medium), Ink.sky, align: .right)
            }
            let icon = NSRect(x: link.maxX - 16, y: link.minY, width: 16, height: link.height)
            mark("arrow.triangle.2.circlepath", in: icon, size: 10, color: Ink.sky)
        }
        if pageCount(name) > 1 {
            let left = arrow(rect, next: false), right = arrow(rect, next: true)
            mark("chevron.left", in: left, size: 9, color: Ink.secondary)
            mark("chevron.right", in: right, size: 9, color: Ink.secondary)
            text(pageTitle(name),
                 NSRect(x: left.maxX - 3, y: rect.minY + 8, width: right.minX - left.maxX + 6, height: 16),
                 .monospacedDigitSystemFont(ofSize: 10, weight: .medium), Ink.quiet, align: .center)
        }

        let items = visibleItems(name)
        if name == "Gemini App", items.isEmpty {
            let box = body(rect, index: 0, count: 1)
            let loading = sources[name] == nil && busy
            let title = loading ? "正在读取额度…" : "用量尚未同步"
            let message = sources[name]?.message ?? ""
            let description = message.isEmpty ? "点右上角的「同步」读取 Gemini App 用量。" : message
            text(title, NSRect(x: box.minX + 4, y: box.minY + 9, width: box.width - 8, height: 19),
                 .systemFont(ofSize: 13, weight: .semibold), Ink.text)
            text(description, NSRect(x: box.minX + 4, y: box.minY + 33, width: box.width - 8, height: box.height - 36),
                 .systemFont(ofSize: 11.5), Ink.secondary, wrap: true)
            return
        }
        let rad: CGFloat = min(32, (rect.height - 61) / 2)
        if items.count == 2 {
            for (index, item) in items.enumerated() {
                let box = body(rect, index: index, count: 2)
                ring(NSPoint(x: box.midX, y: box.minY + rad + 3), radius: rad,
                     value: item.percent, for: name, stale: stale)
                let titleY = box.minY + 2 * rad + 10
                text(item.label, NSRect(x: box.minX + 3, y: titleY, width: box.width - 6,
                                        height: max(14, box.maxY - titleY)),
                     .systemFont(ofSize: 11.5, weight: .medium), Ink.secondary, align: .center)
            }
        } else {
            let box = body(rect, index: 0, count: 1)
            let center = NSPoint(x: box.minX + box.width / 4, y: box.midY - 2)
            let item = items.first
            ring(center, radius: rad, value: item?.percent, for: name, stale: stale)
            let x = center.x + rad + 20
            let w = rect.maxX - x - 4
            let reading = sources[name] == nil && busy
            let title = item?.label ?? (reading ? "正在读取" : "暂无额度数据")
            text(title, NSRect(x: x, y: center.y - 28, width: w, height: 34),
                 .systemFont(ofSize: 13, weight: .semibold), Ink.text, wrap: true)
            let explanation: String
            if let reset = item?.resetAt { explanation = fmt(reset, short: true) + " 重置" }
            else if item != nil { explanation = "查看额度详情" }
            else if reading { explanation = "正在读取本机额度" }
            else { explanation = data.message.isEmpty ? "点按查看读取状态" : data.message }
            text(explanation, NSRect(x: x, y: center.y + 8, width: w, height: 34),
                 .systemFont(ofSize: 11.3), Ink.secondary, wrap: true)
        }
    }

    private func drawFooter() {
        line(y: bounds.height - foot)
        let updates = sources.values.compactMap { $0.observedAt }.filter { $0 > 0 }
        let label: String
        if busy { label = "正在刷新…" }
        else if let time = updates.max() { label = "最近读取 " + fmt(time, short: true) }
        else { label = "等待额度数据" }
        let allCurrent = providers.allSatisfy { sources[$0]?.status == "ok" }
        (allCurrent ? Ink.green : Ink.quiet).setFill()
        NSBezierPath(ovalIn: NSRect(x: side + 1, y: bounds.height - 19.5, width: 5, height: 5)).fill()
        text(label, NSRect(x: side + 13, y: bounds.height - 25, width: bounds.width - 35, height: 17),
             .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular), Ink.quiet)
    }

    private func drawDetailHeader(for name: String, id: String?) {
        let data = snapshot(name)
        let item = data.items.first { $0.id == id }
        let center = NSPoint(x: side + 43, y: 103)
        ring(center, radius: 35, value: item?.percent, for: name, stale: data.status == "stale")
        let x = center.x + 53
        text(name, NSRect(x: x, y: 73, width: bounds.width - x - side, height: 18),
             .systemFont(ofSize: 12, weight: .medium), Ink.accent(for: name))
        text(item?.label ?? "额度读取状态", NSRect(x: x, y: 95, width: bounds.width - x - side, height: 45),
             .systemFont(ofSize: 16, weight: .semibold), Ink.text, wrap: true)
        line(y: 153)
    }

    private func addDetailText(for name: String, id: String?) {
        let data = snapshot(name)
        let item = data.items.first { $0.id == id }
        var fields: [(String, String)] = []
        if let item {
            fields.append(("剩余额度", percentage(item.percent)))
            fields.append(("重置时间", item.resetAt.map { fmt($0) } ?? "应用未提供"))
            if !item.detail.isEmpty { fields.append(("额度说明", item.detail)) }
        } else if id != nil {
            fields.append(("模型状态", "本次读取中已无此额度项目。"))
        }
        if data.status == "stale" { fields.append(("数据状态", "上次记录")) }
        if !data.message.isEmpty { fields.append(("读取说明", data.message)) }
        if let ts = data.observedAt { fields.append(("数据时间", fmt(ts))) }
        if fields.isEmpty { fields.append(("数据状态", "等待应用提供额度。")) }
        let paragraphs = NSMutableAttributedString()
        for (index, field) in fields.enumerated() {
            let p = NSMutableParagraphStyle()
            p.paragraphSpacing = 3
            paragraphs.append(NSAttributedString(string: field.0 + "\n", attributes:
                [.font: NSFont.systemFont(ofSize: 10.5, weight: .medium), .foregroundColor: Ink.quiet,
                 .paragraphStyle: p]))
            let valueStyle = NSMutableParagraphStyle()
            valueStyle.paragraphSpacing = 11
            paragraphs.append(NSAttributedString(string: field.1 + (index == fields.count - 1 ? "" : "\n"),
                attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: Ink.text, .paragraphStyle: valueStyle]))
        }
        let rect = NSRect(x: side + 1, y: 164, width: bounds.width - 2 * side - 2,
                          height: max(20, bounds.height - foot - 170))
        let scroll = NSScrollView(frame: rect)
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let v = NSTextView(frame: NSRect(origin: .zero, size: rect.size))
        v.textContainerInset = .zero
        v.textContainer?.lineFragmentPadding = 0
        v.textContainer?.widthTracksTextView = true
        v.isHorizontallyResizable = false
        v.isVerticallyResizable = true
        v.autoresizingMask = [.width]
        v.isEditable = false
        v.isSelectable = true
        v.drawsBackground = false
        v.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        v.textStorage?.setAttributedString(paragraphs)
        scroll.documentView = v
        addSubview(scroll)
        controls.append(scroll)
    }
}
