# Changelog

All notable changes to the DawnChat Flutter client are documented here.
Versions follow the stable release tags; edge builds are not listed.

## [2.0.7] — 2026-12-21

### Added

- **Bot invites now carry the bot's requested permissions.** The add-bot
  dialog shows the permissions a bot requests through its owner-configured
  defaults, strikes through the ones you cannot grant because you do not
  hold them yourself, and adds the bot with a managed role for the rest —
  instead of every bot joining with no permissions at all. The backend
  enforces the same cap server-side, so nobody can grant a bot permissions
  they do not personally have. The bot permission editor also offers
  Administrator, which is legitimate there because requested permissions
  become a role at invite time.
- **Bots can now apply to Discover from the client.** The bot management
  page gained the same application, cancel and status UI servers have,
  refactored into a shared widget both entity types use, with a note that
  only public bots can be listed.
- **Discover listings are now moderated snapshots with owner self-service.**
  The public directory renders the last staff-approved version of each
  listing rather than live entity data, so a compromised listed server or
  bot cannot deface the directory before review. Owners of listed servers
  and bots can propose their own tags (applied once staff approve them),
  see when their entity has diverged from the approved listing, and remove
  themselves from Discover instantly instead of contacting support. Staff
  get a changes-pending filter in the review queue and a side-by-side
  review dialog — name, description, icon and banner thumbnails, approved
  versus proposed tags — with one-tap adopt or discard.
- **Discover review queue in the admin panel.** Staff with server or user
  permissions get a new Discover section listing directory applications by
  state (pending, under review, approved, denied, removed) for both servers
  and bots. Applications can be approved, denied or removed with an optional
  applicant-visible reason, and each listing's directory presentation —
  tags, activity level, featured-as-new — can be curated from the same page.
- **Screen shares on Windows now capture audio per application.** Instead
  of one all-or-nothing desktop mix, every application producing sound is
  captured on its own channel and mixed in software (Windows 10 2004 and
  newer; older systems keep the previous whole-desktop capture). DawnChat
  itself is always excluded, so call participants never hear their own
  voices echoed back — and so are virtual-mixer applications (Voicemeeter,
  Voicemod), which otherwise double every sound they process. Additional
  applications can be excluded by listing their executable names in
  `share-audio-exclusions.txt` next to the app (a commented template ships
  with the installer; edits apply to the next share). Applications routed
  to non-default output devices — virtual cables, Voicemeeter inputs,
  per-app output routing — are captured as well. Window shares were
  already per-application and are unchanged.

### Changed

- **The Discover directory has been redesigned.** Entries are now proper
  community cards — banner with a name-derived gradient fallback, circular
  avatar overlapping the banner edge, official/verified badges, member
  counts with a colored activity indicator, tag chips, and a featured-new
  pill — instead of flat rows of small text on a plain color strip. The
  search field and server/bot switch adapt to narrow screens, and cards
  on phones no longer risk a layout crash from unconstrained expansion.
  Tapping an entry now opens a details view — large banner, full
  description, every tag — with the join or add action inline, instead of
  jumping straight into the bare invite prompt; servers you have already
  joined offer an Open button that navigates straight to them.

### Fixed

- **Login could strand users on a permanent loading screen during a server
  restart.** After credentials are accepted the app waits for the realtime
  connection before showing anything useful — and that wait was a bare
  spinner with no way forward or back. If the events service was restarting
  or the network blocked the socket, the spinner never ended and the only
  way out was killing the app. The loading gate now escalates after a grace
  period to an explainer with a retry button (which forces a fresh connect
  instead of waiting out the backoff loop) and a sign-out escape, so no
  point in the experience leaves the user stuck.
- **No server could ever apply for Discover.** The server-settings Discover
  page treated the endpoint's 404 — the normal response for a server that
  has never applied — as a hard failure and showed an error instead of the
  submit button, so the review queue stayed empty no matter what owners did.
  404 now correctly means "no application yet" and the submit UI appears.
- **Post-username onboarding screens overlaid the login page.** The early
  access notice and notification permission prompt were modal bottom sheets
  sliding up over the still-visible login flow, so the two screens read as
  one jumbled stack — nearly fullscreen on small devices, with the login
  header and footer peeking around the sheet. Both are now proper steps
  inside the login flow itself, laid out like the username step before them.
- **Admin policy page went blank whenever changes existed.** The
  published-changes list was embedded inside the page's own scroll view,
  where its expanding layout is illegal — layout failed on every frame,
  and release builds rendered nothing below the publish form (loading,
  error and empty states were unaffected, which is why it only ever
  appeared "empty" once changes existed). The rows now render directly
  in the page's scroll view, and a widget regression test covers all
  four states.
- **Admin history page always errored.** The page parsed the response
  as a wrapped `{"entries": [...]}` object while the endpoint returns a
  bare array like every other admin list — a cast error was all that
  ever rendered.
- **Screen-audio capture failure is now surfaced.** On Windows systems
  where process-isolated capture activation fails (some
  virtual-audio-driver and remote-desktop setups), the share silently
  had no audio at all. The app now tells you when screen audio can't be
  captured instead of sharing video-only without a word.
- **macOS App Store builds are now TestFlight-eligible.** The bundled
  updater helper was signed with the application's administrative id
  entitlements, which require a provisioning profile a standalone
  executable can never embed (ITMS-90885). It is now signed with only
  the sandbox entitlements, as Apple directs for nested helpers.

## [2.0.6] — 2026-12-21

### Fixed

- **New-user registration was impossible.** The client connected the
  realtime gateway the moment a login happened — before the user profile
  exists — and the gateway's (correct) `InvalidSession` rejection was
  treated as session death, triggering an automatic logout mid-onboarding.
  The websocket is now deferred until the profile exists and connects
  immediately after onboarding completes.
- **Policy-changes popup could never be acknowledged.** The dialog
  framework captures action-button state once at construction, so the
  acknowledge button stayed disabled no matter what was checked. The
  popup is now a self-contained dialog that manages its own state.

### Voice & screenshare overhaul

- **Voice and video settings apply live.** Input/output device switching,
  echo cancellation, auto gain control and noise suppression now restart
  the affected tracks in place — no more rejoining the call for changes
  to take effect.
- **Screenshare echo fixes.** On web, browser captures include the full
  system mix — including the call itself — so captures now apply the
  `restrictOwnAudio` constraint (Chrome 141+), which strips the
  capturing tab's own audio. On Windows, native shares exclude the app's
  own audio *only where Windows permits process-isolated capture*; where
  activation fails the share has no audio at all (a warning for this
  lands in 2.0.7). Linux native captures the full system mix with no
  per-app exclusion yet — echo there is a known upstream limitation.
- **Mid-share controls.** Clicking the share button while sharing now
  opens a control panel instead of stopping outright: stop sharing,
  toggle share audio, change quality, or switch the shared source — all
  without leaving the call.
- **New screen/window picker.** The stock white dialog is replaced with
  a themed picker that lists screens *and individual windows* together
  with live thumbnails.
- **Watch-stream opt-in.** Screen shares no longer auto-subscribe for
  every call member — a major bandwidth saving. Tiles show a "Watch
  Stream" prompt; start and stop watching from the tile or the
  right-click menu. Voice audio is unaffected.

## [2.0.5] — 2026-12-21

### Added

- **Administrator permission** for roles: members escalate to every
  permission server-wide, immune to channel overrides. The role editor
  is now binary switches (granted/neutral), matching the backend model.
- **Admin panel redesigned** as a Zammad-style three-pane helpdesk with
  live badges and a split reports view.
- Session list shows friendly platform names (channel + platform) with
  matching platform icons.
- Web now shows an instant HTML/CSS loading screen while the app bundle
  downloads and boots.

### Performance

- Major cold-start optimization pass: theme rebuild reduction, avatar
  decode caching, settings persistence batching.
- Eliminated main-thread image-decode freezes; reuse of HTTP connections
  and native text decoding on web.
- Member sidebar now builds lazily.
- Looping GIFs are cached locally/in blob URLs — repeats never
  re-download, and playing GIFs survive cache eviction.

### Fixed

- Updater: update popup can be dismissed mid-download, already-staged
  updates prompt correctly, single-file AppImages can self-update,
  symlink-attack hardening, zero-CGO native progress UI, and the legacy
  robocopy updater path removed.
- Image cropper keeps aspect ratio and accounts for dialog insets.
- Failed icons/images auto-retry; missing active-supporter badge and
  misaligned no-banner server headers corrected.
- SVGs recovered from cache no longer stick on the fallback render.
- Interrupted logouts no longer leave orphaned account data behind.
- Attachment fullscreen/download links carry the real filename, skipping
  a redirect round trip.

## [2.0.3] — 2026-12-21

### Fixed

- Updater rewritten again: in-binary Go archive extraction with zero
  external tool dependencies, correct version stamping.
- macOS updater helper is now signed with sandbox entitlements before
  the app bundle is sealed.
- Web docker images carry the release version stamp.

## [2.0.1] — 2026-12-20

### Fixed

- **Updater incident.** The shell-script swapper implementation destroyed
  user files on a real machine, including parent-directory contents.
  The updater was hard-disabled and rewritten as a standalone Go binary
  driven by a validated job file: copy-only apply with no recursive-delete
  primitive for the install tree at all — the accident is unexpressible
  in the new design. **If you are on v2.0.0, do not use its built-in
  updater; install v2.0.1+ manually.**

## [2.0.0] — 2026-12-20

The parity release: the client was ported wholesale onto the Go backend
and brought to feature parity with the reference client, alongside a
large platform-polish wave. Roughly 120 changes — highlights below.

### Added

- **Multi-account support** — add and switch between accounts with fully
  isolated per-account sessions, drafts and settings.
- **Native Discover directory** — browse and join public servers through
  the first-party Discover API.
- **Backend-synced notification settings** with per-channel timed mutes.
- **View-as-role preview** for server admins, with read-only enforcement
  and correct role-rank maths.
- **Unread catch-up deck** and jump-to-unread callout.
- **Persistent drafts list** across all channels.
- **Configurable navigation keybinds** (quick switcher and friends).
- Desktop hover user cards and scoped custom theme colors.
- Mobile platform wave: bottom-tab navigation, tablet drawer layout,
  reaction details sheet, emoji info sheets, member list and webhook
  sheets, profile mutuals, mobile link info sheet.
- **Android share target** — share images and files straight into chats.
- Fullscreen incoming-call surface with picture-in-picture tap-to-expand.
- Discord rich presence on desktop.
- Desktop unread badges, single-instance enforcement and deep-link
  forwarding.
- Official and Verified server badges.
- Advanced diagnostics surface.
- App-wide font scaling.
- Desktop self-updater for Windows, macOS and Linux.

### Changed

- Upstream parity port wave: permissions UI, voice, quick switcher,
  message sync and moderation tooling aligned with the reference client.
- Role hierarchy is now enforced throughout server settings.
- Admin audit feeds consolidated behind one endpoint; badge/permission
  editors no longer drop cleared keys.
- Emoji asset hosts derive from the connected instance.
- Messages preserve blank lines and edge whitespace end-to-end.
- Live message cache growth is bounded.
- Voice participant cards constrained to modal bounds.
- Codebase hygiene: `flutter analyze` runs at zero issues and
  dependencies moved to their resolvable ceiling.

### Fixed

- Account-switch and window-resize crashes when opening settings.
- Duplicate messages when gateway/embed events raced the HTTP response.
- Draft loss during the account-switch null-scope window.
- Deceptive-link comparison now normalizes both sides.
- Individual session revocation requires the MFA ticket.
- Links in rich text are clickable with correct cursor feedback.
- User, server and channel settings pages are responsive on narrow
  viewports.
- Incoming-call overlay no longer appears when already in that call.
- Create-server follow-up dialog opens reliably after the chooser modal.
- Browser context menu no longer hijacks right-clicks on web.
- iOS build fixed for SDK 27+; Linux NVIDIA/Wayland bottom-left rendering
  offset fixed via Flutter 3.50.3.
- Donation surfaces hidden on Meta Quest for store compliance.
- Wordmark renders correctly on web.

## [0.0.6] — 2026-11-26

### Changed

- **Killed the Rust bridge.** The `flutter_rust_bridge` native stack is
  gone and the client is pure Dart end to end — no native toolchain
  required to build.
- Transport reimplemented in Dart (`package:http` + `WebSocketChannel`)
  on every platform.
- The web-push client (autopush) ported to pure Dart, including RFC 8291
  payload decryption (P-256 ECDH, HKDF-SHA256, AES-128-GCM). Existing
  subscriptions carry over unchanged.
