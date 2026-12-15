<#
.SYNOPSIS
Report available physical memory. Thresholds are percentages of free memory.
.EXAMPLE
.\Windows\Get-MemoryUsage.ps1 -WarningBelow 30 -CriticalBelow 10
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline)][ValidateNotNullOrEmpty()][string]$ComputerName = 'localhost',
    [ValidateRange(1,100)][int]$WarningBelow = 45,
    [ValidateRange(0,99)][int]$CriticalBelow = 15
)

process {
    if ($CriticalBelow -ge $WarningBelow) { throw 'CriticalBelow must be less than WarningBelow.' }
    $query = @{ClassName='Win32_OperatingSystem'; ErrorAction='Stop'}
    if ($ComputerName -notin 'localhost','.') { $query.ComputerName = $ComputerName }
    $os = Get-CimInstance @query
    if ($os.TotalVisibleMemorySize -le 0 -or $null -eq $os.FreePhysicalMemory) {
        throw "No usable physical memory data from $ComputerName."
    }
    $free = 100.0 * $os.FreePhysicalMemory / $os.TotalVisibleMemorySize
    $status = if ($free -lt $CriticalBelow) { 'Critical' } elseif ($free -lt $WarningBelow) { 'Warning' } else { 'OK' }
    [pscustomobject]@{
        ComputerName = $os.CSName
        Status = $status
        PercentageFree = [math]::Round($free, 2)
        TotalGiB = [math]::Round($os.TotalVisibleMemorySize / 1MB, 2)
        FreeGiB = [math]::Round($os.FreePhysicalMemory / 1MB, 2)
    }
}
