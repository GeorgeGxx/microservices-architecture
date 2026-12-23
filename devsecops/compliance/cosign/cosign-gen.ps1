$ErrorActionPreference = 'Stop'

$keyDir = Join-Path $env:USERPROFILE '.config\cosign'
$keyPrefix = Join-Path $keyDir 'msa-manifest-20261104'
$privateKey = "$keyPrefix.key"
$backupDir = if ($env:COSIGN_BACKUP_DIR) {
    [System.IO.Path]::GetFullPath($env:COSIGN_BACKUP_DIR)
} else {
    Join-Path $keyDir 'backups'
}
$repositoryRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
$externalPublicKey = "$keyPrefix.pub"
$manifest = Join-Path $PSScriptRoot 'supply-chain-manifest.json'
$publicKey = Join-Path $PSScriptRoot 'supply-chain-manifest.pub'
$bundle = Join-Path $PSScriptRoot 'supply-chain-manifest.sigstore.json'
$derivedPublicKey = Join-Path $env:TEMP "cosign-derived-$([guid]::NewGuid().ToString('N')).pub"

$cosignCommand = Get-Command cosign -ErrorAction SilentlyContinue
if (-not $cosignCommand) {
    $cosignCommand = Get-Command cosign-windows-amd64 -ErrorAction SilentlyContinue
}
if (-not $cosignCommand) {
    $cosignCommand = Get-Command cosign-windows-amd64.exe -ErrorAction SilentlyContinue
}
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
if (-not (Test-Path -LiteralPath $manifest)) {
    throw "Manifest not found: $manifest"
}

New-Item -ItemType Directory -Force -Path $keyDir | Out-Null

try {
    if (-not (Test-Path -LiteralPath $privateKey)) {
        if (Test-Path -LiteralPath $externalPublicKey) {
            throw "The public key exists without its private key: $externalPublicKey. Restore the matching private key before signing."
        }

        throw "Private key not found: $privateKey. This script will not silently create a new signing identity. Restore the matching private key or explicitly generate and provision a replacement key."
    }

    # Keep one immutable backup per key fingerprint. Never overwrite an existing backup.
    $privateKeyHash = (Get-FileHash -LiteralPath $privateKey -Algorithm SHA256).Hash.ToLowerInvariant()
    $backupFile = Join-Path $backupDir "$(Split-Path -LeafBase $privateKey)-$($privateKeyHash.Substring(0, 16)).key"
    $backupRelativePath = [System.IO.Path]::GetRelativePath($repositoryRoot, [System.IO.Path]::GetFullPath($backupDir))
    if (-not [System.IO.Path]::IsPathRooted($backupRelativePath) -and
        ($backupRelativePath -eq '.' -or -not $backupRelativePath.StartsWith("..$([System.IO.Path]::DirectorySeparatorChar)", [System.StringComparison]::Ordinal))) {
        throw 'Set COSIGN_BACKUP_DIR to a location outside the repository; private-key backups must never be placed in source control.'
    }
    New-Item -ItemType Directory -Force -Path $backupDir | Out-Null

    if ($IsWindows) {
        $identity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
        $currentUserSid = $identity.User.Value
        & icacls.exe $backupDir /inheritance:r /grant:r "*$currentUserSid`:(OI)(CI)F" '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Could not restrict access to the Cosign key backup directory: $backupDir" }
    } else {
        & chmod 700 $backupDir
        if ($LASTEXITCODE -ne 0) { throw "Could not restrict access to the Cosign key backup directory: $backupDir" }
    }

    if (Test-Path -LiteralPath $backupFile -PathType Leaf) {
        $backupHash = (Get-FileHash -LiteralPath $backupFile -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($backupHash -ne $privateKeyHash) {
            throw "The existing Cosign key backup failed its fingerprint check: $backupFile"
        }
        Write-Host "Verified existing private-key backup: $backupFile" -ForegroundColor Green
    } else {
        Copy-Item -LiteralPath $privateKey -Destination $backupFile -ErrorAction Stop
        $backupHash = (Get-FileHash -LiteralPath $backupFile -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($backupHash -ne $privateKeyHash) {
            throw "The Cosign private-key backup failed its fingerprint check: $backupFile"
        }
        Write-Host "Created and verified private-key backup: $backupFile" -ForegroundColor Green
    }
    if ($IsWindows) {
        & icacls.exe $backupFile /inheritance:r /grant:r "*$currentUserSid`:F" '*S-1-5-18:F' '*S-1-5-32-544:F' | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Could not restrict access to the Cosign private-key backup: $backupFile" }
    } else {
        & chmod 600 $backupFile
        if ($LASTEXITCODE -ne 0) { throw "Could not restrict access to the Cosign private-key backup: $backupFile" }
    }

    & $cosignCommand.Source public-key --key $privateKey --outfile $derivedPublicKey
    if ($LASTEXITCODE -ne 0) { throw 'Could not derive a public key from the private key.' }

    if (Test-Path -LiteralPath $externalPublicKey) {
        $storedHash = (Get-FileHash -LiteralPath $externalPublicKey -Algorithm SHA256).Hash
        $derivedHash = (Get-FileHash -LiteralPath $derivedPublicKey -Algorithm SHA256).Hash
        if ($storedHash -ne $derivedHash) {
            throw "The private key does not match its stored public key: $externalPublicKey"
        }
    }
    else {
        Copy-Item -LiteralPath $derivedPublicKey -Destination $externalPublicKey
    }

    if (Test-Path -LiteralPath $publicKey) {
        $publishedHash = (Get-FileHash -LiteralPath $publicKey -Algorithm SHA256).Hash
        $derivedHash = (Get-FileHash -LiteralPath $derivedPublicKey -Algorithm SHA256).Hash
        if ($publishedHash -ne $derivedHash) {
            throw "The manifest public key differs from the private key. Review and provision '$publicKey' deliberately before signing."
        }
    }
    else {
        Copy-Item -LiteralPath $derivedPublicKey -Destination $publicKey
    }

    & $cosignCommand.Source sign-blob --yes --key $privateKey --bundle $bundle $manifest
    if ($LASTEXITCODE -ne 0) { throw 'Manifest signing failed.' }

    & $cosignCommand.Source verify-blob --key $publicKey --bundle $bundle --insecure-ignore-tlog=true $manifest
    if ($LASTEXITCODE -ne 0) { throw 'Manifest signature verification failed.' }

    'Manifest signature verified.'
}
finally {
    Remove-Item -LiteralPath $derivedPublicKey -Force -ErrorAction SilentlyContinue
}
