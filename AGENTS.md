# AGENTS.md

Guidance for AI coding agents working in the **Plooperator** repository.

## What Plooperator is

Plooperator is a native macOS app for configuring Ploopy trackballs. It speaks
the VIA protocol over the firmware's raw-HID interface (usage page `0xFF60`,
usage `0x61`, 32-byte reports), so it does what the VIA web app does for these
devices without a browser or a downloaded JSON definition. The Ploopy A+
(`5043:81DB`) has a built-in profile
(`Plooperator/Devices/PloopyAPlus.swift`). Other VIA devices work once the
user imports their VIA definition JSON (File › Import VIA Definition…).

The name builds on Ploopy's, but the app is an independent project: the README
and the About box say it isn't made by, endorsed by or affiliated with Ploopy.
Keep that note wherever the app is presented.

What VIA can't do, Plooperator can't do either:

- The trackball's own settings (DPI, scroll modes, acceleration, LED
  brightness, handedness) live in firmware-private EEPROM and can't be read
  over VIA. Plooperator assigns the keycodes that change them. Never present a
  "current DPI" or similar as fact.
- Every write goes straight to the device's EEPROM. There is no apply step;
  undo writes the old value back.
- One client at a time: while the VIA desktop app or another configurator
  holds the interface, opening it fails with `kIOReturnExclusiveAccess`.

## Tech stack

- Swift 6 language mode with strict concurrency; SwiftUI with `@Observable`;
  AppKit only where SwiftUI has no equivalent. Deployment target macOS 15.
- IOKit HID: `IOHIDManager` for discovery, `IOHIDDevice` for reports. The
  vendor usage page needs no privacy permission, and the app is not sandboxed.
- No third-party dependencies and no Swift packages.
- Bundle ID `ch.lkmc.Plooperator`. The version is `MARKETING_VERSION` in
  `project.pbxproj`.

## Build and test

The project uses file-system-synchronized groups: files added under
`Plooperator/` or `PlooperatorTests/` compile without `project.pbxproj` edits.

```bash
# Debug build into ./build, the path scripts/screenshot.sh expects
xcodebuild -project Plooperator.xcodeproj -scheme Plooperator -configuration Debug -derivedDataPath build build

# Unit tests
xcodebuild -project Plooperator.xcodeproj -scheme Plooperator -destination 'platform=macOS' -derivedDataPath build test

# Release build; --zip / --dmg stage into dist/ (needs lkm-build from L-K-M/release-tool)
scripts/build.sh --zip
```

- `xcodebuild` doesn't work inside Claude Code's sandbox (it needs the Swift
  build service and `~/Library/Developer`). Run it outside the sandbox.
- Unit tests run inside the app (`TEST_HOST`). `PlooperatorApp` skips device
  discovery when `XCTestConfigurationFilePath` is set, so tests never touch a
  connected device. Keep it that way: test protocol code against a fake
  `VIATransport`, never against hardware. `FakeVIAFirmware` answers the way
  the A+'s QMK build does, and `DeviceSession` takes any `DeviceConnection`,
  so session tests run against it too. `AppModel(monitor:makeConnection:)`
  takes a `HIDDeviceMonitor(devices:)` that lists fake devices and a closure
  that makes fake connections, so connecting, replugs and Try Again are
  tested without IOKit (`SessionLifetimeTests`).
- CI (`.github/workflows/ci.yml`) runs `clean test` on GitHub's `xcode-27`
  image with Xcode 27.2 pinned, the version Plooperator is developed with.

## Source layout

| Path | Contents |
|---|---|
| `Plooperator/App/` | `PlooperatorApp` (scene, menu commands), `QuitConfirmation` (the app delegate asks before quitting or closing the window while macro edits are unsaved, as `QuitReview` decides), and DEBUG-only code: `DebugSnapshot` (launch arguments for screenshots), `DebugSelfTest` (the reversible write test on a real trackball) and `DebugQuitTest` (checks the quit questions in the running app). |
| `Plooperator/HID/` | Device discovery (`HIDDeviceMonitor`) and the raw-HID connection (`RawHIDConnection`). |
| `Plooperator/VIA/` | `VIAClient`: VIA commands over a `VIATransport`; bulk transfers are chunked to 28 bytes. |
| `Plooperator/Model/` | `AppModel` (devices and the active session), `DeviceSession` (keymap and macro state, every write, undo; `DeviceSession+Backup` restores backups and resets; `DeviceSession+Mirror` mirrors the base layer onto the left-handed layer), `LayerMirror` (how a layer is mirrored for the other hand), `Backup` (the JSON backup format), `LayerStates` (QMK's layer state machine: which layers are on after which presses), `LayerAnalysis` (warnings about layers that can't be reached or left), `DeviceIdentities` (recognises a replugged trackball, so unsaved macro edits stay with the right one), `QuitReview` (what Plooperator asks before quitting with unsaved macro edits, and the saves the answers lead to), `DisconnectNotice` (what the window says about a trackball's changes while it's disconnected). |
| `Plooperator/Devices/` | `DeviceProfile` and the VIA definition parser, the built-in A+ profile with `APlusLights` (shared texts about the A+ lights: what the mode colours show and which colours cover them), imported definitions (`ProfileStore`). |
| `Plooperator/Keycodes/` | QMK keycode numbers and names, Mac-style descriptions (`KeyDescriber`), the note the action picker shows under a layer action (`LayerActionNote`), the action catalog the picker offers, macOS key code and shortcut mapping. Labels and shortcut presets follow the Mac's keyboard layout: `KeyboardLayoutMonitor` is the only reader of the current layout, and `CommandKeyMaps` holds what each key types while ⌘ is held, which is what macOS matches menu shortcuts against. |
| `Plooperator/Macros/` | VIA macro buffer encoding (`MacroCodec`), and what typed text comes out as with the Mac's keyboard layout (`KeyboardLayoutText`). |
| `Plooperator/Views/` | SwiftUI: the layer editor with the trackball picture (`Illustration/`) and the button inspector (`Inspector/`), plus the other sidebar pages in `Pages/`: macros (`Macros/`), the button test (`Test/`), and Settings & Info with backup and restore (`Info/`). `InfoTip` is the ⓘ button that explains what isn't self-explanatory. |
| `PlooperatorTests/` | XCTest unit tests. |

## Working with a real trackball

A connected trackball is the user's working pointing device, and its EEPROM
holds their configuration. The firmware keeps no history of its own.

- Never send `eepromReset` (0x0A), `bootloaderJump` (0x0B), `resetKeymap`
  (0x06) or `macroReset` (0x10) to a real device without the user's explicit
  go-ahead for that action.
- Test writes must be reversible: change one key on the top layer or the last
  macro, read it back, then restore the original value.
- Plooperator connects on its own only to Ploopy devices (vendor `0x5043`)
  that have a built-in profile, and to devices whose VIA definition the user
  imported. Don't widen that: other QMK keyboards on the same Mac also expose
  usage page `0xFF60`, and `FEED:0000` is QMK's default ID, shared by
  countless hobby boards.
- `deviceIndication` (`0x03 0x05`) toggles the device's light. QMK saves the
  new state only for a backlight, not for RGB lighting like the A+'s. Send it
  an even number of times; `DeviceSession.identify()` sends six.
- Debug builds run a reversible write test with `-PlooperatorSelfTest YES`
  (`Plooperator/App/DebugSelfTest.swift`): one key on the top layer, the last
  macro if it is empty and no button plays it, restoring a backup, and Blink
  Lights. Every change is undone and read back. It prints `selftest:` lines
  and exits with status 0 only if every check passed. It still writes to the
  EEPROM, so run it only with the user's go-ahead.
- Holding the lower-left button while plugging in an A+ runs bootmagic, which
  erases the whole EEPROM. Never suggest it without saying so.

## Checking UI changes

Debug builds read these launch arguments
(`Plooperator/App/DebugSnapshot.swift`, `ActionPicker.swift`):

- `-PlooperatorSnapshotPage layer:N|macros|test|device` opens a page.
- `-PlooperatorSnapshotButton row,column` selects a button in the layer
  editor.
- `-PlooperatorSnapshotCategory mouse|keyboard|media|device|layers|macros|other`
  opens the action picker on that category.
- `-PlooperatorSnapshotAppearance dark|light`
- `-PlooperatorSnapshotMirror YES` asks about mirroring the base layer onto
  the left-handed layer, or says there is nothing to change. Nothing is
  written unless someone answers.
- `-PlooperatorSnapshotDelay seconds` (default 3) waits before capturing.

`scripts/screenshot.sh OUT.png [arguments…]` launches the Debug build from
`build/`, captures only its window with `screencapture -l`, and lets the app
quit. Look at the PNG before reporting a UI change as done. Every page except
the "no trackball" screen needs a connected device.

`-PlooperatorQuitTest YES` (`Plooperator/App/DebugQuitTest.swift`) checks the
questions Plooperator asks before quitting with unsaved macro edits, in the
running app. It edits the last macro in Plooperator's draft, closes the window
and quits, then answers each question with Escape, ⌘D or a button click,
including one about a made-up unplugged trackball. It needs a connected
trackball but never writes to it; while it runs, Save saves nothing. Alerts
come to the front without activating Plooperator, so the keyboard stays with
the app in use. It prints `quittest:` lines and exits with status 0 only if
every check passed. With `-PlooperatorQuitTestPictures DIRECTORY` it also
saves a picture of each alert there, because `screencapture -l` captures
alerts as blank images.

## Explaining things in the UI

- Put an `InfoTip` (`Plooperator/Views/InfoTip.swift`) after a label, value
  or caption that isn't self-explanatory. Hovering over it shows the text as
  a tooltip, and clicking it shows the text in a popover. It is a button, so
  it can't go inside another button's label: place it next to the label in
  an `HStack(alignment: .firstTextBaseline, spacing: 4)`.
- Controls (buttons, pickers, menus) get `.help(_:)` instead.
  `ShortcutRecorder` takes its tooltip as `help`, because it sets it on its
  AppKit view. On the Test page, `TestPanel` takes `info`: only the ⓘ takes
  the pointer, and the pad behind it gets everything else.
- A tip must be true in every state it shows in. Don't present anything
  Plooperator can't read (DPI, scroll modes, which layers are on) as fact,
  and say when something depends on the trackball's own settings.

## Pitfalls

- Don't put `.fixedSize(horizontal: false, vertical: true)` on text in the
  split view's detail or inspector column unless it is inside a `ScrollView`.
  SwiftUI measures the text at zero width while computing the window's
  minimum size, the content grows to thousands of points, and the header and
  footer end up outside the window.
- QMK puts the A+'s left wheel press at matrix (0,6). Ploopy's VIA docs JSON
  swaps the two wheel presses; the built-in profile is corrected. Importing a
  definition for a device with a built-in profile is refused, and
  `AppModel.profile(for:)` checks built-in profiles first.
- The A+ firmware picks the light colour and turns the wheels to volume from
  the layers that are turned on (QMK's `layer_state`): `layer_state_set_user`
  and `layer_state_is(LAYER_CONTROL)` in keymap.c. DF and PDF change
  `default_layer_state`, so a layer made the base layer changes neither, and
  from layer 3 up the colour stays as it was. Holding Mouse Gestures and the
  confirmation blinks cover the layer colour for a while. In texts, say
  "turned on" for layers in `layer_state` and "made the base layer" for DF
  and PDF, and take the mode colours from `APlusLights` instead of writing
  them again.
- The editor shows a transparent key (`KC_TRNS`, `0x0001`) with the base
  layer's action. The firmware falls through to the next lower active layer;
  the editor assumes only the base layer is on underneath.
- QMK ends a one-shot layer (OSL) when a key goes down whose action isn't a
  modifier's, or, if the OSL button is still held then, when that is let go
  (`LayerKeymap.endsOneShotLayer`). A quick second tap of the OSL button
  also turns it off. Modifier keys, one-shot modifiers and LT with a
  modifier to tap leave it on. Don't model it as "the next press ends it".
  QMK keeps a single one-shot layer (`OneShotLayer`): an OSL pressed while
  another OSL button is held takes it over, and the other layer stays on.
- VIA's own client sends `macroReset` before writing macros. Plooperator
  doesn't: it writes the new buffer, zero-pads up to the previously used
  length (the whole buffer after a failed write it couldn't read back), and,
  as VIA does, lets macros fill the whole buffer. The last macro's 0x00 end
  byte is then the buffer's last byte, the write-in-progress marker, which
  only the marker writes touch (`storeMacros` sends the data without it), so
  clearing the marker writes that end byte. VIA writes an end byte for every
  macro, but Plooperator stops after the last one that isn't empty, so in a
  full buffer the empty macros after it start past the end. QMK 0.29 and
  later read 0 there (`nvm_dynamic_keymap_macro_read_buffer`); QMK 0.20 to
  0.28 read on past the buffer, so with such firmware a button that plays
  one of those macros may type whatever follows it.
- A macro write that fails partway writes the old bytes back. If that fails
  too, the 0xFF write-in-progress marker stays set and the firmware plays no
  macro until the macros are saved again (`macroWriteWasInterrupted`); never
  clear the marker over bytes that may be half-written. Undo, Restore from
  Backup and Back Up treat such bytes as unknown (`macrosAreUncertain`): no
  undo goes back to them, and no backup is made of them.
- A change registers its undo before it writes, while nothing else is queued
  (`DeviceSession.startsAtOnce`), so an Undo chosen mid-write applies to it.
  The Undo's write takes its place in line when it is chosen (`startInLine`),
  not when its task starts. UndoManager clears the redo stack on every new
  registration, so registering after an `await` breaks an Undo taken
  meanwhile. A failed write keeps its undo, because a lost reply looks the
  same as a lost request.
- A session that has ended (`DeviceSession.hasEnded`: closed, unplugged, or
  its first read failed) takes its actions off every UndoManager it
  registered with (`endUndo()`) and registers none afterwards. UndoManager
  doesn't retain its targets, so an Undo could otherwise reach a freed
  session. Register undo actions only through `registerUndo`.
- `AppModel.connect(to:)` creates the new connection, without opening it,
  before it closes the current session, and the new session's `start()`
  opens it, so one client at a time talks to a trackball. In practice IOKit
  can't create a connection only to a device that has gone, which
  `HIDDeviceMonitor` can still list for a moment. Then the window stays as
  it is (a working session, a disconnected trackball with its notice, or no
  trackball) and an alert says why. A trackball that is plugged in but can't
  be opened, such as one another app holds, fails in `start()` and shows the
  failure with Try Again.
- Don't mark state that views show through a computed property
  `@ObservationIgnored` just because an observed property changes at the
  same moment (`isBusy` at the end of a turn). A view that reads only the
  computed property (`changesMayBeMissing`) is then never told.
- Plooperator needs VIA protocol 12 or later. Protocol 11 numbers macros from
  0x7702 and custom keycodes from 0x7F00 (VIA's `key-to-byte/v11.ts`), so
  Plooperator's keycodes would be wrong there.
- Macro bytes no key types (control characters other than Backspace, Tab,
  Enter and Escape, and bytes from 0x80 up, which VIA may store for accented
  letters) decode to `MacroStep.rawCharacter` and are written back unchanged.
  The editor shows them as Character Code steps and never offers to add one.
  A control character sends nothing; for a byte from 0x80 up the firmware
  reads past the end of its tables and may send a key nobody chose.
- Macro space is the whole buffer (`DeviceSession.macroSpace`). Macros take
  each macro up to the last one that isn't empty, with the 0x00 that ends it
  (`MacroCodec.storedSize(ofMacrosSized:)`), on the Macros page, in Settings
  & Info and in the save refusal. Raw bytes, as a backup restores them, take
  everything up to the last byte that isn't 0, with one 0 after it
  (`storedSize(of:)`), in the restore refusal and in backup validation. A
  backup keeps `usedMacroBytes`, which leaves the last end byte out because
  the zeros after it, or clearing the marker, supply it on restore. Don't
  show one as the other.
  `DeviceSession.macros` decodes only the buffer without its last byte, so
  a write-in-progress marker left set never shows up as a Character Code
  step; a last macro that ends on that byte still decodes whole.
- A backup records how many macros its firmware had. `Backup.validate(for:)`
  refuses a backup whose last macro that isn't empty is numbered at or above
  the trackball's macro count (`Backup.Target.macroCount`), because QMK
  ignores those numbers, and refuses any macros for firmware without them
  (`macrosNotSupported`). Only the backup's own macros count as macros
  there: bytes after the last one, which `usedMacroBytes` keeps, aren't one.
  The restore still writes those bytes, so the size check counts them.
  `checkConsistency` rejects a macro count above `UInt8.max` or a buffer
  size above `UInt16.max`, which VIA can't report, before anything splits
  the data by the count.
- A macro draft counts as edited (`MacroDraft.isUnedited`) only where you
  changed it. A step that loads with an error (a key macros can't press, in
  macros another app saved) doesn't count while it stays as loaded, but a
  step you add or change with an error does, even one that stores nothing.
  Don't test `hasErrors` there: an edited draft stops following the
  trackball, and `MacroDraftStore`, `QuitReview` and the disconnected notice
  then treat old macros as unsaved changes. Revert (`canRevert(to:)`) counts
  the same way.
- The Test page names only the buttons Plooperator finds that send a click or
  key (`TestPadSources`): what each button sends in the chosen mode and on
  the layers buttons switch to from there (`LayerKeymap.reachableKeycodes`,
  pressing only the matrix positions the profile has a button at), the tap
  of a tap-hold key, and macros as the firmware types them. It names no
  macro while `macrosAreUncertain`, never what a macro byte from 0x80 up
  sends, and nothing after such a byte while the macro holds a modifier key.
  It can't combine a modifier on one button with a key on another, so an
  empty list says no button was found, never that none sends it.
- While `applicationShouldTerminate` waits for its answer (`.terminateLater`),
  AppKit runs a nested run loop and reads the reply only when an event
  arrives. A `terminate(_:)` call made meanwhile quits at once without
  asking, even while a quit question is up. So `QuitConfirmation` posts an
  empty event right after replying, and nothing may call `terminate(_:)`
  while a question can be up. A quit Apple event, as Quit in the Dock sends,
  was ignored meanwhile in testing.
- Don't call `terminate(_:)` from a main-actor task while macro drafts may be
  unsaved: the nested run loop doesn't serve the main queue from inside one
  of its jobs, so the questions never come and Plooperator hangs. Call it
  from an event, a timer or a run loop block.
- macOS 15 removed Control-click › Open for unsigned apps. User-facing
  instructions must point to System Settings › Privacy & Security ›
  Open Anyway, or `xattr -dr com.apple.quarantine`.

## App icon

`media-sources/make-icon.swift` draws the icon with CoreGraphics and writes
the 1024 px master (`media-sources/AppIcon-1024.png`) and every PNG in
`AppIcon.appiconset`. Change the script and run
`swift media-sources/make-icon.swift`; don't edit the PNGs. The derived PNGs
are committed.

## Versioning and releases

`scripts/release.sh X.Y.Z` bumps `MARKETING_VERSION` and the README version
marker, commits, and tags `vX.Y.Z`. With `--push` it pushes the branch and the
tag, and `.github/workflows/release.yml` tests, builds a universal binary
(checked with `lipo`), and publishes `Plooperator-vX.Y.Z-macos-universal.zip`
and `.dmg`. Builds are ad-hoc signed and not notarized. Record user-visible
changes in `CHANGELOG.md` under `[Unreleased]`.

## Mac checks on GitHub

GitHub has few Mac machines, so its Mac jobs run only for releases and when
started by hand: `gh workflow run ci.yml --ref <branch>`. On pull requests
they are skipped. After changing code that only a Mac can build, run the build
and the tests on a Mac before merging, or start the job by hand and wait for
it.

<!-- shared-rules:start -->

## Working practices

- Follow explicit task instructions over the default workflow below.
- Writing the code is not finishing the task. A task is finished when
  its changes are merged to main through a PR that passed CI and review,
  or when the user explicitly accepts a different end state.
- Start every task on current code. Fetch first, then cut the task
  branch from origin/main — never from a stale local branch or an old
  checkout. To continue existing work, rebase or merge the latest
  origin/main into it before editing. Never overwrite existing work to
  update.
- Resolve ambiguity before making consequential changes. State low-risk
  assumptions; ask when scope, safety, or expected behavior is unclear.
- Keep changes focused. Do not modify unrelated code, formatting, or comments.
- Prefer surgical edits over whole-file rewrites when the result is equivalent.
- Stage only intended files. Inspect the diff before committing.

## Communication

- Be concise, factual, and direct. Preserve necessary context and uncertainty.
- Avoid praise, motivational filler, emojis, and em dashes in new prose.
- Address the reader directly in user-facing copy.
- Report what was verified and what remains unverified. Never imply that an
  unavailable check passed.

## Code design

- Prefer early returns and shallow nesting. Separate logical blocks with
  blank lines.
- Use descriptive constants or enums for meaningful or repeated values.
  Use existing standard definitions for protocol/specification constants.
  Keep obvious, one-off values inline.
- Use enums for behavioral modes that would otherwise require ambiguous
  boolean arguments.
- Default members to private. Widen visibility only for required consumers,
  and review the change as an API design decision.
- Follow the repository's declared dependency boundaries. UI and controllers
  must use application services rather than directly accessing databases,
  subprocesses, sockets, or other low-level mechanisms.
- Encapsulate low-level mechanics behind domain-oriented interfaces.
- Reuse genuinely shared logic. Avoid speculative abstractions and layers
  that only forward calls.
- Prefer pure functions for business rules and immutable data where practical.
  Isolate side effects; document non-obvious state ownership or synchronization.
- Explain non-obvious intent, constraints, and tradeoffs in comments.
  Do not narrate obvious code. Add examples or diagrams when they clarify it.

## Validation and errors

- Validate untrusted input at entry points. Where practical, represent valid
  states in types and enforce persistent invariants in database schemas.
- Represent absence and failure explicitly.
- Use assertions for internal programming invariants, not external-input
  validation or required runtime error handling.
- Prefer explicit, actionable errors over silent failure or undocumented
  fallback. Document intentional recovery behavior.
- Never report a skipped or failed operation as successful.

## Bug fixes

1. Identify the root cause and define an observable success criterion.
2. Add a regression test and observe the relevant failure before fixing it.
3. Implement the fix and observe the test passing.
4. Check surrounding behavior for regressions and architectural consistency.

If an automated regression test is impractical, document the reproduction
and verification procedure. State any inability to reproduce the failure.

## Verification

- Run relevant tests and lint after changes.
- Choose coverage by affected behavior and risk, not patch size.
- Use integration or end-to-end tests for critical workflows and boundaries;
  test isolated business rules at the lowest effective level.
- Run broader suites for cross-cutting or high-risk changes, and the full
  required release checks before releasing.
- Validate the requested command, options, platform, and configuration.
  Unrelated green CI is not proof that the reported problem is fixed.
- Recheck after the final edit. Distinguish local checks from CI results.

## Commit messages

- Use a capitalized, imperative subject without a final period.
- Target 50 characters; never exceed 72.
- Separate the subject and body with one blank line.
- Wrap body text at 72 characters.
- Explain what changed and why. Leave implementation mechanics to the code.

## Implementation and review

Unless explicitly instructed otherwise:

1. Work on a focused branch cut from the latest origin/main and open a PR
   against main before reporting the task as done.
2. Inspect CI results and completed review feedback for the latest commit.
   A successful reviewer job does not mean the review found no problems.
3. Address important findings or explain why they do not apply. Handle minor
   findings according to the stopping rules below.
4. Evaluate each fix in the surrounding project, add regression coverage,
   and rerun affected checks before pushing.
5. Repeat until a stopping criterion is met.
6. Merge without asking again once the stopping criterion is met, required
   checks pass on the latest commit, and no unresolved blockers or required
   human review requests remain.

### Reviewer context limits

The automated PR reviewer does not see the user's original prompt or
conversation. It may suggest changes that go against or beyond what the
user asked for. Do not implement such suggestions. Note each conflict and
report it to the user at the end of the thread.

### Automated review stopping rules

Judge findings by verified impact, not the reviewer's severity label.
Important findings concern correctness, security, data loss, broken builds,
or materially degraded behavior/performance.

Track completed review rounds and consecutive rounds without important
findings. Reruns of the same revision and integration failures do not count.

- No applicable actionable feedback: finish immediately.
- First minor-only round: optionally fix worthwhile, low-risk findings.
  Do not manufacture another push merely to obtain another review.
- Two consecutive rounds without important findings: stop responding to
  automated nitpicks, even if actionable minor suggestions remain.
  Defer worthwhile leftovers rather than continuing the cycle.
- A confirmed important finding resets the minor-only streak. Address it
  and verify the fix before continuing.

After ten completed rounds, enter stabilization:

- Stop optional cleanup, refactoring, and nitpick fixes.
- One completed review without confirmed important findings is sufficient
  to finish, even if minor suggestions remain.
- Continue only for confirmed important defects. If resolving them stalls,
  report the blockers rather than continuing indefinitely.

These limits end optional automated-feedback work. They do not waive
confirmed blockers, unresolved human review requests, or required checks.

### Reviewer integration failures

After two consecutive reviewer-integration failures, stop and report the
review gap. Do not treat failures as approval. An explicit user instruction
may waive review; report that waiver rather than claiming review passed.

## Ending a task

- A task ends with its changes merged to main — not with code written,
  and not with a PR merely opened. An open PR is work in progress:
  monitor CI on the latest commit, address review findings per the
  stopping rules, and merge once the criteria are met.
- Never finish with uncommitted changes or unpushed commits in the
  worktree. Commit, push, and open or update the PR first.
- If a step is impossible (missing push access, CI failure, reviewer
  outage), report the exact blocker instead. Never present unreviewed or
  unmerged work as finished.
- Before finishing, confirm: the requested behavior is implemented
  without unrelated changes; relevant checks pass on the latest code;
  important review findings are addressed or rejected with reasons;
  deferred suggestions, remaining risks, and validation gaps are
  disclosed.
- The final response states where the work stands: branch, PR, CI
  status, review rounds completed, and whether it is merged.

<!-- shared-rules:end -->
