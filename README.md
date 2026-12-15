# PowerShell admin tools

Choose a task below and run the linked script from the repository root. Each script takes its own parameters. Use `Get-Help` with a script path to see an example.

```powershell
Get-Help ./Files/Get-DirectorySize.ps1 -Examples
./Files/Get-DirectorySize.ps1 -Path . -Recurse
```

## Find a tool

### Windows inventory and maintenance

| Task | Script | Useful options |
| --- | --- | --- |
| Check the OS, boot time, CPU, memory and page files | [Get-SystemInfo](Windows/Get-SystemInfo.ps1) | `-ComputerName server01,server02` |
| Find fixed or removable drives with little free space | [Get-DiskInventory](Windows/Get-DiskInventory.ps1) | `-DriveType 3` for fixed disks, `2` for removable |
| Check free physical memory | [Get-MemoryUsage](Windows/Get-MemoryUsage.ps1) | `-WarningBelow 30 -CriticalBelow 10` |
| List recent Windows hotfixes | [Get-InstalledOSUpdates](Windows/Get-InstalledOSUpdates.ps1) | `-Latest 10` per computer |
| Identify installed .NET Framework profiles | [Get-DotNetFrameworkVersion](Windows/Get-DotNetFrameworkVersion.ps1) | Local Windows registry |
| Set one environment variable | [Set-EnvironmentVariable](Windows/Set-EnvironmentVariable.ps1) | `-Name EDITOR -Value code -Scope User -WhatIf` |
| Collect a Windows diagnostic bundle | [Export-NodeDiagnostics](Diagnostics/Export-NodeDiagnostics.ps1) | `-OutputFolder C:\Reports -MetricsDurationSec 10 -WhatIf` |

The first four tools default to the local computer. Remote queries need permission and a working CIM connection. [Windows hotfix inventory](https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-quickfixengineering) covers a subset of updates. Check the relevant Microsoft advisory before drawing a conclusion about a CVE.

### Files and storage

| Task | Script | Useful options |
| --- | --- | --- |
| Measure folder size and count files and subfolders | [Get-DirectorySize](Files/Get-DirectorySize.ps1) | `-Path . -Recurse` |
| Find files by size, path or modification date | [Get-FileInventory](Files/Get-FileInventory.ps1) | `-Path . -TopOnly` |
| Count files by extension | [Get-FileExtensionCount](Files/Get-FileExtensionCount.ps1) | `-Path . -IncludeHidden` |

All three tools accept literal paths. Hidden items are excluded by default. Inventory and extension counts include subfolders unless you pass `-TopOnly`. Sizes use binary units. Use `Bytes` when sorting precisely.

### Directory and cloud administration

| Task | Script | Requirements |
| --- | --- | --- |
| Find a directory account by email | [Get-ADUserInfo](ActiveDirectory/Get-ADUserInfo.ps1) | ActiveDirectory module and directory read access. See [directory queries](ActiveDirectory/README.md). |
| Report Azure Batch account and VM family quotas | [Get-AzBatchQuota](Azure/Get-AzBatchQuota.ps1) | [Azure CLI](https://learn.microsoft.com/en-us/cli/azure/batch/account) signed in to the chosen subscription. Only Excel export requires ImportExcel. |

### Network, security and dates

| Task | Script | Useful options |
| --- | --- | --- |
| Time a single HTTP or HTTPS request | [Measure-WebPageLoadTime](Network/Measure-WebPageLoadTime.ps1) | `-Url https://example.org/ -TimeoutSec 10` |
| Generate an alphanumeric password | [New-PSPassword](Security/New-PSPassword.ps1) | `-Length 32` returns a read-only SecureString |
| Calculate an absolute time interval | [Get-DateDifference](Utilities/Get-DateDifference.ps1) | `-Start '01/09/2025 09:00' -End '02/09/2025 10:30'` |

## Everyday commands

Run these in PowerShell. Use PowerShell 7 on macOS or Linux for the portable tools. For Windows administration, use Windows PowerShell 5.1 or PowerShell 7 with the required Windows modules available.

**Find the ten largest files**

```powershell
./Files/Get-FileInventory.ps1 -Path . |
    Sort-Object Bytes -Descending |
    Select-Object -First 10 FullName, SizeKiB, LastWriteTime
```

**Export a file list without overwriting an existing report**

```powershell
./Files/Get-FileInventory.ps1 -Path ./Files |
    Export-Csv -LiteralPath ./Inventory.csv -NoTypeInformation -NoClobber
```

**Check the latest hotfixes on this Windows computer**

```powershell
./Windows/Get-InstalledOSUpdates.ps1 -Latest 10 |
    Format-Table HostName, HotFixID, InstalledOn, Description -AutoSize
```

**Check Batch quotas for one resource group**

```powershell
./Azure/Get-AzBatchQuota.ps1 -Subscription 'Example subscription' -ResourceGroup 'example-group'
```

Pass `-OutputFile ./BatchQuotas.xlsx` for a new workbook. The script passes the subscription to each Azure CLI request. It leaves the active subscription and installed modules alone. With `-WhatIf`, quota queries still run and the workbook is skipped.

## Before changing a system

- Environment variables default to the current process. Preview changes with `-WhatIf`. Select `User` or `Machine` explicitly for persistent Windows settings. Machine scope can require elevation. Keep passwords out of command history.
- The diagnostics tool places a new report folder and ZIP under an existing destination. Use a private location outside this checkout. Process names, file paths and event data may identify people or systems. Review the contents before sharing.
- Provide `-WorkItemsRoot` to scan one local directory. The report records its latest write and lists the largest files only when the volume has less than `-LowSpaceGB` free. Keep the output outside that directory. Use `-IncludeEventMessages` or `-IncludeSystemInfo` only when needed. Missing performance counters produce a warning.
- Supply only a URL you intend to request. The web timer measures the HTTP response including its body and excludes browser rendering.

## Moving from the older layout

Use the script path directly. Many older files only defined functions when dot-sourced. Remove old dot-sourcing lines from profiles and scheduled jobs before switching paths.

| Previous entry | Where to look now |
| --- | --- |
| Get-DirSize, Get-FileInfo and Get-FileSize | Files. Get-FileInventory combines details and numeric sizes. Pipe to Export-Csv when needed. |
| Get-SysInfo and WMI Functions | Windows. Get-SystemInfo covers CPU and OS information. Get-DiskInventory covers disk queries. |
| Test-MemoryUsage and Get-SystemData | Get-MemoryUsage for a quick check or Export-NodeDiagnostics for a report. |
| AD Commands and Check-ADUserInfo | ActiveDirectory. The command reference is readable separately from the lookup tool. |
| Azure CLI, Date & Time and Get-WebPageLoadTime | Azure, Utilities and Network respectively. |
| New-PSPassword | The result is now a SecureString. Check consumers that previously expected plain text. |
