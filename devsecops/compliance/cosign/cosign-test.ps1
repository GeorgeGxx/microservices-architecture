$ErrorActionPreference = 'Stop'

$privateKey = Join-Path $env:USERPROFILE '.config\cosign\msa-manifest-20261104.key'
$publicKey = Join-Path $PSScriptRoot 'supply-chain-manifest.pub'
$derivedPublicKey = Join-Path $env:TEMP "cosign-derived-$([guid]::NewGuid().ToString('N')).pub"

$cosignCommand = Get-Command cosign -ErrorAction SilentlyContinue
if (-not $cosignCommand) { $cosignCommand = Get-Command cosign-windows-amd64 -ErrorAction SilentlyContinue }
if (-not $cosignCommand) { $cosignCommand = Get-Command cosign-windows-amd64.exe -ErrorAction SilentlyContinue }
if (-not $cosignCommand) {
    $wingetPackageRoot = Join-Path $env:USERPROFILE 'AppData\Local\Microsoft\WinGet\Packages'
    $cosignExecutable = Get-ChildItem -LiteralPath $wingetPackageRoot -Directory -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -like 'Sigstore.Cosign_*' } |
        ForEach-Object { Join-Path $_.FullName 'cosign-windows-amd64.exe' } |
        Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } |
        Select-Object -First 1
    if ($cosignExecutable) { $cosignCommand = [pscustomobject]@{ Source = $cosignExecutable } }
}
if (-not $cosignCommand) {
    throw 'Cosign was not found on PATH. Add cosign or cosign-windows-amd64.exe to PATH.'
}
if (-not (Test-Path -LiteralPath $privateKey)) {
    throw "Private key not found: $privateKey"
}
if (-not (Test-Path -LiteralPath $publicKey)) {
    throw "Public key not found: $publicKey. Run .\cosign-gen.ps1 to restore it and sign the manifest."
}

try {
    & $cosignCommand.Source public-key --key $privateKey --outfile $derivedPublicKey
    if ($LASTEXITCODE -ne 0) { throw 'Could not derive a public key from the private key.' }

    $expectedHash = (Get-FileHash -LiteralPath $publicKey -Algorithm SHA256).Hash
    $derivedHash = (Get-FileHash -LiteralPath $derivedPublicKey -Algorithm SHA256).Hash
    if ($expectedHash -ne $derivedHash) {
        throw 'The private key does not match supply-chain-manifest.pub.'
    }

    'The private key matches supply-chain-manifest.pub.'
}
finally {
    Remove-Item -LiteralPath $derivedPublicKey -Force -ErrorAction SilentlyContinue
}
