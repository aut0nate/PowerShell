<#
.SYNOPSIS
Generate a random alphanumeric password as a read-only SecureString.
.EXAMPLE
$secret = .\Security\New-PSPassword.ps1 -Length 32
#>
[CmdletBinding()]
[OutputType([System.Security.SecureString])]
param([ValidateRange(12,256)][int]$Length = 24)

$alphabet = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz'
# Only use complete sets of indices so that every character has equal probability.
$limit = 256 - (256 % $alphabet.Length)
$random = [System.Security.Cryptography.RandomNumberGenerator]::Create()
$buffer = [byte[]]::new(64)
$result = [System.Security.SecureString]::new()
try {
    while ($result.Length -lt $Length) {
        $random.GetBytes($buffer)
        foreach ($value in $buffer) {
            if ($value -ge $limit) { continue }
            $result.AppendChar($alphabet[$value % $alphabet.Length])
            if ($result.Length -eq $Length) { break }
        }
    }
    $result.MakeReadOnly()
    $result
}
finally {
    [array]::Clear($buffer, 0, $buffer.Length)
    $random.Dispose()
}
