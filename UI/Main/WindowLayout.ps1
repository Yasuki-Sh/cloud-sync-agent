#  初期サイズ（v9 と同じ計算）
# ============================================================
$form.ResumeLayout($false)
$frameW = $form.Width - $form.ClientSize.Width
$frameH = $form.Height - $form.ClientSize.Height
$pref   = $Stack.GetPreferredSize([System.Drawing.Size]::Empty)
$prefB  = $Bottom.GetPreferredSize([System.Drawing.Size]::Empty)
$minW   = [Math]::Max($pref.Width, $prefB.Width) + $frameW + $SpinW + 4
$wa     = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$minW   = [Math]::Min($minW, $wa.Width)
$form.MinimumSize = New-Object System.Drawing.Size($minW, [Math]::Min($prefB.Height + $frameH + $Em * 12, $wa.Height))
$w = $minW + $Em * 4
$h = [Math]::Min($pref.Height + $prefB.Height + $frameH + 4, [int]($wa.Height * 0.95))
$ui = Load-Ui
if ($ui) {
    if ($ui.Width -gt 0)  { $w = [int]$ui.Width }
    if ($ui.Height -gt 0) { $h = [int]$ui.Height }
}
$w = [Math]::Min([Math]::Max($w, $minW), $wa.Width); $h = [Math]::Min($h, $wa.Height)
$form.Bounds = New-Object System.Drawing.Rectangle(($wa.Left + [int](($wa.Width - $w) / 2)), ($wa.Top + [int](($wa.Height - $h) / 2)), $w, $h)
function Save-WindowSize {
    if ($form.WindowState -ne 'Normal' -or -not $form.Visible) { return }
    $o = [ordered]@{}
    $cur = Load-Ui
    if ($cur) { foreach ($p in $cur.PSObject.Properties) { $o[$p.Name] = $p.Value } }
    $o['Width'] = $form.Width; $o['Height'] = $form.Height
    Save-Ui ([pscustomobject]$o)
}

# ============================================================
