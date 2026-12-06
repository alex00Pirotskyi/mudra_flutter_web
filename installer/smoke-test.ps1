$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$setup = Join-Path $root 'dist\MudraBridgeSetup.exe'
$target = Join-Path $env:RUNNER_TEMP 'mudra-installer-smoke'
$log = Join-Path $env:RUNNER_TEMP 'mudra-install.log'
$p = Start-Process -FilePath $setup -ArgumentList @('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART',"/DIR=`"$target`"","/LOG=`"$log`"") -Wait -PassThru
if ($p.ExitCode -ne 0) { Get-Content $log -ErrorAction SilentlyContinue; throw "Installation failed: $($p.ExitCode)" }
foreach ($file in @('mudra_bridge.exe','flutter_windows.dll','msvcp140.dll','vcruntime140.dll','vcruntime140_1.dll','data\icudtl.dat','unins000.exe')) {
  if (-not (Test-Path (Join-Path $target $file))) { throw "Missing installed file: $file" }
}
$p = Start-Process -FilePath (Join-Path $target 'unins000.exe') -ArgumentList @('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART') -Wait -PassThru
if ($p.ExitCode -ne 0) { throw "Uninstall failed: $($p.ExitCode)" }
if (Test-Path (Join-Path $target 'mudra_bridge.exe')) { throw 'Uninstall did not remove the application.' }
Write-Host 'Installer and uninstaller smoke test passed.'
