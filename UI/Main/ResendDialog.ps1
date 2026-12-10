#  再送の確認ダイアログ
#    ジョブが完了した（件数上限で停止した、またはスキャンと送信を終えた）ときに、
#    PASS・未送信のファイルを再送するかを選んでもらう。
#    戻り値: 'Split'（フォルダーを分割して再送）/ 'Resend'（再送）/ 'Skip'（再送しない）
# ============================================================
function Get-ResendMessage($prompt) {
    $lines = @()
    if ($prompt.Halted) {
        $lines += ('タスク「{0}」のジョブ「{1}」は、コピー先フォルダーの件数が上限（{2} 件）に達したため停止しました。' -f $prompt.TaskName, $prompt.RouteName, $prompt.Max)
        $lines += ('フォルダー: {0}' -f $prompt.Folder)
    } else {
        $lines += ('タスク「{0}」のジョブ「{1}」の処理が完了しました。' -f $prompt.TaskName, $prompt.RouteName)
    }
    $lines += ('送信しなかったファイル: PASS {0} 件、未送信 {1} 件' -f $prompt.PassCount, $prompt.Unsent)
    $lines += ''
    $lines += '・フォルダーを分割して再送: 上限のフォルダー（または同名ファイルのあるフォルダー）と同じ階層に'
    $lines += '　「フォルダー名_002」などを作り、そこへ送ります。既存のファイルは上書きしません。'
    $lines += '・再送: 元の場所へ送ります（既存のファイルは上書き、サイズ超過も送信）。'
    $lines += '　フォルダーがまだ上限の場合は、再びジョブを停止します。'
    $lines += '・再送しない: 送らずに終わります。' + $(if ($prompt.Halted) { 'ジョブは停止したままになります（タスクの再開始で再開）。' } else { '' })
    return ($lines -join "`r`n")
}
function Show-ResendDialog($prompt) {
    $f = New-Object System.Windows.Forms.Form
    $f.Font = $UiFont; $f.Icon = $Icons.App; $f.AutoScaleMode = 'None'
    $f.Text = '{0} - 再送の確認' -f $AppName
    $f.StartPosition = 'CenterScreen'; $f.FormBorderStyle = 'Sizable'; $f.TopMost = $true
    $f.ControlBox = $false; $f.ShowInTaskbar = $true    # 必ずいずれかを選ぶ（閉じるボタンなし）
    $f.Padding = New-Object System.Windows.Forms.Padding(8)
    # 上: 説明、下: ボタン、中央: ファイル一覧（ウィンドウの大きさに合わせて伸びる）
    $msg = New-Label (Get-ResendMessage $prompt)
    $msg.Dock = 'Top'; $msg.Padding = New-Object System.Windows.Forms.Padding(0, 0, 0, 6)
    $list = New-Object System.Windows.Forms.TextBox
    $list.Multiline = $true; $list.ReadOnly = $true; $list.ScrollBars = 'Both'; $list.WordWrap = $false
    $list.Dock = 'Fill'
    $items = @($prompt.Items)
    $text = $items -join "`r`n"
    $total = [int]$prompt.PassCount + [int]$prompt.Unsent
    if ($total -gt $items.Count) { $text += "`r`n…ほか {0} 件（ログを確認してください）" -f ($total - $items.Count) }
    $list.Text = $text
    $btnSplit = New-Button 'フォルダーを分割して再送'; $btnSplit.Tag = 'Split'
    $btnResend = New-Button '再送'; $btnResend.Tag = 'Resend'
    $btnSkip = New-Button '再送しない'; $btnSkip.Tag = 'Skip'
    $script:ResendChoice = 'Skip'
    foreach ($b in @($btnSplit, $btnResend, $btnSkip)) {
        $b.Add_Click({ param($s, $e) $script:ResendChoice = [string]$s.Tag; $s.FindForm().Close() })
    }
    $flow = New-Flow; $flow.FlowDirection = 'RightToLeft'; $flow.Dock = 'Bottom'
    $flow.Padding = New-Object System.Windows.Forms.Padding(0, 6, 0, 0)
    $flow.Controls.AddRange(@($btnSkip, $btnResend, $btnSplit))
    $f.Controls.Add($list); $f.Controls.Add($flow); $f.Controls.Add($msg)
    $list.BringToFront()                               # Fill は最後にドッキングさせる
    $msgSize = $msg.GetPreferredSize([System.Drawing.Size]::Empty)
    $flowSize = $flow.GetPreferredSize([System.Drawing.Size]::Empty)
    $w = [Math]::Max([Math]::Max($msgSize.Width, $flowSize.Width), $Em * 50) + 16
    $f.ClientSize = New-Object System.Drawing.Size($w, ($msgSize.Height + $flowSize.Height + $Em * 14 + 16))
    $f.MinimumSize = New-Object System.Drawing.Size($f.Width, ($f.Height - $Em * 8))
    $f.Add_Shown({ param($s, $e) $list.SelectionStart = 0; $list.SelectionLength = 0; $btnSkip.Focus() }.GetNewClosure())
    [void]$f.ShowDialog()
    $f.Dispose()
    return $script:ResendChoice
}
# 実行中のタスクから再送の確認が来ていれば表示し、選択をタスクへ返す（定期更新から呼ぶ）
function Show-PendingResendPrompts {
    if ($script:ResendShowing) { return }
    foreach ($id in @($script:Engines.Keys)) {
        $e = $script:Engines[$id]
        if (-not $e) { continue }
        $p = $e.Ctx.Prompt
        if (-not $p -or $e.AnsweredPromptId -eq $p.Id) { continue }
        $script:ResendShowing = $true
        try {
            $choice = Show-ResendDialog $p
            $e.AnsweredPromptId = $p.Id
            $e.Ctx.PromptAnswer = @{ Id = $p.Id; Choice = $choice }
        } finally { $script:ResendShowing = $false }
        return
    }
}
