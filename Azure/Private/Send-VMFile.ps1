<#
.SYNOPSIS
Windows guest component for Receive-AzVMFile.ps1. Invoked by Azure Managed Run Command.
.DESCRIPTION
Receives a protected request from the client. Do not invoke directly or log the request.
#>
[CmdletBinding(SupportsShouldProcess)]
param([Parameter(Mandatory)][string]$Request)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$reparse = [IO.FileAttributes]::ReparsePoint

function Get-LocalItem {
    param([string]$LiteralPath)
    # Do not let an intermediate junction redirect the request outside the selected tree.
    $item = Get-Item -LiteralPath $LiteralPath -Force
    $parent = $item
    while ($null -ne $parent) {
        if ($parent.Attributes -band $reparse) { throw 'The path crosses a reparse point.' }
        if ($parent -is [IO.FileInfo]) { $parent = $parent.Directory }
        else { $parent = $parent.Parent }
    }
    $item
}

function Find-LocalFile {
    param([IO.DirectoryInfo]$Root, [string]$Name, [int]$Depth)
    $stack = [Collections.Generic.Stack[object]]::new()
    $stack.Push(@{ Folder = $Root; Level = 0 })
    $found = 0
    while ($stack.Count) {
        $current = $stack.Pop()
        foreach ($file in $current.Folder.EnumerateFiles($Name)) {
            # The .NET Framework filter can also match a short (8.3) filename.
            if ($file.Name.Equals($Name, [StringComparison]::OrdinalIgnoreCase) -and
                -not ($file.Attributes -band $reparse)) {
                $file
                $found++
                if ($found -ge 6) { return }
            }
        }
        if ($current.Level -lt $Depth) {
            foreach ($child in $current.Folder.EnumerateDirectories()) {
                if (-not ($child.Attributes -band $reparse)) {
                    $stack.Push(@{ Folder = $child; Level = $current.Level + 1 })
                }
            }
        }
    }
}

function Write-FolderZip {
    param([IO.DirectoryInfo]$Root, [IO.Stream]$Stream)
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipArchive]::new($Stream, [IO.Compression.ZipArchiveMode]::Create, $true)
    $stack = [Collections.Generic.Stack[IO.DirectoryInfo]]::new()
    $stack.Push($Root)
    $files = $skipped = 0
    try {
        while ($stack.Count) {
            $folder = $stack.Pop()
            $prefix = $folder.FullName.Substring($Root.Parent.FullName.Length).Replace('\','/').TrimStart('/') + '/'
            $null = $zip.CreateEntry($prefix)
            foreach ($entry in $folder.EnumerateFileSystemInfos()) {
                if ($entry.Attributes -band $reparse) { $skipped++; continue }
                if ($entry -is [IO.DirectoryInfo]) {
                    $stack.Push($entry)
                } else {
                    $null = [IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
                        $zip, $entry.FullName, ($prefix + $entry.Name), [IO.Compression.CompressionLevel]::Fastest)
                    $files++
                }
            }
        }
    } finally { $zip.Dispose() }
    @{ Files = $files; SkippedLinks = $skipped }
}

function Send-Blob {
    param([IO.Stream]$Stream, [uri]$UploadUri)
    Add-Type -AssemblyName System.Net.Http
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $handler = [Net.Http.HttpClientHandler]::new()
    $handler.AllowAutoRedirect = $false
    $client = [Net.Http.HttpClient]::new($handler)
    try {
        $client.Timeout = [TimeSpan]::FromMinutes(30)
        $client.DefaultRequestHeaders.Add('x-ms-version', '2021-12-02')
        $client.DefaultRequestHeaders.Add('x-ms-blob-type', 'BlockBlob')
        $client.DefaultRequestHeaders.Add('If-None-Match', '*')
        $content = [Net.Http.StreamContent]::new($Stream)
        $content.Headers.ContentLength = $Stream.Length
        $response = $client.PutAsync($UploadUri, $content).GetAwaiter().GetResult()
        try { return [int]$response.StatusCode }
        finally { $response.Dispose() }
    } finally {
        if ($content) { $content.Dispose() }
        $client.Dispose()
    }
}

function Write-Result {
    param([hashtable]$Result)
    # Keep the status safely within the 4 KiB output window, even for Unicode names.
    do {
        $json = ConvertTo-Json -InputObject $Result -Depth 4 -Compress
        $encoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($json))
        if ($encoded.Length -le 3600) { return "VMFILE=$encoded" }
        if ($Result.Matches.Count -le 1) { throw 'Path too long to report.' }
        $Result.More = $true
        $Result.Matches = @($Result.Matches[0..($Result.Matches.Count - 2)])
    } while ($true)
}

$stage = 'validating the request'
try {
    $data = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($Request)) | ConvertFrom-Json
    $stage = 'opening the selected path (check permissions and links)'
    $item = Get-LocalItem $data.Path
    if ($data.FindFile) {
        $stage = 'searching (check access to all subfolders)'
        if ($item -isnot [IO.DirectoryInfo]) { throw 'Invalid search root.' }
        $hits = @(Find-LocalFile $item $data.FindFile $data.Depth)
        if ($data.ListOnly -or $hits.Count -ne 1) {
            $paths = @($hits | Select-Object -First 5 -ExpandProperty FullName)
            Write-Result @{ Matches = $paths; More = ($hits.Count -gt 5) }
            return
        }
        $item = Get-LocalItem $hits[0].FullName
    }
    if (-not $PSCmdlet.ShouldProcess($item.FullName, 'Upload to a temporary private blob')) { return }
    $stream = $null
    try {
        $stage = 'opening the file for reading'
        if ($item -is [IO.DirectoryInfo]) {
            $stage = 'creating the ZIP (check free space, long paths and locked files)'
            $temp = [IO.Path]::Combine([IO.Path]::GetTempPath(), [IO.Path]::GetRandomFileName())
            if (-not $item.Parent -or $temp.StartsWith($item.FullName + '\',[StringComparison]::OrdinalIgnoreCase)) {
                throw 'Cannot archive a drive or include the temporary archive.'
            }
            $stream = [IO.FileStream]::new($temp, [IO.FileMode]::CreateNew, [IO.FileAccess]::ReadWrite,
                [IO.FileShare]::None, 65536, [IO.FileOptions]::DeleteOnClose)
            $report = Write-FolderZip $item $stream
            $report.IsZip = $true
        } else {
            $stream = [IO.File]::OpenRead($item.FullName)
            $report = @{ IsZip = $false; Files = 1; SkippedLinks = 0 }
        }
        $stage = 'checking the single upload limit of 5000 MiB'
        if ($stream.Length -gt 5000MB) { throw 'Too large.' }
        $report.Bytes = $stream.Length
        $report.Path = $item.FullName
        $stage = 'calculating the SHA-256 checksum'
        $stream.Position = 0
        $report.SHA256 = (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash
        $stream.Position = 0
        $stage = 'uploading to Blob Storage (check DNS, HTTPS and the storage firewall)'
        $status = Send-Blob $stream $data.UploadUri
        if ($status -ne 201) {
            $stage = "uploading to Blob Storage (HTTP $status, check storage access and expiry)"
            throw 'Upload rejected.'
        }
    } finally { if ($stream) { $stream.Dispose() } }
    Write-Result $report
} catch {
    # Never echo a URI, protected parameter, exception text or file contents.
    Write-Result @{ Failure = $stage; ErrorType = $_.Exception.GetBaseException().GetType().Name }
    exit 1
}
