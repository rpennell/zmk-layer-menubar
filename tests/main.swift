import AppKit
import Carbon

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let suite = "local.zmk-layer-overlay-test.\(UUID().uuidString)"
let defaults = UserDefaults(suiteName: suite)!
defer { defaults.removePersistentDomain(forName: suite) }
let example = URL(fileURLWithPath: "examples/toucan2")
let data = try Data(contentsOf: example.appendingPathComponent("keymap.json"))
let map = try Keymap(data: data)
precondition(map.keys(for: "BASE")?.count == 42)
precondition(map.keys(for: "BASE mirrored")?.count == 42)
precondition(map.keys(for: "MIRROR")?.count == 42)
let overlay = Overlay(defaults: defaults, map: map)
let profile = KeyboardProfile.load(from: [example])[0]
precondition(profile.layout.name == "Toucan2" && profile.layout.keys.count == 42)
precondition(profile.layout.matches(product: "Toucan", vendor: nil, id: nil))
precondition(profile.layout.keys[38].rotation == 24 && profile.layout.keys[39].rotation == -24)
precondition(profile.layout.legends?["layers_map"]?["s"] == "Map")
precondition(profile.layout.legends?["space_tab"]?["t"] == "Space")
overlay.select(profile)
precondition(!overlay.enabled)
var changed: Bool?
overlay.onChange = { changed = $0 }
overlay.update(name: "SYM", detail: "")
overlay.setEnabled(true)
precondition(overlay.enabled && overlay.panel.isVisible && changed == true)
precondition(!overlay.panel.isKeyWindow && !app.isActive)
precondition(defaults.bool(forKey: "showKeymap"))
let view = overlay.view
view.layoutSubtreeIfNeeded()
let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
view.cacheDisplay(in: view.bounds, to: bitmap)
try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/overlay-preview.png"))
var packet = [UInt8](repeating: 0, count: 32)
packet[0] = 0x4c; packet[1] = 2; packet[2] = 4; packet[7] = 2
func rendered() -> Data {
    view.cacheDisplay(in: view.bounds, to: bitmap)
    return bitmap.representation(using: .png, properties: [:])!
}
let idle = rendered()
precondition(map.gestures.map(\.id) == ["tap", "twoFingerTap", "scroll", "pinch", "swipe"])
var report = [UInt8](repeating: 0, count: 32)
report[0] = 0x4c; report[1] = 3
var frames = Set<Data>()
for code in UInt8(0)...12 {
    report[2] = code
    view.gesture = TrackpadGesture(report)!
    let frame = rendered()
    precondition(frames.insert(frame).inserted, "Each gesture must be distinct")
    if code == 12 {
        try frame.write(to: URL(fileURLWithPath: ".build/gesture-preview.png"))
    }
}
view.displayIfNeeded()
view.needsDisplay = false
view.gesture = TrackpadGesture(report)!
precondition(!view.needsDisplay)
view.gesture = .clear
precondition(rendered() == idle)
view.pressed = PressedKeys(packet)!
let highlighted = rendered()
precondition(highlighted != idle)
try highlighted.write(to: URL(fileURLWithPath: ".build/pressed-preview.png"))
view.pressed = PressedKeys(packet)!
precondition(rendered() == highlighted)
view.pressed = PressedKeys()
precondition(rendered() == idle)
precondition(overlay.windowShouldClose(overlay.panel) == false)
precondition(!overlay.enabled && !overlay.panel.isVisible && changed == false)
if !CommandLine.arguments.contains("--render-only") {
    let hotkey = OverlayHotkey { overlay.setEnabled(!overlay.enabled) }
    precondition(hotkey.register() == noErr, "F18 must be available for this test; stop the live helper first")
    var event: EventRef?
    precondition(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event) == noErr)
    precondition(SendEventToEventTarget(event!, GetApplicationEventTarget()) == noErr)
    precondition(overlay.enabled && overlay.panel.isVisible)
    precondition(SendEventToEventTarget(event!, GetApplicationEventTarget()) == noErr)
    precondition(!overlay.enabled && !overlay.panel.isVisible)
    ReleaseEvent(event!)
    print("F18 registration and handler tests passed")
}
overlay.update(name: nil, detail: "Toucan disconnected")
precondition(overlay.view.keys == nil)
print("Overlay visibility, persistence, close, focus, gesture rendering and disconnect tests passed")
