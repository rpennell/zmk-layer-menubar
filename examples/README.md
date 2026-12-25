# ZMK Layer configurations

Choose **one** folder. Copy its two JSON files directly into
`~/Library/Application Support/ZMK Layer/` and restart ZMK Layer.
Back up any existing files first. No firmware is changed.

- [macropad](macropad/): minimal two-key example. Replace `My Pad` with a unique
  substring of the product name from `hidutil list`. List keys in firmware binding
  order. Each layer needs one entry per position.
- [toucan2](toucan2/): the bundled Toucan2 geometry, matching rules and behavior
  captions, plus an optional offline map from [the tested firmware configuration](https://github.com/rpennell/dotfiles/tree/44db52242dc412e55800a50ea5d96e872971ff4b/keyboard).
  Its 21 firmware layers have 18 distinct display names: four picker layers
  share the same LAYER diagram. Live Studio sync distinguishes them by ID.
  For live use alone, the app already includes the profile; no files are required.

Studio data takes precedence over the offline map. Use **Pause Studio Sync** to
preview local labels. In a legend, `t` is tap, `s` is Shift and `h` is hold.
Pressed-key highlights require Raw HID position reports from the keyboard.

For the trackpad row, edit `$gestures` in the same [keymap.json](toucan2/keymap.json)
as the layers. Keep each ID, change its label, reorder entries or remove them,
then restart the app. Live highlighting requires gesture reports from the central
firmware; these labels do not rebind gestures.
