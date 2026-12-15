<#
.SYNOPSIS
List hotfixes reported by Win32_QuickFixEngineering, newest first per computer.
.DESCRIPTION
This list is partial. An absent KB does not establish that a particular CVE is unpatched.
.EXAMPLE
.\Windows\Get-InstalledOSUpdates.ps1 -Latest 10
#>
[CmdletBinding()]
param(
    [Parameter(Position=0, ValueFromPipeline)][ValidateNotNullOrEmpty()][string[]]$ComputerName = 'localhost',
    [ValidateRange(1,2147483647)][int]$Latest = [int]::MaxValue
)

process {
    foreach ($target in $ComputerName) {
        $query = @{ClassName='Win32_QuickFixEngineering'; ErrorAction='Stop'}
        if ($target -notin 'localhost','.') { $query.ComputerName = $target }
        Get-CimInstance @query | Sort-Object InstalledOn -Descending |
            Select-Object -First $Latest -Property @{Name='HostName'; Expression={$_.CSName}},
                HotFixID, Description, InstalledOn, Caption
    }
}
