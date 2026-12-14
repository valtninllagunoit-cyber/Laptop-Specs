# Runtime-independent SHA-256 and finalized PNG validation. No live queries at import.
function Get-ReportHash {
    param([Parameter(Mandatory=$true,Position=0)][string]$LiteralPath,[ValidateSet('SHA256')][string]$Algorithm='SHA256',[int]$Attempts=3)
    Assert-NoRedirection $LiteralPath
    for ($attempt=1;$attempt -le $Attempts;$attempt++) {
        $stream=$null;$sha=$null
        try {
            $stream=[IO.File]::Open($LiteralPath,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
            $sha=[Security.Cryptography.SHA256]::Create()
            return [pscustomobject]@{Algorithm='SHA256';Hash=[BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','');Path=[IO.Path]::GetFullPath($LiteralPath)}
        } catch [IO.IOException] {if ($attempt -eq $Attempts) {throw};Start-Sleep -Milliseconds (100*$attempt)}
        finally {if ($sha) {$sha.Dispose()};if ($stream) {$stream.Dispose()}}
    }
}
function Get-FinalizedPngFacts {
    param([Parameter(Mandatory=$true)][string]$Path,[int]$Attempts=3)
    Assert-NoRedirection $Path
    Add-Type -AssemblyName System.Drawing
    for ($attempt=1;$attempt -le $Attempts;$attempt++) {
        $stream=$null;$image=$null;$bitmap=$null;$sha=$null
        try {
            $stream=[IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
            if ($stream.Length -lt 24) {throw 'PNG empty or truncated'}
            $magic=New-Object byte[] 8;$null=$stream.Read($magic,0,8)
            if ([BitConverter]::ToString($magic) -ne '89-50-4E-47-0D-0A-1A-0A') {throw 'File is not a PNG'}
            $stream.Position=0;$image=[Drawing.Image]::FromStream($stream,$true,$true)
            if ($image.RawFormat.Guid -ne [Drawing.Imaging.ImageFormat]::Png.Guid -or $image.Width -lt 100 -or $image.Height -lt 100 -or ([long]$image.Width*$image.Height) -gt 40000000) {throw 'PNG format or dimensions invalid'}
            $bitmap=New-Object Drawing.Bitmap $image;$null=$bitmap.GetPixel($bitmap.Width-1,$bitmap.Height-1)
            $stream.Position=0;$sha=[Security.Cryptography.SHA256]::Create();$hash=[BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','')
            return [pscustomobject]@{SHA256=$hash;Width=$bitmap.Width;Height=$bitmap.Height;Length=$stream.Length;Format='PNG';ValidatedAt=(Get-Date).ToUniversalTime().ToString('o')}
        } catch [IO.IOException] {if ($attempt -eq $Attempts) {throw};Start-Sleep -Milliseconds (100*$attempt)}
        finally {if ($sha) {$sha.Dispose()};if ($bitmap) {$bitmap.Dispose()};if ($image) {$image.Dispose()};if ($stream) {$stream.Dispose()}}
    }
}
