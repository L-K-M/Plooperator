# Media sources

`make-icon.swift` draws Plooperator's app icon with CoreGraphics. The script is the source of the
icon: to change the icon, change the script and run it again rather than editing the PNGs.

## Regenerate the icon

From the project folder:

```sh
swift media-sources/make-icon.swift
```

It writes:

- `media-sources/AppIcon-1024.png`, the 1024 × 1024 master.
- The ten PNGs in `Plooperator/Resources/Assets.xcassets/AppIcon.appiconset` (16, 32, 128, 256 and
  512 points at 1x and 2x) and that folder's `Contents.json`.

Then build the app as usual. Xcode compiles the set into `AppIcon.icns`.

The script needs macOS 13 or later and Xcode or its command line tools.

## Design

- The artwork follows the macOS icon grid: an 824-point rounded square with continuous corners in
  the middle of the 1024-point canvas, transparent margins, and a soft shadow below.
- The rounded square is the top of a dark trackball seen slightly from the front: a glossy ball in
  a glowing ring, buttons around it and two knobs below. The ring is blue, the colour the
  trackball shows on its base layer.
- Each size is drawn at its own pixel size rather than scaled down. Below 64 pixels the buttons are
  left out, below 32 pixels the highlights on the ball, and the ring always stays about a pixel
  wide or more.
- No text and no logos: Plooperator is not affiliated with Ploopy.
