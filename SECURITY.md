# Security

Crateloft has Full Disk Access and can run a root helper. This file lists what each part is allowed to do.

## The app

The app runs as you. It reads app bundles and the files apps keep in `~/Library`, packs them into archives, and moves things to the Trash. It never opens your documents. It has no network code, no analytics and no account.

## The privileged helper

Apps installed for all users belong to root, so moving them needs an administrator. By default Crateloft asks for your password each time, through AppleScript's `with administrator privileges`. You can turn on the helper in Settings › Admin access instead. macOS asks you to approve it once in System Settings › General › Login Items.

The helper is a launchd daemon registered through `SMAppService`. It lives inside the app bundle at `Contents/MacOS/CrateloftHelper`. It accepts one XPC call: a JSON list of steps. Each step is one of:

| Step | What it does |
|---|---|
| `move` | Moves a file or folder |
| `remove` | Deletes a file or folder |
| `own` | Changes the owner to `uid:gid` |
| `stopJob` / `startJob` | Runs `launchctl bootout` or `bootstrap` for a launch agent or daemon plist |

Before it runs anything, the helper checks three things.

The caller has to be signed with the identifier `io.github.wingedpanther.crateloft` by the same Apple team that signed the helper. The app checks the helper's signature the same way. A build without a team, such as an ad hoc one, has no working helper and falls back to the password prompt.

Every path in every step has to sit inside `/Applications/`, `/Library/LaunchAgents/`, `/Library/LaunchDaemons/`, `/Library/PrivilegedHelperTools/`, `/Library/Application Support/`, `/Library/Preferences/`, `/Library/Caches/`, `/Library/Logs/`, `/Volumes/` or the calling user's own home folder. `HelperPolicy` never allows those folders themselves. It refuses paths with a `.` or `..` component or a `//`, owners that aren't a numeric `uid:gid`, and job steps whose plist isn't in `/Library/LaunchAgents` or `/Library/LaunchDaemons`.

For launch agents, the helper takes the user from the XPC connection and ignores any user named in the request.

If any step fails a check, the whole request is refused and nothing runs. The checks live in `Sources/CrateloftKit/Admin.swift` and are covered by tests in `Tests/CrateloftKitTests/EngineTests.swift`.

## Reporting a problem

Please report vulnerabilities privately through GitHub: on the repository's Security tab, choose "Report a vulnerability". Don't open a public issue for them.
