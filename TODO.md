# TODO

Keep each note as plain Markdown and preserve text through sync and recovery. Notes open in an editable formatted view. Keep the full source available and the selected view stable while the user types.

Everything must stay compatible with Nextcloud: notes remain plain Markdown
files in the Notes folder, categories are folders, attachments live in the
note's `.attachments.<id>` folder, sharing uses the standard Nextcloud
shares. Nothing the Notes web app, the Text app or other clients cannot
read; app-only settings (views, locks, indexes) stay on the device.

Finished items go to [docs/history.md](docs/history.md). Codex review with file
references: [docs/research/review-2026-10-20.md](docs/research/review-2026-10-20.md).

## Now

### Compact interface and release 0.3.2

- [x] Reduce the space taken by the note list and editor, update the icon and check display scaling. Build `c0da48e` passed the Windows, macOS and Linux checks.
- [x] Check the Sentry and Rybbit integrations. Release 0.3.1+12 uses both services.
- [x] Fix sync while typing. The production editor and store at `600eb11` ran on a physical Galaxy Z Fold6. Text typed during a delayed update and a follow-up read survived a lost response, with the remote favorite flag intact. The test used a synthetic note and a simulated server.
- [x] Verify a previously unconfirmed edit on a physical Galaxy Z Fold6 with build 13. The original file accepted the update after a stale Nextcloud Text lock was released. The phone then reported zero pending uploads, decisions and deletions.
- [x] Add draggable dividers and independent scrollbars to wide notebooks. Tests cover mouse, touch, keyboard, the flat fold and a fixed hinge.
- [x] Add optional desktop update checks, verified Windows and Linux downloads and a signed Sparkle feed for macOS. A sandboxed Mac app updated from test build 1 to 2 and restarted.
- [x] Review features and performance. Five full refreshes of 1,000 unchanged notes now produce zero note writes. Fixes also cover a queued manual refresh, loss of write access during editing and the accessible bounds of the mobile note title.
- [x] Release 0.3.2 (13) to Android closed testing, internal TestFlight and GitHub. All six public desktop assets passed download and digest checks. External TestFlight review is pending.

### Release 0.3.3 (14)

- [x] Show repeated server locks on the affected note. The user can save a separate copy while retries continue. Store and recovery tests cover both a later successful upload and preserving both versions.
- [x] Read Nextcloud lock details on mobile and manage the user’s own locks. Android and iOS editor tests cover both actions, offline recovery and an app-owned lock. A live test verified locking and unlocking a separate test file.
- [x] Publish 0.3.3 for all five platforms. All six desktop downloads and the update feed passed verification. Google Play confirmed build 14 on the closed track. Internal TestFlight is available and the external group awaits Apple review.
- [x] Use a compact phone layout. Android and iOS widget tests check a 369-point screen, 48-point touch targets and text at double size.
- [x] Toggle the categories sidebar, remember its visibility after restart and close it directly from the phone drawer. Tests check that the active note and chosen width survive.

### Release 0.3.4 (15)

- [x] Open notes as formatted Markdown, edit a paragraph in place and keep the source view. Tests cover caret placement, formatting, undo, code blocks, line endings and read-only notes.
- [x] Enable automatic checks by default on desktop and remember an explicit opt-out. Fix the installer dialog dropping a completed, verified download.
- [x] Reproduce the failed update on Windows 11. The repaired client installed the published build 14, relaunched and kept the test note. Physical Galaxy S9+ and S21 tests verified formatted editing, the saved Markdown and reopening the note.
- [x] Publish 0.3.4 on all five platforms. The six desktop assets and the update feed matched after download. Google Play confirmed the closed test release and TestFlight confirmed internal access. The external TestFlight group awaits Apple review.

### Release 0.3.5 (16)

- [x] Keep diagonal drags in the scrolling list and require a deliberate horizontal swipe for row actions. Android and iOS gesture tests cover a sideways start, a short flick and a deliberate swipe.
- [x] Verify scrolling and deliberate swipes on physical Galaxy S9+ and S21 phones. Diagonal drags scrolled the 49-note list with zero favorites. A short flick did nothing. A full swipe opened the menu or marked exactly one favorite.
- [x] Keep the edited paragraph visible above a landscape keyboard. The Galaxy S9+ and Android 14 emulator accepted new text and preserved it and the surrounding paragraphs on reopening.
- [x] Update the original Galaxy Z Fold6 installation from build 13 to the Play-signed build 16 in place, preserving its app data.
- [x] Publish build 16 for all five platforms. Six public desktop files matched their SHA-256 hashes after download. The stable macOS feed points to build 16. Google Play confirmed the closed test and TestFlight confirmed internal access. External TestFlight review is pending.

### Release 0.3.6 (17)

- [x] Recover a Windows installation stuck on build 14. Four downloads matched the published installer, but the app never started it. Running the verified installer once upgraded the original installation to build 16.
- [x] Verify the public 16-to-17 update on the affected PC. The in-app button restarted OwnNotes in six seconds. The installed executable and application code matched the public release. The account and note IDs were unchanged.
- [x] Show a manual download option after an installation error. Tests cover the successful handoff, a refused launch, cleanup and the recovery dialog.
- [x] Publish the desktop downloads and update feed, the Android closed test and the internal TestFlight build. The external iOS build was submitted for beta review.

### Release 0.3.7 (18)

- [x] Verify shared Markdown editing against Nextcloud Text. Two accounts wrote into the same paragraph while the web editor held the file lock. Both native clients, the browser and the saved file showed both edits.
- [x] Publish Windows and Linux from `1dedf6c`. The Windows in-app update from build 17 preserved the test account and note. Linux reopened the saved edit after an offline restart.
- [x] Publish build 18 to closed testing on Google Play. The Play API confirmed the bundle checksum and release notes in Czech, English and German. The Markdown runtime from the bundle merged simultaneous edits on all three supported Android architectures.
- [x] Publish the notarized macOS ZIP for Intel and Apple silicon. The app opened on an M1 Mac, and its bundled Markdown runtime merged two edits to the same paragraph. The public update feed offers build 18. Both Sparkle signatures verified against the key in build 17. All six public downloads matched their expected SHA-256 hashes.
- [x] Publish iOS build 18 to internal TestFlight testers and submit it for external beta review. App Store Connect confirmed both groups and the Czech, English and German release notes.

### Release 0.3.8 (19)

- [x] Preserve single line breaks in the Markdown preview. A layout test confirmed that all three lines kept their positions and the saved Markdown was unchanged. In the released Windows executable, the three-line block measured 78 pixels before and after clicking the second line.
- [x] Publish Windows, Linux and macOS from `11b1339`. All six public downloads matched their SHA-256 hashes. The Windows installer and portable ZIP both launched, the Linux archive passed its GUI tests, and the notarized macOS app opened on an M1 Mac. The update feed offers build 19.
- [x] Publish Android build 19 to closed testing. Google Play confirmed the bundle checksum and the Czech, English and German release notes.
- [x] Publish iOS build 19 to internal TestFlight testers and submit it for external beta review. App Store Connect confirmed both groups and the notes in all three languages.

### Earlier checks

- [x] Match the OwnTalk sign-in layout, icons and Czech and English text, with German translations. Commit `d324696` implements server-only, app-password and one-time QR codes, server validation, return from the browser, cancellation, per-account TLS certificate pinning, certificate subject alternative name (SAN) checks and accessible errors. Store distribution was pending at that revision.
- [x] Sign-in verification passed on `d324696` with 54 targeted mobile tests and static analysis. On `52b63bd`, 135 protocol and 116 database tests passed. The two revisions had the same package sources. Eight live tests were skipped because credentials were unavailable. The suites ran in the background in separate worktrees pinned to those commits.
- [ ] Complete the sign-in check on the Galaxy S9+. The `d324696` candidate upgraded with the original signing key and kept its data. The test driver could not find the account switcher, which the accessibility tree identified only by initials. Browser sign-in, QR sign-in and persistence of the certificate pin still need verification on the phone. The run created no test account. The local HTTPS test server was stopped and its ADB reverse port mapping was removed.
- [x] Fix concurrent Windows access to `AttachmentCache`. A shared queue and a file lock between isolates serialize reads, writes and cleanup of the same cache. On `39c0a72`, the original `File.rename` access-denied error was reproducible from `apps/mobile` with `flutter test test/attachment_cache_test.dart --plain-name "independent cache instances never share a temporary write file"`. The failure predated the sign-in changes.
- [x] Verify the Windows cache fix. All 402 mobile tests and static analysis passed on `773f941` in a separate worktree pinned to that commit. The 12 cache tests cover two concurrent instances, three isolates, cleanup and unavailable storage. The editor test waits for cache work to finish before deleting its fixture. That revision did not ship to stores.

- [ ] Verify the hardware hinge on the inner Galaxy Fold6 display. Build 13 passed native Android emulator checks for book, laptop, cover and reopened layouts, including a 180 px divider drag and independent scrolling. The cover display was also tested on a physical Fold6.
- [ ] iOS on a real iPhone (TestFlight build 8): add each widget, tap it
      with the app closed and open, tick a task in the checklist widget,
      quick actions on the app icon, share text from another app. The
      simulator run covered only start-up and the `ownnotes://` scheme.
- [ ] On a real phone: QR login (needs a code shown on another screen and
      the phone's camera). Tablet layout was checked only on the S9 with a
      tablet-sized display (`wm size`); a real tablet is still to do.
- [ ] S9 test phone: auto-rotate keeps switching itself back on
      (`accelerometer_rotation` returns to 1 within a minute), so the app
      opens in landscape. The app requests no orientation; the phone is
      rooted (Magisk, LSPosed), check its modules before the next device run.

## Next

- [ ] Mention notification: the Notes web app notifies a mentioned user
      through a Text session (`PUT /apps/text/session/{documentId}/mention`);
      check whether the app can do that without opening a full Text session.
- [ ] iOS background sync (BGTaskScheduler); needs a signed build on an
      iPhone, the simulator never runs it.
- [ ] Remaining slices from [implementation plan](docs/architecture/implementation-plan.md).

## Later


- [ ] Backups that can be restored: ZIP with metadata and attachments.
- [ ] File versions and trash from Nextcloud (DAV), restore keeps the draft.
- [ ] Instant updates through notify_push when the server has it, instead
      of asking every 4 s while a note is open.
- [x] Ship desktop builds for Windows, macOS and Linux. Follow-up desktop work is listed below.
- [ ] Fast start: measure cold start to a cursor in a new note and keep it
      under 1 s on the S9.

## Shared sign-in with OwnTalk and OwnDeck

Owner's wish: when one of the apps already has a signed-in account, the others offer to use it, on desktop and mobile. Contract and decision in OwnDeck `docs/shared-login.md` (OwnDeck TODO SL01–SL07).

- [ ] SS01 Offer an account found in OwnTalk or OwnDeck on the sign-in screen ("Continue as {name} on {server}", plus Other account), never automatically; proof: widget tests and screen reader.
- [ ] SS02 Expose this app's accounts to the sibling apps the way the shared contract decides (Android signature-protected provider or confirming activity, iOS shared keychain group, desktop shared credential store); proof: OwnDeck offers an OwnNotes account on S21, the iOS simulator and Windows.
- [ ] SS03 Removing the account here must not sign out the other apps (separate tokens, or revoke a shared token only with its last user); proof: test and E2E with two apps installed.

## Desktop

Breakdown from the audit of OwnTalk's desktop mode (summary in OwnDeck `docs/desktop.md`), in dependency order.

- [x] DN01 Desktop releases target Windows, macOS and Linux.
- [x] DN02 Build and launch OwnNotes on Windows, macOS and Linux with its application name and icon.
- [x] DN03 The release workflow builds on Windows with the coroutine warning workaround and on Ubuntu 24.04 with the native plugin dependencies.
- [ ] DN04 Workmanager, home_widget, QR camera and `setSecure` never run on desktop; proof: first-start log on Windows and macOS without MissingPluginException.
- [x] DN05 The desktop attachment menu offers Photo and File and hides Camera. Widget tests cover Windows, macOS and Linux.
- [ ] DN06 Check `pickMultiImage` and `FilePicker.pickFiles` on desktop; proof: an image and a PDF attached on each OS reach the server.
- [ ] DN07 Check voice notes (`record`, `audioplayers`) on desktop, hide recording on Linux if `record` does not work there; proof: record and play a 10 s note on each supported OS.
- [ ] DN08 Check `share_plus` on desktop, fall back to copying on Linux if needed; proof: sharing text and a file opens the system dialog on Windows and macOS.
- [ ] DN09 macOS keychain: `MacOsOptions(usesDataProtectionKeychain: false)` in `data/runtime.dart` and macOS entitlements like OwnTalk; proof: sign-in survives a restart.
- [ ] DN10 A locked Linux keyring must not block startup (`accounts.recover` reads everything); port OwnTalk's marker-file pattern; proof: the window shows within 3 s with a locked keyring.
- [ ] DN11 Login Flow v2 in the system browser and the certificate prompt on desktop; proof: sign-in against a test server with a custom certificate on each OS.
- [ ] DN12 App lock with Windows Hello and Touch ID through `local_auth`, hidden on Linux; proof: lock and unlock on Windows and macOS, option absent on Linux.
- [ ] DN13 Secure window on desktop (`WDA_EXCLUDEFROMCAPTURE` on Windows, `sharingType = .none` on macOS) or hide the option there; proof: a screenshot of the protected window is blank.
- [ ] DN14 Window minimum size and remembered position (OwnTalk `MainFlutterWindow.swift`, `window_state.cpp`); proof: size and position survive a restart, shrinking stops at the minimum.
- [x] DN15 At window widths of 720, 1024, 1440 and 1920 logical pixels, the notebook shows 2, 2, 3 and 3 panes at default text size, and 1, 2, 2 and 2 at 150%. Tests cover Windows, macOS and Linux. The list width set with the mouse survived a restart in a narrower window and returned to 552 pixels when the window widened.
- [x] DN16 Ctrl/Cmd+S saves and syncs, Ctrl/Cmd+W closes the note, and Ctrl/Cmd+, opens Settings. Tests cover each desktop platform and verify that saving completes before sync.
- [x] DN17 Right-click a note to pin it, change its category, share it or delete it with confirmation. Tests cover mouse input on Windows, macOS and Linux, local pinning after restart and sharing unsaved editor changes.
- [ ] DN18 Drop files and text onto the editor and the list (OwnTalk `desktop_drop` fork): a file becomes an attachment, text a new note; proof: real drag from Explorer and Finder.
- [ ] DN19 Foreground sync loop on desktop instead of Workmanager (interval, wake-up, network change), optional autostart from OwnTalk; proof: a web edit shows up in the running app within the interval.
- [ ] DN20 Telemetry on desktop with uploaded debug symbols (`--split-debug-info`, sentry-cli); proof: a test crash from desktop is readable in Sentry and opting out works.
- [x] DN21 Desktop checks for updates by default and remembers an explicit opt-out. The published Windows and Linux clients found the correct release files. Android and iOS use their stores.
- [x] DN22 The published Windows installer upgraded 15 to 16 in 13 seconds and kept the note and category. Setup 15 refused to downgrade running build 16. Uninstall preserved the database byte for byte, and reinstalling 16 reopened the same note.
- [ ] DN23 Authenticode signing with signtool in CI. BLOCKED: no Windows code-signing certificate. Proof: `Get-AuthenticodeSignature` returns Valid.
- [x] DN24 The universal macOS ZIP passed notarization, Gatekeeper and stapler validation.
- [x] DN25 Publish the signed Sparkle feed. A sandboxed Mac test app installed a newer signed build and restarted. The public release feed was also downloaded and checked.
- [ ] DN26 Linux (only if approved in item 1): tarball with `.desktop` file and icon plus OwnTalk's folder swap; proof: an update on real Linux works and a failed start restores the previous version.
- [x] DN27 The Windows and Linux release jobs passed. Published packages match the public SHA256SUMS.
- [ ] DN28 Desktop tests: hidden camera, shortcuts, mouse, drop, foreground sync, updates, plus an integration test on Windows; proof: `flutter test` and `flutter test integration_test -d windows` pass.
- [ ] DN29 E2E on real machines: sign-in, new note, offline edit and sync, conflict, attachment, lock, update, restart. BLOCKED: a Mac with a display and native Linux. Proof: results recorded in `docs/history.md` with commit and build.
- [x] DN30 Publish tagged desktop builds with SHA256SUMS and the signed macOS feed. The released Windows installer, universal macOS app and Linux archive passed native startup checks.

## Ideas

- [ ] Quick capture appended to an inbox note.
- [ ] Spotlight and Android search indexing (opt-in, hidden while locked),
      Siri / App Intents: new note, append, open, search.
- [ ] Links between notes and backlinks, written as relative Markdown
      links that the Notes web app and the Text app also open (check first).
- [ ] Online search through Nextcloud unified search.
- [ ] Notification when a conflict needs a decision.
- [ ] Grid layout, word and character count.
- [ ] A sketch as an attachment.
- [ ] `#tags` written in the note text as a filter next to categories.
      Notes has no tags; they stay plain text, so other clients see them.
- [ ] Text recognition in attached images and PDFs for search, on the
      device (ML Kit, Apple Vision), never sent anywhere.
- [ ] Summary and grammar check through the Nextcloud Assistant of the
      user's own server, only when the server offers it.
- [ ] Lock chosen categories separately with biometrics.
