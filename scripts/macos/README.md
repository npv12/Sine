# macOS packages

Download both installers and their checksums from the [macOS installers 2026.12.1 release](https://github.com/npv12/Sine/releases/tag/macos-2026.12.1).

Two offline packages support Apple Silicon and Intel Macs:

- **Sine Reinstall:** restores the two bootloader files inside `/Applications/Zen.app`, replaces the profile's Sine engine and bootloader, and preserves installed mods. Run it again after Homebrew replaces Zen.
- **Nebula Update:** updates an existing `chrome/sine-mods/Nebula` installation. It preserves `nebula/config.css`, custom `userChrome.css`, other files not supplied by the theme, and custom `userContent.css` after removing Nebula's old content import.

Quit Zen before opening either package. Install on the startup disk while logged into the account you use for Zen. Sine supports a Zen app owned by that account, as with Homebrew; app and profile changes run as that user, not root. Root-owned or otherwise non-user-writable Zen apps are not supported. The installers use the sole distinct default profile in that account's `~/Library/Application Support/zen/installs.ini`. They refuse ambiguous defaults rather than updating multiple profiles. Profile components, backups, and startup caches must be on the same filesystem so directory swaps cannot become partial cross-volume copies.

The Sine package manages `sine.engine.auto-update=false`. The Nebula package manages `browser.tabs.allow_transparent_browser=false`, keeping browser sidebar glass but making ordinary pages opaque. These preferences are in labeled blocks at the end of `user.js`; other preferences are unchanged. Nebula's metadata links point at the personal fork, and its own updates are disabled with `no-updates=true`. Its store trust marker is retained because Sine requires it to load the theme's JavaScript without enabling unsafe scripts globally. Other mods' update settings are unchanged.

Do not re-enable Nebula's update toggle: its store trust marker also makes Sine look up upstream marketplace updates. Use the Nebula package to update this fork instead.

Sine's engine-update URLs point at `npv12/Sine`, not upstream. The packages do not create engine-update releases. Keep automatic updates disabled and use the packages until a fork-owned release pipeline is set up.

## Build

Run on macOS with Python 3.9 or newer and Apple's `pkgbuild` and `productbuild`. Neither package requires Python or Homebrew when installed.

```sh
python3 scripts/macos/build.py sine \
  --source . --output /path/to/output --version 2026.12.1

python3 scripts/macos/build.py nebula \
  --source /path/to/Zen-Nebula --output /path/to/output --version 2026.12.1
```

The Sine build downloads official bootloader `v0.1.4` archives and verifies their pinned SHA-256 digests. For an offline build, supply `--bootloader-dir /path/to/archives` containing `program.zip` and `profile.zip`.

Commit the payload and packaging source before building. Both are exported with `git archive` from their respective `HEAD` commits; ignored and uncommitted files are not shipped. Archived source symlinks are rejected before any input is copied. The running builder must match its archived committed copy. Each package includes source provenance and a payload checksum manifest. A `.pkg.sha256` file is written next to each package. `source.json` records both the payload and installer commits.

Nebula preserves unknown local files using BSD tar's no-overwrite extraction, so even legacy filename case differences cannot replace package files. Every managed file is byte-checked before intentional custom CSS is restored. Managed parent directories cannot be symlinks. Custom CSS files can be symlinks; their contents are captured before the old theme moves.

The packaging implementation is shared here so the two installers do not duplicate profile discovery, backup, and permission handling.

## Signing

The packages are unsigned and not notarized. macOS may require explicit approval in System Settings before opening a downloaded package. The installer does not remove quarantine flags, disable Gatekeeper, or re-sign Zen.

Like the official Sine installer, adding autoconfig files invalidates Zen's resource seal. Open a newly installed Homebrew copy of Zen successfully once, then quit it before reinstalling Sine. This is not a guarantee that every macOS security configuration permits the modified app to launch.

Browser/runtime tests were not run. Building and inspecting a package does not verify installation or browser launch.

## Backups and recovery

Every install creates a private directory under `~/Library/Application Support/ZenForkBackups`. Sine backups contain the previous `JS` and `utils` directories; Nebula backups contain the previous `Nebula` directory and `chrome/sine-mods/mods.json`. Both include the previous `user.js` if it existed, source metadata, and any moved startup caches.

Quit Zen before restoring. Move the newly installed component directory aside, then move the matching backed-up directory into its original location:

- `JS` and `utils`: the profile's `chrome` directory.
- `Nebula`: the profile's `chrome/sine-mods` directory.
- `chrome/sine-mods/mods.json`: the same relative path below the profile.
- `user.js`: the profile root. If no previous `user.js` existed, remove only the labeled installer block instead of replacing the file.

Sine's application-file backups are `sine-app.*` directories under the same `~/Library/Application Support/ZenForkBackups` location. They contain only the prior `config.js` and `defaults/pref/config-prefs.js` when present. The installer log records the exact backup path.

After restoring `user.js`, use `about:config` to restore or reset `sine.engine.auto-update` and `browser.tabs.allow_transparent_browser` as appropriate. Removing the installer blocks from `user.js` alone does not undo values that Zen has already persisted to `prefs.js`.

To undo the app modification entirely, reinstall Zen through Homebrew. This replaces the app bundle, not your browser profile. Do not restore the profile's old upstream update flags unless you intend to return to upstream Sine/Nebula.

On an installation error, scripts attempt to restore replaced component directories and preferences. Backups are retained even when a rollback encounters a filesystem error. Inspect `/var/log/install.log` for details.
