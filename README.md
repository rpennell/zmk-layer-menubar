# ZMK Layer Menu Bar

Native macOS menu-bar text for the active ZMK layer of a configured Raw HID keyboard (Toucan2 by default). No package dependencies; uses AppKit and IOKit. Build with Apple's Swift compiler (Xcode Command Line Tools). The keyboard continues to work without this helper.

## Homebrew

Tap once, then choose **one** installation method (macOS 13 or later):

```sh
brew tap rpennell/zmk-layer https://github.com/rpennell/zmk-layer-menubar.git
```

**Cask — prebuilt app** in Applications:

```sh
brew install --cask rpennell/zmk-layer/zmk-layer
```

If you already installed the identical DMG build, add `--adopt` to the install command.
See first-launch approval below.

**Formula — build locally** with Xcode Command Line Tools:

```sh
brew install --formula rpennell/zmk-layer/zmk-layer
zmk-layer-menubar --self-test
brew services start zmk-layer
```

The formula installs a command, not an app in Applications. Managed Macs must
permit locally compiled software. Run `brew services start zmk-layer` from your
desktop session without sudo to start now and at login. Quit any other copy
first so only one helper registers F18.

- **Quit** stops the helper until next login. Use `brew services restart zmk-layer` to reopen it.
- `brew services stop zmk-layer` stops the helper and disables login startup.
- For a one-off launch instead of login startup, run `zmk-layer-menubar` directly.

Stable releases update both packages automatically. Run `brew update`, then
`brew upgrade --cask zmk-layer` or `brew upgrade --formula zmk-layer`.
Quit and relaunch the helper after upgrading. No background updater is installed.

## Download

[Download the latest DMG directly](https://github.com/rpennell/zmk-layer-menubar/releases/latest/download/zmk-layer-menubar-macos-universal.dmg). Versioned downloads are published to [GitHub Releases](https://github.com/rpennell/zmk-layer-menubar/releases) when a `v*` tag is pushed. Builds of `main` and pull requests are available under the [Actions run artifacts](https://github.com/rpennell/zmk-layer-menubar/actions/workflows/macos.yml) (GitHub sign-in required).

The universal DMG supports Apple Silicon and Intel on macOS 13 or later. Open the DMG, drag **ZMK Layer.app** to **Applications**, and open it. Quit an existing copy of the helper first. No compiler is needed. Builds are ad-hoc signed, **not Developer ID signed or notarized**, so a downloaded build may require explicit approval through macOS Privacy & Security.

**First launch:** follow [the installation instructions](packaging/INSTALL.txt), also shown on the GitHub release page. The DMG contains only the app and an Applications shortcut. Approval is required for this unnotarized build. The app has no Dock icon or startup window; a disconnected keyboard appears as `—` in the top-right menu bar.

The download includes no personal keymap. For an optional offline fallback, place your locally exported `keymap.json` in `~/Library/Application Support/ZMK Layer/`. The helper also falls back to a file beside its executable for source installations. Do not modify the signed app bundle. Login startup is optional: add the installed app under System Settings → General → Login Items, or adapt the launch-agent example below for a source installation.

Maintainers can build the DMG and SHA-256 checksum with `sh scripts/package.sh`. GitHub Actions cross-compiles both architectures, verifies the universal binary and app signature, runs its self-tests on the runner's native architecture, verifies the disk image, and uploads the disk image and checksum. Intel execution and physical keyboard behavior are separate hardware checks.

## Build and run

```sh
./scripts/build.sh
.build/zmk-layer-menubar
```

The label has a stable, left-aligned slot (80 points initially). It expands only for a longer name and remembers that width across launches, so shorter names never shift neighboring menu-bar items.

Repeated reports leave the menu-bar item and overlay untouched unless the label, detail, or raw layer name changes. The helper waits for HID events; it does not poll the keyboard.

Click the menu-bar label for **Show Keymap (F18)** or Quit. `—` means disconnected or awaiting a valid report; `!` means HID access failed (hover for details). For layer reports the helper opens only the vendor Raw HID collection, without exclusive access to the keyboard. It does not monitor system-wide typing or change key bindings. It can receive physical key positions from the configured keyboard.

```sh
.build/zmk-layer-menubar --demo       # use Next Demo Layer in the menu, no HID access
.build/zmk-layer-menubar --monitor    # print changes instead of showing a menu-bar item
.build/zmk-layer-menubar --studio-monitor # also report Studio status and layer count
.build/zmk-layer-menubar --self-test  # report parser, RPC and layer-label checks
```

By default the product name must contain `Toucan` (case-insensitive); see [Keyboard profiles](#keyboard-profiles). USB and Bluetooth use the same protocol; both need testing with the updated physical keyboard. Bluetooth may require removing/re-pairing the keyboard after adding a HID service; do not clear bonds preemptively. If macOS denies access, check System Settings → Privacy & Security → Input Monitoring. Unsigned-helper behavior on managed work Macs has not been tested.

## Firmware

Add these pinned projects to your ZMK config's `west.yml`, under `manifest.projects`:

```yaml
- name: zmk-raw-hid
  url: https://github.com/zzeneg/zmk-raw-hid
  revision: 6a37765dfab6197292e7a9f47305dcf87386d56a
- name: zmk-layer-overlay
  url: https://github.com/amunds1-dev/zmk-layer-overlay
  revision: 09952901aea87c64008d7e6c4a001ab6f82c01b5
```

Add `raw_hid_adapter` to the central half's existing shield list in `build.yaml`. Set `CONFIG_LAYER_OVERLAY_KEY_REPORT=y` on the central half for pressed-key highlighting, or `n` to omit key positions. When enabled, other Raw HID clients can also see pressed positions. Build and flash that half using your keyboard's normal procedure. Stock ZMK firmware does not provide these reports.

The [overlay module](https://github.com/amunds1-dev/zmk-layer-overlay) supplies the layer listener and query response; [Raw HID](https://github.com/zzeneg/zmk-raw-hid) supplies the transport. The listener's API calls exist in ZMK v0.3, but firmware compatibility must be validated for your board and configuration.

Names come from the firmware's actual active layer, not a separately maintained index table. Set `display-name` on your keymap layers, or name them through ZMK Studio. Renamed/reordered layers work without rebuilding this helper. `BASE mirrored`/`MIRROR` display as `BASE`, `_M`/` mirrored` suffixes are removed, and `STAY` displays as `LAYERS`. An unnamed layer displays `Layer N` instead of guessing.

## Optional login startup

For a checkout at `~/sources/zmk-layer-menubar`, save the following as `~/Library/LaunchAgents/local.zmk-layer-menubar.plist` after building. Adjust the executable path if your checkout lives elsewhere. The shell expands `$HOME` at launch time.

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>local.zmk-layer-menubar</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/sh</string><string>-c</string>
    <string>exec "$HOME/sources/zmk-layer-menubar/.build/zmk-layer-menubar"</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
</dict>
</plist>
```

Start immediately:

```sh
launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/local.zmk-layer-menubar.plist"
```

Stop and disable login startup:

```sh
launchctl bootout "gui/$(id -u)/local.zmk-layer-menubar"
rm "$HOME/Library/LaunchAgents/local.zmk-layer-menubar.plist"
```

There is no KeepAlive: choosing Quit keeps it stopped until you start it again or log in.

## Privacy

The helper has no network calls, analytics, or account integration. It queries layer state and reads Studio lock state, bindings and behavior details locally. Studio snapshots stay in memory; preferences include the reserved menu-bar width and overlay visibility and frame. Monitor mode prints layer names to standard output. Build products, logs and local handoff notes are excluded from the published repository.

## Protocol and checks

Usage page `0xFF60`, usage `0x61`, report ID 0, 32 bytes. Layer reports start `4C 01`; byte 2 is the active index, byte 3 the stable layer ID, bytes 4–7 the active mask, and bytes 8–31 a NUL-terminated UTF-8 name. Unknown types, wrong sizes, invalid UTF-8 and control characters are ignored. Queries are `4C 3F` padded to 32 bytes. The helper queries once on attach and again on system wake. Between those events the firmware pushes layer changes. Silence does not expire a layer; disconnect removes that device’s report. With USB and Bluetooth both attached, the most recent valid report wins.

`./scripts/build.sh` compiles the native binary and runs assertion-based protocol and redraw-regression tests. The self-test needs no keyboard, but initializes AppKit for an offscreen overlay check. Demo and monitor startup were smoke-tested; real layer transitions, macOS permissions, reconnects and Bluetooth remain hardware checks.

## Keyboard profiles

See the [two-key example](examples/macropad/), [Toucan2 profile and offline keymap](examples/toucan2/), and [installation instructions](examples/README.md). Both examples are available in the [release ZIP](https://github.com/rpennell/zmk-layer-menubar/releases/latest/download/zmk-layer-configs.zip).

The included [layouts.json](examples/toucan2/layouts.json) uses the Toucan2’s [ZMK physical layout](https://github.com/beekeeb/zmk-keyboard-toucan2/blob/6882c95bec5be89988e90feb621f78a7511e9ed7/boards/shields/toucan/toucan.dtsi)
in binding order, dividing ZMK coordinates and angles by 100. The app ships this geometry, not your bindings.

To customize, put `layouts.json` in `~/Library/Application Support/ZMK Layer/` (or beside a source build's executable) and restart. It replaces the built-in list; keep the Toucan2 entry if needed. Example two-key pad:

```json
[{
  "name": "Macro pad", "productContains": "My Pad", "keymap": "pad.json",
  "keys": [
    {"x": 0, "y": 0, "width": 1.5},
    {"x": 2, "y": 0, "height": 1.25, "rotation": -12}
  ]
}]
```

- First matching profile wins. Use `hidutil list` to check the product substring (case-insensitive). Optional decimal `vendorID` and `productID` further restrict matches. Only configure devices running the compatible Raw HID layer protocol. Detection selects the geometry profile. Studio supplies the bindings when available.
- Each key uses top-left x/y in key units (right/down), width/height default 1. Rotation is clockwise in degrees around the key center or an explicit absolute pivot (`rx`, `ry`). The drawing fits the rotated bounds.
- Key count is the length of `keys`. Each layer in the profile's local keymap (default `keymap.json`) must have exactly that many entries in the same order. For example, `pad.json` could contain `{"BASE":["Mute",{"t":"Play","h":"Stop"}]}`. User files take priority over executable-adjacent files.
- The most recent reporting keyboard controls the overlay. Demo uses the first profile. Invalid layout files disable device matching and log an error to stderr.

## Bluetooth permission and updates

Only wireless Studio sync uses CoreBluetooth. Layer reports, pressed positions and USB Studio do not require this permission. The app checks authorization without prompting on startup. If needed, select **Retry Studio Sync** to request Bluetooth access, or grant previously denied access under System Settings → Privacy & Security → Bluetooth. The explicit `--studio-monitor` diagnostic can also prompt.

An ad-hoc build has a different code identity when the executable changes. For consistent identity across local updates, set `ZMK_SIGN_IDENTITY` to the same valid Apple signing identity for each invocation of `scripts/build.sh` or `scripts/package.sh`. Keep the launch method and identifier stable. Without an identity, builds remain ad-hoc; macOS can request consent again.

## Live Studio sync

1. Connect a configured keyboard with both the Raw HID layer reporter and ZMK Studio enabled. Select the active output on the keyboard. If Bluetooth permission is undetermined, choose **Retry Studio Sync** to request access.
2. Check **Studio** in the menu. If locked, use the keyboard’s physical Studio Unlock binding. **Synced** means the app read the keymap; no local export is required.
3. Use **Show Keymap (F18)**. Layer reports select the snapshot by stable ID, not name or position. The footer distinguishes keyboard snapshots from local previews.

The helper attaches to the connected Bluetooth peripheral with the same unique product name or the USB modem port at the HID device’s location. It reads on connection, wake, unlock and Studio keymap change notifications. No polling or firmware edits. If the keyboard relocks, the last successful snapshot stays visible with its status until disconnect or a new session. Geometry still comes from the matching profile. A different binding count is rejected.

**Pause Studio Sync** releases the connection for another editor (especially USB). Unpause after editing to read again. **Retry Studio Sync** reconnects if a request stalls, the output changes, or the editor did not send notifications. If the keyboard has no Studio support, layer reports still work.

Studio reports behavior IDs and parameters, not the custom captions or macro internals in your source. Common key presses, modifiers, layer switches and tap/hold bindings get readable legends. Each profile can supply a `legends` dictionary for custom behaviors, e.g. `"space_tab": {"t":"Space","s":"Tab"}` (tap, Shift, optional `h` for hold). Exact `"name param1 param2"` entries take priority over name-only entries. Captions follow the live binding when you move it. Unmapped names with underscores become readable words.

## Floating keymap overlay

Choose **Show Keymap (F18)** in the menu-bar menu to enable or disable the overlay.
The checkmark and visibility are saved across launches. Closing the floating window
also disables it. It stays above ordinary windows without taking keyboard focus,
can be dragged/resized, and remembers its window frame.

**F18** is registered globally, without modifiers or Input Monitoring permission.
On Toucan2 firmware with the `layers_map` behavior, press either **Shift first**, then tap either **LAYERS** corner to show or hide the overlay. The firmware masks Shift and sends plain F18. LAYERS alone still selects layers. The app does not change firmware. If another app already owns F18, the menu
reports it as unavailable and remains usable. The shortcut is currently fixed to F18.

Optional Toucan2 fallback: export diagrams from a dotfiles checkout, then build and restart the helper:

```sh
./scripts/export-keymap.sh ~/sources/dotfiles
./scripts/build.sh
launchctl kickstart -k "gui/$(id -u)/local.zmk-layer-menubar"
```

The exporter uses keymap-drawer through uvx at build time, not at runtime. It reads
(but never regenerates or changes) the keymap and its label configuration. Private
layout data stays in the ignored `.build/keymap.json` beside the executable.
All 42 keys, shifted/held labels and mirrored layouts are included. The active report's
raw layer name selects the drawing, not the simplified menu-bar label.

A **Local preview** cannot verify that source matches flashed firmware or Studio overrides. Re-export only to update this fallback.
Missing files, unknown layer names and disconnection show a placeholder rather than
an unrelated or stale diagram. With firmware key reports enabled, pressed keys on either half light up until released. Raw HID type 2 supplies a complete little-endian mask (bytes 2–9, positions 0–63). The app keeps only current state in memory, never logs the mask, and clears it on wake or disconnect.

### Live trackpad gestures

Edit **`$gestures` in the same [keymap.json](examples/toucan2/keymap.json) as the layers**, then relaunch the app. Keep the IDs, rename or reorder labels, or remove entries to hide them. An empty array or no section hides the row. This controls the display, not what the keyboard sends. Studio replaces key bindings, not these labels. The exporter preserves existing gesture settings. To try it without a device, use `--demo` → **Next Demo Gesture** with a configured keymap.

The highlight shows the last gesture until the next contact, even if you lift your fingers immediately. Scroll arrows show wheel direction before host preferences. Pinch shows +/− and swipe shows the corresponding arrow. The left-button event can also be the start of a drag. No pointer coordinates are sent. No timers or global input monitoring are used.

Live feedback requires the Toucan2 central's [gesture reporter](https://github.com/rpennell/dotfiles/commit/bee974076348b5250bb45def07ddf524d5f6c291) in addition to the pinned modules above. The right half already forwards its input events. The reporter observes them before scaling and shortcut mapping. Remove `report-gestures;` from the precision pointer in the firmware generator to disable transmission; hiding the row only changes the app. Other Raw HID clients may see gesture codes. Older firmware shows the labels without highlights.

Raw HID `4C 03` is a 32-byte change report. Byte 2 is 0 for clear, 1/2 for left/right click, 3–6 for scroll up/down/left/right, 7/8 for zoom in/out, or 9–12 for swipe up/down/left/right. Remaining bytes are zero. Only the active keyboard updates the highlight; switching devices, disconnecting or waking clears it.

### Overlay checks

Stop the live helper to free F18, or pass `--render-only` to skip the hotkey test.

```sh
xcrun swiftc -o .build/overlay-test Sources/Layout.swift Sources/Overlay.swift tests/main.swift -framework AppKit -framework Carbon
.build/overlay-test
```

This checks saved visibility, close-to-disable, focus behavior, F18 registration and
its event handler, mirror lookup and disconnection. It renders `.build/overlay-preview.png`
and `.build/gesture-preview.png` for visual inspection. Physical key delivery and fullscreen/Space behavior still need
interactive hardware checks; the automated test sends a Carbon hotkey event directly.
