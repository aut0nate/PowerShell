#Requires -Version 5.1

<#
.SYNOPSIS
Check the local Windows computer for fixes associated with one or more CVEs.
.DESCRIPTION
Checks System.Web.dll versions for CVE-2026-142748 and Windows Server builds
for CVE-2026-105519 on supported systems. Other checks use CVE tags from the
configured Windows Update source. The script does not install updates or restart the computer.
Pending or unverified restart status makes the verdict UNKNOWN.
Only NOT PATCHED results include download links. Each result includes an advisory.
.PARAMETER Cve
One or more CVE identifiers. The default checks both the ASP.NET and IIS fixes.
.PARAMETER Offline
Use local rules only. Skip the Windows Update search and report UNKNOWN when
no rule applies. The local Windows Update restart flag is still checked.
.PARAMETER AsObject
Return one object per distinct CVE instead of the coloured console report.
.EXAMPLE
.\Security\Get-CvePatchStatus.ps1
.EXAMPLE
.\Security\Get-CvePatchStatus.ps1 -Cve CVE-2026-142748 -Offline
.EXAMPLE
.\Security\Get-CvePatchStatus.ps1 -Cve CVE-2026-142748,CVE-2026-105519 -AsObject
#>
[CmdletBinding()]
param(
    [Parameter(Position=0)]
    [ValidateNotNullOrEmpty()]
    [ValidatePattern('\ACVE-[0-9]{4}-[0-9]{4,}\z')]
    [string[]]$Cve = @('CVE-2026-142748', 'CVE-2026-105519'),
    [switch]$Offline,
    [switch]$AsObject
)

$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') {
    throw 'Get-CvePatchStatus requires Windows. Run it locally on the computer being checked.'
}

function Show-ReportHeading {
    Write-Host ('=' * 60) -ForegroundColor Cyan
    Write-Host 'WINDOWS CVE PATCH STATUS REPORT' -ForegroundColor Cyan
    Write-Host ('=' * 60) -ForegroundColor Cyan
    Write-Host "Checking $env:COMPUTERNAME | $($Cve -join ', ')" -ForegroundColor Cyan
}

function Show-CveResult {
    param($Result)
    $colour = @{'PATCHED' = 'Green'; 'NOT PATCHED' = 'Red'; 'UNKNOWN' = 'Yellow'}
    Write-Host ''
    Write-Host ('-' * 60) -ForegroundColor Cyan
    Write-Host "$($Result.Cve) | $($Result.Status)" -ForegroundColor $colour[$Result.Status]
    Write-Host ('-' * 60) -ForegroundColor Cyan
    foreach ($line in $Result.Evidence) { Write-Host $line }
    for ($i = 0; $i -lt $Result.KB.Count; $i++) {
        Write-Host ''
        Write-Host "Related update  : $($Result.KB[$i])" -ForegroundColor Cyan
        if ($i -ge $Result.Links.Count) { continue }
        if ($Result.Links[$i] -like 'https://support.microsoft.com/*') {
            Write-Host "Microsoft KB    : $($Result.Links[$i])"
        }
        else {
            Write-Host "Download        : $($Result.Links[$i])"
        }
    }
    Write-Host "Advisory        : $($Result.Advisory)"
}

if (!$AsObject) { Show-ReportHeading }
$os = Get-CimInstance -ClassName Win32_OperatingSystem
$build = [int]$os.BuildNumber
$reg = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
$revision = Get-ItemPropertyValue -LiteralPath $reg -Name UBR -ErrorAction SilentlyContinue
$buildText = if ($null -eq $revision) { "$build (revision unavailable)" } else { "$build.$revision" }
$restart = $null
try { $restart = (New-Object -ComObject Microsoft.Update.SystemInfo).RebootRequired }
catch { Write-Verbose 'Windows Update restart status is unavailable.' }
$checked = [datetime]::UtcNow

if (!$AsObject) {
    $pending = if ($null -eq $restart) { 'Unknown' } else { $restart }
    "Computer        : $env:COMPUTERNAME"
    "Windows         : $($os.Caption)"
    "Build           : $buildText"
    "Last Boot       : $($os.LastBootUpTime)"
    "Restart Pending : $pending"
    "Checked UTC     : $($checked.ToString('u'))"
}

# Minimum Windows Server revision and standard IIS update
$iisFix = @{
    14393 = @(9784, 'KB5143581')
    17763 = @(9625, 'KB5143582')
    20348 = @(6019, 'KB5143584')
    26100 = @(34034, 'KB5143580')
}

# Only confirmed Server 2025 Hotpatch builds that include the IIS fix.
$iisHotpatch = @{
    '26100.33922' = 'KB5143588'
    '26100.33923' = 'KB5143994'
}

# .NET updates for each build, ordered by 4.7.x or earlier, 4.8, 4.8.1
$netFix = @{
    14393 = @(5134786, 5137295, 0)
    17763 = @(5137290, 5137289, 0)
    19044 = @(0, 5137288, 5137285)
    19045 = @(0, 5137288, 5137285)
    20348 = @(0, 5137287, 5137284)
    26100 = @(0, 0, 5137282)
    26200 = @(0, 0, 5137282)
}

$scan = $null
foreach ($id in ($Cve | Sort-Object -Unique)) {
    $id = $id.ToUpperInvariant()
    $status = 'UNKNOWN'
    $evidence = @()
    $kbs = @()
    $source = 'Windows Update'
    try {
        if ($id -eq 'CVE-2026-142748' -and $netFix[$build]) {
            $source = 'System.Web.dll'
            $ndp = 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP'
            $release = Get-ItemPropertyValue "$ndp\v4\Full" -Name Release
            if ($release -ge 533320) { $column = 2 }
            elseif ($release -ge 528040) { $column = 1 }
            elseif ($release -ge 394802) { $column = 0 }
            else { throw 'Unsupported .NET Framework release.' }

            $number = $netFix[$build][$column]
            if (!$number) { throw 'No verified rule for this OS and .NET combination.' }
            $kbs = @("KB$number")
            $minimum = [ordered]@{
                'v4.0.30319' = @('4.7.4152.0', '4.8.4813.0', '4.8.9366.0')[$column]
            }
            if ((Test-Path "$ndp\v3.5") -and (Get-ItemProperty "$ndp\v3.5").Install -eq 1) {
                if ($build -eq 14393) {
                    $kbs += 'KB5134786'
                    throw 'Verify Server 2016 .NET 3.5 separately.'
                }
                $minimum['v2.0.50727'] = '2.0.50727.9192'
                if ($build -eq 17763) { $minimum['v2.0.50727'] = '2.0.50727.9077' }
            }

            $directories = @('Framework')
            if ([Environment]::Is64BitOperatingSystem) { $directories += 'Framework64' }
            $old = $false
            foreach ($dir in $directories) {
                foreach ($runtime in $minimum.Keys) {
                    $file = "$env:WINDIR\Microsoft.NET\$dir\$runtime\System.Web.dll"
                    $info = (Get-Item -LiteralPath $file).VersionInfo
                    if (!$info.FileMajorPart) { throw "Cannot read version of $file" }
                    $ver = [version]::new($info.FileMajorPart, $info.FileMinorPart, $info.FileBuildPart, $info.FilePrivatePart)
                    $evidence += "$dir $runtime | System.Web.dll $ver | Minimum $($minimum[$runtime])"
                    if ($ver -lt [version]$minimum[$runtime]) { $old = $true }
                }
            }
            if ($old) { $status = 'NOT PATCHED' } else { $status = 'PATCHED' }
        }
        elseif ($id -eq 'CVE-2026-105519' -and $os.ProductType -in 2, 3 -and $iisFix[$build]) {
            $source = 'Windows Server build'
            if ($null -eq $revision) { throw 'Windows build revision unavailable.' }
            $floor, $kb = $iisFix[$build]
            $kbs = @($kb)
            $evidence += "Installed build $build.$revision | Standard fix $build.$floor"
            if ($iisHotpatch[$buildText]) {
                $kbs = @($iisHotpatch[$buildText])
                $evidence = @("Windows Server 2025 Hotpatch $buildText | IIS fix KB5143588")
                $status = 'PATCHED'
            }
            elseif ($revision -ge $floor) { $status = 'PATCHED' }
            elseif (($build -eq 26100 -and $revision -gt 33922) -or
                    ($build -eq 20348 -and $os.Caption -match 'Azure')) {
                $evidence += 'Check the Hotpatch servicing branch.'
            }
            else { $status = 'NOT PATCHED' }
        }
        else {
            if ($Offline) {
                $source = 'No local rule'
                throw 'No local rule. Run without -Offline for Windows Update.'
            }
            if (!$scan) {
                if (!$AsObject) { 'Checking Windows Update. This can take several minutes...' }
                $searcher = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher()
                $searcher.IncludePotentiallySupersededUpdates = $false
                $scan = $searcher.Search("(IsInstalled=1 and Type='Software') or (IsInstalled=0 and Type='Software')")
            }
            if ($scan.ResultCode -ne 2) { throw 'Windows Update scan incomplete.' }
            $hits = @($scan.Updates | Where-Object {
                $_.CveIDs -contains $id -or $_.CveIDs -contains $id.Substring(4)
            })
            if (!$hits.Count) { throw 'No matching Windows Update metadata. Check the advisory.' }
            foreach ($update in $hits) {
                foreach ($number in $update.KBArticleIDs) {
                    if ($number -match '^(?:KB)?(\d{6,8})$') { $kbs += "KB$($Matches[1])" }
                }
            }
            $found = @($hits | Where-Object { $_.IsInstalled -eq $true })
            $evidence += "Windows Update reports $($found.Count) of $($hits.Count) matching updates installed."
            # A missing rollup may have an earlier fix installed. Keep that case inconclusive.
            $absent = @($hits | Where-Object {
                $_.IsInstalled -eq $false -and $_.IsPresent -eq $false -and
                $null -ne $_.SupersededUpdateIDs -and $_.SupersededUpdateIDs.Count -eq 0
            })
            if ($found.Count -eq $hits.Count) { $status = 'PATCHED' }
            elseif ($absent.Count -eq $hits.Count) { $status = 'NOT PATCHED' }
            else { $evidence += 'Check for superseding or partially installed fixes.' }
        }
    }
    catch {
        $status = 'UNKNOWN'
        $evidence += $_.Exception.Message
    }
    if ($restart -isnot [bool] -or $restart) {
        $status = 'UNKNOWN'
        $evidence += 'Restart pending or unverified. Confirm restart status and check again.'
    }

    $kbs = @($kbs | Sort-Object -Unique)
    $links = @()
    if ($status -eq 'NOT PATCHED') {
        $links = @(foreach ($kb in $kbs) {
            if ($kb -in $iisHotpatch.Values) {
                # These Hotpatch updates are available through Windows Update only.
                "https://support.microsoft.com/en-us/servicing/os/hotpatch/windows-server-2025/2026/$($kb.ToLowerInvariant())-windows-server-2025-security-update"
            }
            else {
                "https://www.catalog.update.microsoft.com/Search.aspx?q=$kb"
            }
        })
    }
    $result = [pscustomobject]@{
        ComputerName = $env:COMPUTERNAME
        Windows = $os.Caption
        Build = $buildText
        CheckedUtc = $checked
        LastBoot = $os.LastBootUpTime
        RestartPending = $restart
        Cve = $id
        Status = $status
        Source = $source
        Evidence = $evidence
        KB = $kbs
        Links = $links
        Advisory = "https://msrc.microsoft.com/update-guide/vulnerability/$id"
    }
    if ($AsObject) { $result }
    else { Show-CveResult -Result $result }
}

if (!$AsObject) {
    '=' * 60
    'CHECK COMPLETE'
    '=' * 60
}
