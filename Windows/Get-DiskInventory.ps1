<#
.SYNOPSIS
Show capacity and free space for fixed disks (3) or removable disks (2).
.EXAMPLE
.\Windows\Get-DiskInventory.ps1 -ComputerName server01
#>
[CmdletBinding()]
param(
    [Parameter(Position=0, ValueFromPipeline)]
    [Alias('Hostname')][ValidateNotNullOrEmpty()][string[]]$ComputerName = 'localhost',
    [ValidateSet(2,3)][int]$DriveType = 3
)

process {
    foreach ($target in $ComputerName) {
        $query = @{ClassName='Win32_LogicalDisk'; Filter="DriveType=$DriveType"; ErrorAction='Stop'}
        if ($target -notin 'localhost','.') { $query.ComputerName = $target }
        Get-CimInstance @query | Sort-Object DeviceID | ForEach-Object {
            [pscustomobject]@{
                ComputerName = $_.SystemName
                DeviceID = $_.DeviceID
                DriveType = $_.DriveType
                SizeGiB = if ($null -ne $_.Size) { [math]::Round($_.Size / 1GB, 2) } else { $null }
                FreeGiB = if ($null -ne $_.FreeSpace) { [math]::Round($_.FreeSpace / 1GB, 2) } else { $null }
                PercentFree = if ($_.Size -gt 0 -and $null -ne $_.FreeSpace) {
                    [math]::Round(100.0 * $_.FreeSpace / $_.Size, 2)
                } else { $null }
            }
        }
    }
}
