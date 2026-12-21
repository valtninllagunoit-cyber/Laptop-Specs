param([Parameter(Mandatory=$true)][string]$ResultPath)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'scripts\Legacy\Scripts\Core.ps1')
. (Join-Path $root 'scripts\Legacy\Scripts\Collect.ps1')
. (Join-Path $root 'scripts\Collectors\AdvancedDisplay3.ps1')
$checks=New-Object 'System.Collections.Generic.List[string]'
function Check($condition,$name){if(!$condition){throw ('FAILED: '+$name)};$checks.Add($name)}
function Reject([scriptblock]$action,$name){$rejected=$false;try{& $action|Out-Null}catch{$rejected=$true};Check $rejected $name}
$value=Invoke-SecurityProbe3 {$false};Check ($value.State -eq 'Reported' -and $value.Value -eq $false) 'Secure Boot false is a reported value, not query failure'
$value=Invoke-SecurityProbe3 {throw [UnauthorizedAccessException]::new('fixture')};Check ($value.State -eq 'AccessDenied' -and $null -eq $value.Value) 'Access denied is not disabled'
$value=Invoke-SecurityProbe3 {throw [PlatformNotSupportedException]::new('fixture')};Check ($value.State -eq 'Unsupported') 'Unsupported firmware remains distinct'
$value=Invoke-SecurityProbe3 {throw 'SYNTHETIC provider error'};Check ($value.State -eq 'QueryFailed') 'Provider error remains distinct'
$value=Invoke-SecurityProbe3 {$null};Check ($value.State -eq 'Unknown') 'No observation is unknown'
$value=Invoke-SecurityProbe3 {[pscustomobject]@{SpecVersion='SYNTHETIC 2.0';IsEnabled_InitialValue=$true}};Check ($value.Value.SpecVersion -eq 'SYNTHETIC 2.0') 'TPM provider data preserved'
Reject {Get-AdvancedDisplayFields3 @('Display','1920 x 1080','60 Hz')} 'General Display page rejected'
Reject {Get-AdvancedDisplayFields3 @('Advanced display','Desktop mode','Active signal mode','Display 1')} 'Missing signal values rejected'
$fields=@('Advanced display','Desktop mode','Active signal mode','Display 1: Internal Display',('1920 '+[char]0xD7+' 1080, 60.01 Hz'))
$proof=Get-AdvancedDisplayFields3 $fields;Check ($proof -match '1920' -and $proof -match 'Display 1') 'Actual Advanced Display identity and signal required'
Check ((Get-AdvancedDisplayFields3 ($fields+@('owner@example.test'))) -eq $proof) 'Account labels excluded from display proof'
Check ((Get-AdvancedDisplayFields3 ($fields -replace '60.01','75.00')) -ne $proof) 'Changed refresh changes display proof'
Check (Test-SelectedScreen4 'Display 2: Connected to Demo|1920 x 1080' 2) 'Exact connected display'
Check (!(Test-SelectedScreen4 'Display 12: Connected to Demo' 2)) 'Different display number rejected'
Check (!(Test-SelectedScreen4 'Display 2: Connected to Demo|Display 1: Connected to Demo' 2)) 'Ambiguous display rejected'
Check (!(Test-SelectedScreen4 'Display 2: Internal Display' 2)) 'Selector label alone rejected'
if(!('InspectionConsoleSession' -as [type])){Add-Type -Path (Join-Path $root 'scripts\Legacy\Scripts\ConsoleSessionNative.cs')}
Reject {[InspectionConsoleSession]::Peer([IntPtr]::Zero)} 'Invalid console peer handle rejected'
$receipt=[pscustomobject]@{Status='PASS';PowerShell=$PSVersionTable.PSVersion.ToString();Passed=$checks.Count;Failed=0;Skipped=0;Checks=$checks.ToArray();PhysicalInspectionStarted=$false}
$receipt|ConvertTo-Json -Depth 5|Set-Content -LiteralPath $ResultPath -Encoding UTF8
$receipt|Select-Object Status,PowerShell,Passed,Failed,Skipped

