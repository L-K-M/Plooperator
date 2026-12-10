# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- First version of Plooperator, a native macOS app that configures Ploopy
  trackballs over the VIA protocol, with a built-in profile for the Ploopy A+.
- Layer editor: a picture of the trackball per layer, a button inspector with
  actions grouped as mouse, keyboard, media, trackball, layers, macros and
  other, a shortcut recorder, and undo and redo for every change.
- Warnings when a layer can't be reached or left, checked for right-handed
  and left-handed mode.
- Macros page with a step editor, a byte budget, and conversion of typed text
  for the current keyboard layout. Unsaved edits stay with their trackball
  while Plooperator runs, through reconnects and switching between trackballs.
- Plooperator asks before quitting, or closing its window, while a trackball
  has unsaved macro changes: Save, Don't Save or Cancel. With changes for
  several trackballs, it offers to review them one by one. Changes it can't
  save, for example for an unplugged trackball, can be discarded or kept by
  cancelling. If a save fails, Plooperator stays open and says why.
- Keyboard navigation: with Keyboard Navigation turned on in System Settings,
  Tab reaches every button in the trackball picture and Space selects it.
- Key labels, shortcut presets and shortcut names follow the Mac's keyboard
  layout: on Swiss German, Undo presses ⌘ and the key labeled Z. Presets a
  layout can't press are left out. QMK keycode names match QMK's own,
  including right-hand modifier masks and macro numbers above 31.
- If saving the macros is interrupted, for example by unplugging the
  trackball, the sidebar and the Macros page say so, and saving them again
  lets the trackball play them. Undo, Restore from Backup and Back Up never
  treat the half-written macros as a state to keep.
- Settings and info page: device details, Blink Lights, how to change the
  trackball's own settings with its buttons, backup and restore as JSON,
  factory reset of buttons or macros, and firmware update instructions.
- Test page that shows mouse buttons, scroll steps and key presses as the
  trackball sends them, and for each click and key the trackball buttons
  Plooperator finds that send it, including through a macro, as the tap of a
  tap-hold button or on a layer you switch to.
- Trackball menu with Reload from Trackball, Blink Lights, Back Up… (⇧⌘B)
  and Restore from Backup… (⇧⌘O).
- Mirror Base Layer (Trackball menu, or the button on the left-handed layer)
  copies the base layer onto the A+'s left-handed layer, mirrored the way
  Ploopy's own left-handed layout is, with Back still left of Forward. It
  lists the buttons that change first, and one Undo puts the layer back.
- Macros saved by other apps keep character codes the trackball has no key
  for, shown as Character Code steps, instead of losing them on the next save.
- Import of VIA definition files for other devices. The A+ keeps its
  built-in profile, which corrects the wheel presses that Ploopy's VIA
  definition swaps.
- ⓘ buttons after labels, values and captions that aren't self-explanatory,
  such as what turning a wheel does: hover over one or click it to read the
  explanation. Icon-only buttons and less obvious controls have tooltips.
- CI on GitHub's Xcode 27 image, and a tag-triggered release workflow that
  publishes a universal zip and DMG.
