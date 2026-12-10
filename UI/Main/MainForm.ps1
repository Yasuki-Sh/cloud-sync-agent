#  メイン画面（v9 の設定画面をベースに、タスク選択とジョブ一覧を追加）
# ============================================================
$form = New-Object System.Windows.Forms.Form
$form.Text = $(if ($InstanceName -eq 'Default') { "$AppName 設定" } else { '{0} 設定 [{1}]' -f $AppName, $InstanceName })
$form.Font = $UiFont; $form.Icon = $Icons.App
$form.FormBorderStyle = 'Sizable'; $form.MaximizeBox = $true
$form.AutoScaleMode = 'None'; $form.StartPosition = 'Manual'
$form.SuspendLayout()

$Scroll = New-Object System.Windows.Forms.Panel
$Scroll.Dock = 'Fill'; $Scroll.AutoScroll = $true
$Stack = New-Grid 1 0
$Stack.Dock = 'Top'
$Scroll.Controls.Add($Stack)
$Bottom = New-Grid 4 1
$Bottom.Dock = 'Bottom'; $Bottom.Padding = New-Object System.Windows.Forms.Padding(6, 2, 6, 6)
$form.Controls.Add($Scroll)
$form.Controls.Add($Bottom)

# ---------- タスク ----------
$g = New-Section 'タスク'
$cmbTask = New-Object System.Windows.Forms.ComboBox
$cmbTask.DropDownStyle = 'DropDownList'; $cmbTask.Anchor = 'Left, Right'; $cmbTask.Margin = $Gap
$cmbTask.MinimumSize = New-Object System.Drawing.Size(($Em * 14), 0)
$btnTaskNew = New-Button '新規'; $btnTaskDup = New-Button '複製'; $btnTaskDel = New-Button '削除'; $btnManager = New-Button 'タスク管理...'
$flowTask = New-Flow; $flowTask.Controls.AddRange(@($btnTaskNew, $btnTaskDup, $btnTaskDel, $btnManager))
$txtTaskName = New-TextBox 16
$chkTaskAuto = New-Check 'アプリ起動時にこのタスクを自動で開始する'
Add-Row $g @(@((New-Label '編集するタスク'), 0), @($cmbTask, 1, 2), @($flowTask, 3))
Add-Row $g @(@((New-Label 'タスク名'), 0), @($txtTaskName, 1, 3))
Add-Row $g @(, @($chkTaskAuto, 1, 3))
$btnExport = New-Button '設定を出力...'; $btnImport = New-Button '設定を読込...'
$flowIO = New-Flow; $flowIO.Controls.AddRange(@($btnExport, $btnImport))
Add-Row $g @(@((New-Label '設定ファイル'), 0), @($flowIO, 1, 3))
Add-Row $g @(, @((New-Note "タスクごとに独立して動作し、件数もタスクごとに集計されます。`n件数を合計したい場合は、同じタスク内にジョブを追加してください。"), 1, 3))

# ---------- 実行 ----------
$g = New-Section '実行'
$lblState   = New-Label '状態: -'; $lblState.Font = $BoldFont
$lblDetail1 = New-Label ''; $lblDetail1.ForeColor = $Gray
$lblDetail2 = New-Label ''; $lblDetail2.ForeColor = $Gray
$lblDetail2.AutoSize = $false; $lblDetail2.Dock = 'Fill'; $lblDetail2.AutoEllipsis = $true
$lblDetail2.Height = $lblDetail1.PreferredHeight
$btnStart = New-Button '開始'; $btnStop = New-Button '停止'; $btnLogs = New-Button 'ログを開く'
$chkAuto  = New-Check 'ログオン時に自動起動する'
$btnDiag = New-Button 'トラブル診断'; $btnFaq = New-Button 'FAQ'
$flowRun  = New-Flow; $flowRun.Controls.AddRange(@($btnStart, $btnStop, $btnLogs, $btnDiag, $btnFaq, $chkAuto))
Add-Row $g @(, @($lblState, 0, 4))
Add-Row $g @(, @($lblDetail1, 0, 4))
Add-Row $g @(, @($lblDetail2, 0, 4))
Add-Row $g @(, @($flowRun, 0, 4))

# ---------- ジョブ（コピー元 / コピー先） ----------
$g = New-Section 'ジョブ（コピー元 / コピー先）'
$lvRoutes = New-ListView
$lvRoutes.Anchor = 'Left, Right'; $lvRoutes.Margin = $Gap
$lvRoutes.Height = $Em * 7
$lvRoutes.MinimumSize = New-Object System.Drawing.Size(($Em * 34), ($Em * 7))
[void]$lvRoutes.Columns.Add('ジョブ名', $Em * 6)
[void]$lvRoutes.Columns.Add('コピー元', $Em * 13)
[void]$lvRoutes.Columns.Add('コピー先', $Em * 13)
[void]$lvRoutes.Columns.Add('認証', $Em * 4)
$btnRouteAdd = New-Button '追加'; $btnRouteDup = New-Button '複製'; $btnRouteEdit = New-Button '編集'; $btnRouteDel = New-Button '削除'; $btnTest = New-Button '接続テスト'
$flowRoute = New-Flow; $flowRoute.Controls.AddRange(@($btnRouteAdd, $btnRouteDup, $btnRouteEdit, $btnRouteDel, $btnTest))
Add-Row $g @(, @($lvRoutes, 0, 4))
Add-Row $g @(, @($flowRoute, 0, 4))
Add-Row $g @(, @((New-Note 'このタスク内のジョブは同じタスクとして処理し、送信・PASS・重複・エラー件数を合計します。'), 0, 4))

# ---------- 監視 ----------
$g = New-Section '監視'
$chkRealtime = New-Check 'リアルタイム監視を有効にする'
$numScan     = New-Num 1 1440
$chkSchedule = New-Check '稼働時間を指定する'
$tmStart = New-Time; $tmEnd = New-Time
$flowTime = New-Flow; $flowTime.Controls.AddRange(@($tmStart, (New-Label '～'), $tmEnd))
Add-Row $g @(, @($chkRealtime, 0, 4))
Add-Row $g @(@((New-Label '定期スキャン間隔(分)'), 0), @($numScan, 1, 3))
Add-Row $g @(, @((New-Note 'リアルタイム監視が無効の場合に使用します'), 1, 3))
Add-Row $g @(@($chkSchedule, 0), @($flowTime, 1, 3))
Add-Row $g @(, @((New-Note "チェックした場合のみ時刻を入力できます。時間外は送信を停止します`n開始＞終了の場合は日をまたぎます（例 22:00～06:00）"), 1, 3))

# ---------- ログ ----------
$g = New-Section 'ログ'
$chkLog = New-Check 'ログを出力する'
$txtLog = New-TextBox 16
$btnLog = New-Button '参照...'; $btnLog.Add_Click({ Select-Folder $txtLog })
$numLogSize = New-Num 1 1024
Add-Row $g @(, @($chkLog, 0, 4))
Add-Row $g @(@((New-Label '出力先'), 0), @($txtLog, 1, 2), @($btnLog, 3))
Add-Row $g @(@((New-Label '分割サイズ(MB)'), 0), @($numLogSize, 1, 3))
Add-Row $g @(, @((New-Note '超えると日時付きファイルに分割します（30世代保持）。ファイル名にタスク名が付きます'), 1, 3))

# ---------- 転送制御 ----------
$g = New-Section '転送制御'
$numMaxSize  = New-Num 1 10240
$numDirMax   = New-Num 0 1000000
$numQueue    = New-Num 1 100000
$numInterval = New-Num 0 3600
$numRetry    = New-Num 1 86400
$numLocked   = New-Num 1 86400
Add-Row $g @(@((New-Label '最大ファイルサイズ(MB)'), 0), @($numMaxSize, 1, 3))
Add-Row $g @(, @((New-Note '超過分は送信せず PASS としてログに記録します'), 1, 3))
Add-Row $g @(@((New-Label 'コピー先フォルダー内の最大件数'), 0), @($numDirMax, 1, 3))
Add-Row $g @(, @((New-Note "コピー先の各フォルダー直下のファイルとフォルダーの合計です（サブフォルダーは個別に数えます）`n上限に達したフォルダーへは送信せず PASS としてログに記録します。SecureSAMBA は 3000 件、0 で無制限"), 1, 3))
$chkOverwrite = New-Check 'コピー元の更新日時が新しくなったファイルは上書きする'
Add-Row $g @(, @($chkOverwrite, 0, 4))
Add-Row $g @(, @((New-Note "SecureSAMBA の分割フォルダーなどへ移動済みのファイルは、移動先の同名ファイルを上書きします（同名が複数ある場合は元の場所へ送信）`nオフの場合、コピー先に既にあるファイルは上書きせず PASS としてログに記録します"), 1, 3))
Add-Row $g @(@((New-Label 'キューの最大数(件)'), 0), @($numQueue, 1, 3))
Add-Row $g @(@((New-Label '送信間隔 最低(秒)'), 0), @($numInterval, 1, 3))
Add-Row $g @(@((New-Label '再試行間隔: コピー失敗(秒)'), 0), @($numRetry, 1, 3))
Add-Row $g @(@((New-Label '再試行間隔: ファイル使用中(秒)'), 0), @($numLocked, 1, 3))

$PresetNames = @('低負荷（キュー50件・送信間隔5秒）', '標準（キュー100件・送信間隔2秒）', '高速（キュー500件・送信間隔0秒）', '低速回線（キュー50件・送信間隔10秒）')
$PresetValues = @(@(50, 5), @(100, 2), @(500, 0), @(50, 10))
$cmbPreset = New-Object System.Windows.Forms.ComboBox
$cmbPreset.DropDownStyle = 'DropDownList'; $cmbPreset.Anchor = 'Left'; $cmbPreset.Margin = $Gap
foreach ($n in $PresetNames) { [void]$cmbPreset.Items.Add($n) }
$cmbPreset.SelectedIndex = 1
$cmbPreset.Width = (Measure-W $PresetNames[3]) + $SpinW + 24
$btnPreset = New-Button '適用'
$flowPreset = New-Flow; $flowPreset.Controls.AddRange(@($cmbPreset, $btnPreset))
Add-Row $g @(@((New-Label 'プリセット'), 0), @($flowPreset, 1, 3))
Add-Row $g @(, @((New-Note 'キューの最大数と送信間隔をまとめて設定します。適用後に「保存」で反映されます'), 1, 3))
$btnPreset.Add_Click({
    $i = $cmbPreset.SelectedIndex
    if ($i -lt 0) { return }
    Set-NumValue $numQueue    $PresetValues[$i][0]
    Set-NumValue $numInterval $PresetValues[$i][1]
})

# ---------- 重複スキップ ----------
$g = New-Section '重複スキップ'
$chkDup = New-Check 'コピー先配下に同じファイルがあれば送信しない（保存場所が違っても判定）'
$cmbDup = New-Object System.Windows.Forms.ComboBox
$cmbDup.DropDownStyle = 'DropDownList'; $cmbDup.Anchor = 'Left'; $cmbDup.Margin = $Gap
foreach ($n in $DupModeNames) { [void]$cmbDup.Items.Add($n) }
$cmbDup.Width = (Measure-W $DupModeNames[0]) + $SpinW + 24
$numDupRefresh = New-Num 1 1440
Add-Row $g @(, @($chkDup, 0, 4))
Add-Row $g @(@((New-Label '判定方法'), 0), @($cmbDup, 1, 3))
Add-Row $g @(@((New-Label 'コピー先の再確認間隔(分)'), 0), @($numDupRefresh, 1, 3))
Add-Row $g @(, @((New-Note "SecureSAMBA の分割フォルダーなどへ移動済みのファイルを再送しません。スキップは DUP としてログに記録します`nフォルダー名では判定せず、ファイルごとに判定します。SHA-256 は厳密ですが低速です"), 1, 3))

# ---------- 下部 ----------
$chkRestart = New-Check '保存後にこのタスクを再起動して反映する'; $chkRestart.Checked = $true
$btnDefault = New-Button '既定値に戻す'; $btnSave = New-Button '保存'; $btnClose = New-Button '閉じる'
Add-Row $Bottom @(, @($chkRestart, 0, 4))
Add-Row $Bottom @(@($btnDefault, 0), @($btnSave, 2), @($btnClose, 3))
$form.CancelButton = $btnClose

# ============================================================
