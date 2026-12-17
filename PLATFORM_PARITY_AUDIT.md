# Platform Parity Audit — DawnChat-Flutter-Edition

Comparison of the Flutter app (`project/`, ~25k LOC in `lib/`) against:

- **Android**: `DawnChat-For-Android/` — Kotlin/Compose, ~339 files
- **Web/Desktop**: `DawnChat-For-Web/` (SolidJS client) + `Dawnchat-For-DESKTOP/` (Electron shell)

Goal: identify desktop- and mobile-specific features that still need porting.
The Flutter app already covers the bulk of *cross-platform* features; this
document focuses on what is genuinely platform-specific.

---

## Already ported (do not re-do)

- **Desktop shell**: custom titlebar (`Titlebar`), tray icon + menu,
  close-to-tray, launch-at-startup, minimise-to-tray, GitHub-release updater
  (`DesktopUpdater`), window min-size, Sentry (`sentry_flutter`).
- **Voice**: LiveKit voice manager — mute/deafen/camera/screenshare, call
  card, PiP overlay, layouts, ringtones for DM/group calls.
- **Messaging**: markdown, embeds (YouTube/Twitch/Spotify/GIF providers),
  GIF picker (Klipy + Gifbox), emoji picker, replies (up to 5), per-channel
  drafts, editing, pins, member/search/pins sidebars, slowmode, age + geo
  gate (`_AgeGate` in `channel_page.dart`).
- **Navigation (wide layouts)**: server rail with folders + drag/drop,
  home sidebar (DMs/friends/saved notes), server sidebar with categories,
  context menus (message/user/server/channel/notification), unread + mention
  badges, `/i/:host` multi-instance routing.
- **Settings**: account/MFA/sessions/bots/feedback/voice/appearance/
  notifications/language/native(desktop)/advanced, cross-device settings
  sync infrastructure (`syncKeys` in `settings_store.dart`).
- **Push**: FCM + web push + local desktop notifications.
- **Misc**: admin panel, discover, friends, invites, changelog dialog,
  policy-change review dialog, i18n + RTL, report dialogs.

---

## Mobile gaps (Android parity)

### A. Navigation & information architecture — highest priority

The Android app (`MainActivity.kt` + `MainScreen.kt` + `ChatRouterScreen.kt`)
uses a real mobile navigation model that the Flutter app lacks:

1. **Bottom tab bar** — `MainScreen` has 3 tabs: *Communities* (server list),
   *Conversations* (friends/DMs/saved notes), *Overview* (home). Flutter
   phone UI is a single `Drawer` containing rail + sidebar, closed on every
   navigation (`interface_shell.dart:356`).

2. **Server → channel list screen** — tapping a server icon navigates to
   `main/server/{serverId}` → `ServerChannelsScreen.kt`: a full-screen
   channel list with:
   - top app bar: back button, server name + official/verified flags,
     overflow menu (`ServerContextSheet`)
   - banner image, uncategorised channels, **collapsible categories**
     (state persisted per server via `rememberSaveable`)
   - long-press → `ChannelContextSheet` bottom sheet
   - voice channels open the voice sheet instead of navigating
   Flutter equivalent: `/server/:server` (`ServerHome` in `home_page.dart:737`)
   just redirects to the first text channel — the list is never shown.

3. **Back-stack behaviour** — Android conversation route
   (`main/conversation/{channelId}`) pushes `ChannelScreen` with
   `useBackButton`/`popBackStack`, so Back returns to the channel list.
   System back toggles the drawer (`BackHandler` in `ChatRouterScreen.kt:1100`).
   Flutter phone layout has no per-screen app bars or back navigation.

4. **`NoCurrentChannel` / `Overview` / `Friends` destinations** — Android has
   dedicated screens for "server selected but no channel", the overview feed,
   and friends, each with drawer/menu affordances. Flutter has `/app`,
   `/friends`, `/server/:id` routes but no mobile chrome around them.

5. **Tablet-aware UI** — Android switches to drawer-based UI when
   `widthSizeClass == Expanded && heightSizeClass != Compact`
   (`ChatRouterScreen.kt:479`). Flutter `ScreenClass` has phone/tablet/desktop
   but `interface_shell.dart` only special-cases phone; tablet gets the full
   desktop rail+sidebar layout.

### B. Gestures & sheet-based UX

6. **Swipe-to-reply** — `SwipeToReplySpark.kt` + `SwipeToReplySparkSheet.kt`
   (gesture + one-time onboarding hint). No swipe handling in Flutter
   (`grep swipe` → 0 hits in `lib/`).

7. **Bottom-sheet pattern on phone** — Android presents *all* secondary UI
   as `ModalBottomSheet`s: `ServerContextSheet`, `ChannelContextSheet`,
   `MemberContextSheet`, `MessageContextSheet`, `ReactionInfoSheet`,
   `ReactSheet`, `UserCardSheet`, `UserInfoSheet`, `StatusSheet`,
   `LinkInfoSheet`, `EmoteInfoSheet`, `MemberListSheet`, `WebHookUserSheet`,
   `ServerFolderSheet`/`ServerFolderPickerSheet`, `ColourPickerSheet`,
   `AddServerSheet`, `ChangelogSheet`, `EarlyAccessSheet`,
   `ServerIdentityOptionsSheet`.
   Flutter uses `AlertDialog`/`showModalBottomSheet`/context menus
   inconsistently; several sheets have no Flutter equivalent at all (see C/D).

8. **Catch-up deck** — `CatchUpScreen.kt`: swipeable cards through unread
   channels ("catch up on messages"). No Flutter equivalent.

### C. Mobile media, calls & sharing

9. **Share target** — `ShareTargetActivity.kt` + manifest `SEND`/
   `SEND_MULTIPLE` intent filters let users share text/links/media into a
   channel. **Implemented** in `12ac7de`: Android text/image/video/audio share
   intents open a channel picker filtered by messaging/upload permissions,
   then merge text and attachments into that channel's composer draft for
   explicit user review before sending.

10. **Voice messages** — `AndroidVoiceRecorder.kt`, `VoiceMessagePlayer.kt`,
    mic button in `MessageField.kt`: record, send, and play voice-message
    attachments. Flutter has no voice-message support (web doesn't either —
    Android-only feature).

11. **Ongoing call UX** — `OngoingCallService.kt` (foreground service +
    notification), `IncomingActivity.kt` (full-screen incoming-call intent),
    `VoiceCallBanner.kt`, `VoiceFloatingPip.kt`. Flutter has in-app ringing +
    `VoiceOverlay` PiP, but no Android foreground service/notification for
    calls and no full-screen incoming-call UI.

12. **Android 14 permission switches** — `VoicePermissionSwitch.kt` (mic/cam
    toggles for the new partial-access permissions). N/A check needed for
    Flutter voice plugin permissions.

13. **Fullscreen media viewers** — `ImageViewActivity.kt`,
    `VideoViewActivity.kt`. Flutter has a zoomable image viewer in
    `embeds.dart:340`; verify video fullscreen parity.

### D. Mobile settings & misc screens

14. **Experiments / Labs / Debug** — `ExperimentsSettingsScreen.kt`,
    `DebugSettingsScreen.kt`, `LabsHomeScreen.kt` (+ sandboxes). Flutter has
    an `AdvancedPage`; verify which toggles exist (feature flags in
    `FeatureFlags.kt`/`Experiments.kt`).

15. **Onboarding sheets** — `EarlyAccessSheet.kt`, `ChangelogSheet.kt`,
    `NotificationRationaleDialog.kt` (push-permission rationale),
    platform-moderation-DM hint (`ChatRouterScreen.kt:585`). Flutter shows a
    changelog dialog but likely lacks the others.

16. **Server identity settings** — `ServerIdentitySettingsScreen.kt` +
    `ServerIdentityOptionsSheet.kt`. Check `server_settings.dart` coverage.

17. **Remaining info sheets** — `LinkInfoSheet` (link preview on tap),
    `EmoteInfoSheet`, `ReactionInfoSheet`, `MemberListSheet`,
    `WebHookUserSheet`, `UserCardSheet`, `UserMutualsTile`. Flutter has
    `profile.dart` and context menus; these specific surfaces are partial or
    missing.

18. **Auth/onboarding flow** — Android has dedicated `LoginGreetingScreen`,
    `MfaScreen`, `AccountRecoveryScreens`, `OnboardingScreen`, register
    screens. Flutter `flows.dart` covers login/MFA/reset/create; verify
    greeting/onboarding parity (low priority — functional parity exists).

---

## Desktop / web gaps

### E. Keyboard & input

1. **Keybind system** — web client has a full keybind layer
   (`components/keybinds/`): navigate channel/server up/down, jump to end,
   mark server read, focus composer, remove composition element, cancel
   editing, close modal/floating/sidebar — with configurable sequences and
   priority. Flutter has only Escape→dismiss (`app.dart:99`,
   `channel_page.dart:174`). **Biggest desktop gap.**

2. **`TextEditor2` (CodeMirror)** — web composer is a CodeMirror editor with
   markdown marks, widgets, autocomplete sources, line wrap. Flutter composer
   is a `TextField` with a custom autocomplete popup — functional but lacks
   rich-text marks/preview affordances.

### F. Desktop-native features (Electron → Flutter)

3. **Unread count badges** — `Dawnchat-For-DESKTOP/src/native/badges.ts`:
   overlay icon on Windows/Linux taskbar + Unity/dock badge on Linux.
   **Implemented** in `fcf47f4`: nativeapi application badges mirror mention
   totals (or unread-channel count when there are no mentions) onto the
   Windows taskbar overlay, Linux launcher count, and macOS dock badge.

4. **Discord Rich Presence** — `native/discordRpc.ts`; the Flutter settings
   UI already exposes a "Discord RPC" toggle (`settings_pages.dart:1708`).
   **Implemented** in `34efb89` with `dart_discord_presence` 1.2.2, using the
   upstream activity shape adapted to DawnChat branding and reconnecting local
   IPC while the setting is enabled.

5. **Virtual microphone** — `native/virtualMic.ts` is upstream's Linux
   PipeWire workaround for Electron's lack of desktop-audio capture. A
   separate virtual microphone is **not needed** in Flutter: the pinned
   `flutter_webrtc` 1.6.3 native implementation includes Windows WASAPI and
   Linux PulseAudio monitor/loopback capture, and `VoiceManager` already
   passes `captureScreenAudio` when screen-share audio is enabled. The
   user-facing parity feature is therefore present without emulating the
   Electron implementation detail.

6. **Single-instance enforcement** — Electron `app.on('second-instance')`
   focuses the existing window (`main.ts:83`). **Implemented** in `8c48e98`
   with nativeapi's cross-platform single-instance lock; secondary launches
   forward their arguments to the primary and exit, and the primary shows and
   focuses its existing window.

7. **Native context menu** — Electron `contents.on('context-menu')` provides
   edit-role menu (window.ts:191). Flutter desktop uses Flutter's own
   context menus — mostly covered by app menus; verify text-field edit menu.

8. **macOS titlebar details** — Electron positions traffic lights at (8,8)
   with hidden titlebar; Flutter `Titlebar`/`customFrame` covers Windows/
   Linux — verify macOS traffic-light inset.

### G. Web-client features possibly missing in Flutter

9. **Unread mention callout** — `UnreadCallout.tsx`: floating pill showing
   unread/mention counts when scrolling (`features/navigation/`). Flutter
   `message_list.dart` has unread dividers + jump-to-bottom but no
   directional unread callout.

10. **Draft list UI** — web shows per-channel drafts
    (`DraftMessages.tsx`, `DraftMessageContextMenu.tsx`). Flutter
    `DraftStore` persists draft text but nothing lists drafts in the UI.

11. **Message caching / large-server optimisations** —
    `MessageCache.tsx`, `largeServer.ts`. Check Flutter `message_list.dart`
    pagination performance on large channels.

12. **Floating user card** — `components/ui/components/floating/UserCard.tsx`
    (hover card). Flutter opens profile on click; hover preview likely
    missing (minor).

13. **Custom CSS theme** — web theme settings support custom CSS
    (`ui/themes/`). Flutter uses generated Material theme tokens — custom
    CSS is not portable; decide whether to support an equivalent
    (custom theme JSON?) or drop.

14. **PWA/service worker** — web-only; Flutter web has `web_push.dart`.
    N/A unless Flutter web needs install prompt.

---

## Suggested port order

1. **Mobile navigation rework** (A1–A5): bottom tabs or drawer→channel-list
   stack so tapping a server shows channels — the user's headline issue.
   Includes `ServerChannelsScreen` port (collapsible categories, banner,
   app bar, back nav).
2. **Phone sheet UX** (B7 + D17): convert dialogs/context menus to
   bottom sheets on `ScreenClass.phone`; add missing info sheets.
3. **Gestures** (B6, B8): swipe-to-reply + catch-up deck.
4. **Mobile platform features** (C9–C12): share target, voice messages,
   call service/notification.
5. **Desktop parity** (E1, F3–F6): keybinds, badges, Discord RPC impl,
   virtual mic, single-instance.
6. **Polish** (G9–G13): unread callout, drafts UI, hover card, perf.

---

## Ported (first pass)

- **Mobile navigation (A1–A5)** — new `ServerChannelsScreen`
  (`project/lib/src/ui/interface/server_channels_screen.dart`) at
  `/server/:serverId/channels`: app bar with back + server actions,
  banner, uncategorized channels, collapsible categories, channel context
  menus. Phone server-rail taps route there; channel page has a phone
  back button; `/server/:id` no longer force-redirects on phone.
- **Phone sheet UX (partial B7)** — `showContextMenu` renders as a
  modal bottom sheet on `ScreenClass.phone` with stacked sub-sheets,
  covering message/user/server/channel/category menus at once.
- **Gestures (partial)** — swipe-right-to-reply on message tiles on
  phones via `Dismissible` (replies through `DraftStore`).
- **Keybinds (partial F3)** — Alt+↑/↓ cycles text channels, Ctrl+Alt+↑/↓
  cycles servers (matches web `NAVIGATION_CHANNEL/SERVER_UP/DOWN`).
- **Deep links** — Android manifest intent filters for
  `chat.dawn-chat.com` / `app.dawn-chat.com` (`/channel/...`,
  `/server/...`, `/login/reset|verify`, `/verify`, `/delete`) plus
  `app_links` handling and a `/dc/:code` invite shortlink route.
- **Android fixes since `a390f30`** — blank-URL guard in `NetImage` /
  `NetSvg` / `netImageProvider` (RemoteImage fix), login response
  hardening for 2xx error-shaped bodies. GIF picker + standalone-GIF
  rendering were already present. `network_security_config.xml` not
  ported — Dart `HttpClient` doesn't use it (native Coil/Glide only).

## Still open

- Bottom tabs (Communities/Conversations/Overview), catch-up deck,
  call foreground-service polish / full incoming-call activity, PiP polish.
- Remaining web polish: hover user card and custom theme CSS. (Unread jump
  callout and drafts list UI have since landed in parallel work.)
- UX-status update: bottom tabs, the catch-up deck, hover user cards, and
  scoped custom theme colours have now landed in the fourth pass below. The
  remaining items from the list above are call foreground-service/full
  incoming-call-activity polish, PiP polish, and the large-server performance
  audit.

## Ported (second pass — voice & calls)

- **Voice messages** — `record` 7.1.2 (pinned; 7.2.0 was <1 day old).
  `lib/src/media/voice_recorder.dart` records mono 44.1kHz AAC/M4A with
  amplitude sampling → 64-bucket sqrt-scaled waveform, same
  `chat.stoat.VoiceMessage` content JSON as Android (1s min, 15min max,
  auto-send at cap). Composer mic button swaps to a recording bar
  (timer/cancel/send). `VoiceMessageView` renders waveform + progress +
  playback via media_kit; Android-sent voice messages render too.
- **Ongoing-call foreground service** — `CallService.kt` (CallStyle
  notification, chronometer, mute + hang-up actions,
  `phoneCall|microphone` FGS type) + `dawnchat/call_service` MethodChannel
  and `dawnchat/call_events` EventChannel wired through `MainActivity`,
  `lib/src/call/call_service.dart`, and `VoiceManager` (start on
  connect, stop on disconnect, mic-state sync, hang-up/mute handling).
  Telecom `CallsManager` integration intentionally skipped (would need
  an androidx.core bump; MANAGE_OWN_CALLS declared for later).
- **Incoming-call UI** — `VoiceCallUpdate` gateway events now drive
  `PushService.incomingCall` + `IncomingCallOverlay` (caller avatar,
  name, decline/accept → join DM call), ringtone loop, 45s timeout,
  clears on `ended`. Works on all platforms, not just Android.

## Ported (third pass — platform parity)

- **Role hierarchy enforcement** (`a77d9e5`) — server role management now
  follows upstream rank semantics: owner outranks all roles, lower rank is
  stronger, locked roles remain visible but cannot be edited/moved/deleted,
  reordering cannot cross the locked boundary, role assignment respects the
  actor's rank, and permission editors only offer permissions the actor has.
- **Single-instance desktop lock** (`8c48e98`) — nativeapi mutex/IPC;
  secondary launches notify the primary with their arguments and exit, while
  the primary window is shown/focused.
- **Desktop unread badges** (`fcf47f4`) — mention totals preferentially drive
  the badge; otherwise unread-channel count is used. Implemented through
  nativeapi on Windows overlay icons, Linux launcher counts, and the macOS
  dock badge.
- **Discord Rich Presence** (`34efb89`) — settings toggle is backed by
  `dart_discord_presence` 1.2.2 with DawnChat activity branding, local IPC
  retry, presence clearing, and shutdown disposal.
- **Virtual microphone assessment** — deliberately not reimplemented. The
  upstream PipeWire virtual microphone is an Electron workaround; Flutter's
  pinned WebRTC stack captures Windows/Linux system audio directly through
  WASAPI/PulseAudio monitor loopback when `captureScreenAudio` is requested.
- **Android share target** (`12ac7de`) — SEND/SEND_MULTIPLE text and media
  intents open a permission-filtered channel picker and stage content in the
  composer draft instead of sending it implicitly.

## Ported (fourth pass — UX parity)

- **Unread jump callout** (`692ec86`) — when the newest message is outside
  the reverse message viewport, unread channels expose a directional pill
  with mention colouring/counts; tapping jumps to bottom and acknowledges the
  channel. Acknowledgement is tied to actually seeing the newest row rather
  than merely attaching to history.
- **Persistent drafts directory** (`46702a4`) — `/drafts` enumerates
  account-scoped composer drafts across channels, including emptying and
  navigation back to the owning conversation. Regression coverage is in
  `project/test/account_draft_store_test.dart`.
- **Mobile bottom navigation** (`d45f8bf`) — phone-sized layouts gain
  Communities, Conversations, and Overview destinations. Server selection
  opens the channel-list layer, direct conversation back navigation returns
  to Conversations, and individual channel composition hides the tab bar.
- **Catch-up deck** (`53a1195`, `9c91ca1`) — Overview exposes a `/catchup`
  flow when unread conversations exist. Up to three cards are dealt with
  channel/server metadata and a latest-message preview; swiping right
  acknowledges, swiping left keeps unread, and buttons provide accessible
  equivalents plus an open-conversation action.
- **Hover user cards** (`f00d0e6`, `69a7d4f`) — the existing rich 340px
  profile card is shared by click and hover presentation. Pointer hover over
  message avatars/usernames, member rows, and user mentions opens a delayed
  non-modal preview on non-phone layouts, keeps it alive while hovered, and
  still permits normal click/context-menu behaviour. Regression coverage is
  in `project/test/hover_user_card_test.dart`.
- **Scoped custom theme colours** (`8f0350c`) — arbitrary web CSS is not
  portable to Flutter, so the equivalent is constrained to explicit semantic
  Material colour roles. Appearance settings can override primary,
  surface-container, and error roles using validated hex colours, with
  contrasting foregrounds derived automatically. Regression coverage is in
  `project/test/theme_overrides_test.dart`.

## Ported/verified (fifth pass — polish and diagnostics, Agent J)

- **Advanced experiments/diagnostics** (`7a9771b`) — the web client's only
  experiment definitions are `gif_picker` and `plugins`; Flutter already has
  a GIF picker and has no plugin implementation or generic feature-flag
  store, so exposing those as labs toggles would be dead UI. The dead
  placeholders were replaced with the real advanced toggles plus a
  diagnostics surface: non-secret client/session/connection state,
  downloaded/decoded image-cache sizes, copyable diagnostics, and a real
  cache-clearing action.
- **Incoming-call polish** (`1c18d89`) — phone-sized layouts now use a
  full-screen in-app incoming-call surface with large caller identity and
  prominent accept/decline controls, while larger layouts keep the floating
  card. Lockscreen full-screen intents and answer/decline actions on the OS
  notification still require native Android work and SDK verification.
- **PiP polish** (`e6c342b`) — the floating call PiP already dragged,
  corner-snapped and exposed call controls/re-entry; tapping its
  non-interactive video/avatar area now expands and navigates back to the
  owning voice channel without stealing control gestures.
- **macOS titlebar inset** (`4c81bce`) — the custom frame now reserves the
  macOS traffic-light area and omits duplicate Windows/Linux caption buttons
  on macOS. Compile-only verified on Windows; runtime macOS verification is
  still required.
- **Text edit context menus — verified present** — the composer routes
  `EditableText` context-menu items through `ImagePasteRegion`, preserves
  cut/copy/select-all, replaces only the paste action, and uses
  `AdaptiveTextSelectionToolbar` (`composer.dart`, `image_paste_region.dart`).
  Other inputs use Flutter's default adaptive text-selection menus.
- **Composer markdown marks — verified present** — `MarkdownEditingController`
  already styles headings, bold, italic, strikethrough, inline code, quotes
  and links while editing and is the controller used by the composer, so the
  requested high-value CodeMirror parity improvement was already implemented.
- **Large-server cache bound** (`ea66326`) — live/pending message windows are
  capped at 250 messages per open channel instead of growing without bound;
  backwards history paging remains intact and falsely-retained conversation
  start state is corrected when the oldest cached rows are dropped.

## Ported/verified (sixth pass — Android mobile parity, Agent I)

- **Reaction info sheet** (`ca2093b`, `b8da9e5`) — reaction chips now open an
  adaptive sheet/dialog on long press or secondary tap. The implementation
  follows Android's `ReactionInfoSheet`: horizontal per-emoji selectors with
  reactor counts, combined active/historical reaction keys, custom-emoji
  sorting/name metadata, server or detached origin attribution, lazily
  resolved reactor rows, profile navigation, and own-reaction removal.
- **Emote info sheet** (`9039f17`, `b8da9e5`) — custom emoji taps open an
  info sheet with preview, `:name:`/ID copying, creator attribution, and
  server/detached origin loaded through `/custom/emoji/{id}` when necessary.
  The sheet also wires the existing favourite-emoji store/picker path, and
  unicode inline emoji expose their metadata/copy surface when a name is
  available.
- **Link info sheet** (`d2b27cd`) — non-desktop external links route through
  the Android-style bottom sheet showing the destination with open/copy
  actions; visible-link/destination mismatches produce the stronger deceptive
  link warning. Desktop layouts keep their pre-existing trusted-origin
  warning dialog.
- **Profile mutuals completion** (`58c3eed`) — profile pages now fetch and
  render complete mutual-friend, mutual-server, and mutual-group lists rather
  than relying on already cached/partial overlapping slices.
- **Member list and webhook sheets** (`392bd85`) — the channel member button
  on compact/tablet layouts opens a modal member list reusing the permission
  filtered role/group list interactions (tap for user card, long press or
  secondary tap for member actions). Webhook-authored message avatar/name
  taps open the informational webhook sheet and no longer show misleading
  user profile/actions.
- **Server identity controls** (`eef3e6b`) — self identity editing is exposed
  independently of nickname/avatar permissions and gates controls by the
  server-owner/RemoveNickname/RemoveAvatar capability rules. Account-local
  identity display preferences control username discriminators and whether
  server avatars are ignored for that user in messages, matching Android's
  server-identity options semantics.
- **Tablet-aware navigation** (`4a7a20a`) — tablet and compact-height
  non-desktop layouts use a modal 360dp navigation drawer combining rail and
  sidebar content instead of the desktop split shell, while avoiding phone
  bottom tabs/FAB behaviour. Phones retain the existing bottom navigation.

## Verification status

- `flutter analyze` clean (0 errors, 0 warnings; info-level deprecation
  noise is pre-existing repo-wide); `flutter test` 78/81 pass. The three
  `image_paste_region_test.dart` clipboard failures are pre-existing on
  Windows and fail identically on the commit before this batch (b47b0e9).
- Fourth-pass UX verification: `flutter analyze` remains clean (0 errors,
  0 warnings; info noise only); full `flutter test` is 81/84 with the same
  three pre-existing Windows clipboard failures in
  `image_paste_region_test.dart`. The new hover-card and theme-override
  regression tests pass.
- Fifth-pass Agent J verification: `flutter analyze` was clean (0 errors,
  0 warnings; info noise only) for the committed polish/diagnostics changes.
  A full test attempt ran while parallel Agent I webhook-sheet work was
  mid-edit; 62 tests passed, five suites could not compile because of that
  foreign in-progress `info_sheets.dart` const error, and the three executed
  clipboard failures are the known Windows pasteboard environmental failures.
  Rerun the full suite after Agent I's tree is committed.
- Fifth-pass final rerun after Agent I committed `392bd85`: `flutter analyze`
  remained clean (0 errors, 0 warnings; info noise only) and `flutter test`
  finished 81/84, with only the three known pre-existing Windows pasteboard
  failures in `image_paste_region_test.dart`.
- Sixth-pass Agent I verification after `b8da9e5`: full `flutter analyze`
  completed with 0 errors and 0 warnings (210 pre-existing/info-level lint
  findings only); full `flutter test` finished 81/84, with the same three
  known pre-existing Windows pasteboard failures in
  `image_paste_region_test.dart`.
- Kotlin service NOT compile-verified — no Android SDK on this machine
  (`ANDROID_HOME` unset). Needs `flutter build apk` on a machine with
  the SDK before release.
