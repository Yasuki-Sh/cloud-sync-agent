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
#   ・このファイルはドットソースされるため、ここで exit してもこのファイルを抜けるだけで
#     起動処理が続いてしまう。終了要求を $script:ExitRequested に設定し、
#     Cloudsync_Agent.ps1 側で終了する。
#   ・インスタンス名の大文字小文字が違っても同じ Data フォルダーを使うため、名前は小文字で比較する
$instKey   = $InstanceName.ToLowerInvariant()
$ShowEvent = New-Object System.Threading.EventWaitHandle($false, 'AutoReset', ("Local\{0}_{1}_Show" -f $AppName, $instKey))
$guiNew = $false
$GuiMutex = New-Object System.Threading.Mutex($true, ("Local\{0}_{1}_GUI" -f $AppName, $instKey), [ref]$guiNew)
if (-not $guiNew) {
    # 通常起動（VBS をダブルクリック等）では二重起動できない旨を警告し、OK 後に起動中の画面を前面に出す。
    # トレイ起動（ログオン時の自動起動）では警告を出さずに終了する。
    if (-not $Tray) {
        $who = $(if ($InstanceName -eq 'Default') { $AppName } else { '{0}（インスタンス: {1}）' -f $AppName, $InstanceName })
        $owner = $null
        try {
            # 非表示ウィンドウ（VBS から起動）でも前面に出るよう、最前面の透明なフォームを親にする
            $owner = New-Object System.Windows.Forms.Form
            $owner.TopMost = $true; $owner.ShowInTaskbar = $false; $owner.FormBorderStyle = 'None'
            $owner.Opacity = 0; $owner.StartPosition = 'CenterScreen'; $owner.Size = New-Object System.Drawing.Size(1, 1)
            $owner.Show(); $owner.Activate()
            [void][System.Windows.Forms.MessageBox]::Show($owner,
                ("{0} はすでに起動しています。`n二重起動はできません。`n`nOK を押すと、起動中の画面を表示します。" -f $who),
                $AppName, 'OK', 'Warning')
        } catch {
            Write-AppError "二重起動の警告を表示できません: $($_.Exception.Message)"
        } finally {
            if ($owner) { $owner.Dispose() }
        }
        [void]$ShowEvent.Set()
    }
    $script:ExitRequested = 0
    return
}

# タスクバーで powershell.exe のアイコンにまとめられないよう、アプリ独自の ID を設定する
#（ID は英数字のみ。インスタンスごとに別のボタンにする）
try {
    $appId = 'Cloudsync.Agent'
    if ($instKey -ne 'default') {
        $sha = [System.Security.Cryptography.SHA1]::Create()
        $appId += '.' + ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($instKey))) -replace '-', '').Substring(0, 12)
        $sha.Dispose()
    }
    [void][CsaNative]::SetCurrentProcessExplicitAppUserModelID($appId)
} catch { Write-AppError "AppUserModelID の設定に失敗: $($_.Exception.Message)" }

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

# ---------- 指定アイコン（Data\Cloudsync_Agent.ico）の読み込み ----------
#   .NET Framework の Icon は PNG 形式のフレームを ToBitmap できないため、ICO を自前で解析し、
#   一番大きいフレームを画像として取り出す。PNG はそのまま、BMP 形式は単独の ICO にして読む。
function Read-IconFileBitmap([string]$path) {
    $b = [System.IO.File]::ReadAllBytes($path)
    if ($b.Length -lt 22 -or [BitConverter]::ToUInt16($b, 0) -ne 0 -or [BitConverter]::ToUInt16($b, 2) -ne 1) { throw 'ICO 形式ではありません。' }
    $count = [BitConverter]::ToUInt16($b, 4)
    $best = -1; $bestArea = -1
    for ($i = 0; $i -lt $count; $i++) {
        $o = 6 + 16 * $i
        if ($o + 16 -gt $b.Length) { break }
        $w = $(if ($b[$o] -eq 0) { 256 } else { [int]$b[$o] })
        $h = $(if ($b[$o + 1] -eq 0) { 256 } else { [int]$b[$o + 1] })
        if ($w * $h -gt $bestArea) { $bestArea = $w * $h; $best = $i }
    }
    if ($best -lt 0) { throw 'ICO に画像がありません。' }
    $o = 6 + 16 * $best
    $size = [int][BitConverter]::ToUInt32($b, $o + 8)
    $off  = [int][BitConverter]::ToUInt32($b, $o + 12)
    if ($off + $size -gt $b.Length) { throw 'ICO が壊れています。' }
    if ($b[$off] -eq 0x89 -and $b[$off + 1] -eq 0x50) {
        $ms = New-Object System.IO.MemoryStream(, $b[$off..($off + $size - 1)])
        $img = [System.Drawing.Image]::FromStream($ms)
        $bmp = New-Object System.Drawing.Bitmap($img)
        $img.Dispose(); $ms.Dispose()
        return $bmp
    }
    # BMP 形式：このフレームだけの ICO を作って読み込む
    $ms = New-Object System.IO.MemoryStream
    $bw = New-Object System.IO.BinaryWriter($ms)
    $bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]1)
    $bw.Write($b, $o, 12); $bw.Write([uint32]22); $bw.Write($b, $off, $size); $bw.Flush()
    $ms.Position = 0
    $ico = New-Object System.Drawing.Icon($ms)
    $bmp = $ico.ToBitmap()
    $ico.Dispose(); $ms.Dispose()
    return $bmp
}
# 画像を指定サイズへ縮小（Gray=停止中の灰色、Error=赤い印付き）
function New-IconVariant([System.Drawing.Bitmap]$src, [int]$size, [string]$variant) {
    $bmp = New-Object System.Drawing.Bitmap($size, $size, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.InterpolationMode = 'HighQualityBicubic'; $g.SmoothingMode = 'AntiAlias'; $g.PixelOffsetMode = 'HighQuality'
    $rect = New-Object System.Drawing.Rectangle(0, 0, $size, $size)
    if ($variant -eq 'Gray') {
        $cm = New-Object System.Drawing.Imaging.ColorMatrix
        $cm.Matrix00 = 0.30; $cm.Matrix01 = 0.30; $cm.Matrix02 = 0.30
        $cm.Matrix10 = 0.59; $cm.Matrix11 = 0.59; $cm.Matrix12 = 0.59
        $cm.Matrix20 = 0.11; $cm.Matrix21 = 0.11; $cm.Matrix22 = 0.11
        $cm.Matrix33 = 0.75; $cm.Matrix44 = 1
        $ia = New-Object System.Drawing.Imaging.ImageAttributes
        $ia.SetColorMatrix($cm)
        $g.DrawImage($src, $rect, 0, 0, $src.Width, $src.Height, [System.Drawing.GraphicsUnit]::Pixel, $ia)
        $ia.Dispose()
    } else {
        $g.DrawImage($src, $rect)
    }
    if ($variant -eq 'Error') {
        $d = [Math]::Max(6, [int]($size * 0.5)); $p = $size - $d
        $g.FillEllipse((New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(196, 43, 28))), $p, $p, $d - 1, $d - 1)
        $pen = New-Object System.Drawing.Pen([System.Drawing.Color]::White, [single][Math]::Max(1, $d / 6))
        $g.DrawEllipse($pen, $p, $p, $d - 1, $d - 1); $pen.Dispose()
    }
    $g.Dispose()
    $bmp
}
# 複数サイズの ICO（BMP 形式。Windows／.NET のどちらでも確実に扱える）をメモリ上で作る
function New-MultiSizeIcon([System.Drawing.Bitmap]$src, [string]$variant, [int[]]$sizes) {
    $frames = foreach ($s in $sizes) {
        $bmp = New-IconVariant $src $s $variant
        $data = $bmp.LockBits((New-Object System.Drawing.Rectangle(0, 0, $s, $s)), 'ReadOnly', [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
        $px = New-Object byte[] ($s * $s * 4)
        [Runtime.InteropServices.Marshal]::Copy($data.Scan0, $px, 0, $px.Length)
        $bmp.UnlockBits($data); $bmp.Dispose()
        $maskRow = [int]([Math]::Ceiling($s / 32.0) * 4)
        $fm = New-Object System.IO.MemoryStream
        $fw = New-Object System.IO.BinaryWriter($fm)
        $fw.Write([uint32]40); $fw.Write([int32]$s); $fw.Write([int32]($s * 2)); $fw.Write([uint16]1); $fw.Write([uint16]32)
        $fw.Write([uint32]0); $fw.Write([uint32]($px.Length + $maskRow * $s)); $fw.Write([int32]0); $fw.Write([int32]0); $fw.Write([uint32]0); $fw.Write([uint32]0)
        for ($y = $s - 1; $y -ge 0; $y--) { $fw.Write($px, $y * $s * 4, $s * 4) }      # DIB は下の行から
        $fw.Write((New-Object byte[] ($maskRow * $s)))                                   # AND マスク（アルファを使うので全て 0）
        $fw.Flush()
        , $fm.ToArray()
    }
    $ms = New-Object System.IO.MemoryStream
    $bw = New-Object System.IO.BinaryWriter($ms)
    $bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
    $offset = 6 + 16 * $sizes.Count
    for ($i = 0; $i -lt $sizes.Count; $i++) {
        $s = $sizes[$i]
        $bw.Write([byte]($s % 256)); $bw.Write([byte]($s % 256)); $bw.Write([byte]0); $bw.Write([byte]0)
        $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$frames[$i].Length); $bw.Write([uint32]$offset)
        $offset += $frames[$i].Length
    }
    foreach ($f in $frames) { $bw.Write($f) }
    $bw.Flush(); $ms.Position = 0
    New-Object System.Drawing.Icon($ms)
}

# アイコンファイルが無い場合は従来どおり生成する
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

# 画面（タスクバー）とタスクトレイには指定アイコンを使う。読めない場合は従来の描画アイコン
#   トレイ: 実行中=指定アイコン / 停止=灰色 / エラー=赤い印付き
#   （.NET Framework は 256px のフレームを選べないため 128px までにする。DPI 200% でも 64px）
$AppIconSizes = @(16, 20, 24, 32, 40, 48, 64, 96, 128)
$TraySizes    = @(16, 20, 24, 32, 40, 48)
$srcBmp = $null
try { if (Test-Path -LiteralPath $IconFile) { $srcBmp = Read-IconFileBitmap $IconFile } }
catch { Write-AppError "アイコンを読み込めません。既定のアイコンを使います: $($IconFile) : $($_.Exception.Message)" }
if (-not $srcBmp) { $srcBmp = New-IconBitmap 256 ([System.Drawing.Color]::FromArgb(0, 120, 212)) }
$AppIcon = New-MultiSizeIcon $srcBmp 'Normal' $AppIconSizes
$trayPx  = [System.Windows.Forms.SystemInformation]::SmallIconSize
$Icons = @{
    App  = $AppIcon
    Run  = New-Object System.Drawing.Icon((New-MultiSizeIcon $srcBmp 'Normal' $TraySizes), $trayPx)
    Stop = New-Object System.Drawing.Icon((New-MultiSizeIcon $srcBmp 'Gray'   $TraySizes), $trayPx)
    Err  = New-Object System.Drawing.Icon((New-MultiSizeIcon $srcBmp 'Error'  $TraySizes), $trayPx)
}
$srcBmp.Dispose()

# ============================================================
