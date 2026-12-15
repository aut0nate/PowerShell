<#
.SYNOPSIS
List files with numeric sizes and dates. Includes subfolders unless -TopOnly is used.
.EXAMPLE
.\Files\Get-FileInventory.ps1 . | Sort-Object Bytes -Descending | Select-Object -First 10
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position=0, ValueFromPipeline)]
    [Alias('SearchPath')][ValidateNotNullOrEmpty()][string]$Path,
    [switch]$TopOnly,
    [switch]$IncludeHidden
)

process {
    Get-ChildItem -LiteralPath $Path -File -Recurse:(-not $TopOnly) -Force:$IncludeHidden -ErrorAction Stop |
        Select-Object FullName, DirectoryName, Name, Extension, LastWriteTime,
            @{Name='Bytes'; Expression={$_.Length}},
            @{Name='SizeKiB'; Expression={[math]::Round($_.Length / 1KB, 2)}}
}
