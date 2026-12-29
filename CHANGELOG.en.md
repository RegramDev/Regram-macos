# Changelog

[简体中文](CHANGELOG.md) · **English**

## 13.5.0 (283731) — 2026-12-29

- Fix and enhance **#33** across outgoing translation, media saving, gallery forwarding, crash feedback, and CJK IME search:
  - Add per-chat **Auto-Translate & Send on Enter** (available from the chat `⋯` menu, send-button context menu, Outgoing Language picker, and per-chat Reza Pro / Chat Preferences): when enabled, pressing Enter translates input into the chat's target language via the configured LLM translation service and sends it immediately without clicking Send or confirming; includes an inline progress spinner, Escape/click cancellation, draft-change cancellation, and IME composition protection; keeps original text unsent on failure or unconfigured LLM, and restores normal sending when disabled.
  - Fix image saves failing or producing unreadable files: unify area-based full-resolution representation selection, fix `fetchedSaveMediaData` completion/pause races, resolve symlinks before encrypted `MediaBoxContent` reads/copies, validate plaintext image magic bytes (rejecting empty files and `TGMBENC1` ciphertext while matching true file extensions), and fix Gallery save-panel window level and atomic-replace fallback.
  - Fix the Gallery preview Forward button not responding: resolve `.popUpMenu` window-level and focus-stealing conflicts for share modals and grouped-photo menus, and wire Gallery forced forwarding when "Allow saving protected content" is enabled.
  - Fix one-click crash/diagnostics feedback silently failing and harden crash hotspots: replace upstream bot routing with Reza's one-click feedback workflow (sanitized diagnostic + `.ips` summary copied to clipboard, logs revealed in Finder, pre-filled GitHub Issue opened) with explicit success/failure UI and mark-handled-on-success semantics, and eliminate force-unwrap/OOB hazards in Gallery and Media Details.
  - Fix Chinese IME composition Return/Escape conflicts losing focus or clearing input across chat search, chat-list search, and the Share/Forward picker search field.
- Upgrade and add **#34** group bulk message selection: upgrade "Select from Author" to paginate and select all messages from that user in the current group/topic (safely persisting fetched messages to Postbox so deletion and forwarding work on previously unloaded history while filtering migrated peer IDs and service actions, with cancellable progress), and add a dedicated **"Select All My Messages"** action in both the group chat `⋯` menu and the customizable message context menu.
- Add full **#35** multi-account independent windows support: expose **"Open in New Window"** (plus Focus/Close Window) across the bottom tab bar, Settings accounts list, Quick Switcher (`⌘⇧M`), Status Bar menu, and macOS `Window` menu, with per-account window frame persistence, session restoration across relaunch and passcode unlock, isolated Metal root-layer handling, secondary-window online presence, account-scoped notification routing and read sync, and leak-free window teardown.
- Add **#36** Group Keyword Monitoring under Settings → Reza Pro → Tools → Keyword Monitor: configurable contains/whole-word/regex rules (case sensitivity, CJK-aware boundaries, and 5ms ReDoS protection), chat-type and per-rule chat scoping, lightweight Postbox live observation (including muted groups), system notifications and clickable in-app banners that jump directly to the matched account and message, a searchable match history inbox with keyword highlighting, a rule tester, and per-chat mute controls.
- Fix Chinese precise dates (including Stars transaction rows and all full-date labels across the app) swapping day and year (e.g. `6年12月2026日 7:13 AM` instead of `2026年12月6日 7:13 AM`): detect and correct non-positional year-before-day cloud language pack templates in `LocalizedDateFormatting` (and trim dangling leading year markers when formatting yearless dates), and provide positional `%2$@年M月%1$@日 %3$@` overrides for Simplified and Traditional Chinese in the bundled Reza language pack.

## 13.5.0 (283730) — 2026-12-27

- Fix **#28** where icons in the floating bottom capsule tab bar appeared completely blank when `LottieRenderService.xpc` is unavailable or fails: retain static normal/selected fallback artwork on `TabAnimatedItem` and render tinted in-process fallbacks (`accentIcon` / `text`) in `MainTabLottieLayer` immediately and on XPC failure while seamlessly switching to Lottie frames when available, forward backing scale and clamped `[0, 1]` device RGB colors, and propagate theme updates in `MainTabBarChromeView`.
- Add **#29** "Other Messages from This User" to group and supergroup message context menus (configurable and reorderable under Reza Pro → Chat & Messages → Context Menu) for quick in-chat author history search, and fix live sender switching and `from:` token clearing when the chat search bar is already open.
- Fix **#30** where items under Reza Pro → Chat & Messages → Context Menu displayed raw localization keys (such as `menu.saveStickerToCameraRoll`, `menu.speak`, `menu.saveToFiles`): add all missing `menu.*` titles across English, Simplified Chinese, and Traditional Chinese and sync `RegramContextMenuConfiguration.supportedItems`.
- Fix **#31** profile and chat bubble rendering bugs:
  - Inherit colored profile card backgrounds (`PeerInfoCardAppearance`) for the Profile "Reza Pro" entry—including the translucent gradient fill, white title, tinted summary count, and tinted disclosure chevron—while preserving plain light/dark theme styling.
  - Enforce minimum bubble and media widths across compact chat rows so long right-aligned status lines (views, author signature, original forwarded timestamp, `#messageId`, and seconds) never overflow past the left edge of the bubble.
  - Vertically slice very long message text and media captions (~3,600+ characters exceeding single-bitmap raster limits) along clean line boundaries while preserving quote/code styling, links, inline custom emoji, and continuous cross-slice selection/copying instead of rendering blank regions.

## 13.5.0 (283729) — 2026-12-20

- Fix **#23** where opening external links routed to Reza failed to navigate to the target channel or group: register the `rg://` URL scheme and normalize non-settings `reza://`, `regram://`, and `rg://` links to `tg://` while preserving Reza settings deep links.
- Fix **#24** where clicking Unmute on a muted chat in the chat-list context menu did nothing because the item also carries a Sound submenu: support direct clicks on submenu items (`picksWithSubmenu`) and clear the no-op click handler on the Sound row.
- Fix group online member counts diverging from iOS by lowering the supergroup server-side `messages.getOnlines` threshold from `> 200` to `> 50` members across chat headers and profile views.
- Upgrade on-device ad filtering to **ReSieve 1.6.0** (`2026-12-19.1` Core ML weights) with full engine and UI parity: entity boundary alignment, normalized template and char-3-gram Jaccard similarity protection for explicit chat/global normal corrections (including captioned media), deterministic newest-first global ordering, message/chat/global correction scopes, 10,000-sample oldest-pending auto-eviction, per-chat pending deduplication, local PII-redacted sanitized dataset export, per-chat recording toggle and exemption, and upgraded native Loom Samples UI with All/Pending/Reviewed tabs and batch actions.
- Add **Inactive Groups & Channels Cleanup** under Settings → Reza Pro → Tools: filter by 30/90/180/365-day threshold, All/Groups/Channels tabs, archived toggle, search, read-only server verification, and safe batch leave (`deleteGloballyIfPossible: false`).
- Add **Forced Forward for Copy-Protected Chats**: when "Allow saving protected content" is enabled, force-forward single or multi-selected messages via the native Share modal while preserving albums, rich text entities, spoilers, and captions (excluding secret, self-destructing, paid, and expired content).
- Add **Cloudflare Update Source & Auto-Update Fallback** (`https://reza.vki.im`): serve `/macos/update/latest.json`, `/macos/download/:tag/:filename`, and `/macos/appcast.xml` from `cloudflare/reza-source/`, automatically fall back between GitHub and `reza.vki.im` on rate limits or download errors with strict HTTPS host allowlisting, exact byte-size, and SHA-256 verification, and link the update source in the App Update screen.
- Enhance Message Filters & Profiles: add optional rule names/notes, Clear All Rules, and Merge vs Replace import choice; add Mutual Contact indicator (enabled by default in Appearance settings); consolidate per-chat controls into a single Profile "Reza Pro" entry.
- Port shared core fixes: skip `/commands` and protected entities for default outgoing formatting; fix APFS partial-file disk usage 8× inflation (`st_blocks * 512`), Rust worker `PROTOCOL_ERROR_ANSWER_LOST` stalls, proxy timeout/replay caps, multipart upload/download/CDN/V1 fetch stalls, and unread reaction counter jumps.

## 13.5.0 (283728) — 2026-12-14

- Fix **#20** where the in-app updater always failed with `"Unable to find valid update information for this Mac"` when `SUPublicEDKey` is absent and a local `file://` appcast feed is used: allow local `file://` feeds in Sparkle 2, validate extracted updates without `SUPublicEDKey` via content length, expected build version, and `TGVerifyUpdate` bundle/signature verification (supporting both certificate-signed and `--unsigned` ad-hoc builds), and preserve real updater session errors instead of masking them as invalid release errors.
- Fix bot messages whose inline keyboards contain blank spacer buttons (`" "`, empty strings, or zero-width characters) rendering as large empty gaps: keep blank inline buttons drawable and tappable without failing the whole keyboard layout, and route refused `ChatCompactTextItem` rows through the visible fallback instead of leaving an empty hosted view.
- Fix gift messages (Star gifts, collectible gifts, Premium gifts, etc.) failing to render and leaving blank gaps: route rich gift card text (custom emoji, spoilers, blockquotes, code blocks) through `ChatLoomTextBubble.hostLayout`, handle whitespace-only notes, refunded unique gifts, and missing target peers gracefully, include `ChatCompactServiceCardItem` and other compact rows in `dirtyPresentation` on width/context changes, restore gift card and service fallback paths in `ChatLoomHistoryItems`, and trigger visible refusal fallback whenever drawn-row admission rejects a compact row.
- Fix repeated macOS login Keychain password prompts after every `--unsigned` ad-hoc update for `org.telegram.passcode.v1` passcode credentials, `Reza.Services` API keys, `org.telegram.ton-wallet.*` wallet secrets, and `TMASecureStorage` Mini App storage: store secrets in `0600` files inside Reza's isolated container (`.adhoc-keychain.v1`) when running ad-hoc without Data Protection entitlements, with silent-if-absent one-time migration from legacy login Keychain entries so subsequent updates never prompt again.

## 13.5.0 (283727) — 2026-12-13

- Fix custom emojis in grouped file and single music captions rendering as the internal clown placeholder `🤡` by enabling rich inline emoji caption layout and restoring caption link click support.
- Restore the original Unicode fallback emoji in `ChatCompactTextLayout.plainValues` and `ChatCompactPollCard.stripped` whenever embedded attributes are stripped, preventing `🤡` placeholder leaks on fallback paths.
- Fix collapsible blockquotes with inline styling (such as bold spans) splitting into multiple separate quote boxes when delivered as adjacent `.BlockQuote` entities by merging adjacent/overlapping blockquotes with matching `isCollapsed` state and sorting entities by range before merging.

## 13.5.0 (283726) — 2026-12-13

- Sync upstream Telegram for macOS to `13.5.0` (`46a3378e`, build `283726`, Layer 237) and rebase `patches/reza-telegram-core.patch` onto Layer 237 (64-bit `threadId`, Monoforum replies, DNS transport, and codegen pipelines).
- Upgrade on-device ad filtering model **ReSieve to 1.5.0** (updated Core ML weights and manifest from `RegramDev/ReSieve`, reducing conversion error to `0.0009` and automatically invalidating legacy semantic caches).
- Complete rename from Regram to **Reza**: application name, executable (`Reza`), icon bundle (`Reza.icon`), main app and all 16 XPC services / Share extension bundle identifiers (`app.reza.macos.*`), Swift packages (`RezaCore` / `RezaSignals` / `RezaServices` / `RezaUI`), Loom screens/libraries (`reza.*`), API credential variables (`REZA_API_ID` / `REZA_API_HASH`), and build/release scripts are fully switched to Reza and isolated from both Telegram and legacy Regram.
- Add `--unsigned` / `--adhoc` Release packaging and local install support, and fix repeated macOS Keychain password prompts in ad-hoc signed builds along with the stale `"Telegram"` ACL label.
- Add a toggle to hide the **News** tab (synced between Settings → General → Interface and Reza Pro → Appearance → Bottom Bar; immediately hides the tab, skips prewarming, and tears down the news reader).
- Fix all open GitHub issues:
  - **#12**: Make the multi-account login limit configurable in Reza Pro → Tools (4–20, default 10), wired across account switcher, settings root, add-account flows, and Premium limit gates, and fix strict-weak-ordering bugs in Quick Switcher with >4 accounts.
  - **#13**: Honor "Allow saving protected content" across macOS capture exclusion (`CaptureExclusion`), chats, Stories, shared media, Gallery, Translate, and Edit History so screenshots, screen sharing, copying, and exports are not blocked when enabled.
  - **#14**: Fix the 100% crash when opening image/video Stories caused by force-unwrapping a `nil` `magnifyView` in `StoryImageView.updateLayout`.
  - **#15**: Block messages forwarded/reposted from hidden channels/users even when reposted by another channel; add manual Peer/Channel ID entry in Hidden Senders and a "Hide Original Sender" action in the message context menu.
- Migrate all Reza UI to native **Loom (`.loom`)**: rewrite all `RezaUI` screens, ChatUI's 3 Reza forms (Media Details, Outgoing Translation Preview, Bookmark Tags), and the in-app Updater screen into 9 `.loom` screens and 6 Loom libraries; delete vendored legacy `FormKit/` and remove the `ChatUI -> RezaUI` `*UI -> *UI` dependency; fix Loom quick-translate dispatch, form refresh/Return-key handling, and peer-list regressions.
- Fix upside-down / flipped icons and badges across 18 call sites (including the purple "Level 50" badge next to "Disable Ads", Privacy & Security, Chat List, Create Group, TON Connect, Instant View, WebApp browser, Settings Root, and Loom icon bridge).
- Fix 5 lag/stuttering hotspots: add a 2048-entry `NSCache` and single-pass layout scan for quick-translation detection, cache thread-local `DateFormatter`s for edit badges, narrow all 12 `regramPreferenceChanges` subscriptions to specific keys, coalesce chat-list ad-filter evaluation into a single snapshot pass, and short-circuit revoked opacity lookups.
- Fix broken small features and stability regressions: Pangu spacing on media captions and rich drafts, Finder filename preservation on image paste, list-mode quick translate on album captions, context-menu restrict/report entries and separators, duplicate Portuguese outgoing-language entry, SwiftPM lowercase `.lproj` fallback for Simplified/Traditional Chinese localization, sidebar/chat list/forum rows/peer rating/app icons/gifts & wallet artwork, PiP teardown races, and 64-bit `Int64` thread IDs in the Share extension.

## 13.4.0 (283643) — 2026-12-04

- Sync upstream commit `098396da` to restore code syntax highlighting in Release builds.
- Fix broken channel comments/discussion entry: forward `admittedChrome.regions` in `ChatLoomDrawnAudio` so `.comments`, `.commentsOverlay`, share, and avatar hit regions work on audio, voice, file/document, round-video, and grouped-audio channel posts.
- Fix Gallery and Stories playback: eliminate duplicate overlapping video audio on live postbox message updates, fix PiP-to-Gallery return and teardown cleanup, refresh Gallery quality menu state, stop external video audio leaks, pause PiP/global audio while viewing Stories, and restore story unmute volume.
- Adapt Regram features to 13.4.0 MediaBox at-rest encryption: route Gallery export, Story export, original-image clipboard copy, Media Details inspection, and Local Gifts snapshots through `MediaBoxContent` / `ImageDecodeXPC` / `mediaBoxAsset`, and keep Gallery Save As panels above the viewer.
- Fix chat list crashes, selection, and options: resolve the `ChatListLoomRows.link` (`EXC_BAD_ACCESS`) concurrency crash; fix custom-folder selection highlight drops, selected-row text contrast, pure keyboard navigation, and selection rollback on blocked chats; fix compact mode, 1/2-line previews, search avatars, archive/community rows, `.allChats` startup folder, `allChatsHidden` shortcuts/reordering/folder limits, bottom folder bar and connecting banner offset, Contacts tab sync, Forum sidebar (selection, menus, revoked filtering, separators, group remarks), `⌘Tab` Secret Chat entries, and manual folder non-empty guards.
- Fix chat interactions, profile rows, privacy, and updater: preserve hidden channel bottom bar across updates, allow non-reply double-click actions in broadcast channels, remove duplicate unpin confirmation alerts, honor story-hiding on chat bubble avatars and group members, guard empty-composer send menus when recording button is hidden, preserve rich-draft/streaming send button state, honor `allowSavingProtectedContent` for welcome copy and selected-text translation, fix left-aligned Todo/Poll/Unsupported bubble insets, fix Group Info exposed-settings separators, disabled permission switches, folder-tags deep-link reveal, and `hideNames` forwarding (album/poll validation, paid Stars, delivery feedback); fix 64-bit local PeerId search, anti-revoke reset retention, Sparkle 2 `.dmg` / non-EdDSA update installation, missing file-limit action hooks, and restore missing files in `patches/regram-telegram-core.patch`.
- Reduce Release app and DMG size by applying `swift-optimization.xcconfig` (`-Osize` and reflection metadata stripping), stripping debug/local symbols across all nested Mach-O binaries, removing raw `.loom` sources, and pruning the unused duplicate `ReSieve.mlmodelc` from `TelegramShare.appex`.

## 13.4.0 (283642) — 2026-12-03

- Sync upstream Telegram for macOS to `13.4.0` (`c364d063`, Layer 235), adapting `Loom`, `SharedCore.framework`, `LeanSyncCore`, and sandboxed XPC helper services, and bump the build number to `283642`.
- Isolate all 16 XPC helper services and the updater helper under `app.regram.macos.*` bundle identifiers, embed each service's sandbox/Enhanced Security entitlements with Hardened Runtime during release signing, and enforce `Sparkle.framework` bundling—preventing App Sandbox container ACL conflicts with official Telegram that left avatars and photos blank.
- Fix Xcode 27 launch crashes caused by missing precompiled `default.metallib` shaders in `MetalEngine` and `DustLayer`, with runtime shader source compilation fallback.
- Fix bugs uncovered with all features enabled and issues previously hit on iOS: Pangu spacing attribute leakage and linear UTF-16 scanning, ReSieve long-message bounds, inline-code/separator projection, composed-character sample alignment, semantic cache reloads and CoreML temp cleanup, Google regional language codes, LLM model listing pagination, composed-character truncation in language detection, Apple System Translation fallback without a key window, cached Keychain credentials, minimum 5-character nickname mention checks, and Gallery streaming priority hooks.
- Polish the Reza Pro native macOS settings UI: adopt macOS System Settings-style gradient SF Symbol badges and fix upside-down entry/category icons, add hover states and accessibility values for navigation rows, align text input theming and validation shake animations, enable live slider previews, and stop returning from settings subpages from stealing focus back into search.

## 13.2.0 (283474) — 2026-12-01

- Update ReSieve to 1.4.0 model weights and threshold (`0.96`), and fix sample management, window scoring, and chat-list ad preview refreshes.
- Expand cat app icons to 17 designs (13 new fluffy, sitting, and loaf cat icons), add dark-mode variants for all 17 cat icons, and set Fluffy Ginger (Mint) as the default icon while keeping any previously selected icon.
- Overhaul media downloading and saving: use atomic App Sandbox replacement writes to prevent save failures (Cocoa Error 513), and fix 0-byte, >2 GiB, and sparse-cache status handling, file-reference refresh retries, Gallery/Story and HLS exports, download/pause/cancel button states, Recent Downloads, and copy-protected auto-save guards.
- Overhaul the image loading pipeline and UI: fix stalled loads after expired file-reference revalidation, progressive full-size quality caching and EXIF orientation, blurred wallpaper rendering crashes, video first-frame and Lottie caches, fetch priority inversion, Gallery blank pages/reloads and spoiler cache poisoning, plus Stories, Live Photo, avatars, webpage previews, and multi-display Retina scaling.
- Backport standalone crash and stability fixes from Telegram for macOS 13.3.0, and fix issues in the rich-text editor, DoH/IPv6/proxy networking, privacy and pins, speech transcription, Pangu spacing, custom fonts, clipboard images, bookmarks and aliases, the Share extension, and the updater.

## 13.2.0 (283473) — 2026-11-22

- Rename the app to Reza and add four cat icons (Orange Tabby, Calico, Siamese, Tuxedo), with Orange Tabby as the default. The bundle identifier, install location and automatic updates are unchanged, and a previously selected icon is kept.
- Add "ReSieve Filter Records" to channel and group profiles to review the original text filtered in that chat, correct misjudgements or delete records; records stay available after filtering is paused for the chat.
- Translation: send message and segment requests in parallel (as on iOS), fall back to Google when the default Telegram translation fails, and remove the dead Google CN and Microsoft backends, migrating saved and imported settings to Google.
- Rich-text messages support quick translation, the translation window uses the selected service for them, and ReSieve filters ad blocks inside rich-text messages.
- Fix chat list preview flicker when ReSieve detects an ad: keep the last settled preview while recalculating and drop unnecessary throttling on macOS.
- Apply ghost mode's "don't send online" change immediately; anti self-destruct also keeps view-once media in cloud chats.
- Link preview repair: default Instagram host is now instagramfix.com (migrating stored values), add www.tiktok.com and reddit.com, and merge remote rules with the built-in ones.

## 13.2.0 (283472) — 2026-11-18

- Merge Telegram for macOS upstream through `38309ec9`.
- Update ReSieve to 1.3.0 weights and threshold (`0.9835`), and align parameters and filtering pipeline with iOS: add account-local persistent semantic cache, reviewed sample index, window score cache, and async inference scheduling.

## 13.2.0 (283471) — 2026-11-16

- Merge Telegram for macOS upstream through `4f71cdd5`.
- Add ReSieve on-device filtering for Chinese ads in groups and channels, including pinned messages, replies, and chat-list previews. Review and correct local samples in Message Filters.
- Align the ReSieve status, show the full model status, and label filtering outcomes in the sample list.
- Prioritize filtering in the active chat and coalesce updates by chat. Bundle a precompiled model and use the Neural Engine on supported Apple silicon Macs to speed up screening for ordinary content.

## 13.2.0 (283470) — 2026-11-15

- Regram settings are shared across accounts on the same Mac. The upgrade uses the main account's existing settings first and matches the startup folder by name.
- Keep Telegram's camera in the attachment menu and remove message screenshot export.
- Refresh open previews when the large-photo setting changes. Restore large-photo sending, Enter-to-send, and outgoing-message alignment from settings backups.
- Keep sticker sizes above 100% and retain eligible attachments when a mixed paste includes an oversized file.
- Remove duplicate link-preview search results and retired settings entries. Use the localized Save label for deleted-message markers.

## 13.2.0 (283469) — 2026-11-13

- Fix high CPU usage caused by repeated chat history scans when the translation language cache failed to load.
- Turn off channel reactions when the Enable Reactions switch is turned off.
- Forward the entire album when using Forward → More… on an album item.
- Fix member permission exceptions that unintentionally blocked inline bots.

## 13.2.0 (283468) — 2026-11-13

- Merge Telegram for macOS upstream through `c64a3ea7`.
- Add the original Telegram icon under Settings → Appearance → App Icon.
- Fix sponsored banners escaping the hide setting, stale filtered previews in the archive and pinned messages, and missed matches being cached after a regex timeout.
- Restore translation controls in both directions between Simplified and Traditional Chinese. Retry long plain-text messages in chunks when Telegram reports a length error, preserving line breaks and link positions.

## 13.2.0 (283467) — 2026-11-11

- Fix stale sync results moving a group back to the main chat list after you send a message in the archived group.
- Merge Telegram for macOS 13.2 through `ec221d85`.
- Preserve retained deletions and edit state when chats refresh, and prevent background refreshes from restoring stale profile music.

## 13.1.0 (283396) — 2026-11-09

- Skip deleted messages in chat-list previews and fall back to the previous visible message. Retained deleted messages remain available inside chats.
- Add “Align my messages to the left” under Regram Pro chat and message settings, off by default. Preserve outgoing colors and read receipts, with matching group avatar and side-action layouts.
- Keep the community add-chat button above the bottom navigation bar and reserve scrolling space for the last row, including bar visibility and window-size changes.

## 13.1.0 (283395) — 2026-11-05

- Stop showing revoked messages when retention is disabled. Ignoring auto-delete or self-destruct timers now pauses only the corresponding timer without adding a revoked-message marker.
- Group retention, bot exclusion, and revoked-message markers together. Enable the latter two only while retention is on, and add an independent dimming switch to marker settings.
- Unify native and Regram sending preferences. Enter or ⌘Enter sends according to the selected option, while the other inserts a newline in plain input, rich text, and media previews, preserving composition and undo behavior.
- Fix sponsored-message filtering across chat, search, and video ad surfaces.
- Use Regram branding in the app menu and About window while preserving the existing Preferences navigation.
- Merge upstream through `56116933`, including search peer menus, accessibility labels, gift layouts, and the Recent Actions header and search entry, retaining Regram filtering and translation features.

## 13.1.0 (283394) — 2026-11-03

- Display retained deleted messages at 50% opacity, fading the text, media, bubble and timestamp together to distinguish them from ordinary messages.
- Merge seven upstream updates through `5c8b687e`, preserving Regram's message retention, filtering and translation extensions.
- Fix video playback when Telegram codec metadata is missing, paused seeks showing stale frames, and stale frames when resuming playback.
- Preserve structured code and quote formatting through copying, pasting, editing and input-attribute inheritance.
- Keep reaction actions usable after message-row updates and recheck message eligibility and permissions before applying them.
- Unmute individual topics with one click while the forum is muted. Ignore empty-peer read indices when switching chats.
- Read the Mac model from IORegistry to reduce startup waits. Retain Regram's menu screen-boundary constraints and add upstream positioning regressions.

## 13.1.0 (283393) — 2026-11-01

- Merge 18 upstream updates through `55830942`, retaining Regram's message menus, filtering and translation extensions.
- Preserve photo wallpaper proportions and fix extra cropping on apply and excessive zoom in short chat windows.
- Explicitly request biometric confirmation for wallet access without reusing an earlier evaluation. Keep the previous session when confirmation is cancelled or fails.
- Fix Chinese, complex emoji and combining-character word selection in messages and both Article editors. Expand rich previews for tables, details, media captions and buttons.
- Keep Article drafts across relaunches, save inline and standalone edits, and isolate accounts, chats and topics.
- Recover profile music loading after failures; fix cache refreshes, duplicate pagination and concurrent mutations while retaining playback. Refine download cover and progress presentation.
- Translate already-sent foreign-language messages in live chat translation, preserving reply/pinned policies and Regram provider/tone cache identity.
- Add restrict/ban actions to group recent actions with fresh authorization. Invalidate old avatar-menu actions when rows are rebound or removed.
- Preserve typed text when sending stickers/GIFs from the panel. Correct folder pinned order and forum video-chat links.
- Remove individual recent emoji, set status from emoji-pack previews, expand active-device details and add read/unread actions to search menus.
- Refine hint corner radii, narrow-bubble arrows and resize animations. Correct connection-status header layout and skip interface effects while system audio is muted.

## 13.1.0 (283392) — 2026-10-30

- Follow upstream through `de608bb0`, including chat-date navigation, menu hover timing, and native interaction fixes.
- Refine Regram Pro grouped forms with Telegram search and category controls. Fix search focus, category switching, narrow layouts, and accessibility; add the silver icon.
- Fix delayed appearance changes, mixed colors, and stale transition overlays. Reduce repeated preparation and queue contention during settings, folder switching, and scrolling.
- Remove the macOS full-data wipe entry and implementation while retaining category settings backup and restore.
- Make native switches read current values during rapid or interleaved actions and immediately after restoring settings. Preserve current local profile values in showroom switches.
- Apply link-preview, link-repair, and automatic-inline settings to unchanged drafts. Cancel hidden-page queries and reject stale callbacks.
- Preserve code-block languages and rich-text attributes through Pangu spacing, including mentions, links, custom emoji, quotes, and formatted dates.
- Keep pasted browser/app images on the photo preview path despite temporary filename extensions or high DPI, independently of the highest-quality option. Handle static WebP consistently.
- Fix ordinary documents being misdetected as images and mixed-paste preparation failing. Retain native photo-dimension and animation-format limits.
- Remove cancelled translation entries, bound completed transcription history, and avoid retaining complete messages in retry actions.
- Expand combination, concurrent-service, pasteboard, native-switch, and lifecycle regressions without sending real chat messages.

## 13.1.0 (283383) — 2026-10-29

- Merge 13 upstream updates through `191789f8`, including device renaming, chat header search and topic actions, Stars price confirmation, and button styling.
- Add “Show Group Admins” to the group menu. Allow text selection in copy-restricted groups when saving protected content is enabled.
- Add “Don't retain bot messages” based on message authors. Place it with deleted-message retention in a separate group and enable it only while retention is on.
- Reduce queued work during long sessions by cancelling stale navigation, hidden chat rendering, preloads, and preview tasks.
- Correct stale folder snapshots, pagination, and bot category contents. Improve list refreshes and the scrollbar shrinking abruptly on the first scroll after switching folders.
- Coalesce repeated Story status refreshes during fast scrolling to reduce auxiliary work.
- Fix link hover previews remaining after the pointer leaves and menus extending beyond the screen.

## 13.1.0 (283382) — 2026-10-28

- Merge nine upstream fixes through `78be930d`.
- Allow Save As for undownloaded files, audio, images, and shared media, preserving Regram save-menu settings and original-image copying.
- Fix duplicated or missing rows after drag-and-drop, including folder and Saved Messages dialog ordering.
- Correct avatar-menu mention ranges and channel-author handling, preserving nickname mentions and author-message navigation.
- Keep the current reply when sending an Article and clear the reply state after sending.
- Correct forum message-link positioning, Saved Messages dialog pinning, and multiline draft previews in the chat list.
- Use a neutral AI translation tone by default and open video chat and livestream invite links in the call interface.

## 13.1.0 (283381) — 2026-10-28

- Fix partially sharp, partially blurred progressive image previews.
- Correct chat input candidate-window positioning and rich-text composition, selection, and undo handling.
- Remove custom fonts and restore native interface and message typography.
- Restore message double-click actions and the editing-unavailable override.
- Send repeat actions immediately, preserving topics, send-as identities, and existing drafts.
- Repair the list background of previously imported Regram Graphite palettes automatically.
- Add an on-demand capture tool for slow sessions.

## 13.1.0 (283377) — 2026-10-27

### Interface and navigation

- Keep the official native bottom bar and item order, with optional contact visibility. Regram Pro and General settings share the call panel switch.
- Adjust bottom bar width from 50% to 100% and optionally show labels. Labels increase the bar height; disabling them restores the original height.
- Apply bottom bar switches when released, without waiting for the animation to finish. Avoid repeated chat and settings refreshes for navigation changes.
- Correct list backgrounds in the Regram Paper and Graphite palettes to restore rounded settings groups and remove extra separators. Reimport the updated palette to apply the fix to an existing theme.
- Remove the separate swipe-to-delete setting; chat list swipes use the shared swipe mode.
- Remove the macOS media loading experiment, restore upstream media fetching and playback, and ignore its legacy backup setting.

### Upstream sync

- Merge nine upstream commits through `e1883098`.
- Improve chat search result corners, message menu performance, and message search by author.
- Include author, time, and reply context when copying messages; add password visibility to two-step verification login.
- Correct wallet gift drop positions and text layering, and unify gift tile corner radii.

## 13.1.0 (283374) — 2026-10-27

### Added and improved

- Separate Apple Silicon and Intel packages, with matching architecture throughout each app and its embedded components.
- Automatic update checks, downloads, and installation on quit, with download digest and signing identity validation.
- Message bookmarks on the main Settings page, with an enable switch that preserves saved bookmarks and tags when disabled.
- Native Regram Pro, bookmark, and author-message screens, with complete sidebar selection corners and corrected search state after returning.
- Faster filtered previews, unread synchronization, and folder switching through fewer repeated queries, text expansions, and rule matches.
- Avoid unnecessary interface-wide refreshes when returning to the app without a font configuration change.
- Image translation follows the selected service and Chinese language variant, with stable region mapping and clear size-limit feedback.
- Merge 15 upstream updates covering Liquid Glass controls, shared media, photo editing, batch photo saving, and message reactions.

### Fixed and changed

- Fix input crashes and profile navigation for mentions; pasted images default to photos.
- Fix network policy saving and reconnection, data center result display and copying, and configuration diagnostics.
- Accept complete request paths in model base URLs and fill in the provider path when omitted.
- Fix image translation loading states, misplaced regions, shrinking layers, and stale results after switching images.
- Adjust profile data center, Peer ID, registration estimate, and local gift display.
- Remove message summaries and message screenshot export.

## 13.1.0 (283368) — 2026-10-26

### Added

- Regram Pro settings, settings search, and English, Simplified Chinese, and Traditional Chinese interfaces.
- Settings backup and restore by category.
- Message bookmarks, tags, group aliases, recent chats, and message searches by author within a group or across shared groups.
- Customizable message menus, resending and forwarding without attribution, selecting messages by sender, and message screenshots.
- Keyword and regular expression filters, hidden users, and filter rule import previews and merging.
- Optional local records of deleted messages, edit history, and per-chat retention settings.
- Translation engine selection, quick translation, translation before sending, web page translation, custom LLMs, and message summaries.
- A speech transcription task list with cancel and retry actions.
- Custom fonts, nine Regram application icons, a compact chat list, and bottom bar width adjustments.
- Media information, link preview settings, DNS and proxy policies, and network diagnostics.
- Local Premium, phone number, rating, Stars, TON, and gift displays in “Show Off.”
- Invite link QR codes from upstream.

### Improved

- Preserve original image data when copying and send pasted images at the highest photo encoding quality.
- Show Regram icons in the native icon picker, with a direct link from appearance settings.
- Use the native standard and collectible gift interfaces for local gift details.
- Adjust the layout of settings groups, input rows, and selection controls.
- Reduce unnecessary refreshes and flickering in pinned message and translation bars.
- Simplify bottom bar settings to contact and call visibility and manual width adjustment.
- Standardize send-key labels as “Return” and support Command + Enter for line breaks.
- Store Regram data and Keychain items separately, and retain logins across updates signed with the same identity.

- Improve update signing by signing the app and embedded components individually with the same certificate, preserving each target's existing entitlements, signing flags, and runtime settings.

### Fixed

- Fix synchronous translation segments sometimes cancelling subsequent asynchronous requests.
- Fix a crash that could occur when opening some videos before the player had finished loading.
- Fix progressive JPEG previews showing a mix of sharp and blurred areas.
- Fix returning from Regram Pro jumping to the initial settings page and losing its selection highlight.
- Fix compact chat list settings not taking effect immediately and misplaced Premium badges.
- Fix unread badges in some folders and custom font settings not taking effect.
- Fix newly sent message bubbles being clipped during the send animation.
- Fix native locations such as “My Stars” not reflecting local display settings.
