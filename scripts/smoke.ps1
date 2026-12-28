param([string]$AppDir,[switch]$Feedback,[switch]$Editor,[switch]$Unicode,[switch]$Fonts,[switch]$Updates,[switch]$LiveFeed,[switch]$Portable,[switch]$Release,[switch]$Handbook,[switch]$LiveHandbook)
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$app = if ($AppDir) { [IO.Path]::GetFullPath($AppDir) } else { Join-Path $root 'dist/MiniCpp' }
$run = [IO.Directory]::CreateDirectory((Join-Path $root ('.build-cache/smoke-' + [Guid]::NewGuid().ToString('N')))).FullName
$harness = Join-Path $app ('Smoke-' + [Guid]::NewGuid().ToString('N') + '.exe')
$csc = Join-Path $env:WINDIR 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'
try {
    $src = if ($Handbook -or $LiveHandbook) { 'HandbookSmoke.cs' } elseif ($Release) { 'ReleaseSmoke.cs' } elseif ($Portable) { 'PortableSmoke.cs' } elseif ($Updates -or $LiveFeed) { 'UpdateSmoke.cs' } elseif ($Feedback -or $Editor -or $Unicode -or $Fonts) { 'FeedbackSmoke.cs' } else { 'Smoke.cs' }
    & $csc '/nologo' '/codepage:65001' '/platform:x64' '/target:exe' '/r:System.Core.dll' '/r:System.Xml.Linq.dll' '/r:System.Net.Http.dll' '/r:System.Windows.Forms.dll' '/r:System.Drawing.dll' '/r:System.IO.Compression.dll' '/r:System.IO.Compression.FileSystem.dll' "/r:$app/ScintillaNET.dll" "/out:$harness" (Join-Path $PSScriptRoot $src)
    if ($LASTEXITCODE -ne 0) { throw 'Could not build smoke harness.' }
    Copy-Item -LiteralPath (Join-Path $app 'MiniCpp.exe.config') -Destination "$harness.config"
    if ($Handbook -or $LiveHandbook) {
        & $harness $run (Join-Path $root 'handbook/handbook.xml') $LiveHandbook.IsPresent
    } elseif ($Release) {
        $zip=@(Get-ChildItem -LiteralPath (Join-Path $root 'artifacts') -Filter '*-Update.zip')
        if($zip.Count -ne 1){throw 'Expected one update ZIP'}
        & $harness $run $zip[0].FullName (Join-Path $root 'artifacts/update.json')
    } elseif ($LiveFeed) { & $harness --live-feed } elseif ($Updates) { & $harness } elseif ($Fonts) { & $harness $run fonts } elseif ($Unicode) { & $harness $run unicode } elseif ($Editor) { & $harness $run editor } else { & $harness $run }
    if ($LASTEXITCODE -ne 0) { throw "Smoke failed. Files: $run" }
} finally { foreach ($generated in $harness,"$harness.config") { if (Test-Path -LiteralPath $generated) { Remove-Item -LiteralPath $generated -Force } } }
