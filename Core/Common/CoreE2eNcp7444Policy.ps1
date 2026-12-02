#Requires -Version 5.1
<#
.SYNOPSIS
  NCP-7444 / NCP-7446 lab: two mail policies + Policy Assignment rule with user_name exception (and optional user_group exception rule).

.NOTES
  Profile Selection Method = Replace according to 'to' on both policies.
  Set env NCP7444_EXCEPTION_USER_NAME to your Entra user in console form (domain/user), e.g. contoso.onmicrosoft.com/jdoe
  Optional NCP7444_EXCEPTION_GROUPS (comma-separated) for user_group exception, default resec.co/chromeAdmin.
  Static JSON: Core/Policies/NCP7444-mail-entra-simulator-lab.importpolicies.json
#>
Set-StrictMode -Version Latest

$script:Ncp7444DefaultPolicyName = 'NCP7444-mail-policy-default'
$script:Ncp7444ExceptionPolicyName = 'NCP7444-mail-policy-exception'
$script:Ncp7444DefaultPolicyId = 744401
$script:Ncp7444ExceptionPolicyId = 744402
$script:Ncp7444AssignmentRuleName = 'NCP7444-mail-assignment'
$script:Ncp7444GroupRuleName = 'NCP7444-mail-group-exception'

. (Join-Path $PSScriptRoot 'CoreE2eDebugHook.ps1')
$mailPolicyRoot = Join-Path $PSScriptRoot '..\..\Mail\Common'
. (Join-Path $mailPolicyRoot 'MailAgentE2eCorePolicy.ps1')

function Get-Ncp7444ExceptionUserName {
    if (-not [string]::IsNullOrWhiteSpace($env:NCP7444_EXCEPTION_USER_NAME)) {
        return $env:NCP7444_EXCEPTION_USER_NAME.Trim()
    }

    if (-not [string]::IsNullOrWhiteSpace($env:NCP7444_EXCEPTION_USER)) {
        return $env:NCP7444_EXCEPTION_USER.Trim()
    }

    return (Get-Ncp7444ExceptionUserNameDefault)
}

function Get-Ncp7444ExceptionGroupsTarget {
    if (-not [string]::IsNullOrWhiteSpace($env:NCP7444_EXCEPTION_GROUPS)) {
        return $env:NCP7444_EXCEPTION_GROUPS.Trim()
    }

    if (-not [string]::IsNullOrWhiteSpace($env:NCP7444_EXCEPTION_GROUP)) {
        return $env:NCP7444_EXCEPTION_GROUP.Trim()
    }

    return 'resec.co/chromeAdmin'
}

function Get-Ncp7444ExceptionUserNameDefault {
    return 'resec.co/Oleksii'
}

function New-Ncp7444MailPolicyRawData {
    param(
        [Parameter(Mandatory)]
        [string] $PolicyLabelSuffix,
        [string] $ScannedFileLocationName = 'NCP7444-mail-lab'
    )

    $allowedTypes = Get-MailAgentE2eLabAllowedFileTypesValue
    $scannersFacet = (New-Sa07LabScannersFacet).TrimEnd()
    $transformationActionsFacet = (New-SaLabDisabledTransformationActionsFacet).TrimEnd()
    $emailInfra = (New-MailAgentE2eEmailInfrastructureFacetRaw -RelayName 'mail' -NextHopHost '127.0.0.1' -NextHopPort 26).TrimEnd()
    $emailInfra = $emailInfra -replace 'StrPropType_ScannedFileLocationName=MA-mail-lab', "StrPropType_ScannedFileLocationName=$ScannedFileLocationName"
    $emailInfra += "`r`nNumPropType_EmailProcessingFacetProfileSelectionMethod=1`r`n"
    $emailSignature = @"
;Facet Email Signature Settings:Email Signature Settings
StrPropType_EmailSignatureFacetTitle=NCP-7444 $PolicyLabelSuffix

"@
    $relaySettings = (New-MailAgentE2eRelaySettingsFacetRaw -RelayName 'mail').TrimEnd()

    return @"
;Facet Basic:Basic
StrPropType_ConfigVersion=Auto
StrPropType_AllowedFileTypes=$allowedTypes
StrPropType_SignFiles=False
NumPropType_MaxUploadSize=0
NumPropType_BlockIncorrectUploadExtension=False
BoolPropType_EnableHashAllowlist=True
BoolPropType_EnableHashBlocklist=True
;Facet Advanced:Advanced
NumPropType_CheckServerCertificate=False
;Facet Failure Behavior:Failure Behavior
NumPropType_MaxArchiveRecursionLevels=5
NumPropType_DisallowedFilesInArchivesBehavior=0
$scannersFacet
$transformationActionsFacet
$relaySettings
$emailInfra
$emailSignature
"@
}

function New-Ncp7444PolicyImportBody {
    param(
        [string] $ExceptionUserName = (Get-Ncp7444ExceptionUserName),
        [string] $ExceptionGroupsTarget = (Get-Ncp7444ExceptionGroupsTarget)
    )

    $defaultRaw = New-Ncp7444MailPolicyRawData -PolicyLabelSuffix 'DEFAULT' -ScannedFileLocationName 'NCP7444-default'
    $exceptionRaw = New-Ncp7444MailPolicyRawData -PolicyLabelSuffix 'EXCEPTION' -ScannedFileLocationName 'NCP7444-exception'

    $assignmentRules = @(
        @{
            name       = $script:Ncp7444AssignmentRuleName
            enabled    = $true
            policies   = @($script:Ncp7444DefaultPolicyName)
            conditions = @(
                @{ item = 'agent_type'; condition = 'is_one_of'; target = 'mail_agent'; op = 'AND' }
            )
            exceptions = @(
                @{
                    name       = 'NCP7444-group-exception'
                    enabled    = $true
                    policies   = @($script:Ncp7444ExceptionPolicyName)
                    conditions = @(
                        @{ item = 'user_group'; condition = 'is_one_of'; target = $ExceptionGroupsTarget; op = 'AND' }
                    )
                },
                @{
                    name       = 'NCP7444-user-exception'
                    enabled    = $true
                    policies   = @($script:Ncp7444ExceptionPolicyName)
                    conditions = @(
                        @{ item = 'user_name'; condition = 'is_one_of'; target = $ExceptionUserName; op = 'AND' }
                    )
                }
            )
        }
    )

    return [ordered]@{
        command            = 'importpolicies'
        policies           = @(
            @{
                id            = $script:Ncp7444DefaultPolicyId
                name          = $script:Ncp7444DefaultPolicyName
                displayName   = 'NCP-7444 mail DEFAULT (simulator + live repro)'
                agentType     = 'General'
                isPredefined  = $false
                policyRawData = $defaultRaw
            }
            @{
                id            = $script:Ncp7444ExceptionPolicyId
                name          = $script:Ncp7444ExceptionPolicyName
                displayName   = 'NCP-7444 mail EXCEPTION (simulator + live repro)'
                agentType     = 'General'
                isPredefined  = $false
                policyRawData = $exceptionRaw
            }
        )
        policyAssociations = $assignmentRules
    }
}

function Import-Ncp7444PolicyAssignmentLabPolicies {
    param(
        [Parameter(Mandatory)]
        [string] $HookUrl,
        [string] $ExceptionUserName = '',
        [switch] $PushPolicyStateFirst
    )

    if ($PushPolicyStateFirst) {
        $null = Invoke-CoreE2eDebugHook -HookUrl $HookUrl -Command 'pushpolicystate'
    }

    $bodyParams = @{}
    if (-not [string]::IsNullOrWhiteSpace($ExceptionUserName)) {
        $bodyParams['ExceptionUserName'] = $ExceptionUserName.Trim()
    }

    $body = New-Ncp7444PolicyImportBody @bodyParams
    $import = Import-CoreE2ePolicies -HookUrl $HookUrl -ImportBody $body

    $exceptionUser = if ([string]::IsNullOrWhiteSpace($ExceptionUserName)) { Get-Ncp7444ExceptionUserName } else { $ExceptionUserName.Trim() }
    $groups = Get-Ncp7444ExceptionGroupsTarget
    Write-Host "NCP-7444 lab policies imported."
    Write-Host "  user_group exception: $groups"
    Write-Host "  user_name exception: $exceptionUser"
    Write-Host "  policies: $($script:Ncp7444DefaultPolicyName) (default), $($script:Ncp7444ExceptionPolicyName) (exception)"

    return $import
}