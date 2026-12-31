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

- ~~**2C — access log and phone** notifications / unlock through the relay.~~
  Done: see [Phase 2C](#phase-2c-access-log-phone-alerts-and-unlock-from-the-phone).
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

## Phase 2C: access log, phone alerts and unlock from the phone

Built and tested without a phone or a deploy (2026-12-02). **Needs the relay
change deployed first** (`serverless/notifications`, see *Relay* below) and a
run on a real phone (see *Manual test on a real phone*).

### What the person sees

- **Desktop, Khoá ứng dụng page:** two new sections. *Điện thoại* sets when
  phones are told (off; after N wrong passwords in a row, default 3, then on
  every wrong one after that; or every time a locked app is opened) and lists
  the trusted phones. *Nhật ký truy cập* shows the newest 30 entries.
- **Phone (Management Remote), new tab "Khoá app":** turn it on for this
  phone, compare a safety code, then see the frozen apps waiting on the
  desktop with **Mở khoá** / **Đóng ứng dụng**, and the last 20 log lines.
  Alerts buzz on their own channel ("Cảnh báo Khoá ứng dụng") with a fixed
  text that names neither the app nor the machine; the details are in the
  app.

### The access log

One entry per outcome: `held` (a locked app was frozen; `relock` when it was
frozen again while open), `unlocked`, `wrong` (with the count in a row),
`blocked` (typed during a lockout), `timedOut`, `cancelled` (Cancel or the
prompt closed), `phoneApproved`, `phoneDenied` (with the phone's name).
Password checks on the AMC page are logged too, as `source: settings`.
Never the typed text. The newest 200 are kept, numbered so a reader can ask
for "everything after n".

- With the service installed, **the service writes it**:
  `%ProgramData%\App Management Center\App Guard\log.json` (SYSTEM and
  Administrators only), read through the new `log` pipe op.
- Without it, AMC writes `app_guard_log.json` beside `app_guard.json`.

### Pairing a phone (keys and the safety code)

The phone makes two keys and keeps the private halves in its secure storage:
an **ECDSA P-256** key that signs its answers, and an **X25519** key the
desktop seals to. It publishes the public halves to the relay
(`POST /api/mobile/app-guard`). The desktop has its own X25519 key (in the
person's secure storage) and puts the public half in its heartbeat.

The relay carries all three keys, so it could swap any of them. Both screens
therefore show a **safety code**: the first 8 bytes of
SHA-256(`amc-app-guard-pair-v1` ‖ desktop key ‖ phone signing key ‖ phone
box key) as `XXXX-XXXX-XXXX-XXXX`. The owner trusts the phone on the
desktop page (the page is behind the App Guard password) only when the codes
match, and confirms the desktop on the phone the same way. A desktop key that
changes later sends the phone back to that confirmation.

With the service installed, the trusted phones live **in the service's
config** (set by `configure`, which needs the password's token). AMC's own
file is the person's to edit, so a key written there cannot open anything.
The service refuses a phone whose key id does not match its key.

### Alerts

AMC reads new log entries every 3 seconds (`log` over the pipe, or its own
log), keeps the ones the alert setting wants, seals each for each trusted
phone and hands them to the relay (`POST /api/app-guard-alerts`), which sends
an alert to phones with a registered push transport. The current AMC Remote
Android build shows alerts in the app. The first read after a start or after
the lock moves between AMC and the service only notes where the log
is, and entries older than 15 minutes are never sent, so history does not turn
into a burst of alerts. At most five entries go out per round.

Sealing: AES-256-GCM under a key from HKDF-SHA256 over two X25519 agreements,
an ephemeral key with the phone's (secrecy) and the desktop's long-term key
with the phone's (the phone knows the desktop wrote it). The associated data
binds each envelope to its kind (`state` or `alert`), the desktop id and the
phone's device id.

### Unlock from the phone

Whoever holds the frozen app — the service, or AMC without it — issues a
**challenge** for it: 32 random bytes, alive 5 minutes on a monotonic clock.
A new one is issued 2 minutes before the current one ends and the previous
one is still accepted until its own end. Each heartbeat carries the frozen
apps with their current challenge, sealed for each trusted phone.

The phone asks for its biometrics or screen lock (**every time** for Mở khoá,
through `AppLockService.confirmUnconditionally`, because the answer stands in
for the App Guard password; Đóng ứng dụng follows the app-lock setting,
`confirmSensitiveAction`), then signs

```
amc-app-guard-decision-v1
<approve|deny>
<holdId>
<challenge>
<exp, Unix ms, 60 s ahead>
<keyId: hex of the first 8 bytes of SHA-256(signing key)>
```

and sends it as an `appGuard` command on the control lane. The hold's owner
refuses it, in this order, unless:

1. the key id is a trusted phone's (`key`),
2. `exp` is in the future and no more than 2 minutes ahead (`expired`),
3. the hold is still waiting (`not_found`),
4. the challenge is the hold's current or still-live previous one
   (`challenge`),
5. the signature verifies (`signature`) — checked before anything is spent,
   so a forged answer cannot use up a real challenge.

An accepted answer ends the hold and both of its challenges with it, so the
same answer never works twice. The service verifies with Windows' CNG
(`BCryptVerifySignature`); AMC with pointycastle. AMC also refuses a trusted
key arriving from a different relay device than the one it belongs to.
An approval counts as an unlock (unlock time limit, relock on screen lock);
it does not reset the wrong-password count.

### Protocol additions (pipe)

- `log` (`after`, `limit`) → `entries` (oldest first), `last`. No token.
- `phoneDecision` (`decision`, `holdId`, `challenge`, `exp`, `keyId`,
  `signature`) → `ok`, or `key` / `expired` / `not_found` / `challenge` /
  `signature` / `bad_request`. No token: the signature is the authority.
- `configure` takes `phones`, `alertMode` (`off`/`failures`/`every`) and
  `alertAfter` (1–20).
- `status` adds `challenge`, `challengeExpiresInMs` and `heldForMs` per
  frozen app, and `phones`, `alertMode`, `alertAfter`, `logLast`.

### Relay

A separate repository (`serverless/notifications`); **deploy it before**
the app changes are used (`npx wrangler deploy`). No schema change: devices
are JSON documents.

- `POST /api/mobile/app-guard` (phone): the two public keys and an optional push token
  for alerts; empty keys withdraw them.
- `GET /api/devices` (desktop) now shows `appGuard: {signPublicKey,
  boxPublicKey, push}`; never the token.
- `POST /api/app-guard-alerts` (desktop): `{alerts: [{deviceId, envelope,
  tag}]}`, at most 40. The relay protocol still supports registered
  transports for older clients.
- Command type `appGuard` (control lane, needs the device's `run` scope and a
  target desktop): payload checked for shape only.

With an old relay, publishing keys, listing phones and sending alerts fail
with an error on the page or the phone (the old Worker has no such route), and
`appGuard` commands are refused as an unknown type; nothing else changes. An old app with the new
relay is unaffected.

### Limits

- Alerts and phone answers go through AMC: it holds the relay link. With AMC
  ended (possible without the service; with the service, it no longer
  unlocks anything) no alert goes out and no phone answer arrives. The lock
  itself still holds.
- Remote control must be on (Cài đặt → Điều khiển) and the phone paired: the
  heartbeat is what carries the state.
- Someone signed in as the owner can read the desktop's X25519 key and send
  the phone false alerts or a false list of frozen apps. They cannot make an
  approval work: that needs a challenge the lock issued and the phone's key.
- Clocks: a phone whose clock is more than a minute off has its answers
  refused as expired; the message says to check the phone's time.
- macOS: the page and the in-process path work the same; not run on a Mac.

### Testing (Phase 2C)

- `flutter test test/app_guard_remote_test.dart` (26): the log (numbering,
  capacity, survives a restart, every outcome, no password in the file), the
  alert threshold and modes (history skipped, the third wrong password, old
  entries dropped), answers from the phone (approve once, replay, late, too
  far ahead, bound to the hold and its challenge, forged key, removed phone,
  challenge rotation, deny), service mode (answers passed to the service,
  log, phones and alert settings from it), the crypto (a signature checked
  against Node and the service, sealing, the safety code), and desktop and
  phone end to end through an in-memory relay (pairing, open an app, replay
  and another device's command refused, alerts that open on the phone, a
  changed desktop key), plus the page sections.
- `flutter test test/mobile_app_guard_tab_test.dart` (6): the phone tab —
  turning it on, the code, confirming the desktop, Mở khoá with the phone
  lock, refused lock sends nothing, Đóng ứng dụng, the desktop's refusal, a
  changed desktop key.
- `amc_app_guard_service.exe --self-test` also verifies a signature made by
  the Dart code (and refuses it altered).
- `smoke_console.ps1` adds 20 checks (53 in all, passed in Debug and
  Release) against `charmap.exe`:
  the log's entries and file, trusting a phone key, and answers signed in
  PowerShell through CNG — approve, replay, late, too far ahead, forged,
  untrusted key, signed for another hold, a challenge never issued, deny.
- Relay: `npx jest` in `serverless/notifications` (66, 7 new), and the
  Worker run locally (`wrangler dev --local`, its own D1 state): pairing,
  publishing and withdrawing keys, the device listing without the token, an
  `appGuard` answer reaching the control lane and not the release lane, and
  the alert route's auth — 12 checks, all passed. Not yet run deployed.

### Manual test on a real phone

Use `charmap.exe` as the locked app (never Chrome or Zalo: the test opens,
freezes and ends it). Desktop and phone on any networks.

1. Deploy the relay. Install the new AMC on Windows and the new APK on the
   phone. Remote control on, phone paired (Cài đặt → Điều khiển).
2. Desktop: Khoá ứng dụng → add Character Map, switch on.
3. Phone: tab **Khoá app** → *Bật trên điện thoại này* (allow notifications).
   It shows "Chờ máy tính tin cậy" and a code.
4. Desktop: *Thêm điện thoại* → the phone is listed with a code. Same code
   as the phone → *Mã khớp, tin cậy*. Phone: *Mã khớp với máy tính*.
5. Open Character Map on the desktop. Within ~10 s the phone lists it under
   *Đang chờ mở khoá*. Tap *Mở khoá* → fingerprint/face → Character Map
   comes alive and its prompt closes; the log on both shows "Mở khoá từ …".
6. Open it again, tap *Đóng ứng dụng* → it is ended; logged.
7. Open it again and type a wrong password three times. The phone buzzes
   once per wrong password from the third, on "Cảnh báo Khoá ứng dụng",
   with text that names no app. Tap it: the tab shows the entries.
8. Set *Báo cho điện thoại* to *Mỗi lần mở*, close the phone app, open
   Character Map: a buzz arrives while the app is closed.
9. Refusals: cancel the biometric prompt → nothing is sent. Late answer:
   unplug the desktop from the network, open Character Map, tap *Mở khoá* on
   the phone (it gives up after ~25 s), wait 70 s, reconnect: the desktop's
   system log shows the queued answer refused as expired and Character Map
   stays frozen until its own 2-minute timeout ends it.
10. With the service installed (VM, see the checklist): repeat 5–7, and also
    with AMC ended — the lock holds, alerts stop, answers are not delivered.
11. Desktop: remove the phone → its next *Mở khoá* is refused.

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
