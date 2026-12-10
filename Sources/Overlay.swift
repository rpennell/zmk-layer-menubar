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

struct Keymap {
    let layers: [String: [Keycap]]
    init(data: Data) throws {
        let raw = try JSONSerialization.jsonObject(with: data) as? [String: [Any]] ?? [:]
        layers = raw.filter { $0.value.count == 42 }.mapValues { $0.map(Keycap.init) }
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

final class KeymapView: NSView {
    var keys: [Keycap]? { didSet { needsDisplay = true } }
    var heading = "Waiting for Toucan" { didSet { needsDisplay = true } }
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
            for (index, key) in keys.enumerated() {
                let row = index < 36 ? index / 12 : 3
                let col = index < 36 ? index % 12 : index - 33
                let x = CGFloat(col) * 65 + (col >= 6 ? 45 : 15)
                let rect = NSRect(x: x, y: CGFloat(row) * 67 + 40, width: 61, height: 62)
                NSColor.controlBackgroundColor.setFill()
                NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).fill()
                NSColor.separatorColor.setStroke()
                NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).stroke()
                text(key.shift, NSRect(x: x + 2, y: rect.minY + 3, width: 57, height: 15), size: 10, color: .secondaryLabelColor)
                text(key.tap, NSRect(x: x + 2, y: rect.minY + 20, width: 57, height: 27), size: key.tap.count > 8 ? 9 : 12, wrap: true)
                text(key.hold, NSRect(x: x + 2, y: rect.minY + 45, width: 57, height: 14), size: 9, color: .secondaryLabelColor)
            }
        } else {
            text("No matching keymap available", NSRect(x: 20, y: 150, width: 810, height: 30), size: 18)
        }
        text("Local keymap preview · may differ from firmware · F18 to hide", NSRect(x: 10, y: 329, width: 830, height: 20), size: 11, color: .secondaryLabelColor)
        context.restoreGState()
    }
}

final class Overlay: NSObject, NSWindowDelegate {
    let defaults: UserDefaults
    let panel: NSPanel
    let view = KeymapView()
    let map: Keymap?
    var onChange: ((Bool) -> Void)?
    var enabled: Bool { defaults.bool(forKey: "showKeymap") }

    init(defaults: UserDefaults = .standard, map: Keymap?) {
        self.defaults = defaults
        self.map = map
        panel = NSPanel(contentRect: NSRect(x: 100, y: 100, width: 850, height: 360),
                        styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        super.init()
        panel.title = "Toucan Keymap"
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentMinSize = NSSize(width: 600, height: 255)
        panel.contentAspectRatio = NSSize(width: 850, height: 360)
        panel.contentView = view
        panel.delegate = self
        panel.setFrameAutosaveName("KeymapOverlay")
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
