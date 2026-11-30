#Requires -Version 5.1
<#
.SYNOPSIS
  NCP-7436 lab policy: Local:: in/out for empty-folder MQ sanitizecrosscluster E2E.
#>
Set-StrictMode -Version Latest

$script:Ncp7436LabPolicyName = 'NCP7436-empty-folder-local-lab'
$script:Ncp7436LabPolicyPlaceholderId = 97436

. (Join-Path $PSScriptRoot '..\..\ScanAgent\Common\ScanAgentE2eCorePolicy.ps1')
. (Join-Path $PSScriptRoot 'CoreE2eNcp7344Policy.ps1')

function Get-Ncp7436EmptyFolderLocalLabPolicyRawData {
    $allowedTypes = Get-Sa07LabAllowedFileTypesValue
    $scannersFacet = (New-Sa07LabScannersFacet).TrimEnd()
    $transformationActionsFacet = (New-SaLabDisabledTransformationActionsFacet).TrimEnd()
    $localInOut = (New-Sa07LocalInOutFacetBlock).TrimEnd()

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
NumPropType_DisallowedFilesInArchivesBehaviour=1
$scannersFacet
$transformationActionsFacet
$localInOut

"@
}

function New-Ncp7436EmptyFolderLocalLabPolicyImportBody {
    param([string] $PolicyName = $script:Ncp7436LabPolicyName)

    return [ordered]@{
        command            = 'importpolicies'
        policies           = @(
            @{
                id            = $script:Ncp7436LabPolicyPlaceholderId
                name          = $PolicyName
                displayName   = 'NCP-7436 empty folder Local:: lab'
                agentType     = 'General'
                isPredefined  = $false
                policyRawData = (Get-Ncp7436EmptyFolderLocalLabPolicyRawData)
            }
        )
        policyAssociations = @()
    }
}

function Import-Ncp7436EmptyFolderLocalLabPolicy {
    param(
        [Parameter(Mandatory)]
        [string] $HookUrl,
        [string] $PolicyName = $script:Ncp7436LabPolicyName
    )

    $importBody = New-Ncp7436EmptyFolderLocalLabPolicyImportBody -PolicyName $PolicyName
    $import = Import-CoreE2ePolicies -HookUrl $HookUrl -ImportBody $importBody
    return @{
        ImportResponse = $import
        PolicyName     = $PolicyName
    }
}