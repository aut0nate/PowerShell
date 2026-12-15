<#
.SYNOPSIS
Read Azure Batch account and VM family quotas without changing the active subscription.
.DESCRIPTION
Requires a signed-in Azure CLI. Pass a new .xlsx file to export via the optional ImportExcel module.
.EXAMPLE
.\Azure\Get-AzBatchQuota.ps1 -Subscription 'Example subscription' -ResourceGroup 'example-group'
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Subscription,
    [ValidateNotNullOrEmpty()][string]$ResourceGroup,
    [ValidatePattern('\.xlsx$')][string]$OutputFile
)

$ErrorActionPreference = 'Stop'
function Invoke-BatchQuery {
    param([string[]]$Arguments)
    $json = & az batch account @Arguments --subscription $Subscription --output json --only-show-errors
    if ($LASTEXITCODE -ne 0) { throw "Azure CLI failed to $($Arguments[0]) Batch accounts (exit $LASTEXITCODE)." }
    if (!$json) { throw 'Azure CLI returned an empty response.' }
    ConvertFrom-Json -InputObject ($json -join [Environment]::NewLine)
}

if ($OutputFile) {
    if (Test-Path -LiteralPath $OutputFile) { throw 'Choose a new output filename.' }
    if (-not (Get-Module -ListAvailable -Name ImportExcel)) {
        throw 'Excel export requires ImportExcel. Omit -OutputFile to return objects.'
    }
}

$list = @('list')
if ($ResourceGroup) { $list += @('--resource-group', $ResourceGroup) }
$accounts = Invoke-BatchQuery -Arguments $list
if (!$accounts) { Write-Warning 'No Batch accounts found for this scope.'; return }
$results = foreach ($account in $accounts) {
    $detail = Invoke-BatchQuery -Arguments @('show','--name',$account.name,'--resource-group',$account.resourceGroup)
    if (!$detail.name) { throw 'Incomplete account details returned by Azure CLI.' }
    $row = [pscustomobject]@{
        Subscription = $Subscription
        ResourceGroup = $account.resourceGroup
        Region = $detail.location
        BatchAccount = $detail.name
        ActiveJobsAndSchedules = $detail.activeJobAndJobScheduleQuota
        Pools = $detail.poolQuota
        LowPriorityCores = $detail.lowPriorityCoreQuota
        DedicatedCores = $detail.dedicatedCoreQuota
        VMSeries = $null
        FamilyQuota = $null
    }
    $row
    foreach ($family in $detail.dedicatedCoreQuotaPerVMFamily) {
        if ($family.coreQuota -gt 0) {
            $entry = $row.PSObject.Copy()
            $entry.VMSeries = $family.name
            $entry.FamilyQuota = $family.coreQuota
            $entry.DedicatedCores = $entry.LowPriorityCores = $entry.ActiveJobsAndSchedules = $entry.Pools = $null
            $entry
        }
    }
}
$rows = $results | Sort-Object Region, BatchAccount, VMSeries
if ($OutputFile -and $PSCmdlet.ShouldProcess($OutputFile, 'Export Batch quota workbook')) {
    $rows | Export-Excel -Path $OutputFile -AutoSize -BoldTopRow -FreezeTopRow
}
$rows
