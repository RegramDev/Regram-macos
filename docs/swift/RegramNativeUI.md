# Regram Loom Feature and Settings UI

All Regram feature and settings screens use Telegram's native Loom UI engine (`.loom` documents compiled by `LoomScreensPlugin` and hosted through `LoomScreens.make`). Legacy vendored `FormKit` (`InputDataController` / `TableRowItem`) has been removed from `RegramUI`.

## Screen Architecture

| Screen / Package | `.loom` Document | Library (`TelegramLibraries.json`) | Purpose |
| --- | --- | --- | --- |
| `RegramUI` | `regram.home.loom` | `regramHome` | Reza Pro settings home, category directory, Showroom, and live search |
| `RegramUI` | `regram.contextmenu.loom` | `regramContextMenu` | Message context menu visibility, drag reordering, and reset |
| `RegramUI` | `regram.peerlist.loom` | `regramPeerList` | Hidden Senders (with manual Peer/Channel ID input), Anti-Revoke Chats, and Recent Chats |
| `RegramUI` | `regram.appupdate.loom` | `regramAppUpdate` | Reza macOS app updater status, changelog, preferences, and GitHub link |
| `RegramUI` | `regram.form.loom` | `regramForm` | Declarative settings, editors, diagnostics, bookmarks, history, and search screens |
| `RegramUI` | `regram.modal.loom` | `regramForm` | Modal folder picker after joining a group or channel |
| `ChatUI` | `regram.mediadetails.loom` | `regramChatForms` | Media metadata inspector and JSON copy/export |
| `ChatUI` | `regram.outgoingtranslation.loom` | `regramChatForms` | Outgoing translation preview modal |
| `ChatUI` | `regram.bookmarktags.loom` | `regramChatForms` | Message bookmark tag editor |

`ChatUI` hosts its three Regram screens directly through `regramChatForms` and does not depend on `RegramUI`.

## Declarative Forms (`RegramLoomForm.swift`)

Use `RegramLoomPageControllerHost` and `RegramLoomDeclarativePage` for standard Regram settings, editors, and message browsers:

- Toggle switches: `toggleRow`
- Popup choice menus: `selectorRow` (`SelectorRow` + `ui.menu`)
- Navigation rows: `linkRow`
- Action buttons (with optional spinner): `actionRow`
- Read-only / clickable key-value rows: `valueRow`
- Checkmark selection rows: `checkRow`
- Text inputs (up to 6 slots `f0`–`f5`, plain or secure, with inline error & `ui.shake`): `inputRow`
- Sliders (`PreciseSliderRow`, normalized `0...1`): `sliderRow`
- Message rows with query highlighting (`Text(spans:)`), dates, tags, and checkboxes: `messageRow`
- XPC-decoded photos with spoiler conceal overlay: `photoRow` (served upright via `RegramLoomImages`)
- Embedded AppKit controls when needed (e.g., selectable ad-sample `NSTextView`, zoomable photo `NSScrollView`): `.native` via `Media(...)` + `LoomNativeControl`

## Orientation, Search Focus, and Lifetimes

- `RegramSettingsArtwork` renders upright `CGImage` badges (`generateImage` + upright `NSImage.precomposed()`). `RegramLoomImages` serves them without vertical flipping.
- Settings search deep links pass `focusItem` into `buildState(...)`, which resolves the target row ID and triggers `ui.reveal(data.focusId)` on appear.
- Every `RegramUI` screen tags its route identifier via `tagRegramLoomScreen(_:identifier:)`, read by `SettingsHooks.shared.regramControllerIdentifier` so the Settings root sidebar highlights the active section (`regram`, `bookmarks`, or `update`).
- Cancel background work and timers in `onDisappear` and `onDeinit`. Do not expose the removed full-data wipe feature or its search/deep-link actions.
