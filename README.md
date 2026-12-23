# Crateloft

A Mac app that puts big apps away and brings them back the way they were.

Website and browser demo: https://wingedpanther.github.io/crateloft/

Offload packs an app, its settings and its data into one encrypted archive. The archive lives on your Mac or an external drive. Crateloft reads it back and checks every file's SHA-256 before it removes anything. Restore puts every file back where it was. Uninstall sends the app and the files it left around to the Trash, and Put back undoes it.

[Try the demo in your browser](https://wingedpanther.github.io/crateloft/demo/) with sample apps. It doesn't touch your computer.

## What it leaves alone

Crateloft never touches Documents, Desktop, Downloads, iCloud Drive or anything under `/System`. A folder that might belong to more than one app starts unticked in the review sheet. Keychain items stay in the Keychain, so on the same Mac most apps are still signed in after a restore.

## Requirements

- macOS 14 or later.
- Full Disk Access, so Crateloft can see the data folders other apps keep in `~/Library`. Without it, Crateloft still runs and lists the files it couldn't see.
- App Management, which macOS asks for the first time Crateloft moves an app.

## Download

Download [Crateloft.zip](https://github.com/wingedpanther/crateloft/releases/latest/download/Crateloft.zip), the newest build. Older versions are on [Releases](https://github.com/wingedpanther/crateloft/releases). Version 0.1.0 is a preview and isn't notarized yet, so macOS blocks it the first time you open it:

- macOS 15 or later: open Crateloft and click Done. Then go to System Settings › Privacy & Security and click Open Anyway.
- macOS 14: Control-click Crateloft in Finder and choose Open.

This build can't use the privileged helper, which needs a signed build, so it asks for your password when it moves apps installed for all users.

Pushing a `v*` tag runs `.github/workflows/release.yml`, which builds the universal zip and attaches it to the release as `Crateloft-<version>.zip` and `Crateloft.zip`.

## Build from source

You need Xcode 16 or later. Build output goes to `$TMPDIR`.

```bash
swift test
scripts/bundle.sh           # builds Crateloft.app into $TMPDIR/crateloft-out
scripts/bundle.sh --open    # builds, quits a running Crateloft and opens the new one
```

`bundle.sh` signs with the first Apple Development identity in your Keychain. As long as you sign with the same identity, macOS keeps your Full Disk Access grant between builds. `CRATELOFT_SIGN="Developer ID Application: …"` picks another identity, and `CRATELOFT_SIGN=-` signs ad hoc. An ad hoc build has no privileged helper, so it asks for your password whenever it moves a system-owned app.

## How it's laid out

| Target | What it does |
|---|---|
| `CrateloftKit` | Scanning apps, finding their files, archiving (AppleArchive, AEA encryption, LZFSE), restoring, Trash and Put back, the library of offloaded apps |
| `Crateloft` | The SwiftUI app |
| `CrateloftHelper` | The optional privileged helper. See [SECURITY.md](SECURITY.md) |
| `CrateloftKitTests` | Swift Testing suites, including full offload and restore round trips in temporary folders |

`docs/spec.md` is the product spec. `design/site/` holds the website: the landing page, the browser demo and the launch animation.

## The recovery key

Archives are encrypted with a key kept in your login Keychain. Crateloft shows a recovery key once, during setup. On the Mac that made an archive you never need it. On another Mac, or after a Keychain reset, an archive can't be opened without it.

## Support

Crateloft is free. If it saved you some space, you can [buy me a coffee](https://buymeacoffee.com/wingedpanther).

## Licence

GNU General Public License v3.0. See [LICENSE](LICENSE).
