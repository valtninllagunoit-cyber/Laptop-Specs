function Get-GraphicsTopology {
    try {
        if (!('InspectionGraphicsTopology' -as [type])) {Add-Type -Path (Join-Path $PSScriptRoot 'GraphicsTopology.cs')}
        $adapters=@([InspectionGraphicsTopology]::Read())
        [pscustomobject]@{Method='DXCore IsHardware / IsIntegrated / HardwareID';CollectedAt=(Get-Date).ToUniversalTime().ToString('o');Status=$(if ($adapters.Count) {'Reported'} else {'Unavailable'});Adapters=$adapters;Error=$null}
    } catch {[pscustomobject]@{Method='DXCore';CollectedAt=(Get-Date).ToUniversalTime().ToString('o');Status='Unavailable';Adapters=@();Error=$_.Exception.Message}}
}
function Get-ReportedGraphicsRoles($Graphics) {
    foreach ($adapter in @($Graphics.Adapters)) {
        if ($null -eq $adapter) {continue}
        $role='Requires Verification';$method='No unique hardware-ID match to supported DXCore properties'
        if ($adapter.PNPDeviceID -match '(?i)VEN_([0-9a-f]{4})&DEV_([0-9a-f]{4})&SUBSYS_([0-9a-f]{8})') {
            $vendor=[convert]::ToUInt32($Matches[1],16);$device=[convert]::ToUInt32($Matches[2],16);$subsystem=[convert]::ToUInt32($Matches[3],16)
            $matches=@($Graphics.Topology.Adapters | Where-Object {$_.VendorId -eq $vendor -and $_.DeviceId -eq $device -and $_.SubSystemId -eq $subsystem -and !$_.Error})
            if ($matches.Count -eq 1 -and $null -ne $matches[0].IsHardware) {
                if (!$matches[0].IsHardware) {$role='Software / virtual (DXCore reported)'}
                elseif ($null -ne $matches[0].IsIntegrated) {$role=if ($matches[0].IsIntegrated) {'Integrated (DXCore reported)'} else {'Dedicated (DXCore reported)'}}
                $method='DXCore hardware-ID match; IsHardware / IsIntegrated'
            }
        }
        if ($role -eq 'Requires Verification' -and $adapter.Name -match '(?i)virtual|remote|indirect|mirror') {$role='Virtual / remote name indicator; Requires Verification';$method='Driver name indicator only; no hardware-type inference'}
        [pscustomobject]@{Name=$adapter.Name;Role=$role;Method=$method;Status=$(if ($role -match 'Requires Verification') {'REQUIRES VERIFICATION'} else {'REPORTED'});CollectedAt=$Graphics.Topology.CollectedAt}
    }
}
