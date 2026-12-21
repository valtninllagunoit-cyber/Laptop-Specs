# Fixed read-only command only. Private output is transported over an ACL-protected pipe, never a temporary file.
param([Parameter(Mandatory=$true)][string]$PipeName,[Parameter(Mandatory=$true)][string]$Nonce,[switch]$Assisted)
$ErrorActionPreference='Stop'
if($PipeName -notmatch '^LaptopEvidence-[a-f0-9]{32}$' -or $Nonce -notmatch '^[a-f0-9]{32}$'){throw 'Invalid console session'}
. (Join-Path $PSScriptRoot 'Core.ps1')
. (Join-Path $PSScriptRoot 'RegistrationPresentation.ps1')
Add-Type -TypeDefinition 'using System;using System.Runtime.InteropServices;public static class EvidenceConsoleHost15{[DllImport("kernel32.dll")]public static extern IntPtr GetConsoleWindow();[DllImport("kernel32.dll")]public static extern uint GetConsoleProcessList([Out]uint[] list,uint size);}'
$pipe=New-Object IO.Pipes.NamedPipeClientStream '.', $PipeName,([IO.Pipes.PipeDirection]::InOut)
$failureCode='HOST_FAILURE'
try {
    [Console]::Title='Laptop Specs - Remote Management - '+$Nonce
    $pipe.Connect(15000)
    if($Assisted -and ([string](Read-Host 'Maximize this console and enter dsregcmd /status (or leave blank to cancel)')).Trim() -ine 'dsregcmd /status'){
        $failureCode='COMMAND_DECLINED'
        throw 'Assisted command cancelled'
    }
    $time=(Get-Date).ToUniversalTime().ToString('o')
    $text=(& "$env:WINDIR\System32\dsregcmd.exe" /status 2>&1 | Out-String -Width 160);$exitCode=$LASTEXITCODE
    if($text.Length -gt 1MB){$failureCode='OUTPUT_LIMIT';throw 'Native registration output exceeds console evidence limit'}
    $privilege=Get-InspectionPrivilege
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    try{$privilege | Add-Member ExecutionContext $(if($identity.IsSystem){'LocalSystem'}elseif($privilege.Level -eq 'Administrator'){'Elevated application account'}else{'Application user token'})}finally{$identity.Dispose()}
    $privilege | Add-Member IntendedInteractiveUser 'NOT VERIFIED: command inherits the application token; original desktop user and unelevated SSO state are not established'
    Write-EvidencePipeFrame15 $pipe @{State='COMMAND';Nonce=$Nonce;ProcessId=$PID;Text=$text;ExitCode=$exitCode;Privilege=$privilege;CollectedAt=$time}
    # Enlarge this dedicated console at the existing font size; never shrink text or change system settings.
    try {
        $width=[math]::Min(124,[Console]::LargestWindowWidth);$height=[math]::Min(58,[Console]::LargestWindowHeight)
        [Console]::SetBufferSize([math]::Max($width,[Console]::BufferWidth),[math]::Max($height,[Console]::BufferHeight))
        [Console]::SetWindowSize($width,$height);[Console]::SetWindowPosition(0,0)
    }catch{ # Smaller hosts use clearly labeled continuation pages; identity verification still decides acceptance.
    }
    $columns=[math]::Max(30,[math]::Min(120,[Console]::WindowWidth-4))
    $contextLine='Context: '+$privilege.ExecutionContext+'; original interactive user NOT VERIFIED'
    $reserved=5+2*[math]::Ceiling(65.0/$columns)+[math]::Ceiling($contextLine.Length/[double]$columns)
    $rows=[math]::Min(120,[Console]::WindowHeight-$reserved)
    if($rows -lt 5){$failureCode='VIEWPORT_TOO_SMALL';throw 'Console viewport cannot display readable evidence'}
    $pages=@(Split-RegistrationEvidencePages $text $columns $rows)
    if($pages.Count -gt 64){$failureCode='OUTPUT_LIMIT';throw 'Console output exceeds bounded page review; structured indicators remain available'}
    for($i=0;$i -le $pages.Count;$i++) {
        $request=Read-EvidencePipeFrame15 $pipe;if($request.Nonce -ne $Nonce -or $request.Action -ne 'NEXT'){throw 'Unsupported console control message'}
        if($i -eq $pages.Count){Write-EvidencePipeFrame15 $pipe @{Nonce=$Nonce;ProcessId=$PID;State='DONE'};break}
        $marker='Inspection '+$Nonce+' page '+($i+1)
        $pageText=$marker+"`n"+'PS> dsregcmd /status'+"`n"+$contextLine+"`n"+'View: selected actual sections; blank margins omitted'+"`n"+$pages[$i].Text+"`n"+'End '+$marker
        [Console]::Clear()
        [Console]::WriteLine($pageText)
        if($Assisted -and $i -eq 0){
            $answer=([string](Read-Host 'Type YES and press Enter to confirm this inspection output and start capture automatically')).Trim()
            if($answer -ine 'YES'){$failureCode='CONFIRMATION_DECLINED';throw 'Assisted evidence declined'}
            [Console]::Clear()
            [Console]::WriteLine($pageText)
        }
        $processes=New-Object uint32[] 256;$count=[EvidenceConsoleHost15]::GetConsoleProcessList($processes,256);if($count -gt 256){throw 'Shared console process list exceeds limit'}
        Write-EvidencePipeFrame15 $pipe @{Nonce=$Nonce;State='READY';Handle=[EvidenceConsoleHost15]::GetConsoleWindow().ToInt64();ProcessId=$PID;ConsoleProcesses=@($processes | Select-Object -First $count);Page=($i+1);PageCount=$pages.Count;PageRole=$pages[$i].Role;Sections=$pages[$i].Sections;PageText=$pageText;TechnicianConfirmed=[bool]$Assisted}
    }
}catch{
    if($pipe.IsConnected){
        # Never forward raw output or arbitrary child exception text.
        try {Write-EvidencePipeFrame15 $pipe @{Nonce=$Nonce;ProcessId=$PID;State='ERROR';Code=$failureCode}}catch{}
    }
}finally{$pipe.Dispose()}
