#Requires -Version 7.4
<#
.SYNOPSIS
    フォルダを非圧縮tar(PAX形式)にまとめ、SHA-256ファイルを作成します。
.EXAMPLE
    .\TarArchive.ps1 -Source 'D:\Photos\2025-旅行' -Destination 'E:\Backup'
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position = 0)]
    [string]$Source,

    [Parameter(Mandatory, Position = 1)]
    [string]$Destination
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# リンクを辿ると対象外のデータの混入や無限ループが起こるため、見つけた時点で中止する
function Get-ArchiveItem([string]$Directory) {
    foreach ($item in Get-ChildItem -LiteralPath $Directory -Force | Sort-Object Name) {
        if ($item.LinkTarget) {
            throw "シンボリックリンク/ジャンクションは処理できません: $($item.FullName)"
        }
        $item
        if ($item.PSIsContainer) { Get-ArchiveItem $item.FullName }
    }
}

$sourceItem = Get-Item -LiteralPath $Source -Force
if ($sourceItem -isnot [System.IO.DirectoryInfo]) { throw "処理対象がフォルダではありません: $Source" }
if (-not $sourceItem.Parent) { throw "ドライブ直下は指定できません: $Source" }
$sourcePath = [System.IO.Path]::TrimEndingDirectorySeparator($sourceItem.FullName)

$destinationPath = [System.IO.Path]::TrimEndingDirectorySeparator(
    $PSCmdlet.GetUnresolvedProviderPathFromPSPath($Destination))
if ("$destinationPath\".StartsWith("$sourcePath\", [StringComparison]::OrdinalIgnoreCase)) {
    throw "出力先には処理対象フォルダの外を指定してください: $destinationPath"
}
$null = [System.IO.Directory]::CreateDirectory($destinationPath)

$tarName = "$($sourceItem.Name).tar"
$tarPath = Join-Path $destinationPath $tarName
$hashPath = "$tarPath.sha256"
$partialPath = "$tarPath.partial"
foreach ($path in $tarPath, $hashPath, $partialPath) {
    if (Test-Path -LiteralPath $path) { throw "同名のファイルが既にあります: $path" }
}

$items = @($sourceItem) + @(Get-ArchiveItem $sourcePath)
$parentPath = $sourceItem.Parent.FullName

$created = $false
try {
    $stream = [System.IO.File]::Open($partialPath, 'CreateNew', 'Write', 'None')
    $created = $true
    try {
        $writer = [System.Formats.Tar.TarWriter]::new($stream, [System.Formats.Tar.TarEntryFormat]::Pax, $true)
        try {
            $count = 0
            foreach ($item in $items) {
                Write-Progress -Activity "tar作成中: $tarName" -Status $item.Name -PercentComplete (100 * $count++ / $items.Count)

                # アーカイブ内のパスは、対象フォルダ名を先頭にした「/」区切りの相対パス
                $name = [System.IO.Path]::GetRelativePath($parentPath, $item.FullName).Replace('\', '/')
                $type = 'RegularFile'
                $mode = 420  # 0644
                if ($item.PSIsContainer) {
                    $name += '/'
                    $type = 'Directory'
                    $mode = 493  # 0755
                }
                $entry = [System.Formats.Tar.PaxTarEntry]::new([System.Formats.Tar.TarEntryType]$type, $name)
                $entry.Mode = [System.IO.UnixFileMode]$mode
                $entry.ModificationTime = [DateTimeOffset]$item.LastWriteTimeUtc

                if ($item.PSIsContainer) {
                    $writer.WriteEntry($entry)
                    continue
                }
                # FileShare.Read: 読み込み中の書き換えを防ぐ
                $data = [System.IO.File]::Open($item.FullName, 'Open', 'Read', 'Read')
                try {
                    $entry.DataStream = $data
                    $writer.WriteEntry($entry)
                }
                finally { $data.Dispose() }
            }
        }
        finally { $writer.Dispose() }
        $stream.Flush($true)
    }
    finally { $stream.Dispose() }

    Write-Progress -Activity "tar作成中: $tarName" -Completed
    Write-Host 'SHA-256を計算中...'
    $hash = (Get-FileHash -LiteralPath $partialPath -Algorithm SHA256).Hash.ToLowerInvariant()

    [System.IO.File]::Move($partialPath, $tarPath)
    # sha256sum互換: BOMなしUTF-8、改行LF
    [System.IO.File]::WriteAllText($hashPath, "$hash  $tarName`n")
}
finally {
    # 失敗・中断時に作りかけのファイルを残さない
    if ($created -and [System.IO.File]::Exists($partialPath)) {
        [System.IO.File]::Delete($partialPath)
    }
}

[pscustomobject]@{
    Tar    = $tarPath
    Sha256 = $hash
    Files  = @($items | Where-Object { -not $_.PSIsContainer }).Count
}
