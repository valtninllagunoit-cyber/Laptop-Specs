param([Parameter(Mandatory=$true)][string]$RuntimeDirectory,[Parameter(Mandatory=$true)][string]$ResultPath)
$ErrorActionPreference='Stop';$ProgressPreference='SilentlyContinue'
$runtime=(Resolve-Path -LiteralPath $RuntimeDirectory).Path
$output=[IO.Path]::GetFullPath($ResultPath)
$project=Split-Path $PSScriptRoot -Parent
. (Join-Path $project 'scripts\Legacy\Scripts\PortableContext.ps1')
$checks=New-Object 'Collections.Generic.List[string]'
function Check($Value,$Label){if(!$Value){throw $Label};$checks.Add($Label)}
$previousCwd=[Environment]::CurrentDirectory
try{
    [Environment]::CurrentDirectory=$runtime
    Check (Test-Path -LiteralPath (Join-Path $runtime 'System.dll')) 'Real self-contained runtime facade is present'
    $unpatchedFailed=$false;$compilerMessage=''
    try{Add-Type -TypeDefinition 'public static class MediaGuardUnpinnedRegression {public static System.Exception Create(){return new System.ComponentModel.Win32Exception(1);}}'}catch{$unpatchedFailed=$true;$compilerMessage=$_.Exception.Message}
    if($PSVersionTable.PSVersion.Major -eq 5){Check $unpatchedFailed 'Original CLR4 default-reference compilation failure reproduced';Check ($compilerMessage -match 'System.Private.CoreLib|forwarded') 'Original error identifies incompatible .NET facade'}
    else{Check (!$unpatchedFailed) 'PowerShell 7 compiler remains compatible with its own runtime'}
    $nativeRoot=[IO.Path]::GetPathRoot([IO.Path]::GetTempPath())
    $identity=Get-PortableVolumeIdentity $nativeRoot
    Check ($identity -match '^\\\\\?\\Volume\{[0-9a-fA-F-]{36}\}\\$') 'Pinned helper resolves a genuine Windows volume GUID from the hostile working directory'
    $reports=Join-Path ([IO.Path]::GetTempPath()) ('MediaGuard-NoWrites-'+[guid]::NewGuid().ToString('N'))
    Register-PortableOutputAnchor $reports $identity
    Assert-PortableOutputAnchor $reports
    Check (!(Test-Path -LiteralPath $reports)) 'Identity preflight does not create report directories or evidence'
    Check ([Environment]::CurrentDirectory -eq $runtime) 'Pinned helper succeeds without silently changing the caller working directory'
    $key=[IO.Path]::GetFullPath($reports).TrimEnd('\')
    $script:PortableOutputAnchors[$key].Id='original-volume-fixture'
    $script:PortableOutputAnchors[$key].Resolver={param($root) 'different-volume-fixture'}
    $changedRejected=$false;try{Assert-PortableOutputAnchor $reports}catch{$changedRejected=$_.Exception.Message -match 'volume changed'}
    Check $changedRejected 'Changed volume is still rejected; no drive-letter fallback'
    $script:PortableOutputAnchors[$key].Resolver={param($root) throw (New-Object IO.IOException 'Fixture native lookup failed')}
    $unavailableRejected=$false;$innerRetained=$false
    try{Assert-PortableOutputAnchor $reports}catch{$unavailableRejected=$_.Exception.Message -match 'identity could not be verified';$innerRetained=($_.Exception.InnerException.Message -match 'Fixture native lookup failed')}
    Check $unavailableRejected 'Unavailable volume lookup still blocks work'
    Check $innerRetained 'Underlying lookup/compiler exception is preserved instead of hidden'
}finally{[Environment]::CurrentDirectory=$previousCwd}
[pscustomobject]@{Status='PASS';PowerShell=$PSVersionTable.PSVersion.ToString();Passed=$checks.Count;OriginalCompilerFailureReproduced=$unpatchedFailed;Checks=$checks.ToArray();UtilitiesLaunched=$false;ScreenshotsCaptured=0;USBModified=$false}|ConvertTo-Json -Depth 5|Set-Content -LiteralPath $output -Encoding UTF8
Get-Content -LiteralPath $output -Raw
