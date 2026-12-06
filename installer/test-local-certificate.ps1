$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'select-local-certificate.ps1')
$folder = Join-Path $env:RUNNER_TEMP ('mudra-cert-test-' + [guid]::NewGuid().ToString())
$created = @()
try {
  New-Item -ItemType Directory -Path $folder | Out-Null
  # Reproduce the developer's certificate-generation commands and ambiguous names.
  foreach ($i in 1,2) {
    $created += New-SelfSignedCertificate -Type CodeSigningCert -Subject 'CN=Mudra Bridge' -CertStoreLocation 'Cert:\CurrentUser\My' -KeyExportPolicy Exportable -KeyLength 2048 -HashAlgorithm SHA256
  }
  $cer = Join-Path $folder 'MudraBridge.cer'
  Export-Certificate -Cert $created[1] -FilePath $cer | Out-Null
  $selected = Get-MudraLocalCertificate -Thumbprint '' -PublicCertificatePath $cer
  if ($selected.Thumbprint -ne $created[1].Thumbprint -or -not $selected.HasPrivateKey) { throw 'Public CER did not select the intended private key.' }
  $selected = Get-MudraLocalCertificate -Thumbprint $created[0].Thumbprint -PublicCertificatePath $cer
  if ($selected.Thumbprint -ne $created[0].Thumbprint) { throw 'Explicit thumbprint did not take precedence.' }
  $rejected = $false
  try { Get-MudraLocalCertificate -Thumbprint '' -PublicCertificatePath (Join-Path $folder 'absent.cer') | Out-Null }
  catch { $rejected = $true }
  if (-not $rejected) { throw 'Ambiguous certificate selection was not rejected.' }
  Write-Host 'Local certificate selection tests passed.'
} finally {
  foreach ($certificate in $created) {
    Remove-Item -LiteralPath "Cert:\CurrentUser\My\$($certificate.Thumbprint)" -DeleteKey -ErrorAction SilentlyContinue
  }
  Remove-Item -LiteralPath $folder -Recurse -Force -ErrorAction SilentlyContinue
}
