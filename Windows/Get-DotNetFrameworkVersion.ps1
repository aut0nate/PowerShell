<#
.SYNOPSIS
Show registered .NET Framework versions, profiles and release numbers on Windows.
.EXAMPLE
.\Windows\Get-DotNetFrameworkVersion.ps1
#>
[CmdletBinding()]
param(
    [ValidateNotNullOrEmpty()][string]$RegistryKey = 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP'
)

Get-ChildItem -LiteralPath $RegistryKey -Recurse -ErrorAction Stop |
    Where-Object { $_.PSChildName -match '^(v\d|Client$|Full$)' } |
    ForEach-Object {
        $entry = Get-ItemProperty -LiteralPath $_.PSPath -ErrorAction Stop
        if ($entry.Version -and $entry.Install -ne 0) {
            [pscustomobject]@{
                Profile = $_.PSChildName
                Version = $entry.Version
                Release = $entry.Release
                RegistryPath = $_.Name
            }
        }
    }
