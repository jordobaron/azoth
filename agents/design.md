# Design and the Real Window

- The visual design follows Azoth's dark theme in `src/theme.rs` (dark grounds,
  warm grey ink, single gilt accent `#c9a45c`) and bundled fonts in
  `assets/fonts/` (Inter, JetBrains Mono, Grenze Gotisch).
- Rune's `El::pin(left, top, right, bottom)` takes edges in left/top/right/bottom
  order—not CSS top/right/bottom/left.
- Modal dialogs and popovers must separate their scrim sibling from the dialog
  surface and attach a no-op `.on_background_press` on the dialog so clicks on
  non-interactive space inside do not dismiss it.
- Headless `Runtime` tests render without a real compositor window; after a
  visible UI change, note what the developer should verify in the live window.
