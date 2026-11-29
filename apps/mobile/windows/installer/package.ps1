[CmdletBinding()]
param(
    [string]$BundleDirectory,
    [Parameter(Mandatory)][string]$OutputDirectory,
    [string]$InnoCompiler
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
if (-not $BundleDirectory) { $BundleDirectory = Join-Path $PSScriptRoot '../../build/windows/x64/runner/Release' }
$bundle = (Resolve-Path -LiteralPath $BundleDirectory).Path
foreach ($name in 'OwnNotes.exe', 'flutter_windows.dll', 'data/app.so', 'data/icudtl.dat',
                  'data/flutter_assets/AssetManifest.bin', 'msvcp140.dll', 'vcruntime140.dll') {
    if (-not (Test-Path -LiteralPath (Join-Path $bundle $name) -PathType Leaf)) {
        throw "Incomplete OwnNotes Windows bundle: $name is missing."
    }
}

if (-not $InnoCompiler) {
    $compiler = Get-Command ISCC.exe -ErrorAction SilentlyContinue
    if ($compiler) {
        $InnoCompiler = $compiler.Source
    } else {
        $InnoCompiler = @(
            (Join-Path $env:LOCALAPPDATA 'Programs/Inno Setup 6/ISCC.exe')
            (Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6/ISCC.exe')
        ) | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
    }
}
if (-not $InnoCompiler) { throw 'Install Inno Setup 6 or pass -InnoCompiler.' }
$version = (Get-Item -LiteralPath (Join-Path $bundle 'OwnNotes.exe')).VersionInfo
if ($version.ProductName -cne 'OwnNotes') { throw 'Unexpected executable product name.' }
$release = "$($version.FileMajorPart).$($version.FileMinorPart).$($version.FileBuildPart)"
$build = $version.FilePrivatePart
$stem = "OwnNotes-$release-$build-windows-x64"
$output = [IO.Directory]::CreateDirectory($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)).FullName
$license = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../../../../LICENSE')).Path
$zip = Join-Path $output "$stem.zip"
$tempZip = Join-Path $output "$([guid]::NewGuid()).zip"
try {
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $archive = [IO.Compression.ZipFile]::Open($tempZip, [IO.Compression.ZipArchiveMode]::Create)
    try {
        # Sentry can create process state beside the executable after a local run.
        # Include the same release payload as the installer.
        $files = @(
            Get-Item -LiteralPath (Join-Path $bundle 'OwnNotes.exe'), (Join-Path $bundle 'crashpad_handler.exe')
            Get-ChildItem -LiteralPath $bundle -File -Filter '*.dll'
            Get-Item -LiteralPath (Join-Path $bundle 'data/app.so'), (Join-Path $bundle 'data/icudtl.dat')
            Get-ChildItem -LiteralPath (Join-Path $bundle 'data/flutter_assets') -File -Recurse -Force
        )
        foreach ($file in $files) {
            $relative = $file.FullName.Substring($bundle.Length + 1).Replace('\', '/')
            [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $file.FullName, $relative)
        }
        [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $license, 'LICENSE.txt')
    } finally {
        $archive.Dispose()
    }
    & $InnoCompiler '/Qp' "/DBundleDir=$bundle" "/DLicensePath=$license" "/DOutputDir=$output" "/DStem=$stem" "/DAppVersion=$release+$build" "/DNumericVersion=$release.$build" (Join-Path $PSScriptRoot 'OwnNotes.iss')
    if ($LASTEXITCODE -ne 0) { throw "Inno Setup failed with exit code $LASTEXITCODE." }
    Move-Item -LiteralPath $tempZip -Destination $zip -Force
} finally {
    if (Test-Path -LiteralPath $tempZip) { Remove-Item -LiteralPath $tempZip }
}
Get-FileHash -Algorithm SHA256 -LiteralPath $zip, (Join-Path $output "$stem-setup.exe")
