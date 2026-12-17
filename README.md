<div align="center">
  <img src="docs/icon.png" width="128" alt="mac-ptp-pal icon">
  <h1>mac-ptp-pal</h1>
  <p><strong>A macOS app that turns a Windows Precision Touchpad (PTP) into a real trackpad.</strong><br>
  Native AppKit and SwiftUI. No dock icon, no accounts, no telemetry.<br>
  it reads a PTP HID device and posts native gesture events.</p>
  <p>
    <a href="#features">Features</a> ·
    <a href="#usage">Usage</a> ·
    <a href="#permissions">Permissions</a> ·
    <a href="#build">Build</a> ·
    <a href="#contributing">Contributing</a> ·
    <a href="#license">MIT License</a>
  </p>
</div>

## Features

- **Generic PTP discovery** — finds HID digitizers (Usage Page `0x0D`, Usage
  `0x05`) with `IOHIDManager`, parses the report descriptor for the contact
  array, Scan Time, Contact Count, buttons and physical mm geometry.
- **Windows-style handshake** — SET/GET Input Mode `0x08` → `0x03` and
  Function Switch `0x05` → `0x03`.
- **Gesture engine** — a pure-Swift implementation: 1-finger cursor with tap
  and tap-drag, 2-finger
  pan vs pinch+rotate with first-significant-motion lock, partial-lift rejoin,
  3/4-finger swipes, phased scroll momentum, sub-pixel cursor carry.
  Two-finger double-tap Smart Zoom (native zoom-toggle gesture).
- **Inertial cursor glide** — flick and coast, with history-derived launch
  velocity, decay, a velocity cap and a maximum duration. A tap or click
  brakes the coast and its own click is suppressed.
- **Configurable tap actions** — Left Click, Right Click, Middle Click or Off
  for each of 1, 2, 3 and 4 fingers.
- **More Gestures** — 3-finger swipe up for Mission Control, 3-finger swipe
  down for App Exposé, 2-finger swipe from the right edge for Notification
  Center, 4-finger pinch for Launchpad, 4-finger spread for Show Desktop. Each
  is an action dropdown, except Notification Center, which is a switch.
- **Live preview** — one dot per contact in a rectangle drawn to the pad's
  real aspect ratio, with 1-indexed finger labels.
- **No queue hops on the hot path** — frames are stamped by the device's Scan
  Time clock and processed inline in the HID callback before CGEvents are
  posted, so single-finger tracking stays crisp.
- **Low ram** - consumes 30MB peak, no helper runs in background, quit is a quit.

<p float="left">
  <img src="docs/popup.png" width="35%">
  <img src="docs/general.png" width="24%">
  <img src="docs/gestures.png" width="23%">
</p>

## Usage

Grant Input Monitoring and Accessibility when prompted in the menu popup.
Plug in a standard PTP touchpad; it is discovered and opened automatically.
The menu bar item shows the attached device, permission state, an enable
switch, and the Settings and Quit buttons.

### Supported Devices

- Any HID device advertising the Digitizer / Touch Pad usage page.

## Permissions

- **Input Monitoring** — required to open the HID device and read raw reports.
- **Accessibility** — required to post cursor, click, scroll and gesture
  CGEvents.

## Requirements

- macOS 14 or later
- Swift 5.9 or later to build

## Build

```sh
git clone https://github.com/badjeff/mac-ptp-pal.git   # or your fork
cd mac-ptp-pal
./build-app.sh
```

That produces `build/mac-ptp-pal.app`.

`build-app.sh` takes an optional configuration argument — `./build-app.sh
debug` for a debug build; release is the default. Add `--quick` for a debug
build of this machine's architecture only, reusing the rendered icon. It is
not shippable.

`swift build` on its own also works and produces a runnable binary. The
Mach-O carries an embedded `Info.plist`, so it behaves like a bundled app
before the script wraps it in a real `.app` with an on-disk plist and an
ad-hoc signature.

`Tools/make-icon.swift` draws the app icon, so the `.icns` is generated rather
than checked in as binary artwork. `docs/icon.png` is the one committed image
— it is what this README shows.

## Contributing

This is a vibe-coded project. It was built by feel, for personal use, with no
plan behind the structure and no time to defuse the slop grenades — code that
works but should not be there, and bugs that are known and still open. Don't
spend a pass on those unless you are asked to.

Two things still hold: `swift build` stays warning-clean, and non-obvious
decisions should be reasoned about before they are turned into code.

## License

MIT.
