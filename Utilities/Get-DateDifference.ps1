<#
.SYNOPSIS
Return the absolute interval between UK dates. The end defaults to the current local time.
.EXAMPLE
.\Utilities\Get-DateDifference.ps1 -Start '01/09/2025 09:00' -End '02/09/2025 10:30'
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position=0)][ValidateNotNullOrEmpty()][string]$Start,
    [Parameter(Position=1)][ValidateNotNullOrEmpty()][string]$End
)

function ConvertTo-UkDate {
    param([string]$Text)
    $formats = [string[]]@('d/M/yyyy H:mm:ss','d/M/yyyy H:mm','d/M/yyyy','d/M/yy H:mm:ss','d/M/yy H:mm','d/M/yy')
    $culture = [Globalization.CultureInfo]::GetCultureInfo('en-GB')
    try {
        [datetime]::ParseExact(($Text.Trim() -replace '[-.]','/'), $formats, $culture, [Globalization.DateTimeStyles]::None)
    }
    catch [FormatException] {
        throw "Invalid date '$Text'. Use dd/MM/yyyy with optional HH:mm or HH:mm:ss."
    }
}

$from = ConvertTo-UkDate $Start
$to = if ($PSBoundParameters.ContainsKey('End')) { ConvertTo-UkDate $End } else { Get-Date }
($to - $from).Duration()
