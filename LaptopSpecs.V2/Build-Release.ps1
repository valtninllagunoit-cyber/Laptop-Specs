param([Parameter(Mandatory=$true)][string]$DotNet)
$ErrorActionPreference='Stop'
$project=Split-Path $PSScriptRoot -Parent
function Get-SourceFingerprint {
    foreach($tool in 'Build-QuickUsbLauncher.ps1','QuickUsbLauncher.cs'){
        '../tools/'+$tool+' '+(Get-FileHash -LiteralPath (Join-Path $project "tools\$tool")).Hash
    }
    @(Get-ChildItem $PSScriptRoot -File -Recurse|Where-Object {$_.FullName -notmatch '[\\/](bin|obj|artifacts|\.nuget|Working|Logs|LAPTOP REPORTS)[\\/]'}|Sort-Object FullName|ForEach-Object {($_.FullName.Substring($PSScriptRoot.Length+1).Replace('\','/'))+' '+(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash})
}
$source=Get-SourceFingerprint
$sha=[Security.Cryptography.SHA256]::Create()
try{$revision=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes(($source -join "`n")))).Replace('-','').Substring(0,8).ToLowerInvariant()}finally{$sha.Dispose()}
$release=Join-Path $project ('Build\V2-Alpha54-Quick-'+$revision)
if(Test-Path -LiteralPath $release){throw 'Release directory already exists; refusing overwrite'}
$app=Join-Path $release 'app';$null=New-Item -ItemType Directory -Path $app
$env:DOTNET_CLI_HOME=Join-Path $project '.tools\cli-home'
$env:DOTNET_ADD_GLOBAL_TOOLS_TO_PATH='false';$env:DOTNET_CLI_TELEMETRY_OPTOUT='1';$env:DOTNET_GENERATE_ASPNET_CERTIFICATE='false'
& $DotNet publish (Join-Path $PSScriptRoot 'src\LaptopSpecs.App\LaptopSpecs.App.csproj') -m:1 -c Release -r win-x64 --self-contained true --disable-build-servers -p:NuGetAudit=false -p:RestoreLockedMode=true -p:PublishSingleFile=false -p:PublishTrimmed=false -p:DefineConstants=PORTABLE_RELEASE ('-p:InformationalVersion=2.0.0-alpha.5.4-quick+'+$revision) -o $app *> (Join-Path $release 'Publish.log')
if($LASTEXITCODE -ne 0){throw ('Publish failed; inspect '+(Join-Path $release 'Publish.log'))}
if(($source -join "`n") -cne ((Get-SourceFingerprint) -join "`n")){throw 'Source changed during publication; candidate is not eligible for packaging'}
# Alpha 4.8: the dashboard and Core use WPF and System.Drawing only. WinForms must not return to the package unnoticed.
$forms=@('System.Windows.Forms.dll','System.Windows.Forms.Design.dll','System.Windows.Forms.Primitives.dll','WindowsFormsIntegration.dll')|Where-Object {Test-Path -LiteralPath (Join-Path $app $_)}
if($forms.Count){throw ('Unexpected WinForms runtime files in the package: '+($forms -join ', '))}
@(Get-ChildItem (Join-Path $PSScriptRoot 'src') -Filter packages.lock.json -File -Recurse|ForEach-Object {[pscustomobject]@{File=$_.FullName.Substring($PSScriptRoot.Length+1);SHA256=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash;Content=(Get-Content -LiteralPath $_.FullName -Raw|ConvertFrom-Json)}})|ConvertTo-Json -Depth 30|Set-Content -LiteralPath (Join-Path $release 'Dependency-Lock-Snapshot.json') -Encoding UTF8
[IO.File]::WriteAllText((Join-Path $app 'START_LAPTOP_TEST.bat'),"@echo off`r`nsetlocal`r`npushd `"%~dp0`"`r`n`"%~dp0LaptopSpecs.exe`"`r`nset result=%errorlevel%`r`npopd`r`nexit /b %result%`r`n",(New-Object Text.UTF8Encoding $false))
$sdkRoot=Split-Path (Resolve-Path -LiteralPath $DotNet).Path -Parent
foreach($notice in @('LICENSE.txt','ThirdPartyNotices.txt')){if(Test-Path -LiteralPath (Join-Path $sdkRoot $notice)){Copy-Item -LiteralPath (Join-Path $sdkRoot $notice) -Destination (Join-Path $app ('DOTNET-'+$notice))}}
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'docs\Alpha54-Release-Notes.md') -Destination (Join-Path $app 'RELEASE NOTES.md')
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'docs\Alpha54-Physical-Test-Checklist.md') -Destination (Join-Path $app 'PHYSICAL TEST CHECKLIST.md')
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'docs\Automation-Protocol.md') -Destination (Join-Path $app 'CONTROLLED AUTOMATION.md')
# Compile the existing Windows PowerShell helpers once with the Framework compiler.
# Pin the exact bytes inside the published worker before hashing the package.
$legacy=Join-Path $app 'scripts\Legacy\Scripts'
$helper=Join-Path $legacy 'LaptopSpecs.Capture.dll'
$inputs=@('ScreenshotNative.cs','ScreenshotAccessibility.cs','ConsoleSessionNative.cs','InspectionVolumeIdentity.cs') | ForEach-Object {Join-Path $legacy $_}
& "$env:windir\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:library /optimize+ /reference:System.Drawing.dll /reference:Accessibility.dll "/out:$helper" @inputs
if($LASTEXITCODE -ne 0){throw 'Framework capture helper compilation failed'}
$worker=Join-Path $app 'scripts\Collectors\Invoke-EvidenceWorker.ps1'
$body=[IO.File]::ReadAllText($worker)
if(([regex]::Matches($body,'__FRAMEWORK_CAPTURE_SHA256__')).Count -ne 1){throw 'Missing or ambiguous helper hash marker'}
[IO.File]::WriteAllText($worker,$body.Replace('__FRAMEWORK_CAPTURE_SHA256__',(Get-FileHash -LiteralPath $helper -Algorithm SHA256).Hash),[Text.UTF8Encoding]::new($true))
$source|Set-Content -LiteralPath (Join-Path $release 'Source-SHA256.txt') -Encoding UTF8
$manifest=@(Get-ChildItem $app -Recurse -File|Sort-Object FullName|ForEach-Object {[pscustomobject]@{File=$_.FullName.Substring($app.Length+1).Replace('\','/');Length=$_.Length;SHA256=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash}})
$manifest|ConvertTo-Json -Depth 4|Set-Content -LiteralPath (Join-Path $app 'Package Manifest.json') -Encoding UTF8
foreach($entry in $manifest){$path=Join-Path $app $entry.File;if((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -cne $entry.SHA256){throw 'Published package hash mismatch'}}
$savedRoot=$env:DOTNET_ROOT;$savedRootX64=$env:DOTNET_ROOT_X64
try{
    $env:DOTNET_ROOT='';$env:DOTNET_ROOT_X64=''
    $process=Start-Process -FilePath (Join-Path $app 'LaptopSpecs.exe') -ArgumentList '--verify-package' -WorkingDirectory $app -WindowStyle Hidden -PassThru
    if(!$process.WaitForExit(30000)){throw 'Offline package verification process did not exit within deadline'}
    if($process.ExitCode -ne 0){throw ('Self-contained package verification failed: '+$process.ExitCode)}
    # Alpha 4.8 gate: verification must finish before any UI assembly is loaded (bootstrap order).
    $order=New-Object Diagnostics.ProcessStartInfo
    $order.FileName=Join-Path $app 'LaptopSpecs.exe';$order.UseShellExecute=$false;$order.CreateNoWindow=$true;$order.WorkingDirectory=$app;$order.RedirectStandardOutput=$true
    $order.ArgumentList.Add('--verify-package');$order.ArgumentList.Add('--list-assemblies')
    $orderProcess=[Diagnostics.Process]::Start($order);$loaded=$orderProcess.StandardOutput.ReadToEndAsync()
    if(!$orderProcess.WaitForExit(30000)){$orderProcess.Kill($true);throw 'Bootstrap order check timed out'}
    $names=@($loaded.GetAwaiter().GetResult() -split "`r?`n"|Where-Object {$_})
    if($orderProcess.ExitCode -ne 0 -or $names.Count -lt 5){throw 'Bootstrap order check failed'}
    $ui=@($names|Where-Object {$_ -in 'PresentationFramework','PresentationCore','WindowsBase','System.Xaml','System.Windows.Forms','System.Windows.Forms.Primitives','System.Drawing.Common'})
    if($ui.Count){throw ('UI assemblies load before package verification: '+($ui -join ', '))}
    $names|Set-Content -LiteralPath (Join-Path $release 'Bootstrap-Assemblies.txt') -Encoding UTF8
    $probeWorkspace=Join-Path $release 'bridge-preflight-workspace';$null=New-Item -ItemType Directory -Path $probeWorkspace
    $start=New-Object Diagnostics.ProcessStartInfo
    $start.FileName=Join-Path $app 'LaptopSpecs.exe';$start.UseShellExecute=$false;$start.CreateNoWindow=$true;$start.WorkingDirectory=$app;$start.RedirectStandardOutput=$true;$start.RedirectStandardError=$true
    $start.ArgumentList.Add('--verify-bridge');$start.ArgumentList.Add($probeWorkspace)
    $bridge=[Diagnostics.Process]::Start($start)
    $bridgeOut=$bridge.StandardOutput.ReadToEndAsync();$bridgeErr=$bridge.StandardError.ReadToEndAsync()
    if(!$bridge.WaitForExit(30000)){$bridge.Kill($true);throw 'Self-contained bridge preflight timed out; no inspection started'}
    $text=$bridgeOut.GetAwaiter().GetResult();$errorText=$bridgeErr.GetAwaiter().GetResult()
    [IO.File]::WriteAllText((Join-Path $release 'Bridge-Preflight.json'),$text,(New-Object Text.UTF8Encoding $false))
    if($bridge.ExitCode -ne 0){throw ('Self-contained bridge preflight failed: '+$text+' '+$errorText)}
    $probe=$text|ConvertFrom-Json
    if($probe.Status -ne 'PreflightVerified' -or $probe.Images -ne 0 -or $probe.Artifacts -ne 0 -or @(Get-ChildItem -LiteralPath $probeWorkspace -Force).Count){throw 'Bridge preflight created unexpected evidence/files'}
}finally{$env:DOTNET_ROOT=$savedRoot;$env:DOTNET_ROOT_X64=$savedRootX64}
$zip=Join-Path $release ('Laptop-Specs-2.0.0-alpha.5.4-quick-'+$revision+'-win-x64.zip')
Compress-Archive -Path (Join-Path $app '*') -DestinationPath $zip -CompressionLevel Optimal
$hash=(Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
$hash|Set-Content -LiteralPath ($zip+'.sha256') -Encoding ASCII
$verified=Join-Path $release 'zip-verification';Expand-Archive -LiteralPath $zip -DestinationPath $verified
foreach($entry in $manifest){$path=Join-Path $verified $entry.File;if(!(Test-Path -LiteralPath $path -PathType Leaf) -or (Get-Item -LiteralPath $path).Length -ne $entry.Length -or (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -cne $entry.SHA256){throw ('ZIP round-trip verification failed: '+$entry.File)}}
if(@(Get-ChildItem $verified -File -Recurse).Count -ne $manifest.Count+1){throw 'ZIP file set mismatch'}
$receipt=[pscustomobject]@{Revision=$revision;Version='2.0.0-alpha.5.4-quick';Runtime='Self-contained Windows x64';ZIP=$zip;SHA256=$hash;FilesVerified=$manifest.Count;PackageManifestFiles=1;SelfContainedExecutableVerification='PASS';BootstrapOrder='PASS';BootstrapAssemblies=$names.Count;SelfContainedBridgePreflight='PASS';ZIPRoundTrip='PASS';PhysicalInspectionStarted=$false;USBModified=$false;DeploymentGate='Controlled physical testing only. Production acceptance pending. No automatic privacy or save approval.'}
$receipt|ConvertTo-Json|Set-Content -LiteralPath (Join-Path $release 'Release-Verification.json') -Encoding UTF8
$receipt|ConvertTo-Json
