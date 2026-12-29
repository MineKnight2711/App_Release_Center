[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)] [ValidateNotNullOrEmpty()] [string]$PackageName,
  [Parameter(Mandatory = $true)] [ValidateNotNullOrEmpty()] [string]$Publisher,
  [Parameter(Mandatory = $true)] [ValidateNotNullOrEmpty()] [string]$PublisherDisplayName,
  [ValidatePattern('^\d+\.\d+\.\d+\.0$')] [string]$PackageVersion,
  [ValidateNotNullOrEmpty()] [string]$DisplayName = 'App Management Center'
)

$ErrorActionPreference = 'Stop'
if ([Runtime.InteropServices.RuntimeInformation]::OSArchitecture -ne 'X64') {
  throw 'Build this x64 Store package on an x64 Windows host.'
}
$projectRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
if (-not $PackageVersion) {
  $pubspec = Get-Content -LiteralPath (Join-Path $projectRoot 'pubspec.yaml') -Raw
  $match = [regex]::Match($pubspec, '(?m)^version:\s*(\d+\.\d+\.\d+)(?:\+\d+)?\s*$')
  if (-not $match.Success) { throw 'Set -PackageVersion or use a numeric release version in pubspec.yaml.' }
  $PackageVersion = "$($match.Groups[1].Value).0"
}
$version = [version]::Parse($PackageVersion)
if ($version.Major -eq 0 -or ($PackageVersion.Split('.') | Where-Object { [int]$_ -gt 65535 })) {
  throw 'MSIX version components must fit in 16 bits and the major version must be nonzero.'
}

$sdkBin = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
$makeAppx = Get-ChildItem -LiteralPath $sdkBin -Directory |
  Where-Object { $_.Name -match '^\d+\.\d+\.\d+\.\d+$' } |
  Sort-Object { [version]$_.Name } -Descending |
  ForEach-Object { Join-Path $_.FullName 'x64\MakeAppx.exe' } |
  Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } |
  Select-Object -First 1
if (-not $makeAppx) { throw 'MakeAppx.exe was not found. Install the Windows SDK.' }

Push-Location -LiteralPath $projectRoot
try {
  & flutter build windows --release `
    --dart-define=AMC_WINDOWS_STORE=true "--build-name=$($version.ToString(3))"
  if ($LASTEXITCODE -ne 0) { throw "Flutter build failed ($LASTEXITCODE)." }
} finally {
  Pop-Location
}

$release = Join-Path $projectRoot 'build\windows\x64\runner\Release'
foreach ($runtimeFile in @('app_management_center.exe', 'flutter_windows.dll', 'amc_app_guard_plugin.dll', 'data\app.so')) {
  if (-not (Test-Path -LiteralPath (Join-Path $release $runtimeFile) -PathType Leaf)) {
    throw "Windows release is missing $runtimeFile."
  }
}

$staging = Join-Path ([IO.Path]::GetTempPath()) ('amc-msix-' + [guid]::NewGuid().ToString('N'))
$output = Join-Path $projectRoot 'build\store'
$package = Join-Path $output "AMC_${PackageVersion}_x64.msix"
try {
  New-Item -ItemType Directory -Path (Join-Path $staging 'Assets'), $output -Force | Out-Null
  # The regular Windows bundle can also be used to build a direct installer.
  # Keep system components and their maintenance scripts out of the MSIX.
  Get-ChildItem -LiteralPath $release -Force |
    Where-Object { $_.Name -notin @('amc_app_guard_service.exe', 'amc_remote_unlock_provider.dll') -and $_.Extension -notin @('.ps1', '.pdb', '.ilk', '.lib', '.exp') } |
    ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination $staging -Recurse -Force }

  [xml]$manifest = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'AppxManifest.xml') -Raw
  $manifest.Package.Identity.Name = $PackageName
  $manifest.Package.Identity.Publisher = $Publisher
  $manifest.Package.Identity.Version = $PackageVersion
  $manifest.Package.Properties.DisplayName = $DisplayName
  $manifest.Package.Properties.PublisherDisplayName = $PublisherDisplayName
  $manifest.Package.Applications.Application.VisualElements.DisplayName = $DisplayName
  $manifest.Save((Join-Path $staging 'AppxManifest.xml'))

  Add-Type -AssemblyName System.Drawing
  $icon = [Drawing.Image]::FromFile((Join-Path $projectRoot 'assets\images\amc_logo.png'))
  try {
    foreach ($asset in @(@{ Name = 'StoreLogo'; Size = 50 },
                           @{ Name = 'Square150x150Logo'; Size = 150 },
                           @{ Name = 'Square44x44Logo'; Size = 44 })) {
      $image = [Drawing.Bitmap]::new($asset.Size, $asset.Size)
      try {
        $graphics = [Drawing.Graphics]::FromImage($image)
        try {
          $graphics.InterpolationMode = [Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
          $graphics.DrawImage($icon, 0, 0, $asset.Size, $asset.Size)
        } finally {
          $graphics.Dispose()
        }
        $image.Save((Join-Path $staging "Assets\$($asset.Name).png"), [Drawing.Imaging.ImageFormat]::Png)
      } finally {
        $image.Dispose()
      }
    }
  } finally {
    $icon.Dispose()
  }

  & $makeAppx pack /d $staging /p $package /o
  if ($LASTEXITCODE -ne 0) { throw "MakeAppx failed ($LASTEXITCODE)." }
  Write-Host "Store package: $package"
} finally {
  if (Test-Path -LiteralPath $staging) { Remove-Item -LiteralPath $staging -Recurse -Force }
}
