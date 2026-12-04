# Local verification for FinSim contributors.
#
# Runs local checks that overlap with CI:
#   1. Spotless formatting check (.\gradlew.bat spotlessCheck)
#   2. Gradle tests (.\gradlew.bat test)
#   3. DCO sign-off for every commit in the selected range
#   4. Spectral OpenAPI lint when npx is available
#   5. Web Simulation Cockpit checks (web/: typecheck, Vitest, Vite build) when npm is available
#
# Usage (from anywhere inside the repository):
#   .\scripts\verify.ps1
#
# The script stops at the first failing check and exits with code 1.
# Gradle and npm output are shown as-is so failures can be investigated directly.

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Always run from the repository root, wherever the script is invoked from.
$RepoRoot = Split-Path -Parent $PSScriptRoot
Set-Location $RepoRoot

function Get-DcoBaseCandidate {
    param([Parameter(Mandatory = $true)][string]$Ref)

    $null = & git rev-parse --verify --quiet "${Ref}^{commit}" 2>$null
    $gitExitCode = $LASTEXITCODE
    if ($gitExitCode -ne 0) { return $null }

    $null = & git merge-base $Ref HEAD 2>$null
    $gitExitCode = $LASTEXITCODE
    if ($gitExitCode -ne 0) { return $null }

    return [pscustomobject]@{ Ref = $Ref }
}

Write-Host "== [1/5] Formatting check (.\gradlew.bat spotlessCheck) =="
& .\gradlew.bat spotlessCheck
if ($LASTEXITCODE -ne 0) {
    Write-Host "Formatting check failed." -ForegroundColor Red
    Write-Host "Run .\gradlew.bat spotlessApply to fix formatting issues." -ForegroundColor Red
    exit 1
}
Write-Host "Formatting check passed."

Write-Host "== [2/5] Tests (.\gradlew.bat test) =="
& .\gradlew.bat test
if ($LASTEXITCODE -ne 0) {
    Write-Host "Tests failed." -ForegroundColor Red
    Write-Host "Inspect the Gradle test output above to find the failing test." -ForegroundColor Red
    exit 1
}
Write-Host "Tests passed."

$explicitBase = -not [string]::IsNullOrWhiteSpace($env:FINSIM_BASE_REF)
if ($explicitBase) {
    $baseCandidates = @($env:FINSIM_BASE_REF)
} elseif (-not [string]::IsNullOrWhiteSpace($env:GITHUB_BASE_REF)) {
    $branch = $env:GITHUB_BASE_REF
    $baseCandidates = @("upstream/$branch", "origin/$branch", $branch)
} else {
    $baseCandidates = @('upstream/main', 'origin/main', 'main')
}

$baseRef = $null
foreach ($candidate in $baseCandidates) {
    $candidateResult = Get-DcoBaseCandidate -Ref $candidate
    if ($null -ne $candidateResult) {
        $baseRef = $candidateResult.Ref
        break
    }

    if ($explicitBase) {
        $resolvedCommit = & git rev-parse --verify --quiet "${candidate}^{commit}" 2>$null
        $gitExitCode = $LASTEXITCODE
        if ($gitExitCode -ne 0) {
            Write-Host "FINSIM_BASE_REF '$candidate' does not resolve to a commit." -ForegroundColor Red
            exit 1
        }

        $null = & git merge-base $candidate HEAD 2>$null
        $gitExitCode = $LASTEXITCODE
        if ($gitExitCode -ne 0) {
            Write-Host "FINSIM_BASE_REF '$candidate' has no valid comparison range with HEAD." -ForegroundColor Red
            exit 1
        }

        Write-Host "Could not enumerate commits in FINSIM_BASE_REF '$candidate'..HEAD." -ForegroundColor Red
        exit 1
    }
}

$shallowState = & git rev-parse --is-shallow-repository 2>$null
$gitExitCode = $LASTEXITCODE
if ($gitExitCode -ne 0) {
    Write-Host "Could not determine whether this repository is shallow; DCO check cannot continue." -ForegroundColor Red
    exit 1
}
if ($shallowState -eq 'true') {
    Write-Warning "This is a shallow clone; DCO coverage is limited to locally fetched history."
}

if ($null -eq $baseRef) {
    Write-Warning "No usable base ref found; checking all commits reachable from HEAD."
    Write-Warning "Set FINSIM_BASE_REF to the pull request base to check a branch range."

    $commits = @(& git rev-list --topo-order --reverse HEAD 2>$null)
    $gitExitCode = $LASTEXITCODE
    if ($gitExitCode -ne 0) {
        Write-Host "Could not enumerate commits reachable from HEAD; DCO check cannot continue." -ForegroundColor Red
        exit 1
    }
} else {
    Write-Host "Checking every commit in $baseRef..HEAD (including merge commits)."
    $commits = @(& git rev-list --topo-order --reverse "$baseRef..HEAD" 2>$null)
    $gitExitCode = $LASTEXITCODE
    if ($gitExitCode -ne 0) {
        Write-Host "Could not enumerate commits in $baseRef..HEAD; DCO check cannot continue." -ForegroundColor Red
        exit 1
    }
}

$missing = 0
$checked = 0
foreach ($sha in $commits) {
    if ([string]::IsNullOrWhiteSpace($sha)) { continue }
    $checked++

    $message = & git log -1 --format=%B $sha 2>$null
    $gitExitCode = $LASTEXITCODE
    if ($gitExitCode -ne 0) {
        Write-Host "Could not read commit $sha; DCO check cannot continue." -ForegroundColor Red
        exit 1
    }

    if (-not ($message | Select-String -Pattern '^Signed-off-by: ' -Quiet)) {
        Write-Host "Commit $sha is missing a Signed-off-by line (use git commit -s)." -ForegroundColor Red
        $missing = 1
    }
}
if ($checked -eq 0) {
    Write-Host "No commits in the selected DCO range."
}
if ($missing -ne 0) {
    Write-Host "Correct missing sign-offs before continuing." -ForegroundColor Red
    exit 1
}
Write-Host "DCO sign-off check passed for $checked commit(s)."

Write-Host "== [4/5] Spectral OpenAPI lint =="
$npxCommand = Get-Command npx.cmd -ErrorAction SilentlyContinue
if (-not $npxCommand) {
    $npxCommand = Get-Command npx -ErrorAction SilentlyContinue
}
if ($npxCommand) {
    & $npxCommand.Source --yes '@stoplight/spectral-cli@6' lint --ruleset .spectral.yaml contract/finsim-v1.openapi.yaml
    $npxExitCode = $LASTEXITCODE
    if ($npxExitCode -ne 0) {
        Write-Host "Spectral lint failed." -ForegroundColor Red
        exit 1
    }
    Write-Host "Spectral lint passed."
} else {
    Write-Warning "Skipping Spectral lint: npx is not installed (install Node.js/npm to run it locally)."
}

Write-Host "== [5/5] Web Cockpit checks (web/) =="
$npmCmd = Get-Command npm.cmd -ErrorAction SilentlyContinue
if (-not $npmCmd) {
    $npmCmd = Get-Command npm -ErrorAction SilentlyContinue
}
if (-not $npmCmd) {
    Write-Host "Skipping web/ checks: npm is not installed (install Node.js 22+ to run Cockpit checks locally)." -ForegroundColor Yellow
} elseif (Test-Path (Join-Path $RepoRoot "web\package.json")) {
    Push-Location (Join-Path $RepoRoot "web")
    try {
        if (-not (Test-Path "node_modules")) {
            & $npmCmd.Source ci
            if ($LASTEXITCODE -ne 0) { exit 1 }
        }
        & $npmCmd.Source run typecheck
        if ($LASTEXITCODE -ne 0) { exit 1 }
        & $npmCmd.Source run test
        if ($LASTEXITCODE -ne 0) { exit 1 }
        & $npmCmd.Source run build
        if ($LASTEXITCODE -ne 0) { exit 1 }
    } finally {
        Pop-Location
    }
    Write-Host "Web Cockpit checks passed."
}

Write-Host "All local verification checks passed."
