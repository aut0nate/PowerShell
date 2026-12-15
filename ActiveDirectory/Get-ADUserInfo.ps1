<#
.SYNOPSIS
Look up directory accounts by their exact email address. Requires the ActiveDirectory module.
.EXAMPLE
.\ActiveDirectory\Get-ADUserInfo.ps1 -EmailAddress 'alex@example.org'
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position=0, ValueFromPipeline)]
    [ValidatePattern('^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$')]
    [string]$EmailAddress
)

process {
    $fields = 'DisplayName','EmailAddress','LockedOut','LastLogonDate','PasswordLastSet'
    Get-ADUser -LDAPFilter "(mail=$EmailAddress)" -Properties $fields -ErrorAction Stop |
        Select-Object DisplayName, DistinguishedName, EmailAddress, Enabled, LockedOut, LastLogonDate, PasswordLastSet
}
