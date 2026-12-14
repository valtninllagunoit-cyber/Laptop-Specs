$fixture=[pscustomobject]@{Raw=@{RemoteManagement=@{Indicators=(Get-RegistrationIndicators "AzureAdJoined : YES`r`nWorkplaceJoined : NO`r`nTenantId : PRIVATE-TENANT`r`nUserEmail : private@example.invalid");Privilege=@{Level='Administrator'}};Cpu=@{Processors=@([pscustomobject]@{Name='UNIT CPU';NumberOfCores=4;NumberOfLogicalProcessors=8;Secret='PRIVATE-CPU'})};Memory=@{Modules=@([pscustomobject]@{Capacity=8GB;SMBIOSMemoryType=26;ConfiguredClockSpeed=2400;SerialNumber='PRIVATE-RAM'})}};EffectiveSpecifications=@{InstalledRAMBytes=8GB;UsableRAMBytes=7.8GB;InternalDisks=@([pscustomobject]@{Model='UNIT SSD';Classification='Internal';Serial='PRIVATE-DISK'});GraphicsRoles=@()};ReviewFields=@()}
$projection=(Get-SafeCommandProjection $fixture RemoteManagement | Format-List * | Out-String)
Assert ($projection -match 'WorkplaceJoined' -and $projection -notmatch 'PRIVATE-TENANT|private@example') 'Automatic registration projection excludes identifiers and preserves current-token distinction'
$projection=(Get-SafeCommandProjection $fixture CPU | Format-List * | Out-String)
Assert ($projection -match 'UNIT CPU' -and $projection -notmatch 'PRIVATE-CPU') 'CPU command fallback uses real observed fields by allowlist'
$projection=(Get-SafeCommandProjection $fixture Memory | Format-List * | Out-String)
Assert ($projection -match 'DDR4|2400' -and $projection -notmatch 'PRIVATE-RAM') 'Memory fallback preserves SMBIOS type and configured speed without serials'
$projection=(Get-SafeCommandProjection $fixture Storage | Format-List * | Out-String)
Assert ($projection -match 'UNIT SSD' -and $projection -notmatch 'PRIVATE-DISK') 'Storage projection excludes private hardware identifiers'
Add-RegistrationReviewFields $fixture
Assert (@($fixture.ReviewFields | Where-Object {$_.Status -eq 'VERIFIED'}).Count -eq 0) 'Registration observations are never automatically VERIFIED'
$launcherText=Get-Content -LiteralPath (Join-Path $app 'App\Launch-Inspection.ps1') -Raw
Assert ($launcherText -match 'Verb RunAs' -and $launcherText -match 'ValidateOnly' -and $launcherText -match 'Limited') 'Launcher exposes one normal UAC path, validation-only mode and explicit limited mode'
$startText=Get-Content -LiteralPath (Join-Path $app 'App\Start-Inspection.ps1') -Raw
Assert ($startText -match 'Invoke-RegistrationEvidence' -and $startText -notmatch 'Raw\..*=\$pendingRegistration.Text') 'Registration raw text is kept outside checkpoint record'
$uiText=Get-Content -LiteralPath (Join-Path $app 'App\InspectionDashboard.ps1') -Raw
Assert ($uiText -match 'Sensitive registration evidence consent' -and $uiText -match '\$privateConsent=\[bool\]\$view\.PrivateConsent\.Checked' -and $uiText -match 'PrivateConsent=\$privateConsent') 'Raw registration retention requires a separate final consent decision'
