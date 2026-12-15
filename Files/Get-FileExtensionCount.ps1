<#
.SYNOPSIS
Count file extensions separately for each supplied path. A blank extension means no suffix.
.EXAMPLE
.\Files\Get-FileExtensionCount.ps1 -Path .
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position=0, ValueFromPipeline)]
    [ValidateNotNullOrEmpty()][string]$Path,
    [switch]$TopOnly,
    [switch]$IncludeHidden
)

process {
    Get-ChildItem -LiteralPath $Path -File -Recurse:(-not $TopOnly) -Force:$IncludeHidden -ErrorAction Stop |
        Group-Object -Property Extension -NoElement |
        Sort-Object -Property @{Expression='Count'; Descending=$true}, Name |
        Select-Object @{Name='Path'; Expression={$Path}}, Name, Count
}
