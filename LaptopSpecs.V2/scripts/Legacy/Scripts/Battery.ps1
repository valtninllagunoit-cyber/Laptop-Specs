# Pure artifact validation is separately testable without powercfg or real batteries.
function Read-BatteryArtifacts($HtmlText,$XmlText,[int]$HtmlExitCode,[int]$XmlExitCode) {
    $issues=New-Object 'System.Collections.Generic.List[string]'
    $batteries=@(); $batteryStatus='Not Available'
    if ($HtmlExitCode -ne 0) {$issues.Add("HTML command failed (exit $HtmlExitCode)")}
    if (!$HtmlText -or $HtmlText -notmatch '(?is)<html\b.*battery.*</html>') {$issues.Add('Native battery HTML missing or unusable')}
    if ($XmlExitCode -ne 0) {$issues.Add("XML command failed (exit $XmlExitCode)")}
    if ($XmlExitCode -eq 0 -and $XmlText) {
        try {
            # Disable DTD/external entity resolution for diagnostic XML.
            $settings=New-Object Xml.XmlReaderSettings; $settings.DtdProcessing=[Xml.DtdProcessing]::Prohibit; $settings.XmlResolver=$null
            $reader=[Xml.XmlReader]::Create((New-Object IO.StringReader([string]$XmlText)),$settings)
            try { $xml=New-Object Xml.XmlDocument; $xml.XmlResolver=$null; $xml.Load($reader) } finally {$reader.Dispose()}
            $container=$xml.SelectSingleNode("/*[local-name()='BatteryReport']/*[local-name()='Batteries']")
            if ($null -eq $container) {throw 'Expected BatteryReport/Batteries element missing'}
            foreach ($b in $container.SelectNodes("*[local-name()='Battery']")) {
                $values=@{}
                foreach ($name in @('Id','Name','Manufacturer','DesignCapacity','FullChargeCapacity','CycleCount')) {
                    $node=$b.SelectSingleNode("*[local-name()='$name']"); $values[$name]=if ($node) {$node.InnerText} else {$null}
                }
                $health=Get-BatteryHealth $values.DesignCapacity $values.FullChargeCapacity
                if ($null -eq $health) {$issues.Add('Battery capacity missing or invalid; health Not Available')}
                $batteries+=[pscustomobject]@{Name=if ($values.Name) {$values.Name} else {Get-Value $values.Id};Manufacturer=Get-Value $values.Manufacturer;DesignCapacityMWh=$values.DesignCapacity;FullChargeCapacityMWh=$values.FullChargeCapacity;CycleCount=Get-Value $values.CycleCount;HealthPercent=$health;HealthStatus=if ($null -eq $health) {'Not Available'} else {'Calculated, not a functional test'}}
            }
            $batteryStatus=if ($batteries.Count) {'Detected'} else {'Not Detected (native report contains no installed batteries)'}
        } catch {$issues.Add('Invalid battery XML: '+$_.Exception.Message)}
    } elseif (!$XmlText) {$issues.Add('Native battery XML missing or empty')}
    $status=if ($issues.Count -eq 0) {'Complete'} elseif ($batteries.Count) {'Partial'} else {'Unavailable'}
    [pscustomobject]@{Status=$status;BatteryStatus=$batteryStatus;Batteries=$batteries;Issues=@($issues.ToArray());HtmlExitCode=$HtmlExitCode;XmlExitCode=$XmlExitCode}
}
function Invoke-BatteryCommand([string]$Output,[bool]$AsXml) {
    if ($AsXml) {$null=& "$env:SystemRoot\System32\powercfg.exe" /batteryreport /xml /output $Output 2>&1}
    else {$null=& "$env:SystemRoot\System32\powercfg.exe" /batteryreport /output $Output 2>&1}
    return $LASTEXITCODE
}
function Invoke-NativeBatteryReport($Context) {
    Assert-ReportSpace $Context.Reports 2MB
    $html=Resolve-ReportPath $Context.Reports ($Context.StageRelative+'\Battery Report.html')
    $xml=Resolve-ReportPath $Context.Reports ($Context.StageRelative+'\Raw Data\Battery Report.xml')
    foreach ($path in @($html,$xml)) {if (Test-Path -LiteralPath $path) {throw 'Battery output already exists; refusing replacement'}}
    $htmlExit=Invoke-BatteryCommand $html $false
    $null=Resolve-ReportPath $Context.Reports ($Context.StageRelative+'\Raw Data\Battery Report.xml')
    $xmlExit=Invoke-BatteryCommand $xml $true
    $htmlText=$null; $xmlText=$null
    if (Test-Path -LiteralPath $html) { $null=Resolve-ReportPath $Context.Reports ($Context.StageRelative+'\Battery Report.html'); $htmlText=Get-Content -Raw -LiteralPath $html }
    if (Test-Path -LiteralPath $xml) { $null=Resolve-ReportPath $Context.Reports ($Context.StageRelative+'\Raw Data\Battery Report.xml'); $xmlText=Get-Content -Raw -LiteralPath $xml }
    Read-BatteryArtifacts $htmlText $xmlText $htmlExit $xmlExit
}
