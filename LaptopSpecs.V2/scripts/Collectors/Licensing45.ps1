# Only the allowlisted projection crosses the provider boundary. Never serialize a CIM row.
function Select-InstalledLicense45($Products,[string]$Edition) {
    if($Edition -notmatch '^[a-z0-9]{1,64}$'){return}
    $matchesForEdition=@(foreach($p in $Products){
        if(!$p -or $p.ApplicationID -ne '55c92734-d682-4d71-983e-d6ec3f16059f' -or
            $p.LicenseIsAddon -ne $false -or $p.Name -notmatch '^Windows(?:\(R\))?,\s*(.+?) edition$'){continue}
        $sku=$Matches[1]
        if($p.LicenseFamily){$sku=$p.LicenseFamily}
        if($sku -eq $Edition){$p}
    })
    $installed=@($matchesForEdition | Where-Object {$_.PartialProductKey})
    if($installed.Count){$matchesForEdition=$installed}
    if(!$matchesForEdition.Count){return}
    if($matchesForEdition.Count -ne 1){return [pscustomobject]@{Selection='Ambiguous';Count=$matchesForEdition.Count}}
    $p=$matchesForEdition[0]
    $channel=switch -Regex ("$($p.ProductKeyChannel) $($p.Description)"){
        'VOLUME[:_ ]KMSCLIENT|KMS_CLIENT|Volume:GVLK' {'KMS';break}
        'VOLUME[:_ ]MAK' {'MAK';break}
        '\bOEM[:_ ]' {'OEM';break}
        '\bRETAIL\b' {'Retail';break}
        '\bVOLUME[:_ ]' {'Volume';break}
        default {'Unknown'}
    }
    $status=if([string]$p.LicenseStatus -match '^[0-6]$'){[int]$p.LicenseStatus}
    $minutes=if([string]$p.GracePeriodRemaining -match '^\d{1,10}$'){[long]$p.GracePeriodRemaining}
    [pscustomobject]@{Selection='Installed edition';Edition=$Edition;LicenseStatus=$status;Channel=$channel;RemainingMinutes=$minutes}
}

function Read-InstalledLicense45([string]$Edition) {
    if($Edition -notmatch '^[a-z0-9]{1,64}$'){return}
    # Include unkeyed rows of the installed family on a fresh installation.
    $filter="ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f' AND (LicenseFamily='$Edition' OR PartialProductKey IS NOT NULL)"
    $rows=Get-CimInstance -ClassName SoftwareLicensingProduct -Filter $filter -OperationTimeoutSec 7 -ErrorAction Stop -Property ApplicationID,Name,LicenseFamily,LicenseStatus,LicenseIsAddon,Description,ProductKeyChannel,GracePeriodRemaining,PartialProductKey
    Select-InstalledLicense45 $rows $Edition
}

function Read-OemPresence45 {
    $service=@(Get-CimInstance -ClassName SoftwareLicensingService -Property OA3xOriginalProductKey -OperationTimeoutSec 5 -ErrorAction Stop)
    if($service.Count -ne 1 -or !$service[0].PSObject.Properties['OA3xOriginalProductKey']){return}
    if([string]::IsNullOrWhiteSpace($service[0].OA3xOriginalProductKey)){'Not detected'}else{'Detected'}
}

function Get-LicenseFailure45($Exception) {
    if($Exception -is [TimeoutException] -or $Exception.NativeErrorCode -eq 'OperationTimeout' -or $Exception.Message -match 'time[ -]?out|timed out|deadline'){return 'Timeout'}
    'Failed'
}
