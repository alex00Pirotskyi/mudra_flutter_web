# Inspect the certificate's actual EKU extension, not PowerShell's
# version-dependent EnhancedKeyUsageList adapter.
function Test-MudraCodeSigningEku {
  param([System.Security.Cryptography.X509Certificates.X509Certificate2]$Certificate)
  foreach ($extension in $Certificate.Extensions) {
    if ($extension.Oid.Value -eq '2.5.29.37') {
      $eku = [System.Security.Cryptography.X509Certificates.X509EnhancedKeyUsageExtension]::new($extension, $extension.Critical)
      foreach ($oid in $eku.EnhancedKeyUsages) {
        if ($oid.Value -eq '1.3.6.1.5.5.7.3.3') { return $true }
      }
    }
  }
  return $false
}

function Get-MudraLocalCertificate {
  param(
    [string]$Thumbprint = $env:MUDRA_LOCAL_CERT_THUMBPRINT,
    [string]$PublicCertificatePath = (Join-Path ([Environment]::GetFolderPath('Desktop')) 'MudraBridge.cer')
  )
  $source = 'current-user certificate store'
  if (-not $Thumbprint -and (Test-Path -LiteralPath $PublicCertificatePath -PathType Leaf)) {
    $public = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($PublicCertificatePath)
    try { $Thumbprint = $public.Thumbprint }
    finally { $public.Dispose() }
    $source = $PublicCertificatePath
  }
  if ($Thumbprint) {
    $Thumbprint = $Thumbprint.Trim() -replace '\s',''
    if ($Thumbprint -notmatch '^[0-9A-Fa-f]{40}$') { throw 'Invalid certificate thumbprint.' }
    $selected = Get-Item -LiteralPath "Cert:\CurrentUser\My\$Thumbprint" -ErrorAction SilentlyContinue
    if (-not $selected) {
      throw "Certificate $Thumbprint was not found in Cert:\CurrentUser\My. Use the same Windows account that created it, or import your existing MudraBridge.pfx into that account's Personal certificate store."
    }
  } else {
    $candidates = @(Get-ChildItem Cert:\CurrentUser\My | Where-Object {
      $_.Subject -eq 'CN=Mudra Bridge' -and $_.HasPrivateKey -and
      $_.NotBefore -le (Get-Date) -and $_.NotAfter -gt (Get-Date) -and
      (Test-MudraCodeSigningEku -Certificate $_)
    })
    if ($candidates.Count -ne 1) {
      throw "Found $($candidates.Count) eligible Mudra Bridge certificates. Export the intended public certificate as MudraBridge.cer on your Desktop, or set MUDRA_LOCAL_CERT_THUMBPRINT. A private key must exist in your current-user Personal store."
    }
    $selected = $candidates[0]
  }
  if ($selected.Subject -ne 'CN=Mudra Bridge' -or $selected.Subject -ne $selected.Issuer) {
    throw 'The selected certificate is not the expected self-signed CN=Mudra Bridge certificate.'
  }
  if (-not $selected.HasPrivateKey) {
    throw 'Selected certificate has no private key. Import your existing MudraBridge.pfx into the current-user Personal certificate store.'
  }
  $now = Get-Date
  if ($selected.NotBefore -gt $now -or $selected.NotAfter -le $now) {
    throw 'Selected certificate is outside its validity period.'
  }
  if (-not (Test-MudraCodeSigningEku -Certificate $selected)) {
    throw 'Selected certificate does not permit code signing.'
  }
  Write-Host "Using certificate $($selected.Subject) [$($selected.Thumbprint)] selected via $source"
  return $selected
}
