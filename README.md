# Plooperator

> [!IMPORTANT]
> LLM disclosure: This codebase was written with substantial help from large language models: AI coding agents working from the [`AGENTS.md`](AGENTS.md) brief in this repo.

**Latest release:** v<!-- version -->0.1.0<!-- /version --> · [Download](https://github.com/L-K-M/Plooperator/releases/latest)

Plooperator is a Mac app for setting up Ploopy trackballs. Click a button in
the picture of your trackball and choose what it should do. You don't need a
browser or a VIA definition file, and changes take effect on the trackball
right away.

Plooperator is an independent project. It isn't made by, endorsed by or
affiliated with Ploopy.

![Plooperator showing the base layer of a Ploopy A+ with the Top right button selected in the inspector](docs/screenshot.png)

## Features

- Set what each button does on each layer: clicks, keys, shortcuts, media
  keys, layer switches, macros and the trackball's own functions, such as
  Cycle DPI and Drag Scroll.
- Warnings when a change would leave a layer you can't reach or can't leave.
- Undo and redo for every change.
- Macros made of typed text, shortcuts, held keys and pauses.
- Backup and restore of buttons and macros as a JSON file.
- A test page that shows what the trackball sends to your Mac.

## Requirements

- macOS 15 or later, on Apple silicon or Intel.
- A Ploopy A+ Trackball. Other devices with VIA-enabled QMK firmware work once
  you import their VIA definition (File › Import VIA Definition…), but they're
  untested.
- No other app using the trackball's configuration interface: quit the VIA app
  and close VIA in your browser first.

## Install

Download the DMG from the
[latest release](https://github.com/L-K-M/Plooperator/releases/latest) and
drag Plooperator to Applications. The app isn't notarized, so macOS blocks it
the first time you open it. Close the warning, then click **Open Anyway** in
**System Settings › Privacy & Security**, or run:

```bash
xattr -dr com.apple.quarantine /Applications/Plooperator.app
```

## Good to know

- Apps can't read the trackball's own settings, such as DPI, scroll modes,
  handedness and LED brightness. Plooperator shows which buttons change them.
- The A+ gesture button sends Control shortcuts (⌃C, ⌃V and so on), which most
  Mac apps ignore. Give it another action, or set Control to Command for the
  trackball in System Settings › Keyboard › Keyboard Shortcuts › Modifier Keys.
- Firmware updates can reset your buttons and macros, so back them up first.
- Holding the lower-left button while plugging the trackball in erases
  everything stored on it.

## Build from source

With Xcode 27.2 or later:

```bash
xcodebuild -project Plooperator.xcodeproj -scheme Plooperator -configuration Release -derivedDataPath build build
```

The app ends up in `build/Build/Products/Release/`. To run the tests:

```bash
xcodebuild -project Plooperator.xcodeproj -scheme Plooperator -destination 'platform=macOS' test
```

## License

Plooperator is released into the public domain under the [Unlicense](LICENSE).
