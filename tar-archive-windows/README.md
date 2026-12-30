# tar-archive for Windows

写真・動画のフォルダを非圧縮tarにまとめ、SHA-256ファイルを作成します。S3 Glacier Deep Archiveなどへのバックアップ用です。

必要な環境: PowerShell 7.4以降（追加インストールするモジュールはありません）

## 使い方（GUI）

`TarArchive-GUI.cmd` をダブルクリックし、2つのフォルダを指定して「作成」を押します。`.ps1` 2つと `.cmd` は同じフォルダに置いてください。

- 進捗バーはファイル数を基準にしています。SHA-256の計算中は進み具合を表示しません。
- 「中止」は処理中のファイル（SHA-256の計算中なら計算）が終わってから反映され、作りかけのファイルを削除します。大きな動画では時間がかかります。

## 使い方（コマンドライン）

```powershell
.\TarArchive.ps1 -Source 'D:\Photos\2025-旅行' -Destination 'E:\Backup'
```

`E:\Backup` に `2025-旅行.tar` と `2025-旅行.tar.sha256` ができます。

## 仕様

- 形式はPAX（POSIX.1-2001）。ファイル名はUTF-8で、長いパスや8GB超のファイルも格納できます。
- tar内は対象フォルダ名が最上位になります。隠しファイルと空フォルダも含みます。
- 保存する属性は更新日時です。Windowsの属性（隠し、読み取り専用など）やACLは保存しません。
- 同名の `.tar` / `.sha256` / `.partial` があると中止します（上書きしません）。
- 読めないファイル、シンボリックリンク、ジャンクションがあると中止します。
- 失敗した場合、作りかけのファイルは削除します。プロセスを強制終了すると `.partial` が残るので、手動で削除してください。

## ハッシュの確認

ダウンロードしたファイルが壊れていないかを確認します（`True` なら一致）。

```powershell
(Get-FileHash -LiteralPath 'example.tar').Hash -eq (Get-Content -LiteralPath 'example.tar.sha256').Split(' ')[0]
```

Linuxでは `sha256sum -c example.tar.sha256` が使えます。

## 展開

**Windows標準の `tar.exe` は、一部の文字を含むファイル名を展開できず、そのファイルをスキップします。** 日本語版Windowsでは、絵文字、`𠮷`、`〜`（U+301C)、`♥`、ハングル、簡体字などで確認しました。一般的なかな・漢字や `①`、`髙`、`﨑` は展開できます。

次のPowerShellコマンドなら、絵文字を含むファイル名も展開できます。展開先フォルダは事前に作成してください。

```powershell
[System.Formats.Tar.TarFile]::ExtractToDirectory('E:\Backup\example.tar', 'E:\Restore', $false)
```

相対パスはPowerShellの現在の場所と一致しないことがあるため、フルパスで指定してください。
