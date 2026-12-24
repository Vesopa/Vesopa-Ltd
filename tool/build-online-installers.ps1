<#
.SYNOPSIS
  Build the online installers (installer/online, 2026-12-11).

.DESCRIPTION
  One small program per app: VesopaEPOS-Online.exe, VesopaKitchen-Online.exe,
  VesopaDisplay-Online.exe, VesopaExpress-Online.exe, VesopaLoyalty-Online.exe.
  Each checks the PC, asks admin.vesopa.com for the newest published version,
  downloads, verifies and installs it, reporting every step to the server
  (vesopa_admin/src/online_install.js).

  Plain Win32 C++ with the C runtime built in (/MT): needs nothing on the PC.
  Built with Visual Studio's C++ tools (the same ones Flutter uses here).
  Lands in dist\online\. Signs them when the signing login is set, like
  build-installers.ps1 (Invoke-Sign there); -NoSign skips that.

  Assets (wordmark, Archivo cuts) come from tool/make_online_installer_assets.py.

.EXAMPLE
  .\tool\build-online-installers.ps1
  .\tool\build-online-installers.ps1 -Apps till -Publish
#>
[CmdletBinding()]
param(
  [ValidateSet('till', 'kitchen', 'display', 'express', 'loyalty')]
  [string[]] $Apps = @('till', 'kitchen', 'display', 'express', 'loyalty'),
  # Copy to admin.vesopa.com (RELEASES_DIR/online) so /get/<name> serves it.
  [switch] $Publish
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$src = Join-Path $root 'installer\online'
$out = Join-Path $root 'dist\online'
New-Item -ItemType Directory -Force $out | Out-Null

# The same names and install ids as build-installers.ps1's catalogue: the
# online installer finds an existing copy by the Inno Setup id.
$catalogue = @{
  till    = @{ Dir = 'vesopa_epos';         Exe = 'vesopa_epos.exe';         Name = 'Vesopa EPOS';             Base = 'VesopaEPOS';     Guid = '5CAF3FB6-C9C0-4C8A-94C6-A34F546ABAEB' }
  kitchen = @{ Dir = 'vesopa_epos_kitchen'; Exe = 'vesopa_epos_kitchen.exe'; Name = 'Vesopa Kitchen';          Base = 'VesopaKitchen';  Guid = '95F2A269-B4C5-48F2-AB20-068537FCDC36' }
  display = @{ Dir = 'vesopa_epos_display'; Exe = 'vesopa_epos_display.exe'; Name = 'Vesopa Customer Display'; Base = 'VesopaDisplay';  Guid = '4496EB8F-C186-4DF6-9E05-65FEFAEBE7FA' }
  express = @{ Dir = 'vesopa_express';      Exe = 'vesopa_express.exe';      Name = 'Vesopa Express';          Base = 'VesopaExpress';  Guid = '93AA0941-FC80-400B-AD47-1D5974822FBD' }
  loyalty = @{ Dir = 'vesopa_loyalty';      Exe = 'vesopa_loyalty.exe';      Name = 'Vesopa Loyalty';          Base = 'VesopaLoyalty';  Guid = '8F0E1C84-0ABA-493F-AD2B-D06C66798038' }
}

$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (-not $vs) { throw 'Visual Studio C++ tools not found (needed for Flutter Windows builds too).' }
$vcvars = Join-Path $vs 'VC\Auxiliary\Build\vcvars64.bat'

foreach ($key in $Apps) {
  $a = $catalogue[$key]
  $name = "$($a.Base)-Online.exe"
  $obj = Join-Path $env:TEMP "vesopa-online-$key"
  if (Test-Path $obj) { Remove-Item -Recurse -Force $obj }
  New-Item -ItemType Directory -Force $obj | Out-Null
  $icon = (Join-Path $root "$($a.Dir)\windows\runner\resources\app_icon.ico").Replace('\', '\\')
  @"
#pragma once
#define APP_KEY "$key"
#define APP_NAME "$($a.Name)"
#define APP_GUID "$($a.Guid)"
#define APP_EXE "$($a.Exe)"
#define OUT_NAME "$name"
#define ICON_FILE "$icon"
"@ | Set-Content -Encoding ascii (Join-Path $obj 'app_config.h')

  Write-Host "==> $name"
  $cmd = @(
    "call `"$vcvars`" >nul",
    "cd /d `"$src`"",
    "rc /nologo /i `"$obj`" /fo `"$obj\installer.res`" online_installer.rc",
    "cl /nologo /utf-8 /O1 /MT /EHsc /std:c++17 /W3 /DUNICODE /D_UNICODE /I `"$obj`" /FI app_config.h online_installer.cpp `"$obj\installer.res`" /Fo`"$obj\\`" /Fe`"$out\$name`" /link /SUBSYSTEM:WINDOWS /OPT:REF /OPT:ICF"
  ) -join ' && '
  cmd /c $cmd
  if ($LASTEXITCODE -ne 0) { throw "Build failed for $key" }
  $size = [math]::Round((Get-Item (Join-Path $out $name)).Length / 1MB, 2)
  Write-Host "    $out\$name ($size MB)"
}

if ($Publish) {
  $py = Join-Path $root 'tool\publish_online_installers.py'
  & python -I $py @($Apps | ForEach-Object { Join-Path $out "$($catalogue[$_].Base)-Online.exe" })
  if ($LASTEXITCODE -ne 0) { throw 'Publishing failed' }
}
