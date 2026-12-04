# 默认使用脚本旁的 Mod 源码，安装到当前 Windows 用户的 Factorio mods 目录。
# 两个路径都可以通过参数覆盖。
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

# ZIP 文件名和压缩包内的顶层目录都采用「模组名_版本号」。
$packageName = "$($manifest.name)_$($manifest.version)"
$destination = [IO.Path]::GetFullPath($ModsDirectory)
$sourcePrefix = $source.FullName.TrimEnd([IO.Path]::DirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
# 不允许把安装目录指到源码目录或其子目录，避免生成物混入下一次打包。
if ($destination.Equals($source.FullName, [StringComparison]::OrdinalIgnoreCase) -or
    $destination.StartsWith($sourcePrefix, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'The mods directory must be outside the mod source directory.'
}

# 先在独立临时目录生成完整 ZIP；成功后才移到游戏目录并替换同名包。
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
# 成功或失败都尝试清理临时目录，但只删除临时根目录下符合本脚本命名格式的目录。
finally {
    if ((Split-Path -Parent $workDirectory) -eq [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') -and
        (Split-Path -Leaf $workDirectory) -match '^factorio-package-[0-9a-f-]{36}$') {
        [IO.Directory]::Delete($workDirectory, $true)
    }
}
