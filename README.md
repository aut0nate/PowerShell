<a name="top"></a>

# PowerShell Tools

[![PowerShell](https://img.shields.io/badge/%3E__-PowerShell-0078D4?style=flat&labelColor=012456)](https://learn.microsoft.com/powershell/)
![System administration](https://img.shields.io/badge/System%20administration-374B71?style=flat)

<a name="introduction"></a>

PowerShell Tools is a collection of standalone scripts for everyday system administration.

Choose a task below or [try a read-only folder size check](#test-locally). Run each command from the folder containing this README.

<a name="table-of-contents"></a>

## Contents

[Requirements](#requirements) · [Test Locally](#test-locally) · [Find a Tool](#find-a-tool) · [Security Notes](#security-notes) · [Moving from the Older Layout](#moving-from-the-older-layout) · [AI-Assisted Development](#ai-assisted-development) · [Contributions](#contributions)

<a name="features"></a>

### Browse by Task

- [Windows inventory and maintenance](#windows-inventory-and-maintenance) — inspect a PC or server, change settings and collect diagnostics.
- [Files and storage](#files-and-storage) — compare folders side by side, measure folders, find large files and export a file list.
- [Directory and cloud administration](#directory-and-cloud-administration) — look up Active Directory users, check Azure Batch quotas and download files from private Windows VMs.
- [Check Windows CVE patch status](#check-windows-cve-patch-status) — review the evidence for a specific fix.
- [Network, security and dates](#network-security-and-dates) — time a web request, generate a password or compare two dates.

## Requirements

- **Windows** — use Windows PowerShell 5.1 or PowerShell 7 with the Windows modules your chosen script needs.
- **macOS and Linux** — use PowerShell 7 for portable tasks such as measuring folders and comparing dates.
- **Active Directory and Azure** — see the [requirements for each service](#directory-and-cloud-administration).

[↑ Back to Top](#top) · [Contents](#contents)

## Test Locally

1. Open PowerShell in the repository root. Use `Get-Help` with any script path to read its examples.

    ```powershell
    Get-Help ./Files/Get-DirectorySize.ps1 -Examples
    ```

2. Measure the `Files` folder, including its subfolders.

    ```powershell
    ./Files/Get-DirectorySize.ps1 -Path ./Files -Recurse
    ```

    The result shows the folder path, file and subfolder counts, total bytes and size in MiB. This command leaves the files unchanged.

[↑ Back to Top](#top) · [Contents](#contents)

## Find a Tool

Select a script name to read its source. Expand an example to see the command.

### Windows inventory and maintenance

- [Get-SystemInfo](Windows/Get-SystemInfo.ps1) reports the OS, last boot, CPU, memory and page files.
- [Get-DiskInventory](Windows/Get-DiskInventory.ps1) shows capacity and free space. Use `-DriveType 3` for fixed disks or `2` for removable drives.
- [Get-MemoryUsage](Windows/Get-MemoryUsage.ps1) flags low memory. Set percentage thresholds with `-WarningBelow 30 -CriticalBelow 10`.
- [Get-InstalledOSUpdates](Windows/Get-InstalledOSUpdates.ps1) lists hotfixes, newest first. Use `-Latest 10` to limit results per computer.
- [Get-DotNetFrameworkVersion](Windows/Get-DotNetFrameworkVersion.ps1) lists .NET Framework versions and profiles from the local registry.
- [Set-EnvironmentVariable](Windows/Set-EnvironmentVariable.ps1) sets one variable for a process, user or machine.
- [Export-NodeDiagnostics](Diagnostics/Export-NodeDiagnostics.ps1) collects local process, event and performance data in a report and ZIP file.

The first four scripts default to the local computer. Remote queries need permission and a working CIM connection. For example, `Get-SystemInfo` accepts `-ComputerName server01,server02`.

<details>
<summary>List the ten most recent hotfixes</summary>

```powershell
./Windows/Get-InstalledOSUpdates.ps1 -Latest 10 |
    Format-Table HostName, HotFixID, InstalledOn, Description -AutoSize
```

The [Windows hotfix inventory](https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-quickfixengineering) covers only some updates. If a KB is missing, [check the CVE patch status](#check-windows-cve-patch-status) and review the Microsoft advisory.

</details>

<details>
<summary>Preview a change to an environment variable</summary>

```powershell
./Windows/Set-EnvironmentVariable.ps1 -Name EDITOR -Value code -Scope User -WhatIf
```

The default scope is the current process. On Windows, `User` and `Machine` persist for new processes. Machine-wide changes may require administrator rights.

</details>

<details>
<summary>Preview a diagnostic report and choose what to collect</summary>

Choose an existing private folder outside the repository. Replace `C:\Reports` with that path.

```powershell
./Diagnostics/Export-NodeDiagnostics.ps1 -OutputFolder C:\Reports -MetricsDurationSec 10 -WhatIf
```

- `-WhatIf` previews the operation. A full run creates a new report folder and ZIP file.
- `-WorkItemsRoot` scans one local folder and records the most recent file write. Keep the report outside that folder. The report lists the largest files only when free space falls below `-LowSpaceGB`.
- `-IncludeEventMessages` and `-IncludeSystemInfo` add extra detail. Missing performance counters produce a warning.

</details>



### Files and storage

- [Compare-Folder](Files/Compare-Folder.ps1) compares text and images side by side. Review and copy lines from Original to New, then download a printable change report. Use `-ReadOnly` to view differences without editing.
- [Get-DirectorySize](Files/Get-DirectorySize.ps1) measures a folder and counts its contents. Add `-Recurse` to include subfolders.
- [Get-FileInventory](Files/Get-FileInventory.ps1) lists paths, sizes and modification dates.
- [Get-FileExtensionCount](Files/Get-FileExtensionCount.ps1) counts files by extension.

All four accept literal paths. The comparison includes hidden files. The other three skip hidden items unless you use `-IncludeHidden`. The inventory and extension tools include subfolders by default. Use `-TopOnly` to limit either to the specified folder.

<details>
<summary>Compare Two Folders and Review Configuration Changes and Uploads</summary>

Run the script in Windows PowerShell 5.1 or PowerShell 7. Enter the original folder first and the new folder second. In a standard Windows desktop PowerShell session, press Enter at either prompt to choose a folder.

**Editing is available by default.** Leave PowerShell open until you select **Finish Editing**. The arrows and **Copy All** open a review. Files stay unchanged until you select **Back Up and Save**.

```powershell
.\Files\Compare-Folder.ps1
```

You can also supply either or both paths.

```powershell
.\Files\Compare-Folder.ps1 -LeftPath 'C:\Sites\Original' -RightPath 'C:\Sites\New'
```

1. In a modern browser such as Edge or Chrome, search by filename or subfolder, or filter by change. Use the up and down arrows to move between files.
2. Review the original on the left and the new version on the right. Only changed lines appear. The line numbers refer to the source files. For binary uploads, the view reports changes in content even when the sizes match.
3. Tick **Show Hashes and GUIDs** to check hidden changes. The filter masks hyphenated GUIDs and whole hexadecimal values of 32, 40, 56, 64, 96 or 128 characters in text. These can include genuine settings. Filenames, additions and removals stay visible.
4. Check the full paths above both previews. **Dark Mode** starts with your system preference. Click an image to toggle between fitting the pane and its actual size.
5. Select **Ignore File** to hide the selected path and move to the next difference. **Undo** brings back the last ignored file. Open **Ignored Files** below the list to restore a specific file or **Restore All**.

Ignoring a file applies only to this comparison, in both read-only and merge modes. Other files with the same name in different subfolders stay visible. Changing filters keeps ignored files hidden. Starting a fresh comparison clears the list. Ignoring a file leaves both folders and any confirmed saves in the report unchanged.

For MSM folders, the script checks the file version of `bin\MarvalSoftware.ServiceDesk.dll` under each tree. Hover over a version to see its source. **MSM Versions Match** means the detected Service Desk file versions agree. Missing, unreadable or conflicting evidence gives **MSM Version Unverified**. Check the other components and settings separately.

The comparison matches exact relative paths, including case. A rename appears as a removal and an addition. It ignores timestamps and empty folders. Check **Skipped** and **Error** for links and unreadable files.

The script compares UTF-8 and byte-order-marked UTF-16 as text up to 2 MiB per file. It ignores line ending and encoding differences in that text. On very long lines, an ellipsis marks omitted matching text.

Larger files and binary uploads use a byte comparison. The text preview budget is 32 MiB in total. Image previews support browser-readable PNG, JPEG, GIF, WebP, BMP, ICO, AVIF and SVG files up to 8 MiB each and 24 MiB in total.

Files beyond the preview limits still appear when changed.

**Keep the tab private.** The script sends the page once to a browser on this PC. The page contains previewed images and full text for previewed files, including filtered values and possible secrets. Download any change report you need before closing the tab. Run the script again for a fresh comparison.

- `-ReadOnly` opens a snapshot without copy controls. The script ends once the page loads.
- `-NoOpen` prints a local link for you to open within two minutes.
- `-WhatIf` compares the folders and returns counts without opening the view.
- `-AsObject` returns file details without text or a browser. Identifier-only changes have `Ignored` set to `True`.

</details>

<details>
<summary>Copy One or All Available Lines From Original to New</summary>

Try this on two separate test copies first. Saving changes the file at the **New** path immediately. If an application uses that file, check the setting and the impact before saving.

```powershell
.\Files\Compare-Folder.ps1
```

1. Choose Original first and New second. Leave PowerShell open. You can also pass `-LeftPath` and `-RightPath`.
2. Select the right arrow beside a line, or **Copy All** when two or more arrows are available. **Copy All** includes every available arrow in the selected file, including those beyond the first page. Lines only in New and differences hidden by the identifier filter stay in place.
3. Check the destination and review the insertions and replacements. Each copied line includes its full text, including any identifiers on that line. Select **Cancel** to leave the file alone or **Back Up and Save** to apply the selection in one save with one backup. Files drop out of the list when no visible differences remain. **Show Hashes and GUIDs** reveals any remaining identifier differences.
4. Keep the backup path shown in the page and PowerShell. Select **Finish Editing** when done. Editing closes after 15 minutes without a save request.

Existing commands with `-AllowMerge` still work. Passing `-AllowMerge:$false` opens the same snapshot as `-ReadOnly`.

Each save creates a separate copy of the previous file under `%LOCALAPPDATA%\Compare-Folder\Backups`. If New is on another drive, use `-BackupDirectory 'D:\PrivateBackups'` to select an existing private folder outside both trees on the same drive as New.

Backups may contain secrets. To undo a change, check the recorded path and restore the corresponding backup to the original **New** filename. Restoring a whole backup also reverses subsequent edits to that file.

The script rechecks both files before saving and preserves the destination encoding and line endings. It checks XML syntax and duplicate `<add key="...">` entries in `.config` and `.xml` files. These checks cannot tell whether a setting is right for the application. Images, one-sided files and files without text previews remain read-only. The script never copies from New to Original.

</details>

<details>
<summary>Download a Printable Change Report</summary>

1. After a successful save, select **Change Report** below the file list. The number on the button counts saves. A batch counts as one save.
2. The default report lists the folders, MSM versions, files, UTC save times, backup paths, actions and line numbers. Tick **Include Before and After Lines** only if you need the full contents of changed lines. These can contain credentials and hidden identifiers.
3. Select **Download HTML** and keep the file private. Open it in a browser and press **Ctrl+P** to print or save as PDF.

The report covers only saves confirmed in this tab, including files that have dropped out of the comparison. Cancelled and rejected changes are excluded. You can download the report after **Finish Editing**. Closing or refreshing the tab discards the session history.

</details>

<details>
<summary>Find the ten largest files</summary>

```powershell
./Files/Get-FileInventory.ps1 -Path . |
    Sort-Object Bytes -Descending |
    Select-Object -First 10 FullName, SizeKiB, LastWriteTime
```

Sort by `Bytes` for an exact comparison. `SizeKiB` is rounded for display.

</details>

<details>
<summary>Export a file list to CSV without overwriting an existing report</summary>

```powershell
./Files/Get-FileInventory.ps1 -Path ./Files |
    Export-Csv -LiteralPath ./Inventory.csv -NoTypeInformation -NoClobber
```

If `Inventory.csv` already exists, `-NoClobber` stops the export. Choose a new filename to keep both reports.

</details>



### Directory and cloud administration

- [Get-ADUserInfo](ActiveDirectory/Get-ADUserInfo.ps1) finds an account by exact email address. You need the ActiveDirectory module and directory read access.
- [Get-AzBatchQuota](Azure/Get-AzBatchQuota.ps1) reports Azure Batch account and VM family quotas. Sign in to the [Azure CLI](https://learn.microsoft.com/en-us/cli/azure/batch/account) with access to the subscription.
- [Receive-AzVMFile](Azure/Receive-AzVMFile.ps1) downloads a file or zipped folder from an Azure Windows VM. Use the [download and search guide](Azure/README.md) for Azure CLI permissions, storage and examples.

See the [Active Directory guide](ActiveDirectory/README.md) for account status, group membership and export examples.

<details>
<summary>Look up an Active Directory user by email</summary>

```powershell
./ActiveDirectory/Get-ADUserInfo.ps1 -EmailAddress 'alex@example.org'
```

</details>

<details>
<summary>Check Batch quotas for one resource group or export them to Excel</summary>

```powershell
./Azure/Get-AzBatchQuota.ps1 -Subscription 'Example subscription' -ResourceGroup 'example-group'
```

The script passes your subscription to each query and leaves the active subscription unchanged. Add `-OutputFile ./BatchQuotas.xlsx` to create a new workbook. Only the Excel export requires the ImportExcel module.

**With `-WhatIf`, the Azure queries still run.** The script skips writing the workbook.

</details>



### Check Windows CVE patch status

Run [Get-CvePatchStatus](Security/Get-CvePatchStatus.ps1) on the Windows computer you want to check. It reports one result per vulnerability (CVE) with supporting evidence and a Microsoft advisory. It never installs patches or restarts Windows.

```powershell
./Security/Get-CvePatchStatus.ps1
```

The default check covers `CVE-2026-142748` and `CVE-2026-105519`. **Review any `UNKNOWN` result.** A pending or unverified restart can cause this verdict.

<details>
<summary>Check one CVE, supply a list or work offline</summary>

Choose one command.

```powershell
# Check one CVE
./Security/Get-CvePatchStatus.ps1 -Cve CVE-2026-142748

# Pass multiple CVEs as a comma-separated list
./Security/Get-CvePatchStatus.ps1 -Cve CVE-2026-142748,CVE-2026-105519

# Use local rules only and skip the Windows Update search
./Security/Get-CvePatchStatus.ps1 -Offline
```

</details>

<details>
<summary>Show only results that need attention</summary>

```powershell
./Security/Get-CvePatchStatus.ps1 -AsObject |
    Where-Object Status -ne 'PATCHED' |
    Select-Object ComputerName, Cve, Status, KB, Evidence
```

`-AsObject` returns one PowerShell object per distinct CVE. The filter prints nothing when every result is `PATCHED`.

</details>

<details>
<summary>Interpret the verdicts and check the evidence</summary>

| Verdict | Meaning |
| --- | --- |
| `PATCHED` | The checked files or OS build meet the fix level, or Windows Update reports all matching updates installed. |
| `NOT PATCHED` | A checked version is below the fix level, or Windows Update reports all matching fixes absent without a conflicting rollup. |
| `UNKNOWN` | Evidence is incomplete or conflicting, or restart status is pending or unverified. |

On supported systems, the script uses two local rules.

- For [CVE-2026-142748](https://msrc.microsoft.com/update-guide/vulnerability/CVE-2026-142748), it compares `System.Web.dll` versions against the [.NET Framework update](https://learn.microsoft.com/en-us/dotnet/framework/release-notes/2026/12-08-december-cumulative-update).
- For [CVE-2026-105519](https://msrc.microsoft.com/update-guide/vulnerability/CVE-2026-105519), it checks Windows Server builds. On Server 2025, the [standard IIS fix](https://support.microsoft.com/en-us/servicing/os/windows-server/2026/12/kb5143580-windows-server-2025-security-update) starts at `26100.34034`. Hotpatch builds [26100.33922 (KB5143588)](https://support.microsoft.com/en-us/servicing/os/hotpatch/windows-server-2025/2026/kb5143588-windows-server-2025-security-update) and [26100.33923 (KB5143994)](https://support.microsoft.com/en-us/servicing/os/hotpatch/windows-server-2025/2026/kb5143994-windows-server-2025-security-update) both include the IIS fix.

Without a matching local rule, the script searches the configured Windows Update source for [CVE tags](https://learn.microsoft.com/en-us/windows/win32/api/wuapi/nf-wuapi-iupdate2-get_cveids). This can take several minutes. Missing tags or an offline check without a local rule give `UNKNOWN`.

Only `NOT PATCHED` results show download links. For `PATCHED` and `UNKNOWN`, the report keeps the advisory and any relevant KB numbers, and `-AsObject` returns an empty `Links` array. Check the product, release and architecture before downloading a package from the Microsoft Update Catalog.

</details>



### Network, security and dates

- [Measure-WebPageLoadTime](Network/Measure-WebPageLoadTime.ps1) times an HTTP GET including the response body. It excludes browser rendering.
- [New-PSPassword](Security/New-PSPassword.ps1) generates an alphanumeric password as a read-only `SecureString`.
- [Get-DateDifference](Utilities/Get-DateDifference.ps1) returns the absolute interval between UK dates. Omit `-End` to compare with the current local time.

<details>
<summary>Time a web request, generate a password or compare dates</summary>

Run the command you need. The first sends a real request, so use only a URL you intend to contact.

```powershell
./Network/Measure-WebPageLoadTime.ps1 -Url https://example.org/ -TimeoutSec 10
```

```powershell
$secret = ./Security/New-PSPassword.ps1 -Length 32
```

```powershell
./Utilities/Get-DateDifference.ps1 -Start '01/09/2025 09:00' -End '02/09/2025 10:30'
```

The date example returns 1 day, 1 hour and 30 minutes.

</details>

[↑ Back to Top](#top) · [Contents](#contents)

## Security Notes

- Preview changes with `-WhatIf` where supported. Check the scope and destination before removing it.
- Keep passwords out of command history. `New-PSPassword` returns a `SecureString`, so check any scripts that expect plain text.
- Store diagnostic reports and directory exports outside the repository. Review process names, file paths and event data before sharing them.

[↑ Back to Top](#top) · [Contents](#contents)

## Moving from the Older Layout

<details>
<summary>Find a replacement for an older script or function</summary>

Older tools often defined functions when you loaded them with a dot and a space. Update profiles and scheduled jobs to call the new scripts directly by path.

| Previous entry | Current tool |
| --- | --- |
| `Get-DirSize` | [Get-DirectorySize](Files/Get-DirectorySize.ps1) |
| `Get-FileInfo`, `Get-FileSize` | [Get-FileInventory](Files/Get-FileInventory.ps1) with numeric sizes and optional CSV export |
| `Get-SysInfo`, WMI Functions | [Get-SystemInfo](Windows/Get-SystemInfo.ps1) and [Get-DiskInventory](Windows/Get-DiskInventory.ps1) |
| `Test-MemoryUsage`, `Get-SystemData` | [Get-MemoryUsage](Windows/Get-MemoryUsage.ps1) and [Export-NodeDiagnostics](Diagnostics/Export-NodeDiagnostics.ps1) |
| AD Commands, `Check-ADUserInfo` | [Directory examples](ActiveDirectory/README.md) and [Get-ADUserInfo](ActiveDirectory/Get-ADUserInfo.ps1) |
| Azure CLI | [Get-AzBatchQuota](Azure/Get-AzBatchQuota.ps1) |
| Date & Time | [Get-DateDifference](Utilities/Get-DateDifference.ps1) |
| `Get-WebPageLoadTime` | [Measure-WebPageLoadTime](Network/Measure-WebPageLoadTime.ps1) |
| `New-PSPassword` | [New-PSPassword](Security/New-PSPassword.ps1) now returns a `SecureString` |

</details>

[↑ Back to Top](#top) · [Contents](#contents)

## AI-Assisted Development

[AGENTS.md](AGENTS.md) explains how coding agents should work on these tools, including compatibility checks and offline testing with synthetic data.

[↑ Back to Top](#top) · [Contents](#contents)

## Contributions

Ideas, fixes and new examples are welcome. Open an issue or submit a pull request with the PowerShell version, operating system and a reproducible example using fictional data.

[↑ Back to Top](#top) · [Contents](#contents)
