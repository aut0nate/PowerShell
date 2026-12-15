<#
.SYNOPSIS
Download a file or zipped folder from an Azure Windows VM, or find an exact filename.
.DESCRIPTION
Uses Azure CLI, Managed Run Command and an existing private Blob container. The VM
receives a short-lived, create-only permission for one unique blob. The local
download is checked against the VM's SHA-256 before being moved into place.
.PARAMETER Path
Absolute Windows path to a file or folder on a local drive.
.PARAMETER FindFile
Exact filename, including its extension. Only a unique match is downloaded.
.PARAMETER SearchRoot
Windows folder in which to search. Directory links are skipped.
.PARAMETER Depth
Levels below SearchRoot to include. Zero searches only SearchRoot.
.PARAMETER ListOnly
Return up to five matching paths without using Blob Storage.
.PARAMETER Destination
Existing local folder. Existing files will never be replaced.
.EXAMPLE
./Receive-AzVMFile.ps1 -Subscription 'Example' -ResourceGroup 'lab' -VMName 'win01' -Path 'C:\Apps\Example' -StorageAccount 'examplestorage' -Container 'vm-file-transfers' -Destination ~/Downloads -WhatIf
.EXAMPLE
./Receive-AzVMFile.ps1 -Subscription 'Example' -ResourceGroup 'lab' -VMName 'win01' -SearchRoot 'C:\Apps' -FindFile 'Example.dll' -ListOnly
#>
[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Path')]
param(
    [Parameter(Mandatory)][ValidatePattern('^[^@\s-][^@\r\n]*$')][string]$Subscription,
    [Parameter(Mandatory)][ValidatePattern('^[\w.(][\w.()-]*$')][string]$ResourceGroup,
    [Parameter(Mandatory)][ValidatePattern('^[\w][\w.-]*$')][string]$VMName,
    [Parameter(Mandatory, ParameterSetName='Path')][string]$Path,
    [Parameter(Mandatory, ParameterSetName='Find')]
    [Parameter(Mandatory, ParameterSetName='List')][string]$FindFile,
    [Parameter(Mandatory, ParameterSetName='Find')]
    [Parameter(Mandatory, ParameterSetName='List')][string]$SearchRoot,
    [Parameter(ParameterSetName='Find')]
    [Parameter(ParameterSetName='List')][ValidateRange(0, 2147483647)][int]$Depth = [int]::MaxValue,
    [Parameter(Mandatory, ParameterSetName='List')][switch]$ListOnly,
    [Parameter(Mandatory, ParameterSetName='Path')]
    [Parameter(Mandatory, ParameterSetName='Find')][ValidatePattern('^[a-z0-9]{3,24}$')][string]$StorageAccount,
    [Parameter(Mandatory, ParameterSetName='Path')]
    [Parameter(Mandatory, ParameterSetName='Find')]
    [ValidatePattern('^(?!.*--)[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$')][string]$Container,
    [Parameter(Mandatory, ParameterSetName='Path')]
    [Parameter(Mandatory, ParameterSetName='Find')][string]$Destination
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
function Invoke-TransferCli {
    param([string[]]$Arguments, [string]$ProtectedRequest, [string]$Format = 'json')
    $options = @('--subscription', $Subscription, '--only-show-errors', '--output', $Format)
    if ($ProtectedRequest) {
        # Azure CLI reads @- from stdin. Do not put the upload grant on the command line.
        $response = $ProtectedRequest | & az @Arguments @options 2>$null
    } else {
        $response = & az @Arguments @options
    }
    if ($LASTEXITCODE -ne 0) {
        throw "Azure CLI failed during $($Arguments[0..2] -join ' ') (exit $LASTEXITCODE)."
    }
    if ($Format -eq 'json') {
        if (-not $response) { throw 'Missing Azure CLI response.' }
        ConvertFrom-Json -InputObject ($response -join [Environment]::NewLine)
    } elseif ($Format -eq 'tsv') { $response }
}

function Invoke-GuestTransfer {
    param([hashtable]$Data, [string]$Region)
    $helper = Join-Path $PSScriptRoot 'Private/Send-VMFile.ps1'
    $payload = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes((ConvertTo-Json $Data -Compress)))
    $command = @('--resource-group', $ResourceGroup, '--vm-name', $VMName, '--name', "receive-$id")
    try {
        $create = @('vm','run-command','create','--location',$Region,'--timeout-in-seconds','2400',
            '--script',"@$helper",'--protected-parameters','Request=@-') + $command
        Invoke-TransferCli $create -ProtectedRequest $payload -Format none
        $result = Invoke-TransferCli (@('vm','run-command','show','--expand','instanceView') + $command)
        $view = $result.instanceView
        if ($view.output -notmatch '(?m)^VMFILE=([a-zA-Z0-9+/=]+)\s*$') {
            throw "Missing or incomplete VM response. Execution state '$($view.executionState)', exit code '$($view.exitCode)'."
        }
        $report = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($Matches[1])) | ConvertFrom-Json
        if ($report.Failure) { throw "VM failed while $($report.Failure) [$($report.ErrorType)]." }
        if ($view.executionState -ne 'Succeeded' -or $view.exitCode -ne 0) {
            throw "VM execution failed with state '$($view.executionState)' and exit code '$($view.exitCode)'."
        }
        $report
    } finally {
        try { Invoke-TransferCli (@('vm','run-command','delete','--yes') + $command) -Format none }
        catch { Write-Warning "Check and remove Managed Run Command receive-$id on $VMName. Cleanup failed." }
    }
}

function Test-WindowsName {
    param([string]$Name)
    return $Name -and $Name -notmatch '[\\/:*?"<>|\x00-\x1f]|[. ]$' -and
        $Name -notmatch '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|$)'
}

if ($PSCmdlet.ParameterSetName -eq 'List' -and -not $ListOnly) { throw 'Omit -ListOnly for a download.' }
if ($SearchRoot) {
    if (-not (Test-WindowsName $FindFile)) { throw 'Specify an exact filename without wildcards or folders.' }
    $Path = $SearchRoot
}
if ($Path -notmatch '^[A-Za-z]:\\') { throw 'Use a full drive path such as C:\Apps\Example.' }
if ($Path.Length -gt 3) { $Path = $Path.TrimEnd('\') }
if ($Path.Length -lt 4) { throw 'Select a folder below the drive root.' }
foreach ($segment in $Path.Substring(3).Split('\')) {
    if (-not (Test-WindowsName $segment)) { throw 'Invalid Windows path. Use literal folder and file names.' }
}
$action = "Find '$FindFile' below '$Path'"
if (-not $ListOnly) {
    $folder = Get-Item -LiteralPath $Destination -Force
    if ($folder -isnot [IO.DirectoryInfo]) { throw 'Choose an existing local folder.' }
    $leaf = if ($FindFile) { $FindFile } else { $Path.Split('\')[-1] }
    $target = [IO.Path]::Combine($folder.FullName, $leaf)
    if (-not $FindFile) { $action = "Read '$Path'" }
    $action += ", transfer via $StorageAccount/$Container, verify in '$folder' and remove temporary data"
}
if (-not $PSCmdlet.ShouldProcess("$Subscription / $ResourceGroup / $VMName", $action)) { return }
$null = Get-Command az -CommandType Application
$vm = Invoke-TransferCli @('vm','show','--resource-group',$ResourceGroup,'--name',$VMName,
    '--query','{location:location,os:storageProfile.osDisk.osType}')
if (-not $vm.location -or $vm.os -ne 'Windows') { throw 'Select an Azure Windows VM.' }

$id = [guid]::NewGuid().ToString('N')
$data = @{ Path = $Path; FindFile = $FindFile; Depth = $Depth; ListOnly = [bool]$ListOnly }
if (-not $ListOnly) {
    $storage = @('--account-name',$StorageAccount,'--auth-mode','login')
    $info = Invoke-TransferCli (@('storage','container','show','--name',$Container) + $storage)
    if ($info.name -ne $Container -or -not $info.properties.PSObject.Properties['publicAccess'] -or
        $info.properties.publicAccess -or $info.properties.hasLegalHold -or $info.properties.hasImmutabilityPolicy) {
        throw 'Use a private transfer container without a legal hold or immutability policy.'
    }
    $blob = @('--container-name',$Container,'--name',"$id.bin") + $storage
    $expiry = [DateTime]::UtcNow.AddMinutes(45).ToString("yyyy-MM-dd'T'HH:mm'Z'")
    $sas = Invoke-TransferCli (@('storage','blob','generate-sas','--permissions','c','--as-user',
        '--https-only','--expiry',$expiry) + $blob) -Format tsv
    if ($sas -notmatch '(^|&)sp=c(&|$)' -or $sas -notmatch '(^|&)spr=https(&|$)') {
        throw 'Could not generate a create-only HTTPS upload grant.'
    }
    $data.UploadUri = "https://$StorageAccount.blob.core.windows.net/$Container/$id.bin?$sas"
}

$partial = $null
$report = $null
$checkBlob = -not $ListOnly
try {
    $report = Invoke-GuestTransfer $data $vm.location
    if ($null -ne $report.Matches) {
        $checkBlob = $false
        if (-not $report.Matches.Count) { Write-Warning 'No matching files in the selected search scope.' }
        if (-not $ListOnly) { Write-Warning 'Nothing downloaded. Choose one returned path with -Path or narrow the search.' }
        if ($report.More) { Write-Warning 'Only the first matches are shown. Narrow the search root.' }
        foreach ($match in $report.Matches) { [pscustomobject]@{ VMName = $VMName; Path = $match } }
        return
    }
    if ($ListOnly -or $report.SHA256 -notmatch '^[0-9A-Fa-f]{64}$' -or $null -eq $report.Bytes) {
        throw 'VM did not return a complete transfer report.'
    }
    if ($report.IsZip) { $target += '.zip' }
    if (Test-Path -LiteralPath $target) { throw "Already exists. Choose a different destination folder for '$target'." }
    $partial = [IO.Path]::Combine($folder.FullName, ".$id.partial")
    Invoke-TransferCli (@('storage','blob','download','--file',$partial,'--no-progress','--overwrite','false') + $blob) -Format none
    if ((Get-Item -LiteralPath $partial -Force).Length -ne $report.Bytes -or
        (Get-FileHash -LiteralPath $partial -Algorithm SHA256).Hash -ne $report.SHA256) {
        throw 'Download failed size or SHA-256 verification.'
    }
    [IO.File]::Move($partial, $target)
    $partial = $null
    if ($report.SkippedLinks) { Write-Warning "Excluded $($report.SkippedLinks) symbolic links or other reparse points." }
    [pscustomobject]@{
        VMName = $VMName
        Source = $report.Path
        LocalPath = $target
        Files = $report.Files
        SkippedLinks = $report.SkippedLinks
        Bytes = $report.Bytes
        SHA256 = $report.SHA256
    }
} finally {
    if ($checkBlob) {
        try {
            if ($report.SHA256 -or (Invoke-TransferCli (@('storage','blob','exists') + $blob)).exists) {
                Invoke-TransferCli (@('storage','blob','delete') + $blob) -Format none
                $remaining = Invoke-TransferCli (@('storage','blob','exists') + $blob)
                if ($remaining.exists -ne $false) { throw 'Deletion could not be verified.' }
                Write-Verbose 'Confirmed the active transfer blob is absent.'
            }
        } catch { Write-Warning "Check temporary blob $StorageAccount/$Container/$id.bin. Could not confirm deletion." }
    }
    if ($partial -and (Test-Path -LiteralPath $partial)) { Remove-Item -LiteralPath $partial -Force -Confirm:$false }
}
