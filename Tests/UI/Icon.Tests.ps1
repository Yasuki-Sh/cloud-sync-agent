BeforeAll {
    $Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    Add-Type -AssemblyName System.Drawing, System.Windows.Forms
    # UiBootstrap.ps1 は二重起動チェックやトレイ用の処理も含むため、関数定義だけを読み込む
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $Root 'UI\Common\UiBootstrap.ps1'), [ref]$null, [ref]$null)
    foreach ($f in $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $false)) {
        . ([scriptblock]::Create($f.Extent.Text))
    }
    $IconPath = Join-Path $Root 'Data\Cloudsync_Agent.ico'
}

Describe '指定アイコンの読み込み' {
    It 'PNG 形式の ICO（.NET の ToBitmap では読めない）を読み込める' {
        $bmp = Read-IconFileBitmap $IconPath
        $bmp.Width | Should -Be 256
        $bmp.GetPixel(128, 128).A | Should -Be 255
    }

    It 'BMP 形式の ICO も読み込める' {
        $src = Read-IconFileBitmap $IconPath
        $ico = New-MultiSizeIcon $src 'Normal' @(16, 48)
        $path = Join-Path $TestDrive 'bmp.ico'
        $fs = [System.IO.File]::Create($path); $ico.Save($fs); $fs.Close()
        $bmp = Read-IconFileBitmap $path
        $bmp.Width | Should -Be 48
        $bmp.GetPixel(24, 24).ToArgb() | Should -Be $src.GetPixel(128, 128).ToArgb()
    }

    It 'ICO ではないファイルはエラーにする（呼び出し側で既定アイコンに切り替える）' {
        $path = Join-Path $TestDrive 'bad.ico'
        Set-Content -LiteralPath $path -Value 'not an icon'
        { Read-IconFileBitmap $path } | Should -Throw
    }

    It '複数サイズのアイコンを作り、各サイズを取り出せる' {
        $src = Read-IconFileBitmap $IconPath
        $ico = New-MultiSizeIcon $src 'Normal' @(16, 32, 48, 128)
        foreach ($s in 16, 32, 48, 128) {
            $i = New-Object System.Drawing.Icon($ico, $s, $s)
            $i.Width | Should -Be $s
            $i.ToBitmap().GetPixel([int]($s / 2), [int]($s / 2)).ToArgb() | Should -Be $src.GetPixel(128, 128).ToArgb()
        }
    }

    It 'フォームのアイコンに設定できる' {
        $src = Read-IconFileBitmap $IconPath
        $f = New-Object System.Windows.Forms.Form
        try { $f.Icon = New-MultiSizeIcon $src 'Normal' @(16, 32, 48); $null = $f.Handle; $f.Icon.Width | Should -BeGreaterThan 0 }
        finally { $f.Dispose() }
    }

    It '停止中は灰色、エラーは赤い印を付ける' {
        $src = Read-IconFileBitmap $IconPath
        $gray = New-IconVariant $src 32 'Gray'
        $c = $gray.GetPixel(16, 16)
        ($c.R -eq $c.G -and $c.G -eq $c.B) | Should -BeTrue
        $err = New-IconVariant $src 32 'Error'
        $e = $err.GetPixel(26, 26)
        $e.R | Should -BeGreaterThan 150
        $e.B | Should -BeLessThan 80
    }
}

Describe '画面とトレイのアイコン設定' {
    It 'すべての画面で指定アイコン（$Icons.App）を使う' {
        foreach ($f in 'UI\Main\MainForm.ps1', 'UI\Jobs\JobDialog.ps1', 'UI\Support\SupportTools.ps1', 'UI\Tasks\TaskManager.ps1') {
            $t = Get-Content (Join-Path $Root $f) -Raw
            $t | Should -Not -Match '\.Icon\s*=\s*\$Icons\.Run'
            $t | Should -Match '\.Icon\s*=\s*\$Icons\.App'
        }
    }
    It 'タスクバー用に AppUserModelID を設定する' {
        (Get-Content (Join-Path $Root 'UI\Common\UiBootstrap.ps1') -Raw) | Should -Match 'SetCurrentProcessExplicitAppUserModelID'
    }
}
