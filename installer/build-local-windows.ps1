param([Parameter(Mandatory=$true)][ValidatePattern('^[a-f0-9]{40}$')][string]$Revision)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
# The Desktop CER identifies the intended certificate; the private key stays
# in the current user's Personal store. Never read the PFX or alter trust roots.
. (Join-Path $PSScriptRoot 'select-local-certificate.ps1')
$cert = Get-MudraLocalCertificate
$tool = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\*\x64\signtool.exe" -ErrorAction SilentlyContinue | Sort-Object FullName | Select-Object -Last 1
if (-not $tool) { throw 'Windows SDK SignTool is required; install it through Visual Studio Installer.' }
$env:MUDRA_SIGNTOOL = $tool.FullName
$env:MUDRA_SIGN_THUMBPRINT = $cert.Thumbprint
$env:GITHUB_SHA = $Revision
try {
  Push-Location (Join-Path $root 'bridge')
  try {
    if (-not (Test-Path 'windows\CMakeLists.txt')) {
      & flutter create --platforms=windows --project-name mudra_bridge .
      if ($LASTEXITCODE -ne 0) { throw 'Flutter Windows project generation failed.' }
    }
    & flutter pub get
    if ($LASTEXITCODE -ne 0) { throw 'Flutter dependency setup failed.' }
    & flutter test test/discovery_test.dart test/bridge_screen_test.dart
    if ($LASTEXITCODE -ne 0) { throw 'Bridge discovery or UI tests failed.' }
    & flutter build windows --release "--dart-define=BRIDGE_REVISION=$Revision"
    if ($LASTEXITCODE -ne 0) { throw 'Flutter Windows build failed.' }
  } finally { Pop-Location }
  & (Join-Path $PSScriptRoot 'build.ps1') -LocalDemo
} finally {
  Remove-Item Env:MUDRA_SIGNTOOL,Env:MUDRA_SIGN_THUMBPRINT -ErrorAction SilentlyContinue
}
