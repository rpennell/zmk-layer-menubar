import AppKit
import Carbon

struct Keycap {
    let tap: String
    let shift: String
    let hold: String
    init(_ value: Any) {
        let fields = value as? [String: Any] ?? [:]
        tap = fields["t"].map { String(describing: $0) } ?? (value is NSNumber ? String(describing: value) : value as? String ?? "")
        shift = fields["s"].map { String(describing: $0) } ?? ""
        hold = fields["h"].map { String(describing: $0) } ?? ""
    }
}

// Type 3 describes the last gesture since contact, not a held mouse button.
enum TrackpadGesture: UInt8, CaseIterable {
    case clear = 0, tap, twoFingerTap
    case scrollUp, scrollDown, scrollLeft, scrollRight
    case zoomIn, zoomOut
    case swipeUp, swipeDown, swipeLeft, swipeRight

    init?(_ bytes: [UInt8]) {
        guard bytes.count == 32, bytes[0] == 0x4c, bytes[1] == 3 else { return nil }
        self.init(rawValue: bytes[2])
    }

    var id: String {
        switch self {
        case .clear: return ""
        case .tap: return "tap"
        case .twoFingerTap: return "twoFingerTap"
        case .scrollUp, .scrollDown, .scrollLeft, .scrollRight: return "scroll"
        case .zoomIn, .zoomOut: return "pinch"
        case .swipeUp, .swipeDown, .swipeLeft, .swipeRight: return "swipe"
        }
    }

    var indicator: String {
        switch self {
        case .scrollUp, .swipeUp: return "↑"
        case .scrollDown, .swipeDown: return "↓"
        case .scrollLeft, .swipeLeft: return "←"
        case .scrollRight, .swipeRight: return "→"
        case .zoomIn: return "+"
        case .zoomOut: return "−"
        default: return ""
        }
    }
}

struct GestureLabel {
    let id, label: String
}

struct Keymap {
    let layers: [String: [Keycap]]
    let gestures: [GestureLabel]
    init(data: Data, count: Int = KeyboardLayout.legacy.keys.count) throws {
        var raw = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        // Keep the metadata separate even for a keypad with as many keys as labels.
        let entries = raw.removeValue(forKey: "$gestures") as? [Any] ?? []
        var seen = Set<String>()
        gestures = entries.compactMap { entry in
            guard let fields = entry as? [String: Any], let id = fields["id"] as? String,
                  !id.isEmpty, TrackpadGesture.allCases.contains(where: { $0.id == id }),
                  let label = fields["label"] as? String, !label.isEmpty,
                  seen.insert(id).inserted else { return nil }
            return GestureLabel(id: id, label: label)
        }
        layers = raw.compactMapValues { value in
            guard let keys = value as? [Any], keys.count == count else { return nil }
            return keys.map(Keycap.init)
        }
    }
    func keys(for rawName: String) -> [Keycap]? {
        if let keys = layers[rawName] { return keys }
        // Keep mirror identity: the menu-bar label intentionally strips it, diagrams cannot.
        let aliases = ["BASE mirrored": "MIRROR", "BASE_M": "MIRROR",
                       "STAY": "LAYER", "STAY_M": "LAYER_M", "LAYERS": "LAYER",
                       "LAYERS_M": "LAYER_M"]
        let name = rawName.replacingOccurrences(of: " mirrored", with: "_M")
        if let keys = layers[aliases[rawName] ?? aliases[name] ?? name] { return keys }
        if rawName == "MIRROR" || rawName == "BASE_M" { return layers["BASE mirrored"] }
        if name.hasSuffix("_M") {
            return layers[String(name.dropLast(2)) + " mirrored"]
        }
        return nil
    }
}

// Raw HID type 2 is a complete snapshot, not a key event stream.
struct PressedKeys: Equatable {
    private let mask: UInt64
    init() { mask = 0 }
    init?(_ bytes: [UInt8]) {
        guard bytes.count == 32, bytes[0] == 0x4c, bytes[1] == 2 else { return nil }
        mask = bytes[2..<10].reversed().reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
    }
    func contains(_ index: Int) -> Bool {
        (0..<64).contains(index) && mask & (UInt64(1) << index) != 0
    }
}

final class KeymapView: NSView {
    var pressed = PressedKeys() { didSet { if pressed != oldValue { needsDisplay = true } } }
    var gestures: [GestureLabel] = [] { didSet { needsDisplay = true } }
    var gesture = TrackpadGesture.clear {
        didSet { if gesture != oldValue && !gestures.isEmpty { needsDisplay = true } }
    }
    var keyboard = KeyboardLayout.legacy { didSet { needsDisplay = true } }
    var keys: [Keycap]? { didSet { needsDisplay = true } }
    var sourceLabel = "Local keymap preview · may differ from firmware" { didSet { needsDisplay = true } }
    var heading = "Waiting for keyboard" { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        let scale = min(bounds.width / 850, bounds.height / 360)
        let context = NSGraphicsContext.current!.cgContext
        context.saveGState()
        context.translateBy(x: (bounds.width - 850 * scale) / 2, y: (bounds.height - 360 * scale) / 2)
        context.scaleBy(x: scale, y: scale)
        func text(_ value: String, _ rect: NSRect, size: CGFloat, color: NSColor = .labelColor, wrap: Bool = false) {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            paragraph.lineBreakMode = wrap ? .byWordWrapping : .byTruncatingTail
            (value as NSString).draw(in: rect, withAttributes: [.font: NSFont.systemFont(ofSize: size),
                .foregroundColor: color, .paragraphStyle: paragraph])
        }
        text(heading, NSRect(x: 10, y: 8, width: 830, height: 24), size: 18)
        if let keys {
            context.saveGState()
            let box = keyboard.bounds
            let unit = min(820 / box.width, 275 / box.height, 70)
            context.translateBy(x: 425 - box.midX * unit, y: 179 - box.midY * unit)
            for (index, pair) in zip(keyboard.keys, keys).enumerated() {
                let (position, key) = pair
                let down = pressed.contains(index)
                let secondary: NSColor = down ? .white : .secondaryLabelColor
                context.saveGState()
                defer { context.restoreGState() }
                context.scaleBy(x: unit, y: unit)
                context.concatenate(position.transform)
                context.translateBy(x: position.x, y: position.y)
                // Use a 65-point design grid per key unit, including the legends.
                context.scaleBy(x: 1 / 65, y: 1 / 65)
                let w = position.rect.width * 65, h = position.rect.height * 65
                let inset = min(2, min(w, h) / 10)
                let rect = CGRect(x: 0, y: 0, width: w, height: h).insetBy(dx: inset, dy: inset)
                let path = NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7)
                let fill = down ? NSColor(srgbRed: 0.06, green: 0.34, blue: 0.76, alpha: 1) : .controlBackgroundColor
                fill.setFill()
                path.fill()
                path.lineWidth = down ? 2 : 1
                (down ? NSColor.systemCyan : NSColor.separatorColor).setStroke()
                path.stroke()
                path.addClip()
                let fontScale = min(1, w / 65, h / 65)
                func line(_ y: CGFloat, _ height: CGFloat) -> CGRect {
                    CGRect(x: 4 * fontScale, y: y * h, width: w - 8 * fontScale, height: height * h)
                }
                text(key.shift, line(0.07, 0.23), size: 10 * fontScale, color: secondary)
                text(key.tap, line(0.33, 0.41), size: (key.tap.count > 8 ? 9 : 12) * fontScale, color: down ? .white : .labelColor, wrap: true)
                text(key.hold, line(0.74, 0.22), size: 9 * fontScale, color: secondary)
            }
            context.restoreGState()
        } else {
            text("No matching keymap available", NSRect(x: 20, y: 150, width: 810, height: 30), size: 18)
        }
        let shortcut = keys?.contains { $0.tap == "LAYERS" && $0.shift == "Map" } == true
            ? "Shift + LAYERS or F18" : "F18"
        let showGestures = keys != nil && !gestures.isEmpty
        if showGestures {
            let width = 820 / CGFloat(gestures.count)
            for (i, item) in gestures.enumerated() {
                let active = item.id == gesture.id
                let rect = NSRect(x: 17 + CGFloat(i) * width, y: 317, width: width - 4, height: 20)
                let fill = active ? NSColor(srgbRed: 0.06, green: 0.34, blue: 0.76, alpha: 1)
                                  : NSColor.labelColor.withAlphaComponent(0.06)
                fill.setFill()
                NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
                let icon = active ? gesture.indicator : (item.id == "swipe" ? "↔ ↕" : "")
                let caption = icon.isEmpty ? item.label : item.label + " " + icon
                text(caption, rect.insetBy(dx: 4, dy: 2), size: 12, color: active ? .white : .labelColor)
            }
        }
        text(sourceLabel + " · " + shortcut + " to hide",
             NSRect(x: 10, y: showGestures ? 339 : 329, width: 830, height: 20), size: 11, color: .secondaryLabelColor)
        context.restoreGState()
    }
}

final class Overlay: NSObject, NSWindowDelegate {
    let defaults: UserDefaults
    let panel: NSPanel
    let view = KeymapView()
    var map: Keymap?
    var onChange: ((Bool) -> Void)?
    var enabled: Bool { defaults.bool(forKey: "showKeymap") }

    init(defaults: UserDefaults = .standard, map: Keymap?) {
        self.defaults = defaults
        self.map = map
        panel = NSPanel(contentRect: NSRect(x: 100, y: 100, width: 850, height: 360),
                        styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        super.init()
        panel.title = "ZMK Keymap"
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentMinSize = NSSize(width: 600, height: 255)
        panel.contentAspectRatio = NSSize(width: 850, height: 360)
        view.gestures = map?.gestures ?? []
        panel.contentView = view
        panel.delegate = self
        panel.setFrameAutosaveName("KeymapOverlay")
    }
    func select(_ profile: KeyboardProfile) {
        map = profile.map
        view.gestures = map?.gestures ?? []
        view.gesture = .clear
        view.keyboard = profile.layout
        panel.title = profile.layout.name + " Keymap"
    }
    func setEnabled(_ value: Bool) {
        defaults.set(value, forKey: "showKeymap")
        if value { panel.orderFrontRegardless() } else { panel.orderOut(nil) }
        onChange?(value)
    }
    func update(name: String?, detail: String) {
        view.keys = name.flatMap { map?.keys(for: $0) }
        view.heading = name ?? detail
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        setEnabled(false)
        return false
    }
}

final class OverlayHotkey {
    var hotkey: EventHotKeyRef?
    var handler: EventHandlerRef?
    let action: () -> Void
    init(action: @escaping () -> Void) { self.action = action }
    func register() -> OSStatus {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            Unmanaged<OverlayHotkey>.fromOpaque(context).takeUnretainedValue().action()
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard installed == noErr else { return installed }
        return RegisterEventHotKey(UInt32(kVK_F18), 0, EventHotKeyID(signature: 0x5a4d4b4c, id: 1),
                                  GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &hotkey)
    }
    deinit {
        if let hotkey { UnregisterEventHotKey(hotkey) }
        if let handler { RemoveEventHandler(handler) }
    }
}
