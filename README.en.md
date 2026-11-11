# KeyMaster

[中文](README.md) | English

KeyMaster is a native macOS menu bar app for creating global keyboard shortcuts
from a visual keyboard. Click a key, choose an action, and use the shortcut
anywhere on your Mac.

![KeyMaster keyboard overview](docs/screenshots/keyboard-overview.png)

## Modifier Layers

- **Click a key:** Open an existing binding directly. New shortcuts default to `Control`.
- **Hold modifiers:** Show shortcuts for the matching `Control`, `Option`,
  `Shift`, or `Command` layer. Multiple modifiers can be held together.
- **Hold and click:** Add or edit the action for that exact modifier layer.

## Actions

Each shortcut can use one of four action types:

![Choose an action for a key](docs/screenshots/action-picker.png)

### App

Search the apps installed on your Mac and assign one to a shortcut for quick
launching.

### Web

Save a named website and open it from anywhere with a shortcut.

### Tools

Choose a built-in tool, or select **Add Shell Command** to configure a custom command.

**KeyMaster built-in tools:**

**Screenshot**

Select part of the screen, add rectangle or text annotations, then copy the
result or keep it floating as a pinned image.

<img src="docs/screenshots/screenshot-area.png" alt="KeyMaster Screenshot tool" width="600">

**Pomodoro**

Run focus and break cycles with pause, skip, stop, notifications, and a live
countdown in the menu bar.

<img src="docs/screenshots/pomodoro-timer.png" alt="KeyMaster Pomodoro timer" width="360">

**Keyboard Navigation**

Show letter hints next to actionable UI elements in the current app window.
Type a hint to press a button, open a link, or focus a text field. While the
navigation overlay is active, press `↑` / `↓` to scroll the current window and
`Esc` to exit.

### Key Mapping

Map a shortcut to another key stroke or key combination. Example:

- `Control + I/J/K/L` → Up, Left, Down, and Right.
- `Control + Shift + I/J/K/L` → Directional text selection.

This layout reduces movement between the main keyboard area and the arrow keys.

## Configuration

Right-click the KeyMaster menu bar icon to import or export all shortcuts and
action history.

## Requirements

- macOS 15.0 or newer.
- Accessibility and Input Monitoring permissions for global shortcuts.

## Install A Release

Download the DMG and matching `.sha256` file from
[GitHub Releases](https://github.com/liumengjie1218/KeyMaster/releases). Verify
the download if desired:

```sh
shasum -a 256 -c KeyMaster-0.1.1-macos-universal.dmg.sha256
```

Open the DMG and drag KeyMaster to Applications. Current releases are ad-hoc
signed and are not notarized by Apple. On first launch, Control-click KeyMaster
and choose **Open**. If macOS still blocks it, use **System Settings > Privacy &
Security > Open Anyway**.

Gatekeeper approval does not grant runtime permissions. Enable Accessibility and
Input Monitoring for global shortcuts. Keyboard Navigation also needs
Accessibility permission to inspect and operate UI elements. Screen Recording is
required only for screenshot tools. Only install release artifacts downloaded
from this repository.

## Build From Source

Install [XcodeGen](https://github.com/yonaskolb/XcodeGen), then run:

```sh
brew install xcodegen
./scripts/dev-run.sh
```

`dev-run.sh` generates the Xcode project, builds KeyMaster, and installs the
development app at `/Applications/KeyMaster.app`.

Maintainers can use the automated tag and draft-release flow described in
[Releasing](docs/RELEASING.md).

More details: [Architecture](docs/ARCHITECTURE.md) · [Roadmap](docs/ROADMAP.md)
