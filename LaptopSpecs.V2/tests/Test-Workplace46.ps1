param([Parameter(Mandatory=$true)][string]$ResultPath)
# Alpha 4.6 Display identity. Pure functions only: no Settings window, UI Automation or display change.
# The Dell values replay the Alpha 4.5 inspection 5a0000000007 (GDI DISPLAY9 = Settings Display 1).
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\scripts\Collectors\AdvancedDisplay3.ps1')
$checks=New-Object 'Collections.Generic.List[string]'
function Confirm-Result($condition,$label){if(!$condition){throw $label};$checks.Add($label)}
$times=[string][char]0x00D7
$dell="1920 $times 1080, 60.01 Hz|60.01 Hz|Active signal mode|Desktop mode|Display 1: Connected to Intel(R) UHD Graphics 620|Display 1: Internal Display|Internal Display"
$single=[pscustomobject]@{DisplaySelection='Single';ExpectedAdapter='Intel(R) UHD Graphics 620';ExpectedWidth=1920;ExpectedHeight=1080;ExpectedLabel='Internal Display';GdiDisplayNumber=9}

Confirm-Result (!(Test-SelectedScreen4 $dell 9)) 'Replay: GDI number 9 is not the Settings number (Alpha 4.5 failure reproduced)'
Confirm-Result ((Test-DisplayExpectation46 $dell $single) -eq '') 'Replay: single display accepted by native identity'
Confirm-Result (@(Get-ProofDisplayNumbers46 $dell)[0] -eq 1) 'Replay: Settings number read from the page'
Confirm-Result ((Test-DisplayExpectation46 ($dell -replace 'UHD Graphics 620','Iris(R) Xe Graphics') $single) -match 'adapter') 'Wrong adapter rejected'
Confirm-Result ((Test-DisplayExpectation46 ($dell -replace "1920 $times 1080","1366 $times 768") $single) -match 'desktop mode') 'Wrong desktop mode rejected'
Confirm-Result ((Test-DisplayExpectation46 ($dell+'|Display 2: Connected to Intel(R) UHD Graphics 620') $single) -match 'distinct') 'Two displays rejected in single mode'
Confirm-Result ((Test-DisplayExpectation46 'Active signal mode' $single) -match '0 distinct') 'Missing display labels rejected'
Confirm-Result ((Test-DisplayExpectation46 "1920 x 1080|Display 1: Internal Display" $single) -eq '') 'ASCII x and missing header tolerated for one shown display'
Confirm-Result ((Test-DisplayExpectation46 $dell ([pscustomobject]@{DisplaySelection='Single'})) -eq '') 'Fallback single mode without native expectations'

$label=[pscustomobject]@{DisplaySelection='Label';ExpectedLabel='DELL P2419H';ExpectedAdapter='Intel(R) UHD Graphics 620';ExpectedWidth=1920;ExpectedHeight=1080}
$external="1920 $times 1080|Display 2: Connected to Intel(R) UHD Graphics 620|Display 2: DELL P2419H"
Confirm-Result ((Test-DisplayExpectation46 $external $label) -eq '') 'Label mode accepts the requested external monitor'
Confirm-Result ((Test-DisplayExpectation46 $dell $label) -match 'selector') 'Label mode rejects the internal panel'
$options=@('Display 1: Internal Display','Display 2: DELL P2419H')
Confirm-Result ((Select-ScreenNumberByLabel46 $options 'DELL P2419H') -eq 2) 'Native label maps to Settings number'
Confirm-Result ((Select-ScreenNumberByLabel46 $options 'Internal Display') -eq 1) 'Internal panel label maps to Settings number'
$ambiguous=$false;try{Select-ScreenNumberByLabel46 @('Display 2: HP E24','Display 3: HP E24') 'HP E24'|Out-Null}catch{$ambiguous=$_.Exception.Message -match 'No unique'}
Confirm-Result $ambiguous 'Identical monitor labels are refused, not guessed'
$missing=$false;try{Select-ScreenNumberByLabel46 $options 'LG 27UL500'|Out-Null}catch{$missing=$_.Exception.Message -match 'options: Display 1: Internal Display; Display 2: DELL P2419H'}
Confirm-Result $missing 'Unmatched label reports the observed options'

$summary=Get-DisplayProofSummary46 ($dell+'|'+('x'*400))
Confirm-Result ($summary -match '^1920' -and $summary -match 'Display 1: Internal Display' -and $summary.Length -le 300) 'Failure summary is bounded to display labels'
Confirm-Result ((Get-DisplayProofSummary46 'C:\Users\someone|Account') -eq 'no display identity labels') 'Failure summary omits non-display text'
$source=Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot '..\scripts\Collectors\AdvancedDisplay3.ps1')
Confirm-Result ($source -notmatch 'Start-Sleep -Milliseconds 200') 'Chooser uses bounded polling, not a fixed sleep'
Confirm-Result ($source -notmatch 'ChangeDisplaySettings|SetDisplayConfig') 'No display configuration change API'
[pscustomobject]@{Passed=$checks.Count;Checks=$checks.ToArray();PowerShell=$PSVersionTable.PSVersion.ToString();Synthetic=$true;Replay='Alpha 4.5 5a0000000007 Display labels'}|ConvertTo-Json|Set-Content -LiteralPath $ResultPath -Encoding UTF8
