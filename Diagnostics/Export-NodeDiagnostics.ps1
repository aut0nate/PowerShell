<#
.SYNOPSIS
Collect local Windows diagnostics in a new folder and ZIP file.
.DESCRIPTION
The destination must already exist. Collects process, event and performance summaries.
Use -WorkItemsRoot to check a local folder for the last write and low disk space.
Full event messages and systeminfo output require explicit switches. Treat reports as private.
.EXAMPLE
.\Diagnostics\Export-NodeDiagnostics.ps1 -OutputFolder C:\Reports -MetricsDurationSec 10 -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$OutputFolder,
    [ValidateRange(1,3600)][int]$MetricsDurationSec = 60,
    [ValidateRange(1,500)][int]$LargestFileCount = 50,
    [ValidateRange(1,10240)][int]$LowSpaceGB = 10,
    [ValidateNotNullOrEmpty()][string]$WorkItemsRoot,
    [ValidatePattern('^[a-zA-Z0-9_.-]+$')][string]$ProcessName,
    [switch]$LogToFile,
    [switch]$IncludeEventMessages,
    [switch]$IncludeSystemInfo
)

$ErrorActionPreference = 'Stop'
$parent = Get-Item -LiteralPath $OutputFolder -Force
if ($parent -isnot [System.IO.DirectoryInfo]) { throw 'OutputFolder must be an existing directory.' }
if ($WorkItemsRoot) {
    $root = Get-Item -LiteralPath $WorkItemsRoot -Force
    if ($root -isnot [System.IO.DirectoryInfo] -or $root.FullName -notmatch '^[a-zA-Z]:\\') {
        throw 'WorkItemsRoot must be a directory on a local Windows drive.'
    }
    $prefix = $root.FullName.TrimEnd('\') + '\'
    if (($parent.FullName.TrimEnd('\') + '\').StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Choose an output folder outside the directory being measured.'
    }
}

$name = 'NodeDiag_{0:yyyyMMdd_HHmmss}_{1}' -f (Get-Date), [guid]::NewGuid().ToString('N')
$folder = Join-Path $parent.FullName $name
$zip = "$folder.zip"
if (!$PSCmdlet.ShouldProcess($folder, 'Collect Windows diagnostics and create ZIP')) { return }
if ([Environment]::OSVersion.Platform -ne 'Win32NT') { throw 'Windows is required.' }

$os = Get-CimInstance -ClassName Win32_OperatingSystem
$disks = @(Get-CimInstance -ClassName Win32_LogicalDisk -Filter 'DriveType=3')
$null = New-Item -ItemType Directory -Path $folder
$summary = [ordered]@{
    Computer = $os.CSName
    Windows = $os.Caption
    Version = $os.Version
    LastBoot = $os.LastBootUpTime
    CapturedUtc = [datetime]::UtcNow.ToString('o')
    TotalMemoryGiB = [math]::Round($os.TotalVisibleMemorySize / 1MB, 2)
    FreeMemoryGiB = [math]::Round($os.FreePhysicalMemory / 1MB, 2)
}
$logPath = if ($LogToFile) { Join-Path $folder 'Collection.log' } else { $null }
function Write-CollectionNote {
    param([string]$Message)
    Write-Verbose $Message
    if ($logPath) {
        Add-Content -LiteralPath $logPath -Encoding UTF8 -Value (
            '{0:u} {1}' -f [datetime]::UtcNow, $Message
        )
    }
}

Write-CollectionNote 'Capturing process and disk data.'
$disks | Select-Object DeviceID, Size, FreeSpace |
    Export-Csv -LiteralPath (Join-Path $folder 'Disks.csv') -Encoding UTF8 -NoTypeInformation
$processes = Get-Process | Select-Object Id, Name, CPU, WorkingSet64
foreach ($metric in 'CPU','WorkingSet64') {
    $processes | Sort-Object $metric -Descending | Select-Object -First 25 |
        Export-Csv -LiteralPath (Join-Path $folder "Top-$metric.csv") -Encoding UTF8 -NoTypeInformation
}
if ($IncludeSystemInfo) {
    $info = & systeminfo.exe /FO LIST
    if ($LASTEXITCODE -ne 0) { throw "systeminfo failed with exit code $LASTEXITCODE." }
    $info | Out-File -LiteralPath (Join-Path $folder 'SystemInfo.txt') -Encoding UTF8
}

$counters = @(
    '\Processor(_Total)\% Processor Time'
    '\System\Processor Queue Length'
    '\Memory\Available MBytes'
    '\Memory\Committed Bytes'
    '\Memory\Commit Limit'
    '\Paging File(_Total)\% Usage'
    '\PhysicalDisk(*)\Avg. Disk sec/Transfer'
    '\PhysicalDisk(*)\Current Disk Queue Length'
    '\TCPv4\Segments Retransmitted/sec'
)
if ($ProcessName) {
    $counters += "\Process($ProcessName)\Working Set - Private",
        "\Process($ProcessName)\Private Bytes", "\Process($ProcessName)\% Processor Time"
}
Write-CollectionNote "Collecting $MetricsDurationSec performance samples."
$summary.CounterSamples = 0
$counterErrors = @()
try {
    $samples = @(Get-Counter -Counter $counters -SampleInterval 1 -MaxSamples $MetricsDurationSec -ErrorAction SilentlyContinue -ErrorVariable counterErrors)
    $summary.CounterSamples = $samples.Count
    if ($samples.Count) {
        $samples.CounterSamples | Select-Object TimeStamp, Path, CookedValue, Status |
            Export-Csv -LiteralPath (Join-Path $folder 'Counters.csv') -Encoding UTF8 -NoTypeInformation
        $samples | Export-Counter -Path (Join-Path $folder 'Counters.blg') -FileFormat BLG
    }
}
catch {
    $summary.CounterFailure = $_.Exception.Message
    Write-Warning $summary.CounterFailure
}
if ($counterErrors.Count -or !$summary.CounterSamples) {
    $summary.CounterWarning = 'Some counters are missing. Check permissions, process names and language.'
    Write-Warning $summary.CounterWarning
}

if ($WorkItemsRoot) {
    $disk = $disks | Where-Object { $_.DeviceID -eq $root.FullName.Substring(0,2) }
    if ($null -eq $disk.FreeSpace) { throw 'Unable to determine free space for the chosen drive.' }
    $summary.FreeDiskGiB = [math]::Round($disk.FreeSpace / 1GB, 2)
    $summary.WorkItemsRoot = $root.FullName
    $summary.FileCount = 0
    $latest = $null
    $largest = @()
    $low = $disk.FreeSpace -lt ($LowSpaceGB * 1GB)
    Get-ChildItem -LiteralPath $root.FullName -File -Recurse | ForEach-Object {
        $summary.FileCount++
        if (!$latest -or $_.LastWriteTimeUtc -gt $latest.LastWriteTimeUtc) { $latest = $_ }
        if ($low) {
            $largest += $_
            if ($largest.Count -ge (2 * $LargestFileCount)) {
                $largest = @($largest | Sort-Object Length -Descending | Select-Object -First $LargestFileCount)
            }
        }
    }
    if ($latest) {
        $summary.LastFile = $latest.FullName
        $summary.LastWriteUtc = $latest.LastWriteTimeUtc.ToString('o')
    }
    if ($largest.Count) {
        $largest | Sort-Object Length -Descending | Select-Object -First $LargestFileCount -Property FullName, Length, LastWriteTimeUtc |
            Export-Csv -LiteralPath (Join-Path $folder 'LargestFiles.csv') -Encoding UTF8 -NoTypeInformation
    }
}

$fields = @('TimeCreated','LogName','Id','LevelDisplayName','ProviderName')
if ($IncludeEventMessages) { $fields += 'Message' }
try {
    $filter = @{LogName=@('Application','System'); Level=@(2,3)}
    Get-WinEvent -FilterHashtable $filter -MaxEvents 10 | Select-Object -Property $fields |
        Export-Csv -LiteralPath (Join-Path $folder 'Events.csv') -Encoding UTF8 -NoTypeInformation
}
catch {
    if ($_.FullyQualifiedErrorId -notlike 'NoMatchingEventsFound*') { throw }
    $summary.Events = 'No matching warnings or errors.'
}

[pscustomobject]$summary | Format-List | Out-File -LiteralPath (Join-Path $folder 'Summary.txt') -Encoding UTF8 -Width 4096
Write-CollectionNote 'Collection complete. Review the contents before sharing.'
Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::CreateFromDirectory($folder, $zip)
[pscustomobject]@{Folder=$folder; Archive=$zip; CounterSamples=$summary.CounterSamples}
