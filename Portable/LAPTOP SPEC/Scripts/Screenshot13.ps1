# Additional bounded provider support. No utility is launched by importing this file.
function Initialize-Accessibility13 {
    Add-Type -AssemblyName Accessibility
    if (!('InspectionAccessibility' -as [type])) {
        $arguments=@{Path=(Join-Path $PSScriptRoot 'ScreenshotAccessibility.cs');ReferencedAssemblies=@([Accessibility.IAccessible].Assembly.Location,[regex].Assembly.Location)}
        if ($PSVersionTable.PSVersion.Major -ge 6) {$arguments.CompilerOptions='/nowarn:1701'}
        Add-Type @arguments
    }
}
function Select-SemanticNavigation13($Root,$Pattern,[IntPtr]$Handle) {
    try {Select-AccessibleUtilityItem $Root $Pattern;return} catch {$uia=$_.Exception.Message}
    try {Initialize-Accessibility13;[InspectionAccessibility]::Select($Handle,$Pattern)} catch {throw ('Safe navigation unavailable. UIA: '+$uia+'; MSAA: '+$_.Exception.Message)}
}
function Get-HostedSettings13([IntPtr]$Handle) {
    Initialize-Accessibility13
    $matches=@(@(foreach ($child in [InspectionAccessibility]::Children($Handle)) {
        if (![InspectionCapture]::IsWindowVisible($child)) {continue}
        [uint32]$owner=0;$null=[InspectionCapture]::GetWindowThreadProcessId($child,[ref]$owner)
        if ($owner -gt 0) {
            try {if ((Get-ProcessImagePath $owner) -ieq (Join-Path $env:SystemRoot 'ImmersiveControlPanel\SystemSettings.exe')) {$owner}} catch {}
        }
    }) | Select-Object -Unique)
    if ($matches.Count -eq 1) {return [int]$matches[0]}
    return 0
}



