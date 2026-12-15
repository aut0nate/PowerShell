<#
.SYNOPSIS
Return one CIM operating system, hardware and processor summary per Windows computer.
.EXAMPLE
'server01','server02' | .\Windows\Get-SystemInfo.ps1
#>
[CmdletBinding()]
param(
    [Parameter(Position=0, ValueFromPipeline)]
    [Alias('Host')][ValidateNotNullOrEmpty()][string[]]$ComputerName = 'localhost'
)

process {
    foreach ($target in $ComputerName) {
        $query = @{ErrorAction='Stop'}
        if ($target -notin 'localhost','.') { $query.ComputerName = $target }
        $os = Get-CimInstance -ClassName Win32_OperatingSystem @query
        $system = Get-CimInstance -ClassName Win32_ComputerSystem @query
        $cpu = @(Get-CimInstance -ClassName Win32_Processor @query)
        $page = @(Get-CimInstance -ClassName Win32_PageFileUsage @query)
        [pscustomobject]@{
            ComputerName = $os.CSName
            Domain = $system.Domain
            Manufacturer = $system.Manufacturer
            Model = $system.Model
            HypervisorPresent = $system.HypervisorPresent
            OS = $os.Caption
            SystemDevice = $os.SystemDevice
            SystemDirectory = $os.SystemDirectory
            Users = $os.NumberOfUsers
            Version = $os.Version
            Architecture = $os.OSArchitecture
            BuildNumber = $os.BuildNumber
            SystemDrive = $os.SystemDrive
            BootDevice = $os.BootDevice
            WindowsDirectory = $os.WindowsDirectory
            InstallDate = $os.InstallDate
            LastBootUpTime = $os.LastBootUpTime
            Processes = $os.NumberOfProcesses
            CPU = ($cpu.Name | Sort-Object -Unique) -join ', '
            CPUManufacturer = ($cpu.Manufacturer | Sort-Object -Unique) -join ', '
            CPUDescription = ($cpu.Description | Sort-Object -Unique) -join ', '
            ProcessorSockets = $cpu.Count
            Cores = ($cpu | Measure-Object NumberOfCores -Sum).Sum
            LogicalProcessors = $system.NumberOfLogicalProcessors
            TotalMemoryGiB = [math]::Round($os.TotalVisibleMemorySize / 1MB, 2)
            FreeMemoryGiB = [math]::Round($os.FreePhysicalMemory / 1MB, 2)
            TotalVirtualMemoryGiB = [math]::Round($os.TotalVirtualMemorySize / 1MB, 2)
            FreeVirtualMemoryGiB = [math]::Round($os.FreeVirtualMemory / 1MB, 2)
            PageFiles = $page.Name -join ', '
            PageFileGiB = [math]::Round(($page | Measure-Object AllocatedBaseSize -Sum).Sum / 1KB, 2)
        }
    }
}
