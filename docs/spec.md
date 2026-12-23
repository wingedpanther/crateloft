# Crateloft: spec v0.1

Personal project, 22 December 2026. Renamed from Tuck on 23 December 2026.

Crateloft is a Mac app for getting rid of apps in bulk. Tick several apps, then choose one of two things:

- Uninstall: the apps and every file they left around the Mac go to the Trash. Put back restores all of it while it's still there.
- Offload: each app and all its data are packed into an encrypted archive that only Crateloft can open. The app disappears from the Mac: Applications, Launchpad, Spotlight, the Dock, login items. Restore puts every file back where it was, so the app opens as you left it.

Bulk install and shareable app kits are planned for v2. They are not part of this spec.

## Who it's for

People with a Mac full of apps they rarely open, who want space back or a tidier Launchpad without losing anything. Also people who want an app off the Mac for a while (a game, a work tool, a client's software) and back later, exactly as it was.

## What already exists

| Tool | What it does | Where it falls short for this idea |
|---|---|---|
| Pearcleaner | Free bulk uninstaller, now also an updater and Homebrew manager | No offload, no restore after uninstall |
| App Cleaner & Uninstaller (Nektony) | Paid bulk uninstaller, $34.95 once | No offload |
| CleanMyMac | Uninstaller inside a large subscription suite | No offload |
| CloudRoomy | Offloads the app bundle to its own cloud, leaves a stub in Applications. From $7.99/month. macOS 26.2+, Apple silicon | Data stays on the Mac, needs internet to restore, app stays visible as a stub |
| Disklessly | Offloads app bundles as DMGs to iCloud, NAS or WebDAV, leaves a stub. Free for 2 apps | Data stays on the Mac, stub stays visible |
| Offload (Aqib Javed) | Moves apps and their data to an external drive and links them back. $9.99 once | Nothing is hidden or archived; the drive must be plugged in |
| Deep App Uninstaller | Uninstalls one app, writes a backup ZIP first. $19 | One app at a time, no encryption, manual restore |

None of them packs the app and its data together, hides it completely and restores it in one click. None pairs that with a bulk uninstaller.

## v1 scope

### 1. The app list

One window, one list of every app in `/Applications`, `~/Applications` and their subfolders.

Each row shows:
- icon, name, version
- size on disk, including its data (computed in the background)
- last opened, from Spotlight's `kMDItemLastUsedDate`
- where it came from: App Store (has `_MASReceipt`), Homebrew (in the Caskroom), installer package (has a `pkgutil` receipt), or direct download
- badges: runs in the background (has launch agents or a login item), has a system extension or privileged helper, currently running

Filters, as chips above the list: All, Unused 90 days, Largest, Runs in background, App Store, Homebrew. Search by name. Sort by name, size or last opened.

Apple's own apps are shown greyed out and can't be selected. macOS protects them.

The bottom bar appears once something is ticked: "3 apps · 4.2 GB", with **Offload** and **Uninstall** buttons.

A suggestion banner sits above the list when it applies, for example "23 apps unused for 90 days, 14 GB". One click ticks them all.

### 2. Finding an app's files

One engine serves uninstall and offload alike. For each app it finds files in:

- `~/Library/Application Support`, `Caches`, `Containers`, `Group Containers`, `Preferences`, `Saved Application State`, `HTTPStorages`, `WebKit`, `Logs`, `Cookies`
- `~/Library/LaunchAgents`, `/Library/LaunchAgents`, `/Library/LaunchDaemons`, `/Library/PrivilegedHelperTools`
- `/Library/Application Support`, `/Library/Preferences`
- files listed in the app's installer receipt, for `.pkg` installs

Matching, from strongest to weakest:
1. exact bundle ID, or bundle ID prefix for helpers (`com.vendor.app.helper`)
2. the app's Team ID, for group containers and helpers
3. app name or vendor name in a folder name

Levels 1 and 2 are ticked by default. Level 3 is shown as "Might belong to this app" and is unticked.

Rules the engine never breaks:
- Never touch `~/Documents`, `~/Desktop`, `~/Downloads`, iCloud Drive or anything under `/System`.
- Never remove a folder another installed app also matches. Shared vendor folders (Adobe, Microsoft) stay.
- Never delete outright. Uninstall moves to the Trash; offload removes only after the archive is written and verified.

### 3. Review sheet

Before anything moves, a sheet lists each app with its files grouped by kind (app, settings, data, caches, background items) and their sizes. Each group can be unticked.

Warnings appear in the sheet, not after the fact:
- Has its own uninstaller (VPNs, antivirus, Adobe, Microsoft, anything with a system extension): Crateloft offers to run the vendor's uninstaller instead.
- Can't be offloaded: apps with system extensions, network extensions, kernel extensions or privileged helpers. Crateloft can uninstall them but won't pack them, and says why.
- Running: Crateloft will quit it first. If it doesn't quit in 10 seconds, Crateloft asks before forcing it.

### 4. Uninstall

1. Quit the selected apps.
2. Stop their background items (`launchctl bootout`).
3. Move every ticked file to the Trash.
4. Save a manifest of every original path.

One admin prompt for the whole batch, only when a selected file needs it (anything in `/Library`). Touch ID where the Mac has it.

**Put back** is in the done screen and in a History list. It restores everything from the Trash to its original place and registers the app with macOS again. It works for as long as the files are still in the Trash; after that the history entry says the Trash was emptied.

### 5. Offload

1. Check the app can be offloaded (see review sheet rules).
2. Quit it and stop its background items.
3. Pack the app and all its ticked files into one archive (format below). Caches are left out by default; a setting includes them.
4. Verify the archive: re-read it and compare every file's SHA-256 to the originals.
5. Only then remove the originals. Crateloft deletes them instead of trashing them, because the archive is the copy.
6. Tell macOS the app is gone (LaunchServices unregister), so Spotlight and Launchpad drop it.

Keychain items are left in place. On the same Mac, most sign-ins still work after a restore. The settings screen says plainly that those items stay visible in the Passwords app.

### 6. The Offloaded list

A second view in the sidebar shows every offloaded app: icon, name, version, archive size, date offloaded, and where the archive lives (this Mac or a named drive).

Actions: **Restore**, **Restore to another location**, **Delete forever** (asks twice), and **Show archive in Finder** for moving archives by hand.

If the archive's drive isn't connected, the row says so and Restore waits for it.

### 7. Restore

1. Decrypt and check the archive's checksums.
2. If a newer copy of the app is now installed, ask: keep the installed one, or replace it with the offloaded one.
3. Put every file back at its original path, with original permissions, dates and extended attributes.
4. Load preferences through `defaults import`, since macOS caches preferences in memory and a copied file can be ignored.
5. Register the app with LaunchServices and reload its launch agents.
6. Delete the archive after a successful restore. A setting keeps archives instead.

### 8. Archive format

One file per app, `<Name> <version>.tuck`:
- Apple Archive (the `AppleArchive` framework, built into macOS 11+), LZFSE compression. It keeps permissions, extended attributes, ACLs and code signatures, which a zip can break.
- Encrypted with Apple Encrypted Archive. The key lives in the Keychain, this device only.
- A JSON manifest inside: bundle ID, Team ID, version, Crateloft version, original path and SHA-256 of every file, macOS version, date.

A **recovery key** is shown once at first offload and can be exported. Without it, archives can't be opened on another Mac or after the Keychain is reset. It's part of the onboarding checklist.

### 9. Where archives live

Default: `~/Library/Application Support/Crateloft/Offloaded.noindex/`. The `.noindex` suffix keeps Spotlight out. Time Machine still backs it up, which is fine because it's encrypted.

Setting: a folder on an external drive. That's the only way offload frees space beyond compression, so the done screen suggests it when the Mac is low on space.

### 10. Permissions and onboarding

- Full Disk Access: needed to read other apps' containers. Onboarding explains why and opens the right System Settings pane.
- App Management: needed to move or delete other apps' bundles.
- Privileged helper (registered with `SMAppService`), approved once in System Settings › Login Items. It does the admin-only work so each batch needs one prompt, not one per file.

Crateloft works without Full Disk Access but tells the user which files it couldn't see.

### 11. Licence and distribution

Free and open source under the GNU GPL v3, decided 23 December 2026. No paid tier and no feature limits. Donations go through Buy Me a Coffee, linked from the app's Settings › About, its Help menu, the README and the landing page.

Downloads come from GitHub Releases, notarized with a Developer ID once that's set up (the Mac App Store sandbox blocks this kind of app).

## Not in v1

- Bulk install and kits (v2).
- Cloud storage for archives.
- Restoring on a different Mac. The archive format allows it, but v1 tests only same-Mac, same-user restore and says so.
- Offloading Apple's apps, apps with system extensions, or apps managed by an MDM profile.
- Exporting Keychain items.

## Motion

### One carrier

The app icon is the thing that moves, in every flow. Ticking an app lifts its icon slightly. On Uninstall the ticked icons peel out of the list one after another and drop into the Trash. On Offload they fly into the Offloaded item in the sidebar, which closes over them. Restore sends the icon back along the same path into the list.

### Timing

| Movement | Duration |
|---|---|
| Presses, checkbox ticks | 90 to 140 ms |
| UI movement (rows closing up, sheets, bars) | 260 to 440 ms |
| Scene changes (list to done screen) | 480 to 750 ms |
| Stagger between related items | 45 to 85 ms |
| Hold on a result ("Freed 14.2 GB") before anything else moves | at least 1.2 s |

### Easing

Arrivals use a quick ease-out, `1 − (1 − u)³`. Large moves of the whole view use smootherstep, `u³(10 − 15u + 6u²)`. Small overshoot is allowed on icons and cards, never on text.

### Rules
- Motion never blocks input. The user can scroll or start another batch while icons are still landing.
- One clock per sequence, so a cancelled or interrupted batch lands in a correct state.
- Reduce Motion swaps flights for short crossfades and keeps every result screen readable.
- Progress for long offloads (large apps take seconds to compress) shows the real bytes processed.

### Showcase

The launch piece is a silent, looping 1080 × 1350 animation of a real flow, built from real screens. It lives in `design/site/launch/`.

## Next: design, then build

1. Agree this spec.
2. Design comps for the app list, review sheet, progress, done screen, Offloaded list and onboarding.
3. An HTML motion prototype of the uninstall, offload and restore flows, using the timing above, to agree the feel before any Swift.
4. Build only after the design is agreed.

Before building the UI, a short technical spike proves the risky parts on a real Mac: offload and restore a sandboxed app with a container, an App Store app, and an app with a launch agent, then check each opens in the same state.

## Open questions

- Keep the archive after restore, or delete it by default?
- Should Uninstall also offer "Offload instead" when an app is large and was used within the last year?
