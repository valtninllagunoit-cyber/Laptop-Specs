function Assert-PortablePackageIntegrity([string]$Root) {
    $manifestPath=Join-Path $Root 'Package Manifest.json'
    if (!(Test-Path -LiteralPath $manifestPath)) {return 'Development source (no release manifest)'}
    Assert-NoRedirection $manifestPath
    $manifest=Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
    if ($manifest.Algorithm -ne 'SHA-256' -or !$manifest.Files.Count) {throw 'Portable package manifest invalid; inspection was not started'}
    $seen=@{}
    foreach ($file in $manifest.Files) {
        if ($seen.ContainsKey([string]$file.File)) {throw 'Duplicate package manifest path'};$seen[[string]$file.File]=$true
        $path=Resolve-ReportPath $Root $file.File
        if (!(Test-Path -LiteralPath $path -PathType Leaf) -or (Get-Item -LiteralPath $path).Length -ne $file.Length -or (Get-ReportHash $path).Hash -ne $file.SHA256) {throw ('Package integrity failure: '+$file.File+'; use a complete verified package')}
    }
    return $manifest.Version
}
