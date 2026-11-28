# App Guard service (Phase 2A): installed-service test checklist

The console smoke (`windows\app_guard_service\smoke_console.ps1`) covers what
runs without installing anything. This list covers what only the installed
LocalSystem service can show. **Run it in a VM first**, from a snapshot you
can go back to: once the service is installed, ending AMC no longer stops the
lock, and a mistake can freeze apps you need.

Use `charmap.exe` (or another app nobody needs) as the locked app.

## 0. Set up

- [ ] Windows 10 or 11 VM, snapshot taken. One administrator account (the
      owner) and one standard account (the "someone else").
- [ ] Install a Release build of AMC with the normal installer
      (`installer\windows\build_installer.ps1`), or copy
      `build\windows\x64\runner\Release` into the VM.
- [ ] In AMC: Khoá ứng dụng → set a password → add Character Map → switch on.
- [ ] Optional, closer to the owner's machine: set UAC to "elevate without
      prompting" (ConsentPromptBehaviorAdmin = 0) for one pass, and to
      "ask for credentials" (the page's UAC switch) for another.

## 1. Install

- [ ] Khoá chặt hơn → **Cài dịch vụ bảo vệ** → type the password → UAC →
      the page says "Dịch vụ bảo vệ đang chạy".
- [ ] `Get-Service AmcAppGuard` is Running, StartType Automatic.
- [ ] `sc.exe qc AmcAppGuard`: LocalSystem, binary in
      `C:\Program Files\App Management Center\App Guard\amc_app_guard_service.exe`.
- [ ] `sc.exe qfailure AmcAppGuard`: restart / restart / restart;
      `sc.exe qfailureflag AmcAppGuard` is TRUE.
- [ ] `sc.exe sdshow AmcAppGuard`: IU and SU have no RP/WP/DT.
- [ ] `icacls "C:\ProgramData\App Management Center\App Guard"`: owner
      Administrators; only SYSTEM and Administrators listed.
- [ ] `C:\ProgramData\App Management Center\App Guard\service.log` shows
      "process-start events on (ETW)", "listening on \\.\pipe\AmcAppGuard",
      "AMC pid N said hello".
- [ ] A Character Map that was open and unlocked before installing is still
      running and not frozen.

## 2. The lock itself (owner account)

- [ ] Start Character Map: frozen at once (note how fast; ETW should beat
      the 150 ms scan), the prompt appears on the monitor in use, keyboard
      already in the password field.
- [ ] Type a wrong password: the error and the tries left. Type the right
      one: the app runs on from where it was.
- [ ] Start a second copy while one is open: let through. Close every copy,
      start again: asks again.
- [ ] Prompt: Escape → app ended. "Huỷ và đóng app" → ended. Close box (X)
      → ended. No answer for 2 minutes → ended.
- [ ] Five wrong passwords → 30 s wait shown in the prompt; it counts down.
- [ ] Two locked apps started together: one prompt at a time, oldest first.
- [ ] "Khoá lại khi khoá màn hình" on: unlock Character Map, Win+L, sign
      back in: it is frozen and asks; it is never ended while waiting.
- [ ] "Mỗi lần mở khoá kéo dài tối đa" 15 minutes: after 15 minutes the open
      app is frozen and asks; never ended while waiting.
- [ ] Settings changed on the page (add/remove app, switches) take effect
      without restarting anything.

## 3. Ways around it that must now fail

As the owner unless stated:

- [ ] End AMC in Task Manager (and its tray). Start Character Map: still
      frozen, the prompt still appears (started by the service).
- [ ] Never start AMC after a reboot: the lock works from sign-in.
- [ ] Right-click Character Map → Run as administrator (UAC): frozen.
- [ ] As the standard user: `sc.exe stop AmcAppGuard` → access denied;
      Task Manager → End task on amc_app_guard_service.exe → access denied.
- [ ] As the standard user: open, rename or delete anything in
      `C:\ProgramData\App Management Center\App Guard` → access denied
      (config.json holds the hash; it must not be readable either).
- [ ] As the standard user: rename the `App Guard` folder → refused while
      the service runs.
- [ ] As an administrator: `taskkill /f /im amc_app_guard_service.exe`
      while Character Map is frozen → the service is back within a few
      seconds and Character Map is ended (not left suspended); an unlocked
      one stays running.
- [ ] Change the system clock forward an hour during a lockout: the lockout
      does not end early. Reboot during a lockout: it continues after boot.
- [ ] Pipe squatting: as an administrator stop the service; as the standard
      user copy `amc_app_guard_service.exe` to a user folder and run
      `amc_app_guard_service.exe --console --pipe AmcAppGuard`. Open AMC's
      page: it must not treat that as the service (it falls back and warns).
      Start the real service: it refuses to start while the name is taken
      (see service.log); end the squatter: the service starts.

## 4. Sessions

- [ ] Switch user to the standard account (fast user switching) with the
      owner still signed in: Character Map is locked there too, the prompt
      appears in that session, not the owner's.
- [ ] Sign out with an app frozen: sign-out does not hang.
- [ ] Remote Desktop session (if available): same as a console session.

## 5. Password

- [ ] Change the password on the page: the old one no longer unlocks, the
      new one does.
- [ ] Forgotten password: page → "Quên mật khẩu? Dùng Windows Hello" →
      Windows Hello → UAC → the page asks for a new password; the guard is
      off until switched on again.

## 6. Remove

- [ ] Page → **Gỡ dịch vụ** → password → UAC: no password asked by the
      script, the service and both folders are gone, the page is back to
      in-process mode, Character Map that was unlocked stays open, a frozen
      one was ended.
- [ ] Reinstall, then run `uninstall_app_guard.ps1` by hand: it asks for the
      password; a wrong one exits 2 and removes nothing; the right one
      removes it.
- [ ] Reinstall, then uninstall AMC itself (Start menu → uninstall): it asks
      for the App Guard password before removing the service.
- [ ] After removal, `Get-Service AmcAppGuard` finds nothing and AMC guards
      in-process again while it runs.

## Notes to record

- Time from start to frozen (ETW vs. scan), and whether the prompt took the
  keyboard without a click.
- Anything in service.log that is not expected.
