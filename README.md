# StashIt

Selective stashing for legacy iOS (5.0–9.3.6, armv7; native iPad layout): pick large folders that live on the
small system partition and move them to `/var/stash` (the same layout Cydia uses) with symlinks left behind.
One app with switches, apply/undo, operation journal and crash recovery.

<details>
<summary>Screenshots</summary>

![StashIt on iOS 5.1.1](screenshots/touch4_5.1.1.png)

![StashIt on iPad 2, iOS 6.1.3](screenshots/ipad2_6.1.3.png)

![StashIt on iOS 9.3.5](screenshots/touch5_9.3.5.png)

</details>

## Features

- **App (UIKit, SpringBoard icon)** and a tiny **setuid-root helper** `/usr/libexec/stashit-helper`
  that only accepts a fixed whitelist of paths.
- Per-device list of available folders with real on-disk sizes (HFS+ compression aware, so the size and the "will free up" estimate match the space actually reclaimed) and status (`real` / `stashed`); entries that
  do not exist on the device are hidden automatically.
- Toggle anything on/off and press **Apply** (confirmation dialog, full-screen HUD with a **progress
  bar** and percentage, result summary, operation **journal**
  `/var/mobile/Library/Preferences/com.stashit.journal.log`). Only the switch itself toggles a row.
- **System partition bar** in the pinned header: shows used space in MB (`Used X MB of Y MB`) and how
  much will be freed by the currently selected items; the bar fills with the used share.
- **Crash safety**: copy → verify → rename → symlink → remove. On the next run the helper automatically
  restores leftovers (`.stashit-moved` / `.stashit-restore`), and auto-returns paths that older builds
  wrongly allowed to stash.
- Copying via `copyfile(COPYFILE_ALL)` with fallback: preserves permissions, owners, xattrs and HFS+
  compression (important on iOS 8+: a plain byte copy loses compression and unstash bloats the rootfs).
- Size **cache** (`/var/mobile/Library/Preferences/com.stashit.sizes`): the list opens instantly; the
  refresh button forces a full recount.
- **Localization** by system language: English (fallback), Russian, German, French, Simplified Chinese.
- **Two looks**: native skeuomorphic grouped style on iOS 5–6 and stock flat iOS 7+ style on iOS 7+.
  The binary is linked against the 8.1 SDK with deployment target 5.0, so the same `.deb` gets the
  modern UIKit appearance on 7+ and runs on 5/6.
- **Native iPad support**: `UIDeviceFamily` 1+2, iPad icons (72/76), iPad launch images, portrait and
  landscape — the app runs full-screen instead of the zoomed iPhone-compatibility mode.

## What can be stashed

| Group | Path | iOS |
|---|---|---|
| Media | `/Library/Wallpaper` | 5–9 |
| Media | `/Library/LivePapers` | 6 |
| Media | `/Library/Ringtones` | 5–9 |
| Media | `/System/Library/Fonts/Cache` (iOS 5–6 only; fonts are disabled on iOS 7+) | 5–6 |
| Media | `/System/Library/Audio/UISounds` | 5–9 |
| Languages | `/System/Library/TextInput` | 5–9 |
| Languages | `/System/Library/LinguisticData` | 5–9 |
| Languages | `/Library/Dictionaries` | 5–6 |
| Languages | `/System/Library/Assistant` | 6–9 |
| Languages | `/System/Library/PreinstalledAssets` (voice/accessory assets) | 7–9 |
| System | `/Applications` | 5–9 |
| System | `/usr/share` | 5–9 |

**Never stash** system bundles/plugins (`/System/Library/PreferenceBundles`, `SpringBoardPlugins`,
`WeeAppPlugins`, `AccessibilityBundles`, `ScreenReader`, `SyncBundles`, `BulletinBoardPlugins`,
`SetupAssistantBundles`, `KeyboardLayouts`, …): sandboxed system apps (Preferences, SpringBoard) fail
to load bundles from `/var/stash` — this breaks Wi-Fi/Bluetooth in Settings. Older StashIt builds
offered these; the current helper no longer lists them and auto-restores such stashes on next run.
Fonts are only offered on iOS 5–6 (`/System/Library/Fonts/Cache`): on iOS 9.3.5 moving
`/System/Library/Fonts` broke SpringBoard and Safari/WebKit after a respring (wallpaper-only screen, lost
Wi-Fi/Bluetooth, web pages would not render) and needed a reflash, so fonts are disabled on iOS 7+.
A font stash created by an older build on iOS 7+ is put back automatically: by the package's `postinst`
during the upgrade, by the helper on the next list/refresh (with a progress bar), and by a small
`com.stashit.restore` LaunchDaemon at boot; restoring only requires `/System/Library/Fonts` to be a symlink
into `/var/stash/_.*` (so it also works if the old size cache was deleted).
Also never touch the dyld shared cache, `/usr/lib` (contains `dyld`), `/bin`, `/sbin`, `/usr/bin`,
`/usr/libexec`, untether payloads, `CoreServices`, or kernel extensions.

## Compatibility

- armv7, iOS **5.0+** deployment target; built with the iOS 8.1 SDK (modern look on iOS 7+). The 32-bit
  binary also runs on 64-bit devices while they still support 32-bit apps (e.g. iPad mini 2 on iOS 8.1.1).
- Declared support: iOS **5.0–9.3.6**. Tested on iPod touch 4 (iOS 5.1.1), iPad 2 (iOS 6.1.3),
  iPod touch 5 (iOS 6.1.3, 8.4.1, 9.3.5 — all 9 available items stashed; SpringBoard, Safari and Settings
  work, ~588 MB freed on the system partition), iPad mini 2 (iOS 8.1.1, stashing). iOS 10.3.x is not declared yet.
- No substrate, no PreferenceLoader, no dependencies besides `firmware (>= 5.0)`.

## Build

Built with [meow](https://github.com/sqmrak/meow) (`sqmrak`), a parallel build tool for legacy iOS.

```bash
# once: toolchain, headers and SDKs
meow setup toolchain headers
meow sdk 6.1 8.1
# build the .deb (armv7) into build/
meow build -j 1
```

`meow.toml` targets `armv7`, `min_ios = "5.0"`, `sdk = "8.1"`, frameworks `Foundation UIKit CoreGraphics
QuartzCore`; two products in one package: `StashIt.app` and `stashit-helper` (`/usr/libexec`).
`packaging/postinst` sets `chmod 4755` on the helper. On the Raspberry Pi used for builds, run meow
under `nice`/`ionice` in a memory-capped scope (the Pi also runs a player and a proxy).

## Install

Add the Cydia source **https://deeptypeflow.github.io/repo/** and install **StashIt** (package
`com.stash-it`), or install manually:

```bash
scp com.stash-it_0.1.2_iphoneos-arm.deb root@device:/tmp/
ssh root@device 'dpkg -i /tmp/com.stash-it_0.1.2_iphoneos-arm.deb'
# refresh icon cache as mobile and respring
```

On first launch the helper creates `/var/stash` if it does not exist yet (works through the `/var` →
`/private/var` symlink and through `/var/stash` → `/var/db/stash` on iOS 9). After installing, open
**StashIt**, toggle the folders you want, press **Apply**.

## Project layout

```
meow.toml               build manifest (products, SDK, package)
Info.plist              app bundle info (icons, iPad support, URL scheme stashit://)
src/                    UIKit app (SIRootController, main)
helper/main.c           setuid-root helper: whitelist, stash/unstash, recovery, cache, journal, progress
packaging/postinst      makes the helper setuid root
Resources/              icons, launch images (iPhone + iPad), *lproj/Localizable.strings (en ru de fr zh-Hans)
tools/gen_icons.py      pure-python icon/launch-image generator
screenshots/            UI screenshots (iPhone + iPad)
docs/REPO_SETUP.md      how the GitHub source repo + Cydia repo are published (internal notes)
```

## Credits

- Build tool: [meow](https://github.com/sqmrak/meow) by sqmrak (GPL-3.0; only used as a build tool,
  not linked into StashIt).
- Everything else in this repository: deeptypeflow.

## License

GNU General Public License v3.0 (GPL-3.0-only), see [LICENSE](LICENSE).
Copyright (C) 2026 deeptypeflow.
