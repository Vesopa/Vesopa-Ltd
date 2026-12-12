<#
.SYNOPSIS
  Build, sign and (with -Publish) upload our own Windows installers.

.DESCRIPTION
  "I think exe with a private link for time being will be good. That allows us
  to control what versions people are on." (Nicki Tidbell, 2026-10-05)

  For each app: flutter build windows, sign the program, wrap it in an Inno
  Setup installer (installer\vesopa-app.iss), sign the installer, and with
  -Publish put it on https://admin.vesopa.com/downloads (tool/publish_installers.py).
  The Microsoft Store packages are untouched: this is a second way out, not a
  replacement.

  Installers land in dist\installers\, named like VesopaEPOS-Setup-1.14.2.exe.
  The version is the app's pubspec `version:` (without the +build part), so it
  matches the Store build of the same code.

  SIGNING (Azure Trusted Signing). Signs when these are set in .env.claude-tools
  or .env.claude, and otherwise builds unsigned and says so:
    TRUSTED_SIGNING_ENDPOINT   e.g. https://weu.codesigning.azure.net
    TRUSTED_SIGNING_ACCOUNT    the Trusted Signing account name
    TRUSTED_SIGNING_PROFILE    the certificate profile name
    AZURE_TENANT_ID, AZURE_CLIENT_ID, AZURE_CLIENT_SECRET
                               an app registration given the
                               "Trusted Signing Certificate Profile Signer" role
  Unsigned installers work: Windows shows "Windows protected your PC", and
  More info, then Run anyway, installs it. They are for trying out here only:
  -Publish refuses them (owner, 2026-11-02: "from now in admin exe should be
  signed"), and checks each signature before anything is uploaded.

  Needs: Flutter, Inno Setup 6 or 7 (winget install JRSoftware.InnoSetup) and, for
  -Publish, Python with the server login in .env.claude.

.EXAMPLE
  .\tool\build-installers.ps1                          # all five, no upload
  .\tool\build-installers.ps1 -Apps till -Publish      # the till, then Downloads
  .\tool\build-installers.ps1 -Apps till,kitchen -Publish -Notes "Open price fix"
#>
[CmdletBinding()]
param(
  [ValidateSet('till', 'kitchen', 'display', 'express', 'loyalty')]
  [string[]] $Apps = @('till', 'kitchen', 'display', 'express', 'loyalty'),
  [switch] $Publish,
  # Put an unsigned installer on Downloads anyway. Only ever with the owner's say-so.
  [switch] $AllowUnsigned,
  # Skip signing even when .env.claude has the signing login (it fails while the
  # Entra app is Microsoft-account-only, AADSTS9002346). Use with -AllowUnsigned.
  [switch] $NoSign,
  [string] $Notes,
  # Reuse the Flutter build already in build\windows (saves the long build
  # while trying installer changes).
  [switch] $SkipFlutter
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$out = Join-Path $root 'dist\installers'
New-Item -ItemType Directory -Force -Path $out | Out-Null

# Never change an AppGuid: Windows would treat the next installer as another
# program and a till would end up with two copies.
$catalogue = @{
  till    = @{ Dir = 'vesopa_epos';         Exe = 'vesopa_epos.exe';         Name = 'Vesopa EPOS';             Base = 'VesopaEPOS';     Guid = '5CAF3FB6-C9C0-4C8A-94C6-A34F546ABAEB'; Schemes = @('vesopa', 'com.vesopa.epos') }
  kitchen = @{ Dir = 'vesopa_epos_kitchen'; Exe = 'vesopa_epos_kitchen.exe'; Name = 'Vesopa Kitchen';          Base = 'VesopaKitchen';  Guid = '95F2A269-B4C5-48F2-AB20-068537FCDC36'; Schemes = @() }
  display = @{ Dir = 'vesopa_epos_display'; Exe = 'vesopa_epos_display.exe'; Name = 'Vesopa Customer Display'; Base = 'VesopaDisplay';  Guid = '4496EB8F-C186-4DF6-9E05-65FEFAEBE7FA'; Schemes = @('com.vesopa.display') }
  express = @{ Dir = 'vesopa_express';      Exe = 'vesopa_express.exe';      Name = 'Vesopa Express';          Base = 'VesopaExpress';  Guid = '93AA0941-FC80-400B-AD47-1D5974822FBD'; Schemes = @() }
  loyalty = @{ Dir = 'vesopa_loyalty';      Exe = 'vesopa_loyalty.exe';      Name = 'Vesopa Loyalty';          Base = 'VesopaLoyalty';  Guid = '8F0E1C84-0ABA-493F-AD2B-D06C66798038'; Schemes = @() }
}

# Windows PowerShell 5.1 turns a native program's stderr into an error; the
# exit code is what says whether it worked (see vesopa_epos\tool\build-store-msix.ps1).
function Invoke-Native {
  param([Parameter(Mandatory)] [scriptblock] $Command, [Parameter(Mandatory)] [string] $What)
  $previous = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try { & $Command } finally { $ErrorActionPreference = $previous }
  if ($LASTEXITCODE -ne 0) { throw "$What failed with $LASTEXITCODE" }
}

# KEY=VALUE files, without printing anything. The first file to set a key wins,
# and a variable already in the environment beats both.
foreach ($file in '.env.claude-tools', '.env.claude') {
  $path = Join-Path $root $file
  if (-not (Test-Path $path)) { continue }
  foreach ($line in Get-Content $path) {
    if ($line -match '^\s*(?:export\s+)?([A-Z0-9_]+)\s*=\s*(.*)$') {
      $k = $Matches[1]; $v = $Matches[2].Trim().Trim('"').Trim("'")
      if (-not [Environment]::GetEnvironmentVariable($k)) { [Environment]::SetEnvironmentVariable($k, $v) }
    }
  }
}

$canSign = -not $NoSign -and $env:TRUSTED_SIGNING_ENDPOINT -and $env:TRUSTED_SIGNING_ACCOUNT -and $env:TRUSTED_SIGNING_PROFILE -and
  $env:AZURE_TENANT_ID -and $env:AZURE_CLIENT_ID -and $env:AZURE_CLIENT_SECRET
if ($canSign) {
  # signtool with Microsoft's signing client, straight from nuget.org. The
  # TrustedSigning PowerShell module needs the .NET SDK, which the build
  # machine does not have; these two packages are all it would fetch anyway.
  $tsDir = Join-Path $env:LOCALAPPDATA 'TrustedSigning'
  function Get-SignPackage([string] $Id, [string] $Version) {
    $dest = Join-Path $tsDir "$Id\$Id.$Version"
    if (-not (Test-Path $dest)) {
      Write-Host "==> Fetching $Id $Version (once)" -ForegroundColor Cyan
      [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
      New-Item -ItemType Directory -Force $dest | Out-Null
      $zip = Join-Path $env:TEMP "$Id.$Version.zip"
      Invoke-WebRequest "https://www.nuget.org/api/v2/package/$Id/$Version" -OutFile $zip -UseBasicParsing
      Expand-Archive $zip -DestinationPath $dest -Force
      Remove-Item $zip
    }
    $dest
  }
  $signtool = Get-ChildItem (Get-SignPackage 'Microsoft.Windows.SDK.BuildTools' '10.0.26100.4188') -Recurse -Filter signtool.exe |
    Where-Object { $_.FullName -match '\\x64\\' } | Select-Object -First 1 -ExpandProperty FullName
  $dlib = Get-ChildItem (Get-SignPackage 'Microsoft.Trusted.Signing.Client' '1.0.95') -Recurse -Filter Azure.CodeSigning.Dlib.dll |
    Where-Object { $_.FullName -match '\\x64\\' } | Select-Object -First 1 -ExpandProperty FullName
  # The app registration in AZURE_* signs in; nothing else is tried.
  $signMeta = Join-Path $env:TEMP 'vesopa-signing-metadata.json'
  @{
    Endpoint = $env:TRUSTED_SIGNING_ENDPOINT
    CodeSigningAccountName = $env:TRUSTED_SIGNING_ACCOUNT
    CertificateProfileName = $env:TRUSTED_SIGNING_PROFILE
    ExcludeCredentials = @('ManagedIdentityCredential', 'WorkloadIdentityCredential', 'SharedTokenCacheCredential',
      'VisualStudioCredential', 'VisualStudioCodeCredential', 'AzureCliCredential', 'AzurePowerShellCredential',
      'AzureDeveloperCliCredential', 'InteractiveBrowserCredential')
  } | ConvertTo-Json | Set-Content -Encoding ascii $signMeta
} else {
  if ($Publish -and -not $AllowUnsigned) {
    throw 'Refusing to publish: installers on admin.vesopa.com must be signed, and AZURE_TENANT_ID, AZURE_CLIENT_ID and AZURE_CLIENT_SECRET are not all set in .env.claude.'
  }
  Write-Host 'Not signing: TRUSTED_SIGNING_* and AZURE_* are not all set. Installers will be unsigned.' -ForegroundColor Yellow
}

function Invoke-Sign([string[]] $Files) {
  if (-not $canSign) { return }
  # A 403 here means the app registration lacks the "Artifact Signing
  # Certificate Profile Signer" role on the account.
  Invoke-Native { & $signtool sign /fd SHA256 /tr 'http://timestamp.acs.microsoft.com' /td SHA256 /dlib $dlib /dmdf $signMeta @Files } 'Signing'
}

# Inno Setup 6 or 7, wherever winget or its own installer put it.
$iscc = @(Get-Command iscc.exe -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source) +
  @("$env:ProgramFiles", "${env:ProgramFiles(x86)}", "$env:LOCALAPPDATA\Programs" | Where-Object { $_ } |
    ForEach-Object { Get-ChildItem -Path (Join-Path $_ 'Inno Setup *\ISCC.exe') -ErrorAction SilentlyContinue } |
    Sort-Object FullName -Descending | Select-Object -ExpandProperty FullName) |
  Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
if (-not $iscc) { throw 'Inno Setup is not installed. Run: winget install JRSoftware.InnoSetup' }

# The Visual C++ runtime (2026-11-30). A till PC without it stopped at
# "VCRUNTIME140_1.dll was not found" behind the kiosk window, a system error
# nobody could close, and only a restart got the PC back. So:
#   * its DLLs go beside every program (Microsoft's app-local deployment):
#     the app starts whether or not the PC has the runtime, including after a
#     silent self-update, which never asks for an administrator;
#   * the installer carries Microsoft's vc_redist.x64.exe too and, when a
#     person runs it on a PC without the runtime, installs that first.
# Both from the build machine's Visual Studio (its VC\Redist\MSVC folder).
$vcCrt = $null; $vcRedist = $null
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
if (Test-Path $vswhere) {
  $vsPath = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath | Select-Object -First 1
  if ($vsPath) {
    $redistRoot = Get-ChildItem (Join-Path $vsPath 'VC\Redist\MSVC') -Directory -ErrorAction SilentlyContinue |
      Where-Object { $_.Name -match '^\d+\.' -and (Test-Path (Join-Path $_.FullName 'vc_redist.x64.exe')) } |
      Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
    if ($redistRoot) {
      $vcRedist = Join-Path $redistRoot.FullName 'vc_redist.x64.exe'
      $vcCrt = Get-ChildItem (Join-Path $redistRoot.FullName 'x64') -Directory -Filter 'Microsoft.VC*.CRT' |
        Select-Object -First 1 -ExpandProperty FullName
    }
  }
}
if (-not $vcCrt) {
  # No Visual Studio redist folder: the runtime this machine itself runs on.
  $sys = Join-Path $env:WINDIR 'System32'
  if (Test-Path (Join-Path $sys 'vcruntime140_1.dll')) { $vcCrt = $sys }
}
$crtNames = 'vcruntime140.dll', 'vcruntime140_1.dll', 'msvcp140.dll', 'msvcp140_1.dll', 'msvcp140_2.dll',
  'msvcp140_atomic_wait.dll', 'msvcp140_codecvt_ids.dll', 'concrt140.dll'
if ($vcCrt) { Write-Host "Visual C++ runtime from $vcCrt" -ForegroundColor Cyan }
else { Write-Host 'No Visual C++ runtime found to ship beside the programs.' -ForegroundColor Yellow }
if ($vcRedist) { Write-Host "vc_redist.x64.exe from $vcRedist" -ForegroundColor Cyan }

$built = @()
foreach ($key in $Apps) {
  $a = $catalogue[$key]
  $dir = Join-Path $root $a.Dir
  $pubspec = Get-Content (Join-Path $dir 'pubspec.yaml') -Raw
  if ($pubspec -notmatch '(?m)^version:\s*([0-9]+\.[0-9]+\.[0-9]+)') { throw "$($a.Dir)\pubspec.yaml has no version" }
  $version = $Matches[1]
  # The Store build's arguments (pubspec msix_config windows_build_args), so the
  # two copies of a version are the same program.
  $buildArgs = @('build', 'windows', '--release')
  if ($pubspec -match '(?m)^\s*windows_build_args:\s*(.+)$') {
    $buildArgs = @('build', 'windows') + ($Matches[1].Trim() -split '\s+' | Where-Object { $_ })
  }
  Write-Host "==> $($a.Name) $version" -ForegroundColor Cyan

  Push-Location $dir
  try {
    if (-not $SkipFlutter) { Invoke-Native { & flutter @buildArgs } "flutter build windows ($key)" }
  } finally { Pop-Location }
  $release = Join-Path $dir 'build\windows\x64\runner\Release'
  if (-not (Test-Path (Join-Path $release $a.Exe))) { throw "No $($a.Exe) in $release" }
  # Starts on every Windows 10, 2016 IoT included (2026-12-09: Nicky's
  # "api-ms-win-core-console-l1-2-0.dll is missing"). See tool/check_till_imports.py.
  $python = @('python', 'py') | Where-Object { Get-Command $_ -ErrorAction SilentlyContinue } | Select-Object -First 1
  if ($python) {
    Invoke-Native { & $python (Join-Path $root 'tool\check_till_imports.py') $release } "Windows 10 2016 check ($key)"
  } else {
    Write-Host 'Python not found: skipped the Windows 10 2016 check.' -ForegroundColor Yellow
  }

  # The Visual C++ runtime beside the program (see above). Microsoft signs these.
  if ($vcCrt) {
    foreach ($n in $crtNames) {
      $from = Join-Path $vcCrt $n
      if (Test-Path $from) { Copy-Item $from (Join-Path $release $n) -Force }
    }
    if (-not (Test-Path (Join-Path $release 'vcruntime140_1.dll'))) { throw "vcruntime140_1.dll was not copied beside $($a.Exe)" }
  }

  # The program and every DLL beside it that nobody has signed (Flutter's and
  # the plugins'), so Windows names Vesopa when it runs; then the installer.
  # DLLs that already carry their maker's signature keep it.
  $unsigned = @(Get-ChildItem $release -Recurse -Include *.exe, *.dll |
    Where-Object { (Get-AuthenticodeSignature $_.FullName).Status -eq 'NotSigned' } |
    Select-Object -ExpandProperty FullName)
  if ($unsigned.Count) { Invoke-Sign $unsigned }

  # Every file shipped, with its size, for the till's launcher to check before
  # it starts the program (vesopa_epos/windows/launcher): a missing one is put
  # back from the kept installer (2026-11-07).
  $listed = Get-ChildItem $release -Recurse -File | Where-Object { $_.Name -ne 'vesopa-files.txt' } |
    ForEach-Object { '{0}|{1}' -f $_.FullName.Substring($release.Length + 1), $_.Length }
  [System.IO.File]::WriteAllLines((Join-Path $release 'vesopa-files.txt'), [string[]]$listed)

  $defines = @(
    "/DAppKey=$key", "/DAppName=$($a.Name)", "/DAppVersion=$version", "/DAppGuid=$($a.Guid)",
    "/DExeName=$($a.Exe)", "/DSourceDir=$release", "/DOutputDir=$out",
    "/DOutputBase=$($a.Base)-Setup-$version", "/DIconFile=$(Join-Path $dir 'windows\runner\resources\app_icon.ico')"
  )
  for ($i = 0; $i -lt $a.Schemes.Count; $i++) { $defines += "/DScheme$($i + 1)=$($a.Schemes[$i])" }
  # No vc_redist in the installer any more (owner, 2026-12-11: "I don't want restart"):
  # Microsoft's runtime installer can need a Windows restart. The program carries
  # its own runtime DLLs ($crtNames) and the helper and launcher have it built in.
  Invoke-Native { & $iscc /Q @defines (Join-Path $root 'installer\vesopa-app.iss') } "Inno Setup ($key)"

  $setup = Join-Path $out "$($a.Base)-Setup-$version.exe"
  Invoke-Sign @($setup)
  if ($Publish -and -not $AllowUnsigned) {
    foreach ($file in @((Join-Path $release $a.Exe), $setup)) {
      $signature = Get-AuthenticodeSignature -FilePath $file
      if ($signature.Status -ne 'Valid') { throw "$file is not properly signed ($($signature.Status)); nothing was published." }
    }
  }
  $signed = (Get-AuthenticodeSignature $setup).Status -eq 'Valid'
  $mb = '{0:N1}' -f ((Get-Item $setup).Length / 1MB)
  Write-Host "    $setup ($mb MB, $(if ($signed) { 'signed' } else { 'unsigned' }))" -ForegroundColor Green
  $built += [pscustomobject]@{ App = $key; Version = $version; File = $setup; Signed = $signed }
}

if ($Publish) {
  foreach ($b in $built) {
    $pyArgs = @('tool/publish_installers.py', $b.App, $b.Version, $b.File)
    if ($b.Signed) { $pyArgs += '--signed' }
    elseif ($AllowUnsigned) { $pyArgs += '--allow-unsigned' }
    if ($Notes) { $pyArgs += @('--notes', $Notes) }
    Push-Location $root
    try { Invoke-Native { & python @pyArgs } "publishing $($b.App) $($b.Version)" } finally { Pop-Location }
  }
  Write-Host ''
  Write-Host 'Done. Download them at https://admin.vesopa.com/downloads' -ForegroundColor Green
} else {
  Write-Host ''
  Write-Host "Built in $out. Add -Publish to put them on admin.vesopa.com/downloads." -ForegroundColor Green
}
