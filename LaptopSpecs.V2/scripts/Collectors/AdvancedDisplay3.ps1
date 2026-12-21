function Open-SettingsPage42([ValidateSet('ms-settings:display-advanced','ms-settings:activation')][string]$Uri) {
    # A URI may activate an existing app without returning any process. The
    # verified window, never the shell launch result, identifies the utility.
    try { Start-Process -FilePath $Uri -ErrorAction Stop }
    catch { throw ('Settings link launch failed for '+$Uri+' ('+$_.Exception.GetType().Name+'). Check Settings access and retry.') }
}

# Pure field validation shared by live navigation and offline regression fixtures.
function Get-AdvancedDisplayFields3([string[]]$Names) {
    $Names=@($Names|Where-Object {$_}|ForEach-Object {$_.Trim() -replace '\s+',' '})
    if(!@($Names|Where-Object {$_ -match '^Advanced display(?: settings)?$'}).Count){throw 'Advanced Display heading missing; general Display is not accepted'}
    if(!@($Names|Where-Object {$_ -match '^Desktop (mode|resolution)\b'}).Count -or !@($Names|Where-Object {$_ -match '^Active signal (mode|resolution)\b'}).Count){throw 'Advanced Display desktop/signal labels are unavailable'}
    if(!@($Names|Where-Object {$_ -match '\d+\s*[x\u00D7]\s*\d+'}).Count -or !@($Names|Where-Object {$_ -match '\d+(?:[.,]\d+)?\s*Hz'}).Count){throw 'Advanced Display resolution or refresh values are unavailable'}
    if(!@($Names|Where-Object {$_ -match 'Display \d|Connected to|Internal Display'}).Count){throw 'Advanced Display selected display identity is unavailable'}
    (@($Names|Where-Object {$_ -match '^Display \d+:|^Connected to|^Internal Display|^Desktop (mode|resolution)|^Active signal (mode|resolution)|^\d+\s*[x\u00D7]\s*\d+|^\d+([.,]\d+)?\s*Hz'}|Sort-Object -Unique) -join '|')
}


# Alpha 5.0: on the Intel NUC (Windows 10 19045, Microsoft Basic Display Adapter) Advanced Display never became
# ready in two runs. Record which known Settings labels were visible when it failed. Fixed label whitelist only:
# no monitor names, adapter names, account text or values. Pure part kept separate for offline fixtures.
function Get-DisplayPageFactsFromNames50([string[]]$Names,[int]$AdvancedLinks,[int]$InvokableLinks) {
    $known=@('Display','Advanced display','Advanced display settings','Scale and layout','Display resolution','Multiple displays','Night light','Display information','Choose display')
    $seen=@($known|Where-Object {$Names -contains $_})
    'visible Settings labels: '+$(if($seen.Count){$seen -join ', '}else{'none of the known labels'})+'; Advanced display links '+$AdvancedLinks+' ('+$InvokableLinks+' invokable); Windows build '+[Environment]::OSVersion.Version.Build
}
function Get-DisplayPageFacts50($Root) {
    $nodes=@($Root.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)|Select-Object -First 600)
    $names=@($nodes|Where-Object {!$_.Current.IsOffscreen}|ForEach-Object {($_.Current.Name -replace '\s+',' ').Trim()})
    $links=@($nodes|Where-Object {$_.Current.Name -match '^Advanced display(?: settings)?$' -and $_.Current.ControlType -ne [Windows.Automation.ControlType]::Text})
    $invokable=@($links|Where-Object {$p=$null;$_.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$p)})
    Get-DisplayPageFactsFromNames50 $names $links.Count $invokable.Count
}

function Test-SelectedScreen4([string]$Proof,[int]$Number) {
    $indices=@([regex]::Matches($Proof,'(?i)(?:^|\|)Display (\d+):\s*Connected to\b') |
        ForEach-Object {[int]$_.Groups[1].Value} | Sort-Object -Unique)
    return ($Number -gt 0 -and $indices.Count -eq 1 -and $indices[0] -eq $Number)
}

# Settings "Display n" numbers shown as connected on the current page (pure; offline fixtures use it).
function Get-ShownDisplayNumbers46([string]$Proof) {
    @([regex]::Matches($Proof,'(?i)(?:^|\|)Display (\d+):\s*Connected to\b') | ForEach-Object {[int]$_.Groups[1].Value} | Sort-Object -Unique)
}

# Display labels only (selector, "Connected to" header and resolution). Monitor model and adapter
# names are hardware descriptions, not account data. Bounded for the diagnostic channel.
function Get-DisplayProofSummary46([string]$Proof) {
    $parts=@($Proof -split '\|' | Where-Object {$_ -match '^Display \d+:|^\d+\s*[x\u00D7]\s*\d+'} | Select-Object -First 6)
    if(!$parts.Count){return 'no display identity labels'}
    $text=$parts -join '; '
    if($text.Length -gt 300){$text=$text.Substring(0,300)}
    $text
}

# Every Settings display number on the page: connected headers plus the chooser label.
function Get-ProofDisplayNumbers46([string]$Proof) {
    @([regex]::Matches($Proof,'(?i)(?:^|\|)Display (\d+):') | ForEach-Object {[int]$_.Groups[1].Value} | Sort-Object -Unique)
}

# Empty when the page agrees with the native CCD identity; otherwise a specific reason.
# A missing "Connected to" header is tolerated only when one display number is shown at all.
function Test-DisplayExpectation46([string]$Proof,$Context) {
    $shown=@(Get-ProofDisplayNumbers46 $Proof)
    if($shown.Count -ne 1){return ('Settings shows '+$shown.Count+' distinct display numbers')}
    if(@(Get-ShownDisplayNumbers46 $Proof).Count -gt 1){return 'Settings shows several connected display headers'}
    $adapter=[string]$Context.ExpectedAdapter
    $header=[regex]::Match($Proof,'(?i)(?:^|\|)Display \d+:\s*Connected to ([^|]+)')
    if($adapter -and $header.Success){
        $header=$header.Groups[1].Value
        $normalize={param($s) (($s -replace '(?i)\(R\)|\(TM\)|\s|\u00AE|\u2122','')).ToUpperInvariant()}
        if((& $normalize $header) -cne (& $normalize $adapter)){return ('Settings adapter differs from native adapter '+$adapter)}
    }
    if($Context.ExpectedWidth -and $Context.ExpectedHeight -and $Proof -notmatch ('(?:^|\|)'+[int]$Context.ExpectedWidth+'\s*[x\u00D7]\s*'+[int]$Context.ExpectedHeight+'\b')){
        return ('Settings desktop mode differs from native '+[int]$Context.ExpectedWidth+' x '+[int]$Context.ExpectedHeight)
    }
    if([string]$Context.DisplaySelection -eq 'Label' -and ($Proof -split '\|') -notcontains ('Display '+$shown[0]+': '+[string]$Context.ExpectedLabel)){
        return ('Settings selector does not show '+[string]$Context.ExpectedLabel)
    }
    ''
}

# Settings number for a unique native label among the chooser options (pure).
function Select-ScreenNumberByLabel46([string[]]$Options,[string]$Label) {
    if(!$Label){throw 'Display has no Settings label to match. Select the requested screen manually and retry.'}
    $matched=@($Options | Where-Object {$_ -match '^Display (\d+):\s+(.+)$' -and $Matches[2].Trim() -eq $Label} | ForEach-Object {[int](([regex]::Match($_,'^Display (\d+):')).Groups[1].Value)} | Sort-Object -Unique)
    if($matched.Count -ne 1){throw ('No unique Settings display option for '+$Label+' (options: '+((@($Options)|Select-Object -First 6) -join '; ')+'). Select the requested screen manually and retry.')}
    $matched[0]
}

function Get-AdvancedScreenSelector46([IntPtr]$Handle) {
    $root=[Windows.Automation.AutomationElement]::FromHandle($Handle)
    $condition=New-Object Windows.Automation.PropertyCondition ([Windows.Automation.AutomationElement]::ControlTypeProperty),([Windows.Automation.ControlType]::ComboBox)
    $selectors=@($root.FindAll([Windows.Automation.TreeScope]::Descendants,$condition) |
        Where-Object {$_.Current.IsEnabled -and !$_.Current.IsOffscreen -and $_.Current.Name -match '^(Select a display to view or change its settings|Display \d+:)'})
    if($selectors.Count -ne 1){throw ('Display chooser is not unique ('+$selectors.Count+' found). Select the requested display in Advanced display and retry.')}
    $selectors[0]
}

# Bounded wait for realized chooser items instead of one fixed sleep.
function Get-AdvancedScreenItems46($Selector,[int]$TimeoutMilliseconds=1500) {
    $clock=[Diagnostics.Stopwatch]::StartNew()
    do {
        $items=@($Selector.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition) |
            Where-Object {$_.Current.ControlType -eq [Windows.Automation.ControlType]::ListItem -and $_.Current.Name -match '^Display \d+:\s+'})
        if($items.Count){return $items}
        Start-Sleep -Milliseconds 100
    } while($clock.ElapsedMilliseconds -lt $TimeoutMilliseconds)
    @()
}

# Read the chooser option names without selecting anything.
function Get-AdvancedScreenOptions46([IntPtr]$Handle) {
    $selector=Get-AdvancedScreenSelector46 $Handle
    $expand=$selector.GetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern)
    $expand.Expand()
    try { @(Get-AdvancedScreenItems46 $selector | ForEach-Object {($_.Current.Name -replace '\s+',' ').Trim()}) }
    finally { if($expand.Current.ExpandCollapseState -eq [Windows.Automation.ExpandCollapseState]::Expanded){$expand.Collapse()} }
}

# Only the display chooser. Never invoke a refresh-rate or resolution option.
function Select-AdvancedScreen4([IntPtr]$Handle,[int]$Number) {
    $selector=Get-AdvancedScreenSelector46 $Handle
    $expand=$selector.GetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern)
    $expand.Expand()
    try {
        $items=@(Get-AdvancedScreenItems46 $selector)
        $names=@($items | Where-Object {$_.Current.Name -match ('^Display '+$Number+':\s+')})
        if($names.Count -ne 1){throw ('No unique display option for Settings Display '+$Number+' (options: '+((@($items|ForEach-Object {$_.Current.Name})|Select-Object -First 6) -join '; ')+'). Select the requested screen manually and retry.')}
        $names[0].GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select()
    } finally {
        if($expand.Current.ExpandCollapseState -eq [Windows.Automation.ExpandCollapseState]::Expanded){$expand.Collapse()}
    }
}

# ---------------------------------------------------------------------------------------------------------------
# Alpha 5.1 alternative evidence: the classic Display adapter properties sheet (rundll32 display.dll,ShowAdapterSettings).
# Used only when the primary page (Task Manager GPU page, Advanced Display) is unavailable or failed. Its Win32 controls
# are reliably exposed to UI Automation on Windows 10 and 11. Nothing is changed: the sheet is opened, read, captured and
# closed with WM_CLOSE (Cancel). Pixels are never altered or annotated; the explanation travels beside the image.
# ---------------------------------------------------------------------------------------------------------------

# Pure: adapter and monitor facts from accessible controls ({AutomationId, Name}). Label controls are required beside
# each value so a changed dialog layout yields "Unknown" instead of mislabelled values.
function Get-AdapterSheetFacts51([object[]]$Controls) {
    $controls=@($Controls|Where-Object {$_})
    $byId=@{};foreach($c in $controls){$id=[string]$c.AutomationId;if($id -and !$byId.ContainsKey($id)){$byId[$id]=([string]$c.Name).Trim()}}
    $names=@($controls|ForEach-Object {([string]$_.Name).Trim()})
    $facts=[ordered]@{Tab='Unknown'}
    if($names -contains 'Adapter Information' -and $names -contains 'Chip Type:' -and $names -contains 'Adapter String:'){
        $facts.Tab='Adapter'
        foreach($pair in @(@('AdapterType','202'),@('ChipType','204'),@('DacType','205'),@('AdapterString','210'),@('BiosInformation','211'),
            @('TotalAvailableGraphicsMemory','209'),@('DedicatedVideoMemory','206'),@('SystemVideoMemory','207'),@('SharedSystemMemory','208'))){$facts[$pair[0]]=[string]$byId[$pair[1]]}
    } elseif($names -contains 'Monitor Type' -and $names -notcontains 'Adapter Information' -and $byId.ContainsKey('202')){
        # Windows 11 26300 shows only the Monitor Type group; older builds add Monitor Settings with a refresh-rate list.
        $facts.Tab='Monitor'
        $facts.MonitorType=[string]$byId['202']
        $rate=@($controls|Where-Object {$_.ClassName -eq 'ComboBox' -or $_.Type -eq 'ComboBox'}|ForEach-Object {([string]$_.Value).Trim()}|Where-Object {$_ -match '^\d+\s*Hertz$'})
        $facts.RefreshRate=if($rate.Count -eq 1){$rate[0]}else{''}
    }
    [pscustomobject]$facts
}
function Get-NormalizedAdapterName51([string]$Name) {(($Name -replace '\((R|TM|C)\)|®|™','' -replace '\s+',' ').Trim()).ToLowerInvariant()}
# Pure: the sheet proves the expected adapter only by an exact (normalized) Adapter Type or Adapter String match.
function Test-AdapterSheetMatch51($Facts,[string]$Expected) {
    $want=Get-NormalizedAdapterName51 $Expected
    [bool]($Facts.Tab -eq 'Adapter' -and $want -and ((Get-NormalizedAdapterName51 $Facts.AdapterType) -eq $want -or (Get-NormalizedAdapterName51 $Facts.AdapterString) -eq $want))
}
# Pure: the reviewer-facing explanation shown beside (never on) the alternative image.
function Get-AlternativeExplanation51([string]$Category,$Facts,[string]$PrimaryReason) {
    if($Category -eq 'GPU'){
        # Alpha 5.2: total available memory is mostly shared system RAM; name its parts so it is never read as dedicated.
        $parts=@(@(@('dedicated video memory',$Facts.DedicatedVideoMemory),@('shared system memory',$Facts.SharedSystemMemory))|Where-Object {$_[1]}|ForEach-Object {$_[0]+' '+$_[1]})
        $memory=if($Facts.TotalAvailableGraphicsMemory){' Windows reports '+$Facts.TotalAvailableGraphicsMemory+' total available graphics memory'+$(if($parts.Count){' ('+($parts -join ', ')+')'}else{''})+'.'}else{''}
        $generic=(Get-NormalizedAdapterName51 $Facts.AdapterType) -eq 'microsoft basic display adapter'
        return ('Captured using Display adapter properties: adapter '+$Facts.AdapterType+$(if($Facts.ChipType){', chip type '+$Facts.ChipType}else{''})+'.'+$memory+
            $(if($generic){' Windows is using its generic display driver, so Task Manager offers no GPU performance page. The physical GPU model remains unverified by this image.'}else{' Task Manager GPU page was not captured: '+$PrimaryReason}))
    }
    $generic=$Facts.MonitorType -match '^(Generic PnP Monitor|Generic Non-PnP Monitor|Default Monitor)$'
    'Captured using Display adapter properties (Monitor tab): monitor type '+$Facts.MonitorType+$(if($generic){' (a generic Windows name that does not identify the monitor model)'}else{''})+
        $(if($Facts.RefreshRate){', screen refresh rate setting '+$Facts.RefreshRate}else{''})+
        '. Resolution and whether this is a built-in panel are not shown by this image. Advanced Display was not captured: '+$PrimaryReason
}
function Get-AdapterSheetControls51($Window) {
    @(foreach($e in @($Window.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition))){
        $c=$e.Current;if($c.IsOffscreen){continue}
        $value='';$pattern=$null
        if($e.TryGetCurrentPattern([Windows.Automation.ValuePattern]::Pattern,[ref]$pattern)){$value=$pattern.Current.Value}
        elseif($c.ClassName -eq 'ComboBox'){
            # Alpha 5.3: a drop-down list exposes its selected item through SelectionPattern, not ValuePattern. On the NUC
            # (Windows 10) the Monitor tab showed "64 Hertz" but its explanation had no refresh rate. Read-only.
            $value=$c.Name;$selection=$null
            try{if($e.TryGetCurrentPattern([Windows.Automation.SelectionPattern]::Pattern,[ref]$selection)){$item=@($selection.Current.GetSelection());if($item.Count -eq 1){$value=[string]$item[0].Current.Name}}}catch{}
        }
        [pscustomobject]@{AutomationId=$c.AutomationId;Name=$c.Name;ClassName=$c.ClassName;Type=($c.ControlType.ProgrammaticName -replace '^ControlType\.','');Value=$value}
    })
}
function Invoke-AdapterPropertiesCapture51([string]$Category,[string]$DeviceId,[string]$ExpectedAdapter,[string]$PrimaryReason) {
    $page=if($Category -eq 'GPU'){'Adapter'}else{'Monitor'}
    $process=Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\rundll32.exe') -ArgumentList 'display.dll,ShowAdapterSettings 0' -PassThru
    $created=[InspectionCapture]::ProcessCreation($process.Id);$handle=[IntPtr]::Zero
    try{
        $clock=[Diagnostics.Stopwatch]::StartNew();$window=$null
        $condition=New-Object Windows.Automation.PropertyCondition ([Windows.Automation.AutomationElement]::ProcessIdProperty),$process.Id
        do{
            $window=@([Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Children,$condition)|Where-Object {$_.Current.ClassName -eq '#32770' -and $_.Current.Name -match ' Properties$'})
            if($window.Count -ne 1){$window=$null;if($process.HasExited){throw 'NOT SUPPORTED: Display adapter properties did not open on this Windows installation'};Start-Sleep -Milliseconds 150}
        }while(!$window -and $clock.ElapsedMilliseconds -lt 8000)
        if(!$window){throw 'Display adapter properties window did not appear within 8 s'}
        $window=$window[0];$handle=[IntPtr]$window.Current.NativeWindowHandle
        if($page -eq 'Monitor' -and ![InspectionCapture]::SelectPropertySheetPage($handle,$process.Id,1)){throw 'Monitor page of Display adapter properties could not be selected'}
        # Readiness: two consecutive identical samples with the expected page and its value fields present.
        $last=$null;$stable=0;$facts=$null
        do{
            $root=[Windows.Automation.AutomationElement]::FromHandle($handle)
            $facts=Get-AdapterSheetFacts51 @(Get-AdapterSheetControls51 $root)
            $complete=($facts.Tab -eq $page -and $(if($page -eq 'Adapter'){[bool]$facts.AdapterType}else{[bool]$facts.MonitorType}))
            $sample=($facts|ConvertTo-Json -Compress)
            if($complete -and $sample -ceq $last){$stable++}elseif($complete){$stable=1}else{$stable=0}
            $last=$sample
            if($stable -lt 2){Start-Sleep -Milliseconds 150}
        }while($stable -lt 2 -and $clock.ElapsedMilliseconds -lt 8000)
        if($stable -lt 2){throw ('Display adapter properties '+$page+' page not verified (observed '+$facts.Tab+')')}
        $matched=if($page -eq 'Adapter'){Test-AdapterSheetMatch51 $facts $ExpectedAdapter}else{$true}
        if(!$matched){throw ('Display adapter properties show "'+$facts.AdapterType+'", not the requested adapter "'+$ExpectedAdapter+'"; no image kept')}
        $image=[InspectionCapture]::Window($handle);$method=[InspectionCapture]::LastMethod
        try{
            $after=Get-AdapterSheetFacts51 @(Get-AdapterSheetControls51 ([Windows.Automation.AutomationElement]::FromHandle($handle)))
            if(($after|ConvertTo-Json -Compress) -cne $last -or [InspectionCapture]::ProcessCreation($process.Id) -ne $created){throw 'Display adapter properties changed during capture'}
            $memory=New-Object IO.MemoryStream
            try{$image.Save($memory,[Drawing.Imaging.ImageFormat]::Png);$png=[Convert]::ToBase64String($memory.ToArray())}finally{$memory.Dispose()}
        }finally{$image.Dispose()}
        [pscustomobject]@{Png=$png;Provenance=[pscustomobject]@{Category=$Category;DeviceId=$DeviceId;EvidenceRole='Alternative';AlternativeSource='Display adapter properties';
            AlternativeProof=[pscustomobject]@{Tab=$page;AdapterMatched=[bool]$matched;ExpectedAdapter=$ExpectedAdapter;Facts=$facts;PrimaryReason=$PrimaryReason};
            Explanation=(Get-AlternativeExplanation51 $Category $facts $PrimaryReason);PageVerified=$true;Owned41=$true;ProcessId=$process.Id;ProcessCreated=$created;Handle=$handle.ToInt64();
            CaptureMethod=$method;CapturedAt=[datetime]::UtcNow.ToString('o');Privacy='Adapter and monitor facts only; no account or registration data on this page'}}
    }finally{
        if($handle -ne [IntPtr]::Zero){$null=[InspectionCapture]::CloseOwnedDialog($handle,$process.Id)}
        if(!$process.WaitForExit(3000) -and [InspectionCapture]::ProcessCreation($process.Id) -eq $created){Stop-Process -Id $process.Id -ErrorAction SilentlyContinue}
    }
}

# ---- Alpha 5.2 -------------------------------------------------------------------------------------------------------
# Pure: the System Information "Processor" row naming the collected CPU, or $null. msinfo32 lists one row per socket;
# identical rows count once. Only text that starts with the collected processor name is accepted.
function Get-ProcessorRow52([string[]]$Names,[string]$CpuName) {
    $want=(($CpuName -replace '\s+',' ').Trim())
    if($want.Length -lt 6 -or !@(@($Names)|Where-Object {$_ -ceq 'Processor'}).Count){return $null}
    $rows=@(@($Names)|Where-Object {$_}|ForEach-Object {($_ -replace '\s+',' ').Trim()}|Where-Object {$_.StartsWith($want,[StringComparison]::OrdinalIgnoreCase)}|Sort-Object -Unique)
    if($rows.Count -eq 1 -and $rows[0].Length -le 200){return $rows[0]}
    $null
}
# Pure: text that must never appear in licensing evidence (product keys, Product IDs, installation IDs, accounts).
function Test-LicensingTextPrivate52([string]$Text) {
    return $Text -match '(?i)(?:[A-Z0-9]{5}-){4}[A-Z0-9]{5}|\b[A-Z0-9]{25}\b|\b\d{5}-\d{5}-\d{5}-[A-Z0-9]{5}\b|partial product key|installation id|product key channel|[\w.+-]+@[\w.-]+\.[a-zA-Z]{2,}'
}
# Pure: reads the Windows Script Host message produced by slmgr.vbs /xpr (en-US resource strings of slmgr.vbs).
# Accepts exactly one "Windows(R) ... edition:" product line with one known status sentence; anything else is rejected.
function Get-LicensingDialogFacts52([string]$Text) {
    $t=(($Text -replace '\s+',' ').Trim())
    if(Test-LicensingTextPrivate52 $t){return [pscustomobject]@{Accepted=$false;Reason='Licensing dialog shows key or identifier text; no image kept'}}
    if(([regex]::Matches($t,'Windows\(R\)')).Count -ne 1 -or $t -notmatch '^(Windows\(R\)[^:]{0,80}):\s*(.+)$'){return [pscustomobject]@{Accepted=$false;Reason='Not a single Windows expiration message'}}
    $product=$Matches[1].Trim();$message=$Matches[2].Trim()
    $map=@(
        @('^The machine is permanently activated\.$','Permanently activated','Activated',1),
        @('^(?:Volume|Timebased|Automatic VM) activation will expire .{4,40}$','Activated with expiration','Activated',1),
        @('^Windows is in Notification mode$','Not activated (notification mode)','Not activated',5),
        @('^(?:Initial|Additional|Non-genuine|Extended) grace period ends .{4,40}$','Not activated (grace period)','Not activated',-1),
        @('^Unlicensed$','Not activated (unlicensed)','Not activated',0))
    foreach($m in $map){if($message -match $m[0]){return [pscustomobject]@{Accepted=$true;Product=$product;Message=$message;Status=$m[1];Activation=$m[2];LicenseStatus=$m[3]}}}
    [pscustomobject]@{Accepted=$false;Reason='Unrecognized licensing status text'}
}
# The message box static text is exposed as Text on some builds and as Pane on others (Windows 11 26300); select it by
# its content, never by position: exactly one visible element naming the Windows product.
function Get-LicensingDialogMessages52([IntPtr]$Handle) {
    @([Windows.Automation.AutomationElement]::FromHandle($Handle).FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)|
        Where-Object {!$_.Current.IsOffscreen -and $_.Current.Name -match 'Windows\(R\)' -and $_.Current.ControlType -in @([Windows.Automation.ControlType]::Text,[Windows.Automation.ControlType]::Pane)})
}
function Get-LicensingDialogExplanation52($Facts,[string]$PrimaryReason) {
    'Captured using the Windows licensing dialog (slmgr /xpr, read-only): "'+$Facts.Message+'" ('+$Facts.Status+'). This dialog shows only the activation state, not the licensing channel, any key or the Settings page. Activation Settings page was not captured: '+$PrimaryReason
}
# Alpha 5.2: Windows Activation Status alternative. Runs the read-only expiration query of slmgr.vbs under the native
# Windows Script Host, so Windows itself draws its message box. Only the wscript process started here is read,
# captured and closed (WM_CLOSE to its own dialog). /xpr shows no key; /dli is never run (it shows a partial key).
function Invoke-LicensingDialogCapture52([string]$TargetId,[string]$PrimaryReason) {
    $wscript=Join-Path $env:SystemRoot 'System32\wscript.exe';$slmgr=Join-Path $env:SystemRoot 'System32\slmgr.vbs'
    if(!(Test-Path -LiteralPath $wscript) -or !(Test-Path -LiteralPath $slmgr)){throw 'NOT SUPPORTED: Windows Script Host or slmgr.vbs is not present'}
    # One argument string: an array element built with + inside a command argument is split and space-padded.
    $arguments='//NoLogo //I "'+$slmgr+'" /xpr'
    $process=Start-Process -FilePath $wscript -ArgumentList $arguments -PassThru
    $created=[InspectionCapture]::ProcessCreation($process.Id);$handle=[IntPtr]::Zero
    try{
        $clock=[Diagnostics.Stopwatch]::StartNew();$dialog=$null
        $condition=New-Object Windows.Automation.PropertyCondition ([Windows.Automation.AutomationElement]::ProcessIdProperty),$process.Id
        do{
            $dialog=@([Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Children,$condition)|Where-Object {$_.Current.ClassName -eq '#32770' -and $_.Current.Name -eq 'Windows Script Host'})
            if($dialog.Count -ne 1){$dialog=$null;if($process.HasExited){throw ('Windows licensing dialog was not shown (wscript exit code '+$process.ExitCode+')')};Start-Sleep -Milliseconds 150}
        }while(!$dialog -and $clock.ElapsedMilliseconds -lt 20000)
        if(!$dialog){throw 'Windows licensing dialog did not appear within 20 s'}
        $handle=[IntPtr]$dialog[0].Current.NativeWindowHandle
        # Readiness: two identical samples of the dialog text, with exactly one accepted status message.
        $last=$null;$stable=0;$facts=$null;$text=$null
        do{
            $texts=@(Get-LicensingDialogMessages52 $handle)
            $text=if($texts.Count -eq 1){$texts[0]}else{$null}
            $sample=if($text){$text.Current.Name}else{''}
            if($sample -and $sample -ceq $last){$stable++}elseif($sample){$stable=1}else{$stable=0}
            $last=$sample
            if($stable -lt 2){Start-Sleep -Milliseconds 150}
        }while($stable -lt 2 -and $clock.ElapsedMilliseconds -lt 23000)
        if($stable -lt 2){throw ('Windows licensing dialog text was not readable (message elements '+$texts.Count+', text length '+([string]$last).Length+')')}
        $facts=Get-LicensingDialogFacts52 $last
        if(!$facts.Accepted){throw ('Windows licensing dialog not accepted: '+$facts.Reason)}
        $rect=$text.Current.BoundingRectangle
        $image=[InspectionCapture]::Window($handle);$method=[InspectionCapture]::LastMethod
        try{
            # The status text must be painted in the captured pixels (same ink rule as the Settings page).
            $base=if($method -like '*CopyFromScreen*'){[InspectionCapture]::VisibleFrame($handle)}else{[InspectionCapture]::PhysicalBounds($handle)}
            $rendered=Test-RenderedStatus51 @([InspectionCapture]::InkFraction($image,[int]$rect.Left-$base.Left,[int]$rect.Top-$base.Top,[int]$rect.Width,[int]$rect.Height))
            if(!$rendered.Rendered){throw ('Windows licensing dialog text was not painted in the capture (ink '+$rendered.MinimumInk+')')}
            $after=@(Get-LicensingDialogMessages52 $handle)
            if($after.Count -ne 1 -or $after[0].Current.Name -cne $last -or [InspectionCapture]::ProcessCreation($process.Id) -ne $created){throw 'Windows licensing dialog changed during capture'}
            $memory=New-Object IO.MemoryStream
            try{$image.Save($memory,[Drawing.Imaging.ImageFormat]::Png);$png=[Convert]::ToBase64String($memory.ToArray())}finally{$memory.Dispose()}
        }finally{$image.Dispose()}
        [pscustomobject]@{Png=$png;Provenance=[pscustomobject]@{Category='Activation';DeviceId=$TargetId;EvidenceRole='Alternative';AlternativeSource='Windows licensing dialog (slmgr /xpr)';
            AlternativeProof=[pscustomobject]@{Message=$facts.Message;Product=$facts.Product;DialogStatus=$facts.Status;Activation=$facts.Activation;LicenseStatus=$facts.LicenseStatus;RenderedStatus=$rendered;PrimaryReason=$PrimaryReason};
            Explanation=(Get-LicensingDialogExplanation52 $facts $PrimaryReason);PageVerified=$true;Owned41=$true;ProcessId=$process.Id;ProcessCreated=$created;Handle=$handle.ToInt64();
            CaptureMethod=$method;CapturedAt=[datetime]::UtcNow.ToString('o');Privacy='Licensing status sentence only; no key, Product ID or account on this dialog'}}
    }finally{
        if($handle -ne [IntPtr]::Zero){$null=[InspectionCapture]::CloseOwnedDialog($handle,$process.Id)}
        if(!$process.WaitForExit(3000) -and [InspectionCapture]::ProcessCreation($process.Id) -eq $created){Stop-Process -Id $process.Id -ErrorAction SilentlyContinue}
        $process.Dispose()
    }
}
