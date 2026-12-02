import AppKit
import CoreGraphics

final class WidgetPlacement {
    enum Corner: String, Codable, CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight
    }

    enum Position: Codable {
        case offset(left: CGFloat, top: CGFloat)
        case corner(Corner)
        case grid(column: Int, row: Int)
    }

    private struct Saved: Codable {
        var screen: String
        var position: Position
        var locked: Bool
    }

    private let defaults: UserDefaults
    private let key = "widgetPlacement.v1"
    private var saved: Saved?
    private var dragTimer: Timer?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key) {
            saved = try? JSONDecoder().decode(Saved.self, from: data)
        }
    }

    var isLocked: Bool { saved?.locked ?? true }
    var corner: Corner? {
        if case .corner(let value) = saved?.position { return value }
        return nil
    }
    var isOnGrid: Bool {
        if case .grid = saved?.position { return true }
        return false
    }

    private func screenID(_ screen: NSScreen) -> String {
        guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        else { return screen.localizedName }
        if let uuid = CGDisplayCreateUUIDFromDisplayID(id.uint32Value)?.takeRetainedValue() {
            return CFUUIDCreateString(nil, uuid) as String
        }
        return "display-\(id.uint32Value)"
    }

    private func screen(containing rect: NSRect) -> NSScreen? {
        NSScreen.screens.max { a, b in
            let lhs = a.visibleFrame.intersection(rect)
            let rhs = b.visibleFrame.intersection(rect)
            return lhs.width * lhs.height < rhs.width * rhs.height
        }.flatMap { $0.visibleFrame.intersects(rect) ? $0 : nil }
    }

    private func save(_ position: Position, on screen: NSScreen, locked: Bool) {
        saved = Saved(screen: screenID(screen), position: position, locked: locked)
        if let data = try? JSONEncoder().encode(saved) { defaults.set(data, forKey: key) }
    }

    private static func offset(_ rect: NSRect, on screen: NSScreen) -> Position {
        .offset(left: rect.minX - screen.visibleFrame.minX, top: screen.visibleFrame.maxY - rect.maxY)
    }

    // Geometry uses points from the visible frame's top left, independent of other displays.
    static func origin(for position: Position, size: NSSize, visible: NSRect) -> NSPoint {
        let roomX = max(0, visible.width - size.width)
        let roomY = max(0, visible.height - size.height)
        let xInset = min(24, roomX / 2)
        let yInset = min(24, roomY / 2)
        let left: CGFloat
        let top: CGFloat
        switch position {
        case .offset(let x, let y):
            left = min(max(x, 0), roomX)
            top = min(max(y, 0), roomY)
        case .corner(let corner):
            left = (corner == .topRight || corner == .bottomRight) ? roomX - xInset : xInset
            top = (corner == .bottomLeft || corner == .bottomRight) ? roomY - yInset : yInset
        case .grid(let column, let row):
            let column = boundedIndex(column, room: roomX, inset: xInset, step: size.width + 16)
            let row = boundedIndex(row, room: roomY, inset: yInset, step: size.height + 16)
            left = xInset + CGFloat(column) * (size.width + 16)
            top = yInset + CGFloat(row) * (size.height + 16)
        }
        return NSPoint(x: visible.minX + left, y: visible.maxY - size.height - top)
    }

    private static func boundedIndex(_ index: Int, room: CGFloat, inset: CGFloat, step: CGFloat) -> Int {
        let maxIndex = max(0, Int(floor((room - 2 * inset) / step)))
        return min(max(index, 0), maxIndex)
    }

    func restore(_ panel: NSWindow) {
        guard let primary = NSScreen.screens.first else { return }
        if saved == nil {
            // Keep existing users' exact desktop placement, including positions near an edge.
            if let legacy = defaults.string(forKey: "desktopOrigin") {
                let rect = NSRect(origin: NSPointFromString(legacy), size: panel.frame.size)
                if let screen = screen(containing: rect) {
                    save(Self.offset(rect, on: screen), on: screen, locked: true)
                }
            }
            if saved == nil { save(.corner(.bottomLeft), on: primary, locked: true) }
        }
        guard let saved else { return }
        // Keep the preferred display ID when temporarily falling back to the primary display.
        let screen = NSScreen.screens.first(where: { screenID($0) == saved.screen }) ?? primary
        let origin = Self.origin(for: saved.position, size: panel.frame.size, visible: screen.visibleFrame)
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
    }

    func pin(_ corner: Corner, in panel: NSWindow) {
        guard let screen = screen(containing: panel.frame) ?? NSScreen.screens.first else { return }
        stopDragTracking()
        save(.corner(corner), on: screen, locked: true)
        restore(panel)
    }

    func pinToGrid(_ panel: NSWindow) {
        guard let screen = screen(containing: panel.frame) ?? NSScreen.screens.first else { return }
        stopDragTracking()
        let rect = panel.frame
        let visible = screen.visibleFrame
        func nearestIndex(offset: CGFloat, span: CGFloat, item: CGFloat) -> Int {
            let room = max(0, span - item)
            let inset = min(24, room / 2)
            let stride = item + 16
            let index = Int(((offset - inset) / stride).rounded())
            return Self.boundedIndex(index, room: room, inset: inset, step: stride)
        }
        let column = nearestIndex(offset: rect.minX - visible.minX, span: visible.width, item: rect.width)
        let row = nearestIndex(offset: visible.maxY - rect.maxY, span: visible.height, item: rect.height)
        save(.grid(column: column, row: row), on: screen, locked: true)
        restore(panel)
    }

    func setLocked(_ locked: Bool, in panel: NSWindow) {
        guard isLocked != locked, let screen = screen(containing: panel.frame) ?? NSScreen.screens.first
        else { return }
        stopDragTracking()
        save(Self.offset(panel.frame, on: screen), on: screen, locked: locked)
        restore(panel)
    }

    func drag(_ panel: NSWindow, with event: NSEvent) {
        guard !isLocked else { return }
        stopDragTracking()
        let initial = panel.frame.origin
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self, weak panel] timer in
            guard NSEvent.pressedMouseButtons & 1 == 0 else { return }
            timer.invalidate()
            guard let self, let panel else { return }
            self.dragTimer = nil
            guard !self.isLocked, initial != panel.frame.origin,
                  let screen = self.screen(containing: panel.frame) ?? NSScreen.screens.first else { return }
            self.save(Self.offset(panel.frame, on: screen), on: screen, locked: false)
            self.restore(panel)
        }
        dragTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        panel.performDrag(with: event)
    }

    private func stopDragTracking() {
        dragTimer?.invalidate()
        dragTimer = nil
    }
}
