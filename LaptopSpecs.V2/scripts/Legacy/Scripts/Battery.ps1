# Pure artifact validation is separately testable without powercfg or real batteries.
function Read-BatteryArtifacts($HtmlText,$XmlText,[int]$HtmlExitCode,[int]$XmlExitCode) {
    $issues=New-Object 'System.Collections.Generic.List[string]'
    $batteries=@(); $batteryStatus='Not Available'
    if ($HtmlExitCode -ne 0) {$issues.Add("HTML command failed (exit $HtmlExitCode)")}
    $htmlAvailable=($HtmlExitCode -eq 0 -and $HtmlText -match '(?is)<html\b.*battery.*</html>')
    if (!$htmlAvailable) {$issues.Add('Native battery HTML missing or unusable')}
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
                foreach($field in 'DesignCapacity','FullChargeCapacity','CycleCount'){
                    $amount=0L
                    if([long]::TryParse([string]$values[$field],[ref]$amount) -and $amount -gt 0 -and $amount -lt 4294967295){$values[$field]=[string]$amount}
                    else{$values[$field]=$null}
                }
                $health=Get-BatteryHealth $values.DesignCapacity $values.FullChargeCapacity
                if ($null -eq $health) {$issues.Add('Battery capacity missing or invalid; health Not Available')}
                $batteries+=[pscustomobject]@{Name=if ($values.Name) {$values.Name} else {Get-Value $values.Id};Manufacturer=Get-Value $values.Manufacturer;DesignCapacityMWh=$values.DesignCapacity;FullChargeCapacityMWh=$values.FullChargeCapacity;CycleCount=$(if([long]$values.CycleCount -gt 0){$values.CycleCount}else{'Not Available'});HealthPercent=$health;HealthStatus=if ($null -eq $health) {'Not Available'} else {'Calculated, not a functional test'}}
            }
            if(!$batteries.Count -and $container.SelectSingleNode('*')){throw 'Unrecognized native battery records'}
            $batteryStatus=if ($batteries.Count) {'Detected'} else {'Not Detected (native report contains no installed batteries)'}
        } catch {$issues.Add('Invalid battery XML: '+$_.Exception.Message)}
    } elseif (!$XmlText) {$issues.Add('Native battery XML missing or empty')}
    $status=if ($issues.Count -eq 0) {'Complete'} elseif ($batteries.Count) {'Partial'} else {'Unavailable'}
    [pscustomobject]@{Status=$status;BatteryStatus=$batteryStatus;Batteries=$batteries;Issues=@($issues.ToArray());HtmlExitCode=$HtmlExitCode;XmlExitCode=$XmlExitCode;HtmlAvailable=$htmlAvailable;ProviderTimedOut=($HtmlExitCode -eq -2 -or $XmlExitCode -eq -2)}
}
function Invoke-BatteryCommand([string]$Output,[bool]$AsXml) {
    $process=$null
    try {
        if($Output.Contains('"')){throw 'Invalid native report path'}
        $info=New-Object Diagnostics.ProcessStartInfo
        $info.FileName=Join-Path $env:SystemRoot 'System32\powercfg.exe'
        $info.UseShellExecute=$false
        $info.CreateNoWindow=$true
        $format=if($AsXml){' /xml'}else{''}
        $info.Arguments='/batteryreport'+$format+' /output "'+$Output+'"'
        $process=[Diagnostics.Process]::Start($info)
        if(!$process.WaitForExit(15000)){
            if(!$process.HasExited){$process.Kill();$null=$process.WaitForExit(1000)}
            return -2
        }
        return $process.ExitCode
    } catch { return -1 } # Still attempt the other independent native format.
    finally {if($process){$process.Dispose()}}
}
function Invoke-NativeBatteryReport($Context) {
    Assert-ReportSpace $Context.Reports 2MB
    $html=Resolve-ReportPath $Context.Reports ($Context.StageRelative+'\Battery Report.html')
    $xml=Resolve-ReportPath $Context.Reports ($Context.StageRelative+'\Raw Data\Battery Report.xml')
    foreach ($path in @($html,$xml)) {if (Test-Path -LiteralPath $path) {throw 'Battery output already exists; refusing replacement'}}
    $timer=[Diagnostics.Stopwatch]::StartNew()
    $htmlExit=Invoke-BatteryCommand $html $false
    $htmlTime=$timer.Elapsed.TotalSeconds
    $null=Resolve-ReportPath $Context.Reports ($Context.StageRelative+'\Raw Data\Battery Report.xml')
    $timer.Restart()
    $xmlExit=Invoke-BatteryCommand $xml $true
    $xmlTime=$timer.Elapsed.TotalSeconds
    $htmlText=$null; $xmlText=$null
    if (Test-Path -LiteralPath $html) { $null=Resolve-ReportPath $Context.Reports ($Context.StageRelative+'\Battery Report.html'); $htmlText=Get-Content -Raw -LiteralPath $html }
    if (Test-Path -LiteralPath $xml) { $null=Resolve-ReportPath $Context.Reports ($Context.StageRelative+'\Raw Data\Battery Report.xml'); $xmlText=Get-Content -Raw -LiteralPath $xml }
    $report=Read-BatteryArtifacts $htmlText $xmlText $htmlExit $xmlExit
    $report|Add-Member -NotePropertyName HtmlSeconds -NotePropertyValue $htmlTime
    $report|Add-Member -NotePropertyName XmlSeconds -NotePropertyValue $xmlTime
    $report
}
