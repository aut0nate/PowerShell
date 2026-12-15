<#
.SYNOPSIS
Count files and subfolders and measure the total size of files in each directory.
.EXAMPLE
.\Files\Get-DirectorySize.ps1 -Path . -Recurse
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position=0, ValueFromPipeline)]
    [ValidateNotNullOrEmpty()][string[]]$Path,
    [switch]$Recurse,
    [switch]$IncludeHidden
)

process {
    foreach ($item in $Path) {
        $root = Get-Item -LiteralPath $item -Force -ErrorAction Stop
        if ($root -isnot [System.IO.DirectoryInfo]) { throw "Expected a directory: $item" }
        [long]$folders = 0
        [long]$files = 0
        [long]$bytes = 0
        Get-ChildItem -LiteralPath $root.FullName -Recurse:$Recurse -Force:$IncludeHidden -ErrorAction Stop |
            ForEach-Object {
                if ($_.PSIsContainer) { $folders++ }
                else {
                    $files++
                    $bytes += $_.Length
                }
            }
        [pscustomobject]@{
            Folder = $root.FullName
            TotalSubFolders = $folders
            TotalFiles = $files
            TotalBytes = $bytes
            SizeMiB = [math]::Round($bytes / 1MB, 3)
        }
    }
}
