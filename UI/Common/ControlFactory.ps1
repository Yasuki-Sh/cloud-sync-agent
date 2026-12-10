#  UI 部品（v9 と同じ。文字幅を実測して自動サイズ）
# ============================================================
$UiFont = New-Object System.Drawing.Font('Yu Gothic UI', 9)
if ($UiFont.Name -ne 'Yu Gothic UI') { $UiFont = New-Object System.Drawing.Font('Meiryo UI', 9) }
$BoldFont = New-Object System.Drawing.Font($UiFont.FontFamily, 9, [System.Drawing.FontStyle]::Bold)
function Measure-W([string]$s) { [System.Windows.Forms.TextRenderer]::MeasureText($s, $UiFont).Width }
$Em    = Measure-W 'あ'
$SpinW = [System.Windows.Forms.SystemInformation]::VerticalScrollBarWidth
$Gap   = New-Object System.Windows.Forms.Padding(3, 4, 3, 4)
$Gray  = [System.Drawing.SystemColors]::GrayText

function New-Label($text) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $text; $l.AutoSize = $true; $l.Anchor = 'Left'; $l.Margin = $Gap; $l
}
function New-Note($text) { $l = New-Label $text; $l.ForeColor = $Gray; $l.Margin = New-Object System.Windows.Forms.Padding(3, 0, 3, 6); $l }
function New-TextBox($minEm) {
    $t = New-Object System.Windows.Forms.TextBox
    $t.Anchor = 'Left, Right'; $t.Margin = $Gap
    $t.MinimumSize = New-Object System.Drawing.Size(($Em * $minEm), 0); $t
}
function New-Num($min, $max) {
    $n = New-Object System.Windows.Forms.NumericUpDown
    $n.Minimum = $min; $n.Maximum = $max; $n.TextAlign = 'Right'
    $n.Width = (Measure-W ([string]$max + '0')) + $SpinW + 12
    $n.Anchor = 'Left'; $n.Margin = $Gap; $n
}
function New-Time {
    $d = New-Object System.Windows.Forms.DateTimePicker
    $d.Format = 'Custom'; $d.CustomFormat = 'HH:mm'; $d.ShowUpDown = $true
    $d.Width = (Measure-W '00:000') + $SpinW + 12
    $d.Anchor = 'Left'; $d.Margin = $Gap; $d
}
function New-Check($text) {
    $c = New-Object System.Windows.Forms.CheckBox
    $c.Text = $text; $c.AutoSize = $true; $c.Anchor = 'Left'; $c.Margin = $Gap; $c
}
function New-Button($text) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $text; $b.AutoSize = $true; $b.AutoSizeMode = 'GrowAndShrink'
    $b.Padding = New-Object System.Windows.Forms.Padding(10, 2, 10, 2)
    $b.Anchor = 'Left'; $b.Margin = $Gap; $b
}
function New-Flow {
    $f = New-Object System.Windows.Forms.FlowLayoutPanel
    $f.AutoSize = $true; $f.AutoSizeMode = 'GrowAndShrink'; $f.WrapContents = $false
    $f.Anchor = 'Left'; $f.Margin = New-Object System.Windows.Forms.Padding(0); $f
}
function New-Grid([int]$cols, [int]$stretchCol) {
    $t = New-Object System.Windows.Forms.TableLayoutPanel
    $t.AutoSize = $true; $t.AutoSizeMode = 'GrowAndShrink'; $t.Dock = 'Fill'; $t.ColumnCount = $cols
    for ($i = 0; $i -lt $cols; $i++) {
        if ($i -eq $stretchCol) { [void]$t.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 100))) }
        else { [void]$t.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('AutoSize'))) }
    }
    $t
}
function Add-Row($grid, $cells) {
    $row = $grid.RowCount; $grid.RowCount = $row + 1
    [void]$grid.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('AutoSize')))
    foreach ($c in $cells) {
        $grid.Controls.Add($c[0], $c[1], $row)
        if ($c.Count -ge 3 -and $c[2] -gt 1) { $grid.SetColumnSpan($c[0], $c[2]) }
    }
}
function New-Section($title) {
    $g = New-Object System.Windows.Forms.GroupBox
    $g.Text = $title; $g.AutoSize = $true; $g.AutoSizeMode = 'GrowAndShrink'; $g.Dock = 'Fill'
    $g.Padding = New-Object System.Windows.Forms.Padding(8, 4, 8, 4)
    $g.Margin  = New-Object System.Windows.Forms.Padding(6, 4, 6, 4)
    $t = New-Grid 4 2
    $g.Controls.Add($t)
    Add-Row $Stack @(, @($g, 0))
    $t
}
function New-ListView {
    $lv = New-Object System.Windows.Forms.ListView
    $lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.HideSelection = $false
    $lv.MultiSelect = $false; $lv.GridLines = $true; $lv.Font = $UiFont
    $lv
}
function Select-Folder($textBox) {
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    if ($textBox.Text -and (Test-Path -LiteralPath $textBox.Text)) { $dlg.SelectedPath = $textBox.Text }
    if ($dlg.ShowDialog() -eq 'OK') { $textBox.Text = $dlg.SelectedPath }
}
# コピー元／コピー先の入力行（パス＋参照ボタン＋認証）
function Add-PathRows($grid, $label) {
    $tb = New-TextBox 16
    $bt = New-Button '参照...'; $bt.Tag = $tb; $bt.Add_Click({ Select-Folder $this.Tag })
    Add-Row $grid @(@((New-Label $label), 0), @($tb, 1, 2), @($bt, 3))
    $ck = New-Check '認証が必要'
    $us = New-TextBox 0; $us.Anchor = 'Left'; $us.Width = $Em * 12
    $pw = New-TextBox 0; $pw.Anchor = 'Left'; $pw.Width = $Em * 9; $pw.UseSystemPasswordChar = $true
    $ck.Tag = @($us, $pw)
    $ck.Add_CheckedChanged({ foreach ($c in $this.Tag) { $c.Enabled = $this.Checked } })
    $fl = New-Flow; $fl.Controls.AddRange(@($ck, (New-Label 'ユーザー'), $us, (New-Label 'パスワード'), $pw))
    Add-Row $grid @(, @($fl, 1, 3))
    @{ Path = $tb; Auth = $ck; User = $us; Pass = $pw }
}
function Test-PathAccess([string]$name, [string]$path, [bool]$auth, [string]$user, [string]$pass) {
    $path = $path.Trim().TrimEnd('\')
    if (-not $path) { return @{ Ok = $false; Msg = ('{0}を指定してください。' -f $name) } }
    if ($auth) {
        if (-not (Get-ShareRoot $path)) { return @{ Ok = $false; Msg = ('{0}: 認証を使う場合は \\サーバー\共有 形式で指定してください。' -f $name) } }
        if (-not $user.Trim()) { return @{ Ok = $false; Msg = ('{0}: ユーザー名を入力してください。' -f $name) } }
        if (-not (Test-Path -LiteralPath $path -PathType Container)) {
            $r = Connect-Share $path $user.Trim() $pass
            if (-not $r.Ok) { return @{ Ok = $false; Msg = ('{0}: {1}' -f $name, $r.Message) } }
        }
    }
    if (Test-Path -LiteralPath $path -PathType Container) { return @{ Ok = $true; Msg = ('{0}: OK ({1})' -f $name, $path) } }
    return @{ Ok = $false; Msg = ('{0}が見つからないか、アクセスできません: {1}' -f $name, $path) }
}

# ============================================================
