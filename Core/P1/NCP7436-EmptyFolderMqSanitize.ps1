#Requires -Version 5.1
<#
.SYNOPSIS
  P1 / NCP-7436: Empty folder sanitization survives MQ worker materialization (sanitizecrosscluster).

.DESCRIPTION
  Regression for [NCP-7436](https://resec.atlassian.net/browse/NCP-7436):
    - Portal enqueues an empty folder (HashInfo.EmptyDir), then the MQ worker leg materializes input.
    - Unpatched Core fails with OutcomeFailGlobalInternalError / "failed to materialize input file for MQ work context".
    - Patched Core passes and creates the destination folder on Local::.

  Uses DEBUG sanitizecrosscluster (crossClusterMode=inprocess) — same worker path as Scan Agent + MQ in QA.

.PARAMETER CrossClusterMode
  inprocess (default) or rabbit.

.EXAMPLE
  .\NCP7436-EmptyFolderMqSanitize.ps1

.NOTES
  Exit 0 = passed; exit 1 = failed. Requires Core build with empty-directory sanitizecrosscluster support.
#>
[CmdletBinding()]
param(
    [string] $CoreDebugHookUrl = '',
    [string] $WorkRoot = '',
    [string] $LabPolicyName = 'NCP7436-empty-folder-local-lab',
    [string] $CrossClusterMode = 'inprocess',
    [int] $PolicyId = 0,
    [int] $DeploymentId = 0,
    [int] $SanitizeTimeoutSec = 300,
    [switch] $SkipPolicyStack,
    [switch] $SkipPolicyImport
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-LabTestDeployRequirements {
    Import-LabDeploySuiteDefaultsFromScriptRoot -ScriptRoot $PSScriptRoot
    return Get-CoreDeployRequirements
}

$labTestsRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
. (Join-Path $labTestsRoot 'Common\LabConfig.ps1')

$commonRoot = Join-Path (Split-Path $PSScriptRoot -Parent) 'Common'
$script:CoreE2eReportScript = Join-Path $commonRoot 'Report-CoreE2eTestPlatformResult.ps1'
. $script:CoreE2eReportScript
. (Join-Path $commonRoot 'CoreE2eDebugHook.ps1')
. (Join-Path $commonRoot 'CoreE2eTestLifecycle.ps1')
. (Join-Path $commonRoot 'CoreE2eNcp7436Policy.ps1')

$script:TestId = 'NCP7436'
$script:TestTitle = 'Empty folder MQ sanitize (NCP-7436 P1)'
$script:ScenarioPassed = $false
$script:ScenarioFailureMessage = $null
$script:PolicyStackPushed = $false
$hookUrl = $null
$workRoot = $null

Initialize-CoreE2eScenarioState -TestId $script:TestId

function Write-TestStep {
    param([string] $Message)
    Write-Host "[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] [STEP] $Message"
}

function Assert-Ncp7436SanitizeResult {
    param(
        [Parameter(Mandatory)]
        $Result,
        [Parameter(Mandatory)]
        [string] $DestFolder
    )

    $outcome = [string]$Result.outcome
    $details = [string]$Result.outcomeDetails
    if ($outcome -eq 'OutcomeFailGlobalInternalError') {
        throw "Empty folder sanitize failed with GlobalInternalError. Details: $details"
    }

    if ($details -match 'materialize input file for MQ work context') {
        throw "MQ worker materialization regression: $details"
    }

    $failOutcomes = @(
        'OutcomeFailGlobalInternalError',
        'OutcomeFailTooManyRetries',
        'OutcomeFail'
    )
    if ($failOutcomes -contains $outcome) {
        throw "Unexpected outcome '$outcome'. Details: $details"
    }

    if (-not (Test-Path -LiteralPath $DestFolder -PathType Container)) {
        throw "Destination empty folder was not created: $DestFolder"
    }

    Write-TestStep "OK empty-folder crossCluster outcome=$outcome dest=$DestFolder"
}

try {
    $hookUrl = Get-CoreE2eDebugHookUrl -Override $CoreDebugHookUrl
    Write-TestStep "Hook: $hookUrl"

    if ([string]::IsNullOrWhiteSpace($WorkRoot)) {
        $WorkRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('CoreE2e-NCP7436-' + [Guid]::NewGuid().ToString('N'))
    }
    $workRoot = [System.IO.Path]::GetFullPath($WorkRoot)
    New-Item -ItemType Directory -Path $workRoot -Force | Out-Null

    $mode = if ([string]::IsNullOrWhiteSpace($CrossClusterMode)) { 'inprocess' } else { $CrossClusterMode.Trim().ToLowerInvariant() }
    if ($mode -notin @('inprocess', 'rabbit')) {
        throw "CrossClusterMode must be 'inprocess' or 'rabbit', not '$CrossClusterMode'."
    }

    Write-TestStep 'Wait for Core ready'
    Wait-CoreE2eReady -HookUrl $hookUrl | Out-Null

    $resolvedPolicyId = $PolicyId
    if (-not $SkipPolicyImport) {
        if (-not $SkipPolicyStack) {
            Write-TestStep 'pushpolicystate'
            Push-CoreE2ePolicyState -HookUrl $hookUrl | Out-Null
            $script:PolicyStackPushed = $true
        }

        Write-TestStep "importpolicies: $LabPolicyName"
        Import-Ncp7436EmptyFolderLocalLabPolicy -HookUrl $hookUrl -PolicyName $LabPolicyName | Out-Null
        $resolvedPolicyId = Resolve-CoreE2ePolicyIdByName -HookUrl $hookUrl -PolicyName $LabPolicyName
        Write-TestStep "Resolved policy -> id $resolvedPolicyId"
    }
    elseif ($resolvedPolicyId -le 0) {
        throw 'SkipPolicyImport requires -PolicyId (positive).'
    }

    $folderLeaf = 'New folder'
    $sourceFolder = Join-Path $workRoot ( 'in\' + $folderLeaf )
    $destFolder = Join-Path $workRoot ( 'out\' + $folderLeaf )
    New-Item -ItemType Directory -Path $sourceFolder -Force | Out-Null
    if (Test-Path -LiteralPath $destFolder) {
        Remove-Item -LiteralPath $destFolder -Recurse -Force
    }

    Write-CoreE2eDebugLogMark -HookUrl $hookUrl -Step 'NCP7436' -Mark "empty-folder crossClusterMode=$mode"

    $ccParams = @{
        HookUrl           = $hookUrl
        FilePath          = $sourceFolder
        PolicyId          = $resolvedPolicyId
        CrossClusterMode  = $mode
        ForceRemoteWorker = $true
        DestinationName   = 'Local::'
        OutputPath        = $destFolder
        TimeoutSeconds    = $SanitizeTimeoutSec
    }
    if ($DeploymentId -gt 0) {
        $ccParams.DeploymentId = $DeploymentId
    }

    Write-TestStep "sanitizecrosscluster empty folder: $sourceFolder -> $destFolder"
    $result = Invoke-CoreE2eSanitizeCrossCluster @ccParams
    Assert-Ncp7436SanitizeResult -Result $result -DestFolder $destFolder

    $script:ScenarioPassed = $true
    Write-TestStep 'NCP-7436 P1 scenario passed.'
}
catch {
    $script:ScenarioFailureMessage = $_.Exception.Message
    throw
}
finally {
    if ($script:PolicyStackPushed -and $null -ne $hookUrl) {
        try {
            Write-TestStep 'poppolicystate'
            Pop-CoreE2ePolicyState -HookUrl $hookUrl | Out-Null
        }
        catch {
            Write-Warning "poppolicystate failed: $($_.Exception.Message)"
        }
    }

    if ($script:ScenarioPassed -and $null -ne $workRoot -and (Test-Path -LiteralPath $workRoot)) {
        Remove-Item -LiteralPath $workRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    Complete-CoreE2eScenario -ReportScriptPath $script:CoreE2eReportScript `
        -TestId $script:TestId -TestTitle $script:TestTitle
}

Exit-CoreE2eScenario