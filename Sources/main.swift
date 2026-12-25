import AppKit
import IOKit.hid

// amunds1-dev/zmk-layer-overlay's 32-byte layer-state report.
struct LayerReport {
    let index: UInt8
    let layerID: Int
    let rawName: String
    let name: String

    init?(_ bytes: [UInt8]) {
        guard bytes.count == 32, bytes[0] == 0x4c, bytes[1] == 1,
              let end = bytes[8...].firstIndex(of: 0),
              let raw = String(bytes: bytes[8..<end], encoding: .utf8),
              !raw.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else { return nil }
        index = bytes[2]
        layerID = Int(bytes[3])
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
    let profileIndex: Int
    let device: IOHIDDevice
    let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
    var pressed = PressedKeys()
    var report: LayerReport?
    var received: Date?
    init(_ device: IOHIDDevice, profileIndex: Int) {
        self.device = device
        self.profileIndex = profileIndex
    }
    deinit { buffer.deallocate() }
}

final class App: NSObject, NSApplicationDelegate {
    static let widthKey = "menuBarWidth"
    static func reservedWidth(previous: CGFloat, required: CGFloat) -> CGFloat {
        max(80, previous, ceil(required))
    }
    let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    var profiles: [KeyboardProfile] = []
    var connections: [Connection] = []
    var status: NSStatusItem?
    let monitor = CommandLine.arguments.contains("--monitor") || CommandLine.arguments.contains("--studio-monitor")
    let demo = CommandLine.arguments.contains("--demo")
    let demoLabels = ["NAV", "MAC", "APP", "CODE", "LAYERS", "BASE", "SYM"]
    var demoIndex = 0
    var overlay: Overlay?
    var overlayItem: NSMenuItem?
    var hotkey: OverlayHotkey?
    var studio: StudioSession?
    var studioConnection: Connection?
    var studioStatus: NSMenuItem?
    var paused = false
    var requestBluetooth = false
    let studioMonitor = CommandLine.arguments.contains("--studio-monitor")

    @objc func retryStudio() {
        requestBluetooth = true
        restartStudio()
    }

    func restartStudio() {
        studio = nil
        studioConnection = nil
        lastDisplay = nil
        // Allow the previous serial source's cancellation handler to close first.
        DispatchQueue.main.async { [weak self] in self?.refresh() }
    }

    @objc func pauseStudio(_ item: NSMenuItem) {
        paused.toggle()
        item.state = paused ? .on : .off
        restartStudio()
    }

    func selectStudio(_ connection: Connection?) {
        guard studioConnection !== connection else { return }
        studio = nil
        studioConnection = connection
        overlay?.view.gesture = .clear
        lastDisplay = nil
        guard let connection, !paused, !monitor || studioMonitor else { return }
        let device = connection.device
        let layout = profiles[connection.profileIndex].layout
        studio = StudioSession(device: device, layout: layout) { [weak self] in
            self?.lastDisplay = nil
            self?.refresh()
        }
        let transport = IOHIDDeviceGetProperty(device, kIOHIDTransportKey as CFString) as? String ?? ""
        let allowPrompt = requestBluetooth || studioMonitor
        requestBluetooth = false
        studio?.start(transport: transport, allowPrompt: allowPrompt)
    }

    @objc func toggleOverlay() {
        guard let overlay else { return }
        overlay.setEnabled(!overlay.enabled)
    }

    @objc func nextDemoGesture() {
        guard let view = overlay?.view else { return }
        view.gesture = TrackpadGesture(rawValue: view.gesture.rawValue + 1) ?? .clear
    }

    @objc func nextDemoLayer() {
        demoIndex = (demoIndex + 1) % demoLabels.count
        show(demoLabels[demoIndex], detail: "Demo — no keyboard connection")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let user = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/ZMK Layer")
        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
            .deletingLastPathComponent()
        profiles = KeyboardProfile.load(from: [user, executable, Bundle.main.resourceURL].compactMap { $0 })
        if !monitor {
            let width = Self.reservedWidth(previous: UserDefaults.standard.double(forKey: Self.widthKey),
                                           required: 0)
            status = NSStatusBar.system.statusItem(withLength: width)
            status?.button?.alignment = .left
            overlay = Overlay(map: nil)
            if demo, let first = profiles.first { overlay?.select(first) }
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
            if !demo {
                studioStatus = menu.addItem(withTitle: "Studio: waiting for keyboard", action: nil, keyEquivalent: "")
                menu.addItem(withTitle: "Retry Studio Sync", action: #selector(retryStudio), keyEquivalent: "").target = self
                menu.addItem(withTitle: "Pause Studio Sync", action: #selector(pauseStudio(_:)), keyEquivalent: "").target = self
            }
            if demo {
                if profiles.first?.map?.gestures.isEmpty == false {
                    menu.addItem(withTitle: "Next Demo Gesture", action: #selector(nextDemoGesture), keyEquivalent: "").target = self
                }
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
        show("—", detail: "Waiting for configured Raw HID keyboard")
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
            connection.pressed = PressedKeys()
            connection.received = nil
            connection.report = nil
        }
        refresh()
        for connection in connections { query(connection.device) }
    }

    func connect(_ device: IOHIDDevice) {
        let product = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? ""
        let vendor = (IOHIDDeviceGetProperty(device, kIOHIDVendorIDKey as CFString) as? NSNumber)?.uint16Value
        let id = (IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? NSNumber)?.uint16Value
        guard let index = profiles.firstIndex(where: {
            $0.layout.matches(product: product, vendor: vendor, id: id)
        }),
              !connections.contains(where: { CFEqual($0.device, device) }) else { return }
        let connection = Connection(device, profileIndex: index)
        connections.append(connection)
        IOHIDDeviceRegisterInputReportCallback(device, connection.buffer, 64, { context, result, sender, _, _, data, length in
            guard result == kIOReturnSuccess, let context, let sender else { return }
            let app = Unmanaged<App>.fromOpaque(context).takeUnretainedValue()
            let device = Unmanaged<IOHIDDevice>.fromOpaque(sender).takeUnretainedValue()
            guard length == 32,
                  let connection = app.connections.first(where: { CFEqual($0.device, device) }) else { return }
            let bytes = Array(UnsafeBufferPointer(start: data, count: length))
            if let gesture = TrackpadGesture(bytes) {
                if app.studioConnection === connection { app.overlay?.view.gesture = gesture }
                return
            }
            if let pressed = PressedKeys(bytes) {
                connection.pressed = pressed
                if app.studioConnection === connection { app.overlay?.view.pressed = pressed }
                return
            }
            guard let report = LayerReport(bytes) else { return }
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
        overlay?.view.pressed = active?.pressed ?? PressedKeys()
        selectStudio(active)
        let state = paused ? "Paused" : studio?.status ?? "Waiting for keyboard"
        studioStatus?.title = "Studio: " + state
        guard let active, let report = active.report else {
            overlay?.view.sourceLabel = "Studio: " + state
            show("—", detail: connections.isEmpty ? "Keyboard disconnected" : "Waiting for layer report")
            return
        }
        let index = active.profileIndex
        show(report.name, detail: "\(profiles[index].layout.name) · layer \(report.index)",
             rawName: report.rawName, profileIndex: index, layerID: report.layerID)
    }

    var lastDisplay: (String, String, String?, Int?, Int?)?
    func show(_ title: String, detail: String, rawName: String? = nil, profileIndex: Int? = nil, layerID: Int? = nil) {
        // Duplicate reports can repeat the same state; do not resubmit it to the menu-bar renderer.
        let display = (title, detail, rawName, profileIndex, layerID)
        if let lastDisplay, lastDisplay == display { return }
        if let profileIndex, profileIndex != lastDisplay?.3 { overlay?.select(profiles[profileIndex]) }
        overlay?.update(name: rawName ?? (demo ? title : nil), detail: detail)
        if let layerID {
            let state = paused ? "Paused" : studio?.status ?? "Unavailable"
            let snapshot = studio?.reader.snapshot ?? [:]
            if !snapshot.isEmpty {
                // Byte 3 is the stable ID, even with duplicate names or a Studio reorder.
                overlay?.view.keys = snapshot[layerID]
                overlay?.view.sourceLabel = "Keyboard snapshot · Studio: " + state
            } else {
                overlay?.view.sourceLabel = "Local preview · Studio: " + state
            }
            if studioMonitor { print("Studio: \(state) · \(snapshot.count) layers") }
        }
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
        studio = nil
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

func testStudio() {
    let number = Proto.number, message = Proto.message
    let binding = try! StudioBinding(number(1, 6) + number(2, 1))
    let captions = ["macapp 1 0": ["t": "Enter", "s": "Esc"], "macapp": ["t": "Apps"],
                    "layers_map": ["t": "LAYERS", "s": "Map", "h": "hold"]]
    precondition(binding.legend([3: "macapp"], [:], captions).shift == "Esc")
    let corner = binding.legend([3: "layers_map"], [:], captions)
    precondition(corner.tap == "LAYERS" && corner.shift == "Map" && corner.hold == "hold")
    precondition(binding.legend([3: "custom_action"], [:], [:]).tap == "Custom Action")
    var parser = StudioFrame()
    let special = Data([0xab, 0xac, 0xad, 0, 255])
    precondition(StudioFrame.encode(special).compactMap { parser.feed($0) } == [special])
    precondition((try? Proto(Data([10, 8, 1]))) == nil)
    precondition((try? Proto(Data([8, 128]))) == nil)
    var requests = [Proto](), states = [String]()
    let reader = StudioReader(count: 1, send: { bytes in
        let frames = bytes.compactMap { parser.feed($0) }
        precondition(frames.count == 1)
        requests.append(try! Proto(frames[0]))
    }, changed: { states.append($0) })
    func deliver(_ body: Data) {
        let frame = StudioFrame.encode(body)
        reader.receive(frame.prefix(3))
        reader.receive(frame.dropFirst(3))
    }
    func reply(_ body: Data) {
        deliver(message(1, number(1, requests.last!.numbers[1]!) + body))
    }
    reader.start()
    precondition((try! requests.last!.child(3)).numbers == [2: 1])
    reply(message(3, number(2, 0)))
    precondition(states.last?.contains("Locked") == true && requests.count == 1)
    deliver(message(2, message(2, number(1, 1))))
    precondition((try! requests.last!.child(5)).numbers == [1: 1])
    func layer(_ id: Int, _ usage: Int) -> Data {
        let binding = number(1, 14) + number(2, usage)
        return message(1, number(1, id) + message(2, Data("Same".utf8)) + message(3, binding))
    }
    let map = layer(9, 0x08070004) + layer(0, 0x070005)
    reply(message(5, message(1, map)))
    precondition((try! requests.last!.child(4).child(2)).numbers == [1: 7])
    reply(message(4, message(2, number(1, 7) + message(2, Data("Key Press".utf8)))))
    precondition(reader.snapshot[9]?.first?.tap == "⌘A" && reader.snapshot[0]?.first?.tap == "B")
    precondition(states.last == "Synced")
    deliver(message(2, message(5, number(1, 1))))
    deliver(message(2, message(5, number(1, 0))))
    precondition(requests.count == 4)
    reply(message(5, message(1, map)))
    precondition(requests.count == 5)
    reply(message(5, message(1, layer(0, 0x070006))))
    precondition(reader.snapshot.count == 1 && reader.snapshot[0]?.first?.tap == "C")
    deliver(message(2, message(2, number(1, 0))))
    precondition(states.last?.contains("Locked") == true && requests.count == 5)
    deliver(message(2, message(2, number(1, 1))))
    reply(message(5, message(1, message(1, Data()))))
    precondition(states.last?.contains("mismatch") == true && reader.snapshot[0]?.first?.tap == "C")
    print("Studio frame, lock, binding, stable ID and change notification tests passed")
}

func selfTest() {
    testStudio()
    var keys = [UInt8](repeating: 0, count: 32)
    keys[0] = 0x4c; keys[1] = 2
    keys[2] = 1; keys[6] = 16; keys[9] = 128
    let held = PressedKeys(keys)!
    precondition((0...65).filter(held.contains) == [0, 36, 63])
    precondition(PressedKeys(Array(keys.dropLast())) == nil && LayerReport(keys) == nil)
    keys[2] = 0; keys[6] = 0; keys[9] = 0
    precondition(PressedKeys(keys) == PressedKeys())
    keys[1] = 1
    precondition(PressedKeys(keys) == nil)
    keys[0] = 0; keys[1] = 2
    precondition(PressedKeys(keys) == nil)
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
    var gesturePacket = [UInt8](repeating: 0, count: 32)
    gesturePacket[0] = 0x4c; gesturePacket[1] = 3
    let gestures: [TrackpadGesture] = [.clear, .tap, .twoFingerTap, .scrollUp, .scrollDown,
        .scrollLeft, .scrollRight, .zoomIn, .zoomOut, .swipeUp, .swipeDown, .swipeLeft, .swipeRight]
    for (index, gesture) in gestures.enumerated() {
        gesturePacket[2] = UInt8(index)
        precondition(TrackpadGesture(gesturePacket) == gesture)
        precondition(LayerReport(gesturePacket) == nil && PressedKeys(gesturePacket) == nil)
    }
    precondition(TrackpadGesture(packet("BASE")) == nil && TrackpadGesture([]) == nil)
    gesturePacket[2] = 13
    precondition(TrackpadGesture(gesturePacket) == nil)
    let custom = try! Keymap(data: Data(#"{"BASE":["A"],"$gestures":[{"id":"pinch","label":"Scale"}]}"#.utf8), count: 1)
    precondition(custom.layers.count == 1 && custom.gestures.first?.label == "Scale")
    let fixture: [String: [Any]] = ["BASE": Array(repeating: "A", count: 42),
        "MIRROR": Array(repeating: ["t": "B", "s": "!", "h": "hold"], count: 42),
        "LAYER": Array(repeating: "Pick", count: 42), "BAD": ["short"]]
    let map = try! Keymap(data: JSONSerialization.data(withJSONObject: fixture))
    precondition(map.gestures.isEmpty)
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
    let sample = #"[{"name":"Pad","productContains":"Pad","vendorID":12,"productID":7,"keys":[{"x":-1,"y":0,"width":2,"height":1,"rotation":90,"rx":0,"ry":0}]}]"#
    let pad = try! KeyboardLayout.decode(Data(sample.utf8))[0]
    precondition(pad.matches(product: "My PAD", vendor: 12, id: 7))
    precondition(!pad.matches(product: "My PAD", vendor: 12, id: 8))
    precondition(!pad.matches(product: "Other", vendor: 12, id: 7))
    precondition(abs(pad.bounds.minX + 1) < 0.001 && abs(pad.bounds.height - 2) < 0.001)
    let invalidLayout = sample.replacingOccurrences(of: "width\":2", with: "width\":0")
    precondition((try? KeyboardLayout.decode(Data(invalidLayout.utf8))) == nil)
    let single = try! Keymap(data: Data(#"{"BASE":["X"],"BAD":["Y","Z"]}"#.utf8), count: pad.keys.count)
    precondition(single.keys(for: "BAD") == nil)
    displayApp.profiles = [KeyboardProfile(layout: .legacy, map: map), KeyboardProfile(layout: pad, map: single)]
    for index in [0, 1, 0] {
        displayApp.show("BASE", detail: "Layer 0", rawName: "BASE", profileIndex: index)
        precondition(displayApp.overlay!.view.keys?.first?.tap == (index == 0 ? "A" : "X"))
        precondition(displayApp.overlay!.view.keyboard.keys.count == (index == 0 ? 42 : 1))
    }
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
