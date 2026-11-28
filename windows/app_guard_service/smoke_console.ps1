# Console smoke test for the App Guard service: no install, no admin.
#
# Starts amc_app_guard_service.exe --console with a throwaway data folder and
# its own pipe, then checks over the pipe: setup, freezing a launch, the
# standalone prompt starting and asking the service, wrong and right
# passwords, let-through while open, relock after close, cancel, closing the
# prompt, the timeout, relock of an open app, a killed service ending what it
# froze on restart, and a lockout surviving a restart.
#
# It force-closes every copy of the target, so the target must be an app
# nobody is using. Only charmap.exe is accepted.
#
#   powershell -ExecutionPolicy Bypass -File smoke_console.ps1 [-Build Debug|Release]
param(
  [ValidateSet('Debug', 'Release')][string]$Build = 'Debug',
  [string]$Report = ''
)

$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$bundle = Join-Path $root "build\windows\x64\runner\$Build"
$serviceExe = Join-Path $bundle 'amc_app_guard_service.exe'
$amcExe = Join-Path $bundle 'app_management_center.exe'
$target = Join-Path $env:SystemRoot 'System32\charmap.exe'
$pipeName = 'AmcAppGuard-smoke'
$work = Join-Path ([IO.Path]::GetTempPath()) ('amc_app_guard_smoke_' + [Guid]::NewGuid().ToString('N'))
$data = Join-Path $work 'data'
$log = Join-Path $work 'service1.log'
New-Item -ItemType Directory -Path $data -Force | Out-Null
if (-not $Report) { $Report = Join-Path $work 'report.json' }

foreach ($file in @($serviceExe, $amcExe, $target)) {
  if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "$file is missing." }
}

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class SmokeWin {
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
  [DllImport("user32.dll")] public static extern IntPtr FindWindow(string cls, string title);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
  public delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc proc, IntPtr lParam);
  public static bool HasVisibleWindow(uint pid) {
    bool found = false;
    EnumWindows((h, l) => {
      uint owner; GetWindowThreadProcessId(h, out owner);
      if (owner == pid && IsWindowVisible(h)) { found = true; return false; }
      return true;
    }, IntPtr.Zero);
    return found;
  }
}
'@

$checks = [ordered]@{}
$notes = New-Object System.Collections.Generic.List[string]
function Note([string]$text) { $notes.Add($text); Write-Host "  $text" }
function Check([string]$name, [bool]$ok, [string]$detail = '') {
  $checks[$name] = $ok
  Write-Host ('[{0}] {1} {2}' -f $(if ($ok) { 'PASS' } else { 'FAIL' }), $name, $detail)
}

function Invoke-Guard([hashtable]$Request) {
  $pipe = [IO.Pipes.NamedPipeClientStream]::new('.', $pipeName, [IO.Pipes.PipeDirection]::InOut)
  try {
    $pipe.Connect(3000)
    $pipe.ReadMode = [IO.Pipes.PipeTransmissionMode]::Message
    $bytes = [Text.Encoding]::UTF8.GetBytes(($Request | ConvertTo-Json -Compress -Depth 6))
    $pipe.Write($bytes, 0, $bytes.Length)
    $buffer = New-Object byte[] 65536
    $reply = New-Object IO.MemoryStream
    do {
      $read = $pipe.Read($buffer, 0, $buffer.Length)
      $reply.Write($buffer, 0, $read)
    } while (-not $pipe.IsMessageComplete -and $read -gt 0)
    return [Text.Encoding]::UTF8.GetString($reply.ToArray()) | ConvertFrom-Json
  } finally {
    $pipe.Dispose()
  }
}

function Wait-Until([scriptblock]$Condition, [int]$Milliseconds = 4000) {
  $deadline = [DateTime]::UtcNow.AddMilliseconds($Milliseconds)
  while ([DateTime]::UtcNow -lt $deadline) {
    if (& $Condition) { return $true }
    Start-Sleep -Milliseconds 100
  }
  return [bool](& $Condition)
}

function Stop-Target { Get-Process -Name 'charmap' -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep -Milliseconds 300 }

function Start-Target { Start-Process -FilePath $target -PassThru }

function Test-Frozen([int]$ProcessId) {
  $process = Get-Process -Id $ProcessId -ErrorAction SilentlyContinue
  if (-not $process) { return $false }
  $threads = @($process.Threads)
  if ($threads.Count -eq 0) { return $false }
  foreach ($thread in $threads) {
    if ($thread.ThreadState -ne 'Wait' -or $thread.WaitReason -ne 'Suspended') { return $false }
  }
  return $true
}

function Get-Pending { @((Invoke-Guard @{ op = 'status' }).pending) }

function Get-Prompts {
  @(Get-CimInstance Win32_Process -Filter "Name = 'app_management_center.exe'" |
    Where-Object { $_.CommandLine -like '*--app-guard-prompt-standalone*' })
}

function Wait-Hold { $script:hold = $null; Wait-Until { $script:hold = (Get-Pending | Select-Object -First 1); $null -ne $script:hold } }

$service = $null
$runs = 0
function Start-Service-Console {
  $script:runs++
  $script:log = Join-Path $work "service$($script:runs).log"
  $arguments = @('--console', '--data', ('"{0}"' -f $data), '--pipe', $pipeName,
    '--amc', ('"{0}"' -f $amcExe), '--prompt-timeout-seconds', '8')
  $script:service = Start-Process -FilePath $serviceExe -ArgumentList $arguments -PassThru `
    -NoNewWindow -RedirectStandardOutput $script:log -RedirectStandardError "$($script:log).err"
  Wait-Until { try { (Invoke-Guard @{ op = 'hello' }).ok } catch { $false } } 5000 | Out-Null
}

try {
  Stop-Target
  Start-Service-Console
  $hello = Invoke-Guard @{ op = 'hello' }
  Check 'console service answers' ($hello.ok -and $hello.mode -eq 'console' -and -not $hello.hasPassword)
  Check 'a non-AMC client is not exempted' (-not $hello.exempt)

  $app = @{ id = 'smoke'; name = 'Character Map'; path = $target; exeName = 'charmap.exe'; enabled = $true }
  $setup = Invoke-Guard @{ op = 'setup'; password = '2468'; enabled = $true; apps = @($app) }
  Check 'setup sets the password and hands out a token' ($setup.ok -and $setup.token.Length -eq 32)
  $again = Invoke-Guard @{ op = 'setup'; password = 'other'; enabled = $true }
  Check 'a second setup is refused' ((-not $again.ok) -and $again.error -eq 'has_password')
  $noToken = Invoke-Guard @{ op = 'configure'; token = 'x'; enabled = $false }
  Check 'configure without a token is refused' ($noToken.error -eq 'auth')

  # 1. A launch is frozen and the prompt starts in this session.
  $first = Start-Target
  $held = Wait-Hold
  Check 'launch is held' ($held -and $script:hold.pid -eq $first.Id)
  Check 'every thread is suspended' (Wait-Until { Test-Frozen $first.Id } 2000)
  $promptSeen = Wait-Until { @(Get-Prompts).Count -eq 1 } 5000
  Check 'standalone prompt process started' $promptSeen
  if ($promptSeen) {
    $promptPid = [uint32]@(Get-Prompts)[0].ProcessId
    $shown = Wait-Until { [SmokeWin]::HasVisibleWindow($promptPid) } 30000
    Check 'prompt window rendered' $shown
    $asked = Wait-Until { (Get-Content -LiteralPath $log -Raw) -match "prompt from pid $promptPid" } 10000
    Check 'prompt asked the service over the pipe' $asked
  }
  $info = Invoke-Guard @{ op = 'prompt'; holdId = $script:hold.holdId }
  Check 'prompt info names the app' ($info.ok -and $info.appName -eq 'Character Map' -and $info.timeoutSeconds -gt 0)

  $wrong = Invoke-Guard @{ op = 'unlock'; holdId = $script:hold.holdId; password = '1111' }
  Check 'wrong password refused with tries left' ((-not $wrong.ok) -and $wrong.error -eq 'wrong' -and $wrong.triesLeft -eq 4)
  Check 'still frozen after a wrong password' (Test-Frozen $first.Id)
  $right = Invoke-Guard @{ op = 'unlock'; holdId = $script:hold.holdId; password = '2468' }
  Check 'right password unlocks' $right.ok
  Check 'app runs again' (Wait-Until { -not (Test-Frozen $first.Id) } 2000)
  Check 'prompt closed after unlock elsewhere' (Wait-Until { @(Get-Prompts).Count -eq 0 } 3000)
  $status = Invoke-Guard @{ op = 'status' }
  Check 'rule is unlocked' (@($status.unlocked) -contains 'smoke')
  Note ("ETW process events: {0} (needs admin; scanning otherwise)" -f $status.etw)

  # 2. A second copy while it is open walks in; closing all relocks.
  $second = Start-Target
  Start-Sleep -Milliseconds 800
  Check 'second launch while open is let through' ((@(Get-Pending).Count -eq 0) -and -not (Test-Frozen $second.Id))
  Stop-Target
  Check 'closing every copy relocks' (Wait-Until { @((Invoke-Guard @{ op = 'status' }).unlocked).Count -eq 0 } 3000)

  # 3. Cancel ends the app.
  $third = Start-Target
  Wait-Hold | Out-Null
  $cancel = Invoke-Guard @{ op = 'cancel'; holdId = $script:hold.holdId }
  Check 'cancel ends the app' ($cancel.ok -and (Wait-Until { $null -eq (Get-Process -Id $third.Id -ErrorAction SilentlyContinue) } 3000))

  # 4. Closing the prompt (killing it here) is Cancel too.
  $fourth = Start-Target
  Wait-Hold | Out-Null
  Wait-Until { @(Get-Prompts).Count -eq 1 } 5000 | Out-Null
  Get-Prompts | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
  Check 'closing the prompt ends the launch' (Wait-Until { $null -eq (Get-Process -Id $fourth.Id -ErrorAction SilentlyContinue) } 4000)

  # 5. No answer: ended after the (shortened) timeout.
  $fifth = Start-Target
  Wait-Hold | Out-Null
  Check 'unanswered launch ends at the timeout' (Wait-Until { $null -eq (Get-Process -Id $fifth.Id -ErrorAction SilentlyContinue) } 15000)

  # 6. Relock of an open app: frozen again, never timed out, prompt comes back.
  $sixth = Start-Target
  Wait-Hold | Out-Null
  (Invoke-Guard @{ op = 'unlock'; holdId = $script:hold.holdId; password = '2468' }) | Out-Null
  $login = Invoke-Guard @{ op = 'login'; password = '2468' }
  $relock = Invoke-Guard @{ op = 'relock'; token = $login.token; ruleIds = @('smoke') }
  Check 'relock freezes the open app' ($relock.ok -and $relock.count -eq 1 -and (Wait-Until { Test-Frozen $sixth.Id } 2000))
  Wait-Hold | Out-Null
  Check 'relock hold is marked and has no timeout' ($script:hold.relock -and (Invoke-Guard @{ op = 'prompt'; holdId = $script:hold.holdId }).timeoutSeconds -eq 0)
  Wait-Until { @(Get-Prompts).Count -eq 1 } 5000 | Out-Null
  Get-Prompts | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
  Start-Sleep -Milliseconds 1000
  Check 'closing a relock prompt keeps the app' ((Test-Frozen $sixth.Id))
  Check 'relock prompt comes back' (Wait-Until { @(Get-Prompts).Count -eq 1 } 8000)
  (Invoke-Guard @{ op = 'unlock'; holdId = $script:hold.holdId; password = '2468' }) | Out-Null
  Check 'relocked app unlocks again' (Wait-Until { -not (Test-Frozen $sixth.Id) } 2000)
  Stop-Target
  Wait-Until { @((Invoke-Guard @{ op = 'status' }).unlocked).Count -eq 0 } 3000 | Out-Null

  # 7. Killed with an app frozen: the restarted service ends it.
  $seventh = Start-Target
  Wait-Hold | Out-Null
  Wait-Until { Test-Frozen $seventh.Id } 2000 | Out-Null
  Stop-Process -Id $script:service.Id -Force
  Get-Prompts | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
  Start-Sleep -Milliseconds 500
  Check 'a killed service leaves the app frozen' (Test-Frozen $seventh.Id)
  Start-Service-Console
  Check 'the restarted service ends what it froze' (Wait-Until { $null -eq (Get-Process -Id $seventh.Id -ErrorAction SilentlyContinue) } 4000)
  $hello = Invoke-Guard @{ op = 'hello' }
  Check 'settings and password survive the restart' ($hello.hasPassword -and $hello.enabled)

  # 8. Five misses lock out, and a restart does not end the lockout.
  $last = $null
  for ($i = 0; $i -lt 5; $i++) { $last = Invoke-Guard @{ op = 'verify'; password = 'nope' } }
  Check 'five misses start a lockout' ($last.error -eq 'wrong' -and $last.lockedForMs -gt 25000)
  $locked = Invoke-Guard @{ op = 'verify'; password = '2468' }
  Check 'right password refused while locked out' ((-not $locked.ok) -and $locked.error -eq 'locked')
  Stop-Process -Id $script:service.Id -Force
  Start-Sleep -Milliseconds 300
  Start-Service-Console
  $after = Invoke-Guard @{ op = 'verify'; password = '2468' }
  Check 'lockout survives a restart' ($after.error -eq 'locked' -and $after.lockedForMs -gt 0)
} catch {
  Check 'smoke ran to the end' $false $_.Exception.Message
} finally {
  Stop-Target
  Get-Prompts | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
  if ($script:service -and -not $script:service.HasExited) { Stop-Process -Id $script:service.Id -Force }
}

$failed = @($checks.GetEnumerator() | Where-Object { -not $_.Value }).Count
$result = [ordered]@{
  passed = ($failed -eq 0)
  checks = $checks
  notes = $notes
  logs = $work
}
$result | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $Report -Encoding UTF8
Write-Host ''
Write-Host ("{0} of {1} checks passed. Report: {2}" -f ($checks.Count - $failed), $checks.Count, $Report)
if ($failed -ne 0) { exit 1 }
