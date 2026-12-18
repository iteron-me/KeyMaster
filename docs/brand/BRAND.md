# KeyMaster / 键盘侠 Brand Notes

## Name

- Chinese name: 键盘侠
- English name: KeyMaster
- Suggested repo slug: keymaster

KeyMaster is short, readable, and gives the app a more mature English identity than a literal translation of 键盘侠. It keeps the focus on mastery and control: turning the keyboard into a visual launcher for fast actions.

## Positioning

KeyMaster is a native macOS menu bar app for visually configuring launcher-key shortcuts.

Short description:

> A visual keyboard launcher for macOS.

## Icon Direction

The app icon and menu bar icon share the exact same minimalist mark: a rounded keycap bearing a crisp knocked-out uppercase `K`, paired with a subtle horizontal base bar underneath.

- **App Icon**: Standard macOS `1024×1024` transparent canvas with an `824×824` dark obsidian continuous rounded-square, centering the pure-white `K` keycap and horizontal base bar.
- **Menu Bar Icon**: `18×18pt` vector template silhouette (`isTemplate = true`) of the identical `K` keycap and base bar, automatically adapting to light and dark macOS menu bars.

## Icon Assets

- Master PNG (`1024×1024`, RGBA): `docs/brand/keymaster-app-icon-source.png`
- Xcode asset catalog: `KeyMaster/Resources/Assets.xcassets/AppIcon.appiconset`
- Menu bar vector icon: `KeyMasterApplicationDelegate.makeMenuBarIconImage()`
