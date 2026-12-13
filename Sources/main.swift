import AppKit
import IOKit.hid

// amunds1-dev/zmk-layer-overlay's 32-byte layer-state report.
struct LayerReport {
    let index: UInt8
    let rawName: String
    let name: String

    init?(_ bytes: [UInt8]) {
        guard bytes.count == 32, bytes[0] == 0x4c, bytes[1] == 1,
              let end = bytes[8...].firstIndex(of: 0),
              let raw = String(bytes: bytes[8..<end], encoding: .utf8),
              !raw.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else { return nil }
        index = bytes[2]
        rawName = raw.trimmingCharacters(in: .whitespaces)
        var label = raw.trimmingCharacters(in: .whitespaces)
        if label.hasSuffix(" mirrored") { label.removeLast(9) }
        if label.hasSuffix("_M") { label.removeLast(2) }
        if label == "MIRROR" { label = "BASE" }
        if label == "STAY" { label = "LAYERS" }
        name = label.isEmpty ? "Layer \(index)" : label
    }
}

final class Connection {
    let device: IOHIDDevice
    let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
    var report: LayerReport?
    var received: Date?
    init(_ device: IOHIDDevice) { self.device = device }
    deinit { buffer.deallocate() }
}

final class App: NSObject, NSApplicationDelegate {
    static let widthKey = "menuBarWidth"
    static func reservedWidth(previous: CGFloat, required: CGFloat) -> CGFloat {
        max(80, previous, ceil(required))
    }
    let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    var connections: [Connection] = []
    var status: NSStatusItem?
    let monitor = CommandLine.arguments.contains("--monitor")
    let demo = CommandLine.arguments.contains("--demo")
    let demoLabels = ["NAV", "MAC", "APP", "CODE", "LAYERS", "BASE", "SYM"]
    var demoIndex = 0
    var overlay: Overlay?
    var overlayItem: NSMenuItem?
    var hotkey: OverlayHotkey?

    @objc func toggleOverlay() {
        guard let overlay else { return }
        overlay.setEnabled(!overlay.enabled)
    }

    @objc func nextDemoLayer() {
        demoIndex = (demoIndex + 1) % demoLabels.count
        show(demoLabels[demoIndex], detail: "Demo — no keyboard connection")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !monitor {
            let width = Self.reservedWidth(previous: UserDefaults.standard.double(forKey: Self.widthKey),
                                           required: 0)
            status = NSStatusBar.system.statusItem(withLength: width)
            status?.button?.alignment = .left
            let mapURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
                .deletingLastPathComponent().appendingPathComponent("keymap.json")
            let userMapURL = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/ZMK Layer/keymap.json")
            let map = [userMapURL, mapURL].lazy.compactMap { url in
                (try? Data(contentsOf: url)).flatMap { try? Keymap(data: $0) }
            }.first
            overlay = Overlay(map: map)
            let menu = NSMenu()
            let item = menu.addItem(withTitle: "Show Keymap (F18)", action: #selector(toggleOverlay), keyEquivalent: "")
            item.target = self
            overlayItem = item
            overlay?.onChange = { [weak self] enabled in self?.overlayItem?.state = enabled ? .on : .off }
            overlay?.setEnabled(overlay?.enabled ?? false)
            hotkey = OverlayHotkey { [weak self] in self?.toggleOverlay() }
            if let result = hotkey?.register(), result != 0 {
                item.title = "Show Keymap (F18 unavailable)"
                item.toolTip = "Another app may own F18. Menu toggle is still available. Error: \(result)"
                fputs("Cannot register F18: \(result)\n", stderr)
            }
            if demo {
                menu.addItem(withTitle: "Next Demo Layer", action: #selector(nextDemoLayer), keyEquivalent: "").target = self
            }
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit ZMK Layer", action: #selector(quit), keyEquivalent: "q").target = self
            status?.menu = menu
        }
        if demo {
            show(demoLabels[demoIndex], detail: "Demo — no keyboard connection")
            return
        }
        show("—", detail: "Waiting for Toucan Raw HID firmware")
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDDeviceUsagePageKey: 0xff60,
                                               kIOHIDDeviceUsageKey: 0x61] as CFDictionary)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, result, _, device in
            guard result == kIOReturnSuccess, let context else { return }
            Unmanaged<App>.fromOpaque(context).takeUnretainedValue().connect(device)
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            guard let context else { return }
            Unmanaged<App>.fromOpaque(context).takeUnretainedValue().disconnect(device)
        }, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else {
            show("!", detail: "Cannot open HID (\(result)). Check macOS Input Monitoring permissions.")
            return
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(didWake),
            name: NSWorkspace.didWakeNotification, object: nil)
    }

    @objc func didWake() {
        for connection in connections {
            connection.received = nil
            connection.report = nil
        }
        refresh()
        for connection in connections { query(connection.device) }
    }

    func connect(_ device: IOHIDDevice) {
        let product = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? ""
        guard product.localizedCaseInsensitiveContains("toucan"),
              !connections.contains(where: { CFEqual($0.device, device) }) else { return }
        let connection = Connection(device)
        connections.append(connection)
        IOHIDDeviceRegisterInputReportCallback(device, connection.buffer, 64, { context, result, sender, _, _, data, length in
            guard result == kIOReturnSuccess, let context, let sender else { return }
            let app = Unmanaged<App>.fromOpaque(context).takeUnretainedValue()
            let device = Unmanaged<IOHIDDevice>.fromOpaque(sender).takeUnretainedValue()
            guard let connection = app.connections.first(where: { CFEqual($0.device, device) }),
                  let report = LayerReport(Array(UnsafeBufferPointer(start: data, count: length))) else { return }
            connection.report = report
            connection.received = Date()
            app.refresh()
        }, Unmanaged.passUnretained(self).toOpaque())
        query(device)
    }

    func disconnect(_ device: IOHIDDevice) {
        if let connection = connections.first(where: { CFEqual($0.device, device) }) {
            IOHIDDeviceRegisterInputReportCallback(device, connection.buffer, 64, nil, nil)
        }
        connections.removeAll { CFEqual($0.device, device) }
        refresh()
    }

    func query(_ device: IOHIDDevice) {
        var bytes = [UInt8](repeating: 0, count: 32)
        bytes[0] = 0x4c
        bytes[1] = 0x3f
        let result = bytes.withUnsafeBufferPointer {
            IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0, $0.baseAddress!, $0.count)
        }
        if result != kIOReturnSuccess {
            fputs("Layer query failed: \(result)\n", stderr)
        }
    }

    func refresh() {
        let active = connections.filter { $0.received != nil }
            .max { $0.received! < $1.received! }
        guard let report = active?.report else {
            show("—", detail: connections.isEmpty ? "Toucan disconnected" : "Waiting for layer report")
            return
        }
        show(report.name, detail: "Toucan · layer \(report.index)", rawName: report.rawName)
    }

    var lastDisplay: (String, String, String?)?
    func show(_ title: String, detail: String, rawName: String? = nil) {
        // Duplicate reports can repeat the same state; do not resubmit it to the menu-bar renderer.
        let display = (title, detail, rawName)
        if let lastDisplay, lastDisplay == display { return }
        overlay?.update(name: rawName ?? (demo ? title : nil), detail: detail)
        if let status, let button = status.button {
            let font = button.font ?? NSFont.menuBarFont(ofSize: 0)
            let required = (title as NSString).size(withAttributes: [.font: font]).width + 20
            // The protocol only supplies the current name; retain the widest seen across launches.
            let width = Self.reservedWidth(previous: status.length, required: required)
            if width > status.length {
                status.length = width
                UserDefaults.standard.set(Double(width), forKey: Self.widthKey)
            }
        }
        status?.button?.title = title
        status?.button?.toolTip = detail
        status?.button?.setAccessibilityLabel("Keyboard layer: \(title). \(detail)")
        if monitor {
            print("\(title) — \(detail)")
            fflush(stdout)
        }
        lastDisplay = display
    }

    @objc func quit() { NSApplication.shared.terminate(nil) }

    func applicationWillTerminate(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        hotkey = nil
        overlay?.panel.orderOut(nil)
        for connection in connections {
            IOHIDDeviceRegisterInputReportCallback(connection.device, connection.buffer, 64, nil, nil)
        }
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        connections.removeAll()
    }
}

func selfTest() {
    let initialWidth = App.reservedWidth(previous: 0, required: 0)
    let font = NSFont.menuBarFont(ofSize: 0)
    for label in ["BASE", "LAYERS", "NAV", "—"] {
        let required = (label as NSString).size(withAttributes: [.font: font]).width + 20
        precondition(App.reservedWidth(previous: initialWidth, required: required) == initialWidth)
    }
    let expandedWidth = App.reservedWidth(previous: initialWidth, required: 140.5)
    precondition(expandedWidth == 141)
    precondition(App.reservedWidth(previous: expandedWidth, required: 30) == expandedWidth)
    func packet(_ name: String, index: UInt8 = 2) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 32)
        bytes[0] = 0x4c; bytes[1] = 1; bytes[2] = index
        bytes.replaceSubrange(8..<(8 + name.utf8.count), with: name.utf8)
        return bytes
    }
    for (input, output) in [("NAV", "NAV"), ("BASE mirrored", "BASE"), ("CODE_M", "CODE"),
                            ("MIRROR", "BASE"), ("STAY_M", "LAYERS"), ("LAYERS mirrored", "LAYERS"),
                            ("", "Layer 2"), ("日本語", "日本語")] {
        precondition(LayerReport(packet(input))?.name == output)
    }
    precondition(LayerReport([]) == nil)
    precondition(LayerReport(Array(packet("NAV").dropLast())) == nil)
    var invalid = packet("NAV"); invalid[1] = 2
    precondition(LayerReport(invalid) == nil)
    invalid = packet("NAV"); invalid[0] = 0
    precondition(LayerReport(invalid) == nil)
    invalid = packet("NAV"); invalid[8] = 0xff
    precondition(LayerReport(invalid) == nil)
    invalid = packet("NAV"); invalid.replaceSubrange(8..<32, with: repeatElement(UInt8(65), count: 24))
    precondition(LayerReport(invalid) == nil)
    precondition(LayerReport(packet("NAV\n")) == nil)
    precondition(LayerReport(packet("NEW", index: 27))?.index == 27)
    precondition(LayerReport(packet("BASE mirrored"))?.rawName == "BASE mirrored")
    let fixture: [String: [Any]] = ["BASE": Array(repeating: "A", count: 42),
        "MIRROR": Array(repeating: ["t": "B", "s": "!", "h": "hold"], count: 42),
        "LAYER": Array(repeating: "Pick", count: 42), "BAD": ["short"]]
    let map = try! Keymap(data: JSONSerialization.data(withJSONObject: fixture))
    precondition(map.keys(for: "BASE")?.first?.tap == "A")
    precondition(map.keys(for: "BASE mirrored")?.first?.tap == "B")
    precondition(map.keys(for: "BASE_M")?.first?.shift == "!")
    precondition(map.keys(for: "STAY")?.first?.tap == "Pick")
    precondition(map.keys(for: "UNKNOWN") == nil && map.keys(for: "BAD") == nil)
    _ = NSApplication.shared
    let displayApp = App()
    let displayDefaults = UserDefaults(suiteName: "zmk-layer-menubar.render-test")!
    displayApp.overlay = Overlay(defaults: displayDefaults, map: map)
    displayApp.show("BASE", detail: "Layer 0", rawName: "BASE")
    displayApp.overlay!.view.displayIfNeeded()
    displayApp.overlay!.view.needsDisplay = false
    displayApp.show("BASE", detail: "Layer 0", rawName: "BASE")
    precondition(!displayApp.overlay!.view.needsDisplay, "Unchanged reports must not redraw")
    displayApp.show("BASE", detail: "Layer 0", rawName: "BASE mirrored")
    precondition(displayApp.overlay!.view.keys?.first?.tap == "B", "Mirror changes must update despite the same label")
    displayApp.show("—", detail: "Toucan disconnected")
    precondition(displayApp.overlay!.view.keys == nil)
    precondition(displayApp.overlay!.view.heading == "Toucan disconnected")
    print("Layer report and keymap self-tests passed")
}

if CommandLine.arguments.contains("--self-test") {
    NSApplication.shared.setActivationPolicy(.prohibited)
    selfTest()
} else {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = App()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
