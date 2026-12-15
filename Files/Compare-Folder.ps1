#requires -Version 5.1

<#
.SYNOPSIS
Compare the files in two folders in a read-only, side-by-side browser view.
.DESCRIPTION
Compares relative paths and file contents, including hidden files and subfolders.
Prompts for missing paths. On Windows, press Enter at a prompt to browse.
The local link works once. Keep the browser tab open until you finish reviewing.
Treat the view as sensitive. Filtering does not redact the data sent to the browser.
.PARAMETER LeftPath
Original folder. Accepts a literal path.
.PARAMETER RightPath
New folder. Accepts a literal path.
.PARAMETER NoOpen
Print the local link and wait for you to open it on this PC.
.PARAMETER AsObject
Return file details without opening a browser. Includes filtered changes marked Ignored.
.EXAMPLE
.\Files\Compare-Folder.ps1
.EXAMPLE
.\Files\Compare-Folder.ps1 -LeftPath 'C:\Original' -RightPath 'C:\New'
#>
[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName='Browser')]
param(
    [Parameter(Position=0)][string]$LeftPath,
    [Parameter(Position=1)][string]$RightPath,
    [Parameter(ParameterSetName='Browser')][switch]$NoOpen,
    [Parameter(Mandatory, ParameterSetName='Objects')][switch]$AsObject
)

$ErrorActionPreference = 'Stop'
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

function Get-TextPreview {
    param([IO.FileInfo]$File)

    if (!$File) { return '' }
    # Exclude common uploads even if a binary happens to contain only printable bytes.
    if ($File.Extension -match '^\.(bin|dat|pdf|zip|gz|7z|rar|docx?|xlsx?|pptx?|dll|exe|png|jpe?g|gif|webp|ico|mp[34]|mov|woff2?)$') {
        return $null
    }
    $bytes = [IO.File]::ReadAllBytes($File.FullName)
    $encoding = [Text.UTF8Encoding]::new($false, $true)
    if ($bytes.Length -ge 2) {
        if ($bytes[0] -eq 255 -and $bytes[1] -eq 254) {
            $encoding = [Text.UnicodeEncoding]::new($false, $true, $true)
        } elseif ($bytes[0] -eq 254 -and $bytes[1] -eq 255) {
            $encoding = [Text.UnicodeEncoding]::new($true, $true, $true)
        }
    }
    try { $value = $encoding.GetString($bytes) }
    catch [Text.DecoderFallbackException] { return $null }
    if ($value -match '[\x00-\x08\x0B\x0C\x0E-\x1F]') { return $null }
    return ($value -replace '^\uFEFF', '' -replace '\r\n?', [string][char]10)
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

        if ($file.LeftBytes -gt 2MB -or $file.RightBytes -gt 2MB) {
            $file.Note = 'File exceeds the 2 MiB text preview limit.'
        } else {
            $before = Get-TextPreview $Left
            $after = Get-TextPreview $Right
            if ($null -eq $before -or $null -eq $after) {
                $file.Note = 'Binary file or unsupported text encoding.'
            } else {
                if ($Left -and $Right) {
                    if ($before.Equals($after)) { return }
                    $file.Ignored = (Get-FilteredText $before).Equals((Get-FilteredText $after))
                }
                $file.LeftText = $before
                $file.RightText = $after
            }
        }
    } catch {
        $file.Status = 'Error'
        $file.Note = $_.Exception.Message
    }
    return $file
}

function Show-ComparisonPage {
    param([string]$Page, [switch]$Manual)

    # Serve a single in-memory snapshot. No request is ever mapped to a file.
    $server = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
    try {
        $server.Start()
        $address = "127.0.0.1:$($server.LocalEndpoint.Port)"
        $route = '/' + [guid]::NewGuid().ToString('N')
        $url = "http://$address$route"
        Write-Information "Open once on this PC within two minutes: $url" -InformationAction Continue
        if (!$Manual) {
            try { Start-Process -FilePath $url }
            catch { Write-Warning 'Open the link manually in your browser.' }
        }
        $timer = [Diagnostics.Stopwatch]::StartNew()
        while ($timer.Elapsed.TotalSeconds -lt 120) {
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
                if (!$request.StartsWith("GET $route HTTP/1.1`r`n", [StringComparison]::Ordinal) -or
                    !$request.Contains("`r`nHost: $address`r`n")) { continue }

                $body = [Text.Encoding]::UTF8.GetBytes($Page)
                $header = @(
                    'HTTP/1.1 200 OK'
                    'Content-Type: text/html; charset=utf-8'
                    "Content-Length: $($body.Length)"
                    'Cache-Control: no-store'
                    'Referrer-Policy: no-referrer'
                    "Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src data:; frame-ancestors 'none'; base-uri 'none'; form-action 'none'"
                    'Connection: close'
                    '', ''
                ) -join "`r`n"
                $bytes = [Text.Encoding]::ASCII.GetBytes($header)
                $stream.Write($bytes, 0, $bytes.Length)
                $stream.Write($body, 0, $body.Length)
                return
            } finally { $client.Dispose() }
        }
        throw 'The local link expired. Run the comparison again to create a new view.'
    } finally { $server.Stop() }
}

$original = Get-ComparisonFolder $LeftPath 'Original (left)'
$updated = Get-ComparisonFolder $RightPath 'New (right)'
$leftIndex = Get-FileIndex $original
$rightIndex = Get-FileIndex $updated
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
}
if (!$PSCmdlet.ShouldProcess('Local browser', 'Share a single read-only comparison on this PC')) { return }

$data = @{
    left = $original.FullName
    right = $updated.FullName
    files = $files
    total = $paths.Count
    guid = $guidPattern
    hash = $hashPattern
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
<title>Folder comparison</title>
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
main { display:grid; grid-template-columns:clamp(265px,24vw,370px) minmax(0,1fr); min-height:0 }
aside,article { display:flex; flex-direction:column; min-height:0 }
aside { border-right:1px solid var(--rule); background:var(--paper) }
.filters { padding:16px; display:grid; gap:10px; border-bottom:1px solid var(--rule) }
.filters input,.filters select { min-width:0; width:100% }
.filters select { font-weight:600 }
#list,#diff { overflow:auto; flex:1 }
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
.split { display:grid; grid-template-columns:repeat(2,minmax(0,1fr)) }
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
@media (max-width:950px) {
  main { grid-template-columns:235px minmax(0,1fr) }
  header span { display:none }
  .file { font-size:13px; padding:10px 11px; gap:6px }
  .cell { font-size:12px }
  .line { padding:0 6px; min-width:3em }
  .toolbar,.source { padding:12px }
}
</style>
</head>
<body>
<header>
  <svg aria-hidden="true" width="33" height="28" viewBox="0 0 33 28" fill="none" stroke="#82dec2" stroke-width="2">
    <path d="M2 24V4h10l4 4h15v16zM16 9v15M5 16h8m7 0h8m-4-4v8"/>
  </svg>
  <h1>Folder comparison</h1><span>Read-only</span>
  <label class="toggle"><input id="reveal" type="checkbox">Show hashes and GUIDs</label>
</header>
<main>
  <aside>
    <div class="filters">
      <select id="status" aria-label="Filter by change"></select>
      <input id="query" type="search" placeholder="Find a file or folder" aria-label="Find a file or folder" autocomplete="off">
    </div>
    <nav id="list" aria-label="Files with differences"></nav>
  </aside>
  <article>
    <div class="row toolbar">
      <h2 id="title"></h2>
      <div class="nav">
        <span id="position" aria-live="polite"></span>
        <button id="prev" title="Previous file (up arrow)" aria-label="Previous file">&uarr;</button>
        <button id="next" title="Next file (down arrow)" aria-label="Next file">&darr;</button>
      </div>
    </div>
    <div class="split">
      <div class="source">
        <div class="row"><h3>Original</h3><span id="leftSize" class="size"></span></div>
        <div id="left" class="path"></div>
      </div>
      <div class="source">
        <div class="row"><h3>New</h3><span id="rightSize" class="size"></span></div>
        <div id="right" class="path"></div>
      </div>
    </div>
    <section id="diff" aria-label="Changed lines" tabindex="0"></section>
  </article>
</main>
<footer>
  <span id="summary"></span>
  <span>Local snapshot &middot; Run the script again to refresh</span>
</footer>
<script type="application/json" id="payload">__COMPARISON__</script>
<script>
'use strict';
const el = id => document.getElementById(id);
const report = JSON.parse(el('payload').textContent);
el('payload').remove();
el('left').textContent = report.left;
el('right').textContent = report.right;
const guid = new RegExp(report.guid,'gi'), hash = new RegExp(report.hash,'gi');
const reveal = el('reveal'), statusFilter = el('status'), query = el('query');
const list = el('list'), diff = el('diff');
let visible = [], selected;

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

function lines(value,other) {
  if (!value) return [];
  if (!reveal.checked) value = value.replace(guid,'\x00').replace(hash,'\x01');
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
  if (!a.length && !b.length) { message(diff,'Empty file','There is no text to display.'); return; }
  function* changes() {
    for (const [i,j,x,y] of gaps(a,b)) {
      for (let n=0; i+n<x || j+n<y; n++) {
        yield [i+n<x ? i+n : null, j+n<y ? j+n : null, n===0];
      }
    }
  }
  const rows = changes(), more = node('button','','Show more differences');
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

function show(index, move=false) {
  const file = visible[index];
  const previous = list.querySelector('[aria-current]');
  if (previous) previous.removeAttribute('aria-current');
  selected = file;
  diff.replaceChildren();
  diff.scrollTop = 0;
  el('prev').disabled = index<=0;
  el('next').disabled = index+1>=visible.length;
  el('position').textContent = file ? (index+1)+' / '+visible.length : '';
  el('title').textContent = file ? file.Path : 'Folder comparison';
  const size = n => n==null ? '' : n.toLocaleString('en-GB')+(n===1?' byte':' bytes');
  el('leftSize').textContent = file ? size(file.LeftBytes) : '';
  el('rightSize').textContent = file ? size(file.RightBytes) : '';
  if (!file) {
    const filtered = query.value || statusFilter.value;
    const hidden = report.files.some(f=>f.Ignored) && !reveal.checked;
    message(diff, filtered ? 'No matching files' : 'No differences to show',
      filtered ? 'Change the filter or search.' : hidden ? 'Select Show hashes and GUIDs to review filtered changes.' : 'The compared files match.');
    return;
  }
  const button = list.children[index];
  button.setAttribute('aria-current','true');
  if (move) {
    if (list.contains(document.activeElement)) button.focus({preventScroll:true});
    button.scrollIntoView({block:'nearest'});
  }
  if (file.Status==='Removed') el('rightSize').textContent = 'Not present';
  if (file.Status==='Added') el('leftSize').textContent = 'Not present';
  if (file.Note) {
    const title = {Changed:'File contents differ', Added:'New file', Removed:'File removed',
                   Skipped:'Comparison skipped', Error:'Could not compare file'};
    message(diff,title[file.Status],file.Note);
  } else renderText(file);
}

function refresh() {
  const available = report.files.filter(f=>reveal.checked || !f.Ignored);
  const term = query.value.trim().toLowerCase();
  const filter = statusFilter.value;
  statusFilter.replaceChildren();
  for (const key of ['','Changed','Added','Removed','Skipped','Error']) {
    const count = key ? available.filter(f=>f.Status===key).length : available.length;
    if (count || !key) statusFilter.add(new Option((key||'All differences')+' ('+count+')',key));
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
  const hidden = report.files.length-available.length;
  const issues = report.files.filter(f=>f.Status==='Skipped' || f.Status==='Error').length;
  el('summary').textContent = report.total+' paths compared  \u00b7  '+hidden+' filtered by identifier'+
      (issues ? '  \u00b7  '+issues+' skipped or unreadable' : '');
  show(Math.max(0,visible.indexOf(selected)),true);
}

function step(direction) {
  const index = visible.indexOf(selected)+direction;
  if (visible[index]) show(index,true);
}
el('prev').onclick = ()=>step(-1);
el('next').onclick = ()=>step(1);
query.oninput = statusFilter.onchange = reveal.onchange = refresh;
document.addEventListener('keydown',event=>{
  if (event.target.matches('input,select') || event.altKey || event.ctrlKey || event.metaKey) return;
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
