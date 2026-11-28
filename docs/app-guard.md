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

- **2C — access log and phone** notifications / unlock through the relay.
- **macOS Endpoint Security**, which needs a Developer ID and Apple's
  entitlement.

## Phase 2A: the App Guard service (Windows)

**Khoá ứng dụng → Khoá chặt hơn → Cài dịch vụ bảo vệ** moves the lock out of
AMC into `amc_app_guard_service.exe`, a LocalSystem auto-start service named
`AmcAppGuard`. Built, unit-tested and smoke-tested in console mode; **not yet
installed on a real machine** — run [the checklist](app-guard-service-checklist.md)
in a VM first.

With the service installed:

- Ending AMC, quitting it or never starting it no longer stops the lock, and
  AMC no longer needs to stay in the tray or ask for the password to quit.
- Settings, the password hash and the failure counter live in
  `%ProgramData%\App Management Center\App Guard` (owner Administrators,
  protected ACL: SYSTEM and Administrators only, so a standard user can
  neither read the hash nor edit the settings). The service keeps the folder
  open so it cannot be renamed away while it runs.
- An app started with "Run as administrator" is frozen too: the service is
  SYSTEM.
- A standard user cannot stop the service (service DACL), and if it dies it
  restarts after 2 s (failure actions, also for an error exit).

### Pieces

```
amc_app_guard_service.exe  (SYSTEM, session 0; windows/app_guard_service)
  ProcessWatcher            the same source as AMC's in-process watcher
                            (packages/amc_app_guard/windows/process_watcher.cpp),
                            watching every session except 0, no window hook
  ETW                       Microsoft-Windows-Kernel-Process process starts wake
                            a scan at once; the 150 ms scan stays as the net
  GuardCore                 holds queue, one prompt per session, 2 min timeout,
                            relock on screen lock (SERVICE_CONTROL_SESSIONCHANGE),
                            unlock time limit, Argon2id check, lockout,
                            tokens, state.json (holds and unlocked processes)
  PipeServer                \\.\pipe\AmcAppGuard, message mode, one JSON
                            request -> one JSON reply
        ▲                               ▲
        │ settings (token)              │ prompt info, unlock, cancel
AMC (AppGuardService, service mode)   app_management_center.exe
  plugin: serviceRequest/serviceState   --app-guard-prompt-standalone
                                        --app-guard-hold=<id>
                                        (started by the service with
                                        WTSQueryUserToken + CreateProcessAsUser,
                                        runs as the person, own process, no
                                        single-instance mutex, only the
                                        App Guard plugin registered)
```

- **Password.** The service hashes and checks it itself with Argon2id at
  `SafeKdfParams.standard` (64 MiB, 3 passes, 1 lane; C++ in `argon2.cpp`,
  pinned to AMC's Dart output for an ASCII and a Vietnamese UTF-8 password).
  No reply ever carries the hash. AMC also keeps its own hash of the same
  password, so it can fall back to guarding in-process with it.
- **Changes are authenticated by the password.** `login` checks the password
  and returns a 128-bit token bound to the calling AMC process (PID and
  creation time), valid 15 minutes from its last use; `configure`,
  `setPassword`, `relock` and `authorizeUninstall` need it. Opening the page
  is the login.
- **Lockout** on the service's monotonic clock (`GetTickCount64`); what is
  left is saved every 5 s and on stop, and restored at start, so neither
  moving the clock nor restarting (or rebooting) ends it early.
- **A killed service** leaves frozen apps suspended; `state.json` lists them
  and the next start (2 s later, failure actions) ends them. Apps already
  unlocked are listed too and stay unlocked.
- **Pipe ACL**: SYSTEM and Administrators full, interactive users read/write
  but not `FILE_CREATE_PIPE_INSTANCE`, network logons denied,
  `PIPE_REJECT_REMOTE_CLIENTS`, and the first instance claims the name
  (`FILE_FLAG_FIRST_PIPE_INSTANCE`). AMC's client refuses to talk unless the
  pipe's server PID is the PID the service control manager reports for
  `AmcAppGuard`, so a program that grabbed the name while the service was
  stopped never sees a password. It connects at identification level only.
- **Own trees.** The prompt is the service's child, so it is never frozen.
  AMC's own children are exempt once AMC says `hello` from the AMC path the
  installer recorded (`service.json`), as in Phase 1.
- **Fallback.** AMC asks the service at start. No answer: AMC guards
  in-process exactly as before (and warns on the page when the service is
  installed but silent).

### Protocol

Ops (`{"op": ...}`): `hello`, `status` (`icons` optional), `login`, `verify`,
`setup` (first password only; with settings), `configure` (token; any of
`enabled`, `apps`, `relockOnScreenLock`, `maxUnlockMinutes`, `trustRules`,
`trustProcesses`), `setPassword` (token, `newPassword`), `unlock` (`holdId`,
`password`), `cancel` (`holdId`), `prompt` (`holdId`), `relock` (token,
`ruleIds`), `authorizeUninstall` (token), `uninstallStatus`. Failures answer
`{"ok": false, "error": code}` with `wrong` (+`triesLeft`, maybe
`lockedForMs`), `locked` (+`lockedForMs`), `auth`, `no_password`,
`has_password`, `too_short`, `not_found`, `bad_request`. AMC turns codes into
Vietnamese text; the service's native code stays ASCII.

### Install, uninstall, reset

- `install_app_guard.ps1` (UAC): self-test, copies the exe to
  `%ProgramFiles%\App Management Center\App Guard` (a SYSTEM service run from
  a user-writable folder would hand out SYSTEM), takes the ProgramData folders
  back (owner, ACL), writes `service.json` with AMC's path, creates the
  service, sets failure actions and the service DACL, starts it.
- `uninstall_app_guard.ps1` (UAC): while the service runs it decides — AMC
  authorises the uninstall for three minutes after the password was typed on
  the page; run by hand the script asks for the password and the service
  checks it (exit 2 when refused). AMC's own `uninstall.ps1` runs it when the
  service exists.
- `install_app_guard.ps1 -ResetPassword` (UAC; the page's "Quên mật khẩu"
  after Windows Hello): stops the service, clears the password and switches
  the guard off (`amc_app_guard_service.exe --reset-password`), starts it.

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

With the App Guard service installed (Windows), ending AMC, editing its
settings and "Run as administrator" no longer get past the lock. What is left:

- An administrator can still stop or delete the service and its folder.
  Turn on "Bắt Windows hỏi mật khẩu khi cần quyền quản trị", or an
  administrator account only has to click "Yes" (or, at UAC level 0, nothing).
- The prompt runs from AMC's per-user install folder, which the signed-in
  user can write. A replaced `app_management_center.exe` gets no rights from
  the service and cannot unlock anything without the password, but it could
  show a fake prompt to collect the password the next time the owner types it.
- Processes AMC itself starts are exempt (as in Phase 1), so a link AMC opens
  starts a locked browser unfrozen if the browser was not already running.
- An unlock is per app across all sessions, not per signed-in user.

macOS still needs an Endpoint Security extension, which needs a Developer ID
and Apple's entitlement.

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

Phase 2A (2026-11-28), without installing anything:

- `flutter test test/app_guard_service_client_test.dart` — the pipe client,
  Vietnamese messages, service mode vs. in-process fallback, install and
  uninstall switch-over, password reset, the standalone prompt, and the
  Argon2id vectors the C++ side is pinned to.
- `amc_app_guard_service.exe --self-test` — RFC 9106 vector, AMC's vectors
  (including the 64 MiB one), JSON, lockout schedule.
- `powershell -File windows\app_guard_service\smoke_console.ps1 [-Build Release]`
  — runs the service with `--console` (current user, own pipe, throwaway
  data folder, 8 s prompt timeout) against `charmap.exe`: 33 checks covering
  freeze, the standalone prompt starting, rendering and asking the service,
  wrong/right password, let-through, relock after close, cancel, closing the
  prompt, timeout, relock of an open app, a killed service ending its frozen
  app on restart, and a lockout surviving a restart. Passed in Debug and
  Release. It does not type into the prompt (see the checklist).
- The Phase 1 native smoke (in-process fallback, same `ProcessWatcher`
  source) still passes.
- Console mode cannot show: ETW (needs SYSTEM or an elevated token), other
  sessions, the SYSTEM-only ACLs, the service DACL and failure actions. The
  [installed-service checklist](app-guard-service-checklist.md) covers those.

Verified on Windows 11 (2026-11-27): native smoke passed against
`charmap.exe` (frozen in ~150 ms), and the prompt end-to-end passed (wrong
password shows the error, right password releases the app). The macOS code
has not been compiled or run yet.
