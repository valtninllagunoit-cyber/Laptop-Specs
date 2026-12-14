param([string]$Output)
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'Portable\LAPTOP SPEC\Scripts\GraphicsTopology.ps1')
$g=[pscustomobject]@{Adapters=@(Get-CimInstance Win32_VideoController | Select-Object Name,PNPDeviceID);Topology=Get-GraphicsTopology}
[pscustomobject]@{Topology=$g.Topology;Roles=@(Get-ReportedGraphicsRoles $g)} | ConvertTo-Json -Depth 8 | Set-Content $Output -Encoding UTF8
