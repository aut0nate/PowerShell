<#
.SYNOPSIS
Measure an HTTP GET including the response body. This excludes browser rendering.
.EXAMPLE
.\Network\Measure-WebPageLoadTime.ps1 -Url https://example.org/
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position=0, ValueFromPipeline)]
    [ValidateScript({ $_.IsAbsoluteUri -and $_.Scheme -in 'http','https' -and !$_.UserInfo })]
    [uri]$Url,
    [ValidateRange(1,300)][int]$TimeoutSec = 30
)

process {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    try {
        $response = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec $TimeoutSec -ErrorAction Stop
    }
    finally { $timer.Stop() }
    [pscustomobject]@{
        Url = $Url.GetLeftPart([UriPartial]::Path)
        StatusCode = [int]$response.StatusCode
        Seconds = [math]::Round($timer.Elapsed.TotalSeconds, 4)
    }
}
