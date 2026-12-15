#requires -Version 5.1

<#
.SYNOPSIS
Compare two folders side by side. Optionally copy lines from Original to New.
.DESCRIPTION
Compares relative paths and file contents, including hidden files and subfolders.
Prompts for missing paths. On Windows, press Enter at a prompt to browse.
The local link works once. Keep the browser tab open until you finish reviewing.
By default you can review and copy lines from Original to New. Leave PowerShell
open until you select Finish Editing. Only Back Up and Save changes a file.
Ignore File hides a relative path for this comparison. Restore it under Ignored Files.
Download the printable Change Report before closing the tab to keep a record of saves.
Treat the view as sensitive. Filtering does not redact the data sent to the browser.
.PARAMETER LeftPath
Original folder. Accepts a literal path.
.PARAMETER RightPath
New folder. Accepts a literal path.
.PARAMETER NoOpen
Print the local link and wait for you to open it on this PC.
.PARAMETER ReadOnly
Open a snapshot without copy controls. The script ends once the page loads.
.PARAMETER AllowMerge
Retained for existing commands. Editing is now on by default. Passing
-AllowMerge:$false has the same effect as -ReadOnly.
.PARAMETER BackupDirectory
Existing private folder outside both trees, on the same drive as New.
Defaults to Compare-Folder\Backups under the user's local application data.
.PARAMETER AsObject
Return file details without opening a browser. Includes filtered changes marked Ignored.
.EXAMPLE
.\Files\Compare-Folder.ps1
.EXAMPLE
.\Files\Compare-Folder.ps1 -LeftPath 'C:\Original' -RightPath 'C:\New'
.EXAMPLE
.\Files\Compare-Folder.ps1 -ReadOnly
#>
[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName='Browser')]
param(
    [Parameter(Position=0)][string]$LeftPath,
    [Parameter(Position=1)][string]$RightPath,
    [Parameter(ParameterSetName='Browser')][switch]$NoOpen,
    [Parameter(ParameterSetName='Browser')][switch]$ReadOnly,
    [Parameter(ParameterSetName='Browser')][switch]$AllowMerge,
    [Parameter(ParameterSetName='Browser')][string]$BackupDirectory,
    [Parameter(Mandatory, ParameterSetName='Objects')][switch]$AsObject
)

$ErrorActionPreference = 'Stop'
if ($ReadOnly -and $AllowMerge) { throw 'Choose either -ReadOnly or -AllowMerge.' }
# Honour existing commands that explicitly pass -AllowMerge:$false.
$mergeEnabled = $PSCmdlet.ParameterSetName -eq 'Browser' -and !$ReadOnly -and
    (!$PSBoundParameters.ContainsKey('AllowMerge') -or $AllowMerge)
if ($BackupDirectory -and !$mergeEnabled) { throw 'Remove -BackupDirectory for a read-only comparison.' }

# Share these expressions with the browser. Never apply them to paths.
$guidPattern = '\b[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\b'
$hashPattern = '\b(?:[0-9a-f]{32}|[0-9a-f]{40}|[0-9a-f]{56}|[0-9a-f]{64}|[0-9a-f]{96}|[0-9a-f]{128})\b'

function Get-ComparisonFolder {
    param([string]$Path, [string]$Label)

    if ([string]::IsNullOrWhiteSpace($Path)) {
        $canBrowse = $env:OS -eq 'Windows_NT' -and [Environment]::UserInteractive -and
            [Threading.Thread]::CurrentThread.GetApartmentState() -eq 'STA'
        $prompt = "$Label folder path"
        if ($canBrowse) { $prompt += ' (press Enter to browse)' }
        $Path = (Read-Host $prompt).Trim().Trim('"').Trim("'")
        if (!$Path -and $canBrowse) {
            Add-Type -AssemblyName System.Windows.Forms
            $picker = [System.Windows.Forms.FolderBrowserDialog]::new()
            try {
                $picker.Description = "Select the $Label folder"
                $picker.ShowNewFolderButton = $false
                if ($picker.ShowDialog() -ne 'OK') { throw 'Folder selection cancelled.' }
                $Path = $picker.SelectedPath
            } finally { $picker.Dispose() }
        }
    }
    if (!$Path) { throw "A path is required for the $Label folder." }
    $item = Get-Item -LiteralPath $Path -Force
    if ($item -isnot [IO.DirectoryInfo]) { throw "Expected a folder at '$Path'." }
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw "Choose the actual $Label folder instead of a link or junction."
    }
    return $item
}

function Get-FileIndex {
    param([IO.DirectoryInfo]$Root)

    $files = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    $pending = [Collections.Generic.Stack[IO.DirectoryInfo]]::new()
    $pending.Push($Root)
    # Stop on incomplete enumeration. Otherwise an inaccessible tree could look deleted.
    while ($pending.Count) {
        $folder = $pending.Pop()
        foreach ($item in $folder.EnumerateFileSystemInfos()) {
            if ($item -is [IO.DirectoryInfo] -and !($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                $pending.Push($item)
            } else {
                $relative = $item.FullName.Substring($Root.FullName.Length).TrimStart([IO.Path]::DirectorySeparatorChar)
                $files.Add($relative, $item)
            }
        }
    }
    return $files
}

function Test-SameContent {
    param([IO.FileInfo]$Left, [IO.FileInfo]$Right)

    if ($Left.Length -ne $Right.Length) { return $false }
    $a = $b = $null
    try {
        $a = [IO.BinaryReader]::new($Left.OpenRead())
        $b = [IO.BinaryReader]::new($Right.OpenRead())
        do {
            $block = $a.ReadBytes(65536)
            if (![Linq.Enumerable]::SequenceEqual($block, $b.ReadBytes(65536))) { return $false }
        } while ($block.Length)
        return $true
    } finally {
        if ($a) { $a.Dispose() }
        if ($b) { $b.Dispose() }
    }
}

function Get-TextDocument {
    param([IO.FileInfo]$File)

    if (!$File) { return [pscustomobject]@{ Text = '' } }
    # Exclude common uploads even if a binary happens to contain only printable bytes.
    if ($File.Extension -match '^\.(bin|dat|pdf|zip|gz|7z|rar|docx?|xlsx?|pptx?|dll|exe|png|jpe?g|gif|webp|ico|mp[34]|mov|woff2?)$') {
        return $null
    }
    $bytes = [IO.File]::ReadAllBytes($File.FullName)
    $bom = $bytes.Length -ge 3 -and $bytes[0] -eq 239 -and $bytes[1] -eq 187 -and $bytes[2] -eq 191
    $encoding = [Text.UTF8Encoding]::new($bom, $true)
    if ($bytes.Length -ge 2) {
        if ($bytes[0] -eq 255 -and $bytes[1] -eq 254) {
            $encoding = [Text.UnicodeEncoding]::new($false, $true, $true)
        } elseif ($bytes[0] -eq 254 -and $bytes[1] -eq 255) {
            $encoding = [Text.UnicodeEncoding]::new($true, $true, $true)
        }
    }
    $offset = $encoding.GetPreamble().Length
    try { $value = $encoding.GetString($bytes, $offset, $bytes.Length - $offset) }
    catch [Text.DecoderFallbackException] { return $null }
    if ($value -match '[\x00-\x08\x0B\x0C\x0E-\x1F]') { return $null }
    # Only the comparison view normalises newlines. Keep the exact original for splicing.
    $stamp = $null
    if ($mergeEnabled) {
        $sha = [Security.Cryptography.SHA256]::Create()
        try { $stamp = [Convert]::ToBase64String($sha.ComputeHash($bytes)) }
        finally { $sha.Dispose() }
    }
    return [pscustomobject]@{
        Raw = $value
        Text = $value -replace '\r\n?', [string][char]10
        Encoding = $encoding
        Stamp = $stamp
    }
}

function Get-FilteredText {
    param([string]$Value)

    # Control characters cannot occur in a text preview, so these cannot match a real setting.
    return ($Value -replace $guidPattern, [string][char]0 -replace $hashPattern, [string][char]1)
}

function Compare-FilePair {
    param([string]$Path, $Left, $Right)

    $file = [pscustomobject]@{
        Path = $Path
        Status = 'Changed'
        LeftBytes = $null
        RightBytes = $null
        LeftText = $null
        RightText = $null
        Ignored = $false
        Note = ''
    }
    try {
        if (($Left -and ($Left.Attributes -band [IO.FileAttributes]::ReparsePoint)) -or
            ($Right -and ($Right.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
            $file.Status = 'Skipped'
            $file.Note = 'Link or junction. Its target was not read.'
            return $file
        }
        if ($Left) { $file.LeftBytes = $Left.Length } else { $file.Status = 'Added' }
        if ($Right) { $file.RightBytes = $Right.Length } else { $file.Status = 'Removed' }
        if ($Left -and $Right -and (Test-SameContent $Left $Right)) { return }

        $kind = $imageTypes[[IO.Path]::GetExtension($Path)]
        if ($kind) {
            $file.Note = 'Image'
            if (!$AsObject -and !$WhatIfPreference) {
                $file | Add-Member -NotePropertyName Images -NotePropertyValue @{
                    left = Get-ImagePreview $Left $kind
                    right = Get-ImagePreview $Right $kind
                }
            }
            return $file
        }
        if ($file.LeftBytes -gt 2MB -or $file.RightBytes -gt 2MB) {
            $file.Note = 'File exceeds the 2 MiB text preview limit.'
        } else {
            $before = Get-TextDocument $Left
            $after = Get-TextDocument $Right
            if ($null -eq $before -or $null -eq $after) {
                $file.Note = 'Binary file or unsupported text encoding.'
            } else {
                if ($Left -and $Right) {
                    if ($before.Text.Equals($after.Text)) { return }
                    $file.Ignored = (Get-FilteredText $before.Text).Equals((Get-FilteredText $after.Text))
                    if ($mergeEnabled) {
                        $editStates.Add($Path, @{ Left = $before.Stamp; Right = $after.Stamp; Revision = 0 })
                    }
                }
                $file.LeftText = $before.Text
                $file.RightText = $after.Text
            }
        }
    } catch {
        $file.Status = 'Error'
        $file.Note = $_.Exception.Message
    }
    return $file
}

function Get-MsmRelease {
    param($Index)

    $versions = [Collections.Generic.HashSet[string]]::new()
    $sources = [Collections.Generic.List[string]]::new()
    $incomplete = $false
    foreach ($name in $Index.psbase.Keys) {
        if ($name -notmatch '^(?:(?:.*[\\/])?bin[\\/])?MarvalSoftware\.ServiceDesk\.dll$') { continue }
        $sources.Add($name)
        $dll = $Index[$name]
        try {
            if ($dll.Attributes -band [IO.FileAttributes]::ReparsePoint) { $incomplete = $true; continue }
            # Read the file version resource without loading or running the assembly.
            $version = [Diagnostics.FileVersionInfo]::GetVersionInfo($dll.FullName).FileVersion
            if ($version -match '^\d+(?:\.\d+){2,3}$' -and $version -match '[1-9]') { $null = $versions.Add($version) }
            else { $incomplete = $true }
        } catch { $incomplete = $true }
    }
    $value = $null
    $label = 'Unknown'
    if ($versions.Count -gt 1) { $label = 'Mixed Versions' }
    elseif (!$incomplete -and $versions.Count -eq 1) {
        $value = $versions -join ''
        $label = "v$value"
    }
    $source = $sources -join ', '
    if (!$source) { $source = 'MarvalSoftware.ServiceDesk.dll was not found.' }
    return @{ value = $value; label = $label; source = $source }
}

function Get-ImagePreview {
    param([IO.FileInfo]$File, [string]$Kind)
    if (!$File) { return $null }
    if ($File.Length -gt 8MB) { return 'Image exceeds the 8 MiB preview limit.' }
    if ($File.Length -gt $imageBudget.Remaining) { return 'The 24 MiB image preview limit was reached.' }
    try {
        $bytes = [IO.File]::ReadAllBytes($File.FullName)
        $imageBudget.Remaining -= $bytes.Length
        return "data:image/$Kind;base64," + [Convert]::ToBase64String($bytes)
    } catch { return 'The image could not be read.' }
}


function Test-InFolder {
    param([string]$Path, [string]$Root)
    $separator = [IO.Path]::DirectorySeparatorChar
    return ($Path.TrimEnd($separator) + $separator).StartsWith(
        $Root.TrimEnd($separator) + $separator, [StringComparison]::OrdinalIgnoreCase)
}

function Assert-RegularPath {
    param([IO.FileSystemInfo]$Item)
    while ($Item) {
        $Item.Refresh()
        if (!$Item.Exists -or ($Item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw 'A path is missing or contains a link or junction. Run the comparison again.'
        }
        if ($Item -is [IO.FileInfo]) { $Item = $Item.Directory } else { $Item = $Item.Parent }
    }
}

function Get-LineUpdate {
    param([string]$Text, [string]$Original, [string]$Plan)

    # Row numbers refer to the two snapshots before the save. Walk the destination
    # once, keeping untouched spans and their exact terminators, even with mixed EOLs.
    $sourceLines = $Original.Split([char]10)
    $sourceCount = $sourceLines.Length
    if (!$Original.Length -or $Original.EndsWith([string][char]10)) { $sourceCount-- }
    $breaks = [regex]::Matches($Text, '\r\n|\r|\n')
    $count = $breaks.Count
    if ($Text.Length -and $Text -notmatch '[\r\n]\z') { $count++ }
    $defaultBreak = [Environment]::NewLine
    if ($breaks.Count) { $defaultBreak = $breaks[$breaks.Count - 1].Value }

    $output = [Text.StringBuilder]::new()
    $cursor = $nextTarget = $changes = 0
    $lastSource = -1
    foreach ($edit in $Plan.Split([char]10)) {
        if ($edit -cnotmatch '\A([0-9]{1,7}),([0-9]{1,7}),([ir])\z') { throw 'Invalid line selection.' }
        $source = [int]$Matches[1]
        $target = [int]$Matches[2]
        $insert = $Matches[3] -eq 'i'
        if ($source -le $lastSource -or $source -ge $sourceCount -or $target -lt $nextTarget -or
            $target -gt $count -or (!$insert -and $target -eq $count)) {
            throw 'Invalid or overlapping lines. Run the comparison again.'
        }
        $lastSource = $source
        $nextTarget = $target
        $start = 0
        if ($target -gt $breaks.Count) { $start = $Text.Length }
        elseif ($target) { $start = $breaks[$target-1].Index + $breaks[$target-1].Length }
        $null = $output.Append($Text, $cursor, ($start - $cursor))
        $cursor = $start
        $line = $sourceLines[$source]
        if (!$insert) {
            $cursor = $Text.Length
            if ($target -lt $breaks.Count) { $cursor = $breaks[$target].Index }
            if ($Text.Substring($start, ($cursor - $start)).Equals($line)) { throw 'The selected line already matches.' }
            $null = $output.Append($line)
            $nextTarget++
        } elseif ($target -gt $breaks.Count -or !$Text.Length) {
            if ($Text.Length -or $changes) { $null = $output.Append($defaultBreak) }
            $null = $output.Append($line)
        } else {
            $newline = $defaultBreak
            if ($target -lt $breaks.Count) { $newline = $breaks[$target].Value }
            $null = $output.Append($line).Append($newline)
        }
        $changes++
    }
    $null = $output.Append($Text, $cursor, ($Text.Length - $cursor))
    return $output.ToString()
}

function Assert-ValidXml {
    param([string]$Text)
    $settings = [Xml.XmlReaderSettings]::new()
    $settings.DtdProcessing = [Xml.DtdProcessing]::Prohibit
    $settings.XmlResolver = $null
    $reader = [Xml.XmlReader]::Create([IO.StringReader]::new($Text), $settings)
    try {
        $xml = [Xml.XmlDocument]::new()
        $xml.XmlResolver = $null
        $xml.Load($reader)
        foreach ($section in $xml.SelectNodes('//*[add[@key]]')) {
            $keys = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($setting in $section.SelectNodes('add[@key]')) {
                if (!$keys.Add($setting.GetAttribute('key'))) {
                    throw 'Duplicate setting key in the same section.'
                }
            }
        }
    } finally { $reader.Dispose() }
}

function Get-CheckedDocument {
    param([IO.FileInfo]$File, [string]$Stamp)
    Assert-RegularPath $File
    if ($File.Length -le 2MB) {
        $document = Get-TextDocument $File
        if ($document -and $document.Stamp -ceq $Stamp) { return $document }
    }
    throw 'A file has changed since the comparison. Run the script again before saving.'
}

function Set-ComparedLines {
    [CmdletBinding(SupportsShouldProcess)]
    param([int]$Id, [int]$Revision, [string]$Plan)

    # The browser supplies indexes only. Both paths and the unfiltered source text
    # come from the original comparison, never from an HTTP request body.
    if ($Id -lt 0 -or $Id -ge $files.Count) { throw 'Unknown file.' }
    $entry = $files[$Id]
    $state = $editStates[$entry.Path]
    if (!$mergeEnabled -or !$state -or $entry.Status -ne 'Changed' -or $entry.Note -or
        $state.Revision -ne $Revision) { throw 'This comparison is no longer editable. Run the script again.' }
    $left = $leftIndex[$entry.Path]
    $right = $rightIndex[$entry.Path]
    $from = Get-CheckedDocument $left $state.Left
    $to = Get-CheckedDocument $right $state.Right
    $newText = Get-LineUpdate -Text $to.Raw -Original $from.Text -Plan $Plan
    if ($newText.Equals($to.Raw)) { throw 'The destination already matches the selection.' }
    if ($right.Extension -in '.config','.xml') { Assert-ValidXml $newText }
    if ($to.Encoding.GetByteCount($newText) + $to.Encoding.GetPreamble().Length -gt 2MB) {
        throw 'The updated file would exceed the text preview limit.'
    }
    if (!$PSCmdlet.ShouldProcess($right.FullName, 'Back up and apply the reviewed lines')) {
        throw 'Save cancelled.'
    }

    $backupFolder = [IO.Directory]::CreateDirectory($backupRoot)
    Assert-RegularPath $backupFolder
    $unique = [guid]::NewGuid().ToString('N')
    $backup = [IO.Path]::Combine($backupRoot, "$(Get-Date -Format yyyyMMdd-HHmmss)-$unique-$($right.Name).bak")
    # Keep temporary copies of settings out of the application or website tree.
    $temp = [IO.Path]::Combine($backupRoot, ".$unique.tmp")
    $created = $false
    try {
        [IO.File]::Copy($right.FullName, $temp, $false)
        $created = $true
        [IO.File]::WriteAllText($temp, $newText, $to.Encoding)
        $written = Get-TextDocument ([IO.FileInfo]::new($temp))
        if (!$written -or !$written.Raw.Equals($newText)) { throw 'Could not verify the new text.' }
        # Check again just before replacing the destination and creating its backup together.
        $null = Get-CheckedDocument $left $state.Left
        $null = Get-CheckedDocument $right $state.Right
        if ([IO.File]::Exists($backup)) { throw 'The backup name already exists.' }
        [IO.File]::Replace($temp, $right.FullName, $backup)
        $created = $false
    } finally {
        if ($created -and [IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
    }
    $state.Revision++
    $state.Right = $written.Stamp
    $entry.RightText = $written.Text
    $right.Refresh()
    $entry.RightBytes = $right.Length
    Write-Information "Saved $($right.FullName). Backup: $backup" -InformationAction Continue
    return @{
        savedAt = [DateTime]::UtcNow.ToString('o')
        revision = $state.Revision
        text = $entry.RightText
        bytes = $entry.RightBytes
        backup = $backup
    }
}


function Show-ComparisonPage {
    param([string]$Page, [switch]$Manual)

    # Only merge mode keeps the listener open after the single page request.
    $server = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
    try {
        $server.Start()
        $address = "127.0.0.1:$($server.LocalEndpoint.Port)"
        $route = '/' + [guid]::NewGuid().ToString('N')
        $url = "http://$address$route"
        $loaded = $false
        $timeout = 120
        if ($mergeEnabled) {
            Write-Information 'Keep PowerShell open. Select Finish Editing or press Ctrl+C to stop.' -InformationAction Continue
        }
        Write-Information "Open once on this PC within two minutes: $url" -InformationAction Continue
        if (!$Manual) {
            try { Start-Process -FilePath $url }
            catch { Write-Warning 'Open the link manually in your browser.' }
        }
        $timer = [Diagnostics.Stopwatch]::StartNew()
        while ($timer.Elapsed.TotalSeconds -lt $timeout) {
            if (!$server.Pending()) { Start-Sleep -Milliseconds 100; continue }
            $client = $server.AcceptTcpClient()
            try {
                $stream = $client.GetStream()
                $stream.ReadTimeout = 2000
                $stream.WriteTimeout = 15000
                $buffer = [byte[]]::new(8192)
                $length = 0
                try {
                    do {
                        $count = $stream.Read($buffer, $length, $buffer.Length - $length)
                        $length += $count
                        $request = [Text.Encoding]::ASCII.GetString($buffer, 0, $length)
                    } while ($count -and $length -lt $buffer.Length -and !$request.Contains("`r`n`r`n"))
                } catch [IO.IOException] { continue }
                $headerEnd = $request.IndexOf("`r`n`r`n", [StringComparison]::Ordinal)
                if ($headerEnd -lt 0) { continue }
                $headerSize = $headerEnd + 4
                $request = $request.Substring(0, $headerSize)
                if (!$request.Contains("`r`nHost: $address`r`n")) { continue }
                $finish = $false
                if (!$loaded -and $request.StartsWith("GET $route HTTP/1.1`r`n", [StringComparison]::Ordinal)) {
                    $type = 'text/html'
                    $body = [Text.Encoding]::UTF8.GetBytes($Page)
                    $finish = !$mergeEnabled
                    $loaded = $true
                } elseif ($loaded -and $mergeEnabled -and
                    $request.Contains("`r`nOrigin: http://$address`r`n") -and
                    $request.Contains("`r`nX-Folder-Session: $sessionKey`r`n") -and
                    $request -cmatch "^POST $route/(finish|([0-9]{1,8})/([0-9]{1,8})/save) HTTP/1\.1\r\n") {
                    $type = 'application/json'
                    if ($Matches[1] -eq 'finish') {
                        $finish = $true
                        $result = @{ finished = $true }
                    } else {
                        try {
                            $id = [int]$Matches[2]
                            $revision = [int]$Matches[3]
                            # An ASCII edit record contains two indices and an insert or replace flag.
                            if ($request -notmatch '\r\nContent-Length: ([0-9]{1,8})\r\n') { throw 'Missing edit list.' }
                            $size = [int]$Matches[1]
                            $received = $length - $headerSize
                            if ($size -lt 5 -or $size -gt 40MB -or $received -gt $size) { throw 'Invalid edit list size.' }
                            $payload = [byte[]]::new($size)
                            [Array]::Copy($buffer, $headerSize, $payload, 0, $received)
                            while ($received -lt $size) {
                                $part = $stream.Read($payload, $received, $size - $received)
                                if (!$part) { throw 'Incomplete edit list.' }
                                $received += $part
                            }
                            $plan = [Text.Encoding]::ASCII.GetString($payload)
                            $result = Set-ComparedLines -Id $id -Revision $revision -Plan $plan
                        } catch { $result = @{ error = $_.Exception.Message } }
                    }
                    $body = [Text.Encoding]::UTF8.GetBytes(($result | ConvertTo-Json -Compress))
                } else { continue }
                $header = @(
                    'HTTP/1.1 200 OK'
                    "Content-Type: $type; charset=utf-8"
                    "Content-Length: $($body.Length)"
                    'Cache-Control: no-store'
                    'Referrer-Policy: no-referrer'
                    "Content-Security-Policy: default-src 'none'; connect-src 'self'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src data:; frame-ancestors 'none'; base-uri 'none'; form-action 'none'"
                    'Connection: close'
                    '', ''
                ) -join "`r`n"
                $bytes = [Text.Encoding]::ASCII.GetBytes($header)
                $stream.Write($bytes, 0, $bytes.Length)
                $stream.Write($body, 0, $body.Length)
                if ($finish) { return }
                $timeout = 900
                $timer.Restart()
            } finally { $client.Dispose() }
        }
        if ($loaded) { Write-Warning 'Editing closed after 15 minutes of inactivity.'; return }
        throw 'The local link expired. Run the comparison again to create a new view.'
    } finally { $server.Stop() }
}

$original = Get-ComparisonFolder $LeftPath 'Original (left)'
$updated = Get-ComparisonFolder $RightPath 'New (right)'
$sessionKey = $null
$backupRoot = $null
if ($mergeEnabled) {
    if ((Test-InFolder $updated.FullName $original.FullName) -or (Test-InFolder $original.FullName $updated.FullName)) {
        throw 'Choose two separate, non-overlapping folders for editing or use -ReadOnly to compare them.'
    }
    Assert-RegularPath $original
    Assert-RegularPath $updated
    if ($BackupDirectory) {
        $backupFolder = Get-ComparisonFolder $BackupDirectory 'Backup'
        Assert-RegularPath $backupFolder
        $backupRoot = $backupFolder.FullName
    } else {
        $localData = [Environment]::GetFolderPath('LocalApplicationData')
        if (!$localData) { throw 'Specify a private folder using -BackupDirectory or use -ReadOnly.' }
        $backupRoot = [IO.Path]::Combine($localData, 'Compare-Folder', 'Backups')
    }
    if ((Test-InFolder $backupRoot $original.FullName) -or (Test-InFolder $backupRoot $updated.FullName) -or
        [IO.Path]::GetPathRoot($backupRoot) -ne [IO.Path]::GetPathRoot($updated.FullName)) {
        throw 'Use -BackupDirectory with a private folder on the New drive outside both compared folders, or use -ReadOnly without -BackupDirectory.'
    }
    $sessionKey = [guid]::NewGuid().ToString('N')
    $editStates = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
}
$leftIndex = Get-FileIndex $original
$rightIndex = Get-FileIndex $updated
$leftVersion = Get-MsmRelease $leftIndex
$rightVersion = Get-MsmRelease $rightIndex
$imageTypes = @{
    '.jpg' = 'jpeg'; '.jpeg' = 'jpeg'; '.png' = 'png'; '.gif' = 'gif'; '.webp' = 'webp'
    '.bmp' = 'bmp'; '.ico' = 'x-icon'; '.avif' = 'avif'; '.svg' = 'svg+xml'
}
$imageBudget = @{ Remaining = 24MB }
$paths = [Collections.Generic.SortedSet[string]]::new([StringComparer]::Ordinal)
$paths.UnionWith($leftIndex.psbase.Keys)
$paths.UnionWith($rightIndex.psbase.Keys)

$files = [Collections.Generic.List[object]]::new()
$remaining = 32MB
$checked = $ignored = $issues = 0
foreach ($path in $paths) {
    if ((++$checked % 100) -eq 0) {
        Write-Progress -Activity 'Comparing files' -Status "$checked of $($paths.Count)" -PercentComplete (100 * $checked / $paths.Count)
    }
    $entry = Compare-FilePair $path $leftIndex[$path] $rightIndex[$path]
    if (!$entry) { continue }
    if ($AsObject) {
        $entry | Select-Object Path, Status, LeftBytes, RightBytes, Ignored, Note
        continue
    }
    if ($entry.Ignored) { $ignored++ }
    if ($entry.Status -in 'Skipped', 'Error') { $issues++ }
    # Apply the display budget only after comparing the text, even for filtered files.
    if ($null -ne $entry.LeftText) {
        $bytes = $entry.LeftBytes + $entry.RightBytes
        if ($bytes -le $remaining) {
            $remaining -= $bytes
        } else {
            $entry.LeftText = $entry.RightText = $null
            $entry.Note = 'The 32 MiB preview limit was reached. Compare the containing subfolders to see the text.'
        }
    }
    $files.Add($entry)
}
Write-Progress -Activity 'Comparing files' -Completed
if ($AsObject) { return }

[pscustomobject]@{
    Paths = $paths.Count
    Differences = $files.Count - $ignored - $issues
    Filtered = $ignored
    Issues = $issues
    OriginalMSM = $leftVersion.label
    NewMSM = $rightVersion.label
}
$operation = 'Open a read-only comparison'
if ($mergeEnabled) { $operation = 'Allow reviewed line copies from Original to New with a backup before each save' }
if (!$PSCmdlet.ShouldProcess('Local browser', $operation)) { return }

$data = @{
    left = $original.FullName
    right = $updated.FullName
    files = $files
    total = $paths.Count
    guid = $guidPattern
    hash = $hashPattern
    session = $sessionKey
    backups = $backupRoot
    leftVersion = $leftVersion
    rightVersion = $rightVersion
} | ConvertTo-Json -Depth 4 -Compress
# Keep file content out of executable markup, including text containing a closing script tag.
$data = $data.Replace('<', '\u003c')
$page = @'
<!doctype html>
<html lang="en-GB">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<link rel="icon" href="data:,">
<title>Folder Comparison</title>
<style>
:root {
  --ink:#172731; --muted:#566970; --rule:#d9e0df; --paper:#f5f7f6;
  --teal:#006b5b; --rust:#9a3b23; --font:"Cascadia Mono",Consolas,Menlo,monospace;
}
* { box-sizing:border-box }
body { margin:0; color:var(--ink); font:14px/1.45 "Segoe UI",Tahoma,sans-serif; height:100vh;
  display:grid; grid-template-rows:auto minmax(0,1fr) auto; min-width:720px }
button,input,select { font:inherit; color:inherit; accent-color:var(--teal) }
input,select,.nav button,#more { border:1px solid #bdccca; background:white; border-radius:5px; padding:7px 10px }
button,select,label { cursor:pointer }
button:disabled { opacity:.38; cursor:default }
button:hover:enabled { background:#edf3f2 }
:focus-visible { outline:3px solid #188eae; outline-offset:-3px }
header,footer,.row,.nav,.toggle { display:flex; align-items:center; gap:12px }
header { background:#152e35; color:white; padding:15px 22px }
h1,h2,h3,p { margin:0 }
h1 { font-weight:600; font-size:19px; letter-spacing:-.35px }
header span { color:#b9d3d2; font-size:13px; border-left:1px solid #557076; padding-left:14px }
.toggle { margin-left:auto; gap:8px; user-select:none }
.toggle input { width:17px; height:17px; accent-color:#76dfc1; margin:0 }
#finish { background:transparent; border:1px solid #84a7a8; color:white; padding:6px 10px; border-radius:5px }
#themeLabel { margin-left:6px }
.version { color:var(--muted); font-size:12px; font-weight:600; cursor:help }
#release { padding:3px 9px; border-radius:4px; color:#26604a; background:#def2e6; white-space:nowrap; font-weight:600; font-size:12px }
#release.different { background:#c41620; color:#fff }
article:has(#release.different) .version { color:#b5121b }
#release.unknown { background:#e7ecee; color:#4f5b60 }
.picture { min-width:0; margin:0; text-align:center; padding:16px; border-right:1px solid var(--rule) }
.canvas { padding:12px; display:grid; place-items:center; overflow:auto; min-height:270px;
  background:repeating-conic-gradient(var(--paper) 0 25%,transparent 0 50%) 0 0 / 22px 22px }
.canvas img { min-width:0; max-width:100%; max-height:48vh; cursor:zoom-in; object-fit:contain }
.canvas.zoom img { max-width:none; max-height:none; cursor:zoom-out; justify-self:start; align-self:start }
.canvas.zoom { max-height:52vh; grid-template-columns:max-content }
.picture figcaption { font:13px/1.5 var(--font); color:var(--muted); margin-top:10px }
#finish:hover { background:#2c4a51 }
main { display:grid; grid-template-columns:clamp(265px,24vw,370px) minmax(0,1fr); min-height:0 }
aside,article { display:flex; flex-direction:column; min-height:0 }
aside { border-right:1px solid var(--rule); background:var(--paper) }
.filters { padding:16px; display:grid; gap:10px; border-bottom:1px solid var(--rule) }
.filters input,.filters select { min-width:0; width:100% }
.filters select { font-weight:600 }
#list,#diff { overflow:auto; flex:1 }
#ignoredTools { padding:10px 12px; border-top:1px solid var(--rule); justify-content:space-between; gap:4px }
#ignoredTools[hidden] { display:none }
#ignoredTools button { background:transparent; border:0; padding:5px; color:var(--teal); font-weight:600; font-size:13px }
#ignoredTools button:hover { text-decoration:underline }
#ignoredTools:not([hidden]) + #changes { margin-top:0 }
#ignoredList { margin:16px 0; padding:0; max-height:50vh; overflow:auto; border-top:1px solid var(--rule) }
#ignoredList li { padding:9px 0; border-bottom:1px solid var(--rule); justify-content:space-between }
#ignoredList span { font:13px/1.5 var(--font); overflow-wrap:anywhere }
#ignoredDialog button { color:var(--teal); background:var(--paper); font-weight:600 }
#ignoredDialog button:hover { background:var(--rule) }
#changes { margin:12px; padding:9px 12px; color:var(--teal); background:transparent; border:1px solid var(--teal);
  font-weight:600; border-radius:5px }
#changes:hover:enabled { background:var(--rule) }
#changes:disabled { opacity:.65 }
#copyAll { margin-left:auto; white-space:nowrap; font-size:13px; font-weight:600; padding:7px 11px }
#copyAll,#download { color:white; background:var(--teal); border:1px solid transparent; border-radius:5px }
#copyAll:hover,#download:hover { background:#005549; color:white }
.dark #copyAll,.dark #download { color:#0c2026 }
.dark #copyAll:hover,.dark #download:hover { color:white }
#export { width:min(520px,90vw) }
#export label { display:block; font-weight:600; margin-top:18px }
#export input { vertical-align:middle }
#export .detail { margin-top:5px; color:var(--muted); font-size:13px }
#reviewRows { margin:16px 0 8px; overflow:auto; max-height:40vh; border:1px solid var(--rule) }
#reviewRows table { width:100%; border-collapse:collapse; table-layout:fixed }
#reviewRows th,#reviewRows td { padding:7px 10px; text-align:left; vertical-align:top; border-bottom:1px solid var(--rule) }
#reviewRows th { position:sticky; top:0; background:var(--paper); font-size:13px }
#reviewRows td { font:13px/1.5 var(--font); white-space:pre-wrap }
#reviewRows th:first-child { width:105px }
#reviewRows td:first-child { color:var(--muted); font:13px/1.5 "Segoe UI",sans-serif }
#reviewRows td:last-child { color:var(--teal) }
#moreReview { margin:8px }
.file { width:100%; background:transparent; border:0; text-align:left; padding:12px 15px;
  display:flex; align-items:center; gap:10px; border-bottom:1px solid var(--rule) }
.file[aria-current=true],.file[aria-current=true]:hover { box-shadow:inset 4px 0 var(--teal); background:#d8eee8 }
.filename { display:block; font-weight:600; overflow-wrap:anywhere; flex:1; min-width:0 }
.folder { display:block; font-weight:400; font-size:12px; color:var(--muted); margin-top:2px }
.badge { display:inline-block; font-weight:600; font-size:12px; line-height:1.6; padding:1px 7px;
  border-radius:4px; background:#ffedce; color:#825009; white-space:nowrap }
.Changed { background:#e0ebfc; color:#244f88 }
.Added { background:#d5f1e4; color:var(--teal) }
.Removed,.Error { background:#ffe2dc; color:var(--rust) }
.toolbar { padding:17px 20px; border-bottom:1px solid var(--rule); justify-content:space-between }
#title { font-size:17px; font-weight:600; overflow-wrap:anywhere }
.nav { white-space:nowrap; gap:5px }
#position { color:var(--muted); font-size:13px; font-variant-numeric:tabular-nums; margin-right:6px }
.nav button { padding:1px 11px; font-size:20px }
.nav #ignoreFile { font-size:13px; padding:7px 10px; margin-right:5px; font-weight:600 }
.split { display:grid; grid-template-columns:repeat(2,minmax(0,1fr)) }
.editable .split { grid-template-columns:minmax(0,1fr) 48px minmax(0,1fr) }
.editable .source:last-child { grid-column:3 }
.action { display:grid; place-items:center; border-right:1px solid var(--rule); background:var(--paper) }
.copy { background:#fff; color:var(--teal); border:1px solid #87b6ac; border-radius:5px;
  font:600 20px/1.2 "Segoe UI",sans-serif; margin:3px; width:36px }
.copy:hover:enabled,#save:hover:enabled { background:#005549; color:white }
#notice { padding:9px 16px; font-size:13px; background:#e4f4ec; overflow-wrap:anywhere }
#notice button { float:right; border:0; background:none; color:var(--teal) }
dialog { color:var(--ink); padding:22px; border:1px solid var(--rule); border-radius:10px; width:min(750px,90vw);
  max-height:90vh; box-shadow:0 20px 75px #142c3933; overflow-wrap:anywhere }
dialog::backdrop { background:#0a253266 }
dialog h2 { font-size:19px; margin-bottom:6px }
dialog h3 { font-size:13px; margin:16px 0 5px }
dialog pre { margin:0; white-space:pre-wrap; font:14px/1.55 var(--font); padding:10px;
  background:#fff0ec; max-height:20vh; overflow:auto; border-radius:4px }
dialog #incoming { background:#e8f8ef }
#incomingTitle { color:var(--teal) }
dialog p { margin-top:12px }
dialog .row { justify-content:flex-end; margin-top:20px }
dialog button { border:1px solid var(--rule); background:white; padding:8px 13px; border-radius:6px }
#save { background:var(--teal); color:white; font-weight:600 }
#problem { color:var(--rust); font-weight:600 }
.source { padding:14px 18px; background:#f8fafa; min-width:0; border-bottom:1px solid var(--rule) }
.source:first-child,.cell:first-child { border-right:1px solid var(--rule) }
h3 { font-size:14px; color:var(--rust); font-weight:650 }
.source:last-child h3 { color:var(--teal) }
.size { color:var(--muted); font:12px var(--font); margin-left:auto }
.path { margin-top:5px; font:12px/1.5 var(--font); overflow-wrap:anywhere; color:var(--muted) }
.cell { font:14px/1.65 var(--font); display:flex; min-width:0; padding:4px 0; background:#fff0ec }
.cell:last-child { background:#e8f8ef }
.cell.absent { background:repeating-linear-gradient(-45deg,#fafbfb,#fafbfb 5px,#f1f4f4 5px,#f1f4f4 6px) }
.line { min-width:4.4em; padding:0 12px; color:#8e5549; user-select:none; text-align:right; flex:none }
.cell:last-child .line { color:#28725b }
code { padding-right:14px; font:inherit; white-space:pre-wrap; overflow-wrap:anywhere; tab-size:4; min-width:0 }
mark { color:#511c10; background:#ffb9aa; border-radius:2px }
.cell:last-child mark { background:#99e3bb; color:#104435 }
.gap { border-top:6px solid white }
.message { padding:25px 20px; color:var(--muted); line-height:1.7; overflow-wrap:anywhere }
.message strong { color:var(--ink); display:block; font-size:16px }
#more { margin:14px auto; display:block }
#more[hidden] { display:none }
footer { background:var(--paper); border-top:1px solid var(--rule); font-size:12px; padding:9px 18px; color:var(--muted) }
footer span:last-child { margin-left:auto }
html.dark {
  color-scheme:dark; --ink:#e4efee; --muted:#b0c4ca; --rule:#35464d; --paper:#17252c;
  --teal:#77dec3; --rust:#ffa998; background:#101b21
}
.dark input,.dark select,.dark .nav button,.dark dialog,.dark #more,.dark #cancel,.dark .copy { background:#1f313a; border-color:#4c636c }
.dark header { background:#0c2026 }
.dark button:hover:enabled { background:#263e48 }
.dark .file[aria-current=true],.dark .file[aria-current=true]:hover,.dark #notice { background:#19453e }
.dark .source { background:#142229 }
.dark .cell,.dark dialog pre { background:#37242a }
.dark .cell:last-child,.dark dialog #incoming { background:#12352e }
.dark .cell.absent { background:repeating-linear-gradient(-45deg,#152329,#152329 5px,#1b2b32 5px,#1b2b32 6px) }
.dark .line { color:var(--rust) }
.dark .cell:last-child .line { color:var(--teal) }
.dark .gap { border-top-color:#101b21 }
.dark #save { color:#0c2026 }
.dark #save:hover:enabled { color:white }
.dark .copy:hover:enabled { background:#335953 }
.dark .Changed { background:#263e5e; color:#bad7ff }
.dark .Added,.dark #release { background:#215247; color:#a2eed3 }
.dark .Removed,.dark .Error { background:#5a322d; color:#ffc0b6 }
.dark #release.different { background:#d01b25; color:#fff; outline:1px solid #ff737a }
.dark article:has(#release.different) .version { color:#ff8389 }
.dark #release.unknown { background:#283940; color:#c5d7de }
@media (max-width:1120px) {
  .toolbar { gap:7px; padding:12px }
  .toolbar .nav { margin-left:auto }
  .nav button,#copyAll,.nav #ignoreFile { padding-inline:8px }
  .source .row { flex-wrap:wrap; gap:6px }
  header { padding:12px; gap:9px }
  header span { display:none }
}
@media (max-width:950px) {
  main { grid-template-columns:235px minmax(0,1fr) }
  header { flex-wrap:wrap; font-size:13px }
  h1 { font-size:16px }
  .file { font-size:13px; padding:10px 11px; gap:6px }
  .cell { font-size:12px }
  .line { padding:0 6px; min-width:3em }
  .toolbar,.source { padding:12px }
}
@media (max-width:925px) {
  .toolbar { flex-wrap:wrap }
  #title { flex:1 1 50% }
}
@media (min-width:926px) {
  #title { white-space:nowrap; overflow:hidden; text-overflow:ellipsis }
}
</style>
</head>
<body>
<header>
  <svg aria-hidden="true" width="33" height="28" viewBox="0 0 33 28" fill="none" stroke="#82dec2" stroke-width="2">
    <path d="M2 24V4h10l4 4h15v16zM16 9v15M5 16h8m7 0h8m-4-4v8"/>
  </svg>
  <h1>Folder Comparison</h1><span id="mode">Read-Only</span>
  <label class="toggle"><input id="reveal" type="checkbox">Show Hashes and GUIDs</label>
  <label class="toggle" id="themeLabel"><input id="theme" type="checkbox">Dark Mode</label>
  <button id="finish" hidden>Finish Editing</button>
</header>
<main>
  <aside>
    <div class="filters">
      <select id="status" aria-label="Filter by change"></select>
      <input id="query" type="search" placeholder="Find a File or Folder" aria-label="Find a File or Folder" autocomplete="off">
    </div>
    <nav id="list" aria-label="Files with differences"></nav>
    <div id="ignoredTools" class="row" hidden>
      <button id="manageIgnored" aria-haspopup="dialog">Ignored Files</button>
      <button id="undoIgnore" title="Restore the last ignored file">Undo</button>
    </div>
    <button id="changes" hidden disabled title="Available after the first successful save">Change Report (0)</button>
  </aside>
  <article>
    <div id="notice" role="status" hidden><button id="dismiss" aria-label="Dismiss notification">Dismiss</button><span></span></div>
    <div class="row toolbar">
      <h2 id="title"></h2>
      <span id="release"></span>
      <button id="copyAll" hidden></button>
      <div class="nav">
        <button id="ignoreFile" title="Hide this file for this comparison only">Ignore File</button>
        <span id="position" aria-live="polite"></span>
        <button id="prev" title="Previous file (up arrow)" aria-label="Previous file">&uarr;</button>
        <button id="next" title="Next file (down arrow)" aria-label="Next file">&darr;</button>
      </div>
    </div>
    <div class="split">
      <div class="source">
        <div class="row"><h3>Original</h3><span id="leftVersion" class="version"></span><span id="leftSize" class="size"></span></div>
        <div id="left" class="path"></div>
      </div>
      <div class="source">
        <div class="row"><h3>New</h3><span id="rightVersion" class="version"></span><span id="rightSize" class="size"></span></div>
        <div id="right" class="path"></div>
      </div>
    </div>
    <section id="diff" aria-label="Changed lines" tabindex="0"></section>
  </article>
</main>
<footer>
  <span id="summary"></span>
  <span id="sessionInfo">Local snapshot &middot; Run the script again to refresh</span>
</footer>
<dialog id="ignoredDialog" aria-labelledby="ignoredTitle">
  <h2 id="ignoredTitle">Ignored Files</h2>
  <p>These files are hidden for this comparison only. Restored files follow your current filters.</p>
  <ul id="ignoredList"></ul>
  <div class="row">
    <button id="closeIgnored" autofocus>Close</button>
    <button id="restoreAll">Restore All</button>
  </div>
</dialog>
<dialog id="review" aria-labelledby="question">
  <h2 id="question"></h2>
  <div id="destination" class="path"></div>
  <div id="singleReview">
    <h3 id="currentTitle"></h3>
    <pre id="current"></pre>
    <h3 id="incomingTitle"></h3>
    <pre id="incoming"></pre>
  </div>
  <div id="reviewRows" hidden>
    <table>
      <thead><tr><th>Change</th><th>Before in New</th><th>After in New</th></tr></thead>
      <tbody id="reviewBody"></tbody>
    </table>
    <button id="moreReview">Show More Changes</button>
  </div>
  <p id="scope"></p>
  <p>The previous file will be backed up in <strong id="backupFolder"></strong>.</p>
  <p id="problem" role="alert"></p>
  <div class="row">
    <button id="cancel" autofocus>Cancel</button>
    <button id="save">Back Up and Save</button>
  </div>
</dialog>
<dialog id="export" aria-labelledby="reportHeading">
  <h2 id="reportHeading">Change Report</h2>
  <p id="totals"></p>
  <p>Includes confirmed saves from this tab, file and backup paths, MSM versions and line numbers.</p>
  <label><input id="includeText" type="checkbox"> Include Before and After Lines</label>
  <p class="detail">Full lines may contain passwords and hidden identifiers. Keep the report private.</p>
  <p class="detail">Open the downloaded HTML to print or save as PDF. Download before closing this tab.</p>
  <div class="row">
    <button id="closeExport">Cancel</button>
    <button id="download">Download HTML</button>
  </div>
</dialog>
<script type="application/json" id="payload">__COMPARISON__</script>
<script>
'use strict';
const el = id => document.getElementById(id);
const report = JSON.parse(el('payload').textContent);
el('payload').remove();
const theme = el('theme');
theme.checked = matchMedia('(prefers-color-scheme: dark)').matches;
theme.onchange = ()=>document.documentElement.classList.toggle('dark',theme.checked);
theme.onchange();
function fullPath(root,file) {
  if (!file) return root;
  const separator = root.includes('\\') ? '\\' : '/';
  return root.replace(/[\\/]$/,'')+separator+file.Path;
}
for (const side of ['leftVersion','rightVersion']) {
  el(side).textContent = 'MSM '+report[side].label;
  el(side).title = report[side].source;
}
const release = el('release');
const known = report.leftVersion.value && report.rightVersion.value;
const sameVersion = known && report.leftVersion.value===report.rightVersion.value;
release.textContent = !known ? 'MSM Version Unverified' : sameVersion ? 'MSM Versions Match' : 'MSM Versions Differ';
release.className = !known ? 'unknown' : sameVersion ? '' : 'different';
release.title = 'Original: '+report.leftVersion.source+'\nNew: '+report.rightVersion.source;
const guid = new RegExp(report.guid,'gi'), hash = new RegExp(report.hash,'gi');
const reveal = el('reveal'), statusFilter = el('status'), query = el('query');
const list = el('list'), diff = el('diff');
let visible = [], selected;
// Keep manual choices separate from identifier filtering and the fixed PowerShell file indices.
const ignoredFiles = new Set();
const ignoredDialog = el('ignoredDialog');
el('ignoreFile').onclick = ()=>{
  if (!selected) return;
  const index = visible.indexOf(selected);
  ignoredFiles.add(selected);
  refresh(index);
  if (!selected) el('undoIgnore').focus();
};

function restoreFile(file) {
  ignoredFiles.delete(file);
  selected = file;
  refresh();
}

el('undoIgnore').onclick = ()=>restoreFile([...ignoredFiles].pop());
el('manageIgnored').onclick = ()=>{
  const items = el('ignoredList');
  items.replaceChildren();
  for (const file of ignoredFiles) {
    const row = node('li','row');
    const restore = node('button','','Restore');
    restore.setAttribute('aria-label','Restore '+file.Path);
    restore.onclick = ()=>{
      ignoredDialog.close();
      restoreFile(file);
    };
    row.append(node('span','',file.Path),restore);
    items.append(row);
  }
  ignoredDialog.showModal();
};
el('closeIgnored').onclick = ()=>ignoredDialog.close();
el('restoreAll').onclick = ()=>{
  ignoredDialog.close();
  ignoredFiles.clear();
  refresh();
};
let editing = Boolean(report.session);
const review = el('review');
const saves = [];
const copyAll = el('copyAll');
const sessionInfo = el('sessionInfo');
if (editing) {
  el('changes').hidden = false;
  el('mode').textContent = 'Original \u2192 New';
  el('finish').hidden = false;
  sessionInfo.textContent = 'Choose an arrow or Copy All. Keep PowerShell open.';
}
function notify(text) {
  el('notice').querySelector('span').textContent = text;
  el('notice').hidden = false;
}
el('dismiss').onclick = ()=>{ el('notice').hidden = true; };

async function send(action,plan) {
  const response = await fetch(location.pathname+'/'+action,{
    method:'POST', headers:{'X-Folder-Session':report.session}, redirect:'error', keepalive:action==='finish',
    body:plan?.map(p=>[p.source,p.target,p.insert?'i':'r'].join(',')).join('\n')
  });
  if (!response.ok) throw new Error('No confirmation');
  return response.json();
}

function endSession() {
  editing = false;
  el('mode').textContent = 'Read-Only';
  el('finish').hidden = true;
  sessionInfo.textContent = saves.length ? 'Editing closed. Download the report before closing this tab.' : 'Editing closed. Run the script again to refresh.';
  refresh();
}
el('finish').onclick = async ()=>{
  el('finish').disabled = true;
  try { await send('finish'); }
  catch { notify('Could not confirm closure. If PowerShell is still waiting, press Ctrl+C there.'); }
  endSession();
};
window.addEventListener('pagehide',()=>{ if (editing) send('finish').catch(()=>{}); });

function reviewLines(file,plan,original,updated) {
  const {source,target,insert} = plan[0];
  const bulk = plan.length>1;
  let offset=0;
  const details = plan.map(p=>{
    const line = p.target+1+offset;
    if (p.insert) offset++;
    return {line, source:p.source+1, previous:p.insert ? null : p.target+1,
            before:p.insert ? null : updated[p.target], after:original[p.source]};
  });
  const save = el('save'), cancel = el('cancel');
  el('destination').textContent = fullPath(report.right,file);
  el('question').textContent = bulk ? 'Copy All '+plan.length+' Lines to New?' :
      (insert ? 'Insert at Line ' : 'Replace Line ')+(target+1)+' in New?';
  el('singleReview').hidden = bulk;
  el('reviewRows').hidden = !bulk;
  el('scope').textContent = bulk ?
      'One save and one backup for this file. Lines only in New and filtered rows stay unchanged. Each copied line includes its full text.' :
      'The entire line will be copied, including any hidden identifiers.';
  el('reviewBody').replaceChildren();
  let index=0;
  function nextPreview() {
    const stop = Math.min(index+100,details.length);
    while (index<stop) {
      const detail = details[index++];
      const row = node('tr','');
      row.append(node('td','',(detail.previous===null?'Insert':'Replace')+' \u00b7 '+detail.line),
                 node('td','',detail.before ?? '\u2014'),node('td','',detail.after));
      el('reviewBody').append(row);
    }
    el('moreReview').hidden = index===details.length;
  }
  el('moreReview').onclick = nextPreview;
  if (bulk) nextPreview();
  el('currentTitle').textContent = !insert ? 'New \u00b7 Current Line '+(target+1) :
      target===updated.length ? 'New \u00b7 Append at the End' : 'New \u00b7 Insert Before This Line';
  el('current').textContent = updated[target] ?? '';
  el('current').hidden = target===updated.length;
  el('incomingTitle').textContent = 'Original \u00b7 Copy Line '+(source+1);
  el('incoming').textContent = original[source];
  el('backupFolder').textContent = report.backups;
  el('problem').textContent = known && !sameVersion ? 'MSM versions differ. Check that this setting applies to the new version.' : '';
  save.disabled = cancel.disabled = false;
  cancel.onclick = ()=>review.close();
  review.oncancel = e=>{ if (cancel.disabled) e.preventDefault(); };
  save.onclick = async ()=>{
    save.disabled = cancel.disabled = true;
    try {
      const result = await send([report.files.indexOf(file),file.revision||0,'save'].join('/'),plan);
      if (result.error) {
        el('problem').textContent = result.error;
        cancel.disabled = false;
        return;
      }
      file.revision = result.revision;
      file.RightText = result.text;
      file.RightBytes = result.bytes;
      file.matched = file.LeftText===file.RightText;
      file.Ignored = !file.matched && maskIdentifiers(file.LeftText)===maskIdentifiers(file.RightText);
      saves.push({path:file.Path,at:result.savedAt,backup:result.backup,details});
      el('changes').disabled = false;
      el('changes').title = 'Generate a printable report of confirmed saves';
      el('changes').textContent = 'Change Report ('+saves.length+')';
      review.close();
      notify('Saved '+file.Path+' in New. Backup: '+result.backup);
      refresh(visible.indexOf(file));
    } catch {
      review.close();
      endSession();
      notify('Save result unknown. Check the destination and PowerShell output before trying again.');
    }
  };
  review.showModal();
  el('reviewRows').scrollTop = 0;
}

function saveSummary() {
  const files = new Set(saves.map(s=>s.path)).size;
  let inserted=0, replaced=0;
  for (const save of saves) {
    for (const d of save.details) d.previous===null ? inserted++ : replaced++;
  }
  return [files+(files===1?' file':' files'), saves.length+(saves.length===1?' save':' saves'),
          inserted+' inserted',replaced+' replaced'].join(' \u00b7 ');
}

el('changes').onclick = ()=>{
  el('totals').textContent = saveSummary();
  el('includeText').checked = false;
  el('export').showModal();
};
el('closeExport').onclick = ()=>el('export').close();
el('download').onclick = ()=>{
  const includeText = el('includeText').checked;
  const now = new Date().toISOString();
  const title = (report.demo ? 'Simulated ' : '')+'Folder Change Report';
  const formatTime = new Intl.DateTimeFormat('en-GB',{dateStyle:'medium',timeStyle:'medium',timeZone:'UTC'});
  // Build a new script-free document. Never export the comparison payload or session key.
  const doc = document.implementation.createHTMLDocument(title);
  doc.documentElement.lang = 'en-GB';
  const charset = node('meta','');
  charset.setAttribute('charset','utf-8');
  doc.head.prepend(charset);
  const policy = node('meta','');
  policy.httpEquiv = 'Content-Security-Policy';
  policy.content = "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'";
  doc.head.append(policy,node('style','',
    'body{max-width:1050px;margin:36px auto;padding:0 22px;color:#162c34;font:15px/1.5 "Segoe UI",sans-serif;overflow-wrap:anywhere}'+
    'h1{border-top:5px solid #086856;padding-top:12px;margin-bottom:0}h2{font-size:18px;margin:26px 0 6px}'+
    'strong{font-size:18px;color:#086856}p{margin:4px 0}small{color:#435b63}table{width:100%;border-collapse:collapse;margin-top:12px;table-layout:fixed}'+
    'td,th{border:1px solid #becdce;text-align:left;padding:7px;vertical-align:top}th{background:#e7f1ed}td{white-space:pre-wrap}'+
    'table.full th:nth-child(-n+3){width:12%}table.full td:nth-child(n+4){font:13px/1.45 Consolas,monospace}'+
    '@media print{body{font-size:10pt;padding:0;margin:0}h2,p,thead{break-after:avoid}tr{break-inside:avoid}table.full td:nth-child(n+4){font-size:9pt}}'));
  const body = doc.body;
  body.append(node('h1','',title),node('small','','Generated '+formatTime.format(new Date(now))+' \u00b7 All times in UTC'),
              node('p','',report.demo ? 'Fictional data. No files were changed.' : 'Confirmed saves in this comparison.'),
              node('strong','',saveSummary()),
              node('p','','Original \u00b7 MSM '+report.leftVersion.label+' \u00b7 '+report.left),
              node('p','','New \u00b7 MSM '+report.rightVersion.label+' \u00b7 '+report.right),
              node('small','',includeText ? 'Includes full configuration lines. Keep this report private.' : 'File contents omitted.'));
  for (const [i,save] of saves.entries()) {
    body.append(node('h2','',(i+1)+'. '+save.path),node('p','','Saved '+formatTime.format(new Date(save.at))),
                node('p','','Destination: '+fullPath(report.right,{Path:save.path})),
                node('p','','Backup: '+save.backup));
    const table = node('table',includeText?'full':'');
    const header = table.createTHead().insertRow();
    const labels = ['Action','Original Line','New Line'];
    if (includeText) labels.push('Before','After');
    for (const label of labels) header.append(node('th','',label));
    const rows = table.createTBody();
    for (const item of save.details) {
      const row = rows.insertRow();
      const values = [item.previous===null?'Insert':'Replace',item.source,item.line];
      if (includeText) values.push(item.before ?? '\u2014',item.after);
      for (const value of values) row.insertCell().textContent = value;
    }
    body.append(table);
  }
  const link = node('a','');
  link.href = URL.createObjectURL(new Blob(['<!doctype html>\n',doc.documentElement.outerHTML],{type:'text/html;charset=utf-8'}));
  link.download = 'Folder-Changes-'+now.replace(/[:.]/g,'-')+'.html';
  el('export').append(link);
  link.click();
  link.remove();
  setTimeout(()=>URL.revokeObjectURL(link.href),30000);
  el('export').close();
};

function node(tag, cls, value = '') {
  const item = document.createElement(tag);
  item.className = cls;
  item.textContent = value;
  return item;
}

function message(parent, title, details) {
  const box = node('div','message');
  box.append(node('strong','',title), details);
  parent.append(box);
}

function maskIdentifiers(value) {
  return value.replace(guid,'\x00').replace(hash,'\x01');
}

function lines(value,other) {
  if (!value) return [];
  if (!reveal.checked) value = maskIdentifiers(value);
  if (value.endsWith('\n') && (!other || other.endsWith('\n'))) value = value.slice(0,-1);
  return value.split('\n');
}

function label(value) {
  return value.replace(/\x00/g,'[GUID]').replace(/\x01/g,'[hash]');
}

// Find common lines (or words) in order. Trim the equal ends first. Large
// regions are split at a shared line so the alignment table stays bounded.
function* common(a,b,i=0,j=0,endA=a.length,endB=b.length) {
  while (i<endA && j<endB && a[i]===b[j]) yield [i++,j++];
  const stop = endA;
  while (i<endA && j<endB && a[endA-1]===b[endB-1]) { endA--; endB--; }
  const rows = endA-i, cols = endB-j;
  if (rows && cols && rows*cols <= 1000000) {
    const w = cols+1, table = new Uint32Array((rows+1)*w);
    for (let r=rows-1; r>=0; r--) {
      for (let c=cols-1; c>=0; c--) {
        const k = r*w+c;
        table[k] = a[i+r]===b[j+c] ? table[k+w+1]+1 : Math.max(table[k+1],table[k+w]);
      }
    }
    let k = 0;
    while (i<endA && j<endB) {
      if (a[i]===b[j]) { yield [i++,j++]; k+=w+1; }
      else if (table[k+w]>=table[k+1]) { i++; k+=w; }
      else { j++; k++; }
    }
  } else if (rows && cols) {
    const centre = j + Math.floor(cols/2), near = new Map();
    for (let c=j; c<endB; c++) {
      const old = near.get(b[c]);
      if (old===undefined || Math.abs(c-centre)<Math.abs(old-centre)) near.set(b[c],c);
    }
    let x, y, best = Infinity;
    for (let r=i; r<endA; r++) {
      const c = near.get(a[r]);
      if (c===undefined) continue;
      const distance = Math.abs((r-i)/rows-.5) + Math.abs((c-j)/cols-.5);
      if (distance<best) { x=r; y=c; best=distance; }
    }
    near.clear();
    if (x!==undefined) {
      yield* common(a,b,i,j,x,y);
      yield [x,y];
      yield* common(a,b,x+1,y+1,endA,endB);
    }
  }
  while (endA<stop) yield [endA++,endB++];
}

function* gaps(a,b) {
  let i=0, j=0;
  for (const [x,y] of common(a,b)) {
    if (x>i || y>j) yield [i,j,x,y];
    i=x+1; j=y+1;
  }
  if (i<a.length || j<b.length) yield [i,j,a.length,b.length];
}

function highlightWords(left,right,before,after) {
  const tokens = value => value.match(/[a-zA-Z0-9]+|[ \t]+|[\s\S]/gu) || [];
  const a = tokens(before), b = tokens(after);
  let last=0;
  for (const [i,j,x,y] of gaps(a,b)) {
    const same = label(a.slice(last,i).join(''));
    left.append(same); right.append(same);
    if (i<x) left.append(node('mark','',label(a.slice(i,x).join(''))));
    if (j<y) right.append(node('mark','',label(b.slice(j,y).join(''))));
    last=x;
  }
  const same = label(a.slice(last).join(''));
  left.append(same); right.append(same);
}

function highlight(left,right,before,after) {
  if (before.length+after.length<20000) return highlightWords(left,right,before,after);

  // Keep the setting in view when a minified file has a long unchanged prefix or suffix.
  let start=0, end=0;
  const length = Math.min(before.length,after.length);
  while (start<length && before[start]===after[start]) start++;
  while (start+end<length && before[before.length-end-1]===after[after.length-end-1]) end++;
  const prefix = (start>120 ? '\u2026' : '')+label(before.slice(Math.max(0,start-120),start));
  const suffix = label(before.slice(before.length-end,before.length-end+120))+(end>120 ? '\u2026' : '');
  left.append(prefix); right.append(prefix);
  const a = before.slice(start,before.length-end), b = after.slice(start,after.length-end);
  if (a.length+b.length<20000) highlightWords(left,right,a,b);
  else {
    if (a) left.append(node('mark','',label(a)));
    if (b) right.append(node('mark','',label(b)));
  }
  left.append(suffix); right.append(suffix);
}

function renderText(file) {
  const a = lines(file.LeftText,file.RightText), b = lines(file.RightText,file.LeftText);
  const editable = editing && file.Status==='Changed';
  const raw = value=>value ? value.replace(/\n$/,'').split('\n') : [];
  const original = editable ? raw(file.LeftText) : [], updated = editable ? raw(file.RightText) : [];
  if (!a.length && !b.length) { message(diff,'Empty File','There is no text to display.'); return; }
  // Align named XML settings by key so an insertion next to a changed setting
  // cannot turn the neighbouring key into the proposed replacement.
  const xml = /\.(config|xml)$/i.test(file.Path);
  function identity(line) {
    const match = /^\s*<add\s+[^>]*?\bkey\s*=\s*(["'])(.*?)\1/i.exec(line);
    return match ? '\x02'+match[2] : line;
  }
  const keysA = xml ? a.map(identity) : a, keysB = xml ? b.map(identity) : b;
  function* block(i,j,x,y) {
    for (let n=0; i+n<x || j+n<y; n++) {
      const left = i+n<x ? i+n : null, right = j+n<y ? j+n : null;
      if (xml && left!==null && right!==null &&
          (keysA[left].startsWith('\x02') || keysB[right].startsWith('\x02'))) {
        yield [left,null,n===0,right];
        yield [null,right,false,y];
      } else yield [left,right,n===0,y];
    }
  }
  function* changes() {
    let i=0, j=0;
    for (const [x,y] of common(keysA,keysB)) {
      if (i<x || j<y) yield* block(i,j,x,y);
      if (a[x]!==b[y]) yield [x,y,true,y];
      i=x+1; j=y+1;
    }
    yield* block(i,j,a.length,b.length);
  }
  function lineEdit([i,j,,nextLine]) {
    const target = j===null ? nextLine : j;
    if (i===null || i>=original.length || target>updated.length || (j!==null && target===updated.length)) return null;
    return {source:i,target,insert:j===null};
  }
  if (editable) {
    // Use the same row mapping for single and batch saves, including pages not yet displayed.
    const plan = [];
    for (const row of changes()) {
      const edit = lineEdit(row);
      if (edit) plan.push(edit);
    }
    if (plan.length>1) {
      copyAll.textContent = 'Copy All ('+plan.length+') \u2192';
      copyAll.hidden = false;
      copyAll.onclick = ()=>reviewLines(file,plan,original,updated);
    }
  }
  const rows = changes(), more = node('button','','Show More Differences');
  more.id = 'more';
  diff.append(more);
  let current = rows.next();
  function addPage() {
    const fragment = document.createDocumentFragment();
    for (let k=0; k<250 && !current.done; k++, current=rows.next()) {
      const [i,j,gap] = current.value;
      const row = node('div',gap && (k || diff.firstChild!==more) ? 'split gap' : 'split');
      function cell(n) {
        const side = node('div',n===null ? 'cell absent' : 'cell');
        const code = node('code','');
        if (n!==null) side.append(node('span','line',n+1),code);
        row.append(side);
        return code;
      }
      const left = cell(i), right = cell(j);
      if (editable) {
        const slot = node('div','action');
        row.insertBefore(slot,row.lastChild);
        // An unpaired source line belongs immediately before the next common line.
        const edit = lineEdit(current.value);
        if (edit) {
          const button = node('button','copy','\u2192');
          button.title = 'Review copying Original line '+(i+1)+' to New line '+(edit.target+1);
          button.setAttribute('aria-label',button.title);
          button.onclick = ()=>reviewLines(file,[edit],original,updated);
          slot.append(button);
        }
      }
      if (i!==null && j!==null) {
        highlight(left,right,a[i],b[j]);
      } else {
        if (i!==null) left.append(node('mark','',label(a[i])));
        if (j!==null) right.append(node('mark','',label(b[j])));
      }
      fragment.append(row);
    }
    more.before(fragment);
    more.hidden = current.done;
  }
  more.onclick = addPage;
  addPage();
}

function renderImages(file) {
  const pair = node('div','split');
  for (const side of ['left','right']) {
    const figure = node('figure','picture');
    const canvas = node('div','canvas');
    const caption = node('figcaption','');
    const data = file.Images[side];
    if (data && data.startsWith('data:image/')) {
      const img = node('img','');
      img.alt = (side==='left' ? 'Original ' : 'New ')+file.Path;
      img.onload = ()=>{
        const dimensions = img.naturalWidth+' \u00d7 '+img.naturalHeight+' px';
        function zoom() {
          const enlarged = canvas.classList.toggle('zoom');
          caption.textContent = dimensions+(enlarged ? ' \u00b7 Click to Fit' : ' \u00b7 Click for Actual Size');
        }
        caption.textContent = dimensions+' \u00b7 Click for Actual Size';
        img.tabIndex = 0;
        img.onclick = zoom;
        img.onkeydown = event=>{ if (event.key==='Enter') zoom(); };
      };
      img.onerror = ()=>canvas.replaceChildren('Image preview unavailable.');
      canvas.append(img);
      img.src = data;
    } else canvas.textContent = data || 'Not Present';
    figure.append(canvas,caption);
    pair.append(figure);
  }
  diff.append(pair);
}

function show(index, move=false) {
  const file = visible[index];
  copyAll.hidden = true;
  copyAll.onclick = null;
  const previous = list.querySelector('[aria-current]');
  if (previous) previous.removeAttribute('aria-current');
  selected = file;
  el('ignoreFile').disabled = !file;
  document.querySelector('article').classList.toggle('editable',Boolean(editing && file && file.Status==='Changed' && !file.Note));
  diff.replaceChildren();
  diff.scrollTop = 0;
  el('prev').disabled = index<=0;
  el('next').disabled = index+1>=visible.length;
  el('position').textContent = file ? (index+1)+' / '+visible.length : '';
  el('title').textContent = file ? file.Path : 'Folder Comparison';
  el('title').title = file ? file.Path : '';
  el('left').textContent = fullPath(report.left,file);
  el('right').textContent = fullPath(report.right,file);
  const size = n => n==null ? '' : n.toLocaleString('en-GB')+(n===1?' byte':' bytes');
  el('leftSize').textContent = file ? size(file.LeftBytes) : '';
  el('rightSize').textContent = file ? size(file.RightBytes) : '';
  if (!file) {
    const filtered = query.value || statusFilter.value;
    if (ignoredFiles.size) {
      message(diff,filtered ? 'No Matching Files' : 'No Files Left to Review',
        (filtered ? 'Change the filter or search, or open ' : 'Open ')+'Ignored Files to restore hidden files.');
      return;
    }
    const hidden = report.files.some(f=>!f.matched && f.Ignored) && !reveal.checked;
    message(diff, filtered ? 'No Matching Files' : 'No Differences to Show',
      filtered ? 'Change the filter or search.' : hidden ? 'Select Show Hashes and GUIDs to review filtered changes.' : 'The compared files match.');
    return;
  }
  const button = list.children[index];
  button.setAttribute('aria-current','true');
  if (move) {
    if (list.contains(document.activeElement)) button.focus({preventScroll:true});
    button.scrollIntoView({block:'nearest'});
  }
  if (file.Status==='Removed') el('rightSize').textContent = 'Not Present';
  if (file.Status==='Added') el('leftSize').textContent = 'Not Present';
  if (file.Images) renderImages(file);
  else if (file.Note) {
    const title = {Changed:'File Contents Differ', Added:'New File', Removed:'File Removed',
                   Skipped:'Comparison Skipped', Error:'Could Not Compare File'};
    message(diff,title[file.Status],file.Note);
  } else renderText(file);
}

function refresh(fallback=0) {
  const remaining = report.files.filter(f=>!f.matched && !ignoredFiles.has(f));
  const available = remaining.filter(f=>reveal.checked || !f.Ignored);
  el('ignoredTools').hidden = !ignoredFiles.size;
  el('manageIgnored').textContent = 'Ignored Files ('+ignoredFiles.size+')';
  const term = query.value.trim().toLowerCase();
  const filter = statusFilter.value;
  statusFilter.replaceChildren();
  for (const key of ['','Changed','Added','Removed','Skipped','Error']) {
    const count = key ? available.filter(f=>f.Status===key).length : available.length;
    if (count || !key || key===filter) statusFilter.add(new Option((key||'All Differences')+' ('+count+')',key));
  }
  if ([...statusFilter.options].some(o=>o.value===filter)) statusFilter.value=filter;
  visible = available.filter(f=>(!statusFilter.value || f.Status===statusFilter.value) && f.Path.toLowerCase().includes(term));
  const fragment = document.createDocumentFragment();
  visible.forEach((file,index)=>{
    const button = node('button','file');
    const parts = file.Path.split(/[\\/]/);
    const name = node('span','filename',parts.pop());
    if (parts.length) name.append(node('span','folder',parts.join('/')));
    button.append(name,node('span','badge '+file.Status,file.Status));
    button.onclick = () => show(index);
    fragment.append(button);
  });
  list.replaceChildren(fragment);
  const hidden = remaining.length-available.length;
  const issues = remaining.filter(f=>f.Status==='Skipped' || f.Status==='Error').length;
  el('summary').textContent = report.total+' paths compared  \u00b7  '+hidden+' filtered by identifier'+
      (issues ? '  \u00b7  '+issues+' skipped or unreadable' : '');
  const index = visible.indexOf(selected);
  show(index>=0 ? index : Math.max(0,Math.min(fallback,visible.length-1)),true);
}

function step(direction) {
  const index = visible.indexOf(selected)+direction;
  if (visible[index]) show(index,true);
}
el('prev').onclick = ()=>step(-1);
el('next').onclick = ()=>step(1);
query.oninput = statusFilter.onchange = reveal.onchange = ()=>refresh();
document.addEventListener('keydown',event=>{
  if (document.querySelector('dialog[open]') || event.target.matches('input,select') || event.altKey || event.ctrlKey || event.metaKey) return;
  if (event.key==='ArrowUp' || event.key==='ArrowDown') {
    event.preventDefault();
    step(event.key==='ArrowUp' ? -1 : 1);
  }
});
refresh();
</script>
</body>
</html>
'@
Show-ComparisonPage -Page $page.Replace('__COMPARISON__', $data) -Manual:$NoOpen
