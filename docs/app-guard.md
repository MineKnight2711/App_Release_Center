# App Guard (Khoá ứng dụng)

App Guard makes chosen apps on this computer — Chrome, Zalo, Telegram, any
`.exe` on Windows or `.app` on macOS — ask for a password before they can be
used. It lives in AMC: **Thêm thao tác → Khoá ứng dụng**, or the command
palette ("khoa app").

## What the person sees

1. They open a locked app. It starts, and within ~150 ms it is frozen: every
   thread suspended, nothing it does reaches the screen or the network.
2. A small, always-on-top prompt appears on the monitor they are using, with
   the app's icon and name, and the keyboard already in the password field.
3. The right password lets the app run on from where it was frozen. Cancel,
   closing the prompt, or no answer within two minutes ends the app.
4. The app stays unlocked until its **last** process exits. Opening it again
   while it is still open is let through; the next launch after it closes
   asks again.

Five wrong passwords in a row start a 30 s wait, doubling to a 15 minute
ceiling. The count is stored, so restarting AMC does not reset it. A
forgotten password is reset after Windows Hello (PIN, face, fingerprint or
the account password) or Touch ID / the Mac login password; there is no
other way back in.

While App Guard is on, AMC keeps running in the tray when its window closes,
is set to start at sign-in, and asks for the password before it quits from
the tray, the menu bar or Cmd+Q. A system shutdown or log-out never waits on
that prompt.

## Phase 2 (tighter lock)

Done:

- **Ask for the Windows password for admin rights.** A switch on the page
  sets UAC's `ConsentPromptBehaviorAdmin` to 1 (credentials on the secure
  desktop) through one UAC prompt; turning it off sets Windows' default, 5.
  Without it an administrator account only clicks "Yes" — or, at 0, is not
  asked at all — and administrator rights end any lock.
- **Clock-proof lockout.** A lockout is measured from the later of now and
  the latest time any check has seen, and within one AMC run also on a
  monotonic clock, so moving the clock back or forward does not end it.
- **Relock on screen lock** (opt-in) and **unlock time limit** (15, 30, 60,
  120 minutes or until the app closes). Both freeze an app that is already
  open; such a hold never times out into killing the app, and no prompt
  times out while the screen is locked.
- **Lock every browser** in one click (Chrome, Edge, Firefox, Brave, Opera,
  Vivaldi, Internet Explorer, Cốc Cốc, Yandex; Safari and the rest by bundle
  id on macOS).
- **macOS watchdog.** While App Guard is on, a LaunchAgent replaces the login
  item: it starts AMC at login and again after a kill; a clean quit stays
  quit. Not yet run on a Mac.

Not done yet (see the Phase 2 plan in the conversation that built this):

- **2A — SYSTEM service on Windows** with ETW process events, settings in
  ProgramData that a standard user cannot write, a named pipe for AMC, and a
  prompt started in the user's session. Needs UAC to install and should be
  tested in a VM first.
- **2C — access log and phone** notifications / unlock through the relay.
- **macOS Endpoint Security**, which needs a Developer ID and Apple's
  entitlement.

## How it works

```
native watcher (packages/amc_app_guard)          Dart (lib/app/modules/app_guard)
  Windows: NtQuerySystemInformation every 150 ms    AppGuardService
           + SetWinEventHook on window creation       rules, password, queue of holds
           NtSuspendProcess / NtResumeProcess         one prompt at a time, timeout
  macOS:   NSWorkspace.runningApplications KVO       AppGuardStore (app_guard.json)
           SIGSTOP / SIGCONT
        ── held / holdEnded / relocked / unprotected ──▶
        ◀── configure / release / kill / status ───────
prompt host (amc/app_guard_prompt)
  Windows: second Flutter engine opened by the runner (--app-guard-prompt)
  macOS:   native NSPanel inside the plugin
```

- **Matching.** Windows matches the file name, or the version resource's
  `OriginalFilename` *and* `ProductName` together, so renaming a copy of the
  `.exe` does not get past the lock (the product name keeps a generic
  `electron.exe` original from matching every Electron app). macOS matches the
  bundle identifier.
- **Identity.** A process is its PID *and* its creation time; Windows reuses
  PIDs within seconds.
- **Trees.** Children of a frozen process join its hold, whatever their name.
  AMC's own children (git, PowerShell, Flutter) are never frozen. Windows
  shell, sign-in and AMC itself cannot be locked.
- **Filtering stays native.** Only a match crosses the channel, so the watcher
  never wakes the Flutter UI (see the 240 Hz iGPU note in project memory).
- **Password.** Argon2id with the Safe's cost (`SafeKdfParams.standard`), off
  the UI isolate. Only the hash is stored.
- **Turning it on, or adding an app, is an unlocked moment:** copies already
  running are left running. An AMC restart freezes everything locked except
  the exact processes that were unlocked when AMC last quit cleanly.

## Limits (said in the UI too)

App Guard stops someone using an unlocked, signed-in computer. It does not
stop someone who knows the machine:

- AMC can be ended from Task Manager / Activity Monitor, which stops the
  guard until AMC runs again.
- An administrator can always get around it, and can delete
  `app_guard.json`.
- On Windows an app running as administrator cannot be frozen by a
  non-elevated AMC; the page reports each such launch.
- Microsoft Store (packaged) apps and the macOS helper processes of a frozen
  app are not covered separately.

Stronger versions need a SYSTEM service with ETW on Windows (installed with
UAC like the remote unlock provider) and an Endpoint Security extension on
macOS, which needs a Developer ID and Apple's entitlement.

## Testing

- `flutter test test/app_guard_service_test.dart` — rules, password and
  lockout, prompt queue, timeout, hand-off, the prompt window and the page.
- Native smoke (Windows, real watcher):
  `app_management_center.exe --app-guard-smoke-report=<file>`
  `[--app-guard-smoke-target=<exe>] [--app-guard-smoke-hold-seconds=N]`.
  It launches the target through the shell, checks it is frozen, released,
  let through a second time, relocked after closing, killed, and that AMC's
  own child is left alone. **It force-closes every copy of the target**, so
  only point it at an app that is not in use. Default target: `charmap.exe`.
- Prompt end-to-end: `--app-guard-e2e-report=<file>` runs the real service,
  runner prompt and a throwaway store; a driver types into the prompt window.

Phase 2 on Windows 11 (2026-11-27): the native smoke also freezes an open,
unlocked app with `relock` and releases it again, and passed.

Verified on Windows 11 (2026-11-27): native smoke passed against
`charmap.exe` (frozen in ~150 ms), and the prompt end-to-end passed (wrong
password shows the error, right password releases the app). The macOS code
has not been compiled or run yet.
