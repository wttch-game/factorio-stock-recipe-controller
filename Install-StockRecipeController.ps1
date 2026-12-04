[CmdletBinding()]
param(
    [string]$ModsDirectory = (Join-Path $env:APPDATA 'Factorio/mods'),
    [string]$SourceDirectory = (Join-Path $PSScriptRoot 'stock-recipe-controller')
)

$ErrorActionPreference = 'Stop'
$source = Get-Item -LiteralPath $SourceDirectory
$manifest = Get-Content -LiteralPath (Join-Path $source.FullName 'info.json') -Raw | ConvertFrom-Json
if ($manifest.name -notmatch '^[A-Za-z0-9_-]+$' -or $manifest.version -notmatch '^\d+\.\d+\.\d+$') {
    throw 'info.json must contain a valid Factorio mod name and version.'
}

$packageName = "$($manifest.name)_$($manifest.version)"
$destination = [IO.Path]::GetFullPath($ModsDirectory)
$sourcePrefix = $source.FullName.TrimEnd([IO.Path]::DirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
if ($destination.Equals($source.FullName, [StringComparison]::OrdinalIgnoreCase) -or
    $destination.StartsWith($sourcePrefix, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'The mods directory must be outside the mod source directory.'
}

$workDirectory = Join-Path ([IO.Path]::GetTempPath()) ("factorio-package-" + [guid]::NewGuid())
$archive = Join-Path $workDirectory "$packageName.zip"
$stagedMod = Join-Path $workDirectory $packageName
[void][IO.Directory]::CreateDirectory($workDirectory)
try {
    Copy-Item -LiteralPath $source.FullName -Destination $stagedMod -Recurse
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::CreateFromDirectory(
        $stagedMod, $archive, [IO.Compression.CompressionLevel]::Optimal, $true
    )

    [void][IO.Directory]::CreateDirectory($destination)
    $installedZip = Join-Path $destination "$packageName.zip"
    Move-Item -LiteralPath $archive -Destination $installedZip -Force
    Get-Item -LiteralPath $installedZip
}
finally {
    if ((Split-Path -Parent $workDirectory) -eq [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') -and
        (Split-Path -Leaf $workDirectory) -match '^factorio-package-[0-9a-f-]{36}$') {
        [IO.Directory]::Delete($workDirectory, $true)
    }
}
