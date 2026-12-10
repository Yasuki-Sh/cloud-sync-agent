#  ジョブ設定ダイアログ（追加・編集で共用）
# ============================================================
$jobForm = New-Object System.Windows.Forms.Form
$jobForm.Font = $UiFont; $jobForm.Icon = $Icons.App
$jobForm.StartPosition = 'CenterParent'; $jobForm.FormBorderStyle = 'Sizable'
$jobForm.MinimizeBox = $false; $jobForm.MaximizeBox = $false; $jobForm.ShowInTaskbar = $false
$jobForm.AutoScaleMode = 'None'
$jobGrid = New-Grid 4 2
$jobGrid.Dock = 'Top'; $jobGrid.Padding = New-Object System.Windows.Forms.Padding(8)
$txtJobName = New-TextBox 12
Add-Row $jobGrid @(@((New-Label 'ジョブ名'), 0), @($txtJobName, 1, 3))
$jobSrc = Add-PathRows $jobGrid 'コピー元'
$jobDst = Add-PathRows $jobGrid 'コピー先'
Add-Row $jobGrid @(, @((New-Note "認証時のパス: \\サーバー\共有\フォルダー`nユーザー: サーバー名\ユーザー または ドメイン\ユーザー"), 1, 3))
$btnJobTest = New-Button '接続テスト'; $btnJobOk = New-Button 'OK'; $btnJobCancel = New-Button 'キャンセル'
$btnJobCancel.DialogResult = 'Cancel'
$flowJob = New-Flow; $flowJob.Anchor = 'Right'; $flowJob.Controls.AddRange(@($btnJobTest, $btnJobOk, $btnJobCancel))
Add-Row $jobGrid @(, @($flowJob, 0, 4))
$jobForm.Controls.Add($jobGrid)
$jobForm.CancelButton = $btnJobCancel
$jp = $jobGrid.GetPreferredSize([System.Drawing.Size]::Empty)
$jobForm.ClientSize = New-Object System.Drawing.Size(([Math]::Max($jp.Width, $Em * 40) + 8), ($jp.Height + 8))
$jobForm.MinimumSize = $jobForm.Size

function Set-PathRow($row, $route, [string]$pre, [string]$label) {
    $row.Path.Text    = [string]$route["${pre}Root"]
    $row.Auth.Checked = [bool]$route["${pre}AuthEnabled"]
    $row.User.Text    = [string]$route["${pre}User"]
    try { $row.Pass.Text = Unprotect-Password ([string]$route["${pre}Password"]) }
    catch { $row.Pass.Text = ''; $script:JobPwWarn += $label }
    $row.User.Enabled = $row.Auth.Checked; $row.Pass.Enabled = $row.Auth.Checked
}
function Get-PathRow($row, $route, [string]$pre) {
    $auth = $row.Auth.Checked
    $route["${pre}Root"]        = $row.Path.Text.Trim().TrimEnd('\')
    $route["${pre}AuthEnabled"] = $auth
    $route["${pre}User"]        = $(if ($auth) { $row.User.Text.Trim() } else { '' })
    $route["${pre}Password"]    = $(if ($auth) { Protect-Password $row.Pass.Text } else { '' })
}
function Get-JobInputErrors {
    $errs = @()
    $src = $jobSrc.Path.Text.Trim().TrimEnd('\'); $dst = $jobDst.Path.Text.Trim().TrimEnd('\')
    if (-not $src) { $errs += 'コピー元を指定してください。' }
    if (-not $dst) { $errs += 'コピー先を指定してください。' }
    if ($src -and $dst -and ($src -eq $dst)) { $errs += 'コピー元とコピー先が同じです。' }
    if ($src -and $dst -and $dst.StartsWith($src + '\', [StringComparison]::OrdinalIgnoreCase)) { $errs += 'コピー先をコピー元の中に指定することはできません。' }
    foreach ($p in @(@{ Row = $jobSrc; Name = 'コピー元' }, @{ Row = $jobDst; Name = 'コピー先' })) {
        if (-not $p.Row.Auth.Checked) { continue }
        if (-not (Get-ShareRoot $p.Row.Path.Text.Trim())) { $errs += ('{0}: 認証を使う場合は \\サーバー\共有 形式で指定してください。' -f $p.Name) }
        if (-not $p.Row.User.Text.Trim()) { $errs += ('{0}: ユーザー名を入力してください。' -f $p.Name) }
    }
    return $errs
}
# OK は入力チェックが通った時だけ閉じる（キャンセル時は一覧に何も追加・変更しない）
$btnJobOk.Add_Click({
    $errs = @(Get-JobInputErrors)
    if ($errs.Count -gt 0) {
        [System.Windows.Forms.MessageBox]::Show($jobForm, ($errs -join "`n"), '入力エラー', 'OK', 'Warning') | Out-Null
        return
    }
    $jobForm.DialogResult = 'OK'
})
$btnJobTest.Add_Click({
    $jobForm.Cursor = 'WaitCursor'
    $res = @()
    foreach ($p in @(@{ Row = $jobSrc; Name = 'コピー元' }, @{ Row = $jobDst; Name = 'コピー先' })) {
        $res += Test-PathAccess $p.Name $p.Row.Path.Text $p.Row.Auth.Checked $p.Row.User.Text $p.Row.Pass.Text
    }
    $jobForm.Cursor = 'Default'
    $icon = $(if (@($res | Where-Object { -not $_.Ok }).Count -gt 0) { 'Warning' } else { 'Information' })
    [System.Windows.Forms.MessageBox]::Show($jobForm, (@($res | ForEach-Object { $_.Msg }) -join "`n"), '接続テスト', 'OK', $icon) | Out-Null
})
function Show-JobDialog($route, [string]$title) {
    $jobForm.Text = $title
    $script:JobPwWarn = @()
    $txtJobName.Text = [string]$route['Name']
    Set-PathRow $jobSrc $route 'Source' 'コピー元'
    Set-PathRow $jobDst $route 'Dest' 'コピー先'
    if ($script:JobPwWarn.Count -gt 0) {
        [System.Windows.Forms.MessageBox]::Show($form, ("保存されたパスワードを復号できませんでした（別のPCまたは別ユーザーで保存された設定です）。`n対象: {0}`nパスワードを再入力してください。" -f ($script:JobPwWarn -join '、')), 'パスワード', 'OK', 'Warning') | Out-Null
    }
    if ($jobForm.ShowDialog($form) -ne 'OK') { return $false }
    $name = $txtJobName.Text.Trim()
    if (-not $name) { $name = [string]$route['Name'] }
    $route['Name'] = $name
    Get-PathRow $jobSrc $route 'Source'
    Get-PathRow $jobDst $route 'Dest'
    return $true
}

# ============================================================
