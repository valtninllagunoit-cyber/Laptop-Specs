param([Parameter(Mandatory)][string]$ResultPath)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
$scripts=Join-Path $root 'scripts\Legacy\Scripts'
. (Join-Path $scripts 'Core.ps1')
. (Join-Path $scripts 'ScreenshotCapture.ps1')
$checks=New-Object 'Collections.Generic.List[string]'
function Check($Value,$Label){if(!$Value){throw $Label};$checks.Add($Label)}
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes,System.Windows.Forms
$state=[hashtable]::Synchronized(@{})
$ui=[PowerShell]::Create()
$space=[RunspaceFactory]::CreateRunspace()
$space.ApartmentState='STA'
$space.Open()
$ui.Runspace=$space
$null=$ui.AddScript({
    param($state)
    $ErrorActionPreference='Stop'
    $form=New-Object Windows.Forms.Form
    try {
        $form.Text='Synthetic readiness test'
        $form.ShowInTaskbar=$false
        $form.Width=450;$form.Height=435
        for($i=0;$i -lt 30;$i++){
            $label=New-Object Windows.Forms.Label
            $label.Text="Fixture $i";$label.Left=140*($i%3);$label.Top=32*[math]::Floor($i/3)
            $form.Controls.Add($label)
        }
        $form.Show()
        $state.Handle=$form.Handle
        $timer=[Diagnostics.Stopwatch]::StartNew()
        while(!$state.Stop -and $timer.Elapsed.TotalSeconds -lt 35){
            if($state.Change){$form.Controls[0].Text='Updated proof';$state.Updated=$true;$state.Change=$false}
            [Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 10
        }
    } finally {$form.Dispose()}
}).AddArgument($state)
$job=$ui.BeginInvoke()
$before=@();$after=@()
try {
    $limit=[Diagnostics.Stopwatch]::StartNew()
    while(!$state.Handle -and !$job.IsCompleted -and $limit.Elapsed.TotalSeconds -lt 10){Start-Sleep -Milliseconds 20}
    Check ($state.Handle -and !$job.IsCompleted) 'Created only the synthetic utility'
    $element=[Windows.Automation.AutomationElement]::FromHandle($state.Handle)
    function Read-Fixture([bool]$Cached){
        if($Cached){$sample=Get-ReadinessNodes44 $element;if(!$sample.Cached){throw 'Cache unavailable'};$nodes=$sample.Nodes}
        else{$nodes=$element.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)}
        foreach($node in $nodes){
            if($Cached){$info=$node.Cached}else{$info=$node.Current}
            if(!$info.IsOffscreen -and $info.Name -match '^(Fixture |Updated proof)'){"$($info.Name)/$($info.ClassName)/$($info.ControlType.ProgrammaticName)"}
        }
    }
    for($i=0;$i -lt 7;$i++){
        foreach($cached in @([bool]($i%2),[bool](!($i%2)))){
            $watch=[Diagnostics.Stopwatch]::StartNew()
            $rows=@(Read-Fixture $cached)
            $watch.Stop()
            if($cached){$new=$rows;if($i){$after+=$watch.Elapsed.TotalMilliseconds}}
            else{$old=$rows;if($i){$before+=$watch.Elapsed.TotalMilliseconds}}
        }
        Check ($old.Count -eq 30 -and ($old -join '|') -ceq ($new -join '|')) "Matching names, visibility, control types and classes $i"
    }
    $state.Change=$true
    while(!$state.Updated -and !$job.IsCompleted -and $limit.Elapsed.TotalSeconds -lt 25){Start-Sleep -Milliseconds 20}
    Check ($state.Updated -and ((Read-Fixture $true) -match '^Updated proof')) 'Fresh snapshot sees changed page'
    $fake=[pscustomobject]@{Calls=0}
    $fake|Add-Member ScriptMethod FindAll { $this.Calls++;if($this.Calls -eq 1){throw 'Unsupported cache'};return 'live' }
    $fallback=Get-ReadinessNodes44 $fake
    Check (!$fallback.Cached -and $fallback.Nodes -eq 'live' -and $fake.Calls -eq 2) 'Unsupported cache falls back to fresh read'
} finally {
    $state.Stop=$true
    try{$null=$ui.EndInvoke($job)}finally{$ui.Dispose();$space.Dispose()}
}
[pscustomobject]@{Passed=$checks.Count;Checks=$checks.ToArray();PowerShell=$PSVersionTable.PSVersion.ToString();Synthetic=$true;LiveMs=$before;CachedMs=$after}|ConvertTo-Json|Set-Content -LiteralPath $ResultPath -Encoding UTF8
