<#
.SYNOPSIS
Set one environment variable in one explicit scope. Defaults to the current process.
.DESCRIPTION
User and Machine scopes require Windows. Persistent changes apply to new processes.
Avoid passing secrets as command-line arguments. No value is printed.
.EXAMPLE
.\Windows\Set-EnvironmentVariable.ps1 -Name EDITOR -Value code -Scope User -WhatIf
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact='High')]
param(
    [Parameter(Mandatory)][ValidatePattern('^[^=\x00]+$')][string]$Name,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Value,
    [ValidateSet('Process','User','Machine')][string]$Scope = 'Process'
)

if ($Scope -ne 'Process' -and [Environment]::OSVersion.Platform -ne 'Win32NT') {
    throw 'Persistent environment variables require Windows.'
}
if ($PSCmdlet.ShouldProcess("$Scope environment variable '$Name'", 'Set value')) {
    [Environment]::SetEnvironmentVariable($Name, $Value, [EnvironmentVariableTarget]$Scope)
}
