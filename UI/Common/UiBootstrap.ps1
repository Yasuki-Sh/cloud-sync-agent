#  画面の準備
# ============================================================
[void][CsaNative]::SetProcessDPIAware()
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName Microsoft.VisualBasic
[System.Windows.Forms.Application]::EnableVisualStyles()
[System.Windows.Forms.Application]::SetUnhandledExceptionMode('CatchException')
[System.Windows.Forms.Application]::add_ThreadException({
    param($s, $e)
    Write-AppError ("画面処理のエラー: {0}" -f $e.Exception.Message)
    [System.Windows.Forms.MessageBox]::Show(("処理中にエラーが発生しました。`n{0}" -f $e.Exception.Message), $AppName, 'OK', 'Warning') | Out-Null
})

# 同じインスタンスの二重起動時は、起動済みの画面を前面に出して終了
$ShowEvent = New-Object System.Threading.EventWaitHandle($false, 'AutoReset', ("Local\{0}_{1}_Show" -f $AppName, $InstanceName))
$guiNew = $false
$GuiMutex = New-Object System.Threading.Mutex($true, ("Local\{0}_{1}_GUI" -f $AppName, $InstanceName), [ref]$guiNew)
if (-not $guiNew) { if (-not $Tray) { [void]$ShowEvent.Set() }; exit 0 }

$StartupLnkName = $(if ($InstanceName -eq 'Default') { "$AppName.lnk" } else { '{0}_{1}.lnk' -f $AppName, $InstanceName })
$StartupLnk     = Join-Path ([Environment]::GetFolderPath('Startup')) $StartupLnkName

# ---------- アイコン（青=実行中 / 灰=停止 / 赤=エラー） ----------
function New-IconBitmap([int]$size, [System.Drawing.Color]$color) {
    $bmp = New-Object System.Drawing.Bitmap($size, $size)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $s = $size / 32.0
    $brush = New-Object System.Drawing.SolidBrush($color)
    $g.FillEllipse($brush, 1 * $s, 1 * $s, 30 * $s, 30 * $s)
    $pen = New-Object System.Drawing.Pen([System.Drawing.Color]::White, [single](3 * $s))
    $g.DrawArc($pen, 8 * $s, 8 * $s, 16 * $s, 16 * $s, 300, 270)
    $tri = [System.Drawing.PointF[]]@(
        (New-Object System.Drawing.PointF((19 * $s), (6 * $s))),
        (New-Object System.Drawing.PointF((26 * $s), (10 * $s))),
        (New-Object System.Drawing.PointF((19 * $s), (14 * $s))))
    $g.FillPolygon([System.Drawing.Brushes]::White, $tri)
    $pen.Dispose(); $brush.Dispose(); $g.Dispose()
    $bmp
}
function New-AppIcon([System.Drawing.Color]$color) {
    $bmp = New-IconBitmap 32 $color
    $h = $bmp.GetHicon()
    $ico = ([System.Drawing.Icon]::FromHandle($h)).Clone()
    [void][CsaNative]::DestroyIcon($h); $bmp.Dispose()
    $ico
}
$Icons = @{
    Run  = New-AppIcon ([System.Drawing.Color]::FromArgb(0, 120, 212))
    Stop = New-AppIcon ([System.Drawing.Color]::FromArgb(120, 120, 120))
    Err  = New-AppIcon ([System.Drawing.Color]::FromArgb(196, 43, 28))
}
if (-not (Test-Path -LiteralPath $IconFile)) {
    try {
        $bmp = New-IconBitmap 256 ([System.Drawing.Color]::FromArgb(0, 120, 212))
        $ms = New-Object System.IO.MemoryStream; $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png); $png = $ms.ToArray()
        $fs = [System.IO.File]::Create($IconFile); $bw = New-Object System.IO.BinaryWriter($fs)
        $bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]1)
        $bw.Write([byte]0); $bw.Write([byte]0); $bw.Write([byte]0); $bw.Write([byte]0)
        $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$png.Length); $bw.Write([uint32]22)
        $bw.Write($png); $bw.Close(); $bmp.Dispose()
    } catch { }
}

# ============================================================
