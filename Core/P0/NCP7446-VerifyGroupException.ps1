#Requires -Version 5.1
<#
.SYNOPSIS
  NCP-7446: Verify Entra user_group exception on mail_agent (Policy Assignment simulate API = same evaluator as live).

.NOTES
  Requires NCP7444 lab policies on Core (Import-Ncp7444PolicyAssignmentLabPolicies).
  Full ticket repro also needs Mail Agent + SMTP inbound (not run here when agent is down).
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$coreCommon = Join-Path (Split-Path $PSScriptRoot -Parent) 'Common'
. (Join-Path $coreCommon 'CoreE2eDebugHook.ps1')
. (Join-Path $coreCommon 'CoreE2ePortalApi.ps1')
. (Join-Path $coreCommon 'CoreE2eWmcApi.ps1')

$hookUrl = Get-CoreE2eDebugHookUrl
$baseUrl = Get-CoreE2eCoreRestBaseUrl -HookUrl $hookUrl
$token = Connect-CoreE2eWmcRestSession -BaseUrl $baseUrl

$exceptionPolicyName = 'NCP7444-mail-policy-exception'
$export = Invoke-CoreE2eDebugHook -HookUrl $hookUrl -Command 'exportpolicystate'
$exceptionPolicy = @($export.policies | Where-Object { $_.name -eq $exceptionPolicyName } | Select-Object -First 1)
if (-not $exceptionPolicy) {
    throw "Lab policy '$exceptionPolicyName' not found. Run Import-Ncp7444PolicyAssignmentLabPolicies first."
}

$exceptionPolicyId = [int]$exceptionPolicy.id

function Invoke-Simulate([hashtable] $Body) {
    return Invoke-CoreE2eWmcRestMethod -BaseUrl $baseUrl -ApiToken $token `
        -Path '/v1/policies/conditions/simulate' -Method Post -BodyObject $Body
}

function Assert-SimulateExceptionPolicy {
    param(
        [Parameter(Mandatory)]
        $Response,
        [Parameter(Mandatory)]
        [string] $Scenario
    )

    $matched = [bool](Get-CoreE2eWmcRestPropertyValue -Object $Response -Names @('matched', 'Matched'))
    if (-not $matched) {
        throw "$Scenario : expected matched=true"
    }

    $policyIds = @(Get-CoreE2eWmcRestPropertyValue -Object $Response -Names @('policyIds', 'PolicyIds'))
    if ($policyIds -notcontains $exceptionPolicyId) {
        throw "$Scenario : expected policy id $exceptionPolicyId in [$($policyIds -join ',')]"
    }

    $groups = @(Get-CoreE2eWmcRestPropertyValue -Object $Response -Names @('resolvedUserGroups', 'ResolvedUserGroups'))
    Write-Host "PASS $Scenario | rule=$($Response.ruleName) policies=$($policyIds -join ',') resolvedGroups=$($groups -join ',')"
}

Write-Host "NCP-7446 verify (simulate API) | exception policy id=$exceptionPolicyId"

# Primary: Entra group enrichment for Oleksii + chromeAdmin exception
$r1 = Invoke-Simulate @{
    agentType = 'mail_agent'
    userName  = 'resec.co/Oleksii'
    userGroups = @()
}
Assert-SimulateExceptionPolicy -Response $r1 -Scenario 'Oleksii empty groups (Entra lazy load)'

# Negative: user without matching group exception
$r2 = Invoke-Simulate @{
    agentType = 'mail_agent'
    userName  = 'resec.co/not-a-lab-user'
    userGroups = @()
}
$matched2 = [bool](Get-CoreE2eWmcRestPropertyValue -Object $r2 -Names @('matched', 'Matched'))
if ($matched2) {
    $ids2 = @(Get-CoreE2eWmcRestPropertyValue -Object $r2 -Names @('policyIds', 'PolicyIds'))
    if ($ids2 -contains $exceptionPolicyId) {
        throw 'Negative user should not get exception policy'
    }
}

Write-Host "PASS negative user (no exception policy id)"

# Control: explicit group in payload
$r3 = Invoke-Simulate @{
    agentType = 'mail_agent'
    userName  = 'resec.co/Oleksii'
    userGroups = @('resec.co/chromeAdmin')
}
Assert-SimulateExceptionPolicy -Response $r3 -Scenario 'Oleksii explicit chromeAdmin'

Write-Host 'NCP-7446 simulate verification complete.'