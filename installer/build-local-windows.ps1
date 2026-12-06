param([Parameter(Mandatory=$true)][ValidatePattern('^[a-f0-9]{40}$')][string]$Revision)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
# Use the current Windows user's existing certificate/private key. Never import
# the Desktop PFX or alter a trust store.
$certs = @(Get-ChildItem Cert:\CurrentUser\My | Where-Object {
  $_.Subject -eq 'CN=Mudra Bridge' -and $_.HasPrivateKey -and
  $_.NotBefore -le (Get-Date) -and $_.NotAfter -gt (Get-Date) -and
  ($_.EnhancedKeyUsageList.ObjectId.Value -contains '1.3.6.1.5.5.7.3.3')
})
if ($env:MUDRA_LOCAL_CERT_THUMBPRINT) {
  $certs = @($certs | Where-Object { $_.Thumbprint -eq $env:MUDRA_LOCAL_CERT_THUMBPRINT })
}
if ($certs.Count -ne 1) {
  throw 'Expected exactly one current-user code-signing certificate CN=Mudra Bridge with its private key. If multiple exist, set MUDRA_LOCAL_CERT_THUMBPRINT to the intended thumbprint.'
}
if ($certs[0].Subject -ne $certs[0].Issuer) { throw 'This local demo path expects the self-signed Mudra Bridge certificate.' }
$tool = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\*\x64\signtool.exe" -ErrorAction SilentlyContinue | Sort-Object FullName | Select-Object -Last 1
if (-not $tool) { throw 'Windows SDK SignTool is required; install it through Visual Studio Installer.' }
$env:MUDRA_SIGNTOOL = $tool.FullName
$env:MUDRA_SIGN_THUMBPRINT = $certs[0].Thumbprint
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
    & flutter test test/discovery_test.dart
    if ($LASTEXITCODE -ne 0) { throw 'Device discovery tests failed.' }
    & flutter build windows --release "--dart-define=BRIDGE_REVISION=$Revision"
    if ($LASTEXITCODE -ne 0) { throw 'Flutter Windows build failed.' }
  } finally { Pop-Location }
  & (Join-Path $PSScriptRoot 'build.ps1') -LocalDemo
} finally {
  Remove-Item Env:MUDRA_SIGNTOOL,Env:MUDRA_SIGN_THUMBPRINT -ErrorAction SilentlyContinue
}
