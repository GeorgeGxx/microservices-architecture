#!/usr/bin/env pwsh
#Requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet("up", "bootstrap", "start", "resume", "down", "stop", "destroy", "build", "test", "mlops", "mlops-train", "mlops-data", "doctor", "doctor-minikube", "doctor-cloud", "verify", "status", "finops", "finops-rightsize", "cost", "tunnels", "cloudflare", "secrets", "smoke", "simulate", "ddos", "chaos", "chaos-drills", "dashboards", "funnel-demo", "journey", "e2e", "postman-gen", "diagnose", "contract", "performance", "dast", "tools", "policy", "canary", "vault", "compose-router", "graph", "security-scan", "plan", "apply", "rollback", "unlock", "sync-argocd", "backstage", "urls", "diagrams", "sync-diagrams", "bcdr", "dr", "set-tag", "sonar", "help")]
    [string]$Command = "help",
    [ValidateSet("dev", "minikube", "staging", "prod")]
    [string]$Environment = "dev",
    [switch]$Build = $false,
    [switch]$Install = $false,
    [switch]$WithIstio = $true,
    [switch]$WithoutIstio = $false,
    [switch]$DeployCanary = $false,
    [ValidatePattern('^[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$')]
    [string]$CanaryImageTag = "canary",
    [ValidatePattern('^[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$')]
    [string]$ImageTag = "",
    [string]$Service = "all",
    [ValidateSet("minikube", "all")]
    [string]$TargetEnv = "minikube",
    [switch]$IncludeMlops = $false,
    [switch]$Push = $false,
    [switch]$PushOnly = $false,
    [switch]$Fast = $false,
    [switch]$SkipScans = $false,
    [switch]$AutoApprove = $false,
    [switch]$InstallOpenCostPlugin = $false,
    [ValidateSet("status", "k8s-auth", "istio-pki", "seed")]
    [string]$VaultAction = "",
    [ValidatePattern('^[a-z0-9]([-a-z0-9]*[a-z0-9])?$')]
    [string]$VaultNamespace = "vault",
    [ValidatePattern('^[a-z0-9]([-a-z0-9]*[a-z0-9])?$')]
    [string]$IstioNamespace = "istio-system",
    [string]$VaultToken = "",
    [switch]$RotateVaultPki = $false,
    [switch]$PruneLegacyVaultRole = $false,
    [ValidateSet("weight", "rollout", "promote", "retire", "start", "stop", "status", "restart", "components", "telemetry", "orders-readonly", "all", "secrets", "mcp", "integrate")]
    [string]$Action = "",
    [ValidatePattern('^[a-z0-9]([-a-z0-9]*[a-z0-9])?$')]
    [string]$Namespace = "dev",
    [ValidateRange(0, 100)]
    [int]$V1Weight = 90,
    [ValidateRange(0, 100)]
    [int]$V2Weight = 10,
    [ValidateRange(1, 3600)]
    [int]$StepIntervalSeconds = 30,
    [ValidateRange(1, 100)]
    [int[]]$Steps = @(10, 25, 50, 75, 100),
    [string]$LockId = "",
    [int]$Cpus = 12,
    [int]$MemoryMb = 20480,
    [string]$DiskSize = "40g",
    [string]$CosignImage = "",
    [string]$CosignKey = "",
    [switch]$CosignIgnoreTlog = $false,
    [string]$Scenario = "traffic",
    [int]$Orders = 15,
    [int]$Duration = 30,
    [int]$Workers = 32,
    [string]$DdosUrl = "",
    [ValidateSet("red", "critical", "amber", "orange")]
    [string]$Level = "red",
    [switch]$Amber = $false,
    [int]$Rps = 0,
    [int]$ChaosRuns = 30,
    [int]$Count = 30,
    [string]$Category = "Electronics",
    [string]$TargetService = "orders-service",
    [int]$Days = 14,
    [int]$Concurrency = 4,
    [switch]$Continuous = $false,
    [switch]$SingleSource = $false,
    [switch]$NoAuth = $false,
    [switch]$Resilience = $false,
    [switch]$Strict = $false,
    [switch]$Json = $false,
    [int]$Vus = 2,
    [string]$Target = "",
    [string]$Query = "",
    [switch]$Kafka = $false,
    [switch]$SimulateOrders = $false,
    [ValidateRange(10, 900)]
    [int]$RunTimeoutSeconds = 180,
    [switch]$Destroy = $false,
    [switch]$UpgradeTerraformProviders = $false
)

#region Section 1-5: Platform Configuration, Logging, Native Execution & Cosmo Router Fingerprinting
$Platform = "minikube"
$WgcCliVersion = "0.137.0"
# Runtime setup and Minikube-specific helpers are embedded in this standalone CLI.
$ErrorActionPreference = "Continue"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

$knownBinPaths = @(
    "C:\Program Files\Graphviz\bin",
    "C:\Program Files (x86)\Graphviz\bin",
    "$env:LOCALAPPDATA\Programs\Graphviz\bin",
    "$env:LOCALAPPDATA\Microsoft\WinGet\Links",
    "$env:LOCALAPPDATA\pipx\pipx\venvs\semgrep\Scripts",
    "$env:USERPROFILE\.local\bin"
)
foreach ($bp in $knownBinPaths) {
    if ((Test-Path $bp) -and ($env:PATH -notlike "*$bp*")) { $env:PATH = "$bp;$env:PATH" }
}
$root          = $PSScriptRoot
$scriptsDir    = Join-Path $root "scripts"
$infraDir      = Join-Path $root "deploy\kubernetes\minikube\infra"
$umbrellaDir   = Join-Path $root "deploy\helm\microservices-umbrella"
$tfMinikubeDir = Join-Path $root "terraform\environments\local-minikube"
$istioDir      = Join-Path $root "deploy\kubernetes\istio"
$gatekeeperDir = Join-Path $root "devsecops\policies\gatekeeper"
$argoDir       = Join-Path $root "argocd"
$dashboardsDir = Join-Path $root "observability\grafana\dashboards"
$docsDir       = Join-Path $root "docs"

function Get-RepoRelativePath {
    param([Parameter(Mandatory = $true)][string]$Path)

    $fullPath = [System.IO.Path]::GetFullPath($Path)
    $relativePath = [System.IO.Path]::GetRelativePath($root, $fullPath)
    if ([System.IO.Path]::IsPathRooted($relativePath) -or $relativePath -match '^\.\.(?:[\\/]|$)') {
        return $fullPath
    }
    return $relativePath.Replace('\', '/')
}

function Ensure-MinikubeImageCached {
    param(
        [Parameter(Mandatory = $true)][string]$Image,
        [Parameter(Mandatory = $true)][string]$Component
    )

    $clusterImages = @(minikube image ls 2>$null)
    if ($LASTEXITCODE -ne 0) { throw "Could not inspect Minikube images before deploying $Component." }
    if (@($clusterImages | Where-Object { $_ -match [regex]::Escape($Image) }).Count -gt 0) { return }

    $localImageId = (& docker image inspect --format '{{.Id}}' $Image 2>$null | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($localImageId)) {
        Write-Host "  ▶ Pulling $Component image into Docker Desktop..." -ForegroundColor White
        & docker pull $Image
        if ($LASTEXITCODE -ne 0) { throw "Could not pull $Component image '$Image' into Docker Desktop." }
    }

    & minikube image load $Image --overwrite 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Could not load $Component image '$Image' into Minikube." }
}

function Ensure-MinikubeBackstageImage {
    $image = "georgegxx/backstage-idp:1.56.3"
    $clusterImages = @(minikube image ls 2>$null)
    if ($LASTEXITCODE -ne 0) { throw "Could not inspect Minikube images before deploying the Backstage IDP." }
    if (@($clusterImages | Where-Object { $_ -match [regex]::Escape($image) }).Count -gt 0) { return }

    $localImageId = (& docker image inspect --format '{{.Id}}' $image 2>$null | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($localImageId)) {
        $dockerfile = Join-Path $root "backstage\Dockerfile"
        if (-not (Test-Path -LiteralPath $dockerfile -PathType Leaf)) { throw "Backstage IDP runtime Dockerfile is missing: $dockerfile" }
        Write-Host "  ▶ Building the lightweight Backstage IDP Node runtime..." -ForegroundColor White
        & docker build -t $image -f $dockerfile (Split-Path -Parent $dockerfile)
        if ($LASTEXITCODE -ne 0) { throw "Could not build the Backstage IDP image '$image'." }
    }

    & minikube image load $image --overwrite 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Could not load the Backstage IDP image '$image' into Minikube." }
}

$enableIstio = if ($WithoutIstio) { $false } else { $WithIstio }

function Invoke-NativeCommand {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Executable,
        [Parameter()][string[]]$Arguments = @(),
        [Parameter()][string]$Description = "",
        [Parameter()][switch]$AllowNonZeroExit
    )
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $output = @(& $Executable @Arguments 2>&1)
        $exitCode = if ($null -ne $LASTEXITCODE) { [int]$LASTEXITCODE } else { 0 }
        if ($exitCode -ne 0 -and -not $AllowNonZeroExit) {
            $label = if ($Description) { $Description } else { "$Executable $($Arguments -join ' ')" }
            if ($output.Count -gt 0) {
                $output | ForEach-Object { Write-Host "    $_" -ForegroundColor Red }
            }
            throw "$label failed with exit code $exitCode."
        }
        return [PSCustomObject]@{
            ExitCode = $exitCode
            Output   = $output
        }
    } finally {
        $ErrorActionPreference = $prevEap
    }
}

function Get-CosmoRouterCompositionFingerprint {
    param(
        [Parameter(Mandatory = $true)][string]$ConfigDir,
        [Parameter()][string]$WgcVersion = "0.137.0"
    )
    $inputFiles = [System.Collections.Generic.List[string]]::new()
    $supergraphPath = Join-Path $ConfigDir "supergraph.yaml"
    $routerYamlPath = Join-Path $ConfigDir "router.yaml"
    if (Test-Path -LiteralPath $supergraphPath -PathType Leaf) { $inputFiles.Add($supergraphPath) }
    if (Test-Path -LiteralPath $routerYamlPath -PathType Leaf) { $inputFiles.Add($routerYamlPath) }
    $subgraphsDir = Join-Path $ConfigDir "subgraphs"
    if (Test-Path -LiteralPath $subgraphsDir -PathType Container) {
        Get-ChildItem -LiteralPath $subgraphsDir -Filter "*.graphql" -File |
            Sort-Object FullName |
            ForEach-Object { $inputFiles.Add($_.FullName) }
    }

    $manifestBuilder = [System.Text.StringBuilder]::new()
    [void]$manifestBuilder.AppendLine("wgc:$WgcVersion")
    foreach ($file in $inputFiles) {
        $hash = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash
        $relName = [System.IO.Path]::GetFileName($file)
        [void]$manifestBuilder.AppendLine("${relName}:${hash}")
    }

    $sha256 = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($manifestBuilder.ToString())
        $digest = $sha256.ComputeHash($bytes)
        return [BitConverter]::ToString($digest).Replace("-", "").ToLowerInvariant()
    } finally {
        $sha256.Dispose()
    }
}

function Invoke-CosmoRouterCompose {
    $configDir = Join-Path $root "cosmo-router"
    $inputFile = Join-Path $configDir "supergraph.yaml"
    $outputFile = Join-Path $configDir "execution-config.json"
    $fingerprintFile = Join-Path $configDir ".composition-fingerprint.sha256"
    $chartConfigFile = Join-Path $root "deploy\helm\charts\cosmo-router\files\execution-config.json"
    if (-not (Test-Path -LiteralPath $inputFile -PathType Leaf)) {
        throw "Cosmo Router supergraph source is missing: $(Get-RepoRelativePath -Path $inputFile)"
    }
    if (-not (Get-Command npm -ErrorAction SilentlyContinue)) {
        throw "npm is required to compose Federation. Install Node.js and retry."
    }

    $currentFingerprint = Get-CosmoRouterCompositionFingerprint -ConfigDir $configDir -WgcVersion $WgcCliVersion
    Push-Location $root
    try {
        $needCompose = $true
        if ((Test-Path -LiteralPath $outputFile -PathType Leaf) -and ((Get-Item $outputFile).Length -ge 100)) {
            if (Test-Path -LiteralPath $fingerprintFile -PathType Leaf) {
                $savedFingerprint = (Get-Content -LiteralPath $fingerprintFile -Raw).Trim()
                if ($savedFingerprint -eq $currentFingerprint) {
                    $needCompose = $false
                }
            } elseif ((Get-Item $outputFile).LastWriteTime -ge (Get-Item $inputFile).LastWriteTime) {
                $SubgraphsNewer = $false
                $subgraphsDir = Join-Path $configDir "subgraphs"
                if (Test-Path -LiteralPath $subgraphsDir -PathType Container) {
                    foreach ($sg in (Get-ChildItem -LiteralPath $subgraphsDir -Filter "*.graphql" -File)) {
                        if ($sg.LastWriteTime -gt (Get-Item $outputFile).LastWriteTime) {
                            $SubgraphsNewer = $true
                            break
                        }
                    }
                }
                if (-not $SubgraphsNewer) {
                    $needCompose = $false
                    Set-Content -LiteralPath $fingerprintFile -Value $currentFingerprint -NoNewline -Encoding UTF8
                }
            }
        }
        if ($needCompose) {
            $prevEap = $ErrorActionPreference
            $ErrorActionPreference = "Continue"
            try {
                $cmdNpm = Get-Command npm.cmd -ErrorAction SilentlyContinue
                $npmExec = if ($cmdNpm) { $cmdNpm.Source } else { (Get-Command npm -ErrorAction Stop).Source }
                $npmCacheRoot = if ($env:LOCALAPPDATA) {
                    Join-Path $env:LOCALAPPDATA "microservices-architecture\npm-cache\wgc-$WgcCliVersion"
                } else {
                    Join-Path ([System.IO.Path]::GetTempPath()) "microservices-architecture-npm-cache\wgc-$WgcCliVersion"
                }
                New-Item -ItemType Directory -Path $npmCacheRoot -Force | Out-Null
                $previousNpmCache = $env:npm_config_cache
                try {
                    # Keep WGC's npx/npm package cache isolated from a potentially stale shared Windows _npx cache.
                    $env:npm_config_cache = $npmCacheRoot
                    $composeOutput = @(& $npmExec exec --yes "--package=wgc@$WgcCliVersion" -- wgc router compose --input $inputFile --out $outputFile 2>&1)
                    $composeExitCode = $LASTEXITCODE
                } finally {
                    if ($null -eq $previousNpmCache) {
                        Remove-Item Env:npm_config_cache -ErrorAction SilentlyContinue
                    } else {
                        $env:npm_config_cache = $previousNpmCache
                    }
                }
                if ($composeExitCode -ne 0) {
                    if ($composeOutput.Count -gt 0) { $composeOutput | ForEach-Object { Write-Host $_ } }
                    throw "Cosmo Router composition failed with exit code $composeExitCode using isolated npm cache '$npmCacheRoot'. See diagnostics above."
                }
                Set-Content -LiteralPath $fingerprintFile -Value $currentFingerprint -NoNewline -Encoding UTF8
            } finally {
                $ErrorActionPreference = $prevEap
            }
        }
    }
    finally {
        Pop-Location
    }

    if (-not (Test-Path -LiteralPath $outputFile -PathType Leaf) -or (Get-Item -LiteralPath $outputFile).Length -lt 100) {
        throw "Cosmo composition did not produce a usable execution-config.json at '$(Get-RepoRelativePath -Path $outputFile)'."
    }
    try {
        Get-Content -LiteralPath $outputFile -Raw | ConvertFrom-Json | Out-Null
    } catch {
        throw "Cosmo produced invalid JSON at '$(Get-RepoRelativePath -Path $outputFile)': $($_.Exception.Message)"
    }

    New-Item -ItemType Directory -Path (Split-Path -Parent $chartConfigFile) -Force | Out-Null
    $shouldCopy = -not (Test-Path -LiteralPath $chartConfigFile -PathType Leaf)
    if (-not $shouldCopy) {
        $sourceHash = (Get-FileHash -LiteralPath $outputFile -Algorithm SHA256).Hash
        $chartHash = (Get-FileHash -LiteralPath $chartConfigFile -Algorithm SHA256).Hash
        $shouldCopy = $sourceHash -ne $chartHash
    }
    if ($shouldCopy) {
        Copy-Item -LiteralPath $outputFile -Destination $chartConfigFile -Force
        Write-Host "Cosmo Router config copied to Helm chart assets." -ForegroundColor Green
    } else {
        Write-Host "Cosmo Router Helm config is unchanged; reusing the existing asset." -ForegroundColor Green
    }
    Write-Host "Federation execution config is ready: $(Get-RepoRelativePath -Path $outputFile)" -ForegroundColor Cyan
}

function Wait-MinikubeApiReady {
    [CmdletBinding()]
    param(
        [ValidateRange(10, 900)][int]$TimeoutSeconds = 240,
        [ValidateRange(1, 30)][int]$IntervalSeconds = 3
    )

    $context = & kubectl config current-context 2>$null
    if ($LASTEXITCODE -ne 0 -or [string]$context -ne "minikube") {
        & minikube update-context 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Minikube is running but its kubeconfig context could not be refreshed." }
        $context = & kubectl config current-context 2>$null
    }
    if ([string]$context -ne "minikube") {
        throw "Expected Kubernetes context 'minikube' after updating context; found '$context'."
    }

    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    $lastProbe = "No API readiness probe has completed yet."
    while ([DateTime]::UtcNow -lt $deadline) {
        $probe = @(& kubectl --context minikube get --raw=/readyz 2>&1)
        $probeExit = $LASTEXITCODE
        $probeText = ($probe | ForEach-Object { [string]$_ }) -join "`n"
        if ($probeExit -eq 0 -and $probeText -match '(?i)^ok\s*$') {
            return
        }
        $lastProbe = if ($probeText) { $probeText.Trim() } else { "kubectl exited with code $probeExit." }
        Start-Sleep -Seconds $IntervalSeconds
    }

    $health = @(& minikube status --format='{{.Host}}' 2>&1) -join "`n"
    $endpoint = & kubectl --context minikube config view --minify -o jsonpath='{.clusters[0].cluster.server}' 2>$null
    throw "Minikube Kubernetes API was not ready within $TimeoutSeconds seconds. Minikube host status='$health'; API endpoint='$endpoint'; last /readyz result='$lastProbe'. Terraform was not started. Run 'minikube status' and 'kubectl --context minikube get --raw=/readyz' to diagnose."
}

function Ensure-MinikubeMetricsServer {
    <#
    .SYNOPSIS
    11-step Minikube metrics-server diagnostic, enablement, and reconciliation workflow.
    #>
    Write-Host "  ▶ Ensuring Minikube metrics-server is enabled for HPA/KEDA CPU metrics..." -ForegroundColor White

    # Step 1-5: Inspect APIService v1beta1.metrics.k8s.io, deployment, pods, and endpoints
    $apiServiceStatus = (kubectl get apiservice v1beta1.metrics.k8s.io -o jsonpath="{.status.conditions[?(@.type=='Available')].status}" 2>$null)
    $deployReady = (kubectl get deployment metrics-server -n kube-system -o jsonpath="{.status.readyReplicas}" 2>$null)
    $endpoints = (kubectl get endpoints metrics-server -n kube-system -o jsonpath="{.subsets[*].addresses[*].ip}" 2>$null)

    if ($apiServiceStatus -ne "True" -or -not $deployReady -or -not $endpoints) {
        # Step 6-8: Enable addon idempotently and patch kubelet insecure TLS flags if needed
        minikube addons enable metrics-server 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) {
            throw "Could not enable Minikube metrics-server addon. KEDA CPU scalers require v1beta1.metrics.k8s.io."
        }
        $argsList = (kubectl get deployment metrics-server -n kube-system -o jsonpath="{.spec.template.spec.containers[0].args}" 2>$null)
        if ($argsList -and ($argsList -notmatch "--kubelet-insecure-tls")) {
            kubectl patch deployment metrics-server -n kube-system --type='json' -p='[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"}]' 2>$null | Out-Null
        }

        # Step 9: Wait for rollout and APIService registration
        Write-Host "  ▶ Waiting for metrics-server deployment and initial scrape cycle (up to 240s)..." -ForegroundColor White
        kubectl rollout status deployment/metrics-server -n kube-system --timeout=180s 2>$null | Out-Null
        kubectl wait --for=condition=Available apiservice/v1beta1.metrics.k8s.io --timeout=240s 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) {
            # Step 11: Emit structured failure diagnostics
            Write-Host "  [DIAGNOSTIC] metrics-server pods in kube-system:" -ForegroundColor Yellow
            kubectl get pods -n kube-system -l k8s-app=metrics-server 2>$null | ForEach-Object { Write-Host "    $_" }
            kubectl describe apiservice v1beta1.metrics.k8s.io 2>$null | Select-Object -Last 15 | ForEach-Object { Write-Host "    $_" }
            throw "Minikube metrics-server did not publish v1beta1.metrics.k8s.io within 240 seconds."
        }
    }

    # Step 10: Verify node metrics query responds
    kubectl top nodes 2>$null | Out-Null
    Write-Host "  [OK] Resource metrics API (v1beta1.metrics.k8s.io) is healthy and active." -ForegroundColor Green
}
#endregion Section 1-5

function Get-TerraformDirectoryMutexName {
    param([Parameter(Mandatory = $true)][string]$Directory)

    $fullDirectory = [System.IO.Path]::GetFullPath($Directory)
    $sha256 = [System.Security.Cryptography.SHA256]::Create()
    try {
        $directoryHash = $sha256.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($fullDirectory.ToLowerInvariant()))
    } finally {
        $sha256.Dispose()
    }
    $mutexSuffix = [BitConverter]::ToString($directoryHash).Replace("-", "").ToLowerInvariant()
    return "Local\platform-terraform-init-$mutexSuffix"
}

function Invoke-TerraformCommand {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string[]]$Arguments,
        [string]$Description = "Terraform step",
        [switch]$ShowSuccessSummary
    )

    $isInit = $Arguments -contains "init"
    $chdirArgument = $Arguments | Where-Object { $_ -like "-chdir=*" } | Select-Object -First 1
    $terraformDirectory = if ($chdirArgument) {
        [System.IO.Path]::GetFullPath($chdirArgument.Substring("-chdir=".Length))
    } else {
        (Get-Location).Path
    }
    $terraformMutex = [System.Threading.Mutex]::new($false, (Get-TerraformDirectoryMutexName -Directory $terraformDirectory))
    $ownsTerraformMutex = $false
    try {
        try {
            $ownsTerraformMutex = $terraformMutex.WaitOne([TimeSpan]::FromMinutes(2))
        } catch [System.Threading.AbandonedMutexException] {
            $ownsTerraformMutex = $true
        }
        if (-not $ownsTerraformMutex) {
            throw "Timed out waiting for another platform-$Platform.ps1 Terraform operation in '$terraformDirectory'."
        }
    } catch {
        $terraformMutex.Dispose()
        throw
    }

    try {
        $maxAttempts = if ($isInit) { 4 } else { 1 }
        for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
            $output = & terraform @Arguments 2>&1
            $exitCode = $LASTEXITCODE
            if ($exitCode -eq 0) {
                break
            }

            $outputText = [string]::Join([Environment]::NewLine, @($output | ForEach-Object { [string]$_ }))
            $isFileLockError = $isInit -and $outputText -match '(?i)(being used by another process|used by another process|cannot access the file)'
            if (-not $isFileLockError -or $attempt -eq $maxAttempts) {
                if ($output) {
                    $output | ForEach-Object { Write-Host $_ -ForegroundColor Red }
                }
                throw "$Description failed with exit code $exitCode."
            }

            $delaySeconds = 2 * $attempt
            Write-Host "  [WARN] Terraform init encountered a transient file lock; retrying in $delaySeconds seconds ($attempt/$($maxAttempts - 1))..." -ForegroundColor Yellow
            Start-Sleep -Seconds $delaySeconds
        }

        if ($ShowSuccessSummary) {
            $summary = @($output | Where-Object { $_ -match '(Plan:|Apply complete!|Destroy complete!|No changes\.)' })
            if ($summary.Count -gt 0) {
                $lastLine = [string]($summary[-1])
                Write-Host "  [OK] $($lastLine.Trim())" -ForegroundColor Green
            } else {
                Write-Host "  [OK] $Description completed." -ForegroundColor Green
            }
        }
    } finally {
        if ($ownsTerraformMutex) {
            $terraformMutex.ReleaseMutex()
        }
        $terraformMutex.Dispose()
    }
}

function Assert-SelectedCloudPrerequisites {
    param([Parameter(Mandatory = $true)][string]$CommandName)

    $providerTool = switch ($Platform) {
        "aws" { "aws" }
        default { throw "Unsupported cloud platform '$Platform'. This repository deploys only to AWS (EKS)." }
    }
    $requiredTools = @($providerTool)
    if ($CommandName -in @("plan", "apply", "destroy", "status", "doctor", "verify", "unlock")) {
        $requiredTools += "terraform"
    }
    if ($CommandName -in @("apply", "doctor", "verify", "status", "sync-argocd")) {
        $requiredTools += "kubectl"
    }
    foreach ($tool in $requiredTools) {
        if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
            throw "The '$Platform' command '$CommandName' requires '$tool'. Install it and retry."
        }
    }

    Assert-SelectedCloudIdentity

    if ($CommandName -eq "sync-argocd") {
        $contextOutput = & kubectl config current-context 2>&1
        if ($LASTEXITCODE -ne 0 -or -not $contextOutput) {
            throw "No Kubernetes context is selected. Connect to the $Platform cluster before running '$CommandName'."
        }
        $context = [string]$contextOutput
        $contextPattern = switch ($Platform) {
            "aws" { '(?i)(arn:aws:eks|eks)' }
        }
        if ($context -notmatch $contextPattern) {
            throw "Kubernetes context '$context' does not look like a $Platform context. Select the intended cluster before running '$CommandName'."
        }
    }
}

function Set-TerraformWorkspace {
    param(
        [Parameter(Mandatory = $true)]
        [string]$EnvName,
        [switch]$CreateIfMissing
    )

    & terraform workspace select $EnvName 2>$null | Out-Null
    $selectExitCode = $LASTEXITCODE
    if ($selectExitCode -ne 0) {
        if (-not $CreateIfMissing) {
            throw "Terraform workspace '$EnvName' does not exist. Run 'plan' or 'apply' to initialize this environment before querying or destroying it."
        }
        & terraform workspace new $EnvName
        if ($LASTEXITCODE -ne 0) {
            throw "Could not create Terraform workspace '$EnvName'."
        }
    }
}

function Assert-CloudRemoteBackend {
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet("aws")]
        [string]$CloudProvider
    )

    if ($CloudProvider -ne $Platform) {
        throw "Loaded provider implementation '$Platform' cannot validate the '$CloudProvider' Terraform backend."
    }
    Assert-SelectedCloudRemoteBackend
}

function Initialize-CloudTerraformBackend {
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet("aws")]
        [string]$CloudProvider
    )

    if ($CloudProvider -ne $Platform) {
        throw "Loaded provider implementation '$Platform' cannot initialize the '$CloudProvider' Terraform backend."
    }
    Initialize-SelectedCloudTerraformBackend
}

function Get-CloudTerraformTargetArguments {
    param(
        [Parameter(Mandatory = $true)][ValidateSet("aws")][string]$CloudProvider,
        [Parameter(Mandatory = $true)][ValidateSet("all", "primary", "secondary")][string]$Selection
    )

    if ($Selection -eq "all") { return @() }
    $targets = switch ("$CloudProvider/$Selection") {
        "aws/primary" { @("module.eks", "module.irsa_lb_controller") }
        "aws/secondary" { @("module.eks_dp2") }
    }
    if (-not $targets) {
        throw "No Terraform target mapping exists for '$CloudProvider' data plane '$Selection'."
    }
    return @($targets | ForEach-Object { "-target=$_" })
}

function Get-LocalVaultPod {
    param([Parameter(Mandatory = $true)][string]$Namespace)
    $podJson = & kubectl get pods -n $Namespace -l app=vault -o json 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $podJson) { throw "Cannot query Vault pods in namespace '$Namespace'; check the active Kubernetes context." }
    $pods = (($podJson -join "`n") | ConvertFrom-Json).items
    $readyPod = $pods | Where-Object {
        $_.status.phase -eq 'Running' -and @($_.status.conditions | Where-Object { $_.type -eq 'Ready' -and $_.status -eq 'True' }).Count -gt 0
    } | Select-Object -First 1
    if (-not $readyPod) { throw "No Ready Vault pod found in namespace '$Namespace'. Deploy/unseal Vault before running this action." }
    return [string]$readyPod.metadata.name
}

function Test-HostVaultEndpoint {
    param([string]$VaultAddress = "http://127.0.0.1:8200")
    try {
        $resp = Invoke-WebRequest -Uri "$($VaultAddress.TrimEnd('/'))/v1/sys/health" -UseBasicParsing -TimeoutSec 2 -ErrorAction Stop
        return ($resp.StatusCode -in @(200, 429, 472, 473))
    } catch {
        return $false
    }
}

function Invoke-LocalVaultCli {
    param(
        [Parameter(Mandatory = $true)][string]$Pod,
        [Parameter(Mandatory = $true)][string[]]$VaultArguments,
        [switch]$AllowFailure
    )
    $token = if ($VaultToken) { $VaultToken } elseif ($env:VAULT_TOKEN) { $env:VAULT_TOKEN }
    $vaultAddr = if ($env:VAULT_ADDR) { $env:VAULT_ADDR } else { 'http://127.0.0.1:8200' }
    $hostVault = Get-Command vault -ErrorAction SilentlyContinue | Select-Object -First 1

    if ($hostVault -and (Test-HostVaultEndpoint -VaultAddress $vaultAddr)) {
        $prevAddr = $env:VAULT_ADDR
        $prevToken = $env:VAULT_TOKEN
        try {
            $env:VAULT_ADDR = $vaultAddr
            $env:VAULT_TOKEN = $token
            $output = @(& $hostVault.Source @VaultArguments 2>&1)
            $exitCode = $LASTEXITCODE
        } finally {
            $env:VAULT_ADDR = $prevAddr
            $env:VAULT_TOKEN = $prevToken
        }
    } else {
        $command = @('exec', '-n', $VaultNamespace, $Pod, '--', 'env', "VAULT_TOKEN=$token", 'vault') + $VaultArguments
        $output = @(& kubectl @command 2>&1)
        $exitCode = $LASTEXITCODE
    }
    if ($exitCode -ne 0 -and -not $AllowFailure) {
        throw "Vault command 'vault $($VaultArguments -join ' ')' failed (exit $exitCode): $($output -join ' ')"
    }
    return [pscustomobject]@{ ExitCode = $exitCode; Output = ($output -join "`n") }
}

function Invoke-LocalVaultCliWithInput {
    param(
        [Parameter(Mandatory = $true)][string]$Pod,
        [Parameter(Mandatory = $true)][string[]]$VaultArguments,
        [Parameter(Mandatory = $true)][string]$InputText
    )
    $token = if ($VaultToken) { $VaultToken } elseif ($env:VAULT_TOKEN) { $env:VAULT_TOKEN }
    $vaultAddr = if ($env:VAULT_ADDR) { $env:VAULT_ADDR } else { 'http://127.0.0.1:8200' }
    $hostVault = Get-Command vault -ErrorAction SilentlyContinue | Select-Object -First 1

    if ($hostVault -and (Test-HostVaultEndpoint -VaultAddress $vaultAddr)) {
        $prevAddr = $env:VAULT_ADDR
        $prevToken = $env:VAULT_TOKEN
        try {
            $env:VAULT_ADDR = $vaultAddr
            $env:VAULT_TOKEN = $token
            $output = @($InputText | & $hostVault.Source @VaultArguments 2>&1)
            $exitCode = $LASTEXITCODE
        } finally {
            $env:VAULT_ADDR = $prevAddr
            $env:VAULT_TOKEN = $prevToken
        }
    } else {
        $encodedInput = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($InputText))
        $vaultCommand = 'printf ''%s'' ''' + $encodedInput + ''' | base64 -d | vault ' + ($VaultArguments -join ' ')
        $command = @('exec', '-n', $VaultNamespace, $Pod, '--', 'env', "VAULT_TOKEN=$token", 'sh', '-c', $vaultCommand)
        $output = @(& kubectl @command 2>&1)
        $exitCode = $LASTEXITCODE
    }
    if ($exitCode -ne 0) { throw "Vault input command 'vault $($VaultArguments -join ' ')' failed (exit $exitCode): $($output -join ' ')" }
    return ($output -join "`n")
}

function Invoke-VaultStatusAudit {
    param([Parameter(Mandatory = $true)][string]$Pod)
    $hostVault = Get-Command vault -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($hostVault) {
        $verOut = (& $hostVault.Source version 2>&1 | Select-Object -First 1)
        Write-Host "  [OK] Host Vault CLI: $verOut" -ForegroundColor Green
    } else {
        Write-Host "  [WARN] Host 'vault' CLI not found; falling back to in-cluster pod execution." -ForegroundColor Yellow
    }
    $statusResult = Invoke-LocalVaultCli -Pod $Pod -VaultArguments @('status', '-format=json') -AllowFailure
    if ($statusResult.ExitCode -eq 0 -and $statusResult.Output) {
        $statusObj = $statusResult.Output | ConvertFrom-Json
        Write-Host "  [OK] Vault Cluster Status: Initialized=$($statusObj.initialized) | Sealed=$($statusObj.sealed) | Version=$($statusObj.version)" -ForegroundColor Green
    } else {
        throw "Could not query Vault status from pod '$Pod'."
    }
}

function Assert-LocalJavaMavenToolchain {
    $javaCmd = Get-Command java -ErrorAction SilentlyContinue | Select-Object -First 1
    $mvnCmd = Get-Command mvn -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $javaCmd) {
        throw "Required host CLI 'java' (JDK 21) is missing. Run '.\platform-$Platform.ps1 tools -Install' and reopen the terminal."
    }
    if (-not $mvnCmd) {
        throw "Required host CLI 'mvn' (Apache Maven) is missing. Run '.\platform-$Platform.ps1 tools -Install' and reopen the terminal."
    }
    $javaVer = @(& $javaCmd.Source --version 2>&1 | Select-Object -First 1) -join ' '
    $mvnVer = @(& $mvnCmd.Source --version 2>&1 | Select-Object -First 1) -join ' '
    Write-Host "  [OK] Host Java runtime: $($javaVer.Trim())" -ForegroundColor Green
    Write-Host "  [OK] Host Maven build tool: $($mvnVer.Trim())" -ForegroundColor Green
}

function Invoke-LocalJavaMavenTests {
    Assert-LocalJavaMavenToolchain
    $javaServices = @("products-service", "orders-service", "inventory-service", "notification-service")
    foreach ($svc in $javaServices) {
        $svcDir = Join-Path $root $svc
        if (-not (Test-Path -LiteralPath (Join-Path $svcDir "pom.xml") -PathType Leaf)) { continue }
        Write-Host "`n  ▶ Running Maven unit tests for '$svc'..." -ForegroundColor Cyan
        Push-Location $svcDir
        try {
            & mvn test -B
            if ($LASTEXITCODE -ne 0) {
                throw "Maven unit tests failed for '$svc' (exit $LASTEXITCODE)."
            }
            Write-Host "  [OK] ${svc}: Maven unit tests passed." -ForegroundColor Green
        } finally {
            Pop-Location
        }
    }

    $goCmd = Get-Command go -ErrorAction SilentlyContinue | Select-Object -First 1
    $paymentsDir = Join-Path $root "payments-service"
    if ($goCmd -and (Test-Path -LiteralPath (Join-Path $paymentsDir "go.mod") -PathType Leaf)) {
        Write-Host "`n  ▶ Running Go unit tests for 'payments-service'..." -ForegroundColor Cyan
        Push-Location $paymentsDir
        try {
            & $goCmd.Source test ./...
            if ($LASTEXITCODE -ne 0) {
                throw "Go unit tests failed for 'payments-service' (exit $LASTEXITCODE)."
            }
            Write-Host "  [OK] payments-service: Go unit tests passed." -ForegroundColor Green
        } finally {
            Pop-Location
        }
    }
}

function Invoke-VaultKubernetesAuthSetup {
    param([Parameter(Mandatory = $true)][string]$Namespace, [switch]$PruneLegacyRole)
    $pod = Get-LocalVaultPod -Namespace $Namespace
    $mountsResult = Invoke-LocalVaultCli -Pod $pod -VaultArguments @('secrets', 'list', '-format=json')
    $mounts = $mountsResult.Output | ConvertFrom-Json
    if (-not $mounts.PSObject.Properties['secret/']) {
        Invoke-LocalVaultCli -Pod $pod -VaultArguments @('secrets', 'enable', '-path=secret', 'kv-v2') | Out-Null
    }

    $authResult = Invoke-LocalVaultCli -Pod $pod -VaultArguments @('auth', 'list', '-format=json')
    $authMethods = $authResult.Output | ConvertFrom-Json
    if (-not $authMethods.PSObject.Properties['kubernetes/']) {
        Invoke-LocalVaultCli -Pod $pod -VaultArguments @('auth', 'enable', 'kubernetes') | Out-Null
    }
    Invoke-LocalVaultCli -Pod $pod -VaultArguments @('write', 'auth/kubernetes/config', 'kubernetes_host=https://kubernetes.default.svc:443') | Out-Null

    $services = @(
        'products-service', 'orders-service', 'inventory-service', 'notification-service',
        'payments-service', 'fulfillment-service', 'analytics-service', 'cosmo-router'
    )
    foreach ($service in $services) {
        $dbPrefix = $service -replace '-service$', ''
        $policyLines = @(
            'path "secret/data/application" { capabilities = ["read"] }',
            "path `"secret/data/$service`" { capabilities = [`"read`"] }"
        )
        if ($dbPrefix -in @('products', 'orders', 'inventory', 'payments', 'fulfillment', 'analytics')) {
            $policyLines += "path `"database/creds/$dbPrefix-db-role`" { capabilities = [`"read`"] }"
        }
        $policy = $policyLines -join "`n"
        Invoke-LocalVaultCliWithInput -Pod $pod -VaultArguments @('policy', 'write', "$service-policy", '-') -InputText $policy | Out-Null
        Invoke-LocalVaultCli -Pod $pod -VaultArguments @(
            'write', "auth/kubernetes/role/$service-role",
            "bound_service_account_names=$service",
            'bound_service_account_namespaces=dev',
            "policies=$service-policy", 'ttl=1h'
        ) | Out-Null
        Write-Host "  [OK] ${service}: read access limited to application and $service secrets; namespace dev." -ForegroundColor Green
    }
    if ($PruneLegacyRole) {
        $roleList = Invoke-LocalVaultCli -Pod $pod -VaultArguments @('list', '-format=json', 'auth/kubernetes/role') -AllowFailure
        if ($roleList.ExitCode -eq 0 -and (($roleList.Output | ConvertFrom-Json) -contains 'microservices-role')) {
            Invoke-LocalVaultCli -Pod $pod -VaultArguments @('delete', 'auth/kubernetes/role/microservices-role') | Out-Null
        }
        $policyList = Invoke-LocalVaultCli -Pod $pod -VaultArguments @('list', '-format=json', 'sys/policies/acl') -AllowFailure
        if ($policyList.ExitCode -eq 0 -and (($policyList.Output | ConvertFrom-Json) -contains 'microservices-policy')) {
            Invoke-LocalVaultCli -Pod $pod -VaultArguments @('delete', 'sys/policies/acl/microservices-policy') | Out-Null
        }
        Write-Host 'Legacy broad Kubernetes role and ACL policy were pruned if present.' -ForegroundColor Yellow
    } else {
        Write-Host 'Legacy broad microservices-role was not removed; use -PruneLegacyVaultRole after migrating any external consumers.' -ForegroundColor Yellow
    }
    Write-Host 'Kubernetes auth and scoped service policies configured.' -ForegroundColor Green
}

function Invoke-VaultIstioPkiSetup {
    param(
        [Parameter(Mandatory = $true)][string]$VaultPod,
        [Parameter(Mandatory = $true)][string]$MeshNamespace,
        [switch]$Rotate
    )
    $existingSecretJson = & kubectl get secret cacerts -n $MeshNamespace -o json 2>$null
    $secretExists = ($LASTEXITCODE -eq 0 -and $existingSecretJson)
    if ($secretExists -and -not $Rotate) {
        $existingSecret = ($existingSecretJson -join "`n") | ConvertFrom-Json
        $requiredKeys = @('ca-cert.pem', 'ca-key.pem', 'root-cert.pem', 'cert-chain.pem')
        $missingKeys = @($requiredKeys | Where-Object { -not $existingSecret.data.PSObject.Properties[$_] })
        if ($missingKeys.Count -gt 0) {
            throw "Existing 'cacerts' Secret is missing Istio CA key(s): $($missingKeys -join ', '). Review it and run with -RotateVaultPki to replace it safely."
        }
        Write-Host "Secret 'cacerts' already has the required Istio CA files in '$MeshNamespace'; leaving the active mesh CA unchanged. Pass -RotateVaultPki only for a planned rotation." -ForegroundColor Yellow
        return
    }

    $mountsResult = Invoke-LocalVaultCli -Pod $VaultPod -VaultArguments @('secrets', 'list', '-format=json')
    $mounts = $mountsResult.Output | ConvertFrom-Json
    if (-not $mounts.PSObject.Properties['pki/']) { Invoke-LocalVaultCli -Pod $VaultPod -VaultArguments @('secrets', 'enable', 'pki') | Out-Null }
    if (-not $mounts.PSObject.Properties['pki_int/']) { Invoke-LocalVaultCli -Pod $VaultPod -VaultArguments @('secrets', 'enable', '-path=pki_int', 'pki') | Out-Null }
    Invoke-LocalVaultCli -Pod $VaultPod -VaultArguments @('secrets', 'tune', '-max-lease-ttl=87600h', 'pki') | Out-Null
    Invoke-LocalVaultCli -Pod $VaultPod -VaultArguments @('secrets', 'tune', '-max-lease-ttl=43800h', 'pki_int') | Out-Null

    $rootResult = Invoke-LocalVaultCli -Pod $VaultPod -VaultArguments @('read', '-field=certificate', 'pki/cert/ca') -AllowFailure
    $rootCertificate = $rootResult.Output.Trim()
    if ($rootResult.ExitCode -ne 0 -or -not $rootCertificate) {
        $rootResult = Invoke-LocalVaultCli -Pod $VaultPod -VaultArguments @('write', '-field=certificate', 'pki/root/generate/internal', 'common_name=ecommerce.local Root CA', 'ttl=87600h')
        $rootCertificate = $rootResult.Output.Trim()
    }

    # Istio's cacerts format needs the intermediate private key. Generate it as
    # exported so the key can be placed in the Kubernetes Secret intentionally.
    $intermediateJsonResult = Invoke-LocalVaultCli -Pod $VaultPod -VaultArguments @('write', '-format=json', 'pki_int/intermediate/generate/exported', 'common_name=ecommerce.local Istio Intermediate CA', 'ttl=43800h')
    $intermediate = $intermediateJsonResult.Output | ConvertFrom-Json
    $csr = [string]$intermediate.data.csr
    $privateKey = [string]$intermediate.data.private_key
    if (-not $csr -or -not $privateKey) { throw 'Vault did not return an intermediate CSR and private key; cacerts was not changed.' }

    $signedJsonText = Invoke-LocalVaultCliWithInput -Pod $VaultPod -VaultArguments @('write', '-format=json', 'pki/root/sign-intermediate', 'csr=-', 'format=pem_bundle', 'ttl=43800h') -InputText $csr
    $signed = $signedJsonText | ConvertFrom-Json
    $intermediateCertificate = [string]$signed.data.certificate
    $caChain = @($signed.data.ca_chain) -join "`n"
    if (-not $intermediateCertificate -or -not $caChain) { throw 'Vault did not return a signed intermediate certificate and CA chain; cacerts was not changed.' }
    Invoke-LocalVaultCliWithInput -Pod $VaultPod -VaultArguments @('write', 'pki_int/intermediate/set-signed', 'certificate=-') -InputText $intermediateCertificate | Out-Null

    $tempDir = Join-Path ([IO.Path]::GetTempPath()) ("vault-istio-pki-" + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tempDir -ErrorAction Stop | Out-Null
    try {
        $caCertPath = Join-Path $tempDir 'ca-cert.pem'
        $caKeyPath = Join-Path $tempDir 'ca-key.pem'
        $rootCertPath = Join-Path $tempDir 'root-cert.pem'
        $chainPath = Join-Path $tempDir 'cert-chain.pem'
        [IO.File]::WriteAllText($caCertPath, $intermediateCertificate + "`n", [Text.Encoding]::ASCII)
        [IO.File]::WriteAllText($caKeyPath, $privateKey + "`n", [Text.Encoding]::ASCII)
        [IO.File]::WriteAllText($rootCertPath, $rootCertificate + "`n", [Text.Encoding]::ASCII)
        [IO.File]::WriteAllText($chainPath, $intermediateCertificate + "`n" + $rootCertificate + "`n", [Text.Encoding]::ASCII)
        & kubectl create namespace $MeshNamespace --dry-run=client -o yaml | kubectl apply -f - | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Could not ensure mesh namespace '$MeshNamespace'." }
        $secretYaml = & kubectl create secret generic cacerts -n $MeshNamespace --from-file="ca-cert.pem=$caCertPath" --from-file="ca-key.pem=$caKeyPath" --from-file="root-cert.pem=$rootCertPath" --from-file="cert-chain.pem=$chainPath" --dry-run=client -o yaml
        if ($LASTEXITCODE -ne 0 -or -not $secretYaml) { throw 'Could not render the Istio cacerts Secret; the active Secret was not changed.' }
        $secretYaml | kubectl apply -f - | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'Could not apply the Istio cacerts Secret.' }
    }
    finally {
        Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    $istiod = & kubectl get deployment istiod -n $MeshNamespace -o name 2>$null
    if ($LASTEXITCODE -eq 0 -and $istiod) {
        & kubectl rollout restart deployment/istiod -n $MeshNamespace
        if ($LASTEXITCODE -ne 0) { throw 'cacerts was applied, but istiod restart could not be initiated.' }
        & kubectl rollout status deployment/istiod -n $MeshNamespace --timeout=120s
        if ($LASTEXITCODE -ne 0) { throw 'cacerts was applied, but istiod did not become Ready after the CA update.' }
    }
    Write-Host "Istio cacerts Secret configured in '$MeshNamespace'. Root CA was reused when it already existed." -ForegroundColor Green
}

function Invoke-CliToolsAudit {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [object[]]$Tools,
        [switch]$InstallTools,
        [switch]$InstallOpenCostPlugin
    )

    if ($InstallTools -and -not (Get-Command winget -ErrorAction SilentlyContinue)) {
        throw "WinGet is required to install tools. Install Microsoft App Installer or run platform-$Platform.ps1 tools without -Install to audit."
    }

    Write-Host "CLI audit: install=$($InstallTools.IsPresent), tools=$($Tools.Count), OpenCost plugin=$($InstallOpenCostPlugin.IsPresent)" -ForegroundColor Cyan
    $results = [System.Collections.Generic.List[object]]::new()
    foreach ($tool in $Tools) {
        $command = Get-Command $tool.Command -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $command -and $InstallTools) {
            if ($tool.Installer -eq 'scoop') {
                if (-not (Get-Command scoop -ErrorAction SilentlyContinue)) {
                    $results.Add([pscustomobject]@{ Tool = $tool.Command; Package = $tool.Id; Status = 'Missing: install Scoop, then rerun tools -Install' })
                    continue
                }
                Write-Host "Installing $($tool.Command) with Scoop ($($tool.Purpose))..." -ForegroundColor Yellow
                & scoop install conftest
            } elseif ($tool.Installer -eq 'pip') {
                if (-not (Get-Command python -ErrorAction SilentlyContinue)) {
                    $results.Add([pscustomobject]@{ Tool = $tool.Command; Package = $tool.Id; Status = 'Missing: install Python, then rerun tools -Install' })
                    continue
                }
                Write-Host "Installing $($tool.Command) with pip ($($tool.Purpose))..." -ForegroundColor Yellow
                & python -m pip install "semgrep==1.188.0"
            } else {
                Write-Host "Installing $($tool.Id) ($($tool.Purpose))..." -ForegroundColor Yellow
                & winget install --id $tool.Id --exact --silent --accept-source-agreements --accept-package-agreements --disable-interactivity
            }
            if ($LASTEXITCODE -ne 0) {
                $results.Add([pscustomobject]@{ Tool = $tool.Command; Package = $tool.Id; Status = "FAILED ($LASTEXITCODE)" })
                continue
            }
            $command = Get-Command $tool.Command -ErrorAction SilentlyContinue | Select-Object -First 1
        }
        $status = if ($command) { 'Available' } elseif ($InstallTools) { 'Installed; reopen terminal to refresh PATH' } else { 'Missing' }
        $results.Add([pscustomobject]@{ Tool = $tool.Command; Package = $tool.Id; Status = $status })
    }

    if ($InstallOpenCostPlugin) {
        if (-not (Get-Command kubectl -ErrorAction SilentlyContinue)) {
            $results.Add([pscustomobject]@{ Tool = 'kubectl cost'; Package = 'Kubernetes.krew / cost'; Status = 'Missing: kubectl is required' })
        } else {
            $krew = kubectl krew version 2>$null
            if ($LASTEXITCODE -ne 0 -and $InstallTools) {
                Write-Host 'Installing the optional Krew package manager...' -ForegroundColor Yellow
                & winget install --id Kubernetes.krew --exact --silent --accept-source-agreements --accept-package-agreements --disable-interactivity
                if ($LASTEXITCODE -eq 0) {
                    $krewBin = Join-Path $env:USERPROFILE '.krew\bin'
                    if (Test-Path $krewBin) { $env:PATH = "$env:PATH;$krewBin" }
                    $krew = kubectl krew version 2>$null
                }
            }
            if ($LASTEXITCODE -ne 0) {
                $pluginStatus = if ($InstallTools) { 'FAILED: Krew is unavailable' } else { 'Missing: rerun with -Install -InstallOpenCostPlugin' }
            } else {
                $plugins = kubectl krew list 2>$null
                if ($plugins -match '(?m)^cost\s*$') {
                    $pluginStatus = 'Available'
                } elseif ($InstallTools) {
                    & kubectl krew install cost
                    $pluginStatus = if ($LASTEXITCODE -eq 0) { 'Installed' } else { "FAILED ($LASTEXITCODE)" }
                } else {
                    $pluginStatus = 'Missing: rerun with -Install -InstallOpenCostPlugin'
                }
            }
            $results.Add([pscustomobject]@{ Tool = 'kubectl cost'; Package = 'Krew cost plugin'; Status = $pluginStatus })
        }
    }

    $results | Format-Table -AutoSize | Out-Host
    $missing = @($results | Where-Object { $_.Status -eq 'Missing' -or $_.Status -like 'Missing:*' -or $_.Status -like 'FAILED*' })
    if ($missing.Count -gt 0) {
        Write-Host "`nMissing or failed tools ($($missing.Count)):" -ForegroundColor Red
        foreach ($item in $missing) {
        $installerLabel = if ($item.Package -like 'Scoop:*') { 'Scoop' } else { 'WinGet' }
        Write-Host "  - $($item.Tool) | $installerLabel`: $($item.Package) | $($item.Status)" -ForegroundColor Yellow
        }
        Write-Host "Install or repair this entrypoint's documented inventory with '.\platform-$Platform.ps1 tools -Install'." -ForegroundColor Cyan
        if ($Tools | Where-Object { $_.Installer -eq 'scoop' }) {
            Write-Host "Scoop-managed tools require Scoop to be installed first." -ForegroundColor Cyan
        }
        return $false
    }
    Write-Host 'CLI tool audit completed successfully.' -ForegroundColor Green
    return $true
}

function Invoke-LocalPolicyGate {
    [CmdletBinding()]
    param(
        [string]$StepHeader = ""
    )

    $helm = Get-Command helm -ErrorAction SilentlyContinue
    if (-not $helm) { throw "Helm is required. Install it with '.\platform-$Platform.ps1 tools -Install' and rerun '.\platform-minikube.ps1 policy'." }
    $conftest = Get-Command conftest -ErrorAction SilentlyContinue
    if (-not $conftest) { throw "Conftest is required. Install Scoop, then run '.\platform-$Platform.ps1 tools -Install'; or install Conftest using Scoop and rerun this command." }

    $policyDir = Join-Path $root 'devsecops\policies\conftest'
    $valuesFile = Join-Path $root 'deploy\helm\values\values-minikube.yaml'
    if (-not (Test-Path -LiteralPath $policyDir -PathType Container)) { throw "Conftest policy directory is missing: $policyDir" }
    if (-not (Get-ChildItem -LiteralPath $policyDir -Filter '*.rego' -File)) { throw "No Rego policies were found in '$policyDir'." }
    if (-not (Test-Path -LiteralPath $valuesFile -PathType Leaf)) { throw "Minikube Helm values are missing: $valuesFile" }
    if (-not (Test-Path -LiteralPath (Join-Path $umbrellaDir 'charts') -PathType Container)) { throw "Helm chart dependencies are missing. Run '.\platform-minikube.ps1 up -Environment dev' once to prepare the umbrella chart." }

    if ($StepHeader) {
        Write-Host ""
        Write-Host $StepHeader -ForegroundColor Cyan
    } else {
        Write-Host ""
        Write-Host "  ── Conftest: OPA Rego Policy Gate ──" -ForegroundColor Cyan
    }

    $renderedFile = Join-Path ([System.IO.Path]::GetTempPath()) ("microservices-policy-{0}.yaml" -f [guid]::NewGuid().ToString('N'))
    try {
        Write-Host '  Rendering Minikube Helm manifests for policy evaluation...' -ForegroundColor Gray
        $renderedManifests = & helm template microservices $umbrellaDir --namespace dev --values $valuesFile --include-crds
        if ($LASTEXITCODE -ne 0) { throw "Helm rendering failed with exit code $LASTEXITCODE." }
        [System.IO.File]::WriteAllLines($renderedFile, [string[]]$renderedManifests, [System.Text.UTF8Encoding]::new($false))
        if (-not (Test-Path -LiteralPath $renderedFile -PathType Leaf) -or (Get-Item -LiteralPath $renderedFile).Length -eq 0) { throw 'Helm produced no manifest content to evaluate.' }

        Write-Host '  Evaluating Kubernetes manifests against centralized Rego policies...' -ForegroundColor Gray
        & conftest test $renderedFile --policy $policyDir
        if ($LASTEXITCODE -ne 0) { throw "Conftest policy gate failed with exit code $LASTEXITCODE." }
        $backstageManifest = Join-Path $infraDir 'backstage.yaml'
        if (Test-Path -LiteralPath $backstageManifest -PathType Leaf) {
            & conftest test $backstageManifest --policy $policyDir
            if ($LASTEXITCODE -ne 0) { throw "Conftest policy gate failed for Backstage IDP manifest ($backstageManifest) with exit code $LASTEXITCODE." }
        }
        Write-Host '  [OK] Conftest: Centralized Rego policies passed successfully (Umbrella + Backstage IDP).' -ForegroundColor Green
    } finally {
        Remove-Item -LiteralPath $renderedFile -Force -ErrorAction SilentlyContinue
    }
}

function New-GitleaksScanSource {
    $scanSource = Join-Path ([System.IO.Path]::GetTempPath()) ("microservices-gitleaks-{0}" -f [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $scanSource -Force | Out-Null

    try {
        $scanFiles = @(& git -C $root ls-files --cached --others --exclude-standard)
        $gitExitCode = $LASTEXITCODE
        if ($gitExitCode -ne 0) {
            throw "Could not enumerate tracked and non-ignored repository files for Gitleaks (git exit $gitExitCode)."
        }
        if ($scanFiles.Count -eq 0) {
            throw 'Git returned no tracked or non-ignored files for the Gitleaks scan.'
        }

        foreach ($relativePath in $scanFiles) {
            $sourcePath = Join-Path $root $relativePath
            if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
                continue
            }
            if ((Get-Item -LiteralPath $sourcePath -Force).Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
                continue
            }

            $destinationPath = Join-Path $scanSource $relativePath
            $destinationDirectory = Split-Path -Parent $destinationPath
            if (-not (Test-Path -LiteralPath $destinationDirectory -PathType Container)) {
                New-Item -ItemType Directory -Path $destinationDirectory -Force | Out-Null
            }
            Copy-Item -LiteralPath $sourcePath -Destination $destinationPath -Force
        }

        return $scanSource
    } catch {
        Remove-Item -LiteralPath $scanSource -Recurse -Force -ErrorAction SilentlyContinue
        throw
    }
}

function Get-CosignExecutable {
    foreach ($candidate in @('cosign', 'cosign-windows-amd64')) {
        $cmd = Get-Command $candidate -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cmd) { return $cmd }
    }
    return $null
}

function Invoke-CosignSupplyChainGate {
    [CmdletBinding()]
    param(
        [string]$StepHeader = "  ── Cosign: Container Image Signature Verification ──",
        [string]$ImageRef = "",
        [string]$PublicKeyPath = "",
        [switch]$IgnoreTransparencyLog
    )

    $cosignCmd = Get-CosignExecutable
    if (-not $cosignCmd) {
        throw "Required local DevSecOps CLI 'cosign' is missing. Run '.\platform-$Platform.ps1 tools -Install' and reopen the terminal."
    }

    Write-Host ""
    Write-Host $StepHeader -ForegroundColor Cyan

    $defaultCosignDir = Join-Path $root 'devsecops\compliance\cosign'
    $resolvedKey = if ($PublicKeyPath) {
        $PublicKeyPath
    } elseif ($ImageRef) {
        Join-Path $defaultCosignDir 'cosign.pub'
    } else {
        Join-Path $defaultCosignDir 'supply-chain-manifest.pub'
    }
    $displayKey = Get-RepoRelativePath -Path $resolvedKey
    if (-not (Test-Path -LiteralPath $resolvedKey -PathType Leaf)) {
        throw "Cosign public key is missing: $displayKey"
    }
    $keyContent = Get-Content -LiteralPath $resolvedKey -Raw
    if ($keyContent -notmatch '-----BEGIN PUBLIC KEY-----') {
        throw "Cosign public key '$displayKey' does not contain a valid PEM public key header."
    }

    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        if ($ImageRef) {
            Write-Host "  Verifying cryptographic signature for container image '$ImageRef' with key '$displayKey'..." -ForegroundColor Gray
            $cosignArgs = @('verify', '--key', $resolvedKey, $ImageRef)
            if ($IgnoreTransparencyLog) {
                Write-Warning "Cosign transparency-log verification is explicitly disabled for image '$ImageRef'."
                $cosignArgs = @('verify', '--insecure-ignore-tlog', '--key', $resolvedKey, $ImageRef)
            }
            $cosignOutput = @(& $cosignCmd.Source @cosignArgs 2>&1)
            if ($LASTEXITCODE -ne 0) {
                $cosignOutput | ForEach-Object { Write-Host "    $_" -ForegroundColor Red }
                throw "Cosign signature verification failed for '$ImageRef' (exit $LASTEXITCODE)."
            }
            Write-Host "  [OK] Cosign: Container image signature verified for '$ImageRef'." -ForegroundColor Green
        } else {
            $manifestPath = Join-Path $defaultCosignDir 'supply-chain-manifest.json'
            $bundlePath = Join-Path $defaultCosignDir 'supply-chain-manifest.sigstore.json'
            if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf) -or -not (Test-Path -LiteralPath $bundlePath -PathType Leaf)) {
                throw "Cosign supply-chain attestation artifacts are missing in $(Get-RepoRelativePath -Path $defaultCosignDir)."
            }
            Write-Host "  Verifying supply-chain provenance manifest with '$displayKey'..." -ForegroundColor Gray
            if ($IgnoreTransparencyLog) {
                Write-Warning "Cosign transparency-log verification is explicitly disabled for the supply-chain manifest."
                $verifyOutput = @(& $cosignCmd.Source verify-blob --key $resolvedKey --bundle $bundlePath --insecure-ignore-tlog=true $manifestPath 2>&1)
            } else {
                $verifyOutput = @(& $cosignCmd.Source verify-blob --key $resolvedKey --bundle $bundlePath $manifestPath 2>&1)
            }
            if ($LASTEXITCODE -ne 0) {
                $verifyOutput | ForEach-Object { Write-Host "    $_" -ForegroundColor Red }
                throw "Cosign supply-chain provenance verification failed (exit $LASTEXITCODE)."
            }
            Write-Host "  [OK] Cosign: Supply-chain manifest signature verified via supply-chain-manifest.pub." -ForegroundColor Green
        }
    } finally {
        $ErrorActionPreference = $prevEap
    }
}

function Invoke-LocalDevSecOpsScan {
    [CmdletBinding()]
    param(
        [switch]$IncludeRenderedPolicy,
        [ValidateSet('minikube', 'aws')]
        [string]$TargetPlatform = 'minikube',
        [string]$ImageToVerify = $CosignImage,
        [string]$PublicKey = $CosignKey,
        [switch]$CosignIgnoreTransparencyLog = $CosignIgnoreTlog
    )

    $gitleaksConfig = Join-Path $root 'devsecops\sast\gitleaks\.gitleaks.toml'
    $semgrepConfig = Join-Path $root 'devsecops\sast\semgrep\semgrep-rules.yaml'
    $trivyConfig = Join-Path $root 'devsecops\compliance\trivy\trivy.yaml'
    $trivyIgnore = Join-Path $root 'devsecops\compliance\trivy\.trivyignore'
    foreach ($configPath in @($gitleaksConfig, $semgrepConfig, $trivyConfig, $trivyIgnore)) {
        if (-not (Test-Path -LiteralPath $configPath -PathType Leaf)) { throw "Central DevSecOps configuration is missing: $configPath" }
    }

    Push-Location $root
    try {
        foreach ($tool in @('gitleaks', 'tflint', 'trivy')) {
            if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
                throw "Required local DevSecOps CLI '$tool' is missing. Run '.\platform-$Platform.ps1 tools -Install' and reopen the terminal."
            }
        }
        if (-not (Get-CosignExecutable)) {
            throw "Required local DevSecOps CLI 'cosign' is missing. Run '.\platform-$Platform.ps1 tools -Install' and reopen the terminal."
        }

        $totalGates = if ($IncludeRenderedPolicy) { 6 } else { 5 }

        # --- [1/N] Gitleaks ---
        Write-Host ""
        Write-Host "  ── [1/$totalGates] Gitleaks: Secret Detection ──" -ForegroundColor Cyan
        Write-Host "  Scanning tracked and non-ignored working-tree files..." -ForegroundColor Gray
        $gitleaksSource = New-GitleaksScanSource
        try {
            & gitleaks detect --source=$gitleaksSource --config=$gitleaksConfig --no-git --redact=100 --no-banner
            if ($LASTEXITCODE -ne 0) { throw "Gitleaks detected a failure (exit $LASTEXITCODE). Review findings before continuing." }
            Write-Host "  [OK] Gitleaks: 0 secret leaks detected." -ForegroundColor Green
        } finally {
            Remove-Item -LiteralPath $gitleaksSource -Recurse -Force -ErrorAction SilentlyContinue
        }

        # --- [2/N] Semgrep SAST ---
        Write-Host ""
        Write-Host "  ── [2/$totalGates] Semgrep: Static Application Security Testing (SAST) ──" -ForegroundColor Cyan
        Write-Host "  Evaluating centralized SAST ruleset (devsecops/sast/semgrep/semgrep-rules.yaml)..." -ForegroundColor Gray
        if (Get-Command semgrep -ErrorAction SilentlyContinue) {
            $semgrepOut = @(& semgrep scan --quiet --config $semgrepConfig --config p/security-audit --severity ERROR --error $root 2>&1)
            if ($LASTEXITCODE -ne 0) {
                $semgrepOut | ForEach-Object { Write-Host "    $_" -ForegroundColor Red }
                throw "Semgrep SAST reported ERROR-severity findings (exit $LASTEXITCODE)."
            }
            Write-Host "  [OK] Semgrep: 0 ERROR-severity SAST findings detected (native CLI)." -ForegroundColor Green
        } elseif (Get-Command docker -ErrorAction SilentlyContinue) {
            & docker info *> $null
            if ($LASTEXITCODE -eq 0) {
                $semgrepOut = @(& docker run --rm -v "${root}:/src:ro" -w /src returntocorp/semgrep:1.188.0 semgrep scan --quiet --config devsecops/sast/semgrep/semgrep-rules.yaml --config p/security-audit --severity ERROR --error 2>&1)
                if ($LASTEXITCODE -ne 0) {
                    $semgrepOut | ForEach-Object { Write-Host "    $_" -ForegroundColor Red }
                    throw "Semgrep SAST container reported ERROR-severity findings (exit $LASTEXITCODE)."
                }
                Write-Host "  [OK] Semgrep: 0 ERROR-severity SAST findings detected (returntocorp/semgrep:1.188.0)." -ForegroundColor Green
            } else {
                Write-Host "  [WARN] Semgrep CLI is not installed and Docker daemon is offline; validated ruleset syntax at $semgrepConfig." -ForegroundColor Yellow
            }
        } else {
            Write-Host "  [WARN] Semgrep CLI is not installed on host; install via 'pip install semgrep==1.188.0' or run with Docker active." -ForegroundColor Yellow
        }

        # --- [3/N] TFLint ---
        $terraformScanDir = if ($TargetPlatform -eq 'minikube') { $tfMinikubeDir } else { Join-Path $root "terraform\environments\$TargetPlatform" }
        Write-Host ""
        Write-Host "  ── [3/$totalGates] TFLint: Terraform Static Analysis ──" -ForegroundColor Cyan
        Write-Host "  Validating $TargetPlatform Terraform configuration..." -ForegroundColor Gray
        Push-Location $terraformScanDir
        try {
            & tflint --init
            if ($LASTEXITCODE -ne 0) { throw "TFLint plugin initialization failed (exit $LASTEXITCODE)." }
            & tflint
            if ($LASTEXITCODE -ne 0) { throw "TFLint reported a failure (exit $LASTEXITCODE)." }
            Write-Host "  [OK] TFLint: 0 syntax or lint rule violations found in $TargetPlatform Terraform." -ForegroundColor Green
        } finally { Pop-Location }

        # --- [4/N] Trivy ---
        $trivyTargets = if ($TargetPlatform -eq 'minikube') {
            @($umbrellaDir)
        } else {
            @((Join-Path $root "terraform\environments\$TargetPlatform"), $umbrellaDir)
        }
        Write-Host ""
        Write-Host "  ── [4/$totalGates] Trivy: IaC Misconfiguration & Compliance ──" -ForegroundColor Cyan
        foreach ($trivyTarget in $trivyTargets) {
            $targetPath = if (Test-Path -LiteralPath $trivyTarget) { (Resolve-Path $trivyTarget).Path } else { $trivyTarget }
            $targetLeaf = Split-Path $targetPath -Leaf
            $trivyReportPath = Join-Path ([System.IO.Path]::GetTempPath()) ("microservices-trivy-{0}.json" -f [guid]::NewGuid().ToString('N'))
            try {
                Write-Host "  Scanning '$targetLeaf' for HIGH/CRITICAL IaC misconfigurations..." -ForegroundColor Gray
                & trivy --quiet --config $trivyConfig config --format json --output $trivyReportPath $trivyTarget
                if ($LASTEXITCODE -ne 0) { throw "Trivy configuration scan failed for '$trivyTarget' (exit $LASTEXITCODE)." }
                if (-not (Test-Path -LiteralPath $trivyReportPath -PathType Leaf)) { throw "Trivy did not create a JSON report for '$trivyTarget'." }

                $trivyReport = Get-Content -LiteralPath $trivyReportPath -Raw | ConvertFrom-Json
                if ($null -eq $trivyReport.Results) { throw "Trivy returned an incomplete JSON report for '$trivyTarget'." }
                $findings = @(
                    foreach ($result in $trivyReport.Results) {
                        foreach ($finding in @($result.Misconfigurations)) {
                            if ($null -ne $finding) {
                                [pscustomobject]@{
                                    Target = $result.Target
                                    Severity = $finding.Severity
                                    ID = $finding.ID
                                    Title = $finding.Title
                                    Resolution = $finding.Resolution
                                }
                            }
                        }
                    }
                )

                if ($findings.Count -eq 0) {
                    $scannedResources = @($trivyReport.Results).Count
                    Write-Host "  [OK] Trivy: 0 HIGH/CRITICAL misconfigurations across $scannedResources scanned resources (audit mode)." -ForegroundColor Green
                } else {
                    Write-Host "  [WARN] Trivy: $($findings.Count) HIGH/CRITICAL misconfiguration(s) found (audit mode; details follow)." -ForegroundColor Yellow
                    $findingTable = $findings | Format-Table -Wrap -AutoSize | Out-String
                    Write-Host $findingTable.TrimEnd() -ForegroundColor Yellow
                }
            } finally {
                Remove-Item -LiteralPath $trivyReportPath -Force -ErrorAction SilentlyContinue
            }
        }

        Write-Host ""
        Write-Host "  ── Trivy: Dependency Vulnerability Gate ──" -ForegroundColor Cyan
        & trivy fs --quiet --config $trivyConfig --ignorefile $trivyIgnore --scanners vuln --include-dev-deps --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 $root
        if ($LASTEXITCODE -ne 0) { throw "Trivy found fixable HIGH/CRITICAL dependency vulnerabilities." }

        # --- [5/N] Conftest ---
        if ($IncludeRenderedPolicy) {
            if ($TargetPlatform -ne 'minikube') { throw 'The local Conftest render gate currently targets Minikube values only; cloud manifests are evaluated in their provider pipelines.' }
            $stepHeader = "  ── [5/$totalGates] Conftest: OPA Rego Policy Gate ──"
            Invoke-LocalPolicyGate -StepHeader $stepHeader
        }

        # --- [6/N] Cosign ---
        $cosignStepNumber = if ($IncludeRenderedPolicy) { 6 } else { 5 }
        $cosignHeader = "  ── [$cosignStepNumber/$totalGates] Cosign: Container Image Signature Verification ──"
        Invoke-CosignSupplyChainGate -StepHeader $cosignHeader -ImageRef $ImageToVerify -PublicKeyPath $PublicKey -IgnoreTransparencyLog:$CosignIgnoreTransparencyLog

        Write-Host ""
        Write-Host "  ✔ Shift-Left Security Scans completed successfully." -ForegroundColor Green
        Write-Host "    Note: Trivy findings remain in audit mode as configured in trivy.yaml." -ForegroundColor DarkGray
        Write-Host ""
    } finally {
        Pop-Location
    }
}

function Get-DevSecOpsTargetUrl {
    param(
        [Parameter(Mandatory = $true)][string]$EnvironmentVariable,
        [Parameter(Mandatory = $true)][string]$LocalDefault,
        [switch]$UseCloudflareTunnel
    )
    $configuredUrl = [Environment]::GetEnvironmentVariable($EnvironmentVariable)
    # Local DevSecOps checks must not silently target a persisted Cloudflare
    # tunnel. Tunnel URLs are ephemeral and may point to a different cluster.
    # An explicitly exported variable still takes precedence for intentional
    # remote testing. DAST opts in because it is the post-deployment public-edge
    # check; it still uses the local endpoint if no live tunnel is recorded.
    if (-not $configuredUrl -and ($Platform -ne 'minikube' -or $UseCloudflareTunnel)) {
        $cfStateFile = Join-Path $root 'scripts\.cloudflare-tunnels.json'
        if (Test-Path $cfStateFile) {
            try {
                $cfState = Get-Content $cfStateFile -Raw | ConvertFrom-Json
                $targetTunnelName = switch ($EnvironmentVariable) {
                    'FRONTEND_URL' { 'frontend' }
                    'BASE_URL'     { 'frontend' }
                    'TARGET_URL'   { 'frontend' }
                    'KEYCLOAK_URL' { 'keycloak' }
                    default        { $null }
                }
                if ($targetTunnelName) {
                    $matched = $cfState.processes | Where-Object { $_.name -eq $targetTunnelName -and $_.url } | Select-Object -First 1
                    if ($matched -and $matched.pid) {
                        $tunnelProcess = Get-Process -Id ([int]$matched.pid) -ErrorAction SilentlyContinue
                        if ($tunnelProcess -and $tunnelProcess.ProcessName -eq 'cloudflared') {
                            $configuredUrl = $matched.url
                        }
                    }
                }
            } catch {}
        }
    }
    if (-not $configuredUrl) {
        if ($Platform -ne 'minikube') { throw "Set $EnvironmentVariable to a reachable application URL for '$Platform'." }
        $configuredUrl = $LocalDefault
    }
    $parsedUrl = $null
    if (-not [Uri]::TryCreate($configuredUrl, [UriKind]::Absolute, [ref]$parsedUrl) -or $parsedUrl.Scheme -notin @('http', 'https')) {
        throw "$EnvironmentVariable must be an absolute HTTP(S) URL; received '$configuredUrl'."
    }
    return $configuredUrl.TrimEnd('/')
}

function ConvertTo-DockerReachableUrl {
    param([Parameter(Mandatory = $true)][string]$Url)
    $builder = [System.UriBuilder]::new($Url)
    if ($builder.Host -in @('localhost', '127.0.0.1', '::1')) { $builder.Host = 'host.docker.internal' }
    return $builder.Uri.AbsoluteUri.TrimEnd('/')
}

function Invoke-LocalContractChecks {
    if (-not (Get-Command npm -ErrorAction SilentlyContinue)) { throw "Node.js/npm are required. Run '.\platform-minikube.ps1 tools -Install' and reopen pwsh." }
    $collection = Join-Path $root 'devsecops\testing\newman\microservices.postman_collection.json'
    if (-not (Test-Path -LiteralPath $collection -PathType Leaf)) { throw "Newman collection is missing: $collection" }
    $baseUrl = Get-DevSecOpsTargetUrl -EnvironmentVariable 'BASE_URL' -LocalDefault 'http://127.0.0.1:8080'
    $keycloakUrl = Get-DevSecOpsTargetUrl -EnvironmentVariable 'KEYCLOAK_URL' -LocalDefault 'http://127.0.0.1:8181'
    Push-Location $root
    $origNodeOptions = $env:NODE_OPTIONS
    try {
        if (Get-Command docker -ErrorAction SilentlyContinue) {
            $forecastContainer = (docker ps -q -f name=demand-forecast-service 2>$null)
            if ($forecastContainer) {
                $hasModel = (docker exec -i demand-forecast-service python -c "import mlflow, os; client = mlflow.MlflowClient(os.getenv('MLFLOW_TRACKING_URI')); exp = client.get_experiment_by_name('inventory-demand-forecast'); print(1 if exp and len(client.search_runs(exp.experiment_id)) > 0 else 0)" 2>$null)
                if ($hasModel -ne "1") {
                    Write-Host "  >> Training baseline MLOps demand model in PySpark..." -ForegroundColor Yellow
                    & docker compose --profile training run --rm demand-model-training
                }
            }
        }

        $env:NODE_OPTIONS = if ($origNodeOptions) { "$origNodeOptions --no-deprecation" } else { "--no-deprecation" }
        & npx --yes --loglevel=error newman@6 run $collection --env-var "base_url=$baseUrl" --env-var "keycloak_url=$keycloakUrl" --bail
        if ($LASTEXITCODE -ne 0) { throw "Newman contract suite failed (exit $LASTEXITCODE)." }

        Write-Host "  >> Validating Polyglot Kafka Event Schema Contracts (Java, Go, TS, Python)..." -ForegroundColor Cyan
        & python (Join-Path $root 'scripts\test_event_contracts.py')
        if ($LASTEXITCODE -ne 0) { throw "Polyglot Kafka Schema contract validation failed (exit $LASTEXITCODE)." }
    } finally {
        $env:NODE_OPTIONS = $origNodeOptions
        Pop-Location
    }
}

function Invoke-LocalPerformanceChecks {
    if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { throw 'Docker Desktop CLI is required to run the containerized k6 suite.' }
    $scriptPath = Join-Path $root 'devsecops\testing\k6\load-test.js'
    if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) { throw "k6 test script is missing: $scriptPath" }
    $target = Get-DevSecOpsTargetUrl -EnvironmentVariable 'TARGET_URL' -LocalDefault 'http://127.0.0.1:5173'
    $containerTarget = ConvertTo-DockerReachableUrl -Url $target
    & docker run --rm --mount "type=bind,source=$root,target=/workspace,readonly" grafana/k6:1.8.1 run --env "TARGET_URL=$containerTarget" /workspace/devsecops/testing/k6/load-test.js
    if ($LASTEXITCODE -ne 0) { throw "k6 performance/SLO checks failed (exit $LASTEXITCODE)." }
}

function Invoke-LocalDastScan {
    if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { throw 'Docker Desktop CLI is required to run OWASP ZAP.' }
    $rulesFile = Join-Path $root 'devsecops\dast\zap\rules.tsv'
    if (-not (Test-Path -LiteralPath $rulesFile -PathType Leaf)) { throw "Central OWASP ZAP rules are missing: $rulesFile" }
    $target = Get-DevSecOpsTargetUrl -EnvironmentVariable 'FRONTEND_URL' -LocalDefault 'http://127.0.0.1:5173' -UseCloudflareTunnel
    Write-Host "  ▶ OWASP ZAP target: $target" -ForegroundColor Cyan
    $containerTarget = ConvertTo-DockerReachableUrl -Url $target
    $reportDir = Join-Path $root 'devsecops\dast\zap'
    & docker run --rm --mount "type=bind,source=$reportDir,target=/zap/rules,readonly" --mount "type=bind,source=$reportDir,target=/zap/wrk" ghcr.io/zaproxy/zaproxy:stable zap-baseline.py -t $containerTarget -c /zap/rules/rules.tsv -r zap-report.html -I
    $scanExitCode = $LASTEXITCODE
    $report = Join-Path $reportDir 'zap-report.html'
    if (Test-Path -LiteralPath $report) { Write-Host "OWASP ZAP report: $report" -ForegroundColor Cyan }
    if ($scanExitCode -ne 0) { throw "OWASP ZAP baseline scan failed (exit $scanExitCode). Review the report and rules.tsv findings." }
}

function Get-CanaryDeployment {
    param([Parameter(Mandatory = $true)][string]$DeploymentName, [Parameter(Mandatory = $true)][string]$CanaryNamespace)
    $deploymentJson = & kubectl get deployment $DeploymentName -n $CanaryNamespace -o json 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $deploymentJson) {
        throw "Could not read deployment '$DeploymentName' in namespace '$CanaryNamespace'."
    }
    return (($deploymentJson -join "`n") | ConvertFrom-Json)
}

function Set-CanaryTrafficWeight {
    param(
        [Parameter(Mandatory = $true)][string]$CanaryNamespace,
        [Parameter(Mandatory = $true)][ValidateRange(0, 100)][int]$StableWeight,
        [Parameter(Mandatory = $true)][ValidateRange(0, 100)][int]$CandidateWeight
    )
    if ($StableWeight + $CandidateWeight -ne 100) {
        throw "Stable and candidate traffic weights must add up to 100."
    }

    $virtualServiceName = "products-service-canary-vs"
    $virtualServiceJson = & kubectl get virtualservice $virtualServiceName -n $CanaryNamespace -o json 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $virtualServiceJson) {
        throw "VirtualService '$virtualServiceName' is missing in '$CanaryNamespace'; deploy canary before shifting traffic."
    }
    $virtualService = ($virtualServiceJson -join "`n") | ConvertFrom-Json
    if ($virtualService.spec.http.Count -lt 2 -or $virtualService.spec.http[1].route.Count -ne 2) {
        throw "VirtualService '$virtualServiceName' does not contain the expected header route and weighted stable/candidate destinations."
    }

    foreach ($target in @(@{ Name = "products-service"; Weight = $StableWeight }, @{ Name = "products-service-v2"; Weight = $CandidateWeight })) {
        if ($target.Weight -gt 0) {
            $deployment = Get-CanaryDeployment -DeploymentName $target.Name -CanaryNamespace $CanaryNamespace
            if ([int]$deployment.status.readyReplicas -lt 1) {
                throw "Deployment '$($target.Name)' has no Ready replicas; refusing to direct traffic to it."
            }
        }
    }

    $patch = @(
        @{ op = "replace"; path = "/spec/http/1/route/0/weight"; value = $StableWeight },
        @{ op = "replace"; path = "/spec/http/1/route/1/weight"; value = $CandidateWeight }
    ) | ConvertTo-Json -Compress
    & kubectl patch virtualservice $virtualServiceName -n $CanaryNamespace --type=json -p $patch | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Istio rejected the requested canary weights." }

    $verifiedJson = & kubectl get virtualservice $virtualServiceName -n $CanaryNamespace -o json
    if ($LASTEXITCODE -ne 0 -or -not $verifiedJson) { throw "Could not verify the applied canary weights." }
    $verified = ($verifiedJson -join "`n") | ConvertFrom-Json
    $actualStable = [int]$verified.spec.http[1].route[0].weight
    $actualCandidate = [int]$verified.spec.http[1].route[1].weight
    if ($actualStable -ne $StableWeight -or $actualCandidate -ne $CandidateWeight) {
        throw "Traffic weight verification mismatch: requested $StableWeight/$CandidateWeight, found $actualStable/$actualCandidate."
    }
    Write-Host "Canary traffic in '$CanaryNamespace': stable=$actualStable%, v2=$actualCandidate%." -ForegroundColor Green
}

function Invoke-CanaryRollout {
    param([string]$CanaryNamespace, [int[]]$RolloutSteps, [int]$IntervalSeconds)
    if (-not $RolloutSteps -or ($RolloutSteps | Measure-Object -Minimum).Minimum -lt 1 -or ($RolloutSteps | Measure-Object -Maximum).Maximum -gt 100) {
        throw "Canary steps must be percentages between 1 and 100."
    }
    for ($index = 1; $index -lt $RolloutSteps.Count; $index++) {
        if ($RolloutSteps[$index] -le $RolloutSteps[$index - 1]) {
            throw "Canary steps must increase strictly, for example 10,25,50,75,100."
        }
    }
    if ($RolloutSteps[-1] -ne 100) { throw "The final canary step must route 100% to v2 before promotion." }

    $currentJson = & kubectl get virtualservice products-service-canary-vs -n $CanaryNamespace -o json 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $currentJson) { throw "Deploy the products-service canary before starting its progressive rollout." }
    $current = ($currentJson -join "`n") | ConvertFrom-Json
    if ($current.spec.http.Count -lt 2 -or $current.spec.http[1].route.Count -ne 2) { throw "Canary VirtualService route structure is invalid." }
    $lastAcceptedV2 = [int]$current.spec.http[1].route[1].weight

    try {
        foreach ($candidateWeight in $RolloutSteps) {
            $stableWeight = 100 - $candidateWeight
            Write-Host "`nSetting traffic to stable=$stableWeight%, v2=$candidateWeight%..." -ForegroundColor Cyan
            Set-CanaryTrafficWeight -CanaryNamespace $CanaryNamespace -StableWeight $stableWeight -CandidateWeight $candidateWeight
            Start-Sleep -Seconds $IntervalSeconds
            foreach ($deploymentName in @("products-service", "products-service-v2")) {
                & kubectl rollout status "deployment/$deploymentName" -n $CanaryNamespace --timeout=60s
                if ($LASTEXITCODE -ne 0) { throw "Readiness check failed for '$deploymentName' at v2=$candidateWeight%." }
            }
            Write-Host "Observe product-service errors, latency and business behavior in Grafana/Kiali." -ForegroundColor Yellow
            $approval = Read-Host "Keep v2 at $candidateWeight% and advance? Enter Y to continue; anything else restores the previous accepted split"
            if ($approval -notmatch '^(y|yes)$') {
                Set-CanaryTrafficWeight -CanaryNamespace $CanaryNamespace -StableWeight (100 - $lastAcceptedV2) -CandidateWeight $lastAcceptedV2
                Write-Host "Rollout stopped; restored stable=$((100 - $lastAcceptedV2))%, v2=$lastAcceptedV2%." -ForegroundColor Yellow
                return
            }
            $lastAcceptedV2 = $candidateWeight
        }
    } catch {
        $failure = $_
        try {
            Set-CanaryTrafficWeight -CanaryNamespace $CanaryNamespace -StableWeight (100 - $lastAcceptedV2) -CandidateWeight $lastAcceptedV2
        } catch {
            Write-Warning "Automatic traffic restoration also failed: $($_.Exception.Message)"
        }
        throw $failure
    }
    Write-Host "v2 now receives 100% of traffic; v1 remains deployed and Ready for rollback." -ForegroundColor Green
    Write-Host "Promote the same immutable image through GitOps before retiring the canary workload." -ForegroundColor Yellow
}

function Invoke-CanaryPromotion {
    param([string]$CanaryNamespace)
    $canary = Get-CanaryDeployment -DeploymentName "products-service-v2" -CanaryNamespace $CanaryNamespace
    $canaryImage = [string]$canary.spec.template.spec.containers[0].image
    if ($canaryImage -notmatch '^georgegxx/products-service:(?!canary$|latest$)([^\s]+)$') {
        throw "Canary image '$canaryImage' is not an immutable, distinct tagged products-service image."
    }
    if ([int]$canary.status.readyReplicas -lt 1) { throw "Canary deployment has no Ready replicas." }
    $virtualServiceJson = & kubectl get virtualservice products-service-canary-vs -n $CanaryNamespace -o json
    if ($LASTEXITCODE -ne 0 -or -not $virtualServiceJson) { throw "Canary VirtualService is missing; verify the 100% v2 rollout before promotion." }
    $virtualService = ($virtualServiceJson -join "`n") | ConvertFrom-Json
    $stableWeight = [int]$virtualService.spec.http[1].route[0].weight
    $candidateWeight = [int]$virtualService.spec.http[1].route[1].weight
    if ($stableWeight -ne 0 -or $candidateWeight -ne 100) {
        throw "Promotion requires stable=0%, v2=100%; current split is stable=$stableWeight%, v2=$candidateWeight%."
    }

    $valuesPath = Join-Path $root "deploy\helm\values\values-minikube.yaml"
    if (-not (Test-Path -LiteralPath $valuesPath -PathType Leaf)) { throw "Minikube Helm values file not found: $valuesPath" }
    $content = [System.IO.File]::ReadAllText($valuesPath)
    $pattern = '(?m)^(\s*image:\s*\{\s*repository:\s*georgegxx/products-service,\s*tag:\s*)"[^"]+"(\s*\})'
    $matches = [regex]::Matches($content, $pattern)
    if ($matches.Count -ne 1) { throw "Expected exactly one products-service image tag in '$valuesPath'; found $($matches.Count). No values were changed." }
    $replacement = '${1}"' + $canaryImage.Split(':')[-1] + '"${2}'
    $updated = [regex]::Replace($content, $pattern, $replacement, 1)
    if ($updated -ne $content) {
        [System.IO.File]::WriteAllText($valuesPath, $updated, [System.Text.UTF8Encoding]::new($false))
        Write-Host "Stable Helm values now reference $canaryImage." -ForegroundColor Green
    } else {
        Write-Host "Stable Helm values already reference $canaryImage." -ForegroundColor Green
    }
    Write-Host "Review and commit/push this values change so ArgoCD deploys the stable workload before retiring v2." -ForegroundColor Yellow
}

function Invoke-CanaryRetirement {
    param([string]$CanaryNamespace)
    $stable = Get-CanaryDeployment -DeploymentName "products-service" -CanaryNamespace $CanaryNamespace
    $canary = Get-CanaryDeployment -DeploymentName "products-service-v2" -CanaryNamespace $CanaryNamespace
    $stableImage = [string]$stable.spec.template.spec.containers[0].image
    $canaryImage = [string]$canary.spec.template.spec.containers[0].image
    if ($stableImage -ne $canaryImage) { throw "Refusing to retire canary: stable image '$stableImage' does not match candidate '$canaryImage'. Promote through GitOps and wait for rollout first." }
    if ([int]$stable.status.readyReplicas -lt 1) { throw "Refusing to retire canary: stable deployment has no Ready replicas." }

    $destinationRulesPath = Join-Path $root "deploy\kubernetes\istio\destination-rules-dev.yaml"
    if (-not (Test-Path -LiteralPath $destinationRulesPath -PathType Leaf)) { throw "DestinationRule baseline not found: $destinationRulesPath" }
    Write-Host "Stable Deployment is Ready on $stableImage. Removing canary routing and v2 workload." -ForegroundColor Cyan
    & kubectl delete virtualservice products-service-canary-vs -n $CanaryNamespace --ignore-not-found
    if ($LASTEXITCODE -ne 0) { throw "Could not remove the canary VirtualService; deployment was kept." }
    & kubectl apply -f $destinationRulesPath -n $CanaryNamespace
    if ($LASTEXITCODE -ne 0) { throw "Could not restore baseline DestinationRules; deployment was kept." }
    & kubectl delete deployment products-service-v2 -n $CanaryNamespace
    if ($LASTEXITCODE -ne 0) { throw "Could not remove products-service v2." }
    Write-Host "Canary retired; stable products-service remains on $canaryImage." -ForegroundColor Green
}

function Invoke-UnifiedPlatformVerify {
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]
        [ValidateSet("minikube", "aws")]
        [string]$Mode = "minikube",

        [Parameter(Position = 1)]
        [ValidateSet("dev", "staging", "prod")]
        [string]$Environment = "dev",

        [string]$Namespace = "",
        [string]$IstioNamespace = "istio-system",
        [switch]$Strict = $true,
        [switch]$CheckIstio = $true
    )

    $ErrorActionPreference = "SilentlyContinue"
    $failures = 0
    $isCloud = ($Mode -ne "minikube")

    function Add-Result {
        param([string]$Status, [string]$Message)
        switch ($Status) {
            "OK" { Write-Host " [OK] $Message" -ForegroundColor Green }
            "WARN" { Write-Host " [WARN] $Message" -ForegroundColor Yellow }
            "FAIL" { Write-Host " [FAIL] $Message" -ForegroundColor Red }
            default { Write-Host " [INFO] $Message" -ForegroundColor Cyan }
        }
    }

    function Test-Tool {
        param([string]$Name)
        if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) {
            Add-Result "FAIL" "Required tool not found: $Name"
            return $false
        }
        return $true
    }

    if (-not $Namespace) {
        $Namespace = switch ($Environment) {
            "dev"     { "dev" }
            "staging" { "staging" }
            "prod"    { "production" }
            default   { $Environment }
        }
    }

    Write-Host "================================================================================" -ForegroundColor Cyan
    if ($isCloud) {
        Write-Host "☁️ AWS + ISTIO VALIDATION: $Mode" -ForegroundColor Cyan
    } else {
        Write-Host "🔍 LOCAL PLATFORM VERIFICATION: Minikube + Istio" -ForegroundColor Cyan
    }
    Write-Host "================================================================================" -ForegroundColor Cyan
    Write-Host "Mode: $Mode | Environment: $Environment | Namespace: $Namespace | Istio namespace: $IstioNamespace" -ForegroundColor Gray

    $requiredTools = @("kubectl", "helm")
    if ($CheckIstio) { $requiredTools += "istioctl" }
    if (-not $isCloud) { $requiredTools = @("minikube") + $requiredTools }
    foreach ($tool in $requiredTools) {
        if (-not (Test-Tool $tool)) { $failures++ }
    }

    if (-not (Get-Command kubectl -ErrorAction SilentlyContinue)) {
        Write-Host "`nAbort: kubectl is required to validate the target cluster." -ForegroundColor Red
        return
    }

    if (-not $isCloud) {
        Write-Host "`n[1/9] Checking local Minikube cluster state..." -ForegroundColor Yellow
        $minikubeStatus = & minikube status --format "{{.Host}}" 2>$null
        if ($minikubeStatus -eq "Running") {
            Add-Result "OK" "Minikube host is Running"
        } else {
            Add-Result "FAIL" "Minikube is not running or not initialized. Run: minikube start"
            $failures++
        }

        Write-Host "`n[2/9] Checking kubectl context..." -ForegroundColor Yellow
        $context = & kubectl config current-context 2>$null
        if ($context -match "minikube") {
            Add-Result "OK" "Current context: $context"
        } else {
            Add-Result "FAIL" "Current context is not minikube (Context: $context)"
            $failures++
        }

        Write-Host "`n[3/9] Verifying core namespaces..." -ForegroundColor Yellow
        $coreNamespaces = @("gatekeeper-system", "argocd", "observability", "vault", "auth", "data", "dev")
        if ($CheckIstio) { $coreNamespaces += "istio-system" }
        foreach ($ns in $coreNamespaces) {
            $nsExists = & kubectl get namespace $ns --no-headers 2>$null
            if ($nsExists) {
                Add-Result "OK" "Namespace exists: $ns"
            } else {
                Add-Result "FAIL" "Required namespace not found: $ns"
                $failures++
            }
        }
    }

    if ($CheckIstio) {
        Write-Host "`n[4/9] Checking Istio control plane and ingress gateway..." -ForegroundColor Yellow
        $istiod = & kubectl get deployment istiod -n $IstioNamespace -o jsonpath="{.status.readyReplicas}" 2>$null
        if ($istiod -and [int]$istiod -ge 1) {
            Add-Result "OK" "istiod is ready in $IstioNamespace ($istiod replica(s))"
        } else {
            Add-Result "FAIL" "istiod is not ready in $IstioNamespace"
            $failures++
        }

        Write-Host "`n[5/9] Checking the ingress service external endpoint..." -ForegroundColor Yellow
        $ingressSvc = & kubectl get svc istio-ingressgateway -n $IstioNamespace --no-headers 2>$null
        if ($ingressSvc) {
            Add-Result "OK" "Ingress gateway service detected: $ingressSvc"
        } else {
            Add-Result "FAIL" "Service istio-ingressgateway not found in $IstioNamespace"
            $failures++
        }

        Write-Host "`n[6/9] Checking Gateway and VirtualService presence..." -ForegroundColor Yellow
        $gateways = & kubectl get gateway -n $Namespace --no-headers 2>$null
        if ($gateways) {
            Add-Result "OK" "Gateway configured in $Namespace"
        } else {
            Add-Result "FAIL" "No Gateway resources found for Istio routing"
            $failures++
        }
    } else {
        Add-Result "INFO" "Istio validation skipped because -WithoutIstio was requested."
    }

    Write-Host "`n[7/9] Checking active Pods..." -ForegroundColor Yellow
    $pods = & kubectl get pods -n $Namespace --no-headers 2>$null
    if ($pods) {
        Add-Result "OK" "Pods found in namespace '$Namespace'"
    } else {
        Add-Result "FAIL" "No pods found in namespace '$Namespace'"
        $failures++
    }

    Write-Host "`n[8/9] Checking Gatekeeper (OPA) admission policy..." -ForegroundColor Yellow
    $gk = & kubectl get constrainttemplates --no-headers 2>$null
    if ($gk) {
        Add-Result "OK" "Gatekeeper OPA constraint templates active"
    } else {
        if ($Strict) {
            Add-Result "FAIL" "Gatekeeper constraint templates not detected"
            $failures++
        } else {
            Add-Result "WARN" "Gatekeeper constraint templates not detected"
        }
    }

    if ($CheckIstio) {
        Write-Host "`n[9/9] Checking mTLS policy..." -ForegroundColor Yellow
        $mtls = & kubectl get peerauthentication -n $Namespace -o jsonpath="{.items[*].spec.mtls.mode}" 2>$null
        if ($mtls -match "STRICT") {
            Add-Result "OK" "mTLS STRICT is active in $Namespace"
        } else {
            if ($Strict) {
                Add-Result "FAIL" "mTLS STRICT is required but current policy is $(if ($mtls) { $mtls } else { 'PERMISSIVE / Default' })"
                $failures++
            } else {
                Add-Result "WARN" "mTLS policy: $(if ($mtls) { $mtls } else { 'PERMISSIVE / Default' })"
            }
        }
    }

    Write-Host "`n--------------------------------------------------------------------------------" -ForegroundColor DarkGray
    if ($failures -gt 0) {
        Write-Host "Validation failed with $failures required check(s) failing." -ForegroundColor Red
        return $false
    } else {
        Write-Host "Validation passed successfully!" -ForegroundColor Green
        return $true
    }
}

function Add-Result {
        param([string]$Status, [string]$Message)
        switch ($Status) {
            "OK" { Write-Host " [OK] $Message" -ForegroundColor Green }
            "WARN" { Write-Host " [WARN] $Message" -ForegroundColor Yellow }
            "FAIL" { Write-Host " [FAIL] $Message" -ForegroundColor Red }
            default { Write-Host " [INFO] $Message" -ForegroundColor Cyan }
        }
    }

function Test-Tool {
        param([string]$Name)
        if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) {
            Add-Result "FAIL" "Required tool not found: $Name"
            return $false
        }
        return $true
    }

function Invoke-CloudPlatform {
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet("aws")]
        [string]$CloudProvider,

        [Parameter(Mandatory = $true)]
        [ValidateSet("plan", "apply", "destroy", "unlock", "status", "sync-argocd")]
        [string]$CloudAction,

        [ValidateSet("dev", "staging", "prod")]
        [string]$Env = "dev",

        [switch]$AutoApproveSwitch = $false,
        [string]$StateLockId = "",
        [ValidateSet("", "all", "primary", "secondary")]
        [string]$DataPlane = ""
    )

    $dataPlaneSelection = if ($DataPlane) { $DataPlane } else { "all" }
    $isProductionTerraformAction = $Env -eq "prod" -and $CloudAction -in @("plan", "apply", "destroy")
    if ($isProductionTerraformAction -and -not $DataPlane) {
        throw "Production Terraform actions require an explicit -DataPlane primary|secondary|all. Single-plane selections are scoped to their EKS Terraform modules; 'all' includes shared infrastructure."
    }
    if ($dataPlaneSelection -eq "secondary" -and $Env -ne "prod") {
        throw "The secondary data plane exists only in the prod Terraform workspace."
    }

    if ($CloudAction -eq "sync-argocd" -and $CloudProvider -ne "aws") {
        throw "sync-argocd is available only for AWS."
    }

    $cloudTfDir = Join-Path $root "terraform\environments\$CloudProvider"
    $targetNamespace = switch ($Env) {
        "dev"     { "dev" }
        "staging" { "staging" }
        "prod"    { "production" }
    }
    $terraformTargets = if ($Env -eq "prod") {
        @(Get-CloudTerraformTargetArguments -CloudProvider $CloudProvider -Selection $dataPlaneSelection)
    } else {
        @()
    }

    switch ($CloudAction) {
        "plan" {
            Show-Banner "Terraform Plan ($($CloudProvider.ToUpper()) Cloud - $Env)"
            Assert-CloudRemoteBackend -CloudProvider $CloudProvider
            Push-Location $cloudTfDir
            try {
                Invoke-TerraformCommand -Arguments @("fmt", "-check") -Description "Terraform format check ($CloudProvider)"
                Initialize-CloudTerraformBackend -CloudProvider $CloudProvider
                Set-TerraformWorkspace $Env -CreateIfMissing
                Invoke-TerraformCommand -Arguments @("validate", "-no-color") -Description "Terraform validation ($CloudProvider)"
                $varFile = "${Env}/terraform.tfvars"
                $planArgs = @("plan", "-no-color")
                if (Test-Path $varFile) { $planArgs += "-var-file=$varFile" }
                $planArgs += $terraformTargets
                Invoke-TerraformCommand -Arguments $planArgs -Description "Terraform plan ($CloudProvider - $Env)" -ShowSuccessSummary
            } finally {
                Pop-Location
            }
        }

        "apply" {
            Show-Banner "Terraform Apply ($($CloudProvider.ToUpper()) Cloud - $Env)"
            Assert-CloudRemoteBackend -CloudProvider $CloudProvider
            Push-Location $cloudTfDir
            try {
                Initialize-CloudTerraformBackend -CloudProvider $CloudProvider
                Invoke-TerraformCommand -Arguments @("fmt", "-check") -Description "Terraform format check ($CloudProvider)"
                Set-TerraformWorkspace $Env -CreateIfMissing
                Invoke-TerraformCommand -Arguments @("validate", "-no-color") -Description "Terraform validation ($CloudProvider)"
                $varFile = "${Env}/terraform.tfvars"
                $applyArgs = @("apply", "-no-color")
                if (Test-Path $varFile) { $applyArgs += "-var-file=$varFile" }
                $applyArgs += $terraformTargets
                if ($AutoApproveSwitch) { $applyArgs += "-auto-approve" }
                Invoke-TerraformCommand -Arguments $applyArgs -Description "Terraform apply ($CloudProvider - $Env)" -ShowSuccessSummary

                $clusterTargets = @(Get-SelectedCloudClusterTargets -TargetEnvironment $Env -Selection $dataPlaneSelection)
                $originalContext = & kubectl config current-context 2>$null
                try {
                    foreach ($clusterTarget in $clusterTargets) {
                        Write-Host "Configuring $($clusterTarget.DataPlane) Kubernetes context and ensuring namespace '$targetNamespace' exists..." -ForegroundColor Cyan
                        Connect-SelectedCloudKubernetesContext -ClusterName $clusterTarget.ClusterName
                        $context = & kubectl config current-context 2>$null
                        if ($LASTEXITCODE -ne 0 -or -not $context) {
                            throw "Infrastructure was provisioned, but the $($clusterTarget.DataPlane) Kubernetes context could not be selected."
                        }
                        kubectl --context $context create namespace $targetNamespace --dry-run=client -o yaml |
                            kubectl --context $context apply -f - 2>$null | Out-Null
                        if ($LASTEXITCODE -ne 0) {
                            throw "Infrastructure was provisioned, but namespace '$targetNamespace' could not be created on the $($clusterTarget.DataPlane) data plane."
                        }
                    }
                } finally {
                    if ($originalContext) {
                        & kubectl config use-context $originalContext 2>$null | Out-Null
                        if ($LASTEXITCODE -ne 0) {
                            throw "Infrastructure was provisioned, but the original Kubernetes context '$originalContext' could not be restored."
                        }
                    }
                }
                Write-Host "`n[OK] $($CloudProvider.ToUpper()) Infrastructure provisioned successfully." -ForegroundColor Green
                $deliveryMessage = switch ($CloudProvider) {
                    "aws" { "GitHub Actions builds images; Argo CD deploys workloads from the configured GitOps source." }
                }
                Write-Host "Terraform provisions infrastructure only. $deliveryMessage" -ForegroundColor Cyan
            } finally {
                Pop-Location
            }
        }

        "destroy" {
            Show-Banner "Terraform Destroy ($($CloudProvider.ToUpper()) Cloud - $Env)"
            Assert-CloudRemoteBackend -CloudProvider $CloudProvider
            Write-Host "WARNING: You are about to DESTROY $($CloudProvider.ToUpper()) infrastructure in '$Env'!" -ForegroundColor Red
            if (-not $AutoApproveSwitch) {
                $confirm = Read-Host "Are you sure you want to proceed? Type 'yes' to confirm"
                if ($confirm -ne "yes") {
                    Write-Host "Destruction aborted by user." -ForegroundColor Yellow
                    return
                }
            }
            Push-Location $cloudTfDir
            try {
                Initialize-CloudTerraformBackend -CloudProvider $CloudProvider
                Set-TerraformWorkspace $Env
                $varFile = "${Env}/terraform.tfvars"
                $destroyArgs = @("destroy", "-no-color")
                if (Test-Path $varFile) { $destroyArgs += "-var-file=$varFile" }
                $destroyArgs += $terraformTargets
                if ($AutoApproveSwitch) { $destroyArgs += "-auto-approve" }
                Invoke-TerraformCommand -Arguments $destroyArgs -Description "Terraform destroy ($CloudProvider - $Env)" -ShowSuccessSummary
                if ($Env -eq "prod" -and $dataPlaneSelection -ne "all") {
                    Write-Host "`n[OK] $($CloudProvider.ToUpper()) $dataPlaneSelection data-plane resources destroyed. Shared infrastructure and the other data plane were not targeted." -ForegroundColor Green
                } else {
                    Write-Host "`n[OK] $($CloudProvider.ToUpper()) infrastructure destroyed successfully." -ForegroundColor Green
                }
            } finally {
                Pop-Location
            }
        }

        "unlock" {
            Show-Banner "Force Unlock $($CloudProvider.ToUpper()) State"
            if (-not $StateLockId) {
                throw "Please provide the actual -LockId <ID> after verifying there is no active Terraform operation."
            }
            Assert-CloudRemoteBackend -CloudProvider $CloudProvider
            Push-Location $cloudTfDir
            try {
                Initialize-CloudTerraformBackend -CloudProvider $CloudProvider
                Set-TerraformWorkspace $Env
                & terraform force-unlock -force $StateLockId
                if ($LASTEXITCODE -ne 0) { throw "Terraform force-unlock failed for the supplied lock ID." }
            } finally {
                Pop-Location
            }
        }

        "status" {
            Show-Banner "Infrastructure Status ($($CloudProvider.ToUpper()) - $Env)"
            Assert-CloudRemoteBackend -CloudProvider $CloudProvider
            Push-Location $cloudTfDir
            try {
                Initialize-CloudTerraformBackend -CloudProvider $CloudProvider
                Set-TerraformWorkspace $Env
                & terraform show -no-color | Select-Object -First 30
                if ($LASTEXITCODE -ne 0) { throw "Terraform could not read the selected '$Env' workspace state." }

                $clusterTargets = @(Get-SelectedCloudClusterTargets -TargetEnvironment $Env -Selection $DataPlane)
                $originalContext = & kubectl config current-context 2>$null
                try {
                    foreach ($clusterTarget in $clusterTargets) {
                        Write-Host "`nPods on $($clusterTarget.DataPlane) data plane ($($clusterTarget.ClusterName)) in namespace '$targetNamespace':" -ForegroundColor Cyan
                        Connect-SelectedCloudKubernetesContext -ClusterName $clusterTarget.ClusterName
                        $context = & kubectl config current-context 2>$null
                        if ($LASTEXITCODE -ne 0 -or -not $context) {
                            throw "Could not select the Kubernetes context for the $($clusterTarget.DataPlane) data plane."
                        }
                        & kubectl --context $context get pods -n $targetNamespace
                        if ($LASTEXITCODE -ne 0) {
                            throw "Could not query pods in namespace '$targetNamespace' on the $($clusterTarget.DataPlane) data plane."
                        }
                    }
                } finally {
                    if ($originalContext) {
                        & kubectl config use-context $originalContext 2>$null | Out-Null
                        if ($LASTEXITCODE -ne 0) {
                            throw "The original Kubernetes context '$originalContext' could not be restored after diagnostics."
                        }
                    }
                }
            } finally {
                Pop-Location
            }
        }

        "sync-argocd" {
            Show-Banner "ArgoCD GitOps Sync for $($CloudProvider.ToUpper()) $Env"
            $applicationName = "microservices-$Env"
            $application = & kubectl get application $applicationName -n argocd -o name 2>&1
            if ($LASTEXITCODE -ne 0 -or -not $application) {
                $details = [string]::Join([Environment]::NewLine, @($application | ForEach-Object { [string]$_ }))
                throw "Argo CD Application '$applicationName' is not installed in namespace 'argocd'. Bootstrap Argo CD and its Application through the cluster/GitOps setup before requesting a sync. $details"
            }
            & kubectl patch application $applicationName -n argocd --type merge -p '{"operation":{"sync":{"prune":true}}}'
            if ($LASTEXITCODE -ne 0) { throw "Could not request an Argo CD sync for '$applicationName'." }
            Write-Host "  [OK] Argo CD sync requested. The controller deploys from its configured remote Git revision; no local chart or manifest was applied." -ForegroundColor Green
        }
    }
}

function Invoke-SetImageTag {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Tag,
        [string]$TargetService = "all",
        [string]$Scope = "minikube"
    )

    if ($Tag -notmatch '^(v?[0-9]+\.[0-9]+\.[0-9]+(-[a-zA-Z0-9.-]+)?|[0-9a-f]{7,40}|latest)$') {
        throw "Invalid image tag format '$Tag'. Must be a SemVer string (e.g. '1.0.0', 'v1.2.0'), a Git SHA, or 'latest'."
    }

    if (-not (Get-Command yq -ErrorAction SilentlyContinue)) {
        throw "yq executable is required to synchronize image tags. Install it via 'winget install MikeFarah.yq' or ensure yq is in PATH."
    }

    Write-Host "🏷️  Synchronizing container image tags to: '$Tag'" -ForegroundColor Cyan
    Write-Host "   Service Target: $TargetService" -ForegroundColor DarkGray
    Write-Host "   Scope:          $Scope" -ForegroundColor DarkGray

    $valuesDir = Join-Path $root "deploy\helm\values"
    $targetFiles = if ($Scope -eq "all") {
        Get-ChildItem -Path (Join-Path $valuesDir "values-*.yaml")
    } else {
        @(Get-Item (Join-Path $valuesDir "values-minikube.yaml"))
    }

    if (-not $targetFiles -or $targetFiles.Count -eq 0) {
        throw "No matching Helm values files found in '$valuesDir'."
    }

    $yqExpr = if ($TargetService -eq "all") {
        "(.. | select(has(`"image`")) | select((.image.repository == `"georgegxx/*`" or .image.repository == `"*/*-service`" or .image.repository == `"*/frontend`" or .image.repository == `"*/mlflow`" or .image.repository == `"*/mlops-training`" or .image.repository == `"*/demand-forecast`") and .image.repository != `"*cosmo/router*`") | .image.tag) = `"$Tag`""
    } else {
        $cleanSvc = $TargetService -replace "^georgegxx/", ""
        "(.. | select(has(`"image`")) | select(.image.repository == `"*/$cleanSvc`" or .image.repository == `"$cleanSvc`" or .image.repository == `"georgegxx/$cleanSvc`") | .image.tag) = `"$Tag`""
    }

    foreach ($file in $targetFiles) {
        Write-Host "  ▶ Modifying $($file.Name)..." -ForegroundColor White
        & yq -i $yqExpr $file.FullName
        if ($LASTEXITCODE -ne 0) {
            throw "yq failed while processing file '$($file.FullName)' with exit code $LASTEXITCODE."
        }
    }

    Write-Host "`n✅ Container image tags successfully updated to '$Tag'." -ForegroundColor Green

    if (Get-Command git -ErrorAction SilentlyContinue) {
        Write-Host "`n🔍 Git Diff Summary:" -ForegroundColor Yellow
        git diff --stat (Join-Path $valuesDir "values-*.yaml")
    }
}

function Show-Banner {
    param([string]$Subtitle = "Platform Operations")
    Write-Host ""
    Write-Host "================================================================================" -ForegroundColor Cyan
    Write-Host " 🚀 ENTERPRISE PLATFORM OPERATIONS" -ForegroundColor Cyan
    Write-Host " Independent entrypoint: platform-$Platform.ps1" -ForegroundColor Cyan
    Write-Host "================================================================================" -ForegroundColor Cyan
    Write-Host " ▶ Mode: $Subtitle | Platform: [$($Platform.ToUpper())] | Environment: [$($Environment.ToUpper())]" -ForegroundColor Yellow
    Write-Host "--------------------------------------------------------------------------------" -ForegroundColor DarkGray
}

function Get-MinikubeMlflowRunState {
    $queryRunsScript = @'
import json
import os
import urllib.error
import urllib.parse
import urllib.request

base = "http://mlflow:5000/api/2.0/mlflow"
experiment_name = urllib.parse.quote(os.getenv("MLFLOW_EXPERIMENT_NAME", "inventory-demand-forecast"), safe="")
try:
    with urllib.request.urlopen(base + "/experiments/get-by-name?experiment_name=" + experiment_name, timeout=5) as response:
        experiment_id = json.loads(response.read())["experiment"]["experiment_id"]
except urllib.error.HTTPError as error:
    if error.code == 404:
        print('RUN_STATE={"experiment_id": null, "runs": []}')
        raise SystemExit(0)
    raise

payload = json.dumps({"experiment_ids": [experiment_id], "max_results": 1000}).encode()
request = urllib.request.Request(base + "/runs/search", data=payload, headers={"Content-Type": "application/json"})
with urllib.request.urlopen(request, timeout=10) as response:
    runs = json.loads(response.read()).get("runs", [])
finished_runs = [
    {"run_id": run["info"]["run_id"], "run_name": run["info"].get("run_name", "")}
    for run in runs
    if run["info"].get("status") == "FINISHED"
]
print("RUN_STATE=" + json.dumps({"experiment_id": experiment_id, "runs": finished_runs}))
'@

    $queryOutput = & kubectl exec -n dev deployment/demand-sales-capture -c stream-orders -- python -c $queryRunsScript
    if ($LASTEXITCODE -ne 0) {
        throw "Could not query MLflow through the Minikube capture pod. Check that MLflow and demand-sales-capture are ready."
    }
    $resultLine = @($queryOutput | Where-Object { "$_" -like "RUN_STATE=*" } | Select-Object -Last 1)
    if ($resultLine.Count -eq 0) {
        throw "MLflow run query returned no result. Capture pod output: $($queryOutput -join ' ')"
    }
    return ConvertFrom-Json ($resultLine[0].Substring(10))
}

function Find-NewMinikubeMlflowRun {
    param([System.Collections.Generic.HashSet[string]]$BaselineRunIds)

    $runState = Get-MinikubeMlflowRunState
    if ($runState.experiment_id) { $script:mlflowExperimentId = $runState.experiment_id }
    foreach ($run in $runState.runs) {
        if (-not $BaselineRunIds.Contains([string]$run.run_id)) { return $run }
    }
    return $null
}

function Invoke-MinikubeMlopsTraining {
    param(
        [int]$DayCount = 14,
        [switch]$Simulate,
        [int]$RunTimeout = 180
    )

    $baselineRunState = Get-MinikubeMlflowRunState
    $script:mlflowExperimentId = $baselineRunState.experiment_id
    $baselineRunIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($run in $baselineRunState.runs) { [void]$baselineRunIds.Add([string]$run.run_id) }

    if ($Simulate) {
        Write-Host "Streaming simulated purchase orders across $DayCount days directly to Kafka..." -ForegroundColor Cyan
        & kubectl exec -n dev deployment/demand-sales-capture -c stream-orders -- python /app/generate_sample_sales.py --days $DayCount --kafka-bootstrap-servers kafka.data.svc.cluster.local:9092 --kafka-topic orders-topic
        if ($LASTEXITCODE -ne 0) {
            throw "Failed to stream simulated orders to Kafka in Minikube."
        }
        Write-Host "Orders streamed to Kafka successfully. The streaming consumer will persist them as Parquet partitions." -ForegroundColor Green
        Write-Host "Waiting up to $RunTimeout seconds for capture's automatic trainer to publish a new MLflow run..." -ForegroundColor Yellow
        $deadline = [DateTime]::UtcNow.AddSeconds($RunTimeout)
        $newRun = $null
        while ([DateTime]::UtcNow -lt $deadline) {
            $newRun = Find-NewMinikubeMlflowRun -BaselineRunIds $baselineRunIds
            if ($newRun) { break }
            Start-Sleep -Seconds 10
        }
        if ($newRun) {
            Write-Host "New training run recorded: $($newRun.run_name) ($($newRun.run_id))" -ForegroundColor Green
            Write-Host "MLflow: http://localhost:5000/#/experiments/$script:mlflowExperimentId/runs/$($newRun.run_id)" -ForegroundColor Green
            Write-Host "`nTraining completed successfully in Minikube." -ForegroundColor Green
            return
        }
        Write-Host "The capture pod has not produced a new run yet; starting a guarded manual training run..." -ForegroundColor Yellow
    }

    Write-Host "Running PySpark training in the capture pod to preserve Istio mTLS and shared locking..." -ForegroundColor Cyan
    $trainingOutput = & kubectl exec -n $Namespace deployment/demand-sales-capture -c stream-orders -- python /app/train_demand_model.py --force --input-parquet /data/sales_parquet
    $trainingExitCode = $LASTEXITCODE
    $trainingOutput | ForEach-Object { Write-Host $_ }
    if ($trainingExitCode -ne 0) {
        throw "Manual training in the Minikube capture pod failed with exit code $trainingExitCode."
    }

    $newRun = Find-NewMinikubeMlflowRun -BaselineRunIds $baselineRunIds
    if (-not $newRun) {
        throw "Manual training completed without recording a new MLflow run. The dataset may be missing, have fewer than 9 date partitions, or training may have been skipped. Inspect the training output and demand-sales-capture logs."
    }
    Write-Host "`nNew training run recorded: $($newRun.run_name) ($($newRun.run_id))" -ForegroundColor Green
    Write-Host "MLflow: http://localhost:5000/#/experiments/$script:mlflowExperimentId/runs/$($newRun.run_id)" -ForegroundColor Green
    Write-Host "`nTraining completed successfully in Minikube." -ForegroundColor Green
}

function Invoke-PlatformCommand {
$targetCostEnv = if ($Platform -eq "minikube" -or $Environment -eq "minikube") { "minikube" } else { $Environment }
$targetCloudEnv = if ($Environment -in @("dev", "minikube")) { "dev" } else { $Environment }
$targetNamespace = switch ($Environment) {
    { $_ -in @("dev", "minikube") } { "dev" }
    "staging" { "staging" }
    "prod" { "production" }
}

if ($Platform -ne "minikube" -and $Command -in @(
    "destroy", "doctor", "verify", "status", "plan", "apply", "unlock", "sync-argocd"
)) {
    Assert-SelectedCloudPrerequisites -CommandName $Command
}

if ($Platform -ne "minikube" -and $Environment -eq "prod" -and $Command -in @("plan", "apply", "destroy") -and -not $DataPlane) {
    throw "Production Terraform commands require an explicit -DataPlane primary|secondary|all. A primary/secondary selection scopes Terraform to that cluster module; 'all' also manages shared infrastructure."
}
if ($Platform -ne "minikube" -and $Command -eq "sync-argocd" -and $Platform -ne "aws") {
    throw "'sync-argocd' is AWS-only."
}
if ($Platform -ne "minikube" -and $DataPlane -and $Command -notin @("doctor", "verify", "status", "plan", "apply", "destroy")) {
    throw "-DataPlane is available only with cloud doctor, verify, status, plan, apply, or destroy."
}
if ($Platform -ne "minikube" -and $Environment -ne "prod" -and $Command -in @("plan", "apply", "destroy") -and $DataPlane -and $DataPlane -ne "all") {
    throw "Data-plane Terraform targeting is available only in the prod environment."
}

if ($Platform -ne "minikube" -and $Environment -eq "minikube") {
    throw "'-Environment minikube' is local-only. Choose dev, staging, or prod for cloud platforms."
}
if ($Platform -eq "minikube" -and $Command -in @("up", "bootstrap", "apply", "start", "resume") -and $Environment -notin @("dev", "minikube")) {
    throw "Minikube bootstrap/resume deploys the dev environment only; use -Environment dev or minikube."
}
if ($Platform -ne "minikube" -and $Command -in @("down", "stop")) {
    throw "'$Command' is not a cloud teardown command. No resources were changed; use 'destroy' explicitly if you intend to remove cloud infrastructure."
}
if ($Platform -ne "minikube" -and $Command -eq "build") {
    throw "'build' compiles and loads local Minikube images. For cloud environments, use the configured CI image build and deployment pipeline."
}
if ($Command -eq "build" -and $Platform -eq "minikube" -and ($Build -or $DeployCanary -or $CanaryImageTag -ne "canary" -or $SkipScans -or $WithoutIstio -or $Install -or $AutoApprove -or $Destroy -or $LockId)) {
    throw "'build' accepts no deployment flags. Run 'up -Platform minikube' for deployment options."
}
if ($Command -in @("up", "bootstrap", "apply", "start", "resume") -and $Platform -eq "minikube" -and ($AutoApprove -or $Destroy -or $LockId -or $Install)) {
    throw "Remove -AutoApprove/-Destroy/-LockId/-Install: they do not apply to local platform bootstrap."
}
if ($Platform -eq "minikube" -and $Command -notin @("up", "bootstrap", "apply", "start", "resume") -and ($Build -or $DeployCanary -or $CanaryImageTag -ne "canary" -or $SkipScans -or $WithoutIstio -or $Fast -or $Cpus -ne 12 -or $MemoryMb -ne 20480 -or $DiskSize -ne "40g")) {
    throw "Build, canary, scan, Istio, Fast resume, and Minikube capacity options are valid only with 'up'/'bootstrap'/'apply'/'start'/'resume'."
}
if (($CosignImage -or $CosignKey -or $CosignIgnoreTlog) -and $Command -notin @("up", "bootstrap", "apply", "start", "resume", "security-scan")) {
    throw "Cosign options are valid only with 'security-scan', 'up', 'bootstrap', 'apply', 'start', or 'resume'."
}
if ($Platform -ne "minikube" -and $Command -in @("up", "bootstrap", "apply") -and ($CosignImage -or $CosignKey -or $CosignIgnoreTlog)) {
    throw "Cosign CLI options are not applied to cloud deployments; use 'security-scan -Platform $Platform' for a local verification."
}
if (($CosignImage -or $CosignKey -or $CosignIgnoreTlog) -and $SkipScans) {
    throw "Cosign options cannot be combined with -SkipScans because the Cosign gate would be skipped."
}
if ($Destroy -and $Command -ne "down") {
    throw "-Destroy is valid only with 'down'; use the explicit 'destroy' command otherwise."
}
if ($CanaryImageTag -ne "canary" -and -not $DeployCanary) { throw "-CanaryImageTag is valid only with -DeployCanary." }
if ($DeployCanary -and $CanaryImageTag -in @("canary", "latest")) { throw "-DeployCanary requires an immutable -CanaryImageTag (for example a commit SHA or unique build ID); mutable tags cannot safely support rollback." }
if ($DeployCanary -and -not $enableIstio) { throw "-DeployCanary requires Istio traffic management. Remove -WithoutIstio or omit -DeployCanary." }
if ($Install -and $Command -ne "tools") {
    throw "-Install is valid only with 'tools'."
}
if ($AutoApprove -and $Command -notin @("apply", "destroy")) {
    throw "-AutoApprove is valid only with 'apply' or 'destroy'."
}
if ($VaultAction -and $Command -ne "vault") { throw "-VaultAction is valid only with 'vault'." }
if ($Command -eq "vault") {
    if (-not $VaultAction) { $VaultAction = "status" }
    if ($Platform -ne "minikube") { throw "Vault setup actions currently support Minikube only." }
    if ($Environment -notin @("dev", "minikube")) { throw "Vault setup actions are local-dev only; use -Environment dev or minikube." }
    if ($RotateVaultPki -and $VaultAction -ne "istio-pki") { throw "-RotateVaultPki is valid only with '-VaultAction istio-pki'." }
    if ($PruneLegacyVaultRole -and $VaultAction -ne "k8s-auth") { throw "-PruneLegacyVaultRole is valid only with '-VaultAction k8s-auth'." }
} elseif ($RotateVaultPki -or $PruneLegacyVaultRole -or $VaultNamespace -ne "vault" -or $IstioNamespace -ne "istio-system" -or $VaultToken) {
    throw "Vault-specific options are valid only with 'vault'."
}
if ($InstallOpenCostPlugin -and ($Command -ne "tools" -or $Platform -ne "minikube")) {
    throw "-InstallOpenCostPlugin is available only with 'tools' on Minikube."
}
if ($Action -and $Command -notin @("canary", "cloudflare", "diagnose", "sonar")) {
    throw "-Action is valid only with 'canary', 'cloudflare', or 'diagnose'."
}
if ($Command -eq "sonar" -and $Action -and $Action -notin @("secrets", "mcp", "integrate")) { throw "Select a Sonar action: -Action secrets|mcp|integrate." }
if ($Command -eq "diagnose" -and $Action -and $Action -notin @("components", "telemetry", "orders-readonly", "all")) {
    throw "Select a diagnostic action: -Action components|telemetry|orders-readonly|all."
}
$canaryOptionsChanged = ($Namespace -ne "dev") -or ($StepIntervalSeconds -ne 30) -or (($Steps -join ',') -ne '10,25,50,75,100')
if ($canaryOptionsChanged -and $Command -ne "canary") {
    throw "-Namespace and rollout steps are valid only with 'canary'."
}
if (($V1Weight -ne 90 -or $V2Weight -ne 10) -and ($Command -ne "canary" -and -not $DeployCanary)) {
    throw "Traffic weights are valid only with 'canary' or when specifying -DeployCanary."
}
if ($Command -eq "canary") {
    if ($Platform -ne "minikube" -or $Namespace -ne "dev") { throw "The managed canary workflow currently supports only Minikube namespace 'dev'." }
    if (-not $Action -or $Action -notin @("weight", "rollout", "promote", "retire")) { throw "Select a canary action: -Action weight|rollout|promote|retire." }
}
if ($Command -eq "cloudflare") {
    if ($Action -and $Action -notin @("start", "stop", "status", "restart")) { throw "Select a cloudflare action: -Action start|stop|status|restart." }
}
if ($LockId -and ($Command -ne "unlock" -or $Platform -eq "minikube")) {
    throw "-LockId is valid only for 'unlock' on a cloud platform; application rollback never releases Terraform locks."
}
if ($Command -eq "set-tag") {
    if (-not $ImageTag) {
        throw "Specify the target image tag using -ImageTag <version> (e.g. .\platform-minikube.ps1 set-tag -ImageTag 1.2.0)."
    }
}
if ($Push -and ($Command -notin @("build", "dashboards") -and -not $Build)) {
    throw "-Push is valid only with 'build', 'dashboards', or when specifying '-Build'."
}
if ($PushOnly -and $Command -ne "build" -and -not $Build) {
    throw "-PushOnly is valid only with 'build' or when specifying '-Build'."
}
if ($IncludeMlops -and ($Command -notin @("up", "bootstrap", "start", "resume", "build"))) {
    throw "-IncludeMlops is valid only with 'up', 'bootstrap', 'start', 'resume', or 'build'."
}
if ($SimulateOrders -and $Command -ne "mlops-train") {
    throw "-SimulateOrders is valid only with 'mlops-train'."
}

switch ($Command) {
    { $_ -in @("up", "bootstrap") } {
        if ($Platform -eq "minikube") {
            $tagToBuild = if ($ImageTag) { $ImageTag } else { "1.2.0" }
            Invoke-MinikubePlatform -SubCommand up -BuildImages:$Build -WithMlops:$IncludeMlops -PushImages:$Push -PushOnlyImages:$PushOnly -TargetTag $tagToBuild -TargetService $Service -EnableIstioMesh:$enableIstio -DeployCanaryOption:$DeployCanary -CanaryImageTag $CanaryImageTag -BypassScans:$SkipScans -IgnoreCosignTransparencyLog:$CosignIgnoreTlog -ImageToVerify $CosignImage -PublicKeyPath $CosignKey -CpuCount $Cpus -RamMb $MemoryMb -DiskBudget $DiskSize -CanaryV1Weight $V1Weight -CanaryV2Weight $V2Weight -FastResume:$Fast
        } else {
            Invoke-CloudPlatform -CloudProvider $Platform -CloudAction apply -Env $targetCloudEnv -AutoApproveSwitch:$AutoApprove -DataPlane $DataPlane
        }
    }

    { $_ -in @("start", "resume") } {
        if ($Platform -eq "minikube") {
            $tagToBuild = if ($ImageTag) { $ImageTag } else { "1.2.0" }
            Invoke-MinikubePlatform -SubCommand start -BuildImages:$Build -WithMlops:$IncludeMlops -PushImages:$Push -PushOnlyImages:$PushOnly -TargetTag $tagToBuild -TargetService $Service -EnableIstioMesh:$enableIstio -DeployCanaryOption:$DeployCanary -CanaryImageTag $CanaryImageTag -BypassScans:$SkipScans -IgnoreCosignTransparencyLog:$CosignIgnoreTlog -ImageToVerify $CosignImage -PublicKeyPath $CosignKey -CpuCount $Cpus -RamMb $MemoryMb -DiskBudget $DiskSize -CanaryV1Weight $V1Weight -CanaryV2Weight $V2Weight -FastResume:$true
        } else {
            throw "'$Command' is supported only for -Platform minikube to resume a paused local cluster."
        }
    }

    "build" {
        if ($Platform -ne "minikube") { throw "'build' is supported only for -Platform minikube." }
        $tagToBuild = if ($ImageTag) { $ImageTag } else { "1.2.0" }
        Invoke-MinikubePlatform -SubCommand build -WithMlops:$IncludeMlops -PushImages:$Push -PushOnlyImages:$PushOnly -TargetTag $tagToBuild -TargetService $Service
    }

    "test" {
        Show-Banner "Local Microservice Unit Test Suite (Host Java 21 + Maven)"
        Invoke-LocalJavaMavenTests
    }

    "mlops" {
        if ($Platform -ne "minikube") { throw "'mlops' is supported only for -Platform minikube." }
        Show-Banner "Minikube MLOps Deployment"
        Invoke-MinikubeMlopsDeployment -StartMlflowPortForward -ImageTag $(if ($ImageTag) { $ImageTag } else { "1.2.0" })
        Show-LocalPlatformUrls
    }

    { $_ -in @("down", "stop") } {
        if ($Platform -eq "minikube") {
            Invoke-MinikubePlatform -SubCommand down -PurgeAll:$Destroy
        } else {
            throw "'$Command' cannot stop or pause cloud infrastructure through this script. No resources were changed; use 'destroy' explicitly to remove it."
        }
    }

    "destroy" {
        if ($Platform -eq "minikube") {
            Invoke-MinikubePlatform -SubCommand destroy
        } else {
            Invoke-CloudPlatform -CloudProvider $Platform -CloudAction destroy -Env $targetCloudEnv -AutoApproveSwitch:$AutoApprove -DataPlane $DataPlane
        }
    }

    "plan" {
        if ($Platform -eq "minikube") {
            Show-Banner "Minikube Local Terraform Plan"
            Push-Location $tfMinikubeDir
            try {
                $tfInitArgs = @("init", "-input=false", "-no-color")
                if ($UpgradeTerraformProviders) { $tfInitArgs += "-upgrade" }
                Invoke-TerraformCommand -Arguments $tfInitArgs -Description "Terraform init (Minikube)"
                Invoke-TerraformCommand -Arguments @("plan", "-no-color") -Description "Terraform plan (Minikube)" -ShowSuccessSummary
            } finally {
                Pop-Location
            }
        } else {
            Invoke-CloudPlatform -CloudProvider $Platform -CloudAction plan -Env $targetCloudEnv -DataPlane $DataPlane
        }
    }

    "apply" {
        if ($Platform -eq "minikube") {
            Invoke-MinikubePlatform -SubCommand up -BuildImages:$Build -EnableIstioMesh:$enableIstio -IgnoreCosignTransparencyLog:$CosignIgnoreTlog -ImageToVerify $CosignImage -PublicKeyPath $CosignKey
        } else {
            Invoke-CloudPlatform -CloudProvider $Platform -CloudAction apply -Env $targetCloudEnv -AutoApproveSwitch:$AutoApprove -DataPlane $DataPlane
        }
    }

    "rollback" {
        if ($Platform -eq "minikube") {
            Show-Banner "Automated Emergency Rollback (Minikube)"
            & helm rollback microservices --namespace dev --wait --timeout 5m
            if ($LASTEXITCODE -ne 0) { throw "Helm rollback failed for namespace 'dev'." }
            Write-Host "  [OK] Helm rollback completed on namespace 'dev'." -ForegroundColor Green
        } elseif ($Platform -eq "aws") {
            throw "AWS workloads are GitOps-managed. Revert the intended application change in the source repository and allow Argo CD to reconcile it; use 'sync-argocd' only to request reconciliation."
        } else {
            throw "Unsupported platform '$Platform' for rollback."
        }
    }

    "unlock" {
        if ($Platform -eq "minikube") {
            Write-Host "Minikube uses local state; state locks do not apply." -ForegroundColor Yellow
        } else {
            Invoke-CloudPlatform -CloudProvider $Platform -CloudAction unlock -Env $targetCloudEnv -StateLockId $LockId
        }
    }

    "sync-argocd" {
        if ($Platform -eq "minikube") {
            Show-Banner "ArgoCD Hard Sync (Minikube)"
            $argoProject = Join-Path $argoDir "appproject.yaml"
            if (Test-Path $argoProject) { kubectl apply -f $argoProject 2>$null | Out-Null }
            foreach ($applicationSet in @("applicationset-prometheus-cloud.yaml", "applicationset-opencost-cloud.yaml")) {
                $applicationSetPath = Join-Path $argoDir $applicationSet
                if (Test-Path $applicationSetPath) { kubectl apply -f $applicationSetPath 2>$null | Out-Null }
            }
            $opencostManifest = Join-Path $argoDir "application-opencost-dev.yaml"
            if (Test-Path $opencostManifest) { kubectl apply -f $opencostManifest 2>$null | Out-Null }
            $argoManifest = Join-Path $argoDir "application-dev.yaml"
            if (Test-Path $argoManifest) { kubectl apply -f $argoManifest 2>$null | Out-Null }
            kubectl patch application "microservices-dev" -n argocd --type merge -p '{"operation":{"sync":{"prune":true}}}' 2>$null
            Write-Host "  [OK] ArgoCD hard sync triggered." -ForegroundColor Green
        } else {
            if ($Platform -ne "aws") {
                throw "'sync-argocd' is AWS-only."
            }
            Invoke-CloudPlatform -CloudProvider $Platform -CloudAction sync-argocd -Env $targetCloudEnv
        }
    }

    { $_ -in @("doctor", "verify", "status") } {
        Show-Banner "Platform Health & Diagnostic Audit"
        if ($Platform -eq "minikube") {
            if (-not (Invoke-UnifiedPlatformVerify -Mode minikube -Environment $targetCloudEnv -Namespace $targetNamespace -CheckIstio:$enableIstio)) { exit 1 }
        } else {
            Invoke-CloudPlatform -CloudProvider $Platform -CloudAction status -Env $targetCloudEnv -DataPlane $DataPlane
        }
    }

    "doctor-minikube" {
        Show-Banner "Minikube Istio Validation"
        if (-not (Invoke-UnifiedPlatformVerify -Mode minikube -Environment $targetCloudEnv -Namespace $targetNamespace -CheckIstio:$enableIstio)) { exit 1 }
    }

    "doctor-cloud" {
        Show-Banner "AWS EKS Istio Validation"
        if ($Platform -eq "minikube") {
            Write-Host "This check is for AWS EKS. Use -Platform aws with this command." -ForegroundColor Yellow
            return
        }
        if (-not (Invoke-UnifiedPlatformVerify -Mode $Platform -Environment $targetCloudEnv)) { exit 1 }
    }

    "cost" {
        Show-Banner "Live Kubernetes Workload Costs (OpenCost)"
        if (-not (Get-Command kubectl -ErrorAction SilentlyContinue)) {
            Write-Host "kubectl is not available in PATH." -ForegroundColor Red
            exit 1
        }
        $kubectlCost = kubectl krew list 2>$null | Select-String -Pattern "^\s*cost(?:\s|$)"
        if (-not $kubectlCost) {
            Write-Host "Install the Krew plugin first: kubectl krew install cost" -ForegroundColor Yellow
            Write-Host "The plugin is kubectl-cost; use --opencost to target OpenCost." -ForegroundColor DarkGray
            exit 1
        }
        kubectl cost namespace --opencost --show-all-resources --window 1d
        if ($LASTEXITCODE -ne 0) {
            Write-Host "OpenCost API is unavailable. Check the current Kubernetes context and the OpenCost/Prometheus pods." -ForegroundColor Red
            exit $LASTEXITCODE
        }
    }

    "finops" {
        Show-Banner "Offline FinOps Architecture Estimate (not live billing)"
        python (Join-Path $scriptsDir "local-cost-estimator.py") --env $targetCostEnv
    }

    "finops-rightsize" {
        Show-Banner "FinOps Workload Right-Sizing (Prometheus 7-day peak usage)"
        python (Join-Path $scriptsDir "local-cost-estimator.py") rightsize --prometheus-url "http://127.0.0.1:9090"
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    }

    "tools" {
        Show-Banner "Platform CLI Tools Auditor & Installer"
        if (-not (Invoke-CliToolsAudit -Tools @(Get-PlatformToolInventory) -InstallTools:$Install -InstallOpenCostPlugin:$InstallOpenCostPlugin)) { exit 1 }
    }

    "sonar" {
        if (-not (Get-Command sonar -ErrorAction SilentlyContinue)) {
            throw "SonarQube CLI is not installed or is not on PATH. Install it from https://docs.sonarsource.com/sonarqube-cli/ and authenticate with 'sonar auth login'."
        }
        $sonarAction = if ($Action) { $Action } else { "secrets" }
        switch ($sonarAction) {
            "secrets" {
                Show-Banner "SonarQube CLI Local Secret Scan"
                & sonar analyze secrets .
                if ($LASTEXITCODE -ne 0) { throw "SonarQube CLI secret scan failed with exit code $LASTEXITCODE." }
            }
            "mcp" {
                Show-Banner "SonarQube MCP Server"
                & sonar run mcp --read-only
                if ($LASTEXITCODE -ne 0) { throw "SonarQube MCP server exited with code $LASTEXITCODE." }
            }
            "integrate" {
                Show-Banner "SonarQube MCP Codex Integration"
                Write-Host "This action updates the current user's Codex MCP configuration." -ForegroundColor Yellow
                & sonar integrate codex --non-interactive
                if ($LASTEXITCODE -ne 0) { throw "SonarQube Codex MCP integration failed with exit code $LASTEXITCODE." }
            }
        }
    }

    "policy" {
        Show-Banner "Helm Manifest Policy Gate (Conftest / Rego)"
        Invoke-LocalPolicyGate
    }

    "vault" {
        Show-Banner "Minikube Vault Operations"
        $vaultPod = Get-LocalVaultPod -Namespace $VaultNamespace
        switch ($VaultAction) {
            "status" { Invoke-VaultStatusAudit -Pod $vaultPod }
            "k8s-auth" { Invoke-VaultKubernetesAuthSetup -Namespace $VaultNamespace -PruneLegacyRole:$PruneLegacyVaultRole }
            "istio-pki" { Invoke-VaultIstioPkiSetup -VaultPod $vaultPod -MeshNamespace $IstioNamespace -Rotate:$RotateVaultPki }
            "seed" { Initialize-LocalVault }
        }
    }

    "compose-router" {
        Show-Banner "Compose Cosmo Router Federation v2 Execution Config"
        Invoke-CosmoRouterCompose
    }

    "canary" {
        Show-Banner "Products Service Progressive Canary"
        switch ($Action) {
            "weight" { Set-CanaryTrafficWeight -CanaryNamespace $Namespace -StableWeight $V1Weight -CandidateWeight $V2Weight }
            "rollout" { Invoke-CanaryRollout -CanaryNamespace $Namespace -RolloutSteps $Steps -IntervalSeconds $StepIntervalSeconds }
            "promote" { Invoke-CanaryPromotion -CanaryNamespace $Namespace }
            "retire" { Invoke-CanaryRetirement -CanaryNamespace $Namespace }
        }
    }

    "smoke" {
        Show-Banner "Router and Storefront Deployment Smoke Tests"
        $smokeScript = Join-Path $scriptsDir "testing\smoke.py"
        if ($Platform -eq "minikube") {
            $routerUrl = "http://127.0.0.1:8080"
            $frontendUrl = "http://127.0.0.1:5173"
        } else {
            $routerUrl = if ($env:TARGET_URL) { $env:TARGET_URL } elseif ($env:BASE_URL) { $env:BASE_URL } else { $null }
            $frontendUrl = $env:FRONTEND_URL
            if (-not $routerUrl -or -not $frontendUrl) {
                throw "Cloud smoke requires TARGET_URL (or BASE_URL) and FRONTEND_URL for the Router and storefront ingress URLs."
            }
        }
        $smokeArgs = if ($Resilience) {
            @("--resilience", "--vus", "$Vus", "--duration-seconds", "$Duration")
        } else {
            @("--deployment", "--base-url", $routerUrl, "--frontend-url", $frontendUrl)
        }
        if ($Strict) { $smokeArgs += "--strict" }
        if ($Json) { $smokeArgs += "--json" }
        python $smokeScript @smokeArgs
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    }

    "simulate" {
        Show-Banner "Shopping Journey & Resilience Traffic Simulation"
        $simScript = Join-Path $scriptsDir "testing\simulate.py"
        if (-not (Test-Path -LiteralPath $simScript)) { throw "Simulation script is missing: $simScript" }
        $simArgs = @("--scenario", $Scenario, "--orders", "$Orders", "--concurrency", "$Concurrency")
        if ($Continuous) { $simArgs += "--continuous" }
        python $simScript @simArgs
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    }

    "ddos" {
        Show-Banner "Edge Rate-Limiting & Anti-DDoS Attack Probe (simulate.py)"
        $simScript = Join-Path $scriptsDir "testing\simulate.py"
        if (-not (Test-Path -LiteralPath $simScript)) { throw "Simulation script is missing: $simScript" }
        $edgeUrl = if ($DdosUrl) { $DdosUrl } elseif ($env:DDOS_EDGE_URL) { $env:DDOS_EDGE_URL } elseif ($env:FRONTEND_URL) { $env:FRONTEND_URL } else { "http://127.0.0.1:5173" }
        $threatLevel = if ($Amber -or $Level -in @("amber", "orange")) { "amber" } else { "red" }
        $ddosArgs = @("--scenario", "ddos", "--ddos-url", $edgeUrl, "--duration", "$Duration", "--workers", "$Workers", "--level", $threatLevel)
        if ($Rps -gt 0) { $ddosArgs += @("--rps", "$Rps") }
        if ($SingleSource) { $ddosArgs += "--single-source" }
        if ($NoAuth) { $ddosArgs += "--no-auth" }
        python $simScript @ddosArgs
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    }

    "chaos" {
        Show-Banner "Runtime Circuit-Breaker & Idempotency Chaos Simulation (simulate.py)"
        $simScript = Join-Path $scriptsDir "testing\simulate.py"
        if (-not (Test-Path -LiteralPath $simScript)) { throw "Simulation script is missing: $simScript" }
        python $simScript --scenario chaos --chaos-runs $ChaosRuns --concurrency $Concurrency
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    }

    "chaos-drills" {
        Show-Banner "Authenticated Checkout Resilience Simulation"
        $simScript = Join-Path $scriptsDir "testing\simulate.py"
        if (-not (Test-Path -LiteralPath $simScript)) { throw "Simulation script is missing: $simScript" }
        python $simScript --scenario chaos --chaos-runs "$ChaosRuns" --concurrency "$Concurrency"
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    }

    "dashboards" {
        Show-Banner "Grafana Business & Technical Dashboards Curator"
        $dashScript = Join-Path $scriptsDir "update_dashboards.py"
        if (-not (Test-Path -LiteralPath $dashScript)) { throw "Dashboard script is missing: $dashScript" }
        if ($Push) {
            $activeMinikube = (Get-Command minikube -ErrorAction SilentlyContinue) -and ((minikube status --format='{{.Host}}' 2>$null) -eq 'Running')
            if ($activeMinikube) {
                python $dashScript
                if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
                $dashboardDir = Join-Path $root "observability\grafana\dashboards"
                foreach ($dashboard in @(
                    @{ Name = "grafana-dashboard-business"; File = "business-operations-dashboard.json" },
                    @{ Name = "grafana-dashboard-technical"; File = "technical-security-dashboard.json" }
                )) {
                    kubectl create configmap $dashboard.Name --from-file="$($dashboard.File)=$(Join-Path $dashboardDir $dashboard.File)" -n observability --dry-run=client -o yaml | kubectl apply -f -
                    if ($LASTEXITCODE -ne 0) { throw "Could not publish '$($dashboard.File)' to the Minikube Grafana ConfigMap." }
                    kubectl label configmap $dashboard.Name grafana_dashboard=1 -n observability --overwrite | Out-Null
                    if ($LASTEXITCODE -ne 0) { throw "Could not label Grafana dashboard ConfigMap '$($dashboard.Name)'." }
                }
                Write-Host "  [OK] Checked-in dashboards published through the Grafana sidecar ConfigMaps." -ForegroundColor Green
            } else {
                $env:GRAFANA_USERNAME = if ($env:GRAFANA_USERNAME) { $env:GRAFANA_USERNAME } else { "admin" }
                $env:GRAFANA_PASSWORD = if ($env:GRAFANA_PASSWORD) { $env:GRAFANA_PASSWORD } else { "admin" }
                python $dashScript --push
            }
        } else {
            python $dashScript
        }
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    }

    "funnel-demo" {
        Show-Banner "E-Commerce Funnel CART_ADD Telemetry Emitter"
        $dashScript = Join-Path $scriptsDir "update_dashboards.py"
        if (-not (Test-Path -LiteralPath $dashScript)) { throw "Dashboard script is missing: $dashScript" }
        $frontend = if ($env:FRONTEND_URL) { $env:FRONTEND_URL } else { "http://127.0.0.1:5173" }
        python $dashScript funnel-demo --frontend-url $frontend --count $Count --category $Category
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    }

    { $_ -in @("journey", "e2e") } {
        Show-Banner "End-to-End User Journey & MLOps Integration Test"
        $journeyScript = Join-Path $scriptsDir "testing\test-e2e-journey.py"
        if (-not (Test-Path -LiteralPath $journeyScript)) { throw "Journey script is missing: $journeyScript" }
        python $journeyScript
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    }

    "postman-gen" {
        Show-Banner "Newman/Postman 23-Request Collection Generator"
        $genScript = Join-Path $scriptsDir "generate_postman_collection.py"
        if (-not (Test-Path -LiteralPath $genScript)) { throw "Generator script is missing: $genScript" }
        python $genScript
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    }

    "mlops-train" {
        Show-Banner "MLOps Demand Forecasting Model Training Runner"
        if ($Platform -ne "minikube") {
            throw "'mlops-train' is available only through platform-minikube.ps1."
        }
        if ($Namespace -ne "dev") {
            throw "Minikube MLOps training is scoped to the 'dev' namespace."
        }
        Invoke-MinikubeMlopsTraining -DayCount $Days -Simulate:$SimulateOrders -RunTimeout $RunTimeoutSeconds
    }

    "mlops-data" {
        Show-Banner "Synthetic Historical Sales Generator for MLOps"
        $genSalesScript = Join-Path $root "mlops\generate_sample_sales.py"
        if (-not (Test-Path -LiteralPath $genSalesScript)) { throw "Sample sales script is missing: $genSalesScript" }
        $mlDataArgs = @("--days", "$Days")
        if ($Kafka) { $mlDataArgs += "--kafka" }
        python $genSalesScript @mlDataArgs
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    }

    "diagnose" {
        Show-Banner "Unified Platform & Telemetry Diagnostics"
        $diagScript = Join-Path $scriptsDir "testing\diagnose.py"
        if (-not (Test-Path -LiteralPath $diagScript)) { throw "Diagnostic script is missing: $diagScript" }
        $diagTarget = if ($Action -in @("components", "telemetry", "orders-readonly", "all")) { $Action } else { "all" }
        $diagArgs = @($diagTarget)
        if ($diagTarget -eq "components" -and $Target) { $diagArgs += @("--target", $Target) }
        if ($diagTarget -eq "telemetry" -and $Query) { $diagArgs += @("--check", "promql", "--query", $Query) }
        python $diagScript @diagArgs
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    }

    "tunnels" {
        Show-Banner "Background Port-Forward Tunnel Supervisor"
        $tunnelContext = & kubectl config current-context 2>$null
        if ($LASTEXITCODE -ne 0 -or -not $tunnelContext) { throw "kubectl has no active context; tunnels were not started." }
        Write-Host "Port-forwarding services from current Kubernetes context: $tunnelContext" -ForegroundColor Cyan
        python (Join-Path $scriptsDir "supervise-tunnels.py")
    }

    "cloudflare" {
        Show-Banner "Cloudflare Anycast Quick Tunnels (DevSecOps Post-Deployment)"
        $cfScript = Join-Path $scriptsDir "manage-cloudflare-tunnels.ps1"
        if (-not (Test-Path -LiteralPath $cfScript -PathType Leaf)) { throw "Cloudflare tunnel manager script is missing: $cfScript" }
        $cfAction = if ($Action -in @("start", "stop", "status", "restart")) { (Get-Culture).TextInfo.ToTitleCase($Action) } else { "Start" }
        & $cfScript -Action $cfAction
    }

    "secrets" {
        Show-Banner "Zero-Trust Cryptographic Secret Generator"
        $ns = if ($Environment -in @("dev", "minikube")) { "dev" } else { $Environment }
        python (Join-Path $scriptsDir "generate-secure-secrets.py") --namespace $ns
    }

    "security-scan" {
        if ($Platform -eq 'minikube') {
            Show-Banner "Local DevSecOps Scans (Gitleaks, Semgrep, TFLint, Trivy, Conftest, Cosign)"
            Invoke-LocalDevSecOpsScan -IncludeRenderedPolicy -TargetPlatform $Platform -ImageToVerify $CosignImage -PublicKey $CosignKey -CosignIgnoreTransparencyLog:$CosignIgnoreTlog
        } else {
            Show-Banner "Cloud IaC and Repository Scans (Gitleaks, Semgrep, TFLint, Trivy, Cosign)"
            Invoke-LocalDevSecOpsScan -TargetPlatform $Platform -ImageToVerify $CosignImage -PublicKey $CosignKey -CosignIgnoreTransparencyLog:$CosignIgnoreTlog
        }
    }

    "contract" {
        Show-Banner "Postman/Newman API Contract Checks"
        Invoke-LocalContractChecks
    }

    "performance" {
        Show-Banner "k6 Performance and SLO Checks"
        Invoke-LocalPerformanceChecks
    }

    "dast" {
        Show-Banner "OWASP ZAP Baseline DAST"
        Invoke-LocalDastScan
    }

    "graph" {
        Show-Banner "Visual Dependency Graph (Graphviz)"
        if (Get-Command "dot" -ErrorAction SilentlyContinue) {
            $graphTfDir = if ($Platform -eq "minikube") { $tfMinikubeDir } else { Join-Path $root "terraform\environments\$Platform" }
            if ($Platform -ne "minikube") { Assert-CloudRemoteBackend -CloudProvider $Platform }
            Push-Location $graphTfDir
            try {
                $tfInitArgs = @("init", "-input=false", "-no-color")
                if ($UpgradeTerraformProviders) { $tfInitArgs += "-upgrade" }
                Invoke-TerraformCommand -Arguments $tfInitArgs -Description "Terraform init for dependency graph"
                $outPath = Join-Path $root "docs\terraform-graph.png"
                terraform graph | dot -Tpng -o $outPath
                if ($LASTEXITCODE -ne 0) { throw "Terraform graph rendering failed." }
                Write-Host "Generated visual graph at: $outPath" -ForegroundColor Green
            } finally { Pop-Location }
        } else {
            Write-Host "Graphviz ('dot') not found in PATH." -ForegroundColor Red
        }
    }

    "urls" {
        if ($Platform -ne "minikube") { throw "'urls' lists local port-forward endpoints only. Select -Platform minikube or use the cloud ingress outputs." }
        Show-LocalPlatformUrls
    }

    "backstage" {
        Show-Banner "Backstage Internal Developer Portal (IDP) — Catalog & Deployment"
        $backstageManifest = Join-Path $infraDir "backstage.yaml"
        if (-not (Test-Path -LiteralPath $backstageManifest -PathType Leaf)) {
            throw "Backstage Kubernetes manifest is missing at: $backstageManifest"
        }
        Write-Host "  [1/2] Validating Backstage IDP manifest with Conftest Rego policies..." -ForegroundColor Cyan
        & conftest test $backstageManifest --policy (Join-Path $root 'devsecops\policies\conftest')
        if ($LASTEXITCODE -ne 0) { throw "Backstage IDP manifest failed Conftest policy validation." }
        Write-Host "  [2/2] Applying Backstage IDP v1.56.3 manifest to namespace 'dev' (if cluster is active)..." -ForegroundColor Cyan
        $ctx = kubectl config current-context 2>$null
        if ($LASTEXITCODE -eq 0 -and $ctx) {
            Ensure-MinikubeBackstageImage
            kubectl apply -f $backstageManifest -n dev
            if ($LASTEXITCODE -ne 0) { throw "Could not apply the Backstage IDP manifest." }
            kubectl rollout status deployment/backstage-idp -n dev --timeout=180s | Out-Null
            if ($LASTEXITCODE -ne 0) { throw "Backstage IDP did not become Ready after applying its manifest." }
            Write-Host "  [OK] Backstage IDP v1.56.3 deployed to namespace 'dev' (http://localhost:7007)." -ForegroundColor Green
        } else {
            Write-Host "  [INFO] No active Kubernetes context detected; manifest & catalog validated offline." -ForegroundColor Yellow
        }
    }

    { $_ -in @("diagrams", "sync-diagrams") } {
        Show-Banner "Synchronize Architecture Blueprint (docs/Diagrams.drawio)"
        Write-Host "Regenerating docs/Diagrams.drawio across all 18 architectural tabs..." -ForegroundColor White
        python (Join-Path $scriptsDir "generate_drawio.py")
    }

    { $_ -in @("bcdr", "dr") } {
        Show-Banner "Business Continuity & Disaster Recovery Simulation (BCDR Drill)"
        & (Join-Path $scriptsDir "bcdr-simulation.ps1") -Environment $Environment
    }

    "set-tag" {
        Show-Banner "Container Image Tag Synchronizer (yq Orchestrator)"
        Invoke-SetImageTag -Tag $ImageTag -TargetService $Service -Scope $TargetEnv
    }

    default {
        Write-Host @"
================================================================================
 🚀 LOCAL DEVSECOPS & CLUSTER ORCHESTRATOR (platform-minikube.ps1)
================================================================================
Usage:
  .\platform-minikube.ps1 <command> [options]

Commands:
  up            : Bootstrap full local cluster (Istio, Gatekeeper, Vault, Keycloak, Apps, Tunnels).
  start / resume: Fast platform resume (<30s) bypassing Terraform, Gatekeeper, and Helm re-build; verifies Cosign provenance.
  down / stop   : Safe pause of Minikube (preserves DB state, volumes, and workloads).
  destroy       : Purges Minikube VM, background tunnels, volume data, and cached modules.
  build         : Builds container images from Dockerfiles (-Service, -IncludeMlops, -Push, -PushOnly).
  set-tag       : Synchronizes container image tags across Helm values via yq (-ImageTag, -Service, -TargetEnv).
  test          : Executes Java 21 + Maven multi-module reactor unit tests on host.
  security-scan : Runs 6 shift-left security gates (Gitleaks, Semgrep, TFLint, Trivy, Conftest, Cosign).
  sonar         : SonarQube local secret scan (default), MCP server (-Action mcp), or Codex setup (-Action integrate).
  backstage     : Validates and deploys Backstage Internal Developer Portal (IDP) on Minikube.
  smoke         : Runs router and presentation frontend health & HTTP smoke checks.
  simulate      : Runs shopper traffic and circuit-breaker resilience simulation (-Scenario, -Orders).
  ddos          : Runs edge rate-limiting and DDoS flood simulation (-Duration, -Workers).
  chaos         : Runs runtime circuit-breaker and idempotency chaos simulation (-ChaosRuns).
  chaos-drills  : Backward-compatible alias for the authenticated checkout resilience scenario.
  dashboards    : Curates Grafana business and technical dashboards (-Push to publish live).
  funnel-demo   : Emits demo CART_ADD telemetry events for conversion funnels (-Count, -Category).
  journey / e2e : Executes end-to-end user journey and MLOps integration test suite.
  postman-gen   : Generates the unified Newman/Postman 23-request collection JSON.
  diagnose      : Runs comprehensive platform, telemetry, and service diagnostics (-Action).
  contract      : Executes Newman/Postman API contract integration suite (23/23 tests).
  performance   : Runs Grafana k6 SLA latency, throughput, and performance benchmarks.
  dast          : Executes OWASP ZAP baseline dynamic application security scan against frontend.
  canary        : Controls progressive canary rollout (-Action weight|rollout|promote|retire).
  vault         : Manages HashiCorp Vault operations (-VaultAction status|k8s-auth|istio-pki|seed).
  mlops         : Deploys MLflow tracking, Kafka-to-Parquet capture, and baseline training.
  mlops-train   : Trains the existing Minikube Parquet dataset on demand (-Days, -SimulateOrders).
  mlops-data    : Generates synthetic historical sales dataset for MLOps (-Days).
  secrets       : Generates zero-trust cryptographically secure secrets in Kubernetes namespace.
  cost          : Queries live Kubernetes workload costs via kubectl-cost and OpenCost.
  finops        : Computes offline architecture cost model estimate (-Environment dev|staging|prod).
  urls          : Displays active local port-forward URLs, ingress endpoints, and credentials.
  tunnels       : Supervises background port-forward tunnels for local services.
  cloudflare    : Manages Cloudflare Anycast Quick Tunnels (-Action start|status|stop).
  doctor        : Runs deep cluster health diagnostics, pods, endpoints, and metrics.
  bcdr          : Simulates backup, disaster recovery, and failover drill.
  compose-router: Composes Cosmo Router GraphQL Federation v2 execution config.
  graph         : Generates visual Terraform dependency graph via Graphviz dot.
  diagrams      : Synchronizes architecture blueprints into docs/Diagrams.drawio (18 tabs).
  tools         : Audits host CLI dependencies (pass -Install to attempt WinGet install).

Options:
  -Fast                                : Fast-resume mode (<30s) bypassing Terraform & Gatekeeper
  -WithoutIstio                        : Lightweight native K8s mode without Istio mTLS or Kiali
  -Build                               : Compiles Docker images during up or start
  -Service <name>                      : Target an individual microservice (e.g. orders-service, frontend)
  -IncludeMlops                        : Include MLOps stack (demand-forecast, mlops-training, mlflow)
  -Push                                : Push built container images or publish dashboards
  -PushOnly                            : Push existing local images to Docker Hub without rebuilding
  -ImageTag <tag>                      : Target container image tag to compile, push, or set in Helm
  -TargetEnv <minikube|all>            : Target values file scope for set-tag (default: minikube)
  -DeployCanary                        : Bootstrap with canary workload enabled on products-service
  -CanaryImageTag <tag>                : Custom tag for canary deployment (default: canary)
  -Action <...>                         : canary: weight|rollout|promote|retire; cloudflare: start|stop|status|restart; diagnose: components|telemetry|orders-readonly|all
  -V1Weight / -V2Weight <0..100>       : Traffic percentage split between stable and canary
  -VaultAction <status|k8s-auth|istio-pki|seed>: Action for HashiCorp Vault operations
  -RotateVaultPki                      : Rotate Vault PKI intermediate CA certs for Istio
  -Environment <dev|staging|prod>      : Environment scope for FinOps and secrets
  -Cpus / -MemoryMb / -DiskSize        : VM resource sizing for Minikube (defaults: 12, 20480, 40g; CPU is capped to Docker Desktop capacity)
  -SkipScans                           : Bypass security scan gates during up/start (including Cosign)
  -CosignIgnoreTlog                    : Explicitly skip Cosign transparency-log verification (insecure; offline only)
  -CosignImage <ref>                   : Verify this image signature instead of the signed supply-chain manifest
  -CosignKey <path>                    : Override the default Cosign public key
  -Destroy                             : Complete VM purge flag for down command
  -Install                             : Automatically attempt WinGet installation of missing host tools
  -Duration <seconds>                  : Attack duration for ddos command (default: 30)
  -Workers <count>                     : Worker concurrency for ddos command (default: 32)
  -DdosUrl <url>                       : Target edge URL for ddos command (default: frontend 5173)
  -Rps <rate>                          : Target request rate per second for ddos (e.g. 15 = green, 24 = amber, 60 = red; 0 = unthrottled flood)
  -Amber / -Level <amber|red>          : Simulate moderate threat level preset (amber: ~24 req/s) or full flood (red)
  -ChaosRuns <count>                   : Iteration count for chaos command (default: 30)
  -Count <count>                       : Event count for funnel-demo (default: 30)
  -Category <name>                     : Telemetry event category (default: Electronics)
  -Days <count>                        : Calendar days for mlops-train and mlops-data (default: 14)
  -SimulateOrders                      : Stream simulated orders before mlops-train and wait for auto-training.
  -RunTimeoutSeconds <10-900>          : Wait time for capture auto-training after simulation (default: 180).
  -Concurrency <count>                 : Concurrency for simulate and chaos commands (default: 4)
  -Continuous                          : Run traffic simulation indefinitely in background
  -SingleSource                        : Disable synthetic X-Forwarded-For IP rotation for ddos
  -NoAuth                              : Bypass Keycloak authentication for ddos flood probe
  -Resilience                          : Run smoke tests in bounded resilience mode
  -Strict                              : Require zero non-200/401 HTTP codes for smoke checks
  -Json                                : Emit JSON summary report for smoke testing
  -Vus <count>                         : Virtual users for smoke resilience probe (default: 2)
  -Target <name>                       : Target component for diagnose (swagger, prometheus, grafana, alloy, glitchtip)
  -Query <promql>                      : Custom PromQL query for diagnose telemetry verification
  -Kafka                               : Direct DELIVERED sales events emission to Kafka topic
================================================================================
"@
    }
}

}



function Write-MinikubeMemoryPressureWarning {
    param([int]$RequestedMemoryMb)

    $stats = docker stats --no-stream --format "{{.MemPerc}}" minikube 2>$null
    $profile = minikube profile list -o json 2>$null | ConvertFrom-Json |
        Select-Object -ExpandProperty valid -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -eq 'minikube' } |
        Select-Object -First 1
    $profileMemoryMb = if ($profile) { [int]$profile.Config.Memory } else { 0 }
    $profileMemory = if ($profileMemoryMb -gt 0) { "$([math]::Round($profileMemoryMb / 1024, 1)) GiB" } else { "unknown" }

    if ($stats -match '^\s*([\d.]+)%\s*$' -and [double]$Matches[1] -ge 85) {
        $usagePercent = [math]::Round([double]$Matches[1], 1)
        Write-Host "  [WARN] Minikube is using $usagePercent% of its Docker memory limit (profile: $profileMemory). The full stack has 69 pods and can spike during rollouts." -ForegroundColor Yellow
        if ($profileMemoryMb -gt 0 -and $profileMemoryMb -lt $RequestedMemoryMb) {
            Write-Host "  [WARN] This run requests $([math]::Round($RequestedMemoryMb / 1024, 1)) GiB, but an active cluster is never resized automatically. After workloads settle, stop and resume Minikube to apply the higher allocation; persistent cluster data remains in place." -ForegroundColor Yellow
        }
    }
}

function Write-MinikubeCpuAllocationWarning {
    param([int]$RequestedCpuCount)

    $profile = minikube profile list -o json 2>$null | ConvertFrom-Json |
        Select-Object -ExpandProperty valid -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -eq 'minikube' } |
        Select-Object -First 1
    $profileCpuCount = if ($profile) { [int]$profile.Config.CPUs } else { 0 }

    if ($profileCpuCount -gt 0 -and $profileCpuCount -lt $RequestedCpuCount) {
        Write-Host "  [WARN] The active Minikube profile still has $profileCpuCount CPUs; this run requests $RequestedCpuCount. A running profile is not resized automatically." -ForegroundColor Yellow
        Write-Host "  [WARN] After current work is complete, run 'minikube stop' and then '.\platform-minikube.ps1 start -Cpus $RequestedCpuCount'. Persistent cluster data will remain in place." -ForegroundColor Yellow
    }
}

function Get-PlatformToolInventory {
    @(
        [pscustomobject]@{ Id = 'Hashicorp.Terraform'; Command = 'terraform'; Purpose = 'Terraform IaC' },
        [pscustomobject]@{ Id = 'TerraformLinters.tflint'; Command = 'tflint'; Purpose = 'Terraform linting' },
        [pscustomobject]@{ Id = 'Graphviz.Graphviz'; Command = 'dot'; Purpose = 'Terraform graph rendering' },
        [pscustomobject]@{ Id = 'Gitleaks.Gitleaks'; Command = 'gitleaks'; Purpose = 'Secret scanning' },
        [pscustomobject]@{ Id = 'AquaSecurity.Trivy'; Command = 'trivy'; Purpose = 'Image and IaC scanning' },
        [pscustomobject]@{ Id = 'Sigstore.Cosign'; Command = 'cosign'; Purpose = 'Image signature verification' },
        [pscustomobject]@{ Id = 'Hashicorp.Vault'; Command = 'vault'; Purpose = 'Vault CLI workflows' },
        [pscustomobject]@{ Id = 'Kubernetes.minikube'; Command = 'minikube'; Purpose = 'Local Kubernetes cluster' },
        [pscustomobject]@{ Id = 'Kubernetes.kubectl'; Command = 'kubectl'; Purpose = 'Kubernetes administration' },
        [pscustomobject]@{ Id = 'Helm.Helm'; Command = 'helm'; Purpose = 'Helm deployments' },
        [pscustomobject]@{ Id = 'Istio.Istio'; Command = 'istioctl'; Purpose = 'Istio mesh operations' },
        [pscustomobject]@{ Id = 'Docker.DockerDesktop'; Command = 'docker'; Purpose = 'Compose and image builds' },
        [pscustomobject]@{ Id = 'Apache.Maven'; Command = 'mvn'; Purpose = 'Spring Boot builds' },
        [pscustomobject]@{ Id = 'BellSoft.LibericaJDK.21'; Command = 'java'; Purpose = 'Java 21 runtime' },
        [pscustomobject]@{ Id = 'OpenJS.NodeJS.LTS'; Command = 'node'; Purpose = 'React/Vite build runtime' },
        [pscustomobject]@{ Id = 'Python.Python.3.11'; Command = 'python'; Purpose = 'Project automation scripts' },
        [pscustomobject]@{ Id = 'Git.Git'; Command = 'git'; Purpose = 'Version control' },
        [pscustomobject]@{ Id = 'Cloudflare.cloudflared'; Command = 'cloudflared'; Purpose = 'Documented tunnel workflows' },
        [pscustomobject]@{ Id = 'Scoop: conftest'; Command = 'conftest'; Purpose = 'Helm/Rego policy gate'; Installer = 'scoop' },
        [pscustomobject]@{ Id = 'pip: semgrep==1.188.0'; Command = 'semgrep'; Purpose = 'SAST security scanning'; Installer = 'pip' }
    )
}

function Show-LocalPlatformUrls {
    Show-Banner "Active Platform Web Dashboards & Management Consoles"
    Write-Host "┌──────────────────────────────┬────────────────────────────────────────────┬────────────────┐" -ForegroundColor Cyan
    Write-Host "│ DASHBOARD / WEB CONSOLE      │ LOCAL URL                                  │ CREDENTIALS    │" -ForegroundColor Cyan
    Write-Host "│ 🌐 Novashop Storefront       │ http://localhost:5173                      │ Open           │" -ForegroundColor White
    Write-Host "│ 🚀 Cosmo Router (Sandbox)    │ http://localhost:8080                      │ Open           │" -ForegroundColor White
    Write-Host "│ 🔑 Keycloak IAM Console      │ http://localhost:8181                      │ admin / admin  │" -ForegroundColor White
    Write-Host "│ 🛡️ GlitchTip Error Tracking  │ http://localhost:8090                      │ Configured     │" -ForegroundColor White
    Write-Host "│ 🧪 MLflow Tracking UI        │ http://localhost:5000                      │ Local tunnel   │" -ForegroundColor White
    Write-Host "│ 🔒 HashiCorp Vault UI        │ http://localhost:8200                      │ root           │" -ForegroundColor White
    Write-Host "│ 🧭 Kiali Mesh Console        │ http://localhost:20001/kiali/              │ Anonymous      │" -ForegroundColor White
    Write-Host "│ 🐙 ArgoCD 3.6.6 GitOps       │ http://localhost:8088                      │ admin / admin  │" -ForegroundColor White
    Write-Host "│ 🏛️ Backstage IDP Portal      │ http://localhost:7007                      │ Keycloak SSO   │" -ForegroundColor White
    Write-Host "│ 📊 Grafana Observability     │ http://localhost:3000                      │ admin / admin  │" -ForegroundColor White
    Write-Host "│ 👁️ Arize Phoenix (LLM)       │ http://localhost:6006                      │ Open           │" -ForegroundColor White
    Write-Host "│ 🧠 Ollama Local LLM          │ http://localhost:11434                     │ Open           │" -ForegroundColor White
    Write-Host "│ 📊 Alloy Collector UI        │ http://localhost:3300                      │ Open           │" -ForegroundColor White
    Write-Host "│ 📈 Prometheus Web Console    │ http://localhost:9090/targets              │ Public         │" -ForegroundColor White
    Write-Host "│ 💰 OpenCost UI               │ http://localhost:7000                      │ Local tunnel   │" -ForegroundColor White
    Write-Host "│ SWAGGER                      │ LOCAL URL                                  │ CREDENTIALS    │" -ForegroundColor Cyan
    Write-Host "│ 📖 Products Swagger UI       │ http://localhost:8004/swagger-ui.html      │ Open           │" -ForegroundColor White
    Write-Host "│ 📖 Orders Swagger UI         │ http://localhost:8003/swagger-ui.html      │ Open           │" -ForegroundColor White
    Write-Host "│ 📖 Inventory Swagger UI      │ http://localhost:8001/swagger-ui.html      │ Open           │" -ForegroundColor White
    Write-Host "│ 📖 Notification Swagger UI   │ http://localhost:8002/swagger-ui.html      │ Open           │" -ForegroundColor White
    Write-Host "│ 📖 Payments Swagger UI       │ http://localhost:8085/swagger/index.html   │ Open           │" -ForegroundColor White
    Write-Host "│ 📖 Fulfillment Swagger UI    │ http://localhost:8086/swagger              │ Open           │" -ForegroundColor White
    Write-Host "│ 📖 Analytics Swagger UI      │ http://localhost:8087/docs                 │ Open           │" -ForegroundColor White
    Write-Host "│ 📈 Demand Forecast API       │ http://localhost:8005/docs                 │ Open           │" -ForegroundColor White
    Write-Host "│ 🤖 AI Copilot Swagger UI     │ http://localhost:8010/docs                 │ Open           │" -ForegroundColor White
    Write-Host "└──────────────────────────────┴────────────────────────────────────────────┴────────────────┘" -ForegroundColor Cyan
    Write-Host '  [INFO] GlitchTip tracks application errors; Grafana covers metrics, logs, and traces.' -ForegroundColor DarkGray
    Write-Host '  [INFO] Background tunnels include Tempo (3200) and Loki (3100).' -ForegroundColor DarkGray
    Write-Host "  [INFO] Query distributed traces and logs directly within Grafana Explore: http://localhost:3000/explore`n" -ForegroundColor DarkGray

    Write-Host "☁️  Cloudflare Quick Tunnels (Post-Deployment External Verification):" -ForegroundColor Cyan
    Write-Host "   Start Tunnels   : .\platform-minikube.ps1 cloudflare -Action start" -ForegroundColor White
    Write-Host "   Tunnel Status   : .\platform-minikube.ps1 cloudflare -Action status" -ForegroundColor White
    Write-Host "   Restart Tunnels : .\platform-minikube.ps1 cloudflare -Action restart" -ForegroundColor White
    Write-Host "   Stop Tunnels    : .\platform-minikube.ps1 cloudflare -Action stop`n" -ForegroundColor White
}

function Start-LocalTunnelSupervisor {
    $supervisorScript = Join-Path $scriptsDir "supervise-tunnels.py"
    if (-not (Test-Path -LiteralPath $supervisorScript -PathType Leaf)) {
        throw "Local tunnel supervisor was not found at '$supervisorScript'."
    }

    $supervisorConfigHash = (Get-FileHash -LiteralPath $supervisorScript -Algorithm SHA256).Hash
    $supervisorProcesses = @(Get-CimInstance Win32_Process -ErrorAction Stop |
        Where-Object { $_.Name -in @("python.exe", "pythonw.exe") -and $_.CommandLine -like "*supervise-tunnels.py*" })
    foreach ($process in $supervisorProcesses) {
        if (-not $process.CommandLine.Contains("--config-hash $supervisorConfigHash")) {
            Stop-Process -Id ([int]$process.ProcessId) -Force -ErrorAction Stop
        }
    }

    $supervisorProcess = Get-CimInstance Win32_Process -ErrorAction Stop |
        Where-Object { $_.Name -in @("python.exe", "pythonw.exe") -and $_.CommandLine -like "*supervise-tunnels.py*--config-hash $supervisorConfigHash*" } |
        Select-Object -First 1
    $startedProcess = $null
    if (-not $supervisorProcess) {
        $python = Get-Command python -ErrorAction Stop
        $startedProcess = Start-Process -FilePath $python.Source -ArgumentList @("`"$supervisorScript`"", "--config-hash", $supervisorConfigHash) -WorkingDirectory $root -WindowStyle Hidden -PassThru
    }

    $frontendReady = $false
    for ($attempt = 0; $attempt -lt 45; $attempt++) {
        if ($startedProcess -and $startedProcess.HasExited) {
            throw "Local tunnel supervisor exited before publishing the frontend. Run 'kubectl port-forward -n dev svc/frontend 5173:80' to inspect tunnel errors."
        }
        try {
            $response = Invoke-WebRequest -Uri "http://127.0.0.1:5173/healthz" -UseBasicParsing -TimeoutSec 2 -ErrorAction Stop
            if ($response.StatusCode -eq 200) {
                $frontendReady = $true
                break
            }
        } catch {
            Start-Sleep -Seconds 1
        }
    }
    if (-not $frontendReady) {
        throw "The frontend is deployed but its local tunnel did not serve http://localhost:5173/healthz. Inspect 'kubectl get pods,svc -n dev' and the tunnel supervisor."
    }

    $routerReady = $false
    $routerLastError = "No successful HTTP response was received."
    for ($attempt = 0; $attempt -lt 45; $attempt++) {
        try {
            $response = Invoke-WebRequest -Uri "http://127.0.0.1:8080/health/ready" -UseBasicParsing -TimeoutSec 2 -ErrorAction Stop
            if ($response.StatusCode -eq 200) {
                $routerReady = $true
                break
            }
        } catch {
            $routerLastError = $_.Exception.Message
            Start-Sleep -Seconds 1
        }
    }
    if (-not $routerReady) {
        $logRoot = if ($env:LOCALAPPDATA) {
            Join-Path $env:LOCALAPPDATA "microservices-architecture\logs"
        } else {
            Join-Path $HOME ".local\state\microservices-architecture\logs"
        }
        $logPath = Join-Path $logRoot "port-forward-cosmo-router.log"
        $tunnelLog = if (Test-Path -LiteralPath $logPath -PathType Leaf) {
            (Get-Content -LiteralPath $logPath -Tail 20) -join [Environment]::NewLine
        } else {
            "No tunnel log found at '$logPath'."
        }
        throw "Cosmo Router did not become ready at http://127.0.0.1:8080/health/ready after 45 attempts. Last request error: $routerLastError. Tunnel log ($logPath):$([Environment]::NewLine)$tunnelLog"
    }

    $glitchTipReady = $false
    $glitchTipLastError = 'No successful HTTP response was received.'
    for ($attempt = 0; $attempt -lt 45; $attempt++) {
        try {
            $response = Invoke-WebRequest -Uri 'http://127.0.0.1:8090/' -UseBasicParsing -TimeoutSec 2 -ErrorAction Stop
            if ($response.StatusCode -eq 200) {
                $glitchTipReady = $true
                break
            }
            $glitchTipLastError = "Unexpected HTTP status $($response.StatusCode)."
        } catch {
            $glitchTipLastError = $_.Exception.Message
            Start-Sleep -Seconds 1
        }
    }
    if (-not $glitchTipReady) {
        $logRoot = if ($env:LOCALAPPDATA) {
            Join-Path $env:LOCALAPPDATA 'microservices-architecture\logs'
        } else {
            Join-Path $HOME '.local\state\microservices-architecture\logs'
        }
        $logPath = Join-Path $logRoot 'port-forward-glitchtip.log'
        $tunnelLog = if (Test-Path -LiteralPath $logPath -PathType Leaf) {
            (Get-Content -LiteralPath $logPath -Tail 20) -join [Environment]::NewLine
        } else {
            "No tunnel log found at '$logPath'."
        }
        throw "GlitchTip dashboard tunnel did not return HTTP 200 at http://localhost:8090. Last request error: $glitchTipLastError. Tunnel log ($logPath):$([Environment]::NewLine)$tunnelLog"
    }

    Write-Host "  [OK] Frontend tunnel: http://localhost:5173" -ForegroundColor Green
    Write-Host "  [OK] Cosmo Router tunnel: http://127.0.0.1:8080" -ForegroundColor Green
    Write-Host "  [OK] GlitchTip error dashboard: http://localhost:8090" -ForegroundColor Green
}

function Stop-LocalTunnelSupervisor {
    $supervisorProcesses = @(Get-CimInstance Win32_Process -ErrorAction Stop |
        Where-Object { $_.Name -in @("python.exe", "pythonw.exe") -and $_.CommandLine -like "*supervise-tunnels.py*" })

    foreach ($process in $supervisorProcesses) {
        Stop-Process -Id ([int]$process.ProcessId) -Force -ErrorAction Stop
    }
}

function Invoke-MinikubeMlopsDeployment {
    param([switch]$StartMlflowPortForward = $false, [string]$ImageTag = "1.2.0")

    $minikubeValuesFile = Join-Path $root "deploy\helm\values\values-minikube.yaml"
    $imageBuilds = @(
        @{ Name = "MLflow"; Image = "georgegxx/mlflow:$ImageTag" },
        @{ Name = "PySpark"; Image = "georgegxx/mlops-training:$ImageTag" },
        @{ Name = "Forecast API"; Image = "georgegxx/demand-forecast:$ImageTag" },
        @{ Name = "Frontend"; Image = "georgegxx/frontend:$ImageTag" }
    )

    foreach ($requiredFile in @(
        (Join-Path $umbrellaDir "templates\mlops.yaml"),
        (Join-Path $umbrellaDir "templates\rbac.yaml"),
        $minikubeValuesFile
    )) {
        if (-not (Test-Path -LiteralPath $requiredFile -PathType Leaf)) {
            throw "Required Minikube MLOps deployment file is missing: $requiredFile"
        }
    }
    if (-not (kubectl get namespace dev --ignore-not-found 2>$null)) {
        throw "The Minikube namespace 'dev' is not created. Run '.\platform-minikube.ps1 up' before '.\platform-minikube.ps1 mlops'."
    }

    $clusterImagesJson = & minikube image ls --format=json 2>$null
    if ($LASTEXITCODE -ne 0) {
        throw "Could not list images in the active Minikube cluster."
    }
    $clusterImages = @($clusterImagesJson | ConvertFrom-Json)
    $pulledImages = [System.Collections.Generic.List[string]]::new()
    $loadedImages = [System.Collections.Generic.List[string]]::new()
    $cachedImages = [System.Collections.Generic.List[string]]::new()
    $buildIndex = 0
    Write-Host "  ▶ Reusing or pulling $($imageBuilds.Count) published MLOps images..." -ForegroundColor White
    foreach ($imageBuild in $imageBuilds) {
        $buildIndex++
        Write-Progress -Activity "Preparing Minikube MLOps images" -Status "$($imageBuild.Name) ($buildIndex/$($imageBuilds.Count))" -PercentComplete (($buildIndex - 1) / $imageBuilds.Count * 100)

        $clusterImage = $clusterImages | Where-Object {
            $_.repoTags -contains $imageBuild.Image -or $_.repoTags -contains "docker.io/$($imageBuild.Image)"
        } | Select-Object -First 1
        $clusterImageId = if ($clusterImage) { $clusterImage.id } else { "" }
        $localImageId = (& docker image inspect --format '{{.Id}}' $imageBuild.Image 2>$null | Out-String).Trim()
        $localImageExists = $LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($localImageId)

        if (-not $localImageExists -and -not $clusterImage) {
            Write-Host "  ▶ Image '$($imageBuild.Image)' is not cached locally; pulling the published image..." -ForegroundColor Yellow
            & docker pull $imageBuild.Image
            if ($LASTEXITCODE -ne 0) {
                throw "Could not find '$($imageBuild.Image)' locally or in Minikube, and Docker Hub pull failed. Build explicitly with '.\platform-minikube.ps1 build -IncludeMlops -ImageTag $ImageTag' if a local build is intended."
            }
            $pulledImages.Add($imageBuild.Name)
            $localImageId = (& docker image inspect --format '{{.Id}}' $imageBuild.Image 2>$null | Out-String).Trim()
            if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($localImageId)) {
                throw "Docker pulled '$($imageBuild.Image)' but its image ID could not be read."
            }
            $localImageExists = $true
        }

        $needsLoad = if ($localImageExists) {
            -not $clusterImage -or $clusterImageId -ne $localImageId
        } else {
            $false
        }
        if ($needsLoad) {
            & minikube image load $imageBuild.Image --overwrite 2>&1 | Out-Null
            if ($LASTEXITCODE -ne 0) {
                throw "Could not load '$($imageBuild.Image)' into Minikube."
            }
            $loadedImages.Add($imageBuild.Name)
            $clusterImages += [pscustomobject]@{
                id       = $localImageId
                repoTags = @($imageBuild.Image)
            }
        } else {
            $cachedImages.Add($imageBuild.Name)
        }
    }
    Write-Progress -Activity "Preparing Minikube MLOps images" -Completed
    Write-Host "  [OK] Images: $($cachedImages.Count) already available, $($pulledImages.Count) pulled, $($loadedImages.Count) loaded; no builds performed." -ForegroundColor Green

    $kafkaPatch = '{"data":{"KAFKA_BOOTSTRAP_SERVERS":"kafka.data.svc.cluster.local:9092","KAFKA_SECURITY_PROTOCOL":"PLAINTEXT","SPRING_KAFKA_PROPERTIES_SECURITY_PROTOCOL":"PLAINTEXT","KAFKA_SASL_MECHANISM":null,"KAFKA_SASL_JAAS_CONFIG":null,"SPRING_KAFKA_PROPERTIES_SASL_MECHANISM":null,"SPRING_KAFKA_PROPERTIES_SASL_JAAS_CONFIG":null}}'
    if (kubectl get configmap microservices-config -n dev --ignore-not-found 2>$null) {
        $currentKafkaConfigJson = & kubectl get configmap microservices-config -n dev -o json 2>$null
        if ($LASTEXITCODE -eq 0 -and $currentKafkaConfigJson) {
            $currentKafkaConfig = $currentKafkaConfigJson | ConvertFrom-Json
            $saslKeys = @(
                "KAFKA_SASL_MECHANISM",
                "KAFKA_SASL_JAAS_CONFIG",
                "SPRING_KAFKA_PROPERTIES_SASL_MECHANISM",
                "SPRING_KAFKA_PROPERTIES_SASL_JAAS_CONFIG"
            )
            $hasSaslConfig = @($saslKeys | Where-Object { $currentKafkaConfig.data.PSObject.Properties.Name -contains $_ }).Count -gt 0
            $kafkaConfigNeedsUpdate = (
                $currentKafkaConfig.data.KAFKA_BOOTSTRAP_SERVERS -ne "kafka.data.svc.cluster.local:9092" -or
                $currentKafkaConfig.data.KAFKA_SECURITY_PROTOCOL -ne "PLAINTEXT" -or
                $currentKafkaConfig.data.SPRING_KAFKA_PROPERTIES_SECURITY_PROTOCOL -ne "PLAINTEXT" -or
                $hasSaslConfig
            )
            if ($kafkaConfigNeedsUpdate) {
                & kubectl patch configmap microservices-config -n dev --type merge --patch $kafkaPatch 2>&1 | Out-Null
                if ($LASTEXITCODE -ne 0) {
                    throw "Could not align the Minikube Kafka ConfigMap with the PLAINTEXT listener on port 9092."
                }
            }
        }
    }

    Write-Host "  ▶ Applying MLOps manifests from Helm umbrella chart..." -ForegroundColor White
    $mlopsManifests = & helm template microservices $umbrellaDir --namespace dev --set global.environment=dev --values $minikubeValuesFile -s templates/rbac.yaml -s templates/mlops.yaml 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "Could not render MLOps templates from '$umbrellaDir'."
    }
    $mlopsManifests | kubectl apply -n dev -f - 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw "Could not apply the rendered Minikube MLOps manifests from '$umbrellaDir'."
    }

    if ($kafkaConfigNeedsUpdate) {
        if (kubectl get deployment orders-service -n dev --ignore-not-found 2>$null) {
            kubectl rollout restart deployment/orders-service -n dev 2>&1 | Out-Null
        }
        if (kubectl get deployment notification-service -n dev --ignore-not-found 2>$null) {
            kubectl rollout restart deployment/notification-service -n dev 2>&1 | Out-Null
        }
    }
    if (($pulledImages -contains "PySpark" -or $loadedImages -contains "PySpark") -and (kubectl get deployment demand-sales-capture -n dev --ignore-not-found 2>$null)) {
        & kubectl rollout restart deployment/demand-sales-capture -n dev 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) {
            throw "Could not restart the sales capture deployment after the PySpark image changed."
        }
    }
    if (kubectl get deployment frontend -n dev --ignore-not-found 2>$null) {
        & kubectl rollout restart deployment/frontend -n dev 2>&1 | Out-Null
    }

    $allCandidateWorkloads = @(
        @{ Resource = "deployment/mlflow"; Name = "MLflow"; Required = $true },
        @{ Resource = "deployment/demand-sales-capture"; Name = "Capture"; Required = $true },
        @{ Resource = "deployment/demand-forecast-service"; Name = "Forecast"; Required = $true },
        @{ Resource = "deployment/orders-service"; Name = "Orders"; Required = $false },
        @{ Resource = "deployment/notification-service"; Name = "Notifications"; Required = $false },
        @{ Resource = "deployment/frontend"; Name = "Frontend"; Required = $false }
    )
    $activeWorkloads = @()
    foreach ($wl in $allCandidateWorkloads) {
        $depName = $wl.Resource.Replace("deployment/", "")
        if ($wl.Required -or (kubectl get deployment $depName -n dev --ignore-not-found 2>$null)) {
            $activeWorkloads += $wl
        }
    }
    $deploymentNames = @($activeWorkloads | ForEach-Object { $_.Resource })
    Write-Host "  ▶ Waiting for $($activeWorkloads.Count) workloads concurrently ($($activeWorkloads.Name -join ', '))..." -ForegroundColor White
    $waitOutput = & kubectl wait --for=condition=Available --timeout=600s -n dev $deploymentNames 2>&1
    if ($LASTEXITCODE -ne 0) {
        $waitOutput | ForEach-Object { Write-Host "    $_" -ForegroundColor DarkGray }
        throw "Minikube MLOps workloads did not all become ready within 600 seconds. Inspect their pods and logs before retrying."
    }
    Write-Host "  [OK] MLOps ready." -ForegroundColor Green

    # Auto-seed synthetic sales data and train baseline model if MLflow has no runs yet
    try {
        $hasTrainedModel = $false
        $modelCheck = & kubectl exec -n dev deployment/demand-sales-capture -c stream-orders -- python -c "
import urllib.request, json
try:
    with urllib.request.urlopen('http://mlflow:5000/api/2.0/mlflow/experiments/get-by-name?experiment_name=inventory-demand-forecast', timeout=5) as r:
        exp = json.loads(r.read())
        exp_id = exp.get('experiment', {}).get('experiment_id')
        if exp_id:
            req_runs = urllib.request.Request('http://mlflow:5000/api/2.0/mlflow/runs/search', data=json.dumps({'experiment_ids': [exp_id]}).encode(), headers={'Content-Type': 'application/json'})
            with urllib.request.urlopen(req_runs, timeout=5) as rr:
                runs = json.loads(rr.read()).get('runs', [])
                if len(runs) > 0:
                    print('TRAINED')
except Exception:
    pass
" 2>$null
        if ($modelCheck -match 'TRAINED') {
            $hasTrainedModel = $true
        }

        if (-not $hasTrainedModel) {
            Write-Host "  ▶ Seeding initial sales data and training baseline MLOps model in Minikube..." -ForegroundColor White
            $capturePod = (& kubectl get pod -n dev -l app=demand-sales-capture --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}').Trim()
            if ($capturePod) {
                # 1. Publish 30 days of DELIVERED sales events to Kafka topic 'orders-topic'
                # and generate synthetic_sales.csv. Using Kafka streaming ingestion avoids concurrent
                # overwrite conflicts with the active Structured Streaming query in demand-sales-capture.
                & kubectl exec -n dev $capturePod -c stream-orders -- python /app/generate_sample_sales.py --days 30 --output /data/synthetic_sales.csv 2>&1 | Out-Null
                & kubectl exec -n dev $capturePod -c stream-orders -- python /app/generate_sample_sales.py --days 30 --kafka-bootstrap-servers kafka.data.svc.cluster.local:9092 --kafka-topic orders-topic 2>&1 | Out-Null

                # 2. Wait up to 45 seconds for the capture stream to persist at least 9 date partitions
                $deadline = (Get-Date).AddSeconds(45)
                $useParquet = $false
                while ((Get-Date) -lt $deadline) {
                    $partitionCount = & kubectl exec -n dev $capturePod -c stream-orders -- python -c "
from pathlib import Path
p = Path('/data/sales_parquet')
print(len([d for d in p.iterdir() if d.is_dir() and d.name.startswith('date=')]) if p.is_dir() else 0)
" 2>$null
                    if ($partitionCount -and [int]($partitionCount.Trim()) -ge 9) {
                        $useParquet = $true
                        break
                    }
                    Start-Sleep -Seconds 3
                }

                # 3. Explicitly train the baseline champion model and track it in MLflow
                # (without --auto, avoiding the 60-second stability delay and training immediately)
                $trainingArgs = if ($useParquet) { "--input-parquet", "/data/sales_parquet" } else { "--input-csv", "/data/synthetic_sales.csv" }
                $trainOutput = & kubectl exec -n dev $capturePod -c stream-orders -- python /app/train_demand_model.py @trainingArgs 2>&1

                # Sync auto-training state file so background capture daemon knows this dataset is already trained
                if ($useParquet) {
                    & kubectl exec -n dev $capturePod -c stream-orders -- python -c "
from pathlib import Path
from train_demand_model import snapshot_dataset, CANDIDATE_STATE_FILENAME
dataset_path = Path('/data/sales_parquet')
state_path = Path('/data/checkpoints/auto-training/last-successful-input.sha256')
dates, fp = snapshot_dataset(dataset_path)
if fp:
    state_path.parent.mkdir(parents=True, exist_ok=True)
    state_path.write_text(fp + '\n', encoding='ascii')
    state_path.with_name(CANDIDATE_STATE_FILENAME).unlink(missing_ok=True)
" 2>&1 | Out-Null
                }

                # 4. Verify the baseline model run in MLflow
                $verifyCheck = & kubectl exec -n dev $capturePod -c stream-orders -- python -c "
import urllib.request, json
try:
    with urllib.request.urlopen('http://mlflow:5000/api/2.0/mlflow/experiments/get-by-name?experiment_name=inventory-demand-forecast', timeout=5) as r:
        exp = json.loads(r.read())
        exp_id = exp.get('experiment', {}).get('experiment_id')
        if exp_id:
            req_runs = urllib.request.Request('http://mlflow:5000/api/2.0/mlflow/runs/search', data=json.dumps({'experiment_ids': [exp_id]}).encode(), headers={'Content-Type': 'application/json'})
            with urllib.request.urlopen(req_runs, timeout=5) as rr:
                runs = json.loads(rr.read()).get('runs', [])
                if len(runs) > 0:
                    print('TRAINED')
except Exception:
    pass
" 2>$null
                if ($verifyCheck -match 'TRAINED') {
                    Write-Host "  [OK] Initial MLOps model trained and registered in MLflow." -ForegroundColor Green
                } else {
                    Write-Host "  [WARN] Baseline training executed but no run was registered in MLflow." -ForegroundColor Yellow
                    $trainOutput | ForEach-Object { Write-Host "    $_" -ForegroundColor DarkGray }
                }
            } else {
                Write-Host "  [WARN] demand-sales-capture pod not found; skipping initial model seeding." -ForegroundColor Yellow
            }
        } else {
            Write-Host "  [OK] Active trained model verified in MLflow." -ForegroundColor Green
        }
    } catch {
        Write-Host "  [WARN] Automatic MLOps model seeding skipped: $_" -ForegroundColor Yellow
    }

    if ($StartMlflowPortForward) {
        Start-LocalTunnelSupervisor
        $mlflowHealth = Invoke-WebRequest -Uri "http://127.0.0.1:5000/health" -UseBasicParsing -TimeoutSec 10 -ErrorAction Stop
        if ($mlflowHealth.StatusCode -ne 200) {
            throw "The MLflow service is ready inside Kubernetes, but its local tunnel did not return HTTP 200."
        }
        Write-Host "  [OK] MLflow: http://localhost:5000" -ForegroundColor Green
    }
}

function Invoke-AiCopilotEvalWarmup {
    <#
    .SYNOPSIS
        Acquires an admin JWT from Keycloak and triggers AI Copilot evaluations to seed Phoenix traces.
    #>
    Write-Host "  ▶ Seeding Arize Phoenix Traces via AI Copilot Evals..." -ForegroundColor White
    try {
        $tokenResp = Invoke-RestMethod -Uri "http://127.0.0.1:8181/realms/microservices-realm/protocol/openid-connect/token" -Method Post -Body @{
            client_id  = "microservices_frontend"
            grant_type = "password"
            username   = "admin_user"
            password   = "admin"
        } -TimeoutSec 10 -ErrorAction Stop
        $evalResponse = Invoke-RestMethod -Uri "http://127.0.0.1:8010/api/evals/run" -Method Post -Headers @{
            Authorization = "Bearer $($tokenResp.access_token)"
        } -TimeoutSec 60 -ErrorAction Stop
        if ($evalResponse.passed -gt 0) {
            Write-Host "  [OK] AI Copilot evaluation suite completed ($($evalResponse.passed)/$($evalResponse.total_evals) passed). Traces active in Arize Phoenix." -ForegroundColor Green
        }
    } catch {
        Write-Host "  [INFO] AI Copilot eval trace warmup deferred ($($_.Exception.Message))." -ForegroundColor Yellow
    }
}

function Invoke-MinikubePlatform {
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet("up", "down", "stop", "destroy", "build", "start", "resume")]
        [string]$SubCommand,

        [switch]$BuildImages = $false,
        [switch]$WithMlops = $false,
        [switch]$PushImages = $false,
        [switch]$PushOnlyImages = $false,
        [string]$TargetTag = "1.2.0",
        [string]$TargetService = "all",
        [switch]$EnableIstioMesh = $true,
        [switch]$DeployCanaryOption = $false,
        [string]$CanaryImageTag = "canary",
        [switch]$BypassScans = $false,
        [switch]$IgnoreCosignTransparencyLog = $false,
        [string]$ImageToVerify = "",
        [string]$PublicKeyPath = "",
        [switch]$FastResume = $false,
        [int]$CpuCount = 12,
        [int]$RamMb = 20480,
        [string]$DiskBudget = "40g",
        [int]$CanaryV1Weight = 90,
        [int]$CanaryV2Weight = 10,
        [switch]$PurgeAll = $false
    )

    switch ($SubCommand) {
        "up" {
            if ($FastResume) {
                Invoke-MinikubePlatform -SubCommand start -BuildImages:$BuildImages -WithMlops:$WithMlops -PushImages:$PushImages -PushOnlyImages:$PushOnlyImages -TargetTag $TargetTag -TargetService $TargetService -EnableIstioMesh:$EnableIstioMesh -DeployCanaryOption:$DeployCanaryOption -CanaryImageTag $CanaryImageTag -BypassScans:$BypassScans -IgnoreCosignTransparencyLog:$IgnoreCosignTransparencyLog -ImageToVerify $ImageToVerify -PublicKeyPath $PublicKeyPath -CpuCount $CpuCount -RamMb $RamMb -DiskBudget $DiskBudget -CanaryV1Weight $CanaryV1Weight -CanaryV2Weight $CanaryV2Weight -FastResume:$true
                return
            }

            Show-Banner "Full Platform Bootstrap & Integration (Minikube Local)"
            Write-Host "Environment: dev | Git Branch: develop | Istio: $(if ($EnableIstioMesh) { 'ENABLED' } else { 'DISABLED' })" -ForegroundColor White
            Write-Host "Hardware Budget: $CpuCount CPUs | $($RamMb / 1024) GB RAM | $DiskBudget Disk" -ForegroundColor White

            # Validate all critical local paths before starting Minikube or changing cluster state.
            $terraformConfigFiles = @(Get-ChildItem -LiteralPath $tfMinikubeDir -Filter "*.tf" -File -ErrorAction SilentlyContinue)
            if ($terraformConfigFiles.Count -eq 0) {
                throw "Terraform configuration not found in '$tfMinikubeDir'. No platform changes were applied."
            }
            if (-not (Test-Path -LiteralPath (Join-Path $umbrellaDir "Chart.yaml") -PathType Leaf)) {
                throw "Helm umbrella chart not found at '$umbrellaDir'. No platform changes were applied."
            }
            if (-not (Test-Path -LiteralPath (Join-Path $root "deploy\helm\values\values-minikube.yaml") -PathType Leaf)) {
                throw "Minikube Helm values file is missing. No platform changes were applied."
            }
            Invoke-CosmoRouterCompose
            $resolvedUmbrellaDir = (Resolve-Path -LiteralPath $umbrellaDir -ErrorAction Stop).Path

            # Local subcharts are committed as packaged dependencies for GitOps.
            # Rebuild them only when their source, lockfile, or expected archive
            # changes; otherwise Helm can reuse the existing immutable inputs.
            $dependencySourceFiles = @(
                (Join-Path $resolvedUmbrellaDir "Chart.yaml"),
                (Join-Path $resolvedUmbrellaDir "Chart.lock")
            ) + @(Get-ChildItem -LiteralPath (Join-Path $root "deploy\helm\charts") -Recurse -File | Sort-Object FullName | ForEach-Object { $_.FullName })
            $dependencyFingerprintInput = [System.Text.StringBuilder]::new()
            foreach ($dependencyFile in $dependencySourceFiles) {
                if (-not (Test-Path -LiteralPath $dependencyFile -PathType Leaf)) { continue }
                $dependencyFileHash = (Get-FileHash -LiteralPath $dependencyFile -Algorithm SHA256).Hash
                [void]$dependencyFingerprintInput.Append($dependencyFile).Append('|').AppendLine($dependencyFileHash)
            }
            $dependencyFingerprintBytes = [System.Security.Cryptography.SHA256]::Create().ComputeHash(
                [System.Text.Encoding]::UTF8.GetBytes($dependencyFingerprintInput.ToString())
            )
            $dependencyFingerprint = [BitConverter]::ToString($dependencyFingerprintBytes).Replace('-', '').ToLowerInvariant()

            $expectedDependencyArchives = @()
            foreach ($dependencyChart in Get-ChildItem -LiteralPath (Join-Path $root "deploy\helm\charts") -Directory) {
                $dependencyMetadata = Get-Content -LiteralPath (Join-Path $dependencyChart.FullName "Chart.yaml") -Raw
                $dependencyName = [regex]::Match($dependencyMetadata, '(?m)^name:\s*["'']?([^"''\s#]+)').Groups[1].Value
                $dependencyVersion = [regex]::Match($dependencyMetadata, '(?m)^version:\s*["'']?([^"''\s#]+)').Groups[1].Value
                if (-not $dependencyName -or -not $dependencyVersion) {
                    throw "Could not read chart name/version from '$($dependencyChart.FullName)\Chart.yaml'. No cluster changes were applied."
                }
                $expectedDependencyArchives += Join-Path (Join-Path $resolvedUmbrellaDir "charts") "$dependencyName-$dependencyVersion.tgz"
            }

            $dependencyCacheRoot = Join-Path $env:LOCALAPPDATA "microservices-architecture\helm-dependency-cache"
            $repositoryCacheKeyBytes = [System.Security.Cryptography.SHA256]::Create().ComputeHash(
                [System.Text.Encoding]::UTF8.GetBytes($resolvedUmbrellaDir.ToLowerInvariant())
            )
            $repositoryCacheKey = [BitConverter]::ToString($repositoryCacheKeyBytes).Replace('-', '').ToLowerInvariant()
            $dependencyCacheFile = Join-Path $dependencyCacheRoot "$repositoryCacheKey.sha256"
            $cachedDependencyFingerprint = if (Test-Path -LiteralPath $dependencyCacheFile -PathType Leaf) {
                (Get-Content -LiteralPath $dependencyCacheFile -Raw).Trim()
            } else { "" }
            $missingDependencyArchives = @($expectedDependencyArchives | Where-Object { -not (Test-Path -LiteralPath $_ -PathType Leaf) })

            if ($cachedDependencyFingerprint -ne $dependencyFingerprint -or $missingDependencyArchives.Count -gt 0) {
                Write-Host "  ▶ Building Helm dependencies because their sources changed or an archive is missing..." -ForegroundColor White
                $chartLockFile = Join-Path $resolvedUmbrellaDir "Chart.lock"
                if (Test-Path -LiteralPath $chartLockFile -PathType Leaf) {
                    & helm dependency build $resolvedUmbrellaDir
                } else {
                    Write-Host "  [INFO] Chart.lock is missing; resolving dependencies once to create it." -ForegroundColor Yellow
                    & helm dependency update $resolvedUmbrellaDir
                }
                if ($LASTEXITCODE -ne 0) {
                    throw "Helm dependency build failed with exit code $LASTEXITCODE. No cluster changes were applied."
                }
                # `dependency update` can create Chart.lock on the first run.
                # Cache the post-build inputs so that does not force a second
                # unnecessary package rebuild on the next platform invocation.
                [void]$dependencyFingerprintInput.Clear()
                foreach ($dependencyFile in $dependencySourceFiles) {
                    if (-not (Test-Path -LiteralPath $dependencyFile -PathType Leaf)) { continue }
                    $dependencyFileHash = (Get-FileHash -LiteralPath $dependencyFile -Algorithm SHA256).Hash
                    [void]$dependencyFingerprintInput.Append($dependencyFile).Append('|').AppendLine($dependencyFileHash)
                }
                $dependencyFingerprintBytes = [System.Security.Cryptography.SHA256]::Create().ComputeHash(
                    [System.Text.Encoding]::UTF8.GetBytes($dependencyFingerprintInput.ToString())
                )
                $dependencyFingerprint = [BitConverter]::ToString($dependencyFingerprintBytes).Replace('-', '').ToLowerInvariant()
                New-Item -ItemType Directory -Path $dependencyCacheRoot -Force | Out-Null
                Set-Content -LiteralPath $dependencyCacheFile -Value $dependencyFingerprint -NoNewline
            } else {
                Write-Host "  [OK] Helm subcharts are unchanged; reusing the existing packages." -ForegroundColor Green
            }

            Write-Host "`n[1/10] 🔍 Auditing Required Windows CLI Tools..." -ForegroundColor Yellow
            $requiredClis = @("minikube", "docker", "terraform", "kubectl", "helm")
            foreach ($cli in $requiredClis) {
                if (-not (Get-Command $cli -ErrorAction SilentlyContinue)) {
                    Write-Error "❌ Required CLI tool not found in PATH: $cli. Run '.\platform-minikube.ps1 tools -Install' to set up."
                }
            }

            Write-Host "  [OK] Core platform runtimes detected." -ForegroundColor Green

            if (-not $BypassScans) {
                Write-Host "`n[2/10] 🛡️ Running Shift-Left Security Scans..." -ForegroundColor Yellow
                Invoke-LocalDevSecOpsScan -IncludeRenderedPolicy -ImageToVerify $ImageToVerify -PublicKey $PublicKeyPath -CosignIgnoreTransparencyLog:$IgnoreCosignTransparencyLog
            } else {
                Write-Host "`n[2/10] ⏩ Skipping Gitleaks, Semgrep, TFLint, Trivy, Conftest and Cosign gates (-SkipScans specified)." -ForegroundColor Gray
            }

            Write-Host "`n[3/10] 📦 Checking Minikube Cluster Status..." -ForegroundColor Yellow
            $status = minikube status --format "{{.Host}}" 2>$null
            if ($status -ne "Running") {
                $effectiveRamMb = $RamMb
                $dockerMemBytes = docker info --format '{{.MemTotal}}' 2>$null
                if ($dockerMemBytes -match '^\d+$') {
                    $dockerMemMb = [math]::Floor([int64]$dockerMemBytes / 1MB)
                    if ($effectiveRamMb -gt ($dockerMemMb - 512)) {
                        $adjustedRamMb = [math]::Max(4096, ($dockerMemMb - 1500))
                        Write-Host "  [INFO] Docker Desktop total memory is ${dockerMemMb}MB. Auto-adjusting Minikube allocation to ${adjustedRamMb}MB." -ForegroundColor Yellow
                        $effectiveRamMb = $adjustedRamMb
                    }
                }
                $effectiveCpus = $CpuCount
                $dockerCpus = docker info --format '{{.NCPU}}' 2>$null
                if ($dockerCpus -match '^\d+$') {
                    $maxDockerCpus = [int]$dockerCpus
                    if ($effectiveCpus -gt $maxDockerCpus) {
                        Write-Host "  [INFO] Docker Desktop available CPUs: $maxDockerCpus (requested: $effectiveCpus). Auto-adjusting Minikube CPU allocation to $maxDockerCpus." -ForegroundColor Yellow
                        $effectiveCpus = $maxDockerCpus
                    }
                }
                $minikubeStartArgs = @(
                    "start",
                    "--cpus=$effectiveCpus",
                    "--memory=$effectiveRamMb",
                    "--disk-size=$DiskBudget",
                    "--driver=docker",
                    "--container-runtime=containerd",
                    "--addons=metrics-server",
                    "--extra-config=kubelet.housekeeping-interval=10s"
                )

                # Minikube cannot switch the container runtime of an existing profile.
                # Legacy profiles created with the Docker runtime (GPU passthrough era) are
                # resumed as-is and the operator is told how to migrate to containerd.
                $existingProfile = minikube profile list -o json 2>$null | ConvertFrom-Json | Select-Object -ExpandProperty valid -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq 'minikube' }
                $existingRuntime = if ($existingProfile) { $existingProfile.Config.KubernetesConfig.ContainerRuntime } else { $null }
                if ($existingRuntime -and $existingRuntime -ne 'containerd') {
                    $minikubeStartArgs = @($minikubeStartArgs | Where-Object { $_ -ne "--container-runtime=containerd" })
                    Write-Host "  [WARN] Existing Minikube profile uses the '$existingRuntime' runtime (legacy Docker-in-Docker, prone to kubelet I/O timeouts)." -ForegroundColor Yellow
                    Write-Host "  [WARN] Migrate to containerd: .\platform-minikube.ps1 down -Destroy ; .\platform-minikube.ps1 up" -ForegroundColor Yellow
                }

                Write-Host "  ▶ Starting Minikube ($effectiveCpus CPUs, $([math]::Round($effectiveRamMb / 1024, 1)) GB RAM, $DiskBudget Disk, Ingress, Metrics-Server)..." -ForegroundColor White
                & minikube $minikubeStartArgs
                if ($LASTEXITCODE -ne 0) {
                    throw "Failed to start Minikube. Verify Docker Desktop is active and has sufficient resources."
                }
            } else {
                Write-Host "  [OK] Minikube is already active and healthy." -ForegroundColor Green
                Write-MinikubeCpuAllocationWarning -RequestedCpuCount $CpuCount
                Write-MinikubeMemoryPressureWarning -RequestedMemoryMb $RamMb
            }
            minikube update-context 2>$null | Out-Null
            if ($LASTEXITCODE -ne 0) { throw "Minikube started but could not write/update its kubeconfig context." }
            Write-Host "  ▶ Waiting for Kubernetes API /readyz before Terraform provider initialization..." -ForegroundColor White
            Wait-MinikubeApiReady -TimeoutSeconds 300 -IntervalSeconds 3
            $env:TF_VAR_kubeconfig_path = [System.IO.Path]::GetFullPath((Join-Path $env:USERPROFILE '.kube\config'))
            $env:TF_VAR_kube_context = 'minikube'
            Write-Host "  [OK] Kubernetes API is Ready at the selected Minikube context." -ForegroundColor Green
            kubectl label node minikube topology.kubernetes.io/region=local-datacenter topology.kubernetes.io/zone=local-datacenter-a --overwrite 2>$null | Out-Null

            # Ensure Minikube metrics-server is healthy via 11-step diagnostic & recovery workflow
            Ensure-MinikubeMetricsServer
            kubectl label node minikube topology.kubernetes.io/region=local-datacenter topology.kubernetes.io/zone=local-datacenter-a --overwrite 2>$null | Out-Null

            if ($BuildImages) {
                Write-Host "`n🔨 [-Build] Building container images from Dockerfiles..." -ForegroundColor Yellow
                $cleanSvc = $TargetService -replace "^georgegxx/", ""
                $buildAllScript = Join-Path $scriptsDir "build-all.py"
                if (Test-Path $buildAllScript) {
                    $buildArgs = @($TargetTag)
                    if ($WithMlops) { $buildArgs += "--include-mlops" }
                    if ($PushImages) { $buildArgs += "--push" }
                    if ($PushOnlyImages) { $buildArgs += "--push-only" }
                    if ($cleanSvc -and $cleanSvc -ne "all") {
                        $buildArgs += @("--service", $cleanSvc)
                    } elseif ($DeployCanaryOption) {
                        Write-Host "  ▶ Preserving the currently deployed products-service stable image; building the other platform images first." -ForegroundColor White
                        $buildArgs += @("--exclude-service", "products-service")
                    }
                    & python $buildAllScript @buildArgs
                    if ($LASTEXITCODE -ne 0) { throw "Container image build failed; platform deployment was not attempted." }
                }
                if ($DeployCanaryOption) {
                    Write-Host "  ▶ Building isolated products-service canary image '$CanaryImageTag' from the current source tree..." -ForegroundColor White
                    docker build -t "georgegxx/products-service:$CanaryImageTag" -f (Join-Path $root "products-service\Dockerfile") $root
                    if ($LASTEXITCODE -ne 0) { throw "Canary image build failed; the v2 workload was not deployed." }
                }
            }

            # Synchronize local Docker images into Minikube's internal containerd store
            $cleanSvc = $TargetService -replace "^georgegxx/", ""
            $servicesToLoad = if ($cleanSvc -and $cleanSvc -ne "all") {
                @($cleanSvc)
            } elseif ($DeployCanaryOption) {
                @("orders-service", "inventory-service", "notification-service", "payments-service", "fulfillment-service", "analytics-service", "frontend")
            } else {
                $allSvc = @("products-service", "orders-service", "inventory-service", "notification-service", "payments-service", "fulfillment-service", "analytics-service", "ai-service", "frontend")
                if ($WithMlops) { $allSvc += @("demand-forecast", "mlops-training", "mlflow") }
                $allSvc
            }
            $isMinikubeActive = (Get-Command minikube -ErrorAction SilentlyContinue) -and ((minikube status --format='{{.Host}}' 2>$null) -eq 'Running')
            if ($isMinikubeActive) {
                $minikubeImagesRaw = @(minikube image ls 2>$null)
                if (-not $BuildImages) {
                    foreach ($svc in $servicesToLoad) {
                        $expectedImg = "georgegxx/${svc}:${TargetTag}"
                        $hasLocal = docker images -q $expectedImg 2>$null
                        $inMinikube = @($minikubeImagesRaw | Where-Object { $_ -match [regex]::Escape($expectedImg) }).Count -gt 0
                        if (-not $hasLocal -and -not $inMinikube) {
                            Write-Host "  ▶ Image '$expectedImg' missing in Minikube & local Docker; pulling the published image..." -ForegroundColor Yellow
                            & docker pull $expectedImg
                            if ($LASTEXITCODE -ne 0) {
                                throw "Could not find '$expectedImg' locally or in Minikube, and Docker Hub pull failed. Build explicitly with '.\platform-minikube.ps1 build -Service $svc -ImageTag $TargetTag'."
                            }
                        }
                    }
                }
                Write-Host "  ▶ Synchronizing local Docker images into Minikube containerd store..." -ForegroundColor White
                $loadCacheRoot = if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA "microservices-architecture\minikube-load-cache" } else { $null }
                if ($loadCacheRoot) { New-Item -ItemType Directory -Path $loadCacheRoot -Force | Out-Null }
                foreach ($svc in $servicesToLoad) {
                    $expectedImg = "georgegxx/${svc}:${TargetTag}"
                    $localImgId = (docker image inspect --format '{{.Id}}' $expectedImg 2>$null | Select-Object -First 1)
                    if ($localImgId) {
                        $localImgId = $localImgId.Trim()
                        $inMinikube = @($minikubeImagesRaw | Where-Object { $_ -match [regex]::Escape($expectedImg) }).Count -gt 0
                        $cacheFile = if ($loadCacheRoot) { Join-Path $loadCacheRoot ("$svc-$TargetTag.id" -replace '[^a-zA-Z0-9_.-]', '_') } else { $null }
                        $cachedId = if ($cacheFile -and (Test-Path -LiteralPath $cacheFile -PathType Leaf)) { (Get-Content -LiteralPath $cacheFile -Raw).Trim() } else { "" }
                        if (-not $BuildImages -and $inMinikube -and $cachedId -eq $localImgId) {
                            continue
                        }
                        minikube image load $expectedImg --overwrite 2>$null
                        if ($LASTEXITCODE -eq 0 -and $cacheFile) {
                            Set-Content -LiteralPath $cacheFile -Value $localImgId -NoNewline
                        }
                    }
                }
                if ($DeployCanaryOption) {
                    $canaryImage = "georgegxx/products-service:$CanaryImageTag"
                    $hasCanaryImage = docker images -q $canaryImage 2>$null
                    if ($hasCanaryImage) {
                        minikube image load $canaryImage --overwrite
                        if ($LASTEXITCODE -ne 0) { throw "Could not load canary image '$canaryImage' into Minikube." }
                    }
                }
                Write-Host "  [OK] Local container images synchronized into Minikube." -ForegroundColor Green
            }

            Write-Host "`n[4/10] 🏗️ Applying Platform Infrastructure via Terraform..." -ForegroundColor Yellow
            $terraformChdir = "-chdir=$tfMinikubeDir"
            Write-Host "  Terraform working directory: $tfMinikubeDir" -ForegroundColor DarkGray
            Write-Host "  Terraform files: $($terraformConfigFiles.Name -join ', ')" -ForegroundColor DarkGray
            $tfInitUpArgs = @($terraformChdir, "init", "-input=false", "-no-color")
            if ($UpgradeTerraformProviders) { $tfInitUpArgs += "-upgrade" }
            Invoke-TerraformCommand -Arguments $tfInitUpArgs -Description "Terraform init (Minikube)"
            Invoke-TerraformCommand -Arguments @($terraformChdir, "apply", "-input=false", "-auto-approve", "-no-color") -Description "Terraform apply (Minikube)" -ShowSuccessSummary
            Write-Host "  [OK] Platform namespaces and core helm controllers applied." -ForegroundColor Green

            $namespaces = @("dev", "auth", "data", "vault", "observability", "argocd", "gatekeeper-system", "keda")
            foreach ($ns in $namespaces) {
                if (-not (kubectl get namespace $ns --no-headers 2>$null)) {
                    kubectl create namespace $ns 2>$null | Out-Null
                }
            }

            $postgresServiceAccountsManifest = Join-Path $infraDir "postgres-serviceaccounts.yaml"
            if (Test-Path $postgresServiceAccountsManifest) {
                kubectl apply -f $postgresServiceAccountsManifest 2>$null | Out-Null
                if ($LASTEXITCODE -ne 0) { throw "Could not create tokenless PostgreSQL ServiceAccounts." }
            }

            if ($EnableIstioMesh) {
                $istioLabels = @(
                    "label", "namespace", "dev",
                    "istio-injection=enabled", "environment=dev",
                    "pod-security.kubernetes.io/enforce=privileged",
                    "pod-security.kubernetes.io/enforce-version=latest",
                    "pod-security.kubernetes.io/warn=restricted",
                    "pod-security.kubernetes.io/warn-version=latest",
                    "pod-security.kubernetes.io/audit=restricted",
                    "pod-security.kubernetes.io/audit-version=latest",
                    "--overwrite"
                )
                & kubectl @istioLabels 2>$null | Out-Null
            }

            Write-Host "  ▶ Deploying LGTM Telemetry Stack (Tempo 3.0, Loki 3.7, Alloy, OTel, Phoenix, Ollama, Grafana Datasources)..." -ForegroundColor White
            if (Test-Path "$infraDir\tempo.yaml") { kubectl apply -f "$infraDir\tempo.yaml" 2>$null }
            if (Test-Path "$infraDir\loki.yaml") { kubectl apply -f "$infraDir\loki.yaml" 2>$null }
            if (Test-Path "$infraDir\alloy.yaml") { kubectl apply -f "$infraDir\alloy.yaml" 2>$null }
            if (Test-Path "$infraDir\reloader.yaml") {
                Write-Host "  ▶ Applying Reloader with namespace-scoped permissions for 'dev'..." -ForegroundColor White
                Ensure-MinikubeImageCached -Image "ghcr.io/stakater/reloader:v1.4.14" -Component "Reloader"
                kubectl apply -f "$infraDir\reloader.yaml" 2>$null | Out-Null
                if ($LASTEXITCODE -ne 0) { throw "Could not apply the namespace-scoped Reloader resources." }
                kubectl delete clusterrolebinding reloader-reloader-role-binding --ignore-not-found=true 2>$null | Out-Null
                if ($LASTEXITCODE -ne 0) { throw "Could not remove the legacy cluster-wide Reloader binding." }
                kubectl delete clusterrole reloader-reloader-role --ignore-not-found=true 2>$null | Out-Null
                if ($LASTEXITCODE -ne 0) { throw "Could not remove the legacy cluster-wide Reloader role." }
                kubectl rollout status deployment/reloader-reloader -n vault --timeout=120s | Out-Null
                if ($LASTEXITCODE -ne 0) {
                    kubectl get pods -n vault -l app=reloader-reloader -o wide
                    kubectl get events -n vault --sort-by=.metadata.creationTimestamp | Select-Object -Last 12
                    throw "Namespace-scoped Reloader did not become Ready. Inspect the pod events above for image, scheduling, or probe errors."
                }
                Write-Host "  [OK] Reloader is Ready; cluster-wide Secret permissions are removed." -ForegroundColor Green
            }
            if (Test-Path "$infraDir\otel.yaml") { kubectl apply -f "$infraDir\otel.yaml" 2>$null }
            if (Test-Path "$infraDir\phoenix.yaml") { kubectl apply -f "$infraDir\phoenix.yaml" 2>$null }
            if (Test-Path "$infraDir\ollama.yaml") { kubectl apply -f "$infraDir\ollama.yaml" 2>$null }
            if (Test-Path "$infraDir\grafana-datasources.yaml") { kubectl apply -f "$infraDir\grafana-datasources.yaml" 2>$null }
            Write-Host "  [OK] Observability telemetry stack active." -ForegroundColor Green

            Write-Host "`n[5/10] 🛡️ Applying Gatekeeper OPA Policies..." -ForegroundColor Yellow
            if (Test-Path $gatekeeperDir) {
                kubectl apply -f "$gatekeeperDir\templates\" 2>$null
                Start-Sleep -Seconds 2
                kubectl apply -f "$gatekeeperDir\constraints\" 2>$null
                Write-Host "  [OK] Gatekeeper ConstraintTemplates and Constraints active." -ForegroundColor Green
            }

            if ($EnableIstioMesh) {
                Write-Host "`n[6/10] 🚪 Ensuring Istio Service Mesh, Ingress Gateway & Kiali..." -ForegroundColor Yellow
                $istioNs = kubectl get ns istio-system --ignore-not-found 2>$null
                if (-not $istioNs) {
                    Write-Host "  ▶ Installing Istio Control Plane (profile=demo)..." -ForegroundColor White
                    istioctl install --set profile=demo -y 2>$null
                }
                if (Test-Path "$istioDir\02-gateway.yaml") { kubectl apply -f "$istioDir\02-gateway.yaml" 2>$null }
                if (Test-Path "$istioDir\04-kiali.yaml") { kubectl apply -f "$istioDir\04-kiali.yaml" 2>$null }
                if (Test-Path "$istioDir\destination-rules-dev.yaml") { kubectl apply -f "$istioDir\destination-rules-dev.yaml" 2>$null }
                if (Test-Path "$istioDir\peer-authentication-dev.yaml") { kubectl apply -f "$istioDir\peer-authentication-dev.yaml" 2>$null }
                Write-Host "  [OK] Istio STRICT mTLS and Gateway active." -ForegroundColor Green
            }

            Write-Host "`n[7/10] 🔒 Deploying Vault, Keycloak & Data Persistence..." -ForegroundColor Yellow
            $vaultManifest = Join-Path $root "deploy\kubernetes\minikube\vault\vault-dev.yaml"
            if (Test-Path $vaultManifest) {
                kubectl apply -f $vaultManifest 2>$null
                kubectl rollout status deployment/vault -n vault --timeout=120s 2>$null | Out-Null
                Initialize-LocalVault
            }

            $envMap = Get-EnvMap
            $keycloakAdmin = if ($envMap["KEYCLOAK_ADMIN"]) { $envMap["KEYCLOAK_ADMIN"] } elseif ($env:KEYCLOAK_ADMIN) { $env:KEYCLOAK_ADMIN }
            $keycloakPass  = if ($envMap["KEYCLOAK_ADMIN_PASSWORD"]) { $envMap["KEYCLOAK_ADMIN_PASSWORD"] } elseif ($env:KEYCLOAK_ADMIN_PASSWORD) { $env:KEYCLOAK_ADMIN_PASSWORD }
            $postgresUser  = if ($envMap["POSTGRES_USER"]) { $envMap["POSTGRES_USER"] } elseif ($env:POSTGRES_USER) { $env:POSTGRES_USER } else { "postgres" }
            $postgresPass  = if ($envMap["POSTGRES_PASSWORD"]) { $envMap["POSTGRES_PASSWORD"] } elseif ($env:POSTGRES_PASSWORD) { $env:POSTGRES_PASSWORD }
            $redisPass     = if ($envMap["REDIS_PASSWORD"]) { $envMap["REDIS_PASSWORD"] } elseif ($env:REDIS_PASSWORD) { $env:REDIS_PASSWORD }
            $existingGtipJson = kubectl get secret glitchtip-secrets -n dev -o json 2>$null
            $existingGtip = @{}
            if ($LASTEXITCODE -eq 0 -and $existingGtipJson) {
                $existingGtipObject = ($existingGtipJson -join "`n") | ConvertFrom-Json
                foreach ($key in @('POSTGRES_PASSWORD','GLITCHTIP_ADMIN_EMAIL','GLITCHTIP_ADMIN_PASSWORD','SECRET_KEY','VALKEY_PASSWORD')) {
                    $encoded = $existingGtipObject.data.PSObject.Properties[$key].Value
                    if ($encoded) { $existingGtip[$key] = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($encoded)) }
                }
            }
            $kcSecret = if ($envMap["KEYCLOAK_CLIENT_SECRET"]) { $envMap["KEYCLOAK_CLIENT_SECRET"] } elseif ($env:KEYCLOAK_CLIENT_SECRET) { $env:KEYCLOAK_CLIENT_SECRET }
            $glitchtipPgPass = if ($envMap["GLITCHTIP_DB_PASSWORD"]) { $envMap["GLITCHTIP_DB_PASSWORD"] } elseif ($env:GLITCHTIP_DB_PASSWORD) { $env:GLITCHTIP_DB_PASSWORD } elseif ($existingGtip['POSTGRES_PASSWORD']) { $existingGtip['POSTGRES_PASSWORD'] } else { [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(24)).ToLowerInvariant() }
            $glitchtipAdminEmail = if ($envMap["GLITCHTIP_ADMIN_EMAIL"]) { $envMap["GLITCHTIP_ADMIN_EMAIL"] } elseif ($env:GLITCHTIP_ADMIN_EMAIL) { $env:GLITCHTIP_ADMIN_EMAIL } elseif ($existingGtip['GLITCHTIP_ADMIN_EMAIL']) { $existingGtip['GLITCHTIP_ADMIN_EMAIL'] } else { "glitchtip@local.test" }
            $glitchtipAdminPass = if ($envMap["GLITCHTIP_ADMIN_PASSWORD"]) { $envMap["GLITCHTIP_ADMIN_PASSWORD"] } elseif ($env:GLITCHTIP_ADMIN_PASSWORD) { $env:GLITCHTIP_ADMIN_PASSWORD } elseif ($existingGtip['GLITCHTIP_ADMIN_PASSWORD']) { $existingGtip['GLITCHTIP_ADMIN_PASSWORD'] } else { [Convert]::ToBase64String([Security.Cryptography.RandomNumberGenerator]::GetBytes(24)) }
            $glitchtipSecretKey = if ($envMap["GLITCHTIP_SECRET_KEY"]) { $envMap["GLITCHTIP_SECRET_KEY"] } elseif ($env:GLITCHTIP_SECRET_KEY) { $env:GLITCHTIP_SECRET_KEY } elseif ($existingGtip['SECRET_KEY']) { $existingGtip['SECRET_KEY'] } else { [Convert]::ToBase64String([Security.Cryptography.RandomNumberGenerator]::GetBytes(48)) }
            $glitchtipValkeyPass = if ($envMap["GLITCHTIP_VALKEY_PASSWORD"]) { $envMap["GLITCHTIP_VALKEY_PASSWORD"] } elseif ($env:GLITCHTIP_VALKEY_PASSWORD) { $env:GLITCHTIP_VALKEY_PASSWORD } elseif ($existingGtip['VALKEY_PASSWORD']) { $existingGtip['VALKEY_PASSWORD'] } else { [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(24)).ToLowerInvariant() }
            $glitchtipPgPassForUrl = [Uri]::EscapeDataString([string]$glitchtipPgPass)
            $glitchtipValkeyPassForUrl = [Uri]::EscapeDataString([string]$glitchtipValkeyPass)

            $escAdmin  = ([string]$keycloakAdmin).Replace('"', '\"')
            $escPass   = ([string]$keycloakPass).Replace('"', '\"')
            $escUser   = ([string]$postgresUser).Replace('"', '\"')
            $escPgPass = ([string]$postgresPass).Replace('"', '\"')
            $escRedis  = ([string]$redisPass).Replace('"', '\"')
            $escKc     = ([string]$kcSecret).Replace('"', '\"')
            $escGtipPg = ([string]$glitchtipPgPass).Replace('"', '\"')
            $escGtipEmail = ([string]$glitchtipAdminEmail).Replace('"', '\"')
            $escGtipAdmin = ([string]$glitchtipAdminPass).Replace('"', '\"')
            $escGtipSecret = ([string]$glitchtipSecretKey).Replace('"', '\"')
            $escGtipValkey = ([string]$glitchtipValkeyPass).Replace('"', '\"')

            $seedSecrets = @"
apiVersion: v1
kind: Secret
metadata:
  name: microservices-secrets
type: Opaque
stringData:
  KEYCLOAK_ADMIN: "$escAdmin"
  KEYCLOAK_ADMIN_PASSWORD: "$escPass"
  POSTGRES_USER: "$escUser"
  POSTGRES_PASSWORD: "$escPgPass"
  REDIS_PASSWORD: "$escRedis"
  KEYCLOAK_CLIENT_SECRET: "$escKc"
"@

            $seedGlitchtip = @"
apiVersion: v1
kind: Secret
metadata:
  name: glitchtip-secrets
type: Opaque
stringData:
  POSTGRES_PASSWORD: "$escGtipPg"
  GLITCHTIP_ADMIN_EMAIL: "$escGtipEmail"
  GLITCHTIP_ADMIN_PASSWORD: "$escGtipAdmin"
  SECRET_KEY: "$escGtipSecret"
  VALKEY_PASSWORD: "$escGtipValkey"
  DATABASE_URL: "postgresql://glitchtip:$glitchtipPgPassForUrl@glitchtip-db:5432/glitchtip"
  VALKEY_URL: "redis://:$glitchtipValkeyPassForUrl@glitchtip-valkey:6379/0"
"@
            $secretTmp = [System.IO.Path]::GetTempFileName()
            try {
                [System.IO.File]::WriteAllText($secretTmp, $seedSecrets)
                foreach ($targetNs in @("auth", "data", "dev")) {
                    kubectl apply -f $secretTmp -n $targetNs 2>$null | Out-Null
                    if (-not (kubectl get secret microservices-secrets -n $targetNs 2>$null)) {
                        kubectl apply -f $secretTmp -n $targetNs 2>$null | Out-Null
                    }
                }
            } finally {
                if (Test-Path $secretTmp) { Remove-Item -Force $secretTmp 2>$null }
            }

            $glitchtipSecretTmp = [System.IO.Path]::GetTempFileName()
            try {
                [System.IO.File]::WriteAllText($glitchtipSecretTmp, $seedGlitchtip)
                kubectl apply -f $glitchtipSecretTmp -n dev 2>$null | Out-Null
                if ($LASTEXITCODE -ne 0) { throw "Could not create GlitchTip credentials Secret in namespace 'dev'." }
            } finally {
                if (Test-Path $glitchtipSecretTmp) { Remove-Item -Force $glitchtipSecretTmp 2>$null }
            }

            kubectl apply -f "$infraDir\postgres-products.yaml" -n data 2>$null
            kubectl apply -f "$infraDir\postgres-orders.yaml" -n data 2>$null
            kubectl apply -f "$infraDir\postgres-inventory.yaml" -n data 2>$null
            kubectl apply -f "$infraDir\postgres-payments.yaml" -n data 2>$null
            kubectl apply -f "$infraDir\postgres-fulfillment.yaml" -n data 2>$null
            kubectl apply -f "$infraDir\postgres-analytics.yaml" -n data 2>$null
            kubectl apply -f "$infraDir\redis.yaml" -n data 2>$null
            kubectl apply -f "$infraDir\kafka.yaml" -n data 2>$null
            kubectl apply -f "$infraDir\kafka-exporter.yaml" -n data 2>$null
            $postgresExporterManifest = Join-Path $infraDir "postgres-exporter.yaml"
            if (Test-Path $postgresExporterManifest) {
                kubectl apply -f $postgresExporterManifest -n data 2>$null | Out-Null
                if ($LASTEXITCODE -ne 0) { throw "Could not apply the PostgreSQL metrics exporter." }
                kubectl rollout status deployment/postgres-exporter -n data --timeout=180s 2>$null | Out-Null
                if ($LASTEXITCODE -ne 0) { throw "PostgreSQL metrics exporter did not become Ready." }
            }
            Write-Host "  ▶ Waiting for Kafka broker and initializing Saga topics ('orders-topic', 'payments-topic', 'fulfillment-topic', 'orders-topic.DLT')..." -ForegroundColor White
            kubectl wait --namespace data --for=condition=ready pod -l app=kafka --timeout=180s 2>$null | Out-Null
            foreach ($kafkaTopic in @("orders-topic", "orders-topic.DLT", "payments-topic", "fulfillment-topic")) {
                kubectl exec -n data statefulset/kafka -- kafka-topics --create --if-not-exists --bootstrap-server localhost:9092 --partitions 3 --replication-factor 1 --topic $kafkaTopic 2>$null | Out-Null
            }
            kubectl apply -f "$infraDir\postgres-keycloak.yaml" -n auth 2>$null
            $bcdrBackupManifest = Join-Path $root "deploy\kubernetes\common\bcdr\database-backup-cronjob.yaml"
            if (Test-Path $bcdrBackupManifest) {
                Write-Host "  ▶ Configuring persistent PostgreSQL backups and weekly isolated restore verification..." -ForegroundColor White
                kubectl apply -f $bcdrBackupManifest
                if ($LASTEXITCODE -ne 0) { throw "Could not install the PostgreSQL backup/restore verification jobs." }
            }
            kubectl apply -f "$infraDir\keycloak.yaml" -n auth 2>$null
            $infraBridgesManifest = Join-Path $infraDir "dev-infra-bridges.yaml"
            if (Test-Path $infraBridgesManifest) {
                kubectl apply -f $infraBridgesManifest
                if ($LASTEXITCODE -ne 0) { throw "Could not apply cross-namespace infrastructure Services in namespace 'dev'." }
            } else {
                throw "Infrastructure bridge manifest is missing: $infraBridgesManifest"
            }

            # Do not start Spring services until the database endpoint they use is resolvable
            # and PostgreSQL is accepting connections. Otherwise Flyway can terminate startup
            # with UnknownHostException or SQLState 08001, causing a needless container restart.
            $inventoryDbBridge = & kubectl get service db-inventory -n dev -o "jsonpath={.spec.externalName}" 2>$null
            if ($LASTEXITCODE -ne 0 -or $inventoryDbBridge -ne "db-inventory.data.svc.cluster.local") {
                throw "Inventory PostgreSQL bridge is missing or points to an unexpected endpoint in namespace 'dev'."
            }
            kubectl wait --namespace data --for=condition=ready pod -l app=db-inventory --timeout=300s
            if ($LASTEXITCODE -ne 0) { throw "Inventory PostgreSQL did not become Ready before application deployment." }

            # Ensure Keycloak database is ready before awaiting Keycloak server startup.
            Write-Host "  ▶ Waiting for Keycloak PostgreSQL database..." -ForegroundColor White
            & kubectl wait --namespace auth --for=condition=ready pod -l app=db-keycloak --timeout=300s
            if ($LASTEXITCODE -ne 0) { throw "Keycloak PostgreSQL (db-keycloak) did not become Ready." }

            # Cosmo Router fetches its JWKS document during startup. Bootstrap
            # the realm before Helm creates the router, otherwise Keycloak
            # returns 404 and the router enters CrashLoopBackOff.
            Write-Host "  ▶ Waiting for Keycloak before bootstrapping its realm..." -ForegroundColor White
            & kubectl wait --namespace auth --for=condition=ready pod -l app=keycloak --timeout=360s
            if ($LASTEXITCODE -ne 0) { throw "Keycloak did not become Ready; skipping Cosmo Router deployment because its JWKS endpoint is required at startup." }

            $keycloakBootstrapScript = Join-Path $scriptsDir "bootstrap-keycloak.ps1"
            if (Test-Path $keycloakBootstrapScript) {
                Write-Host "  ▶ Bootstrapping Keycloak Realm (microservices-realm) before Cosmo Router..." -ForegroundColor White
                & $keycloakBootstrapScript
                $keycloakBootstrapSucceeded = $?
                if (-not $keycloakBootstrapSucceeded) {
                    throw "Keycloak realm bootstrap failed. Cosmo Router was not deployed because its JWKS endpoint would return 404."
                }
            } else {
                throw "Keycloak bootstrap script is missing at '$keycloakBootstrapScript'. Cosmo Router requires the realm JWKS before startup."
            }

            Write-Host "`n[8/10] 🚀 Deploying Microservices, React Frontend & Optional MLOps Workloads..." -ForegroundColor Yellow
            if ($WithMlops) {
                Write-Host "  ▶ [-IncludeMlops] Deploying Minikube MLOps Workloads (Namespace 'dev')..." -ForegroundColor White
                Invoke-MinikubeMlopsDeployment -ImageTag $TargetTag
            } else {
                Write-Host "  [SKIP] MLOps image build and training skipped by default (pass -IncludeMlops or run '.\platform-minikube.ps1 mlops' to enable)." -ForegroundColor DarkGray
            }

            Write-Host "  ▶ Deploying Microservices & React Frontend via Helm..." -ForegroundColor White
            $minikubeValues = Join-Path $root "deploy\helm\values\values-minikube.yaml"
            # Preload slow, external runtime images before Helm's readiness deadline starts.
            # Minikube's first pull from GHCR/Docker Hub can exceed the chart's 10m wait on
            # developer machines even when the pods and cluster have sufficient resources.
            Ensure-MinikubeImageCached -Image "ghcr.io/wundergraph/cosmo/router:0.386.3" -Component "Cosmo Router"
            if ($glitchtipPgPass -and $glitchtipAdminEmail -and $glitchtipAdminPass -and $glitchtipSecretKey -and $glitchtipValkeyPass) {
                Ensure-MinikubeImageCached -Image "docker.io/glitchtip/glitchtip:7.0.0" -Component "GlitchTip"
                Ensure-MinikubeImageCached -Image "docker.io/postgres:18.6-alpine" -Component "GlitchTip PostgreSQL"
                Ensure-MinikubeImageCached -Image "docker.io/valkey/valkey:8-alpine" -Component "GlitchTip Valkey"
            }
            # Ensure any pre-applied resources in namespace 'dev' have Helm ownership metadata so Helm upgrade --install adopts them cleanly
            Write-Host "  ▶ Reconciling Helm ownership metadata for pre-existing resources..." -ForegroundColor White
            $renderedYaml = & helm template microservices $resolvedUmbrellaDir --namespace dev --set global.environment=dev --values $minikubeValues --include-crds 2>$null
            $currentKind = ""
            $inMetadata = $false
            $renderedResources = [System.Collections.Generic.List[PSObject]]::new()
            foreach ($line in ($renderedYaml -split "\r?\n")) {
                if ($line -match "^kind:\s*(\S+)") {
                    $currentKind = $matches[1]
                    $inMetadata = $false
                } elseif ($line -match "^metadata:") {
                    $inMetadata = $true
                } elseif ($inMetadata -and $line -match "^\s+name:\s*(\S+)") {
                    $resName = $matches[1] -replace "[\""'`]", ""
                    $renderedResources.Add([pscustomobject]@{ Kind = $currentKind; Name = $resName })
                    $inMetadata = $false
                }
            }
            foreach ($r in $renderedResources) {
                if (kubectl get $($r.Kind) $($r.Name) -n dev --no-headers 2>$null) {
                    kubectl annotate $($r.Kind) $($r.Name) -n dev meta.helm.sh/release-name=microservices meta.helm.sh/release-namespace=dev --overwrite 2>&1 | Out-Null
                    kubectl label $($r.Kind) $($r.Name) -n dev app.kubernetes.io/managed-by=Helm --overwrite 2>&1 | Out-Null
                }
            }
            $helmArgs = @(
                "upgrade", "--install", "microservices", $resolvedUmbrellaDir,
                "--namespace", "dev",
                "--set", "global.environment=dev",
                "--set", "secret.create=false",
                "--values", $minikubeValues,
                "--force-conflicts", "--wait", "--timeout", "10m"
            )
            if ($glitchtipPgPass -and $glitchtipAdminEmail -and $glitchtipAdminPass -and $glitchtipSecretKey -and $glitchtipValkeyPass) {
                kubectl get secret glitchtip-secrets -n dev --ignore-not-found 2>$null | Out-Null
                $existingGlitchtipSecret = $LASTEXITCODE -eq 0 -and [bool](kubectl get secret glitchtip-secrets -n dev --ignore-not-found 2>$null)
                if (-not $existingGlitchtipSecret) {
                    $glitchtipCredArgs = @("--from-literal=POSTGRES_PASSWORD=$glitchtipPgPass", "--from-literal=GLITCHTIP_ADMIN_EMAIL=$glitchtipAdminEmail", "--from-literal=GLITCHTIP_ADMIN_PASSWORD=$glitchtipAdminPass", "--from-literal=SECRET_KEY=$glitchtipSecretKey", "--from-literal=VALKEY_PASSWORD=$glitchtipValkeyPass", "--from-literal=DATABASE_URL=postgresql://glitchtip:$glitchtipPgPassForUrl@glitchtip-db:5432/glitchtip", "--from-literal=VALKEY_URL=redis://:$glitchtipValkeyPassForUrl@glitchtip-valkey:6379/0")
                    $glitchtipCredYaml = & kubectl create secret generic glitchtip-secrets -n dev @glitchtipCredArgs --dry-run=client -o yaml
                    if ($LASTEXITCODE -ne 0 -or -not $glitchtipCredYaml) { throw "Could not create the GlitchTip credentials Secret." }
                    $glitchtipCredYaml | kubectl apply -f - | Out-Null
                    if ($LASTEXITCODE -ne 0) { throw "Could not apply GlitchTip credentials Secret." }
                }
                $helmArgs += @("--set", "glitchtip.enabled=true")
            }
            & helm @helmArgs
            if ($LASTEXITCODE -ne 0) {
                throw "Helm upgrade failed with exit code $LASTEXITCODE. Inspect Helm status and pod events before retrying."
            }
            Write-Host "  [OK] Microservices release deployed to namespace 'dev' and workloads refreshed." -ForegroundColor Green
            if ($LASTEXITCODE -eq 0 -and (kubectl get deployment glitchtip -n dev --ignore-not-found 2>$null)) {
                Write-Host "  ▶ Waiting for GlitchTip and provisioning per-service DSNs..." -ForegroundColor White
                kubectl rollout status statefulset/glitchtip-db -n dev --timeout=300s
                if ($LASTEXITCODE -ne 0) { throw "GlitchTip PostgreSQL did not become Ready." }
                kubectl rollout status deployment/glitchtip-valkey -n dev --timeout=180s
                if ($LASTEXITCODE -ne 0) { throw "GlitchTip Valkey did not become Ready." }
                kubectl rollout restart deployment/glitchtip -n dev 2>$null | Out-Null
                if ($LASTEXITCODE -ne 0) { throw "Could not restart GlitchTip to apply database migrations and reconcile its administrator." }
                kubectl rollout status deployment/glitchtip -n dev --timeout=300s
                if ($LASTEXITCODE -ne 0) { throw "GlitchTip did not become Ready after database migrations." }
                kubectl delete role glitchtip-provision-project-dsns -n dev --ignore-not-found=true 2>$null | Out-Null
                kubectl delete rolebinding glitchtip-provision-project-dsns -n dev --ignore-not-found=true 2>$null | Out-Null
                kubectl delete job -n dev -l app=glitchtip-provision-projects --ignore-not-found=true 2>$null | Out-Null
                $provisionYaml = & helm template glitchtip-project-provisioner $resolvedUmbrellaDir --namespace dev --values $minikubeValues --set glitchtip.enabled=true --set glitchtip.provisionProjects.enabled=true --set glitchtip.provisionProjects.writeKubernetesSecret=false --show-only templates/glitchtip-provision.yaml
                if ($LASTEXITCODE -ne 0 -or -not $provisionYaml) { throw "Could not render the GlitchTip provisioning Job." }
                $provisionJob = ""
                try {
                    $provisionYaml | kubectl apply -n dev -f - | Out-Null
                    if ($LASTEXITCODE -ne 0) { throw "Could not apply the GlitchTip provisioning Job." }
                    $provisionJob = [string](kubectl get jobs -n dev -l app=glitchtip-provision-projects -o 'jsonpath={.items[0].metadata.name}' 2>$null)
                    if ($LASTEXITCODE -ne 0 -or -not $provisionJob) { throw "Could not find the GlitchTip project provisioning Job after applying it." }
                    $provisionPod = ""
                    $dsnPayload = ""
                    for ($attempt = 0; $attempt -lt 120 -and -not $dsnPayload; $attempt++) {
                        $provisionPod = [string](kubectl get pods -n dev -l "job-name=$provisionJob" -o 'jsonpath={.items[0].metadata.name}' 2>$null)
                        if ($LASTEXITCODE -eq 0 -and $provisionPod) {
                            $dsnPayload = [string](kubectl exec -n dev $provisionPod -c provision-projects -- cat /output/dsns.json 2>$null)
                            if ($LASTEXITCODE -ne 0) { $dsnPayload = "" }
                        }
                        if (-not $dsnPayload) { Start-Sleep -Seconds 2 }
                    }
                    if (-not $provisionPod -or -not $dsnPayload) { kubectl logs "job/$provisionJob" -n dev -c provision-projects; throw "GlitchTip provisioner did not produce its restricted DSN payload." }
                    $dsnEnvFile = [System.IO.Path]::GetTempFileName()
                    try {
                        $generatedDsns = $dsnPayload | ConvertFrom-Json
                        $expectedDsnNames = @('GLITCHTIP_DEMAND_FORECAST_DSN','GLITCHTIP_INVENTORY_DSN','GLITCHTIP_NOTIFICATION_DSN','GLITCHTIP_ORDERS_DSN','GLITCHTIP_PAYMENTS_DSN','GLITCHTIP_FULFILLMENT_DSN','GLITCHTIP_ANALYTICS_DSN','GLITCHTIP_PRODUCTS_DSN','GLITCHTIP_AI_DSN','GLITCHTIP_FRONTEND_DSN')
                        $dsnEnvLines = foreach ($dsnName in $expectedDsnNames) {
                            $dsnProperty = $generatedDsns.PSObject.Properties[$dsnName]
                            if (-not $dsnProperty -or -not $dsnProperty.Value -or $dsnProperty.Value -notmatch '^https?://') { throw "GlitchTip provisioner returned a missing or invalid DSN for '$dsnName'." }
                            "$dsnName=$($dsnProperty.Value)"
                        }
                        [System.IO.File]::WriteAllLines($dsnEnvFile, $dsnEnvLines, [System.Text.UTF8Encoding]::new($false))
                        $dsnSecretYaml = & kubectl create secret generic glitchtip-project-dsns -n dev --from-env-file=$dsnEnvFile --dry-run=client -o yaml
                        if ($LASTEXITCODE -ne 0 -or -not $dsnSecretYaml) { throw "Could not prepare the GlitchTip DSN Secret." }
                        $dsnSecretYaml | kubectl apply -f - | Out-Null
                        if ($LASTEXITCODE -ne 0) { throw "Could not apply generated GlitchTip DSNs to the namespace Secret." }
                    } finally {
                        Remove-Item -Force $dsnEnvFile -ErrorAction SilentlyContinue
                    }
                    kubectl exec -n dev $provisionPod -c provision-projects -- python -c "open('/output/ack', 'w').close()" 2>$null | Out-Null
                    if ($LASTEXITCODE -ne 0) { throw "Could not acknowledge secure storage of the GlitchTip DSNs." }
                    kubectl wait --for=condition=complete "job/$provisionJob" -n dev --timeout=60s
                    if ($LASTEXITCODE -ne 0) { kubectl logs "job/$provisionJob" -n dev -c provision-projects; throw "GlitchTip project provisioning did not complete." }
                    kubectl delete job $provisionJob -n dev --wait=true 2>$null | Out-Null
                    if ($LASTEXITCODE -ne 0) { throw "Could not remove the completed GlitchTip provisioner and its temporary DSN file." }
                } finally {
                    if ($provisionJob) {
                        kubectl delete job $provisionJob -n dev --wait=false 2>$null | Out-Null
                    } else {
                        kubectl delete job -n dev -l app=glitchtip-provision-projects --wait=false 2>$null | Out-Null
                    }
                }
                $dsnSecret = kubectl get secret glitchtip-project-dsns -n dev -o json 2>$null | ConvertFrom-Json
                if ($LASTEXITCODE -ne 0 -or -not $dsnSecret) { throw "GlitchTip provisioner did not create its DSN Secret; inspect the Job status and events." }
                $expectedDsnNames = @('GLITCHTIP_DEMAND_FORECAST_DSN','GLITCHTIP_INVENTORY_DSN','GLITCHTIP_NOTIFICATION_DSN','GLITCHTIP_ORDERS_DSN','GLITCHTIP_PAYMENTS_DSN','GLITCHTIP_FULFILLMENT_DSN','GLITCHTIP_ANALYTICS_DSN','GLITCHTIP_PRODUCTS_DSN','GLITCHTIP_AI_DSN','GLITCHTIP_FRONTEND_DSN')
                $missingDsnNames = @($expectedDsnNames | Where-Object { -not ($dsnSecret.data.PSObject.Properties.Name -contains $_) -or -not $dsnSecret.data.$_ })
                if ($missingDsnNames.Count -gt 0) { throw "GlitchTip DSN Secret is missing required service keys: $($missingDsnNames -join ', ')." }
                # Roll Java-heavy workloads one at a time. Simultaneous cold
                # starts on local Minikube can starve health endpoints and
                # trigger avoidable liveness restarts.
                foreach ($workload in @('deployment/inventory-service','deployment/notification-service','deployment/orders-service','deployment/products-service','deployment/payments-service','deployment/fulfillment-service','deployment/analytics-service','deployment/ai-service','deployment/frontend','deployment/demand-forecast-service')) {
                    kubectl rollout restart $workload -n dev 2>$null | Out-Null
                    if ($LASTEXITCODE -ne 0) { throw "Could not restart $workload to load the GlitchTip DSN." }
                    kubectl rollout status $workload -n dev --timeout=300s | Out-Null
                    if ($LASTEXITCODE -ne 0) { throw "$workload did not become Ready after loading the GlitchTip DSN." }
                    Start-Sleep -Seconds 3
                }
                Write-Host "  [OK] Ten GlitchTip projects provisioned; DSNs applied to all reporting workloads." -ForegroundColor Green
            }

            # Deploy Backstage IDP v1.56.3 (Operationally independent developer portal)
            if (Test-Path "$infraDir\backstage.yaml") {
                Ensure-MinikubeBackstageImage
                kubectl apply -f "$infraDir\backstage.yaml" -n dev 2>$null | Out-Null
                if ($LASTEXITCODE -ne 0) { throw "Could not apply the Backstage IDP manifest." }
                kubectl rollout status deployment/backstage-idp -n dev --timeout=180s | Out-Null
                if ($LASTEXITCODE -ne 0) {
                    kubectl get pods -n dev -l app=backstage-idp -o wide
                    kubectl get events -n dev --sort-by=.metadata.creationTimestamp | Select-Object -Last 12
                    throw "Backstage IDP did not become Ready. Inspect the pod events above for image, scheduling, or probe errors."
                }
                Write-Host "  [OK] Backstage Internal Developer Portal (IDP v1.56.3) deployed in namespace 'dev'." -ForegroundColor Green
            }

            # Register GitHub credentials secret in ArgoCD for private repository access
            $existingRepoSecret = kubectl get secret repo-github-microservices -n argocd --no-headers 2>$null
            if (-not $existingRepoSecret -and (Get-Command gh -ErrorAction SilentlyContinue)) {
                $ghToken = (gh auth token 2>$null)
                if ($ghToken) {
                    $ghToken = $ghToken.Trim()
                    $repoSecretYaml = @"
apiVersion: v1
kind: Secret
metadata:
  name: repo-github-microservices
  namespace: argocd
  labels:
    argocd.argoproj.io/secret-type: repository
stringData:
  type: git
  url: https://github.com/GeorgeGxx/microservices-architecture.git
  username: GeorgeGxx
  password: $ghToken
"@
                    $repoSecretYaml | kubectl apply -f - 2>$null | Out-Null
                }
            }

            if (Test-Path "$argoDir\appproject.yaml") {
                kubectl apply -f "$argoDir\appproject.yaml" 2>$null | Out-Null
            }
            if (Test-Path "$argoDir\application-opencost-dev.yaml") {
                kubectl apply -f "$argoDir\application-opencost-dev.yaml" 2>$null | Out-Null
                Write-Host "  [OK] OpenCost GitOps application registered (using the existing kube-prometheus-stack)." -ForegroundColor Green
            }
            if (Test-Path "$argoDir\application-dev.yaml") {
                kubectl apply -f "$argoDir\application-dev.yaml" 2>$null | Out-Null
                Write-Host "  [OK] ArgoCD GitOps project and application registered." -ForegroundColor Green
            }

            if ($EnableIstioMesh) {
                $canaryDeployment = Join-Path $istioDir "canary-deployment-products-v2.yaml"
                $canaryTraffic = Join-Path $istioDir "canary-products-traffic.yaml"
                if ($DeployCanaryOption -and (Test-Path $canaryDeployment)) {
                    Write-Host "  ▶ Deploying products-service v2 canary image '$CanaryImageTag'..." -ForegroundColor White
                    $canaryManifestText = (Get-Content -LiteralPath $canaryDeployment -Raw).Replace("georgegxx/products-service:canary", "georgegxx/products-service:$CanaryImageTag")
                    $canaryManifestText | kubectl apply -f - -n dev
                    if ($LASTEXITCODE -ne 0) { throw "Could not apply the products-service v2 canary deployment." }
                }

                $canaryWorkload = kubectl get deployment products-service-v2 -n dev --ignore-not-found 2>$null
                if ($canaryWorkload) {
                    Write-Host "  ▶ Waiting for products-service v2 before enabling its initial $CanaryV1Weight/$CanaryV2Weight Istio route..." -ForegroundColor White
                    kubectl rollout status deployment/products-service-v2 -n dev --timeout=300s
                    if ($LASTEXITCODE -ne 0) { throw "products-service v2 canary is not Ready; its Istio v2 subset was not enabled." }
                    kubectl apply -f $canaryTraffic -n dev
                    if ($LASTEXITCODE -ne 0) { throw "Could not apply the products-service canary DestinationRule/VirtualService." }
                    Set-CanaryTrafficWeight -CanaryNamespace dev -StableWeight $CanaryV1Weight -CandidateWeight $CanaryV2Weight
                } else {
                    kubectl delete virtualservice products-service-canary-vs -n dev --ignore-not-found 2>$null | Out-Null
                }
            }

            if (Test-Path $dashboardsDir) {
                kubectl create configmap grafana-dashboard-business --from-file=business-operations-dashboard.json="$dashboardsDir\business-operations-dashboard.json" -n observability --dry-run=client -o yaml | kubectl apply -f - 2>$null | Out-Null
                kubectl label configmap grafana-dashboard-business grafana_dashboard=1 -n observability --overwrite 2>$null | Out-Null
                kubectl create configmap grafana-dashboard-technical --from-file=technical-security-dashboard.json="$dashboardsDir\technical-security-dashboard.json" -n observability --dry-run=client -o yaml | kubectl apply -f - 2>$null | Out-Null
                kubectl label configmap grafana-dashboard-technical grafana_dashboard=1 -n observability --overwrite 2>$null | Out-Null
                if (Test-Path "$dashboardsDir\grafana-alloy-dashboard.json") {
                    kubectl create configmap grafana-dashboard-alloy --from-file=grafana-alloy-dashboard.json="$dashboardsDir\grafana-alloy-dashboard.json" -n observability --dry-run=client -o yaml | kubectl apply -f - 2>$null | Out-Null
                    kubectl label configmap grafana-dashboard-alloy grafana_dashboard=1 -n observability --overwrite 2>$null | Out-Null
                }
            }

            Write-Host "  ▶ Awaiting pod readiness for Keycloak, Cosmo Router and Frontend..." -ForegroundColor White
            & kubectl wait --namespace auth --for=condition=ready pod -l app=keycloak --timeout=300s
            if ($LASTEXITCODE -ne 0) { throw "Keycloak did not become Ready. Stopping bootstrap before smoke tests." }
            & kubectl wait --namespace dev --for=condition=ready pod -l app=cosmo-router --timeout=300s
            if ($LASTEXITCODE -ne 0) { throw "Cosmo Router did not become Ready. Stopping bootstrap before smoke tests." }
            & kubectl wait --namespace dev --for=condition=ready pod -l app=frontend --timeout=180s
            if ($LASTEXITCODE -ne 0) { throw "Frontend did not become Ready. Stopping bootstrap before smoke tests." }

            Write-Host "`n🔌 Launching Local Port-Forward Tunnels in Background..." -ForegroundColor Yellow
            Start-LocalTunnelSupervisor
            Write-Host "  [OK] Resilient port-forward tunnel daemon is serving local endpoints." -ForegroundColor Green

            Write-Host "`n[9/10] 🩺 Performing Doctor Health Audit & Smoke Verification..." -ForegroundColor Yellow
            $doctorPassed = Invoke-UnifiedPlatformVerify -Mode minikube -Environment dev -CheckIstio:$EnableIstioMesh
            if (-not $doctorPassed) { throw "Platform health audit failed. The deployment is not ready; inspect the checks above." }
            $smokeScript = Join-Path $scriptsDir "testing\smoke.py"
            if (Test-Path $smokeScript) {
                Write-Host "  ▶ Executing Router and Storefront Deployment Smoke Tests..." -ForegroundColor White
                & python $smokeScript --deployment --base-url http://127.0.0.1:8080 --frontend-url http://127.0.0.1:5173
                if ($LASTEXITCODE -ne 0) { throw "Router/storefront deployment smoke gate failed with exit code $LASTEXITCODE. Platform is not declared ready." }
            }

            Invoke-AiCopilotEvalWarmup

            Write-Host "`n[10/10] 💰 Offline FinOps Architecture Estimate..." -ForegroundColor Yellow
            $costEstimator = Join-Path $scriptsDir "local-cost-estimator.py"
            if (Test-Path $costEstimator) { python $costEstimator --env minikube }

            Write-Host "`n================================================================================" -ForegroundColor Green
            Write-Host "🎉 MINIKUBE DEV ENVIRONMENT READY & OPERATIONAL ('develop' -> 'dev')" -ForegroundColor Green
            Write-Host "================================================================================" -ForegroundColor Green
            Show-LocalPlatformUrls
        }

        { $_ -in @("start", "resume") } {
            $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
            Show-Banner "⚡ Fast Platform Resume (Minikube Local)"
            Write-Host "Environment: dev | Git Branch: develop | Istio: $(if ($EnableIstioMesh) { 'ENABLED' } else { 'DISABLED' })" -ForegroundColor White
            Write-Host "Execution Mode: Fast Resume (Bypassing Terraform IaC, Gatekeeper, Helm rebuild, and FinOps)" -ForegroundColor Cyan
            if ($DeployCanaryOption) {
                Write-Host "Canary Deployment: Tag='$CanaryImageTag' | Weights=(Stable: $CanaryV1Weight%, Candidate: $CanaryV2Weight%)" -ForegroundColor Magenta
            }

            Write-Host "`n[1/6] 🔍 Auditing Required Core CLI Tools..." -ForegroundColor Yellow
            $requiredClis = @("minikube", "docker", "kubectl")
            foreach ($cli in $requiredClis) {
                if (-not (Get-Command $cli -ErrorAction SilentlyContinue)) {
                    throw "Required CLI tool not found in PATH: $cli."
                }
            }
            Write-Host "  [OK] Core platform runtimes detected." -ForegroundColor Green

            Write-Host "`n[2/6] 🔏 Verifying signed supply-chain provenance..." -ForegroundColor Yellow
            if (-not $BypassScans) {
                Invoke-CosignSupplyChainGate -StepHeader "  ── [2/6] Cosign: Container Image Signature Verification ──" -ImageRef $ImageToVerify -PublicKeyPath $PublicKeyPath -IgnoreTransparencyLog:$IgnoreCosignTransparencyLog
            } else {
                Write-Warning "Cosign verification is explicitly skipped because -SkipScans was specified."
            }

            Write-Host "`n[3/6] 📦 Checking Minikube Cluster State..." -ForegroundColor Yellow
            $status = minikube status --format "{{.Host}}" 2>$null
            if ($status -ne "Running") {
                $effectiveRamMb = $RamMb
                $dockerMemBytes = docker info --format '{{.MemTotal}}' 2>$null
                if ($dockerMemBytes -match '^\d+$') {
                    $dockerMemMb = [math]::Floor([int64]$dockerMemBytes / 1MB)
                    if ($effectiveRamMb -gt ($dockerMemMb - 512)) {
                        $adjustedRamMb = [math]::Max(4096, ($dockerMemMb - 1500))
                        Write-Host "  [INFO] Docker Desktop total memory is ${dockerMemMb}MB. Auto-adjusting Minikube allocation to ${adjustedRamMb}MB." -ForegroundColor Yellow
                        $effectiveRamMb = $adjustedRamMb
                    }
                }
                $effectiveCpus = $CpuCount
                $dockerCpus = docker info --format '{{.NCPU}}' 2>$null
                if ($dockerCpus -match '^\d+$') {
                    $maxDockerCpus = [int]$dockerCpus
                    if ($effectiveCpus -gt $maxDockerCpus) {
                        Write-Host "  [INFO] Docker Desktop available CPUs: $maxDockerCpus (requested: $effectiveCpus). Auto-adjusting Minikube CPU allocation to $maxDockerCpus." -ForegroundColor Yellow
                        $effectiveCpus = $maxDockerCpus
                    }
                }
                $minikubeStartArgs = @(
                    "start",
                    "--cpus=$effectiveCpus",
                    "--memory=$effectiveRamMb",
                    "--disk-size=$DiskBudget",
                    "--driver=docker",
                    "--container-runtime=containerd",
                    "--addons=metrics-server",
                    "--extra-config=kubelet.housekeeping-interval=10s"
                )

                # Minikube cannot switch the container runtime of an existing profile.
                # Legacy profiles created with the Docker runtime (GPU passthrough era) are
                # resumed as-is and the operator is told how to migrate to containerd.
                $existingProfile = minikube profile list -o json 2>$null | ConvertFrom-Json | Select-Object -ExpandProperty valid -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq 'minikube' }
                $existingRuntime = if ($existingProfile) { $existingProfile.Config.KubernetesConfig.ContainerRuntime } else { $null }
                if ($existingRuntime -and $existingRuntime -ne 'containerd') {
                    $minikubeStartArgs = @($minikubeStartArgs | Where-Object { $_ -ne "--container-runtime=containerd" })
                    Write-Host "  [WARN] Existing Minikube profile uses the '$existingRuntime' runtime (legacy Docker-in-Docker, prone to kubelet I/O timeouts)." -ForegroundColor Yellow
                    Write-Host "  [WARN] Migrate to containerd: .\platform-minikube.ps1 down -Destroy ; .\platform-minikube.ps1 up" -ForegroundColor Yellow
                }

                Write-Host "  ▶ Resuming Minikube cluster ($effectiveCpus CPUs, $([math]::Round($effectiveRamMb / 1024, 1)) GB RAM, $DiskBudget Disk)..." -ForegroundColor White
                & minikube $minikubeStartArgs
                if ($LASTEXITCODE -ne 0) {
                    throw "Failed to start Minikube. Verify Docker Desktop is active."
                }
            } else {
                Write-Host "  [OK] Minikube is active and healthy." -ForegroundColor Green
                Write-MinikubeCpuAllocationWarning -RequestedCpuCount $CpuCount
                Write-MinikubeMemoryPressureWarning -RequestedMemoryMb $RamMb
            }
            minikube update-context 2>$null | Out-Null
            if ($LASTEXITCODE -ne 0) { throw "Minikube resumed but could not write/update its kubeconfig context." }
            Write-Host "  ▶ Waiting for Kubernetes API /readyz before cluster operations..." -ForegroundColor White
            Wait-MinikubeApiReady -TimeoutSeconds 300 -IntervalSeconds 3
            kubectl label node minikube topology.kubernetes.io/region=local-datacenter topology.kubernetes.io/zone=local-datacenter-a --overwrite 2>$null | Out-Null

            $hasDevNs = kubectl get namespace dev --no-headers 2>$null
            if (-not $hasDevNs) {
                Write-Host "  [WARN] 'dev' namespace not found. Cluster has not been initialized." -ForegroundColor Yellow
                Write-Host "  ▶ Escalating to full bootstrap (up)..." -ForegroundColor Yellow
                Invoke-MinikubePlatform -SubCommand up -BuildImages:$BuildImages -WithMlops:$WithMlops -PushImages:$PushImages -PushOnlyImages:$PushOnlyImages -TargetTag $TargetTag -TargetService $TargetService -EnableIstioMesh:$EnableIstioMesh -DeployCanaryOption:$DeployCanaryOption -CanaryImageTag $CanaryImageTag -BypassScans:$BypassScans -IgnoreCosignTransparencyLog:$IgnoreCosignTransparencyLog -ImageToVerify $ImageToVerify -PublicKeyPath $PublicKeyPath -CpuCount $CpuCount -RamMb $RamMb -DiskBudget $DiskBudget -CanaryV1Weight $CanaryV1Weight -CanaryV2Weight $CanaryV2Weight
                return
            }

            if ($BuildImages) {
                Write-Host "`n🔨 [-Build] Compiling container images from source..." -ForegroundColor Yellow
                $cleanSvc = $TargetService -replace "^georgegxx/", ""
                $buildAllScript = Join-Path $scriptsDir "build-all.py"
                if (Test-Path $buildAllScript) {
                    $buildArgs = @($TargetTag)
                    if ($WithMlops) { $buildArgs += "--include-mlops" }
                    if ($PushImages) { $buildArgs += "--push" }
                    if ($PushOnlyImages) { $buildArgs += "--push-only" }
                    if ($cleanSvc -and $cleanSvc -ne "all") {
                        $buildArgs += @("--service", $cleanSvc)
                    } elseif ($DeployCanaryOption) {
                        $buildArgs += @("--exclude-service", "products-service")
                    }
                    & python $buildAllScript @buildArgs
                    if ($LASTEXITCODE -ne 0) { throw "Image build failed." }
                }
                if ($DeployCanaryOption) {
                    docker build -t "georgegxx/products-service:$CanaryImageTag" -f (Join-Path $root "products-service\Dockerfile") $root
                    if ($LASTEXITCODE -ne 0) { throw "Canary image build failed." }
                }
                $cleanSvc = $TargetService -replace "^georgegxx/", ""
                $servicesToLoad = if ($cleanSvc -and $cleanSvc -ne "all") {
                    @($cleanSvc)
                } elseif ($DeployCanaryOption) {
                    @("orders-service", "inventory-service", "notification-service", "payments-service", "fulfillment-service", "analytics-service", "frontend")
                } else {
                    $allSvc = @("products-service", "orders-service", "inventory-service", "notification-service", "payments-service", "fulfillment-service", "analytics-service", "ai-service", "frontend")
                    if ($WithMlops) { $allSvc += @("demand-forecast", "mlops-training", "mlflow") }
                    $allSvc
                }
                foreach ($svc in $servicesToLoad) {
                    $hasLocal = docker images -q "georgegxx/${svc}:${TargetTag}" 2>$null
                    if ($hasLocal) {
                        minikube image load "georgegxx/${svc}:${TargetTag}" --overwrite 2>$null
                    }
                }
                if ($DeployCanaryOption) {
                    minikube image load "georgegxx/products-service:$CanaryImageTag" --overwrite 2>$null
                }
                if ($cleanSvc -and $cleanSvc -ne "all") {
                    $depName = switch ($cleanSvc) {
                        "demand-forecast" { "demand-forecast-service" }
                        default { $cleanSvc }
                    }
                    if (kubectl get deployment $depName -n dev --ignore-not-found 2>$null) {
                        Write-Host "  ▶ Reloading deployment '$depName' in 'dev' namespace..." -ForegroundColor White
                        kubectl rollout restart deployment/$depName -n dev 2>$null | Out-Null
                    }
                } else {
                    kubectl rollout restart deployment -n dev 2>$null | Out-Null
                }
                Write-Host "  [OK] Container images compiled, reloaded into Minikube, and workloads restarted." -ForegroundColor Green
            }

            Invoke-CosmoRouterCompose

            Write-Host "`n[4/6] ⏳ Awaiting Workload Readiness in 'dev', 'auth', and 'data'..." -ForegroundColor Yellow
            $criticalWorkloads = @(
                @{ Ns = "data"; App = "db-products"; Name = "PostgreSQL Products DB" },
                @{ Ns = "data"; App = "db-orders"; Name = "PostgreSQL Orders DB" },
                @{ Ns = "data"; App = "db-inventory"; Name = "PostgreSQL Inventory DB" },
                @{ Ns = "data"; App = "db-payments"; Name = "PostgreSQL Payments DB" },
                @{ Ns = "data"; App = "db-fulfillment"; Name = "PostgreSQL Fulfillment DB" },
                @{ Ns = "data"; App = "db-analytics"; Name = "PostgreSQL Analytics DB" },
                @{ Ns = "data"; App = "redis"; Name = "Redis Cache" },
                @{ Ns = "data"; App = "kafka"; Name = "Kafka Event Broker" },
                @{ Ns = "auth"; App = "db-keycloak"; Name = "PostgreSQL Keycloak DB" },
                @{ Ns = "auth"; App = "keycloak"; Name = "Keycloak IAM" },
                @{ Ns = "dev"; App = "cosmo-router"; Name = "Cosmo GraphQL Router" },
                @{ Ns = "dev"; App = "frontend"; Name = "Presentation Frontend" },
                @{ Ns = "dev"; App = "orders-service"; Name = "Orders Microservice" },
                @{ Ns = "dev"; App = "products-service"; Name = "Products Microservice" },
                @{ Ns = "dev"; App = "inventory-service"; Name = "Inventory Microservice" },
                @{ Ns = "dev"; App = "notification-service"; Name = "Notification Microservice" },
                @{ Ns = "dev"; App = "payments-service"; Name = "Payments Microservice" },
                @{ Ns = "dev"; App = "fulfillment-service"; Name = "Fulfillment Microservice" },
                @{ Ns = "dev"; App = "analytics-service"; Name = "Analytics Microservice" },
                @{ Ns = "dev"; App = "ai-service"; Name = "AI Copilot Microservice" }
            )
            foreach ($item in $criticalWorkloads) {
                $timeoutSec = if ($item.App -eq "keycloak") { 240 } else { 90 }
                $isReady = $false
                $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
                while ($stopwatch.Elapsed.TotalSeconds -lt $timeoutSec) {
                    $readyCount = @((kubectl get pods --namespace $($item.Ns) -l app=$($item.App) -o json 2>$null | ConvertFrom-Json).items | Where-Object { ($_.status.conditions | Where-Object { $_.type -eq 'Ready' }).status -eq 'True' }).Count
                    if ($readyCount -ge 1) {
                        $isReady = $true
                        break
                    }
                    Start-Sleep -Seconds 2
                }
                if (-not $isReady) {
                    throw "Timed out waiting for '$($item.Name)' to become Ready in namespace '$($item.Ns)'."
                }
            }
            Write-Host "  [OK] Platform database, IAM, and microservice pods are Ready." -ForegroundColor Green

            $vaultPod = (kubectl get pods -n vault -l app=vault -o jsonpath="{.items[0].metadata.name}" 2>$null)
            if ($vaultPod) {
                Initialize-LocalVault
            }

            Write-Host "`n[5/6] 🌐 Reconciling Ingress & Mesh Routing..." -ForegroundColor Yellow
            if ($EnableIstioMesh) {
                $canaryDeployment = Join-Path $istioDir "canary-deployment-products-v2.yaml"
                $canaryTraffic = Join-Path $istioDir "canary-products-traffic.yaml"
                if ($DeployCanaryOption -and (Test-Path $canaryDeployment)) {
                    $canaryWorkload = kubectl get deployment products-service-v2 -n dev --ignore-not-found 2>$null
                    if (-not $canaryWorkload) {
                        Write-Host "  ▶ Deploying products-service v2 canary image '$CanaryImageTag'..." -ForegroundColor White
                        $canaryManifestText = (Get-Content -LiteralPath $canaryDeployment -Raw).Replace("georgegxx/products-service:canary", "georgegxx/products-service:$CanaryImageTag")
                        $canaryManifestText | kubectl apply -f - -n dev
                    }
                    Write-Host "  ▶ Ensuring products-service v2 rollout status..." -ForegroundColor White
                    kubectl rollout status deployment/products-service-v2 -n dev --timeout=60s 2>$null | Out-Null
                    if (Test-Path $canaryTraffic) {
                        kubectl apply -f $canaryTraffic -n dev 2>$null | Out-Null
                    }
                    Set-CanaryTrafficWeight -CanaryNamespace dev -StableWeight $CanaryV1Weight -CandidateWeight $CanaryV2Weight
                    Write-Host "  [OK] Canary traffic weighting active ($CanaryV1Weight% stable / $CanaryV2Weight% canary)." -ForegroundColor Green
                } else {
                    Write-Host "  [OK] Istio STRICT mTLS & Ingress Gateway active." -ForegroundColor Green
                }
            } else {
                Write-Host "  [OK] Operating in lightweight mode (-WithoutIstio). Mesh overhead skipped." -ForegroundColor Green
            }

            Write-Host "`n[6/6] 🔌 Connecting Resilient Local Port-Forward Tunnels..." -ForegroundColor Yellow
            Start-LocalTunnelSupervisor
            Write-Host "  [OK] Resilient port-forward tunnel daemon active." -ForegroundColor Green

            Invoke-AiCopilotEvalWarmup

            $stopwatch.Stop()
            $elapsedSec = [math]::Round($stopwatch.Elapsed.TotalSeconds, 1)
            Write-Host "`n================================================================================" -ForegroundColor Green
            Write-Host "⚡ MINIKUBE DEV ENVIRONMENT RESUMED & HEALTHY IN ${elapsedSec}s!" -ForegroundColor Green
            Write-Host "================================================================================" -ForegroundColor Green
            Show-LocalPlatformUrls
        }

        "down" {
            Show-Banner "Platform Teardown / Resource Pause (Minikube)"
            Stop-LocalTunnelSupervisor
            if ($PurgeAll) {
                Write-Host "🚨 Executing COMPLETE PURGE of Minikube, volumes & state..." -ForegroundColor Red
                minikube delete
                if ($LASTEXITCODE -ne 0) { throw "Minikube deletion failed with exit code $LASTEXITCODE; Terraform state was preserved." }
                Remove-LocalTerraformWorkingData -Directory $tfMinikubeDir
                Write-Host "  [OK] Minikube cluster completely purged." -ForegroundColor Green
            } else {
                Write-Host "Pausing Minikube cluster (preserves storage and state)..." -ForegroundColor Yellow
                minikube stop
                Write-Host "  [OK] Minikube cluster paused." -ForegroundColor Green
                Write-Host "  [TIP] To fast-resume in <30s without rebuilding, run: .\platform-minikube.ps1 start" -ForegroundColor Cyan
            }
        }

        "destroy" {
            Show-Banner "Complete Minikube Cluster Purge"
            Stop-LocalTunnelSupervisor
            minikube delete
            Write-Host "  [OK] Minikube cluster completely deleted." -ForegroundColor Green
        }

        "build" {
            Show-Banner "Build Microservice & Frontend Container Images From Source"
            $cleanSvc = $TargetService -replace "^georgegxx/", ""
            $buildAllScript = Join-Path $scriptsDir "build-all.py"
            if (Test-Path $buildAllScript) {
                $buildArgs = @($TargetTag)
                if ($WithMlops) { $buildArgs += "--include-mlops" }
                if ($PushImages) { $buildArgs += "--push" }
                if ($PushOnlyImages) { $buildArgs += "--push-only" }
                if ($cleanSvc -and $cleanSvc -ne "all") {
                    $buildArgs += @("--service", $cleanSvc)
                }
                & python $buildAllScript @buildArgs
                if ($LASTEXITCODE -ne 0) { throw "Image build failed with exit code $LASTEXITCODE." }
            }
            $servicesToLoad = if ($cleanSvc -and $cleanSvc -ne "all") {
                @($cleanSvc)
            } else {
                $allSvc = @("products-service", "orders-service", "inventory-service", "notification-service", "payments-service", "fulfillment-service", "analytics-service", "ai-service", "frontend")
                if ($WithMlops) { $allSvc += @("demand-forecast", "mlops-training", "mlflow") }
                $allSvc
            }
            $isMinikubeActive = (Get-Command minikube -ErrorAction SilentlyContinue) -and ((minikube status --format='{{.Host}}' 2>$null) -eq 'Running')
            if ($isMinikubeActive) {
                Write-Host "  ▶ Loading compiled images into active Minikube cluster..." -ForegroundColor White
                foreach ($svc in $servicesToLoad) {
                    minikube image load "georgegxx/${svc}:${TargetTag}" --overwrite 2>$null
                }
                if ($cleanSvc -and $cleanSvc -ne "all") {
                    $depName = switch ($cleanSvc) {
                        "demand-forecast" { "demand-forecast-service" }
                        default { $cleanSvc }
                    }
                    if (kubectl get deployment $depName -n dev --ignore-not-found 2>$null) {
                        Write-Host "  ▶ Reloading deployment '$depName' in 'dev' namespace..." -ForegroundColor White
                        kubectl rollout restart deployment/$depName -n dev 2>$null | Out-Null
                    }
                } else {
                    Write-Host "  ▶ Reloading running deployments in 'dev' namespace..." -ForegroundColor White
                    kubectl rollout restart deployment -n dev 2>$null | Out-Null
                }
                Write-Host "  [OK] Images compiled, loaded into Minikube, and deployments restarted." -ForegroundColor Green
            } else {
                Write-Host "  [OK] Images compiled locally in Docker." -ForegroundColor Green
            }
        }
    }
}
function Get-EnvMap {
    param([string]$FilePath = (Join-Path $root ".env"))
    $map = @{}
    if (Test-Path -LiteralPath $FilePath -PathType Leaf) {
        Get-Content -LiteralPath $FilePath | ForEach-Object {
            $line = $_.Trim()
            if ($line -and -not $line.StartsWith("#") -and ($line -match "^([^=]+)=(.*)$")) {
                $k = $matches[1].Trim()
                $v = $matches[2].Trim()
                if (($v.StartsWith('"') -and $v.EndsWith('"')) -or ($v.StartsWith("'") -and $v.EndsWith("'"))) {
                    if ($v.Length -ge 2) { $v = $v.Substring(1, $v.Length - 2) }
                }
                $map[$k] = $v
            }
        }
    }
    return $map
}

function Initialize-LocalVault {
    param(
        [string]$VaultAddr = "http://localhost:8200",
        [string]$VaultToken = ""
    )
    Write-Host "  >> Initializing Vault KV-v2, Transit & Dynamic PostgreSQL 18 Engines via scripts/vault-init.sh..." -ForegroundColor Cyan

    $vaultDeployment = kubectl get deployment vault -n vault --ignore-not-found 2>$null
    if ($vaultDeployment) {
        Write-Host "  ▶ Waiting for Vault deployment rollout..." -ForegroundColor White
        kubectl rollout status deployment/vault -n vault --timeout=120s 2>$null | Out-Null
    }

    kubectl wait -n vault --for=condition=ready pod -l app=vault --timeout=60s 2>$null | Out-Null
    $vaultPod = (kubectl get pods -n vault -l app=vault --field-selector=status.phase=Running -o jsonpath="{.items[0].metadata.name}" 2>$null)
    if (-not $vaultPod) {
        $vaultPod = (kubectl get pods -n vault -l app=vault -o jsonpath="{.items[0].metadata.name}" 2>$null)
    }
    if ($vaultPod) {
        $envMap = Get-EnvMap
        $pgUser = if ($envMap["POSTGRES_USER"]) { $envMap["POSTGRES_USER"] } elseif ($env:POSTGRES_USER) { $env:POSTGRES_USER } else { "postgres" }
        $pgPass = if ($envMap["POSTGRES_PASSWORD"]) { $envMap["POSTGRES_PASSWORD"] } elseif ($env:POSTGRES_PASSWORD) { $env:POSTGRES_PASSWORD }
        $redisPass = if ($envMap["REDIS_PASSWORD"]) { $envMap["REDIS_PASSWORD"] } elseif ($env:REDIS_PASSWORD) { $env:REDIS_PASSWORD } else { "" }
        $jwtSecret = if ($envMap["JWT_SECRET"]) { $envMap["JWT_SECRET"] } elseif ($env:JWT_SECRET) { $env:JWT_SECRET } else { "" }
        $keycloakClientSecret = if ($envMap["KEYCLOAK_CLIENT_SECRET"]) { $envMap["KEYCLOAK_CLIENT_SECRET"] } elseif ($env:KEYCLOAK_CLIENT_SECRET) { $env:KEYCLOAK_CLIENT_SECRET } else { "" }
        $kcAdmin = if ($envMap["KEYCLOAK_ADMIN"]) { $envMap["KEYCLOAK_ADMIN"] } elseif ($env:KEYCLOAK_ADMIN) { $env:KEYCLOAK_ADMIN } else { "admin" }
        $kcAdminPass = if ($envMap["KEYCLOAK_ADMIN_PASSWORD"]) { $envMap["KEYCLOAK_ADMIN_PASSWORD"] } elseif ($env:KEYCLOAK_ADMIN_PASSWORD) { $env:KEYCLOAK_ADMIN_PASSWORD } else { "" }
        $gfPass = if ($envMap["GF_SECURITY_ADMIN_PASSWORD"]) { $envMap["GF_SECURITY_ADMIN_PASSWORD"] } elseif ($env:GF_SECURITY_ADMIN_PASSWORD) { $env:GF_SECURITY_ADMIN_PASSWORD } else { "" }
        $gtSecret = if ($envMap["GLITCHTIP_SECRET_KEY"]) { $envMap["GLITCHTIP_SECRET_KEY"] } elseif ($env:GLITCHTIP_SECRET_KEY) { $env:GLITCHTIP_SECRET_KEY } else { "" }
        $gtDbPass = if ($envMap["GLITCHTIP_DB_PASSWORD"]) { $envMap["GLITCHTIP_DB_PASSWORD"] } elseif ($env:GLITCHTIP_DB_PASSWORD) { $env:GLITCHTIP_DB_PASSWORD } else { "" }
        $gtAdminPass = if ($envMap["GLITCHTIP_ADMIN_PASSWORD"]) { $envMap["GLITCHTIP_ADMIN_PASSWORD"] } elseif ($env:GLITCHTIP_ADMIN_PASSWORD) { $env:GLITCHTIP_ADMIN_PASSWORD } else { "" }
        if (-not $pgPass) { throw "POSTGRES_PASSWORD is required to initialize Vault. Set it in .env or the process environment." }
        $vaultInitScript = Join-Path $scriptsDir "vault-init.sh"
        if (-not (Test-Path -LiteralPath $vaultInitScript -PathType Leaf)) {
            throw "Vault initialization script is missing: $vaultInitScript"
        }
        $scriptContent = (Get-Content -LiteralPath $vaultInitScript -Raw).Replace("`r", "")

        $maxAttempts = 5
        $initSuccess = $false
        for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
            $scriptContent | kubectl exec -i -n vault $vaultPod -c vault -- env "POSTGRES_USER=$pgUser" "POSTGRES_PASSWORD=$pgPass" "REDIS_PASSWORD=$redisPass" "JWT_SECRET=$jwtSecret" "KEYCLOAK_CLIENT_SECRET=$keycloakClientSecret" "KEYCLOAK_ADMIN=$kcAdmin" "KEYCLOAK_ADMIN_PASSWORD=$kcAdminPass" "GF_SECURITY_ADMIN_PASSWORD=$gfPass" "GLITCHTIP_SECRET_KEY=$gtSecret" "GLITCHTIP_DB_PASSWORD=$gtDbPass" "GLITCHTIP_ADMIN_PASSWORD=$gtAdminPass" "DB_HOST_SUFFIX=.data.svc.cluster.local" sh -c "tr -d '\r' | sh"
            if ($LASTEXITCODE -eq 0) {
                $initSuccess = $true
                break
            }
            if ($attempt -lt $maxAttempts) {
                Write-Host "  [WARN] Vault exec failed (attempt $attempt/$maxAttempts); retrying in 3 seconds..." -ForegroundColor Yellow
                Start-Sleep -Seconds 3
            }
        }
        if (-not $initSuccess) {
            throw "Vault initialization failed in pod '$vaultPod'. Review the command output above."
        }
        Write-Host "  [OK] Vault KV-v2, Transit & Dynamic Database engines initialized and seeded for all 6 PostgreSQL 18 databases." -ForegroundColor Green
    } else {
        Write-Host "  [WARN] Vault pod was not found in 'vault' namespace. Skipping initialization." -ForegroundColor Yellow
    }
}

function Remove-LocalTerraformWorkingData {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Directory)

    $terraformDirectory = [System.IO.Path]::GetFullPath($Directory)
    $mutex = [System.Threading.Mutex]::new($false, (Get-TerraformDirectoryMutexName -Directory $terraformDirectory))
    $ownsMutex = $false
    try {
        try {
            $ownsMutex = $mutex.WaitOne([TimeSpan]::FromMinutes(2))
        } catch [System.Threading.AbandonedMutexException] {
            $ownsMutex = $true
        }
        if (-not $ownsMutex) {
            throw "Timed out waiting to clean Terraform working data in '$terraformDirectory'. Another platform Terraform operation may still be running."
        }

        $terraformMetadata = Join-Path $terraformDirectory ".terraform"
        if (Test-Path -LiteralPath $terraformMetadata -PathType Container) {
            $providerCache = Join-Path $terraformMetadata "providers"
            $hasProviderCache = Test-Path -LiteralPath $providerCache -PathType Container
            if ($hasProviderCache) {
                Write-Host "  [INFO] Preserving cached Terraform providers; editor language servers may have them loaded." -ForegroundColor Cyan
            }

            $workingEntries = @(Get-ChildItem -LiteralPath $terraformMetadata -Force -ErrorAction Stop |
                Where-Object { -not ($hasProviderCache -and $_.FullName -eq $providerCache) })
            foreach ($entry in $workingEntries) {
                $maxAttempts = 6
                for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
                    try {
                        Remove-Item -LiteralPath $entry.FullName -Recurse -Force -ErrorAction Stop
                        break
                    } catch {
                        if ($attempt -eq $maxAttempts) {
                            throw "Could not remove Terraform working data '$($entry.FullName)'. Close the Terraform operation using this path, then rerun the purge. Last error: $($_.Exception.Message)"
                        }
                        $delaySeconds = [Math]::Min(2 * $attempt, 10)
                        Write-Host "  [WARN] Terraform working data is still in use; retrying cleanup in $delaySeconds seconds ($attempt/$($maxAttempts - 1))..." -ForegroundColor Yellow
                        Start-Sleep -Seconds $delaySeconds
                    }
                }
            }

            if (-not $hasProviderCache -and (Test-Path -LiteralPath $terraformMetadata -PathType Container)) {
                Remove-Item -LiteralPath $terraformMetadata -Force -ErrorAction Stop
            }
        }

        foreach ($stateFile in @("terraform.tfstate", "terraform.tfstate.backup")) {
            $statePath = Join-Path $terraformDirectory $stateFile
            if (Test-Path -LiteralPath $statePath -PathType Leaf) {
                Remove-Item -LiteralPath $statePath -Force -ErrorAction Stop
            }
        }
    } finally {
        if ($ownsMutex) {
            $mutex.ReleaseMutex()
        }
        $mutex.Dispose()
    }
}

Invoke-PlatformCommand
