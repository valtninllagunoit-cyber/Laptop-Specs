param([Parameter(Mandatory)][string]$ResultPath)
# Alpha 5.4 synthetic replay of the 5.3 Windows 10 laptop run (HP 15 notebook, AMD A8-6410, 19045, inspection 5a0000000001).
# Storage providers run only synthetic queries (the host is never enumerated); the native helper is compiled, not executed
# against any window. No utility, Settings page or dialog is opened.
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
$scripts=Join-Path $root 'scripts\Legacy\Scripts'
. (Join-Path $scripts 'Core.ps1')
. (Join-Path $scripts 'Collect.ps1')
. (Join-Path $root 'scripts\Collectors\Providers41.ps1')
$checks=New-Object 'Collections.Generic.List[string]'
function Check($Value,$Label){if(!$Value){throw $Label};$checks.Add($Label)}

# --- Storage: Storage-module cmdlets time out; CIM fallbacks supply drive type and the Windows partition --------------
$Name='Storage';$DeploymentRoot=$root;$Nonce=[guid]::NewGuid().ToString('N');$started=[datetime]::UtcNow
$Output=[IO.Path]::GetFullPath($ResultPath)+'.'+$Nonce
$watch=[Diagnostics.Stopwatch]::StartNew()
function New-HpQueries([bool]$Fallbacks){
    $q=[ordered]@{
        Disks={Start-Sleep -Seconds 30}
        PhysicalDisks={Start-Sleep -Seconds 30}
        Partitions={Start-Sleep -Seconds 30}
        WmiDisks={
            [pscustomobject]@{Index=0;Model='HGST HTS541075A9E680';PNPDeviceID='SCSI\DISK&VEN_HGST&PROD_HTS541075A9E680\4&0&0&000000';InterfaceType='IDE';MediaType='Fixed hard disk media';Size=750153761280;SerialNumber='      FIXTURE0';Ancestors='SCSI\DISK > PCI\VEN_1022&DEV_7804 > ACPI\PNP0A08\1';AncestryStatus='Complete'}
            [pscustomobject]@{Index=1;Model='VendorCo ProductCode USB Device';PNPDeviceID='USBSTOR\DISK&VEN_VENDORCO\FIXTURE1&0';InterfaceType='USB';MediaType='Removable Media';Size=8003197440;SerialNumber='FIXTURE1';Ancestors='USBSTOR\DISK > USB\VID_FFFF&PID_5678 > USB\ROOT_HUB30 > PCI\VEN_1022&DEV_7814';AncestryStatus='Complete'}
        }
        MsftDisks={
            [pscustomobject]@{Number=0;FriendlyName='HGST HTS541075A9E680';SerialNumber='      FIXTURE0';Size=750156374016;Location='Integrated : Bus 0 : Device 17';BusType='SATA'}
            [pscustomobject]@{Number=1;FriendlyName='VendorCo ProductCode';SerialNumber='FIXTURE1';Size=8010016768;Location='Integrated : Bus 0 : Device 0';BusType='USB'}
        }
        WmiPartitions={[pscustomobject]@{DiskNumber=0;PartitionNumber=2;DriveLetter=$env:SystemDrive.TrimEnd(':');IsBoot=$true;Source='Win32 OS volume association'}}
        Volumes={}
    }
    if($Fallbacks){
        $q['MsftPhysicalDisks']={
            [pscustomobject]@{DeviceId='0';SerialNumber='      FIXTURE0';FriendlyName='HGST HTS541075A9E680';MediaType='HDD';BusType='SATA'}
            [pscustomobject]@{DeviceId='1';SerialNumber='FIXTURE1';FriendlyName='VendorCo ProductCode';MediaType=$null;BusType='USB'}
        }
        $q['MsftPartitions']={[pscustomobject]@{DiskNumber=0;PartitionNumber=2;DriveLetter=$env:SystemDrive.TrimEnd(':');IsBoot=$true;IsSystem=$false;Source='MSFT_Partition (CIM)'}}
    }
    $q
}
$with=Invoke-Storage41 (New-HpQueries $true) 3
$disk0=$with.Data.Inventory|Where-Object Number -eq 0
Check ($with.Status -eq 'Partial' -and @($with.ProviderDiagnostics|Where-Object Status -eq Timeout).Count -eq 3) 'Three Storage-module providers time out as on the HP'
Check ($disk0.Classification -eq 'Internal' -and $disk0.WindowsSystemDisk) 'Windows HDD stays Internal with cmdlet timeouts'
Check ($disk0.StorageType -eq 'HDD') 'MSFT_PhysicalDisk fallback supplies the drive type'
Check (($with.Data.Inventory|Where-Object Number -eq 1).Classification -eq 'External') 'USB stays external'
$without=Invoke-Storage41 (New-HpQueries $false) 3
Check ((($without.Data.Inventory|Where-Object Number -eq 0).StorageType) -eq 'Requires Verification') 'Control: without the fallback the drive type is unresolved'
$providers=Get-Content -Raw -LiteralPath (Join-Path $root 'scripts\Collectors\Providers41.ps1')
Check ($providers -match "queries\['MsftPhysicalDisks'\]" -and $providers -match "queries\['MsftPartitions'\]" -and $providers -match 'OperationTimeoutSec 7') 'Default queries include bounded CIM fallbacks'
Check ($providers -notmatch 'Invoke-CimMethod|Set-Disk|Initialize-Disk|Format-Volume') 'Storage fallbacks are read-only'
Remove-Item -Path "$Output*" -Force -ErrorAction SilentlyContinue

# --- System Information: value column readiness ---------------------------------------------------------------------
Add-Type -AssemblyName System.Drawing,System.Windows.Forms,UIAutomationClient,UIAutomationTypes
. (Join-Path $scripts 'ScreenshotCapture.ps1')
Initialize-CaptureRuntime
Check ([InspectionCapture].GetMethod('ValueColumnWidth')) 'Native value column width helper compiles on this host'
Check ([InspectionCapture]::ValueColumnWidth([IntPtr]::Zero) -eq -1) 'No owned list view means no claim'
$capture=Get-Content -Raw -LiteralPath (Join-Path $scripts 'ScreenshotCapture.ps1')
Check ($capture.IndexOf('ValueColumnWidth([IntPtr]$Hwnd)') -gt $capture.IndexOf('Test-Phase12Readiness $Category $snapshot $Context')) 'Column is re-fitted after content readiness'
Check ($capture -match "valueWidth -lt 100\)\{\`$ready=\`$false") 'A one-letter value column is not ready'

# --- Task Manager navigation trace -----------------------------------------------------------------------------------
Check ($capture -match "Write-WorkerStage \('Task Manager navigation: '") 'Navigation steps reach the private capture trace'
Check ($capture -match "requested page already shown; proof") 'Already-shown page is reported as such'

[pscustomobject]@{Suite='Workplace54';Passed=$checks.Count;Checks=$checks}|ConvertTo-Json -Depth 3|Set-Content -LiteralPath $ResultPath -Encoding utf8
"Workplace54: $($checks.Count) checks passed"
