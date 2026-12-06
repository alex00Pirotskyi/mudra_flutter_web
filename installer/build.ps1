param([switch]$Signed,[switch]$LocalDemo)
if ($Signed -and $LocalDemo) { throw 'Choose only one signing mode.' }
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$release = Join-Path $root 'bridge\build\windows\x64\runner\Release'
$dist = Join-Path $root 'dist'
if (-not (Test-Path (Join-Path $release 'mudra_bridge.exe'))) { throw 'Build the Windows bridge first.' }
if (-not (Test-Path (Join-Path $release 'flutter_windows.dll'))) { throw 'Missing Flutter engine.' }
if (-not (Test-Path (Join-Path $release 'data\icudtl.dat'))) { throw 'Missing Flutter data.' }

# Bundle the app-local, redistributable x64 C++ runtime from Visual Studio.
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (-not $vs) { throw 'Visual Studio C++ toolchain not found.' }
$redist = Join-Path $vs 'VC\Redist\MSVC'
$crt = Get-ChildItem $redist -Directory | Where-Object { $_.Name -match '^\d+(\.\d+){1,3}$' } | Sort-Object { [version]$_.Name } -Descending | ForEach-Object {
  Get-ChildItem (Join-Path $_.FullName 'x64') -Directory -Filter 'Microsoft.VC*.CRT' -ErrorAction SilentlyContinue
} | Select-Object -First 1
if (-not $crt) { throw 'Visual C++ redistributable files not found.' }
Copy-Item (Join-Path $crt.FullName '*.dll') -Destination $release -Force
foreach ($dll in @('msvcp140.dll','vcruntime140.dll','vcruntime140_1.dll')) {
  if (-not (Test-Path (Join-Path $release $dll))) { throw "Missing runtime $dll" }
}

$iscc = Get-Command ISCC.exe -ErrorAction SilentlyContinue
if ($iscc) { $compiler = $iscc.Source }
else {
  $compiler = Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6\ISCC.exe'
  if (-not (Test-Path $compiler)) {
    if ($env:GITHUB_ACTIONS -eq 'true') {
      & choco install innosetup -y --no-progress
      if ($LASTEXITCODE -ne 0) { throw 'Could not install Inno Setup.' }
    }
    if (-not (Test-Path $compiler)) { throw 'Install Inno Setup 6 to create the installer.' }
  }
}
$revision = $env:GITHUB_SHA
if (-not $revision) { $revision = (git -C $root rev-parse HEAD).Trim() }
if ($revision -notmatch '^[a-f0-9]{40}$') { throw 'Invalid build revision' }
$revisionArg = '/DBridgeRevision=' + $revision.Substring(0,12)
if ($LocalDemo) {
  $signtool = $env:MUDRA_SIGNTOOL
  $thumb = $env:MUDRA_SIGN_THUMBPRINT
  if (-not $signtool -or -not (Test-Path $signtool) -or $thumb -notmatch '^[0-9A-Fa-f]{40}$') { throw 'Local signing tool and certificate required.' }
  function Sign-LocalDemo([string]$file) {
    & $signtool sign /fd SHA256 /sha1 $thumb /tr https://timestamp.digicert.com /td SHA256 $file
    if ($LASTEXITCODE -ne 0) { throw "Signing failed: $file" }
    $signature = Get-AuthenticodeSignature -FilePath $file
    # Self-signed publisher trust is not established. Do not install a root or
    # silently accept digest errors, invalid certificates or missing signatures.
    $expectedUntrusted = $signature.Status -eq 'NotTrusted' -or ($signature.Status -eq 'UnknownError' -and $signature.StatusMessage -match '0x800B0109|root certificate.*not trusted|certificate chain.*not trusted')
    if (-not $signature.SignerCertificate -or $signature.SignerCertificate.Thumbprint -ne $thumb -or -not $signature.TimeStamperCertificate -or ($signature.Status -ne 'Valid' -and -not $expectedUntrusted)) {
      throw "Unexpected signature status on ${file}: $($signature.Status) $($signature.StatusMessage)"
    }
    Write-Host "Signed with local test certificate: $file ($($signature.Status))"
  }
  Sign-LocalDemo (Join-Path $release 'mudra_bridge.exe')
}
if ($Signed) {
  $signtool = $env:MUDRA_SIGNTOOL
  $thumb = $env:MUDRA_SIGN_THUMBPRINT
  if (-not $signtool -or -not (Test-Path $signtool) -or $thumb -notmatch '^[0-9A-Fa-f]{40}$') { throw 'Signing tool and certificate required.' }
  function Assert-TrustedSignature([string]$path, [bool]$ourPublisher) {
    $s = Get-AuthenticodeSignature -FilePath $path
    if ($s.Status -ne 'Valid' -or ($ourPublisher -and ($s.SignerCertificate.Thumbprint -ne $thumb -or -not $s.TimeStamperCertificate))) { throw "Invalid or untimestamped signature: $path" }
  }
  # Keep valid vendor signatures on redistributable libraries.
  foreach ($target in (Get-ChildItem $release -Recurse -File | Where-Object { $_.Extension -in '.exe','.dll' })) {
    $existing = Get-AuthenticodeSignature -FilePath $target.FullName
    $own = $target.Name -eq 'mudra_bridge.exe' -or $existing.Status -ne 'Valid'
    if ($own) {
      & $signtool sign /fd SHA256 /sha1 $thumb /tr https://timestamp.digicert.com /td SHA256 $target.FullName
      if ($LASTEXITCODE -ne 0) { throw "Signing failed: $($target.FullName)" }
    }
    Assert-TrustedSignature $target.FullName $own
  }
  # Inno signs setup, temporary setup copies and the uninstaller.
  $command = '/Smudra=$q' + $signtool + '$q sign /fd SHA256 /sha1 ' + $thumb + ' /tr https://timestamp.digicert.com /td SHA256 $f'
  & $compiler $revisionArg '/DSignedRelease' $command (Join-Path $PSScriptRoot 'mudra_bridge.iss')
} else {
  & $compiler $revisionArg (Join-Path $PSScriptRoot 'mudra_bridge.iss')
}
if ($LASTEXITCODE -ne 0) { throw "Inno Setup failed: $LASTEXITCODE" }
$setup = Join-Path $dist 'MudraBridgeSetup.exe'
if (-not (Test-Path $setup)) { throw 'Setup executable not created.' }
if ($Signed) { Assert-TrustedSignature $setup $true }
if ($LocalDemo) { Sign-LocalDemo $setup }
Get-FileHash $setup -Algorithm SHA256
