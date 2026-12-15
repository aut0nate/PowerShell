# Active Directory administration

Run the command you need in a session with the ActiveDirectory module and permission to read the relevant directory. Replace the example identity and search base. Keep directory exports private.

## Account lookup

Use the [email lookup script](Get-ADUserInfo.ps1) from the repository root.

```powershell
./ActiveDirectory/Get-ADUserInfo.ps1 -EmailAddress 'alex@example.org'
```

For an account name, request only the fields needed.

```powershell
Get-ADUser -Identity 'alex' -Properties EmailAddress, LastLogonDate |
    Select-Object Name, Enabled, EmailAddress, LastLogonDate
```

## Account status

```powershell
Search-ADAccount -UsersOnly -LockedOut
Search-ADAccount -UsersOnly -AccountDisabled
Search-ADAccount -UsersOnly -PasswordExpired
Search-ADAccount -UsersOnly -AccountInactive -TimeSpan (New-TimeSpan -Days 90) |
    Select-Object Name, LastLogonDate
```

## Membership and organisational units

```powershell
Get-ADPrincipalGroupMembership -Identity 'alex' | Select-Object Name, GroupScope
Get-ADGroupMember -Identity 'Support' | Select-Object Name, SamAccountName, ObjectClass
Get-ADOrganizationalUnit -Filter * | Select-Object Name, DistinguishedName
```

## Computer inventory

```powershell
$base = 'OU=Workstations,DC=example,DC=org'
Get-ADComputer -SearchBase $base -Filter * -Properties OperatingSystem, LastLogonDate |
    Select-Object Name, OperatingSystem, LastLogonDate, Enabled
```

## Domain and replication health

```powershell
$domain = Get-ADDomain
$domain | Select-Object DNSRoot, DomainMode, InfrastructureMaster, RIDMaster, PDCEmulator
Get-ADDomainController -Filter * | Select-Object HostName, OperatingSystem
Get-ADReplicationFailure -Scope Domain -Target $domain.DNSRoot
Get-ADReplicationPartnerMetadata -Scope Domain -Target $domain.DNSRoot
```

## Export users in one organisational unit

```powershell
$base = 'OU=Support,DC=example,DC=org'
Get-ADUser -SearchBase $base -Filter * -Properties EmailAddress |
    Select-Object Name, SamAccountName, EmailAddress, Enabled |
    Export-Csv -LiteralPath 'C:\Reports\SupportUsers.csv' -NoTypeInformation -NoClobber
```

[Back to the tools index](../README.md)
