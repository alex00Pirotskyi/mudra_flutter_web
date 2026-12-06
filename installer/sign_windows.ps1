$ErrorActionPreference = 'Stop'
foreach ($name in @('WINDOWS_SIGNING_PFX_BASE64','WINDOWS_SIGNING_PFX_PASSWORD')) {
  if ([string]::IsNullOrWhiteSpace([Environment]::GetEnvironmentVariable($name))) { throw "Missing secret: $name" }
}
$pfx = Join-Path $env:RUNNER_TEMP ('mudra-sign-' + [guid]::NewGuid().ToString() + '.pfx')
$imported = @()
try {
  [IO.File]::WriteAllBytes($pfx, [Convert]::FromBase64String($env:WINDOWS_SIGNING_PFX_BASE64))
  $pass = ConvertTo-SecureString $env:WINDOWS_SIGNING_PFX_PASSWORD -AsPlainText -Force
  $imported = @(Import-PfxCertificate -FilePath $pfx -CertStoreLocation Cert:\CurrentUser\My -Password $pass)
  Remove-Item $pfx -Force
  Remove-Item Env:WINDOWS_SIGNING_PFX_BASE64,Env:WINDOWS_SIGNING_PFX_PASSWORD -ErrorAction SilentlyContinue
  $candidates = @($imported | Where-Object {
    $_.HasPrivateKey -and ($_.EnhancedKeyUsageList.ObjectId.Value -contains '1.3.6.1.5.5.7.3.3') -and $_.NotAfter -gt (Get-Date)
  })
  if ($candidates.Count -ne 1) { throw 'Exactly one valid code-signing certificate with its private key is required.' }
  $cert = $candidates[0]
  $chain = [System.Security.Cryptography.X509Certificates.X509Chain]::new()
  try {
    $chain.ChainPolicy.RevocationMode = [System.Security.Cryptography.X509Certificates.X509RevocationMode]::Online
    if (-not $chain.Build($cert)) { throw 'Certificate trust or revocation verification failed.' }
  } finally { $chain.Dispose() }
  $env:MUDRA_SIGN_THUMBPRINT = $cert.Thumbprint
  $tool = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\*\x64\signtool.exe" | Sort-Object FullName | Select-Object -Last 1
  if (-not $tool) { throw 'Windows SDK SignTool is required.' }
  $env:MUDRA_SIGNTOOL = $tool.FullName
  & (Join-Path $PSScriptRoot 'build.ps1') -Signed
  & (Join-Path $PSScriptRoot 'smoke-test.ps1') -Signed
  $root = Split-Path -Parent $PSScriptRoot
  $setup = Join-Path $root 'dist\MudraBridgeSetup.exe'
  $hash = (Get-FileHash $setup -Algorithm SHA256).Hash.ToLowerInvariant()
  "$hash *MudraBridgeSetup.exe" | Set-Content (Join-Path $root 'dist\MudraBridgeSetup.sha256') -Encoding ascii
} finally {
  Remove-Item $pfx -Force -ErrorAction SilentlyContinue
  Remove-Item Env:WINDOWS_SIGNING_PFX_BASE64,Env:WINDOWS_SIGNING_PFX_PASSWORD,Env:MUDRA_SIGN_THUMBPRINT,Env:MUDRA_SIGNTOOL -ErrorAction SilentlyContinue
  foreach ($item in $imported) {
    if ($item.HasPrivateKey) { Remove-Item ("Cert:\CurrentUser\My\" + $item.Thumbprint) -DeleteKey -ErrorAction SilentlyContinue }
  }
}
