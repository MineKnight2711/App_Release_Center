# Removes the App Guard service.
#
# While the service runs it decides: AMC asks it to allow the uninstall after
# the App Guard password was typed there; run by hand, this script asks for
# the password and the service checks it. A wrong password leaves everything
# installed. Apps still frozen when the service stops are ended.
param([switch]$Elevated)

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
$dataDirectory = Join-Path $env:ProgramData 'App Management Center\App Guard'

function Invoke-GuardPipe {
  param([hashtable]$Request)
  $pipe = [IO.Pipes.NamedPipeClientStream]::new('.', 'AmcAppGuard', [IO.Pipes.PipeDirection]::InOut)
  try {
    $pipe.Connect(3000)
    $pipe.ReadMode = [IO.Pipes.PipeTransmissionMode]::Message
    $bytes = [Text.Encoding]::UTF8.GetBytes(($Request | ConvertTo-Json -Compress))
    $pipe.Write($bytes, 0, $bytes.Length)
    $pipe.Flush()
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

$service = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
if ($service -and $service.Status -eq 'Running') {
  $status = Invoke-GuardPipe @{ op = 'uninstallStatus' }
  if (-not $status.authorized -and $status.hasPassword) {
    $secure = Read-Host 'App Guard password' -AsSecureString
    $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try {
      $plain = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer)
    } finally {
      [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer)
    }
    $verify = Invoke-GuardPipe @{ op = 'verify'; password = $plain }
    $plain = $null
    if (-not $verify.ok) {
      Write-Host "The App Guard service refused the password ($($verify.error)). Nothing was removed."
      exit 2
    }
  }
} elseif ($service) {
  Write-Host 'The App Guard service is not running; removing it without asking it.'
}

if ($service) {
  if ($service.Status -ne 'Stopped') {
    Stop-Service -Name $serviceName -Force
    $service.WaitForStatus('Stopped', [TimeSpan]::FromSeconds(30))
  }
  & sc.exe delete $serviceName | Out-Null
}
Remove-Item -LiteralPath $installDirectory -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $dataDirectory -Recurse -Force -ErrorAction SilentlyContinue

Write-Host 'AMC App Guard service removed. AMC guards apps itself again while it runs.'
exit 0
