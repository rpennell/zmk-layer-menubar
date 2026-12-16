import AppKit
import Carbon

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let suite = "local.zmk-layer-overlay-test.\(UUID().uuidString)"
let defaults = UserDefaults(suiteName: suite)!
defer { defaults.removePersistentDomain(forName: suite) }
let data = try Data(contentsOf: URL(fileURLWithPath: ".build/keymap.json"))
let map = try Keymap(data: data)
precondition(map.keys(for: "BASE")?.count == 42)
precondition(map.keys(for: "BASE mirrored")?.count == 42)
precondition(map.keys(for: "MIRROR")?.count == 42)
let overlay = Overlay(defaults: defaults, map: map)
let profile = KeyboardProfile.load(from: [URL(fileURLWithPath: ".build")])[0]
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
let hotkey = OverlayHotkey { overlay.setEnabled(!overlay.enabled) }
precondition(hotkey.register() == noErr, "F18 must be available for this test; stop the live helper first")
var event: EventRef?
precondition(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event) == noErr)
precondition(SendEventToEventTarget(event!, GetApplicationEventTarget()) == noErr)
precondition(overlay.enabled && overlay.panel.isVisible)
precondition(SendEventToEventTarget(event!, GetApplicationEventTarget()) == noErr)
precondition(!overlay.enabled && !overlay.panel.isVisible)
ReleaseEvent(event!)
overlay.update(name: nil, detail: "Toucan disconnected")
precondition(overlay.view.keys == nil)
print("Overlay visibility, persistence, close, focus, F18 registration/handler and disconnect tests passed")
