# Installs (or updates) the App Guard service: amc_app_guard_service.exe as a
# LocalSystem auto-start service named AmcAppGuard.
#
#   install_app_guard.ps1                  install or update, then start
#   install_app_guard.ps1 -ResetPassword   forgotten password: stop the
#                                          service, clear the password and
#                                          switch the guard off, start again
#
# Needs administrator rights and asks for them through UAC. Try it in a VM
# first: once installed, ending AMC no longer stops the lock.
param(
  [switch]$Elevated,
  [switch]$ResetPassword
)

$ErrorActionPreference = 'Stop'

function Test-Administrator {
  $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
  $principal = [Security.Principal.WindowsPrincipal]::new($identity)
  return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

if (-not (Test-Administrator)) {
  $arguments = @(
    '-NoProfile'
    '-ExecutionPolicy', 'Bypass'
    '-File', ('"{0}"' -f $PSCommandPath)
    '-Elevated'
  )
  if ($ResetPassword) { $arguments += '-ResetPassword' }
  $process = Start-Process `
    powershell.exe `
    -Verb RunAs `
    -ArgumentList $arguments `
    -Wait `
    -PassThru
  exit $process.ExitCode
}

$serviceName = 'AmcAppGuard'
$installDirectory = Join-Path $env:ProgramFiles 'App Management Center\App Guard'
$installedExe = Join-Path $installDirectory 'amc_app_guard_service.exe'
$dataRoot = Join-Path $env:ProgramData 'App Management Center'
$dataDirectory = Join-Path $dataRoot 'App Guard'

$systemSid = [Security.Principal.SecurityIdentifier]::new('S-1-5-18')
$adminsSid = [Security.Principal.SecurityIdentifier]::new('S-1-5-32-544')
$usersSid = [Security.Principal.SecurityIdentifier]::new('S-1-5-32-545')

function Stop-GuardService {
  $service = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
  if ($service -and $service.Status -ne 'Stopped') {
    Stop-Service -Name $serviceName -Force
    $service.WaitForStatus('Stopped', [TimeSpan]::FromSeconds(30))
  }
}

function Start-GuardService {
  Start-Service -Name $serviceName
  (Get-Service -Name $serviceName).WaitForStatus('Running', [TimeSpan]::FromSeconds(30))
}

# Owner Administrators and a protected ACL: SYSTEM and Administrators may
# write; with -UsersRead, users may also list and read (the parent folder).
function Set-ProtectedAcl {
  param([string]$Path, [switch]$UsersRead)
  $acl = [Security.AccessControl.DirectorySecurity]::new()
  $acl.SetOwner($adminsSid)
  $acl.SetAccessRuleProtection($true, $false)
  $inherit = [Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'
  $propagate = [Security.AccessControl.PropagationFlags]::None
  $allow = [Security.AccessControl.AccessControlType]::Allow
  foreach ($sid in @($systemSid, $adminsSid)) {
    $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new(
      $sid, [Security.AccessControl.FileSystemRights]::FullControl, $inherit, $propagate, $allow))
  }
  if ($UsersRead) {
    $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new(
      $usersSid, [Security.AccessControl.FileSystemRights]::ReadAndExecute, $inherit, $propagate,
      $allow))
  }
  Set-Acl -LiteralPath $Path -AclObject $acl
}

if ($ResetPassword) {
  if (-not (Test-Path -LiteralPath $installedExe -PathType Leaf)) {
    throw 'The App Guard service is not installed.'
  }
  Stop-GuardService
  & $installedExe --reset-password
  $code = $LASTEXITCODE
  Start-GuardService
  if ($code -ne 0) { throw "Resetting the App Guard password failed ($code)." }
  Write-Host 'App Guard password cleared. Set a new one in AMC.'
  exit 0
}

$sourceExe = Join-Path $PSScriptRoot 'amc_app_guard_service.exe'
$amcExe = Join-Path $PSScriptRoot 'app_management_center.exe'
foreach ($required in @($sourceExe, $amcExe)) {
  if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
    throw "$required is missing."
  }
}
& $sourceExe --self-test | Out-Host
if ($LASTEXITCODE -ne 0) { throw 'The App Guard service failed its self-test.' }

# The service binary lives where a standard user cannot replace it; a SYSTEM
# service started from a user-writable folder would hand out SYSTEM.
Stop-GuardService
New-Item -ItemType Directory -Path $installDirectory -Force | Out-Null
Copy-Item -LiteralPath $sourceExe -Destination $installedExe -Force

# Settings and the password hash: SYSTEM and Administrators only. A folder a
# user made first, to keep control of it, is taken back.
New-Item -ItemType Directory -Path $dataDirectory -Force | Out-Null
Set-ProtectedAcl -Path $dataRoot -UsersRead
Set-ProtectedAcl -Path $dataDirectory
$serviceConfig = [ordered]@{ version = 1; amcPath = $amcExe } | ConvertTo-Json -Compress
[IO.File]::WriteAllText(
  (Join-Path $dataDirectory 'service.json'),
  $serviceConfig,
  [Text.UTF8Encoding]::new($false)
)

$service = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
if (-not $service) {
  New-Service `
    -Name $serviceName `
    -BinaryPathName ('"{0}"' -f $installedExe) `
    -DisplayName 'AMC App Guard' `
    -Description 'Keeps the apps chosen in App Management Center locked behind a password.' `
    -StartupType Automatic | Out-Null
} else {
  Set-ItemProperty `
    -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$serviceName" `
    -Name ImagePath `
    -Value ('"{0}"' -f $installedExe)
  Set-Service -Name $serviceName -StartupType Automatic
}

# Restart after a crash or a kill, also when it stops with an error.
& sc.exe failure $serviceName reset= 86400 actions= restart/2000/restart/5000/restart/10000 | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'sc.exe failure did not apply.' }
& sc.exe failureflag $serviceName 1 | Out-Null
# SYSTEM and Administrators control it; interactive and service accounts may
# only query it, so a standard user cannot stop or pause it.
$serviceSddl = 'D:(A;;CCLCSWRPWPDTLOCRRC;;;SY)(A;;CCDCLCSWRPWPDTLOCRSDRCWDWO;;;BA)' +
  '(A;;CCLCSWLORC;;;IU)(A;;CCLCSWLORC;;;SU)'
& sc.exe sdset $serviceName $serviceSddl | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'sc.exe sdset did not apply.' }

Start-GuardService
Write-Host 'AMC App Guard service installed and running.'
exit 0
