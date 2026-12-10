# Keymap overlay implementation plan

Goal: implement the floating keymap and menu toggle approved in chat, plus a global hotkey.
Architecture: native nonactivating AppKit panel, native keycap drawing, Carbon F18 hotkey.
Use parsed keymap-drawer JSON exported from the local keyboard source; no firmware/device writes.
Alternative: SVG web view adds a browser runtime without helping the fixed 42-key geometry.
Defaults chosen: overlay off initially, saved visibility and frame, F18 without modifiers.
Local keymap preview is explicitly labeled because the source has unflashed changes.

- [x] Export all normal/mirrored layer labels; validate 42 keys per layer.
- [x] Preserve raw report names, resolve diagrams without discarding mirror identity, test unknown names.
- [x] Add floating panel, persistent menu setting, close-to-disable and global F18 toggle.
- [x] Build and run existing/new self-tests; check launch and overlay lifecycle; document usage and limits.

No new runtime dependencies, no dotfiles or keyboard changes, no commits/push requested.

Verification: optimized build, parser/keymap self-tests, separate native overlay lifecycle and hotkey-handler tests passed. Render inspected; focused review found long-label truncation, fixed with wrapping. Physical F18 input and fullscreen Spaces were not exercised. Live launch agent restarted after the checks.
