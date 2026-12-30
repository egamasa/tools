#Requires -Version 7.4
# TarArchive.ps1 のGUI。処理は別のRunspaceで実行し、画面が固まらないようにする
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$null = [System.Windows.Forms.Application]::SetHighDpiMode('SystemAware')
[System.Windows.Forms.Application]::EnableVisualStyles()

$archiveScript = Join-Path $PSScriptRoot 'TarArchive.ps1'
$job = @{ Shell = $null; Handle = $null; CloseRequested = $false }

$form = [System.Windows.Forms.Form]@{
    Text          = 'tarアーカイブ作成'
    Font          = [System.Drawing.Font]::new('Yu Gothic UI', 10)
    AutoScaleMode = 'Dpi'
    ClientSize    = [System.Drawing.Size]::new(640, 400)
    MinimumSize   = [System.Drawing.Size]::new(480, 360)
    StartPosition = 'CenterScreen'
}
$layout = [System.Windows.Forms.TableLayoutPanel]@{ Dock = 'Fill'; ColumnCount = 2; Padding = 8 }
$null = $layout.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new('Percent', 100))
$null = $layout.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new('AutoSize'))

function Add-FolderRow([string]$Caption) {
    $label = [System.Windows.Forms.Label]@{ Text = $Caption; AutoSize = $true }
    $layout.Controls.Add($label)
    $layout.SetColumnSpan($label, 2)
    $box = [System.Windows.Forms.TextBox]@{ Anchor = 'Left, Right' }
    $button = [System.Windows.Forms.Button]@{ Text = '参照...'; AutoSize = $true; Tag = $box }
    $button.Add_Click({
        param($sender)
        $dialog = [System.Windows.Forms.FolderBrowserDialog]@{ InitialDirectory = $sender.Tag.Text }
        if ($dialog.ShowDialog($form) -eq 'OK') { $sender.Tag.Text = $dialog.SelectedPath }
        $dialog.Dispose()
    })
    $layout.Controls.Add($box)
    $layout.Controls.Add($button)
    $box, $button
}

$sourceBox, $sourceButton = Add-FolderRow '処理対象フォルダ'
$destinationBox, $destinationButton = Add-FolderRow '出力先フォルダ'

$progress = [System.Windows.Forms.ProgressBar]@{ Anchor = 'Left, Right' }
$layout.Controls.Add($progress)
$layout.SetColumnSpan($progress, 2)

# エラー内容などをコピーできるように、読み取り専用のテキストボックスにする
$status = [System.Windows.Forms.TextBox]@{
    Dock = 'Fill'; Multiline = $true; ReadOnly = $true; ScrollBars = 'Vertical'
}
$layout.Controls.Add($status)
$layout.SetColumnSpan($status, 2)

$buttons = [System.Windows.Forms.FlowLayoutPanel]@{ AutoSize = $true; Anchor = 'Right'; WrapContents = $false }
$startButton = [System.Windows.Forms.Button]@{ Text = '作成'; AutoSize = $true }
$cancelButton = [System.Windows.Forms.Button]@{ Text = '中止'; AutoSize = $true; Enabled = $false }
$buttons.Controls.AddRange(@($startButton, $cancelButton))
$layout.Controls.Add($buttons)
$layout.SetColumnSpan($buttons, 2)

# 状態表示の行だけを伸縮させる
foreach ($row in 0..7) {
    $style = if ($row -eq 5) { [System.Windows.Forms.RowStyle]::new('Percent', 100) }
    else { [System.Windows.Forms.RowStyle]::new('AutoSize') }
    $null = $layout.RowStyles.Add($style)
}
$form.Controls.Add($layout)

function Set-Running([bool]$Running) {
    foreach ($control in $sourceBox, $sourceButton, $destinationBox, $destinationButton, $startButton) {
        $control.Enabled = -not $Running
    }
    $cancelButton.Enabled = $Running
}

function Stop-Archive {
    if (-not $job.Shell -or -not $cancelButton.Enabled) { return }
    $cancelButton.Enabled = $false
    $status.Text = '中止しています... 処理中のファイルが終わるまで待ちます。'
    $null = $job.Shell.BeginStop($null, $null)
}

$timer = [System.Windows.Forms.Timer]@{ Interval = 200 }
$timer.Add_Tick({
    $stopping = -not $cancelButton.Enabled
    if (-not $job.Handle.IsCompleted) {
        if ($stopping) { return }
        if ($job.Shell.Streams.Information.Count) {
            # 本体がハッシュ計算の開始を通知した後は、進み具合が分からない
            $progress.Style = 'Marquee'
            $status.Text = 'SHA-256を計算中...'
        }
        elseif ($job.Shell.Streams.Progress.Count) {
            $record = $job.Shell.Streams.Progress[$job.Shell.Streams.Progress.Count - 1]
            if ($record.PercentComplete -ge 0) {
                $progress.Value = [Math]::Min(100, $record.PercentComplete)
                $status.Text = "tar作成中: $($record.StatusDescription)"
            }
        }
        return
    }

    $timer.Stop()
    $progress.Style = 'Blocks'
    $progress.Value = 0
    try {
        $result = $job.Shell.EndInvoke($job.Handle)[0]
        $progress.Value = 100
        $status.Text = "完了しました。`r`nファイル数: $($result.Files)`r`n出力先: $($result.Tar)`r`nSHA-256: $($result.Sha256)"
    }
    catch {
        $status.Text = if ($job.Shell.InvocationStateInfo.State -eq 'Stopped') { '中止しました。' }
        else { "失敗しました。`r`n$($_.Exception.GetBaseException().Message)" }
    }
    finally {
        $job.Shell.Dispose()
        $job.Shell = $null
        Set-Running $false
        if ($job.CloseRequested) { $form.Close() }
    }
})

$startButton.Add_Click({
    if (-not $sourceBox.Text.Trim() -or -not $destinationBox.Text.Trim()) {
        $status.Text = '処理対象フォルダと出力先フォルダを指定してください。'
        return
    }
    Set-Running $true
    $progress.Value = 0
    $status.Text = '準備中...'
    $job.Shell = [powershell]::Create().AddCommand($archiveScript).
        AddParameter('Source', $sourceBox.Text.Trim()).
        AddParameter('Destination', $destinationBox.Text.Trim())
    $job.Handle = $job.Shell.BeginInvoke()
    $timer.Start()
})

$cancelButton.Add_Click({ Stop-Archive })

# 実行中に閉じる場合は、作りかけのファイルを削除してから閉じる
$form.Add_FormClosing({
    param($sender, $e)
    if (-not $job.Shell) { return }
    $e.Cancel = $true
    if ($job.CloseRequested) { return }
    $answer = [System.Windows.Forms.MessageBox]::Show($form, '処理を中止して終了しますか?', $form.Text, 'YesNo', 'Question')
    if ($answer -ne 'Yes') { return }
    if ($job.Shell) {
        $job.CloseRequested = $true
        Stop-Archive
    }
    else { $e.Cancel = $false }
})

[void]$form.ShowDialog()
$form.Dispose()
